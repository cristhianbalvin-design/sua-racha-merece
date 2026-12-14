-- Paso 61 - Eventos: inscripcion, cierre, cobro y devolucion
BEGIN;

-- Cada inscripción conserva su propia identidad para reservas y devoluciones.
ALTER TABLE public.buky_event_participants
  ADD COLUMN IF NOT EXISTS registration_id uuid NOT NULL DEFAULT pg_catalog.gen_random_uuid();

INSERT INTO public.notification_types (kind, label, description, audience, in_app_enabled, email_enabled, push_enabled, legacy, implemented) VALUES
  ('event_approved', 'Evento aprovado', 'O evento foi aprovado.', 'athlete', true, false, true, false, true),
  ('event_rejected', 'Evento recusado', 'O evento foi recusado.', 'athlete', true, false, true, false, true),
  ('event_joined', 'Inscrição confirmada', 'A inscrição no evento foi confirmada.', 'athlete', true, false, true, false, true),
  ('event_cancelled_refund', 'Inscrição cancelada', 'A inscrição foi cancelada e o valor foi devolvido.', 'athlete', true, false, true, false, true),
  ('event_closed_ok', 'Evento confirmado', 'O evento atingiu o número mínimo de participantes.', 'athlete', true, false, true, false, true),
  ('event_closed_failed_refund', 'Evento encerrado', 'O evento não atingiu o mínimo e o valor foi devolvido.', 'athlete', true, false, true, false, true)
ON CONFLICT (kind) DO NOTHING;

