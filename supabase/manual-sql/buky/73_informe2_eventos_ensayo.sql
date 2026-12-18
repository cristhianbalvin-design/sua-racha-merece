-- 73 · ENSAYO. Ejecutar completo en el SQL Editor ANTES del archivo real.
-- Aplica los cambios, crea 4 eventos de prueba con usuarios reales y saldo de prueba, y SIEMPRE termina en error
-- para deshacer todo. Resultado esperado: ERROR ... DRYRUN73_OK_ROLLED_BACK {...}. No queda ningún evento, aviso ni cobro.
BEGIN;

-- ============================================================
-- Ajustes (R10, R11, R05)
-- ============================================================
INSERT INTO public.app_settings (key, value, description) VALUES
  ('event_house_enabled', 'true'::jsonb, 'R05: el admin puede comprar participaciones de 3BUK para que un evento llegue al mínimo.'),
  ('event_house_monthly_cap_cents', '20000'::jsonb, 'R05: tope de gasto mensual de 3BUK en participaciones (centavos, hora de Brasília). 0 = sin tope.')
ON CONFLICT (key) DO NOTHING;
-- R10: 1 foto de cortesía al año para todos. R11: 3 ediciones del Patrocínio 3BUK al año.
UPDATE public.app_settings SET value = '1'::jsonb, updated_at = now() WHERE key = 'free_photos_premium_per_year';
UPDATE public.app_settings SET value = '3'::jsonb, updated_at = now() WHERE key = 'sponsor3buk_editions_per_year';

-- ============================================================
-- Columnas nuevas de eventos (R04, R07) y plazas de 3BUK (R05)
-- ============================================================
ALTER TABLE public.buky_events ADD COLUMN IF NOT EXISTS lat double precision;
ALTER TABLE public.buky_events ADD COLUMN IF NOT EXISTS lon double precision;
ALTER TABLE public.buky_events ADD COLUMN IF NOT EXISTS started_at timestamptz;
ALTER TABLE public.buky_events ADD COLUMN IF NOT EXISTS finished_at timestamptz;
DO $c$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'buky_events_point_check') THEN
    ALTER TABLE public.buky_events ADD CONSTRAINT buky_events_point_check CHECK (
      (lat IS NULL AND lon IS NULL) OR (lat BETWEEN -90 AND 90 AND lon BETWEEN -180 AND 180));
  END IF;
END $c$;

