-- 67 · ENSAYO. Ejecutar completo en el SQL Editor ANTES del archivo real.
-- Aplica los mismos cambios, prueba el flujo con usuarios existentes y SIEMPRE termina en error para deshacer todo.
-- Resultado esperado: ERROR ... DRYRUN67_OK_ROLLED_BACK {...}. Cualquier otro error significa que algo falló.
-- No queda ningún evento, saldo ni aviso, y no se envía ningún push (la cola de envío también se deshace).
BEGIN;

INSERT INTO public.notification_types (kind, label, description, audience, in_app_enabled, email_enabled, push_enabled, legacy, implemented) VALUES
  ('event_org_joined', 'Organizador: nova inscrição', 'Alguém confirmou presença no evento do organizador.', 'athlete', true, false, true, false, true),
  ('event_org_left', 'Organizador: inscrição cancelada', 'Alguém cancelou a inscrição no evento do organizador.', 'athlete', true, false, true, false, true),
  ('event_org_closed_ok', 'Organizador: evento confirmado', 'O evento do organizador atingiu o mínimo de participantes.', 'athlete', true, false, true, false, true),
  ('event_org_closed_failed', 'Organizador: evento sem mínimo', 'O evento do organizador foi encerrado sem atingir o mínimo.', 'athlete', true, false, true, false, true),
  ('event_org_cancelled', 'Organizador: evento cancelado', 'O organizador cancelou um evento publicado.', 'athlete', true, false, true, false, true),
  ('event_updated', 'Evento alterado', 'O organizador mudou a data, o local ou a descrição de um evento com inscrição.', 'athlete', true, false, true, false, true)
ON CONFLICT (kind) DO NOTHING;

-- Nombre público del participante: alias o nombre corto («Maria S.»). Nunca un email.
CREATE OR REPLACE FUNCTION public.buky_event_participant_name(p_user uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT coalesce((
    SELECT CASE
      WHEN pg_catalog.btrim(u.nickname) <> '' AND pg_catalog.strpos(u.nickname, '@') = 0 THEN pg_catalog.btrim(u.nickname)
      WHEN pg_catalog.strpos(u.name, '@') > 0 THEN 'Atleta'
      ELSE public.buky_short_name(u.name) END
    FROM public.users u WHERE u.id = p_user), 'Atleta')
$$;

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
  -- 67: aviso al organizador, uno por inscripción.
  PERFORM public.notify_event(v_event.creator_id, 'event_org_joined', p_event::text || ':' || v_registration::text, 'Nova inscrição',
    public.buky_event_participant_name(v_uid) || ' confirmou presença em ' || v_event.title || '.');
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
  -- 67: aviso al organizador, uno por inscripción.
  PERFORM public.notify_event(v_event.creator_id, 'event_org_left', p_event::text || ':' || v_participant.registration_id::text, 'Inscrição cancelada',
    public.buky_event_participant_name(v_uid) || ' cancelou a inscrição em ' || v_event.title || '.');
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
  -- 67: aviso al organizador del resultado del cierre (un evento se cierra una sola vez).
  IF v_result = 'closed_ok' THEN
    PERFORM public.notify_event(v_event.creator_id, 'event_org_closed_ok', p_event::text, 'Evento confirmado',
      v_event.title || ' atingiu o mínimo e está confirmado com ' || v_count::text
      || CASE WHEN v_count = 1 THEN ' participante.' ELSE ' participantes.' END);
  ELSE
    PERFORM public.notify_event(v_event.creator_id, 'event_org_closed_failed', p_event::text, 'Evento não atingiu o mínimo',
      v_event.title || ' foi encerrado com ' || v_count::text || ' de ' || v_event.min_participants::text
      || CASE WHEN v_event.min_participants = 1 THEN ' inscrição necessária.' ELSE ' inscrições necessárias.' END
      || CASE WHEN v_gross > 0 THEN ' O valor foi devolvido aos inscritos.' ELSE '' END);
  END IF;
  RETURN pg_catalog.jsonb_build_object('event_id', p_event, 'result', v_result,
    'participants', v_count, 'gross_cents', v_gross, 'refunded', v_refunded);
END $$;

CREATE OR REPLACE FUNCTION public.buky_creator_cancel_event(p_event uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_event public.buky_events%ROWTYPE;
  v_participant public.buky_event_participants%ROWTYPE;
  v_movement jsonb;
  v_was_published boolean;
  v_count integer := 0;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.buky_event_creators c WHERE c.user_id = auth.uid() AND c.active) THEN
    RAISE EXCEPTION 'not_creator';
  END IF;
  SELECT * INTO v_event FROM public.buky_events e
  WHERE e.id = p_event AND e.creator_id = auth.uid() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_event.status NOT IN ('draft', 'pending', 'rejected', 'published') THEN RAISE EXCEPTION 'invalid_status'; END IF;
  v_was_published := v_event.status = 'published';
  IF v_was_published THEN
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
        v_event.title || ' foi cancelado pelo organizador.'
        || CASE WHEN v_participant.price_cents > 0 THEN ' O valor pago foi devolvido ao seu saldo.' ELSE '' END);
      v_count := v_count + 1;
    END LOOP;
  END IF;
  UPDATE public.buky_events SET status = 'cancelled', updated_at = pg_catalog.now()
  WHERE id = p_event RETURNING * INTO v_event;
  -- 67: comprobante al organizador, solo si el evento ya era público (no al descartar un borrador).
  IF v_was_published THEN
    PERFORM public.notify_event(v_event.creator_id, 'event_org_cancelled', p_event::text, 'Evento cancelado',
      v_event.title || ' foi cancelado.' || CASE v_count WHEN 0 THEN ' Não havia inscritos.'
        WHEN 1 THEN ' 1 inscrito foi avisado.' ELSE ' ' || v_count::text || ' inscritos foram avisados.' END);
  END IF;
  RETURN pg_catalog.jsonb_build_object('id', v_event.id, 'status', v_event.status);
