-- #458 (R01-T06) : un règlement affecté ou un avoir émis recalcule aussitôt ce que la console annonce.
-- Avant : la suspension pour impayé était levée dans la transaction du règlement, mais les alertes « nouveau retard »,
-- « suspension prévue » et « remise en échec » de la facture soldée restaient ouvertes jusqu'au passage planifié suivant.
-- Aucune donnée n'est créée ni réécrite ; une alerte déjà traitée par un opérateur reste close.

-- Ferme, sous le verrou de la fiche, les alertes de relance d'une facture qui n'est plus en retard à ce jour.
-- C'est un sous-ensemble strict de ce que ferme `platform_dunning_client_pass` : le passage garde ces trois genres
-- seulement pour une facture en retard. Une annulation ou une libération qui remet une facture en retard ne rouvre
-- rien ici ; le passage suivant la reprend (`platform_dunning_alert` rouvre une alerte close comme obsolète).
CREATE FUNCTION drivy.platform_settlement_close_alerts(p_client uuid, p_today date) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE v_closed integer;
BEGIN
  IF NOT EXISTS(SELECT 1 FROM drivy.platform_commercial_alert a WHERE a.client_id = p_client AND a.status = 'OPEN'
      AND a.kind IN ('NEW_OVERDUE', 'SUSPENSION_UPCOMING', 'DELIVERY_FAILED') AND a.invoice_id IS NOT NULL) THEN
    RETURN 0;
  END IF;
  PERFORM drivy.platform_client_lock(p_client);
  UPDATE drivy.platform_commercial_alert a SET status = 'RESOLVED', resolved_at = date_trunc('milliseconds', clock_timestamp()), resolved_cause = 'OBSOLETE'
    WHERE a.client_id = p_client AND a.status = 'OPEN' AND a.kind IN ('NEW_OVERDUE', 'SUSPENSION_UPCOMING', 'DELIVERY_FAILED')
      AND a.invoice_id IS NOT NULL
      AND NOT coalesce((drivy.platform_invoice_settlement(a.invoice_id, p_today)->>'overdue')::boolean, false);
  GET DIAGNOSTICS v_closed = ROW_COUNT;
  RETURN v_closed;
END $$;
REVOKE ALL ON FUNCTION drivy.platform_settlement_close_alerts(uuid, date) FROM PUBLIC;

-- Même déclencheur, même transaction : la levée de la suspension (#461) puis la fermeture des alertes devenues fausses.
CREATE OR REPLACE FUNCTION drivy.platform_dunning_on_settlement() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,drivy AS $$
DECLARE v_today date := drivy.zurich_today();
BEGIN
  PERFORM drivy.platform_dunning_lift_if_settled(NEW.client_id, v_today);
  PERFORM drivy.platform_settlement_close_alerts(NEW.client_id, v_today);
  RETURN NULL;
END $$;
REVOKE ALL ON FUNCTION drivy.platform_dunning_on_settlement() FROM PUBLIC;
