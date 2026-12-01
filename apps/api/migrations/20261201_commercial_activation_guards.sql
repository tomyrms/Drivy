-- #456 : compléter les garde-fous du contrat sans réécrire les conditions ni les factures existantes.
-- Une modification le jour anniversaire touche déjà une période commencée à minuit Europe/Zurich.
CREATE FUNCTION drivy.platform_commercial_date_exception(p_anchor date, p_effect date) RETURNS boolean
LANGUAGE sql STABLE SET search_path=pg_catalog,drivy AS $$
  SELECT p_anchor IS NOT NULL AND (
    (p_anchor <= drivy.zurich_today() AND p_effect <= drivy.zurich_today())
    OR (p_effect > p_anchor AND NOT drivy.is_billing_period_start(p_anchor, p_effect)))
$$;
REVOKE ALL ON FUNCTION drivy.platform_commercial_date_exception(date,date) FROM PUBLIC;

CREATE FUNCTION drivy.platform_commercial_terms_activation_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE anchor date;
BEGIN
  SELECT starts_on INTO anchor FROM drivy.platform_paid_start WHERE client_id=NEW.client_id AND status='ACTIVE';
  IF anchor IS NOT NULL AND cardinality(drivy.platform_terms_missing(NEW.client_id,NEW)) > 0 THEN
    RAISE EXCEPTION 'platform_terms_incomplete' USING ERRCODE='23514';
  END IF;
  IF drivy.platform_commercial_date_exception(anchor,NEW.effective_from) AND NEW.exception_reason IS NULL THEN
    RAISE EXCEPTION 'platform_terms_exception_reason' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION drivy.platform_commercial_terms_activation_guard() FROM PUBLIC;
CREATE TRIGGER platform_terms_validation_guard BEFORE INSERT ON drivy.platform_commercial_terms
  FOR EACH ROW EXECUTE FUNCTION drivy.platform_commercial_terms_activation_guard();

-- Au démarrage, toutes les versions qui prendront réellement effet doivent rester complètes.
-- Une version remplacée avant sa date n'est pas applicable et ne bloque pas le contrat.
CREATE FUNCTION drivy.platform_paid_start_future_terms_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
BEGIN
  IF EXISTS(SELECT 1 FROM drivy.platform_commercial_terms t
    WHERE t.client_id=NEW.client_id AND t.effective_from>NEW.starts_on
      AND (drivy.platform_terms_at(NEW.client_id,t.effective_from)).id=t.id
      AND cardinality(drivy.platform_terms_missing(NEW.client_id,t))>0) THEN
    RAISE EXCEPTION 'platform_terms_incomplete' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION drivy.platform_paid_start_future_terms_guard() FROM PUBLIC;
CREATE TRIGGER platform_paid_start_future_terms_guard BEFORE INSERT ON drivy.platform_paid_start
  FOR EACH ROW EXECUTE FUNCTION drivy.platform_paid_start_future_terms_guard();

-- Le changement d'offre suit la même règle de calendrier ; la réponse visible conserve le motif de l'exception.
CREATE FUNCTION drivy.platform_offer_decision_date_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE anchor date;
BEGIN
  IF NEW.kind='OFFER_CHANGE' AND NEW.status='ACCEPTED' AND OLD.status IS DISTINCT FROM 'ACCEPTED' THEN
    SELECT starts_on INTO anchor FROM drivy.platform_paid_start WHERE client_id=NEW.client_id AND status='ACTIVE';
    IF drivy.platform_commercial_date_exception(anchor,NEW.effective_on) AND NEW.response IS NULL THEN
      RAISE EXCEPTION 'platform_terms_exception_reason' USING ERRCODE='23514';
    END IF;
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION drivy.platform_offer_decision_date_guard() FROM PUBLIC;
CREATE TRIGGER platform_offer_decision_date_guard BEFORE UPDATE ON drivy.platform_commercial_request
  FOR EACH ROW EXECUTE FUNCTION drivy.platform_offer_decision_date_guard();

-- Une ancienne version incomplète peut déjà être applicable à une période. Le passage planifié et l'opérateur
-- utilisent la même barrière à la préparation et à l'émission. L'historique et les avoirs restent accessibles.
CREATE FUNCTION drivy.platform_invoice_complete_terms_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE terms drivy.platform_commercial_terms;
BEGIN
  IF NEW.kind='CREDIT_NOTE' THEN RETURN NEW; END IF;
  IF TG_OP='UPDATE' AND (OLD.status<>'DRAFT' OR NEW.status<>'ISSUED') THEN RETURN NEW; END IF;
  SELECT t.* INTO terms FROM drivy.platform_commercial_terms t WHERE t.id=NEW.terms_id AND t.client_id=NEW.client_id;
  IF cardinality(drivy.platform_terms_missing(NEW.client_id,terms))>0 THEN
    RAISE EXCEPTION 'platform_terms_incomplete' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION drivy.platform_invoice_complete_terms_guard() FROM PUBLIC;
CREATE TRIGGER platform_invoice_complete_terms_guard BEFORE INSERT OR UPDATE OF status ON drivy.platform_invoice
  FOR EACH ROW EXECUTE FUNCTION drivy.platform_invoice_complete_terms_guard();