END $$;

-- Lista de participantes: solo para el organizador del evento o un admin. Sin email, teléfono, CPF ni ids.
CREATE OR REPLACE FUNCTION public.buky_creator_event_participants(p_event uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF auth.uid() IS NULL OR NOT (
    EXISTS (SELECT 1 FROM public.buky_events e WHERE e.id = p_event AND e.creator_id = auth.uid())
    OR coalesce(public.is_admin(), false)
  ) THEN RAISE EXCEPTION 'forbidden'; END IF;
  RETURN (SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'name', public.buky_event_participant_name(p.user_id), 'avatar_url', u.avatar_url, 'status', p.status
  ) ORDER BY p.created_at, p.user_id), '[]'::jsonb)
  FROM public.buky_event_participants p JOIN public.users u ON u.id = p.user_id
  WHERE p.event_id = p_event AND p.status IN ('reserved', 'charged'));
END $$;

-- Edición de un evento publicado. Solo fechas, local, descripción y vagas; no vuelve a revisión.
-- Título, ciudad, precio y mínimo son lo que aprobó el admin y aceptaron los inscritos: no cambian.
CREATE OR REPLACE FUNCTION public.buky_creator_update_published_event(
  p_event uuid, p_description text, p_location text, p_starts_at timestamptz, p_ends_at timestamptz,
  p_notice_closes_at timestamptz, p_people_requested integer
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_old public.buky_events%ROWTYPE;
  v_event public.buky_events%ROWTYPE;
  v_participant record;
  v_description text := nullif(pg_catalog.btrim(p_description), '');
  v_location text := nullif(pg_catalog.btrim(p_location), '');
  v_dates boolean;
  v_place boolean;
  v_text boolean;
  v_changes text[] := '{}';
  v_key text;
  v_notified integer := 0;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.buky_event_creators c WHERE c.user_id = auth.uid() AND c.active) THEN
    RAISE EXCEPTION 'not_creator';
  END IF;
  -- El bloqueo de la fila ordena esta edición con inscripciones, cancelaciones y el cierre automático.
  SELECT * INTO v_old FROM public.buky_events e
  WHERE e.id = p_event AND e.creator_id = auth.uid() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_old.status <> 'published' OR pg_catalog.clock_timestamp() >= v_old.notice_closes_at THEN
    RAISE EXCEPTION 'event_locked';
  END IF;
  IF p_starts_at IS NULL OR p_ends_at IS NULL OR p_ends_at <= p_starts_at THEN RAISE EXCEPTION 'invalid_dates'; END IF;
  IF p_notice_closes_at IS NULL THEN RAISE EXCEPTION 'invalid_notice'; END IF;

  v_dates := (p_starts_at, p_ends_at, p_notice_closes_at) IS DISTINCT FROM (v_old.starts_at, v_old.ends_at, v_old.notice_closes_at);
  v_place := v_location IS DISTINCT FROM nullif(pg_catalog.btrim(v_old.location), '');
  v_text := v_description IS DISTINCT FROM nullif(pg_catalog.btrim(v_old.description), '');

  -- Reglas de fechas del SQL 64. Las 2 horas también se exigen al cambiar el local: garantizan
  -- que cada inscrito tenga tiempo de cancelar con devolución. Corregir texto o vagas no las exige.
  IF v_dates THEN
    IF p_starts_at <= pg_catalog.now() THEN RAISE EXCEPTION 'event_in_past'; END IF;
    IF p_notice_closes_at > p_starts_at - interval '1 hour' THEN RAISE EXCEPTION 'invalid_notice'; END IF;
  END IF;
  IF (v_dates OR v_place) AND p_notice_closes_at < pg_catalog.now() + interval '2 hours' THEN
    RAISE EXCEPTION 'notice_too_soon';
  END IF;
  IF p_people_requested IS NULL OR p_people_requested < 1 THEN RAISE EXCEPTION 'invalid_people'; END IF;
  IF p_people_requested < (SELECT pg_catalog.count(*) FROM public.buky_event_participants p
      WHERE p.event_id = p_event AND p.status IN ('reserved', 'charged')) THEN
    RAISE EXCEPTION 'people_below_joined';
  END IF;
  IF p_people_requested < v_old.min_participants THEN RAISE EXCEPTION 'people_below_min'; END IF;

  IF NOT (v_dates OR v_place OR v_text OR p_people_requested <> v_old.people_requested) THEN
    RETURN pg_catalog.jsonb_build_object('id', v_old.id, 'status', v_old.status, 'notified', 0);
  END IF;
  UPDATE public.buky_events SET description = v_description, location = v_location, starts_at = p_starts_at,
    ends_at = p_ends_at, notice_closes_at = p_notice_closes_at, people_requested = p_people_requested,
    updated_at = pg_catalog.now()
  WHERE id = p_event RETURNING * INTO v_event;

  IF v_event.starts_at <> v_old.starts_at THEN
    v_changes := v_changes || ('nova data ' || pg_catalog.to_char(v_event.starts_at AT TIME ZONE public.buky_tz(), 'DD/MM "às" HH24:MI'));
  ELSIF v_event.ends_at IS DISTINCT FROM v_old.ends_at THEN
    v_changes := v_changes || ('novo término ' || pg_catalog.to_char(v_event.ends_at AT TIME ZONE public.buky_tz(), 'DD/MM "às" HH24:MI'));
  ELSIF v_dates THEN
    v_changes := v_changes || 'novo prazo de inscrição'::text;
  END IF;
  IF v_place THEN v_changes := v_changes || ('novo local: ' || coalesce(v_location, 'a definir')); END IF;
  IF v_text THEN v_changes := v_changes || 'descrição atualizada'::text; END IF;

  -- Un cambio solo de vagas no afecta a quien ya tiene la suya: no genera aviso.
  IF v_dates OR v_place OR v_text THEN
    v_key := p_event::text || ':' || extract(epoch FROM pg_catalog.clock_timestamp())::text;
    FOR v_participant IN SELECT p.user_id, p.price_cents FROM public.buky_event_participants p
      WHERE p.event_id = p_event AND p.status = 'reserved' ORDER BY p.user_id
    LOOP
      PERFORM public.notify_event(v_participant.user_id, 'event_updated', v_key, 'Evento alterado',
        v_event.title || ': ' || pg_catalog.array_to_string(v_changes, ', ') || '. Se não puder ir, cancele até '
        || pg_catalog.to_char(v_event.notice_closes_at AT TIME ZONE public.buky_tz(), 'DD/MM "às" HH24:MI')
        || CASE WHEN v_participant.price_cents > 0 THEN ' e receba o valor de volta.' ELSE '.' END);
      v_notified := v_notified + 1;
    END LOOP;
  END IF;
  RETURN pg_catalog.jsonb_build_object('id', v_event.id, 'status', v_event.status, 'notified', v_notified);