CREATE TABLE IF NOT EXISTS public.buky_event_house_spots (
  event_id uuid PRIMARY KEY REFERENCES public.buky_events(id) ON DELETE CASCADE,
  spots integer NOT NULL CHECK (spots > 0),
  amount_cents bigint NOT NULL CHECK (amount_cents >= 0),
  created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.buky_event_house_spots ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.buky_event_house_spots FROM anon, authenticated;

-- Plazas de 3BUK de un evento (0 si no hay).
CREATE OR REPLACE FUNCTION public.buky_event_house_count(p_event uuid)
RETURNS integer LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
  SELECT coalesce((SELECT h.spots FROM public.buky_event_house_spots h WHERE h.event_id = p_event), 0)
$f$;
REVOKE ALL ON FUNCTION public.buky_event_house_count(uuid) FROM PUBLIC, anon, authenticated;

-- «Niterói – RJ» a partir del código IBGE de la ciudad.
CREATE OR REPLACE FUNCTION public.buky_city_label(p_city integer)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $f$
  SELECT coalesce((SELECT jsonb_build_object('city', c.name, 'uf', s.uf)
    FROM public.br_cities c LEFT JOIN public.br_states s ON s.code = c.state_code WHERE c.code = p_city),
    jsonb_build_object('city', NULL, 'uf', NULL))
$f$;
REVOKE ALL ON FUNCTION public.buky_city_label(integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_city_label(integer) TO authenticated;

-- ============================================================
-- Tipos de aviso nuevos
-- ============================================================
INSERT INTO public.notification_types (kind, label, description, audience, in_app_enabled, email_enabled, push_enabled, legacy, implemented) VALUES
  ('event_org_min_reached', 'Organizador: mínimo atingido', 'O evento do organizador atingiu o mínimo de participantes.', 'athlete', true, false, true, false, true),
  ('event_org_sold_out', 'Organizador: evento esgotado', 'O evento do organizador ficou sem vagas.', 'athlete', true, false, true, false, true),
  ('event_org_min_alert', 'Organizador: faltam inscrições', 'Faltam inscrições para o mínimo antes do fim do prazo.', 'athlete', true, false, true, false, true),
  ('event_org_house_spots', 'Organizador: vagas da 3BUK', 'A 3BUK comprou participações para o evento chegar ao mínimo.', 'athlete', true, false, true, false, true),
  ('event_started', 'Evento iniciado', 'O organizador avisou que o evento começou.', 'athlete', true, false, true, false, true),
  ('event_finished', 'Evento finalizado', 'O organizador avisou que o evento terminou.', 'athlete', true, false, true, false, true),
  ('event_almost_min', 'Evento perto do mínimo', 'Um evento da sua cidade precisa de poucas inscrições para acontecer.', 'athlete', true, false, true, false, true),
  ('event_admin_below_min', 'Evento abaixo do mínimo', 'Evento a 24 h do fim do prazo sem atingir o mínimo.', 'admin', true, false, true, false, true)
ON CONFLICT (kind) DO NOTHING;

-- ============================================================
-- R03: avisos al organizador al llegar al mínimo y al agotarse (igual que la versión vigente + avisos)
-- ============================================================
CREATE OR REPLACE FUNCTION public.buky_event_join(p_event uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_event public.buky_events%ROWTYPE;
  v_participant public.buky_event_participants%ROWTYPE;
  v_registration uuid := pg_catalog.gen_random_uuid();
  v_movement jsonb;
  v_balance bigint;
  v_real bigint;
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
  -- 67: aviso al organizador, uno por inscripción.
  PERFORM public.notify_event(v_event.creator_id, 'event_org_joined', p_event::text || ':' || v_registration::text, 'Nova inscrição',
    public.buky_event_participant_name(v_uid) || ' confirmou presença em ' || v_event.title || '.');
  -- 73 (R03): mínimo alcanzado y evento agotado, una sola vez por evento.
  SELECT pg_catalog.count(*) INTO v_real FROM public.buky_event_participants p
  WHERE p.event_id = p_event AND p.status IN ('reserved', 'charged');
  IF v_real + public.buky_event_house_count(p_event) >= v_event.min_participants THEN
    PERFORM public.notify_event(v_event.creator_id, 'event_org_min_reached', p_event::text, 'Mínimo atingido',
      v_event.title || ' atingiu o mínimo de ' || v_event.min_participants::text
      || CASE WHEN v_event.min_participants = 1 THEN ' participante' ELSE ' participantes' END || ': o evento vai acontecer.');
  END IF;
  IF v_real >= v_event.people_requested THEN
    PERFORM public.notify_event(v_event.creator_id, 'event_org_sold_out', p_event::text, 'Evento esgotado',
      v_event.title || ' está esgotado (' || v_real::text || ' de ' || v_event.people_requested::text || ', 100%).');
  END IF;
  RETURN pg_catalog.jsonb_build_object('event_id', p_event, 'status', 'reserved', 'balance_cents', v_balance);
END $function$;

-- ============================================================
-- R05: el cierre cuenta las plazas de 3BUK (igual que la versión vigente + plazas de 3BUK)
-- ============================================================
CREATE OR REPLACE FUNCTION public.buky_event_close_core(p_event uuid, p_by uuid, p_is_test boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
  v_event public.buky_events%ROWTYPE;
  v_participant public.buky_event_participants%ROWTYPE;
  v_count bigint;
  v_gross bigint;
  v_house integer;
  v_house_cents bigint;
  v_total bigint;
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
  -- 73: las plazas que compró 3BUK cuentan para el mínimo y el organizador cobra su parte por ellas.
  SELECT coalesce(h.spots, 0), coalesce(h.amount_cents, 0) INTO v_house, v_house_cents
  FROM (SELECT 1) one LEFT JOIN public.buky_event_house_spots h ON h.event_id = p_event;
  v_total := v_count + v_house;
  IF v_total >= v_event.min_participants THEN
    v_result := 'closed_ok';
    v_gross := v_gross + v_house_cents;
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
  -- 67: aviso al organizador del resultado del cierre (un evento se cierra una sola vez).
  IF v_result = 'closed_ok' THEN
    PERFORM public.notify_event(v_event.creator_id, 'event_org_closed_ok', p_event::text, 'Evento confirmado',
      v_event.title || ' atingiu o mínimo e está confirmado com ' || v_total::text
      || CASE WHEN v_total = 1 THEN ' participante.' ELSE ' participantes.' END);
  ELSE
    PERFORM public.notify_event(v_event.creator_id, 'event_org_closed_failed', p_event::text, 'Evento não atingiu o mínimo',
      v_event.title || ' foi encerrado com ' || v_total::text || ' de ' || v_event.min_participants::text
      || CASE WHEN v_event.min_participants = 1 THEN ' inscrição necessária.' ELSE ' inscrições necessárias.' END
      || CASE WHEN v_gross > 0 THEN ' O valor foi devolvido aos inscritos.' ELSE '' END);
  END IF;
  RETURN pg_catalog.jsonb_build_object('event_id', p_event, 'result', v_result,
    'participants', v_count, 'house_spots', v_house, 'gross_cents', v_gross, 'refunded', v_refunded);
END $function$;

-- ============================================================
-- R05: 3BUK compra participaciones (solo admin)
-- ============================================================
CREATE OR REPLACE FUNCTION public.buky_admin_house_buy_spots(p_event uuid, p_spots integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
  v_event public.buky_events%ROWTYPE;
  v_real bigint;
  v_house integer;
  v_missing integer;
  v_amount bigint;
  v_cap bigint;
  v_month_start timestamptz;
  v_spent bigint;
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF public.buky_setting_text('event_house_enabled', 'true') <> 'true' THEN RAISE EXCEPTION 'house_disabled'; END IF;
  IF p_spots IS NULL OR p_spots < 1 THEN RAISE EXCEPTION 'invalid_spots'; END IF;
  SELECT * INTO v_event FROM public.buky_events e WHERE e.id = p_event FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_event.status <> 'published' OR pg_catalog.clock_timestamp() >= v_event.notice_closes_at THEN
    RAISE EXCEPTION 'event_not_open';
  END IF;
  SELECT pg_catalog.count(*) INTO v_real FROM public.buky_event_participants p
  WHERE p.event_id = p_event AND p.status IN ('reserved', 'charged');
  v_house := public.buky_event_house_count(p_event);
  v_missing := greatest(v_event.min_participants - v_real - v_house, 0)::integer;
  IF v_missing = 0 THEN RAISE EXCEPTION 'min_already_reached'; END IF;
  IF p_spots > v_missing THEN RAISE EXCEPTION 'too_many_spots'; END IF;
  v_amount := v_event.price_cents * p_spots;
  -- Tope mensual (mes de Brasília); 0 = sin tope.
  v_cap := coalesce(public.buky_setting_num('event_house_monthly_cap_cents', 0)::bigint, 0);
  v_month_start := (pg_catalog.date_trunc('month', pg_catalog.now() AT TIME ZONE public.buky_tz())) AT TIME ZONE public.buky_tz();
  SELECT coalesce(pg_catalog.sum(h.amount_cents), 0)::bigint INTO v_spent FROM public.buky_event_house_spots h WHERE h.updated_at >= v_month_start;
  IF v_cap > 0 AND v_spent + v_amount > v_cap THEN RAISE EXCEPTION 'house_cap_reached'; END IF;
  INSERT INTO public.buky_event_house_spots (event_id, spots, amount_cents, created_by)
  VALUES (p_event, p_spots, v_amount, auth.uid())
  ON CONFLICT (event_id) DO UPDATE SET spots = public.buky_event_house_spots.spots + EXCLUDED.spots,
    amount_cents = public.buky_event_house_spots.amount_cents + EXCLUDED.amount_cents,
    created_by = EXCLUDED.created_by, updated_at = pg_catalog.now();
  PERFORM public.notify_event(v_event.creator_id, 'event_org_house_spots',
    p_event::text || ':' || extract(epoch FROM pg_catalog.clock_timestamp())::text, 'A 3BUK comprou vagas',
    'A 3BUK comprou ' || p_spots::text || CASE WHEN p_spots = 1 THEN ' participação' ELSE ' participações' END
    || ' para que ' || v_event.title || ' aconteça.');
  IF v_real + v_house + p_spots >= v_event.min_participants THEN
    PERFORM public.notify_event(v_event.creator_id, 'event_org_min_reached', p_event::text, 'Mínimo atingido',
      v_event.title || ' atingiu o mínimo de ' || v_event.min_participants::text
      || CASE WHEN v_event.min_participants = 1 THEN ' participante' ELSE ' participantes' END || ': o evento vai acontecer.');
  END IF;
  RETURN pg_catalog.jsonb_build_object('event_id', p_event, 'house_spots', v_house + p_spots,
    'amount_cents', v_amount, 'month_spent_cents', v_spent + v_amount, 'month_cap_cents', v_cap);
END $function$;
REVOKE ALL ON FUNCTION public.buky_admin_house_buy_spots(uuid, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_admin_house_buy_spots(uuid, integer) TO authenticated;

-- ============================================================
-- R04: «Evento iniciado» y «Evento finalizado» (solo el organizador)
-- ============================================================
CREATE OR REPLACE FUNCTION public.buky_creator_mark_event(p_event uuid, p_stage text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
  v_event public.buky_events%ROWTYPE;
  v_now timestamptz := pg_catalog.clock_timestamp();
  v_user uuid;
  v_notified integer := 0;
BEGIN
  IF p_stage IS NULL OR p_stage NOT IN ('started', 'finished') THEN RAISE EXCEPTION 'invalid_stage'; END IF;
  SELECT * INTO v_event FROM public.buky_events e WHERE e.id = p_event AND e.creator_id = auth.uid() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_event.status NOT IN ('published', 'closed_ok') THEN RAISE EXCEPTION 'event_not_active'; END IF;
  -- Solo el día del evento: desde 2 h antes del inicio hasta 12 h después del término.
  IF v_now < v_event.starts_at - interval '2 hours' OR v_now > v_event.ends_at + interval '12 hours' THEN
    RAISE EXCEPTION 'not_event_time';
  END IF;
  IF p_stage = 'started' THEN
    IF v_event.started_at IS NOT NULL THEN RAISE EXCEPTION 'already_started'; END IF;
    UPDATE public.buky_events SET started_at = v_now, updated_at = pg_catalog.now() WHERE id = p_event;
  ELSE
    IF v_event.finished_at IS NOT NULL THEN RAISE EXCEPTION 'already_finished'; END IF;
    UPDATE public.buky_events SET started_at = coalesce(started_at, v_now), finished_at = v_now, updated_at = pg_catalog.now() WHERE id = p_event;
  END IF;
  FOR v_user IN SELECT p.user_id FROM public.buky_event_participants p
    WHERE p.event_id = p_event AND p.status IN ('reserved', 'charged') ORDER BY p.user_id
  LOOP
    IF p_stage = 'started' THEN
      PERFORM public.notify_event(v_user, 'event_started', p_event::text, 'Evento iniciado',
        v_event.title || ' começou' || CASE WHEN nullif(pg_catalog.btrim(v_event.location), '') IS NOT NULL THEN ' em ' || pg_catalog.btrim(v_event.location) ELSE '' END || '.');
    ELSE
      PERFORM public.notify_event(v_user, 'event_finished', p_event::text, 'Evento finalizado',
        v_event.title || ' terminou. Obrigado por participar!');
    END IF;
    v_notified := v_notified + 1;
  END LOOP;
  RETURN pg_catalog.jsonb_build_object('id', p_event, 'stage', p_stage, 'notified', v_notified);
END $function$;
REVOKE ALL ON FUNCTION public.buky_creator_mark_event(uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_creator_mark_event(uuid, text) TO authenticated;

-- ============================================================
-- R07: punto en el mapa (solo el organizador, antes del cierre)
-- ============================================================
CREATE OR REPLACE FUNCTION public.buky_creator_set_event_point(p_event uuid, p_lat double precision, p_lon double precision)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_event public.buky_events%ROWTYPE;
BEGIN
  SELECT * INTO v_event FROM public.buky_events e WHERE e.id = p_event AND e.creator_id = auth.uid() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_event.status NOT IN ('draft', 'rejected', 'pending', 'published')
     OR (v_event.status = 'published' AND pg_catalog.clock_timestamp() >= v_event.notice_closes_at) THEN
    RAISE EXCEPTION 'event_locked';
  END IF;
  IF (p_lat IS NULL) <> (p_lon IS NULL) OR (p_lat IS NOT NULL AND (p_lat NOT BETWEEN -90 AND 90 OR p_lon NOT BETWEEN -180 AND 180)) THEN
    RAISE EXCEPTION 'invalid_point';
  END IF;
  UPDATE public.buky_events SET lat = p_lat, lon = p_lon, updated_at = pg_catalog.now() WHERE id = p_event;
  RETURN pg_catalog.jsonb_build_object('id', p_event, 'lat', p_lat, 'lon', p_lon);
END $function$;
REVOKE ALL ON FUNCTION public.buky_creator_set_event_point(uuid, double precision, double precision) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_creator_set_event_point(uuid, double precision, double precision) TO authenticated;

-- ============================================================
-- Listas con los campos nuevos (iguales a las vigentes + lat, lon, started_at, finished_at, ciudad)
-- ============================================================
CREATE OR REPLACE FUNCTION public.buky_list_published_events(p_city_code text DEFAULT NULL::text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;
  RETURN (SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'id', e.id, 'title', e.title, 'description', e.description, 'location', e.location,
    'city_code', e.city_code, 'starts_at', e.starts_at, 'ends_at', e.ends_at,
    'notice_closes_at', e.notice_closes_at, 'price_cents', e.price_cents,
    'people_requested', e.people_requested, 'min_participants', e.min_participants,
    'creator_name', c.display_name, 'creator_kind', c.kind, 'participants', counts.participants,
    'spots_left', greatest(e.people_requested::bigint - counts.participants, 0),
    'i_joined', counts.i_joined, 'lat', e.lat, 'lon', e.lon
  ) ORDER BY e.starts_at, e.id), '[]'::jsonb)
  FROM public.buky_events e JOIN public.buky_event_creators c ON c.user_id = e.creator_id
  CROSS JOIN LATERAL (SELECT pg_catalog.count(*) AS participants,
    coalesce(pg_catalog.bool_or(p.user_id = auth.uid()), false) AS i_joined
    FROM public.buky_event_participants p
    WHERE p.event_id = e.id AND p.status IN ('reserved', 'charged')) counts
  WHERE e.status = 'published' AND e.starts_at > pg_catalog.now()
    AND e.notice_closes_at > pg_catalog.now()
    AND (p_city_code IS NULL OR e.city_code = p_city_code::integer));
END $function$;

CREATE OR REPLACE FUNCTION public.buky_my_creator_events()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.buky_event_creators c WHERE c.user_id = auth.uid() AND c.active) THEN
    RAISE EXCEPTION 'not_creator';
  END IF;
  RETURN (SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'id', e.id, 'title', e.title, 'description', e.description, 'location', e.location,
    'city_code', e.city_code, 'starts_at', e.starts_at, 'ends_at', e.ends_at,
    'notice_closes_at', e.notice_closes_at, 'price_cents', e.price_cents,
    'people_requested', e.people_requested, 'min_participants', e.min_participants,
    'status', e.status, 'reject_reason', e.reject_reason, 'creator_share_bps', e.creator_share_bps,
    'created_at', e.created_at, 'updated_at', e.updated_at,
    'participants', (SELECT pg_catalog.count(*) FROM public.buky_event_participants p
      WHERE p.event_id = e.id AND p.status IN ('reserved', 'charged')),
    'house_spots', public.buky_event_house_count(e.id),
    'lat', e.lat, 'lon', e.lon, 'started_at', e.started_at, 'finished_at', e.finished_at
  ) ORDER BY e.starts_at DESC, e.id), '[]'::jsonb)
  FROM public.buky_events e WHERE e.creator_id = auth.uid());
END $function$;

CREATE OR REPLACE FUNCTION public.buky_admin_list_events(p_status text DEFAULT NULL::text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  RETURN (SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'id', e.id, 'creator_id', e.creator_id, 'title', e.title, 'description', e.description,
    'location', e.location, 'city_code', e.city_code, 'starts_at', e.starts_at, 'ends_at', e.ends_at,
    'notice_closes_at', e.notice_closes_at, 'price_cents', e.price_cents,
    'people_requested', e.people_requested, 'min_participants', e.min_participants,
    'status', e.status, 'creator_share_bps', e.creator_share_bps, 'approved_by', e.approved_by,
    'approved_at', e.approved_at, 'reject_reason', e.reject_reason, 'closed_at', e.closed_at,
    'closed_by', e.closed_by, 'close_is_test', e.close_is_test, 'created_at', e.created_at,
    'updated_at', e.updated_at, 'creator_name', c.display_name, 'creator_kind', c.kind,
    'participants', (SELECT pg_catalog.count(*) FROM public.buky_event_participants p
      WHERE p.event_id = e.id AND p.status IN ('reserved', 'charged')),
    'house_spots', coalesce(h.spots, 0), 'house_cents', coalesce(h.amount_cents, 0),
    'lat', e.lat, 'lon', e.lon, 'started_at', e.started_at, 'finished_at', e.finished_at
  ) ORDER BY (e.status = 'pending') DESC, e.starts_at, e.id), '[]'::jsonb)
  FROM public.buky_events e JOIN public.buky_event_creators c ON c.user_id = e.creator_id
  LEFT JOIN public.buky_event_house_spots h ON h.event_id = e.id
  WHERE p_status IS NULL OR e.status = p_status);