CREATE OR REPLACE FUNCTION public.buky_event_join(p_event uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_event public.buky_events%ROWTYPE;
  v_participant public.buky_event_participants%ROWTYPE;
  v_registration uuid := pg_catalog.gen_random_uuid();
  v_movement jsonb;
  v_balance bigint;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;
  SELECT * INTO v_event FROM public.buky_events e WHERE e.id = p_event FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_event.status <> 'published' OR pg_catalog.clock_timestamp() >= v_event.notice_closes_at
    OR pg_catalog.clock_timestamp() >= v_event.starts_at THEN RAISE EXCEPTION 'event_not_open'; END IF;
  IF v_event.creator_id = v_uid THEN RAISE EXCEPTION 'own_event'; END IF;
  SELECT * INTO v_participant FROM public.buky_event_participants p
  WHERE p.event_id = p_event AND p.user_id = v_uid;
  IF FOUND AND v_participant.status IN ('reserved', 'charged') THEN RAISE EXCEPTION 'already_joined'; END IF;
  IF (SELECT pg_catalog.count(*) FROM public.buky_event_participants p
      WHERE p.event_id = p_event AND p.status IN ('reserved', 'charged')) >= v_event.people_requested THEN
    RAISE EXCEPTION 'event_full';
  END IF;
  IF v_event.price_cents > 0 THEN
    v_movement := public.apply_wallet_movement(v_uid, -v_event.price_cents, 'event_reserve', 'event', p_event::text,
      'event:reserve:' || p_event::text || ':' || v_uid::text || ':' || v_registration::text,
      'Reserva de vaga no evento', v_uid);
    v_balance := (v_movement->>'balance_cents')::bigint;
  ELSE
    SELECT coalesce((SELECT b.balance_cents FROM public.wallet_balances b WHERE b.user_id = v_uid), 0) INTO v_balance;
  END IF;
  INSERT INTO public.buky_event_participants (event_id, user_id, status, price_cents, reserve_ledger_id, refund_ledger_id, registration_id)
  VALUES (p_event, v_uid, 'reserved', v_event.price_cents, (v_movement->>'ledger_id')::bigint, NULL, v_registration)
  ON CONFLICT (event_id, user_id) DO UPDATE SET status = 'reserved', price_cents = EXCLUDED.price_cents,
    reserve_ledger_id = EXCLUDED.reserve_ledger_id, refund_ledger_id = NULL,
    registration_id = EXCLUDED.registration_id, updated_at = pg_catalog.now();
  PERFORM public.notify_event(v_uid, 'event_joined', p_event::text || ':' || v_registration::text, 'Inscrição confirmada',
    'Sua vaga no evento foi reservada.');
  RETURN pg_catalog.jsonb_build_object('event_id', p_event, 'status', 'reserved', 'balance_cents', v_balance);
END $$;

CREATE OR REPLACE FUNCTION public.buky_event_cancel_participation(p_event uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_event public.buky_events%ROWTYPE;
  v_participant public.buky_event_participants%ROWTYPE;
  v_movement jsonb;
  v_balance bigint;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;
  SELECT * INTO v_event FROM public.buky_events e WHERE e.id = p_event FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_event.status <> 'published' OR pg_catalog.clock_timestamp() >= v_event.notice_closes_at THEN
    RAISE EXCEPTION 'event_closed';
  END IF;
  SELECT * INTO v_participant FROM public.buky_event_participants p
  WHERE p.event_id = p_event AND p.user_id = v_uid FOR UPDATE;
  IF NOT FOUND OR v_participant.status <> 'reserved' THEN RAISE EXCEPTION 'not_joined'; END IF;
  IF v_participant.price_cents > 0 THEN
    v_movement := public.apply_wallet_movement(v_uid, v_participant.price_cents, 'event_refund', 'event', p_event::text,
      'event:refund:' || p_event::text || ':' || v_uid::text || ':' || v_participant.registration_id::text,
      'Devolução da inscrição no evento', v_uid);
    v_balance := (v_movement->>'balance_cents')::bigint;
  ELSE
    SELECT coalesce((SELECT b.balance_cents FROM public.wallet_balances b WHERE b.user_id = v_uid), 0) INTO v_balance;
  END IF;
  UPDATE public.buky_event_participants SET status = 'cancelled', refund_ledger_id = (v_movement->>'ledger_id')::bigint,
    updated_at = pg_catalog.now() WHERE event_id = p_event AND user_id = v_uid;
  PERFORM public.notify_event(v_uid, 'event_cancelled_refund', p_event::text || ':' || v_participant.registration_id::text, 'Inscrição cancelada',
    'Sua inscrição foi cancelada e o valor pago foi devolvido ao seu saldo.');
  RETURN pg_catalog.jsonb_build_object('event_id', p_event, 'status', 'cancelled', 'balance_cents', v_balance);
END $$;

CREATE OR REPLACE FUNCTION public.buky_event_close_core(p_event uuid, p_by uuid, p_is_test boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_event public.buky_events%ROWTYPE;
  v_participant public.buky_event_participants%ROWTYPE;
  v_count bigint;
  v_gross bigint;
  v_creator_cents bigint;
  v_days integer;
  v_closed_at timestamptz;
  v_refunded bigint := 0;
  v_movement jsonb;
  v_result text;
BEGIN
  SELECT * INTO v_event FROM public.buky_events e WHERE e.id = p_event FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_event.status IN ('closed_ok', 'closed_failed') THEN
    RETURN pg_catalog.jsonb_build_object('event_id', p_event, 'already_closed', true);
  END IF;
  IF v_event.status <> 'published' THEN RAISE EXCEPTION 'invalid_status'; END IF;
  v_closed_at := pg_catalog.clock_timestamp();
  SELECT pg_catalog.count(*), coalesce(pg_catalog.sum(p.price_cents), 0)::bigint INTO v_count, v_gross
  FROM public.buky_event_participants p WHERE p.event_id = p_event AND p.status = 'reserved';
  IF v_count >= v_event.min_participants THEN
    v_result := 'closed_ok';
    SELECT coalesce((SELECT s.value::text::integer FROM public.app_settings s WHERE s.key = 'event_payout_days'), 7) INTO v_days;
    -- El reparto se trunca hacia abajo, sin redondear al entero más cercano.
    v_creator_cents := pg_catalog.floor(v_gross::numeric * v_event.creator_share_bps / 10000)::bigint;
    INSERT INTO public.buky_event_payouts (event_id, creator_id, gross_cents, creator_share_bps, creator_cents, platform_cents, due_at, status)
    VALUES (p_event, v_event.creator_id, v_gross, v_event.creator_share_bps, v_creator_cents,
      v_gross - v_creator_cents, v_closed_at + v_days * interval '1 day', 'pending');
    FOR v_participant IN SELECT * FROM public.buky_event_participants p
      WHERE p.event_id = p_event AND p.status = 'reserved' ORDER BY p.user_id FOR UPDATE
    LOOP
      UPDATE public.buky_event_participants SET status = 'charged', updated_at = pg_catalog.now()
      WHERE event_id = p_event AND user_id = v_participant.user_id;
      PERFORM public.notify_event(v_participant.user_id, 'event_closed_ok', p_event::text, 'Evento confirmado',
        'O evento atingiu o número mínimo de participantes e sua vaga está confirmada.');
    END LOOP;
  ELSE
    v_result := 'closed_failed';
    FOR v_participant IN SELECT * FROM public.buky_event_participants p
      WHERE p.event_id = p_event AND p.status = 'reserved' ORDER BY p.user_id FOR UPDATE
    LOOP
      v_movement := NULL;
      IF v_participant.price_cents > 0 THEN
        v_movement := public.apply_wallet_movement(v_participant.user_id, v_participant.price_cents, 'event_refund', 'event', p_event::text,
          'event:refund:' || p_event::text || ':' || v_participant.user_id::text || ':' || v_participant.registration_id::text,
          'Devolução por encerramento do evento', p_by);
      END IF;
      UPDATE public.buky_event_participants SET status = 'refunded', refund_ledger_id = (v_movement->>'ledger_id')::bigint,
        updated_at = pg_catalog.now() WHERE event_id = p_event AND user_id = v_participant.user_id;
      v_refunded := v_refunded + 1;
      PERFORM public.notify_event(v_participant.user_id, 'event_closed_failed_refund', p_event::text, 'Evento encerrado',
        'O evento não atingiu o mínimo de participantes e o valor pago foi devolvido ao seu saldo.');
    END LOOP;
  END IF;
  UPDATE public.buky_events SET status = v_result, closed_at = v_closed_at, closed_by = p_by,
    close_is_test = p_is_test, updated_at = pg_catalog.now() WHERE id = p_event;
  RETURN pg_catalog.jsonb_build_object('event_id', p_event, 'result', v_result,
    'participants', v_count, 'gross_cents', v_gross, 'refunded', v_refunded);
END $$;

CREATE OR REPLACE FUNCTION public.buky_admin_close_event_now(p_event uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  RETURN public.buky_event_close_core(p_event, auth.uid(), true);
END $$;

CREATE OR REPLACE FUNCTION public.buky_events_close_due()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_event record;
  v_count integer := 0;
BEGIN
  FOR v_event IN SELECT e.id FROM public.buky_events e
    WHERE e.status = 'published' AND e.notice_closes_at <= pg_catalog.now()
    ORDER BY e.notice_closes_at, e.id LIMIT 50 FOR UPDATE SKIP LOCKED
  LOOP
    PERFORM public.buky_event_close_core(v_event.id, NULL, false);
    v_count := v_count + 1;
  END LOOP;
  RETURN pg_catalog.jsonb_build_object('closed', v_count);
END $$;

CREATE OR REPLACE FUNCTION public.buky_event_my_participation()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;
  RETURN (SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'id', e.id, 'title', e.title, 'starts_at', e.starts_at, 'notice_closes_at', e.notice_closes_at,
    'price_cents', p.price_cents, 'status', p.status, 'event_status', e.status, 'location', e.location
  ) ORDER BY e.starts_at, e.id), '[]'::jsonb)
  FROM public.buky_event_participants p JOIN public.buky_events e ON e.id = p.event_id
  WHERE p.user_id = auth.uid());
END $$;

CREATE OR REPLACE FUNCTION public.buky_admin_review_event(p_event uuid, p_approve boolean, p_reason text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_event public.buky_events%ROWTYPE;
  v_share integer;
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  SELECT * INTO v_event FROM public.buky_events e WHERE e.id = p_event FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_event.status <> 'pending' THEN RAISE EXCEPTION 'invalid_status'; END IF;
  IF p_approve IS NULL THEN RAISE EXCEPTION 'invalid_approval'; END IF;
  IF p_approve THEN
    IF v_event.starts_at <= pg_catalog.now() OR v_event.notice_closes_at <= pg_catalog.now() THEN
      RAISE EXCEPTION 'event_in_past';
    END IF;
    SELECT coalesce((SELECT s.value::text::integer FROM public.app_settings s
      WHERE s.key = 'event_split_creator_bps'), 7000) INTO v_share;
    UPDATE public.buky_events SET status = 'published', approved_by = auth.uid(),
      approved_at = pg_catalog.now(), creator_share_bps = v_share, reject_reason = NULL,
      updated_at = pg_catalog.now() WHERE id = p_event RETURNING * INTO v_event;
    PERFORM public.notify_event(v_event.creator_id, 'event_approved', p_event::text, 'Evento aprovado',
      'Seu evento foi aprovado e está publicado.');
  ELSE
    IF p_reason IS NULL OR pg_catalog.btrim(p_reason) = '' THEN RAISE EXCEPTION 'reason_required'; END IF;
    UPDATE public.buky_events SET status = 'rejected', reject_reason = pg_catalog.btrim(p_reason),
      updated_at = pg_catalog.now() WHERE id = p_event RETURNING * INTO v_event;
    PERFORM public.notify_event(v_event.creator_id, 'event_rejected', p_event::text, 'Evento recusado',
      'Seu evento foi recusado. Motivo: ' || v_event.reject_reason);
  END IF;
  RETURN pg_catalog.jsonb_build_object('id', v_event.id, 'status', v_event.status);
END $$;

CREATE OR REPLACE FUNCTION public.buky_creator_cancel_event(p_event uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_event public.buky_events%ROWTYPE;
  v_participant public.buky_event_participants%ROWTYPE;
  v_movement jsonb;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.buky_event_creators c WHERE c.user_id = auth.uid() AND c.active) THEN
    RAISE EXCEPTION 'not_creator';
  END IF;
  SELECT * INTO v_event FROM public.buky_events e
  WHERE e.id = p_event AND e.creator_id = auth.uid() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_event.status NOT IN ('draft', 'pending', 'rejected', 'published') THEN RAISE EXCEPTION 'invalid_status'; END IF;
  IF v_event.status = 'published' THEN
    IF pg_catalog.clock_timestamp() >= v_event.notice_closes_at THEN RAISE EXCEPTION 'invalid_status'; END IF;
    FOR v_participant IN SELECT * FROM public.buky_event_participants p
      WHERE p.event_id = p_event AND p.status = 'reserved' ORDER BY p.user_id FOR UPDATE
    LOOP
      v_movement := NULL;
      IF v_participant.price_cents > 0 THEN
        v_movement := public.apply_wallet_movement(v_participant.user_id, v_participant.price_cents, 'event_refund', 'event', p_event::text,
          'event:refund:' || p_event::text || ':' || v_participant.user_id::text || ':' || v_participant.registration_id::text,
          'Devolução por cancelamento do evento', auth.uid());
      END IF;
      UPDATE public.buky_event_participants SET status = 'refunded', refund_ledger_id = (v_movement->>'ledger_id')::bigint,
        updated_at = pg_catalog.now() WHERE event_id = p_event AND user_id = v_participant.user_id;
      PERFORM public.notify_event(v_participant.user_id, 'event_cancelled_refund', p_event::text || ':' || v_participant.registration_id::text, 'Evento cancelado',
        'O evento foi cancelado e o valor pago foi devolvido ao seu saldo.');
    END LOOP;
  END IF;
  UPDATE public.buky_events SET status = 'cancelled', updated_at = pg_catalog.now()
  WHERE id = p_event RETURNING * INTO v_event;
  RETURN pg_catalog.jsonb_build_object('id', v_event.id, 'status', v_event.status);
END $$;

REVOKE ALL ON FUNCTION public.buky_event_close_core(uuid, uuid, boolean), public.buky_events_close_due()
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.buky_event_close_core(uuid, uuid, boolean), public.buky_events_close_due() TO service_role;
REVOKE ALL ON FUNCTION public.buky_event_join(uuid), public.buky_event_cancel_participation(uuid),
  public.buky_admin_close_event_now(uuid), public.buky_event_my_participation(),
  public.buky_admin_review_event(uuid, boolean, text), public.buky_creator_cancel_event(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_event_join(uuid), public.buky_event_cancel_participation(uuid),
  public.buky_admin_close_event_now(uuid), public.buky_event_my_participation(),
  public.buky_admin_review_event(uuid, boolean, text), public.buky_creator_cancel_event(uuid) TO authenticated, service_role;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'pg_cron') THEN
    IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'buky-events-close-due') THEN
      PERFORM cron.schedule('buky-events-close-due', '*/5 * * * *', 'SELECT public.buky_events_close_due()');
    END IF;
  END IF;
END $$;

COMMIT;
