-- R01-T09 (#461), suite : les rappels et l'avertissement partent aussi par courriel au contact de facturation de la fiche, par le service
-- d'envoi des factures (`billing:mail`, #459). Ce canal est DÉSACTIVÉ par défaut (politique) et le service lui-même ne tourne que si
-- `BILLING_MAIL_ENABLED=true`. Aucun contenu n'est stocké : le message est rendu au moment de la prise en charge, depuis les faits vivants.
-- Un échec connu (refus, incertitude, file restée sans service) ouvre une alerte et retient la suspension automatique jusqu'à un opérateur.

ALTER TABLE drivy.platform_dunning_policy ADD COLUMN mail_enabled boolean NOT NULL DEFAULT false;
ALTER TABLE drivy.platform_dunning_policy ADD CONSTRAINT platform_dunning_policy_mail_needs_reminders CHECK (NOT mail_enabled OR reminders_enabled);

-- Un courriel au plus par étape : c'est l'unicité qui empêche un double envoi quand un passage est rejoué.
CREATE TABLE drivy.platform_dunning_mail (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  client_id uuid NOT NULL REFERENCES drivy.platform_client(id),
  step_id uuid NOT NULL UNIQUE REFERENCES drivy.platform_dunning_step(id),
  status text NOT NULL DEFAULT 'QUEUED' CHECK (status IN ('QUEUED', 'PROCESSING', 'ACCEPTED', 'FAILED', 'UNCERTAIN', 'CANCELLED')),
  recipient_masked text CHECK (recipient_masked IS NULL OR char_length(recipient_masked) BETWEEN 3 AND 254),
  attempts smallint NOT NULL DEFAULT 0 CHECK (attempts BETWEEN 0 AND 5),
  lease_id uuid,
  lease_until timestamptz,
  available_at timestamptz NOT NULL DEFAULT now(),
  -- Un rappel qui n'est pas parti dans ce délai ne part plus : il devient un échec visible, jamais un envoi tardif.
  expires_at timestamptz NOT NULL DEFAULT now() + interval '2 days',
  failure_code text CHECK (failure_code IS NULL OR failure_code ~ '^[A-Z_]{3,40}$'),
  created_at timestamptz NOT NULL DEFAULT date_trunc('milliseconds', clock_timestamp()),
  accepted_at timestamptz,
  finished_at timestamptz,
  CHECK ((status = 'PROCESSING') = (lease_id IS NOT NULL AND lease_until IS NOT NULL)),
  CHECK ((status = 'ACCEPTED') = (accepted_at IS NOT NULL)),
  CHECK ((status IN ('QUEUED', 'PROCESSING')) = (finished_at IS NULL))
);
CREATE INDEX platform_dunning_mail_queue ON drivy.platform_dunning_mail (available_at, id) WHERE status = 'QUEUED';
CREATE INDEX platform_dunning_mail_lease ON drivy.platform_dunning_mail (lease_until) WHERE status = 'PROCESSING';
CREATE INDEX platform_dunning_mail_client ON drivy.platform_dunning_mail (client_id, created_at DESC);
ALTER TABLE drivy.platform_dunning_mail ENABLE ROW LEVEL SECURITY;
ALTER TABLE drivy.platform_dunning_mail FORCE ROW LEVEL SECURITY;
DO $$ BEGIN
  EXECUTE format('CREATE POLICY platform_dunning_mail_owner ON drivy.platform_dunning_mail TO %I USING(true) WITH CHECK(true)', current_user);
END $$;
REVOKE ALL ON drivy.platform_dunning_mail FROM PUBLIC;

-- Même masque que `maskEmail` côté API : l'équipe voit à qui, sans l'adresse en clair dans le suivi ni le journal.
CREATE FUNCTION drivy.platform_mask_email(p text) RETURNS text
LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
  SELECT CASE WHEN p IS NULL THEN NULL ELSE left(split_part(p, '@', 1), 2) || '***@' || split_part(p, '@', 2) END
$$;

CREATE FUNCTION drivy.platform_dunning_mail_audit(p_mail uuid, p_status text, p_code text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
  INSERT INTO drivy.platform_audit_event(id, actor_kind, actor_name, action, result, school_id, subject_type, subject_id, changes)
  SELECT gen_random_uuid(), 'SYSTEM', 'Relances planifiées', 'DUNNING_MAIL_' || p_status, 'SUCCESS', c.school_id, 'PlatformInvoice', st.invoice_id,
    jsonb_build_object('mailId', m.id, 'stepId', m.step_id, 'kind', st.kind, 'invoiceId', st.invoice_id, 'status', p_status, 'code', p_code, 'attempts', m.attempts)
  FROM drivy.platform_dunning_mail m JOIN drivy.platform_dunning_step st ON st.id = m.step_id JOIN drivy.platform_client c ON c.id = m.client_id
  WHERE m.id = p_mail
$$;

-- Termine un courriel sans l'envoyer. Un échec (et non une annulation) ouvre l'alerte de remise de son étape.
CREATE FUNCTION drivy.platform_dunning_mail_close(p_mail uuid, p_status text, p_code text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE v_step drivy.platform_dunning_step;
BEGIN
  UPDATE drivy.platform_dunning_mail m SET status = p_status, lease_id = NULL, lease_until = NULL, failure_code = p_code, finished_at = clock_timestamp()
    WHERE m.id = p_mail;
  PERFORM drivy.platform_dunning_mail_audit(p_mail, p_status, p_code);
  IF p_status IN ('FAILED', 'UNCERTAIN') THEN
    SELECT st.* INTO v_step FROM drivy.platform_dunning_step st JOIN drivy.platform_dunning_mail m ON m.step_id = st.id WHERE m.id = p_mail;
    PERFORM drivy.platform_dunning_alert(v_step.client_id, 'DELIVERY_FAILED', 'delivery:' || v_step.id, v_step.invoice_id, drivy.zurich_today());
  END IF;
END $$;

-- Mise en file à l'enregistrement d'une étape, dans la transaction du passage. Sans adresse de contact, l'échec est immédiat et visible.
CREATE FUNCTION drivy.platform_dunning_mail_on_step() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE v_id uuid; v_email text;
BEGIN
  IF NOT (SELECT p.mail_enabled FROM drivy.platform_dunning_policy p) THEN RETURN NULL; END IF;
  SELECT c.contact_email INTO v_email FROM drivy.platform_client c WHERE c.id = NEW.client_id;
  INSERT INTO drivy.platform_dunning_mail(client_id, step_id, recipient_masked) VALUES (NEW.client_id, NEW.id, drivy.platform_mask_email(v_email))
    RETURNING id INTO v_id;
  IF v_email IS NULL THEN
    PERFORM drivy.platform_dunning_mail_close(v_id, 'FAILED', 'NO_RECIPIENT');
  ELSE
    PERFORM drivy.platform_dunning_mail_audit(v_id, 'QUEUED', NULL);
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER platform_dunning_mail_on_step AFTER INSERT ON drivy.platform_dunning_step
  FOR EACH ROW WHEN (NEW.status = 'RECORDED') EXECUTE FUNCTION drivy.platform_dunning_mail_on_step();

-- Raison de ne plus envoyer un courriel en attente, relue à chaque prise en charge et juste avant l'envoi. NULL : il reste dû.
CREATE FUNCTION drivy.platform_dunning_mail_obsolete(p_mail uuid) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE v_mail drivy.platform_dunning_mail; v_step drivy.platform_dunning_step; v_today date := drivy.zurich_today();
BEGIN
  SELECT m.* INTO v_mail FROM drivy.platform_dunning_mail m WHERE m.id = p_mail;
  SELECT st.* INTO v_step FROM drivy.platform_dunning_step st WHERE st.id = v_mail.step_id;
  IF NOT EXISTS(SELECT 1 FROM drivy.platform_invoice i WHERE i.id = v_step.invoice_id AND i.status = 'ISSUED'
      AND (drivy.platform_invoice_settlement(i.id, v_today)->>'overdue')::boolean) THEN RETURN 'SETTLEMENT_CHANGED'; END IF;
  IF EXISTS(SELECT 1 FROM drivy.platform_dunning_exception e WHERE e.client_id = v_step.client_id AND e.status = 'ACTIVE' AND e.kind = 'HOLD'
      AND e.ends_on >= v_today) THEN RETURN 'ON_HOLD'; END IF;
  IF EXISTS(SELECT 1 FROM drivy.platform_commercial_suspension s WHERE s.client_id = v_step.client_id AND s.cause = 'PAYMENT' AND s.status = 'ACTIVE') THEN
    RETURN 'SUSPENDED';
  END IF;
  -- Une étape plus récente parle de la même dette : seul le dernier message part.
  IF EXISTS(SELECT 1 FROM drivy.platform_dunning_step x WHERE x.client_id = v_step.client_id AND x.status = 'RECORDED' AND x.id <> v_step.id
      AND (x.created_at > v_step.created_at OR (x.created_at = v_step.created_at AND x.kind = 'WARNING' AND v_step.kind = 'REMINDER'))) THEN
    RETURN 'SUPERSEDED';
  END IF;
  RETURN NULL;
END $$;

-- Prend le prochain courriel et rend les faits à mettre en forme. Un bail expiré laisse une issue inconnue : UNCERTAIN, jamais rejoué.
CREATE FUNCTION drivy.platform_dunning_mail_claim()
RETURNS TABLE(job_id uuid, job_lease uuid, job_attempts smallint, job_kind text, job_email text, job_school text, job_invoice_number text,
  job_due_on date, job_balance integer, job_suspension_on date, job_issuer_name text, job_issuer_email text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE item drivy.platform_dunning_mail; v_code text; v_lease uuid; v_step drivy.platform_dunning_step; v_email text;
BEGIN
  FOR item IN SELECT m.* FROM drivy.platform_dunning_mail m WHERE m.status = 'PROCESSING' AND m.lease_until < now() FOR UPDATE SKIP LOCKED LOOP
    PERFORM drivy.platform_dunning_mail_close(item.id, 'UNCERTAIN', 'LEASE_EXPIRED');
  END LOOP;
  LOOP
    SELECT m.* INTO item FROM drivy.platform_dunning_mail m WHERE m.status = 'QUEUED' AND m.available_at <= now()
      ORDER BY m.available_at, m.id LIMIT 1 FOR UPDATE SKIP LOCKED;
    EXIT WHEN item.id IS NULL;
    v_code := drivy.platform_dunning_mail_obsolete(item.id);
    SELECT c.contact_email INTO v_email FROM drivy.platform_client c WHERE c.id = item.client_id;
    IF v_code IS NOT NULL THEN
      PERFORM drivy.platform_dunning_mail_close(item.id, 'CANCELLED', v_code);
    ELSIF item.expires_at <= now() THEN
      PERFORM drivy.platform_dunning_mail_close(item.id, 'FAILED', 'NOT_SENT');
    ELSIF v_email IS NULL THEN
      PERFORM drivy.platform_dunning_mail_close(item.id, 'FAILED', 'NO_RECIPIENT');
    ELSE
      v_lease := gen_random_uuid();
      UPDATE drivy.platform_dunning_mail m SET status = 'PROCESSING', attempts = m.attempts + 1, lease_id = v_lease, lease_until = now() + interval '180 seconds',
        recipient_masked = drivy.platform_mask_email(v_email) WHERE m.id = item.id;
      SELECT st.* INTO v_step FROM drivy.platform_dunning_step st WHERE st.id = item.step_id;
      RETURN QUERY SELECT item.id, v_lease, (item.attempts + 1)::smallint, v_step.kind, v_email,
        coalesce(s.name, c.display_name, i.recipient->>'name'), i.number, i.due_on,
        (drivy.platform_invoice_settlement(i.id, drivy.zurich_today())->>'balance')::integer, v_step.suspension_on,
        i.issuer->>'legalName', i.issuer->>'email'
      FROM drivy.platform_invoice i JOIN drivy.platform_client c ON c.id = i.client_id LEFT JOIN drivy.school s ON s.id = c.school_id
      WHERE i.id = v_step.invoice_id;
      RETURN;
    END IF;
    item := NULL;
  END LOOP;
END $$;

-- Relit le bail, l'objet du rappel et l'adresse juste avant l'envoi : un rappel devenu sans objet ou une adresse changée n'envoie rien.
CREATE FUNCTION drivy.platform_dunning_mail_can_send(p_id uuid, p_lease uuid, p_email text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE v_client uuid; v_code text;
BEGIN
  SELECT m.client_id INTO v_client FROM drivy.platform_dunning_mail m WHERE m.id = p_id;
  IF v_client IS NULL THEN RETURN false; END IF;
  PERFORM drivy.platform_client_lock(v_client);
  PERFORM 1 FROM drivy.platform_dunning_mail m WHERE m.id = p_id AND m.status = 'PROCESSING' AND m.lease_id = p_lease AND m.lease_until > clock_timestamp() FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;
  v_code := drivy.platform_dunning_mail_obsolete(p_id);
  IF v_code IS NULL AND (SELECT c.contact_email FROM drivy.platform_client c WHERE c.id = v_client) IS DISTINCT FROM p_email THEN v_code := 'CONTACT_CHANGED'; END IF;
  IF v_code IS NOT NULL THEN
    PERFORM drivy.platform_dunning_mail_close(p_id, 'CANCELLED', v_code);
    RETURN false;
  END IF;
  RETURN true;
END $$;

-- Issue d'une tentative sous son bail. Une acceptation SMTP n'est ni une lecture ni une preuve de livraison ; un refus ou une incertitude alerte.
CREATE FUNCTION drivy.platform_dunning_mail_settle(p_id uuid, p_lease uuid, p_outcome text, p_code text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE item drivy.platform_dunning_mail; v_client uuid; v_status text; v_code text;
BEGIN
  IF p_outcome NOT IN ('ACCEPTED', 'RETRY', 'FAILED', 'UNCERTAIN') THEN RAISE EXCEPTION 'platform_dunning_mail_outcome' USING ERRCODE='23514'; END IF;
  SELECT m.client_id INTO v_client FROM drivy.platform_dunning_mail m WHERE m.id = p_id;
  IF v_client IS NULL THEN RETURN 'STALE'; END IF;
  PERFORM drivy.platform_client_lock(v_client);
  SELECT m.* INTO item FROM drivy.platform_dunning_mail m WHERE m.id = p_id FOR UPDATE;
  IF item.status <> 'PROCESSING' OR item.lease_id IS DISTINCT FROM p_lease THEN RETURN 'STALE'; END IF;
  IF p_outcome = 'ACCEPTED' THEN
    UPDATE drivy.platform_dunning_mail m SET status = 'ACCEPTED', lease_id = NULL, lease_until = NULL, failure_code = NULL,
      accepted_at = clock_timestamp(), finished_at = clock_timestamp() WHERE m.id = p_id;
    PERFORM drivy.platform_dunning_mail_audit(p_id, 'ACCEPTED', NULL);
    RETURN 'ACCEPTED';
  END IF;
  IF p_outcome = 'RETRY' AND item.attempts < 5 AND now() + item.attempts * interval '60 seconds' < item.expires_at THEN
    UPDATE drivy.platform_dunning_mail m SET status = 'QUEUED', lease_id = NULL, lease_until = NULL, failure_code = p_code,
      available_at = now() + item.attempts * interval '60 seconds' WHERE m.id = p_id;
    RETURN 'QUEUED';
  END IF;
  v_status := CASE WHEN p_outcome = 'UNCERTAIN' THEN 'UNCERTAIN' ELSE 'FAILED' END;
  v_code := CASE WHEN p_outcome = 'RETRY' THEN 'RETRY_EXHAUSTED' ELSE coalesce(p_code, 'SMTP_REJECTED') END;
  PERFORM drivy.platform_dunning_mail_close(p_id, v_status, v_code);
  RETURN v_status;
END $$;

-- Remise d'une étape, du fait le plus fort au plus faible. Un courriel refusé, incertain ou resté sans service compte comme un échec connu,
-- même si la notification push est partie : la suspension automatique attend alors un opérateur.
CREATE OR REPLACE FUNCTION drivy.platform_dunning_delivery(p_step uuid) RETURNS text
LANGUAGE sql STABLE SET search_path=pg_catalog,drivy AS $$
  SELECT CASE
    WHEN st.status = 'SKIPPED' THEN 'SKIPPED'
    WHEN st.confirmed_at IS NOT NULL THEN 'CONFIRMED'
    WHEN n.read_at IS NOT NULL THEN 'READ'
    WHEN m.status IN ('FAILED', 'UNCERTAIN') OR (m.status = 'QUEUED' AND m.expires_at <= statement_timestamp()) THEN 'FAILED'
    WHEN m.status = 'ACCEPTED'
      OR EXISTS(SELECT 1 FROM drivy.push_notification p WHERE p.commercial_notice_id = st.notice_id AND p.status = 'SENT') THEN 'SENT'
    WHEN m.status IN ('QUEUED', 'PROCESSING')
      OR EXISTS(SELECT 1 FROM drivy.push_notification p WHERE p.commercial_notice_id = st.notice_id AND p.status = 'PENDING'
        AND (p.valid_until IS NULL OR p.valid_until > statement_timestamp())) THEN 'PENDING'
    WHEN st.recipient_count = 0 THEN 'NO_RECIPIENT'
    ELSE 'FAILED' END
  FROM drivy.platform_dunning_step st LEFT JOIN drivy.platform_commercial_notice n ON n.id = st.notice_id
    LEFT JOIN drivy.platform_dunning_mail m ON m.step_id = st.id AND m.status <> 'CANCELLED'
  WHERE st.id = p_step
$$;

-- --- Console --------------------------------------------------------------------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION drivy.platform_dunning_policy_read() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
BEGIN
  PERFORM drivy.platform_current_operator_required();
  RETURN (SELECT jsonb_build_object('remindersEnabled', p.reminders_enabled, 'mailEnabled', p.mail_enabled, 'autoSuspend', p.auto_suspend,
      'reminderDays', to_jsonb(p.reminder_days), 'suspensionMonths', p.suspension_months, 'warningDays', p.warning_days, 'trialAlertDays', p.trial_alert_days,
      'version', p.version, 'updatedAt', p.updated_at, 'updatedByName', o.display_name)
    FROM drivy.platform_dunning_policy p LEFT JOIN drivy.platform_operator o ON o.id = p.updated_by);
END $$;

DROP FUNCTION drivy.platform_dunning_policy_update(integer, boolean, boolean, integer[], integer, integer, integer);
CREATE FUNCTION drivy.platform_dunning_policy_update(p_expected integer, p_reminders boolean, p_mail boolean, p_auto boolean, p_days integer[], p_months integer,
  p_warning integer, p_trial integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE v_actor uuid := drivy.platform_current_operator_required(); v_pol drivy.platform_dunning_policy;
BEGIN
  SELECT p.* INTO v_pol FROM drivy.platform_dunning_policy p FOR UPDATE;
  IF v_pol.version <> p_expected THEN RAISE EXCEPTION 'platform_dunning_policy_stale' USING ERRCODE='23514'; END IF;
  IF ((p_auto OR p_mail) AND NOT p_reminders) OR NOT drivy.platform_dunning_days_valid(p_days) OR p_months NOT BETWEEN 1 AND 12
    OR p_warning NOT BETWEEN 3 AND 28 OR p_trial NOT BETWEEN 1 AND 30 THEN
    RAISE EXCEPTION 'platform_dunning_policy_invalid' USING ERRCODE='23514';
  END IF;
  UPDATE drivy.platform_dunning_policy p SET reminders_enabled = p_reminders, mail_enabled = p_mail, auto_suspend = p_auto, reminder_days = p_days,
    suspension_months = p_months, warning_days = p_warning, trial_alert_days = p_trial, version = v_pol.version + 1, updated_by = v_actor,
    updated_at = date_trunc('milliseconds', clock_timestamp()) WHERE p.singleton;
  RETURN drivy.platform_dunning_policy_read();
END $$;

-- Dossier de la fiche : chaque étape montre aussi son courriel (état, adresse masquée, motif d'échec), et la fiche son destinataire commercial.
CREATE OR REPLACE FUNCTION drivy.platform_dunning_view(p_client uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE v_today date := drivy.zurich_today();
BEGIN
  PERFORM drivy.platform_current_operator_required();
  IF NOT EXISTS(SELECT 1 FROM drivy.platform_client c WHERE c.id = p_client) THEN RETURN NULL; END IF;
  RETURN jsonb_build_object(
    'today', v_today,
    'state', drivy.platform_dunning_state(p_client, v_today),
    'recipients', (SELECT count(*)::integer FROM drivy.platform_client c JOIN drivy.membership m ON m.school_id = c.school_id JOIN drivy.person pe ON pe.id = m.person_id
      WHERE c.id = p_client AND m.status = 'ACTIVE' AND pe.status = 'ACTIVE' AND 'ADMIN' = ANY(m.roles)),
    'mailRecipient', (SELECT drivy.platform_mask_email(c.contact_email) FROM drivy.platform_client c WHERE c.id = p_client),
    'exceptions', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'kind', e.kind, 'suspensionMonths', e.suspension_months, 'endsOn', e.ends_on,
        'reason', e.reason, 'status', CASE WHEN e.status = 'ACTIVE' AND e.ends_on < v_today THEN 'EXPIRED' ELSE e.status END,
        'createdAt', e.created_at, 'createdByName', o.display_name, 'revokedAt', e.revoked_at, 'revokeReason', e.revoke_reason)
        ORDER BY e.created_at DESC, e.id DESC), '[]'::jsonb)
      FROM (SELECT * FROM drivy.platform_dunning_exception x WHERE x.client_id = p_client ORDER BY x.created_at DESC, x.id DESC LIMIT 20) e
      LEFT JOIN drivy.platform_operator o ON o.id = e.created_by),
    'suspensions', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'cause', s.cause, 'origin', s.origin, 'status', s.status, 'startsOn', s.starts_on,
        'invoiceNumber', i.number, 'dueOn', s.due_on, 'months', s.months, 'reason', s.reason, 'createdByName', o.display_name, 'liftedOn', s.lifted_on,
        'liftCause', s.lift_cause, 'liftReason', s.lift_reason, 'liftedByName', l.display_name) ORDER BY s.started_at DESC, s.id DESC), '[]'::jsonb)
      FROM (SELECT * FROM drivy.platform_commercial_suspension x WHERE x.client_id = p_client ORDER BY x.started_at DESC, x.id DESC LIMIT 20) s
      LEFT JOIN drivy.platform_invoice i ON i.id = s.invoice_id LEFT JOIN drivy.platform_operator o ON o.id = s.created_by
      LEFT JOIN drivy.platform_operator l ON l.id = s.lifted_by),
    'steps', (SELECT coalesce(jsonb_agg(jsonb_build_object('id', st.id, 'kind', st.kind, 'invoiceNumber', i.number, 'dueOn', st.due_on, 'offsetDays', st.offset_days,
        'plannedOn', st.planned_on, 'doneOn', st.done_on, 'status', st.status, 'suspensionOn', st.suspension_on, 'recipientCount', st.recipient_count,
        'delivery', drivy.platform_dunning_delivery(st.id), 'confirmedAt', st.confirmed_at, 'confirmedByName', o.display_name, 'confirmReason', st.confirm_reason,
        'mail', CASE WHEN m.id IS NOT NULL THEN jsonb_build_object(
          'status', CASE WHEN m.status = 'QUEUED' AND m.expires_at <= statement_timestamp() THEN 'FAILED' ELSE m.status END,
          'recipientMasked', m.recipient_masked, 'attempts', m.attempts,
          'failureCode', CASE WHEN m.status = 'QUEUED' AND m.expires_at <= statement_timestamp() THEN 'NOT_SENT' ELSE m.failure_code END,
          'acceptedAt', m.accepted_at) END)
        ORDER BY st.created_at DESC, st.id DESC), '[]'::jsonb)
      FROM (SELECT * FROM drivy.platform_dunning_step x WHERE x.client_id = p_client ORDER BY x.created_at DESC, x.id DESC LIMIT 40) st
      JOIN drivy.platform_invoice i ON i.id = st.invoice_id LEFT JOIN drivy.platform_operator o ON o.id = st.confirmed_by
      LEFT JOIN drivy.platform_dunning_mail m ON m.step_id = st.id),
    'version', drivy.platform_dunning_version(p_client));
END $$;

-- Le passage planifié clôt d'abord les courriels restés sans service au-delà de leur délai : sans service d'envoi, l'échec reste visible.
CREATE OR REPLACE FUNCTION drivy.platform_dunning_run_at(p_today date) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE v_id uuid; v_res jsonb; v_clients integer := 0; v_failed integer := 0; v_reminders integer := 0; v_warnings integer := 0; v_suspended integer := 0;
  v_lifted integer := 0; v_mail uuid; v_expired integer := 0;
BEGIN
  IF NOT pg_try_advisory_xact_lock(hashtextextended('platform-dunning-run', 0)) THEN RETURN jsonb_build_object('skipped', true); END IF;
  FOR v_mail IN SELECT m.id FROM drivy.platform_dunning_mail m WHERE m.status = 'QUEUED' AND m.expires_at <= now() ORDER BY m.id FOR UPDATE SKIP LOCKED LOOP
    PERFORM drivy.platform_dunning_mail_close(v_mail, 'FAILED', 'NOT_SENT');
    v_expired := v_expired + 1;
  END LOOP;
  FOR v_id IN SELECT c.id FROM drivy.platform_client c WHERE
      EXISTS(SELECT 1 FROM drivy.platform_invoice i WHERE i.client_id = c.id AND i.status = 'ISSUED')
      OR EXISTS(SELECT 1 FROM drivy.platform_trial_change t WHERE t.client_id = c.id)
      OR EXISTS(SELECT 1 FROM drivy.platform_commercial_suspension s WHERE s.client_id = c.id AND s.status = 'ACTIVE')
      OR EXISTS(SELECT 1 FROM drivy.platform_dunning_exception e WHERE e.client_id = c.id AND e.status = 'ACTIVE')
      OR EXISTS(SELECT 1 FROM drivy.platform_commercial_alert a WHERE a.client_id = c.id AND a.status = 'OPEN')
    ORDER BY c.id LOOP
    v_clients := v_clients + 1;
    BEGIN
      v_res := drivy.platform_dunning_client_pass(v_id, p_today);
      v_reminders := v_reminders + (v_res->>'reminders')::integer; v_warnings := v_warnings + (v_res->>'warnings')::integer;
      v_suspended := v_suspended + (v_res->>'suspended')::integer; v_lifted := v_lifted + (v_res->>'lifted')::integer;
    EXCEPTION WHEN OTHERS THEN v_failed := v_failed + 1;
    END;
  END LOOP;
  RETURN jsonb_build_object('skipped', false, 'today', p_today, 'clients', v_clients, 'reminders', v_reminders, 'warnings', v_warnings,
    'suspended', v_suspended, 'lifted', v_lifted, 'failed', v_failed, 'mailsExpired', v_expired);
END $$;

REVOKE ALL ON FUNCTION drivy.platform_mask_email(text), drivy.platform_dunning_mail_audit(uuid, text, text), drivy.platform_dunning_mail_close(uuid, text, text),
  drivy.platform_dunning_mail_on_step(), drivy.platform_dunning_mail_obsolete(uuid), drivy.platform_dunning_mail_claim(),
  drivy.platform_dunning_mail_can_send(uuid, uuid, text), drivy.platform_dunning_mail_settle(uuid, uuid, text, text),
  drivy.platform_dunning_policy_update(integer, boolean, boolean, boolean, integer[], integer, integer, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION drivy.platform_dunning_policy_update(integer, boolean, boolean, boolean, integer[], integer, integer, integer) TO drivy_app;
GRANT EXECUTE ON FUNCTION drivy.platform_dunning_mail_claim(), drivy.platform_dunning_mail_can_send(uuid, uuid, text),
  drivy.platform_dunning_mail_settle(uuid, uuid, text, text) TO drivy_billing_mailer;