END $function$;

-- R08: iniciales, alias y ciudad de cada inscrito (sin nombre completo).
CREATE OR REPLACE FUNCTION public.buky_creator_event_participants(p_event uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF auth.uid() IS NULL OR NOT (
    EXISTS (SELECT 1 FROM public.buky_events e WHERE e.id = p_event AND e.creator_id = auth.uid())
    OR coalesce(public.is_admin(), false)
  ) THEN RAISE EXCEPTION 'forbidden'; END IF;
  RETURN (SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'name', public.buky_event_participant_name(p.user_id), 'avatar_url', u.avatar_url, 'status', p.status,
    'initials', public.buky_initials(u.name),
    'alias', nullif(pg_catalog.btrim(u.nickname), ''),
    'city', public.buky_city_label(u.city_code)->>'city', 'uf', public.buky_city_label(u.city_code)->>'uf'
  ) ORDER BY p.created_at, p.user_id), '[]'::jsonb)
  FROM public.buky_event_participants p JOIN public.users u ON u.id = p.user_id
  WHERE p.event_id = p_event AND p.status IN ('reserved', 'charged'));
END $function$;

-- R09: ciudad y estado de cada persona en el ranking, y la ciudad que se está viendo.
CREATE OR REPLACE FUNCTION public.buky_ranking_monthly(p_scope text DEFAULT 'city'::text, p_limit integer DEFAULT NULL::integer)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
 v_uid uuid := auth.uid(); v_cycle record; v_city integer; v_limit integer; v_items jsonb; v_me jsonb; v_total integer;
