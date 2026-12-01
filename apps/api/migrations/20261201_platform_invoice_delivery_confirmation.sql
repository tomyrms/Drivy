-- Le PDF embarque une police couvrant le jeu latin étendu des directives SIX v2.4.
CREATE OR REPLACE FUNCTION drivy.platform_qr_text(p text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
  SELECT btrim(regexp_replace(translate(normalize(p, NFC), E'\u2019\u2018\u201C\u201D\u2013\u2014\u00A0', $q$''""-- $q$), '\s+', ' ', 'g'))
$$;

CREATE OR REPLACE FUNCTION drivy.platform_qr_field_ok(p text, p_max integer) RETURNS boolean LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
  SELECT p IS NOT NULL AND char_length(p) BETWEEN 1 AND p_max
    AND p COLLATE "C" ~ '^[\u0020-\u007E\u00A0-\u017F\u0218-\u021B\u20AC]*$'
$$;

-- Un échec ultérieur ne lève pas l'incertitude d'un premier envoi. Chaque nouvelle demande reste un renvoi explicite.
CREATE OR REPLACE FUNCTION drivy.platform_invoice_delivery_queue(p_id uuid, p_invoice uuid, p_document uuid, p_payload bytea, p_masked text, p_resend boolean) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE actor uuid := drivy.platform_current_operator_required(); inv drivy.platform_invoice; doc drivy.platform_invoice_document;
  latest drivy.platform_invoice_delivery; settlement jsonb; v_client uuid;
BEGIN
  SELECT i.client_id INTO v_client FROM drivy.platform_invoice i WHERE i.id = p_invoice;
  IF v_client IS NULL THEN RAISE EXCEPTION 'platform_invoice_unknown' USING ERRCODE='23514'; END IF;
  PERFORM drivy.platform_client_lock(v_client);
  SELECT i.* INTO inv FROM drivy.platform_invoice i WHERE i.id = p_invoice;
  IF inv.status <> 'ISSUED' THEN RAISE EXCEPTION 'platform_invoice_not_issued' USING ERRCODE='23514'; END IF;
  SELECT d.* INTO doc FROM drivy.platform_invoice_document d WHERE d.id = p_document AND d.invoice_id = p_invoice;
  IF doc.id IS NULL OR doc.revision <> (SELECT max(x.revision) FROM drivy.platform_invoice_document x WHERE x.invoice_id = p_invoice) THEN
    RAISE EXCEPTION 'platform_invoice_document_stale' USING ERRCODE='23514';
  END IF;
  settlement := drivy.platform_invoice_settlement(p_invoice);
  IF settlement->>'state' = 'CREDITED' THEN RAISE EXCEPTION 'platform_invoice_delivery_credited' USING ERRCODE='23514'; END IF;
  IF doc.payment_mode = 'QR' AND settlement->>'state' <> 'UNPAID' THEN RAISE EXCEPTION 'platform_invoice_delivery_settled' USING ERRCODE='23514'; END IF;
  SELECT x.* INTO latest FROM drivy.platform_invoice_delivery x WHERE x.invoice_id = p_invoice ORDER BY x.requested_at DESC, x.id DESC LIMIT 1;
  IF latest.status IN ('QUEUED', 'PROCESSING') THEN RAISE EXCEPTION 'platform_invoice_delivery_active' USING ERRCODE='23514'; END IF;
  IF NOT p_resend AND (inv.send_status = 'SENT' OR EXISTS (
    SELECT 1 FROM drivy.platform_invoice_delivery x WHERE x.invoice_id = p_invoice AND x.status = 'UNCERTAIN'
  )) THEN
    RAISE EXCEPTION 'platform_invoice_delivery_resend_required' USING ERRCODE='23514';
  END IF;
  INSERT INTO drivy.platform_invoice_delivery(id, client_id, invoice_id, document_id, payload, recipient_masked, resend_of, requested_by)
    VALUES(p_id, inv.client_id, p_invoice, doc.id, p_payload, p_masked, latest.id, actor);
  RETURN p_id;
END $$;

-- Le changement de contact retire l'autorisation des envois en attente et interdit toute reprise automatique d'un envoi pris en charge.
CREATE FUNCTION drivy.platform_invoice_revoke_delivery_on_contact_change() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE delivery record;
BEGIN
  FOR delivery IN
    UPDATE drivy.platform_invoice_delivery
      SET status = CASE WHEN status = 'QUEUED' THEN 'CANCELLED' ELSE 'UNCERTAIN' END,
          payload = NULL, lease_id = NULL, lease_until = NULL, failure_code = 'CONTACT_CHANGED', finished_at = clock_timestamp()
      WHERE client_id = NEW.id AND status IN ('QUEUED', 'PROCESSING') RETURNING id, status
  LOOP
    PERFORM drivy.platform_invoice_delivery_audit(delivery.id, delivery.status, 'CONTACT_CHANGED');
  END LOOP;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION drivy.platform_invoice_revoke_delivery_on_contact_change() FROM PUBLIC;
CREATE TRIGGER platform_invoice_revoke_delivery_on_contact_change AFTER UPDATE OF contact_email ON drivy.platform_client
  FOR EACH ROW WHEN (OLD.contact_email IS DISTINCT FROM NEW.contact_email)
  EXECUTE FUNCTION drivy.platform_invoice_revoke_delivery_on_contact_change();

-- Relit le bail et le règlement avant de transmettre le PDF. Un QR devenu caduc est retiré de la file.
CREATE FUNCTION drivy.platform_invoice_delivery_can_send(p_id uuid, p_lease uuid) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE v_client uuid; delivery drivy.platform_invoice_delivery; v_state text; v_mode text;
BEGIN
  SELECT x.client_id INTO v_client FROM drivy.platform_invoice_delivery x WHERE x.id = p_id;
  IF v_client IS NULL THEN RETURN false; END IF;
  PERFORM drivy.platform_client_lock(v_client);
  SELECT x.* INTO delivery FROM drivy.platform_invoice_delivery x
    WHERE x.id = p_id AND x.status = 'PROCESSING' AND x.lease_id = p_lease AND x.lease_until > clock_timestamp()
    FOR UPDATE;
  IF NOT FOUND THEN RETURN false; END IF;
  v_state := drivy.platform_invoice_settlement(delivery.invoice_id)->>'state';
  SELECT d.payment_mode INTO v_mode FROM drivy.platform_invoice_document d WHERE d.id = delivery.document_id;
  IF v_state = 'CREDITED' OR (v_mode = 'QR' AND v_state <> 'UNPAID') THEN
    UPDATE drivy.platform_invoice_delivery SET status = 'CANCELLED', payload = NULL, lease_id = NULL, lease_until = NULL,
      failure_code = 'SETTLEMENT_CHANGED', finished_at = clock_timestamp() WHERE id = p_id;
    PERFORM drivy.platform_invoice_delivery_audit(p_id, 'CANCELLED', 'SETTLEMENT_CHANGED');
    RETURN false;
  END IF;
  RETURN true;
END $$;
REVOKE ALL ON FUNCTION drivy.platform_invoice_delivery_can_send(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION drivy.platform_invoice_delivery_can_send(uuid, uuid) TO drivy_billing_mailer;