END $$;

REVOKE ALL ON FUNCTION public.buky_event_participant_name(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.buky_event_participant_name(uuid) TO service_role;
REVOKE ALL ON FUNCTION public.buky_creator_event_participants(uuid),
  public.buky_creator_update_published_event(uuid, text, text, timestamptz, timestamptz, timestamptz, integer) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_creator_event_participants(uuid),
  public.buky_creator_update_published_event(uuid, text, text, timestamptz, timestamptz, timestamptz, integer) TO authenticated, service_role;

-- ===== PRUEBAS DEL ENSAYO =====
DO $dry$
DECLARE
  v_org uuid; v_a uuid; v_b uuid; v_admin uuid;
  v_ev uuid; v_ev2 uuid; v_ev3 uuid; v_free uuid;
  v_start timestamptz := pg_catalog.date_trunc('hour', pg_catalog.now()) + interval '5 days';
  v_r jsonb; v_n integer; v_txt text; v_bal_a bigint; v_bal_b bigint; v_checks integer := 0;
BEGIN
  SELECT c.user_id INTO v_org FROM public.buky_event_creators c WHERE c.active ORDER BY c.created_at LIMIT 1;
  SELECT u.id INTO v_a FROM public.users u WHERE u.id <> v_org AND u.role IS DISTINCT FROM 'ADMIN' ORDER BY u.id LIMIT 1;
  SELECT u.id INTO v_b FROM public.users u WHERE u.id NOT IN (v_org, v_a) AND u.role IS DISTINCT FROM 'ADMIN' ORDER BY u.id LIMIT 1;
  SELECT u.id INTO v_admin FROM public.users u WHERE u.role = 'ADMIN' ORDER BY (u.id = v_org), u.id LIMIT 1;
  IF v_org IS NULL OR v_a IS NULL OR v_b IS NULL OR v_admin IS NULL THEN RAISE EXCEPTION 'DRYRUN67_FAIL faltan usuarios'; END IF;

  PERFORM public.apply_wallet_movement(v_a, 50000, 'admin_adjustment', 'dryrun', '67', 'dryrun67:a');
  PERFORM public.apply_wallet_movement(v_b, 50000, 'admin_adjustment', 'dryrun', '67', 'dryrun67:b');
  SELECT balance_cents INTO v_bal_a FROM public.wallet_balances WHERE user_id = v_a;
  SELECT balance_cents INTO v_bal_b FROM public.wallet_balances WHERE user_id = v_b;
  INSERT INTO public.buky_events (creator_id, title, location, starts_at, ends_at, notice_closes_at, price_cents, people_requested, min_participants, status, creator_share_bps)
  VALUES (v_org, 'Ensayo 67 A', 'Local 1', v_start, v_start + interval '2 hours', v_start - interval '1 day', 1000, 5, 1, 'published', 7000) RETURNING id INTO v_ev;
  INSERT INTO public.buky_events (creator_id, title, starts_at, ends_at, notice_closes_at, price_cents, people_requested, min_participants, status, creator_share_bps)
  VALUES (v_org, 'Ensayo 67 B', v_start, v_start + interval '2 hours', v_start - interval '1 day', 1000, 5, 2, 'published', 7000) RETURNING id INTO v_ev2;
  INSERT INTO public.buky_events (creator_id, title, starts_at, ends_at, notice_closes_at, price_cents, people_requested, min_participants, status, creator_share_bps)
  VALUES (v_org, 'Ensayo 67 C', v_start, v_start + interval '2 hours', v_start - interval '1 day', 1000, 5, 2, 'published', 7000) RETURNING id INTO v_ev3;
  INSERT INTO public.buky_events (creator_id, title, starts_at, ends_at, notice_closes_at, price_cents, people_requested, min_participants, status, creator_share_bps)
  VALUES (v_org, 'Ensayo 67 D', v_start, v_start + interval '2 hours', pg_catalog.now() + interval '30 minutes', 0, 5, 1, 'published', 7000) RETURNING id INTO v_free;

  -- B05: reserva, cancelación y nueva reserva del mismo participante = 2 avisos de alta y 1 de baja.
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM public.buky_event_join(v_ev);
  PERFORM public.buky_event_cancel_participation(v_ev);
  PERFORM public.buky_event_join(v_ev);
  PERFORM public.buky_event_join(v_ev2);
  PERFORM public.buky_event_join(v_ev3);
  PERFORM public.buky_event_join(v_free);
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_b::text, true);
  PERFORM public.buky_event_join(v_ev);
  SELECT pg_catalog.count(*) INTO v_n FROM public.notifications WHERE user_id = v_org AND type = 'event_org_joined' AND message LIKE '% confirmou presença em Ensayo 67 A.';
  IF v_n <> 3 THEN RAISE EXCEPTION 'DRYRUN67_FAIL org_joined=%', v_n; END IF;
  SELECT pg_catalog.count(*) INTO v_n FROM public.notifications WHERE user_id = v_org AND type = 'event_org_left' AND message LIKE '% cancelou a inscrição em Ensayo 67 A.';
  IF v_n <> 1 THEN RAISE EXCEPTION 'DRYRUN67_FAIL org_left=%', v_n; END IF;
  IF EXISTS (SELECT 1 FROM public.notifications WHERE user_id = v_org AND type LIKE 'event_org_%' AND message LIKE '%@%') THEN RAISE EXCEPTION 'DRYRUN67_FAIL email en aviso'; END IF;
  SELECT pg_catalog.count(*) INTO v_n FROM public.notification_outbox WHERE user_id = v_org AND kind = 'event_org_joined' AND channel = 'push' AND created_at >= pg_catalog.now();
  IF v_n < 3 THEN RAISE EXCEPTION 'DRYRUN67_FAIL push en cola=%', v_n; END IF;
  v_checks := v_checks + 4;

  -- B06: un participante no ve la lista; el organizador y el admin sí; solo 3 campos.
  BEGIN PERFORM public.buky_creator_event_participants(v_ev); RAISE EXCEPTION 'DRYRUN67_FAIL lista abierta';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'forbidden' THEN RAISE; END IF; END;
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_admin::text, true);
  IF pg_catalog.jsonb_array_length(public.buky_creator_event_participants(v_ev)) <> 2 THEN RAISE EXCEPTION 'DRYRUN67_FAIL lista admin'; END IF;
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_org::text, true);
  v_r := public.buky_creator_event_participants(v_ev);
  IF pg_catalog.jsonb_array_length(v_r) <> 2 OR v_r->0->>'status' <> 'reserved'
    OR (SELECT pg_catalog.string_agg(k, ',' ORDER BY k) FROM pg_catalog.jsonb_object_keys(v_r->0) k) <> 'avatar_url,name,status' THEN
    RAISE EXCEPTION 'DRYRUN67_FAIL lista organizador'; END IF;
  IF pg_catalog.has_function_privilege('anon', 'public.buky_creator_event_participants(uuid)', 'EXECUTE')
    OR pg_catalog.has_function_privilege('authenticated', 'public.buky_event_participant_name(uuid)', 'EXECUTE')
    OR pg_catalog.has_function_privilege('anon', 'public.buky_creator_update_published_event(uuid,text,text,timestamptz,timestamptz,timestamptz,integer)', 'EXECUTE')
    OR pg_catalog.has_function_privilege('authenticated', 'public.buky_event_close_core(uuid,uuid,boolean)', 'EXECUTE')
    OR NOT pg_catalog.has_function_privilege('authenticated', 'public.buky_event_join(uuid)', 'EXECUTE')
    OR NOT pg_catalog.has_function_privilege('authenticated', 'public.buky_creator_event_participants(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'DRYRUN67_FAIL permisos'; END IF;
  v_checks := v_checks + 4;

  -- B07: edición con aviso a los 2 inscritos; dos ediciones seguidas = dos avisos a cada uno.
  v_r := public.buky_creator_update_published_event(v_ev, 'Texto', 'Local 2', v_start + interval '1 day', v_start + interval '26 hours', v_start, 5);
  IF v_r->>'status' <> 'published' OR (v_r->>'notified')::integer <> 2 THEN RAISE EXCEPTION 'DRYRUN67_FAIL edicion %', v_r; END IF;
  v_r := public.buky_creator_update_published_event(v_ev, 'Texto', 'Local 3', v_start + interval '1 day', v_start + interval '26 hours', v_start, 5);
  SELECT pg_catalog.count(*), pg_catalog.min(message) INTO v_n, v_txt FROM public.notifications WHERE user_id IN (v_a, v_b) AND type = 'event_updated' AND message LIKE 'Ensayo 67 A:%';
  IF v_n <> 4 THEN RAISE EXCEPTION 'DRYRUN67_FAIL avisos de edicion=%', v_n; END IF;
  -- Sin cambios, o solo vagas: no avisa.
  IF (public.buky_creator_update_published_event(v_ev, 'Texto', 'Local 3', v_start + interval '1 day', v_start + interval '26 hours', v_start, 2)->>'notified')::integer <> 0 THEN RAISE EXCEPTION 'DRYRUN67_FAIL vagas avisa'; END IF;
  BEGIN PERFORM public.buky_creator_update_published_event(v_ev, 'Texto', 'Local 3', v_start + interval '1 day', v_start + interval '26 hours', v_start, 1); RAISE EXCEPTION 'DRYRUN67_FAIL vagas';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'people_below_joined' THEN RAISE; END IF; END;
  BEGIN PERFORM public.buky_creator_update_published_event(v_ev2, NULL, NULL, v_start, v_start + interval '2 hours', v_start - interval '1 day', 1); RAISE EXCEPTION 'DRYRUN67_FAIL minimo';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'people_below_min' THEN RAISE; END IF; END;
  BEGIN PERFORM public.buky_creator_update_published_event(v_ev, 'Texto', 'Local 3', pg_catalog.now() - interval '1 hour', v_start, pg_catalog.now() - interval '3 hours', 5); RAISE EXCEPTION 'DRYRUN67_FAIL pasado';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'event_in_past' THEN RAISE; END IF; END;
  BEGIN PERFORM public.buky_creator_update_published_event(v_ev, 'Texto', 'Local 3', v_start, v_start + interval '2 hours', v_start - interval '30 minutes', 5); RAISE EXCEPTION 'DRYRUN67_FAIL 1h';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'invalid_notice' THEN RAISE; END IF; END;
  BEGIN PERFORM public.buky_creator_update_published_event(v_ev, 'Texto', 'Local 3', v_start, v_start + interval '2 hours', pg_catalog.now() + interval '1 hour', 5); RAISE EXCEPTION 'DRYRUN67_FAIL 2h';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'notice_too_soon' THEN RAISE; END IF; END;
  -- Faltan 30 min para el cierre: cambiar el local se rechaza; corregir la descripción se permite.
  BEGIN PERFORM public.buky_creator_update_published_event(v_free, NULL, 'Outro', v_start, v_start + interval '2 hours', pg_catalog.now() + interval '30 minutes', 5); RAISE EXCEPTION 'DRYRUN67_FAIL local tarde';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'notice_too_soon' THEN RAISE; END IF; END;
  IF (public.buky_creator_update_published_event(v_free, 'Nova', NULL, v_start, v_start + interval '2 hours', pg_catalog.now() + interval '30 minutes', 5)->>'notified')::integer <> 1 THEN RAISE EXCEPTION 'DRYRUN67_FAIL descripcion tarde'; END IF;
  v_checks := v_checks + 10;

  -- Cierres: A con éxito, B sin mínimo (devuelve), C cancelado por el organizador (devuelve).
  IF public.buky_event_close_core(v_ev, NULL, false)->>'result' <> 'closed_ok' THEN RAISE EXCEPTION 'DRYRUN67_FAIL cierre A'; END IF;
  IF public.buky_event_close_core(v_ev2, NULL, false)->>'result' <> 'closed_failed' THEN RAISE EXCEPTION 'DRYRUN67_FAIL cierre B'; END IF;
  IF public.buky_creator_cancel_event(v_ev3)->>'status' <> 'cancelled' THEN RAISE EXCEPTION 'DRYRUN67_FAIL cancelar C'; END IF;
  SELECT pg_catalog.count(*) INTO v_n FROM public.notifications WHERE user_id = v_org AND (
    (type = 'event_org_closed_ok' AND message = 'Ensayo 67 A atingiu o mínimo e está confirmado com 2 participantes.')
    OR (type = 'event_org_closed_failed' AND message = 'Ensayo 67 B foi encerrado com 1 de 2 inscrições necessárias. O valor foi devolvido aos inscritos.')
    OR (type = 'event_org_cancelled' AND message = 'Ensayo 67 C foi cancelado. 1 inscrito foi avisado.'));
  IF v_n <> 3 THEN RAISE EXCEPTION 'DRYRUN67_FAIL avisos de cierre=%', v_n; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = v_a AND type = 'event_cancelled_refund' AND message = 'Ensayo 67 C foi cancelado pelo organizador. O valor pago foi devolvido ao seu saldo.') THEN RAISE EXCEPTION 'DRYRUN67_FAIL aviso de cancelacion'; END IF;
  IF public.buky_creator_event_participants(v_ev)->0->>'status' <> 'charged' THEN RAISE EXCEPTION 'DRYRUN67_FAIL estado confirmado'; END IF;
  -- Dinero: cada participante solo pagó el evento A.
  IF (SELECT balance_cents FROM public.wallet_balances WHERE user_id = v_a) <> v_bal_a - 1000
    OR (SELECT balance_cents FROM public.wallet_balances WHERE user_id = v_b) <> v_bal_b - 1000 THEN RAISE EXCEPTION 'DRYRUN67_FAIL saldos'; END IF;
  -- Cerrado: ya no se edita.
  BEGIN PERFORM public.buky_creator_update_published_event(v_ev, NULL, NULL, v_start, v_start + interval '2 hours', v_start - interval '1 day', 5); RAISE EXCEPTION 'DRYRUN67_FAIL editar cerrado';
  EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'event_locked' THEN RAISE; END IF; END;
  v_checks := v_checks + 8;

  RAISE EXCEPTION 'DRYRUN67_OK_ROLLED_BACK %', pg_catalog.jsonb_build_object('comprobaciones', v_checks, 'ejemplo_aviso', v_txt);
END $dry$;

ROLLBACK;