BEGIN
 IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
 IF p_scope IS NULL OR p_scope NOT IN ('city', 'brazil') THEN RAISE EXCEPTION 'invalid_scope' USING ERRCODE = '22023'; END IF;
 SELECT * INTO v_cycle FROM public.buky_month_cycle(now());
 IF v_cycle.state = 'open' AND EXISTS (SELECT 1 FROM public.buky_ranking_cycles cy WHERE cy.cycle_start = v_cycle.cycle_start) THEN
   v_cycle.state := 'frozen';
 END IF;
 SELECT coalesce((SELECT s.city_code FROM public.buky_ranking_sends s WHERE s.cycle_start = v_cycle.cycle_start AND s.user_id = v_uid ORDER BY s.created_at, s.id LIMIT 1),
                 (SELECT u.city_code FROM public.users u WHERE u.id = v_uid)) INTO v_city;
 v_limit := least(greatest(coalesce(p_limit, public.buky_setting_num('ranking_list_default', 30)::integer), 1),
                  greatest(1, least(50, public.buky_setting_num('ranking_list_max', 50)::integer)));
 WITH source AS (
   SELECT r.user_id, r.city_code, r.bukys, r.days_done, r.month_days, r.multiplier, r.score, r.first_sent_at, r.premium
   FROM public.buky_ranking_results r WHERE r.cycle_start = v_cycle.cycle_start
   UNION ALL
   SELECT c.* FROM public.buky_ranking_candidates(v_cycle.cycle_start, least(now(), v_cycle.closes_at)) c
   WHERE NOT EXISTS (SELECT 1 FROM public.buky_ranking_cycles cy WHERE cy.cycle_start = v_cycle.cycle_start)
 ), ranked AS (
   SELECT s.*, row_number() OVER (ORDER BY s.score DESC, s.days_done DESC, s.first_sent_at, s.user_id) AS pos
   FROM source s WHERE p_scope = 'brazil' OR s.city_code = v_city
 ), display AS (
   SELECT r.*, u.name, u.nickname, u.avatar_url, ci.name AS city_name, st.uf AS city_uf
   FROM ranked r JOIN public.users u ON u.id = r.user_id
   LEFT JOIN public.br_cities ci ON ci.code = r.city_code LEFT JOIN public.br_states st ON st.code = ci.state_code
 )
 SELECT (SELECT count(*)::integer FROM display),
   coalesce((SELECT jsonb_agg(jsonb_build_object('pos', x.pos, 'initials', public.buky_initials(x.name),
     'nickname', x.nickname, 'avatar_url', x.avatar_url, 'bukys', x.bukys, 'score', x.score,
     'days_done', x.days_done, 'month_days', x.month_days, 'multiplier', x.multiplier,
     'premium', x.premium, 'me', x.user_id = v_uid, 'city', x.city_name, 'uf', x.city_uf) ORDER BY x.pos)
     FROM display x WHERE x.pos <= v_limit OR x.user_id = v_uid), '[]'::jsonb),
   (SELECT jsonb_build_object('pos', x.pos, 'bukys', x.bukys, 'score', x.score, 'days_done', x.days_done,
      'month_days', x.month_days, 'multiplier', x.multiplier, 'premium', x.premium) FROM display x WHERE x.user_id = v_uid)
 INTO v_total, v_items, v_me;
 RETURN jsonb_build_object('cycle_start', v_cycle.cycle_start, 'cycle_end', v_cycle.cycle_end,
   'state', v_cycle.state, 'closes_at', v_cycle.closes_at, 'resumes_at', v_cycle.resumes_at,
   'scope', p_scope, 'city_code', v_city, 'city_name', public.buky_city_label(v_city)->>'city',
   'city_uf', public.buky_city_label(v_city)->>'uf',
   'limit', v_limit, 'total', v_total, 'items', v_items, 'me', v_me);
END $function$;

-- ============================================================
-- R06: alertas antes del cierre para llegar al mínimo (cron cada 15 min)
-- ============================================================
CREATE OR REPLACE FUNCTION public.buky_events_min_alerts()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
  v_event record;
  v_user uuid;
  v_missing integer;
  v_alerts integer := 0;
  v_when text;
BEGIN
  FOR v_event IN
    SELECT e.*, (SELECT pg_catalog.count(*) FROM public.buky_event_participants p
                 WHERE p.event_id = e.id AND p.status IN ('reserved', 'charged'))::integer
                + public.buky_event_house_count(e.id) AS total
    FROM public.buky_events e
    WHERE e.status = 'published' AND e.notice_closes_at > pg_catalog.now()
      AND e.notice_closes_at <= pg_catalog.now() + interval '48 hours'
  LOOP
    v_missing := v_event.min_participants - v_event.total;
    CONTINUE WHEN v_missing <= 0;
    v_when := pg_catalog.to_char(v_event.notice_closes_at AT TIME ZONE public.buky_tz(), 'DD/MM "às" HH24:MI');
    -- 48 h: solo si todavía faltan más de 24 h (si no, va directo el de 24 h).
    IF v_event.notice_closes_at > pg_catalog.now() + interval '24 hours' THEN
      PERFORM public.notify_event(v_event.creator_id, 'event_org_min_alert', v_event.id::text || ':48h', 'Faltam inscrições',
        'Faltam ' || v_missing::text || CASE WHEN v_missing = 1 THEN ' pessoa' ELSE ' pessoas' END
        || ' para o mínimo de ' || v_event.title || '. As inscrições fecham ' || v_when || '. Compartilhe o evento!');
      v_alerts := v_alerts + 1;
    ELSE
      PERFORM public.notify_event(v_event.creator_id, 'event_org_min_alert', v_event.id::text || ':24h', 'Faltam inscrições',
        'Faltam ' || v_missing::text || CASE WHEN v_missing = 1 THEN ' pessoa' ELSE ' pessoas' END
        || ' para o mínimo de ' || v_event.title || '. As inscrições fecham ' || v_when || '. Compartilhe o evento!');
      -- Administradores: decidir si 3BUK compra participaciones (R05).
      FOR v_user IN SELECT u.id FROM public.users u WHERE u.role = 'ADMIN' LOOP
        PERFORM public.notify_event(v_user, 'event_admin_below_min', v_event.id::text, 'Evento abaixo do mínimo',
          v_event.title || ': faltam ' || v_missing::text || ' de ' || v_event.min_participants::text
          || ' inscrições. Fecha ' || v_when || '.');
      END LOOP;
      -- Ciudad: nuevo aviso cuando falta poco (hasta 2 personas), sin el organizador ni los inscritos.
      IF v_missing <= 2 AND v_event.city_code IS NOT NULL THEN
        FOR v_user IN SELECT u.id FROM public.users u
          WHERE u.city_code = v_event.city_code AND u.id <> v_event.creator_id
            AND NOT EXISTS (SELECT 1 FROM public.buky_event_participants p WHERE p.event_id = v_event.id AND p.user_id = u.id
                            AND p.status IN ('reserved', 'charged'))
        LOOP
          PERFORM public.notify_event(v_user, 'event_almost_min', v_event.id::text, 'Falta pouco para confirmar',
            CASE WHEN v_missing = 1 THEN 'Falta 1 inscrição' ELSE 'Faltam ' || v_missing::text || ' inscrições' END
            || ' para confirmar ' || v_event.title || ' · '
            || pg_catalog.to_char(v_event.starts_at AT TIME ZONE public.buky_tz(), 'DD/MM "às" HH24:MI') || '.');
        END LOOP;
      END IF;
      v_alerts := v_alerts + 1;
    END IF;
  END LOOP;
  RETURN pg_catalog.jsonb_build_object('alerts', v_alerts);
END $function$;
REVOKE ALL ON FUNCTION public.buky_events_min_alerts() FROM PUBLIC, anon, authenticated;

DO $cron$
BEGIN
  IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'buky-events-min-alerts') THEN
    PERFORM cron.unschedule('buky-events-min-alerts');
  END IF;
  PERFORM cron.schedule('buky-events-min-alerts', '*/15 * * * *', 'SELECT public.buky_events_min_alerts()');
END $cron$;

-- ============================================================
-- R10, R11, R05: ajustes editables desde el admin
-- ============================================================
CREATE OR REPLACE FUNCTION public.buky_admin_get_program_settings()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_month_start timestamptz;
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  v_month_start := (pg_catalog.date_trunc('month', pg_catalog.now() AT TIME ZONE public.buky_tz())) AT TIME ZONE public.buky_tz();
  RETURN pg_catalog.jsonb_build_object(
    'sponsor_editions_per_year', public.buky_setting_num('sponsor3buk_editions_per_year', 3)::integer,
    'free_photos_freemium', public.buky_setting_num('free_photos_freemium_per_year', 1)::integer,
    'free_photos_premium', public.buky_setting_num('free_photos_premium_per_year', 1)::integer,
    'house_enabled', public.buky_setting_text('event_house_enabled', 'true') = 'true',
    'house_monthly_cap_cents', public.buky_setting_num('event_house_monthly_cap_cents', 0)::bigint,
    'house_month_spent_cents', (SELECT coalesce(pg_catalog.sum(h.amount_cents), 0)::bigint FROM public.buky_event_house_spots h WHERE h.updated_at >= v_month_start),
    'house_month_spots', (SELECT coalesce(pg_catalog.sum(h.spots), 0)::bigint FROM public.buky_event_house_spots h WHERE h.updated_at >= v_month_start));
END $function$;
REVOKE ALL ON FUNCTION public.buky_admin_get_program_settings() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_admin_get_program_settings() TO authenticated;

CREATE OR REPLACE FUNCTION public.buky_admin_set_program_settings(p_sponsor_editions integer, p_free_freemium integer,
  p_free_premium integer, p_house_enabled boolean, p_house_cap_cents bigint)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF p_sponsor_editions IS NULL OR p_sponsor_editions NOT BETWEEN 1 AND 12 THEN RAISE EXCEPTION 'invalid_editions'; END IF;
  IF p_free_freemium IS NULL OR p_free_freemium NOT BETWEEN 0 AND 20 OR p_free_premium IS NULL OR p_free_premium NOT BETWEEN 0 AND 20 THEN
    RAISE EXCEPTION 'invalid_free_photos';
  END IF;
  IF p_house_enabled IS NULL OR p_house_cap_cents IS NULL OR p_house_cap_cents NOT BETWEEN 0 AND 100000000 THEN
    RAISE EXCEPTION 'invalid_house';
  END IF;
  INSERT INTO public.app_settings (key, value, updated_at) VALUES
    ('sponsor3buk_editions_per_year', pg_catalog.to_jsonb(p_sponsor_editions), now()),
    ('free_photos_freemium_per_year', pg_catalog.to_jsonb(p_free_freemium), now()),
    ('free_photos_premium_per_year', pg_catalog.to_jsonb(p_free_premium), now()),
    ('event_house_enabled', pg_catalog.to_jsonb(p_house_enabled), now()),
    ('event_house_monthly_cap_cents', pg_catalog.to_jsonb(p_house_cap_cents), now())
  ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = EXCLUDED.updated_at;
  RETURN public.buky_admin_get_program_settings();
END $function$;
REVOKE ALL ON FUNCTION public.buky_admin_set_program_settings(integer, integer, integer, boolean, bigint) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_admin_set_program_settings(integer, integer, integer, boolean, bigint) TO authenticated;

DO $dry$
DECLARE
  v_admin uuid; v_creator uuid; v_a uuid; v_b uuid; v_city integer;
  e1 uuid; e2 uuid; e3 uuid; e4 uuid; v_res jsonb; v_n integer; v_checks integer := 0; v_payout record;
BEGIN
  SELECT u.id INTO v_admin FROM public.users u WHERE u.role = 'ADMIN' ORDER BY u.id LIMIT 1;
  SELECT c.user_id INTO v_creator FROM public.buky_event_creators c JOIN public.users u ON u.id = c.user_id
   WHERE c.active AND u.role <> 'ADMIN' ORDER BY c.user_id LIMIT 1;
  SELECT u.city_code INTO v_city FROM public.users u WHERE u.id = v_creator;
  v_city := coalesce(v_city, (SELECT u.city_code FROM public.users u WHERE u.city_code IS NOT NULL GROUP BY u.city_code ORDER BY count(*) DESC LIMIT 1));
  SELECT u.id INTO v_a FROM public.users u WHERE u.role <> 'ADMIN' AND u.id <> v_creator AND u.city_code IS NOT NULL ORDER BY u.id LIMIT 1;
  SELECT u.id INTO v_b FROM public.users u WHERE u.role <> 'ADMIN' AND u.id NOT IN (v_creator, v_a) AND u.city_code IS NOT NULL ORDER BY u.id LIMIT 1;
  IF v_admin IS NULL OR v_creator IS NULL OR v_a IS NULL OR v_b IS NULL THEN RAISE EXCEPTION 'DRYRUN73_FAIL sin datos'; END IF;
  PERFORM public.apply_wallet_movement(v_a, 5000, 'admin_adjustment', 'dryrun', '73', 'dryrun73:a', NULL);
  PERFORM public.apply_wallet_movement(v_b, 5000, 'admin_adjustment', 'dryrun', '73', 'dryrun73:b', NULL);

  -- Ajustes R10 / R11.
  IF public.buky_setting_num('free_photos_premium_per_year', 0) <> 1 OR public.buky_setting_num('sponsor3buk_editions_per_year', 0) <> 3 THEN RAISE EXCEPTION 'DRYRUN73_FAIL ajustes'; END IF;
  v_checks := v_checks + 1;

  -- R03: e1 con mínimo 2 y 2 vagas.
  INSERT INTO public.buky_events (creator_id, title, location, city_code, starts_at, ends_at, notice_closes_at, price_cents, people_requested, min_participants, status, creator_share_bps)
  VALUES (v_creator, 'Ensaio 73 A', 'Icaraí', v_city, now() + interval '3 days', now() + interval '3 days 2 hours', now() + interval '2 days', 1000, 2, 2, 'published', 7000) RETURNING id INTO e1;
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM public.buky_event_join(e1);
  IF EXISTS (SELECT 1 FROM public.notifications WHERE user_id = v_creator AND type = 'event_org_min_reached' AND created_at >= transaction_timestamp()) THEN RAISE EXCEPTION 'DRYRUN73_FAIL mínimo antes de tiempo'; END IF;
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_b::text, true);
  PERFORM public.buky_event_join(e1);
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = v_creator AND type = 'event_org_min_reached' AND created_at >= transaction_timestamp())
     OR NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = v_creator AND type = 'event_org_sold_out' AND message LIKE '%(2 de 2, 100%%).' AND created_at >= transaction_timestamp()) THEN
    RAISE EXCEPTION 'DRYRUN73_FAIL avisos mínimo/esgotado';
  END IF;
  v_checks := v_checks + 2;

  -- R08: datos de los inscritos (como organizador).
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_creator::text, true);
  v_res := public.buky_creator_event_participants(e1);
  IF jsonb_array_length(v_res) <> 2 OR NOT (v_res->0 ? 'initials') OR NOT (v_res->0 ? 'uf') THEN RAISE EXCEPTION 'DRYRUN73_FAIL inscritos %', v_res; END IF;
  v_checks := v_checks + 1;

  -- R07: punto en el mapa.
  v_res := public.buky_creator_set_event_point(e1, -22.9, -43.1);
  BEGIN PERFORM public.buky_creator_set_event_point(e1, 95, 0); RAISE EXCEPTION 'DRYRUN73_FAIL punto inválido';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'invalid_point' THEN RAISE; END IF; END;
  IF (SELECT lat FROM public.buky_events WHERE id = e1) <> -22.9 THEN RAISE EXCEPTION 'DRYRUN73_FAIL punto'; END IF;
  v_checks := v_checks + 1;

  -- R05: e2 mínimo 3, 1 inscrito; 3BUK compra 2.
  INSERT INTO public.buky_events (creator_id, title, location, city_code, starts_at, ends_at, notice_closes_at, price_cents, people_requested, min_participants, status, creator_share_bps)
  VALUES (v_creator, 'Ensaio 73 B', 'Icaraí', v_city, now() + interval '3 days', now() + interval '3 days 2 hours', now() + interval '2 days', 1000, 5, 3, 'published', 7000) RETURNING id INTO e2;
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM public.buky_event_join(e2);
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_a::text, true);
  BEGIN PERFORM public.buky_admin_house_buy_spots(e2, 1); RAISE EXCEPTION 'DRYRUN73_FAIL compra sin admin';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'forbidden' THEN RAISE; END IF; END;
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_admin::text, true);
  BEGIN PERFORM public.buky_admin_house_buy_spots(e2, 3); RAISE EXCEPTION 'DRYRUN73_FAIL compra de más';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'too_many_spots' THEN RAISE; END IF; END;
  v_res := public.buky_admin_house_buy_spots(e2, 2);
  IF (v_res->>'house_spots')::integer <> 2 OR (v_res->>'amount_cents')::integer <> 2000 THEN RAISE EXCEPTION 'DRYRUN73_FAIL compra %', v_res; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = v_creator AND type = 'event_org_house_spots' AND created_at >= transaction_timestamp()) THEN RAISE EXCEPTION 'DRYRUN73_FAIL aviso compra'; END IF;
  -- Lo público no muestra las plazas de 3BUK.
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_b::text, true);
  SELECT (x->>'participants')::integer INTO v_n FROM jsonb_array_elements(public.buky_list_published_events(NULL)) x WHERE x->>'id' = e2::text;
  IF v_n <> 1 THEN RAISE EXCEPTION 'DRYRUN73_FAIL contador público %', v_n; END IF;
  v_res := public.buky_event_close_core(e2, NULL, true);
  SELECT * INTO v_payout FROM public.buky_event_payouts WHERE event_id = e2;
  IF v_res->>'result' <> 'closed_ok' OR v_payout.gross_cents <> 3000 OR v_payout.creator_cents <> 2100 THEN RAISE EXCEPTION 'DRYRUN73_FAIL cierre % %', v_res, row_to_json(v_payout); END IF;
  v_checks := v_checks + 4;

  -- R04: e3 hoy, ya cerrado; el organizador marca iniciado y finalizado.
  INSERT INTO public.buky_events (creator_id, title, location, city_code, starts_at, ends_at, notice_closes_at, price_cents, people_requested, min_participants, status, creator_share_bps)
  VALUES (v_creator, 'Ensaio 73 C', 'Icaraí', v_city, now() + interval '30 minutes', now() + interval '2 hours', now() - interval '1 hour', 0, 5, 1, 'closed_ok', 7000) RETURNING id INTO e3;
  INSERT INTO public.buky_event_participants (event_id, user_id, status, price_cents, registration_id) VALUES (e3, v_a, 'charged', 0, gen_random_uuid());
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_a::text, true);
  BEGIN PERFORM public.buky_creator_mark_event(e3, 'started'); RAISE EXCEPTION 'DRYRUN73_FAIL marca ajena';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'not_found' THEN RAISE; END IF; END;
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_creator::text, true);
  v_res := public.buky_creator_mark_event(e3, 'started');
  BEGIN PERFORM public.buky_creator_mark_event(e3, 'started'); RAISE EXCEPTION 'DRYRUN73_FAIL doble inicio';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'already_started' THEN RAISE; END IF; END;
  PERFORM public.buky_creator_mark_event(e3, 'finished');
  IF (v_res->>'notified')::integer <> 1
     OR NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = v_a AND type = 'event_started' AND created_at >= transaction_timestamp())
     OR NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = v_a AND type = 'event_finished' AND created_at >= transaction_timestamp())
     OR (SELECT finished_at FROM public.buky_events WHERE id = e3) IS NULL THEN RAISE EXCEPTION 'DRYRUN73_FAIL iniciado/finalizado'; END IF;
  v_checks := v_checks + 3;

  -- R06: e4 cierra en 20 h con 1 de 3.
  INSERT INTO public.buky_events (creator_id, title, location, city_code, starts_at, ends_at, notice_closes_at, price_cents, people_requested, min_participants, status, creator_share_bps)
  VALUES (v_creator, 'Ensaio 73 D', 'Icaraí', v_city, now() + interval '2 days', now() + interval '2 days 2 hours', now() + interval '20 hours', 0, 5, 3, 'published', 7000) RETURNING id INTO e4;
  INSERT INTO public.buky_event_participants (event_id, user_id, status, price_cents, registration_id) VALUES (e4, v_a, 'reserved', 0, gen_random_uuid());
  PERFORM public.buky_events_min_alerts();
  PERFORM public.buky_events_min_alerts();
  IF (SELECT count(*) FROM public.notifications n JOIN public.notification_event_keys k ON k.user_id = n.user_id
      WHERE n.user_id = v_creator AND n.type = 'event_org_min_alert' AND k.kind = 'event_org_min_alert' AND k.event_id = e4::text || ':24h' AND n.created_at >= transaction_timestamp()) < 1
     OR NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = v_admin AND type = 'event_admin_below_min' AND created_at >= transaction_timestamp())
     OR NOT EXISTS (SELECT 1 FROM public.notifications WHERE type = 'event_almost_min' AND created_at >= transaction_timestamp())
     OR EXISTS (SELECT 1 FROM public.notifications WHERE user_id = v_a AND type = 'event_almost_min' AND created_at >= transaction_timestamp()) THEN
    RAISE EXCEPTION 'DRYRUN73_FAIL alertas';
  END IF;
  IF (SELECT count(*) FROM public.notification_event_keys WHERE kind = 'event_org_min_alert' AND event_id = e4::text || ':24h') <> 1 THEN RAISE EXCEPTION 'DRYRUN73_FAIL alerta duplicada'; END IF;
  IF NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'buky-events-min-alerts') THEN RAISE EXCEPTION 'DRYRUN73_FAIL cron'; END IF;
  v_checks := v_checks + 3;

  -- R09: ranking con ciudad.
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_a::text, true);
  v_res := public.buky_ranking_monthly('city', 5);
  IF NOT (v_res ? 'city_name') THEN RAISE EXCEPTION 'DRYRUN73_FAIL ranking'; END IF;
  v_checks := v_checks + 1;

  -- Ajustes del admin.
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_admin::text, true);
  v_res := public.buky_admin_set_program_settings(3, 1, 1, true, 20000);
  IF (v_res->>'sponsor_editions_per_year')::integer <> 3 OR (v_res->>'house_month_spent_cents')::bigint < 2000 THEN RAISE EXCEPTION 'DRYRUN73_FAIL ajustes admin %', v_res; END IF;
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_a::text, true);
  BEGIN PERFORM public.buky_admin_get_program_settings(); RAISE EXCEPTION 'DRYRUN73_FAIL ajustes sin admin';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'forbidden' THEN RAISE; END IF; END;
  v_checks := v_checks + 2;

  IF has_function_privilege('anon', 'public.buky_admin_house_buy_spots(uuid,integer)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.buky_creator_mark_event(uuid,text)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.buky_events_min_alerts()', 'EXECUTE')
     OR has_table_privilege('authenticated', 'public.buky_event_house_spots', 'SELECT')
     OR NOT has_function_privilege('authenticated', 'public.buky_event_join(uuid)', 'EXECUTE') THEN RAISE EXCEPTION 'DRYRUN73_FAIL permisos'; END IF;
  v_checks := v_checks + 1;

  RAISE EXCEPTION 'DRYRUN73_OK_ROLLED_BACK %', jsonb_build_object('comprobaciones', v_checks);
END $dry$;

ROLLBACK;
