BEGIN;

CREATE OR REPLACE FUNCTION public.buky_my_status()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $$
  SELECT CASE WHEN auth.uid() IS NULL THEN NULL ELSE jsonb_build_object(
    'found_total', coalesce((SELECT found_total FROM public.buky_balances WHERE user_id = auth.uid()), 0),
    'gift_total', coalesce((SELECT gift_total FROM public.buky_balances WHERE user_id = auth.uid()), 0),
    'sponsorship_min', public.buky_setting_num('buky_kit_min_found', 30),
    'free_photo_min', public.buky_setting_num('buky_free_photo_min_found', 300),
    'tester', public.buky_is_route_tester(),
    'free_enabled', public.buky_is_route_tester() OR EXISTS (SELECT 1 FROM public.users u JOIN public.br_cities c ON c.code = u.city_code WHERE u.id = auth.uid() AND c.buky_free_enabled),
    'plan', CASE WHEN public.user_is_premium(auth.uid()) THEN 'premium' ELSE 'freemium' END,
    'sessions_today', public.buky_sessions_counted_today(auth.uid()),
    'sessions_max', CASE WHEN public.user_is_premium(auth.uid()) THEN public.buky_setting_num('buky_daily_sessions_premium', 2) ELSE public.buky_setting_num('buky_daily_sessions_freemium', 3) END,
    'bukys_today', (SELECT count(*) FROM public.buky_passes WHERE user_id = auth.uid() AND awarded AND local_day = (now() AT TIME ZONE public.buky_tz())::date),
    'bukys_max', CASE WHEN public.user_is_premium(auth.uid()) THEN public.buky_setting_num('buky_daily_cap_premium', 21) ELSE public.buky_setting_num('buky_daily_cap_total', 12) END,
    'bike_stops_today', public.buky_bike_stops_on(auth.uid(), (now() AT TIME ZONE public.buky_tz())::date),
    'blocked_today', public.buky_bike_stops_on(auth.uid(), (now() AT TIME ZONE public.buky_tz())::date)
                     >= public.buky_setting_num('buky_bike_stops_to_block', 2),
    'rules', jsonb_build_object(
      'free_km_per_buky', public.buky_free_km_per_buky(),
      'speed_min_kmh', public.buky_setting_num('buky_speed_min_kmh', 6),
      'speed_max_kmh', public.buky_setting_num('buky_speed_max_kmh', 25),
      'speed_window_s', public.buky_setting_num('buky_speed_window_s', 30),
      'vehicle_window_s', public.buky_setting_num('buky_vehicle_window_s', 60),
      'max_accuracy_m', public.buky_setting_num('buky_max_accuracy_m', 25),
      'mock_max_ratio', public.buky_setting_num('buky_mock_max_ratio', 0.05),
      'session_max_min', public.buky_setting_num('buky_session_max_min', 60),
      'point_max_per_day', public.buky_setting_num('buky_point_max_per_day', 2),
      'point_min_gap_min', public.buky_setting_num('buky_point_min_gap_min', 3),
      'bike_speed_kmh', public.buky_setting_num('buky_bike_speed_kmh', 25),
      'bike_window_s', public.buky_setting_num('buky_bike_window_s', 30),
      'bike_window_nosteps_s', public.buky_setting_num('buky_bike_window_nosteps_s', 60),
      'bike_warnings_to_stop', public.buky_setting_num('buky_bike_warnings_to_stop', 3),
      'bike_stops_to_block', public.buky_setting_num('buky_bike_stops_to_block', 2))
  ) END
$$;


CREATE OR REPLACE FUNCTION public.buky_free_km_per_buky() RETURNS numeric LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT CASE WHEN n BETWEEN 0.1 AND 10 THEN n ELSE 1.5 END FROM (SELECT public.buky_setting_num('buky_free_km_per_buky', 1.5) n) s
$$;
REVOKE ALL ON FUNCTION public.buky_free_km_per_buky() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.buky_finalize_session(
  p_session_id uuid, p_user_id uuid, p_status text, p_reason text,
  p_stats jsonb, p_passes jsonb, p_track_path text DEFAULT NULL, p_polyline text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $$
DECLARE
  v_session public.buky_sessions%ROWTYPE;
  v_route public.buky_routes%ROWTYPE;
  v_tz text := public.buky_tz();
  v_cap integer := public.buky_setting_num('buky_athlete_route_daily_cap', 10);
  v_per_point integer := public.buky_setting_num('buky_point_max_per_day', 2);
  v_day_cap integer := CASE WHEN public.user_is_premium(p_user_id) THEN public.buky_setting_num('buky_daily_cap_premium', 21) ELSE public.buky_setting_num('buky_daily_cap_total', 12) END;
  v_gap interval := make_interval(secs => public.buky_setting_num('buky_point_min_gap_min', 3) * 60);
  v_p jsonb;
  v_point uuid;
  v_at timestamptz;
  v_point_ok boolean;
  v_point_route uuid;
  v_point_kind text;
  v_free_allowed boolean := public.buky_free_allowed(p_user_id);
  v_day date;
  v_valid boolean;
  v_award boolean;
  v_reason text;
  v_prev_n integer;
  v_prev_last timestamptz;
  v_awarded integer := 0;
  v_valid_n integer := 0;
  v_rejected integer := 0;
  v_balance integer;
  v_sessions_full boolean;
  v_stop text := nullif(p_stats ->> 'stop_reason', '');
BEGIN
  IF NOT (session_user IN ('postgres', 'supabase_admin') OR coalesce(auth.jwt() ->> 'role', '') = 'service_role') THEN
    RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501';
  END IF;
  IF p_status NOT IN ('valid', 'invalid') THEN
    RAISE EXCEPTION 'invalid_status' USING ERRCODE = '22023';
  END IF;
  IF v_stop IS NOT NULL AND v_stop NOT IN ('user', 'time_limit', 'bike') THEN
    v_stop := NULL;
  END IF;

  PERFORM pg_advisory_xact_lock(hashtextextended(p_user_id::text, 31));
  SELECT * INTO v_session FROM public.buky_sessions WHERE id = p_session_id FOR UPDATE;
  IF NOT FOUND OR v_session.user_id <> p_user_id THEN
    RAISE EXCEPTION 'session_not_found' USING ERRCODE = 'P0002';
  END IF;
  IF v_session.status IN ('valid', 'invalid') THEN
    RETURN jsonb_build_object('status', v_session.status, 'bukys', v_session.bukys_awarded,
                              'duplicate', true, 'reason', v_session.invalid_reason,
                              'stop_reason', v_session.stop_reason);
  END IF;
  SELECT * INTO v_route FROM public.buky_routes WHERE id = v_session.route_id;

  -- Bloquea el saldo del atleta: dos cierres simultáneos no superan los topes diarios.
  INSERT INTO public.buky_balances (user_id) VALUES (p_user_id) ON CONFLICT (user_id) DO NOTHING;
  PERFORM 1 FROM public.buky_balances WHERE user_id = p_user_id FOR UPDATE;

  v_sessions_full := NOT EXISTS (SELECT 1 FROM public.buky_route_testers WHERE user_id = p_user_id)
    AND NOT EXISTS (SELECT 1 FROM public.users WHERE id = p_user_id AND role = 'ADMIN')
    AND public.buky_sessions_counted_on(p_user_id, (v_session.started_at AT TIME ZONE v_tz)::date) >= CASE WHEN public.user_is_premium(p_user_id)
      THEN public.buky_setting_num('buky_daily_sessions_premium', 1)
      ELSE public.buky_setting_num('buky_daily_sessions_freemium', 1) END;

  FOR v_p IN SELECT value FROM jsonb_array_elements(coalesce(p_passes, '[]'::jsonb))
             ORDER BY (value ->> 'passed_at')::timestamptz LOOP
    v_point := (v_p ->> 'point_id')::uuid;
    v_at := (v_p ->> 'passed_at')::timestamptz;
    -- 75: en cualquier modo cuentan la ruta elegida y las rutas oficiales activas;
    -- fuera de ruta, las marcas por distancia (km_mark) si el treino livre está habilitado.
    v_point_route := NULL;
    v_point_kind := 'free';
    IF v_point IS NULL THEN
      v_point_ok := (v_p ->> 'km_mark') IS NOT NULL AND (v_session.mode = 'free' OR v_free_allowed);
    ELSE
      SELECT r.id, r.kind INTO v_point_route, v_point_kind
        FROM public.buky_points p JOIN public.buky_routes r ON r.id = p.route_id
       WHERE p.id = v_point AND (r.id = v_session.route_id OR (r.kind = 'official' AND r.active));
      v_point_ok := FOUND;
    END IF;
    IF NOT v_point_ok THEN
      CONTINUE;  -- punto ajeno o marca no permitida: se ignora
    END IF;
    v_day := (v_at AT TIME ZONE v_tz)::date;
    v_valid := p_status = 'valid' AND coalesce((v_p ->> 'valid')::boolean, false);
    v_reason := CASE WHEN p_status = 'invalid' THEN coalesce(p_reason, 'session_invalid')
                     ELSE nullif(v_p ->> 'reject_reason', '') END;
    v_award := v_valid;

    IF v_award THEN
      SELECT count(*), max(passed_at) INTO v_prev_n, v_prev_last
      FROM public.buky_passes
      WHERE user_id = p_user_id AND point_id = v_point AND local_day = v_day AND awarded;
      IF v_sessions_full THEN
        v_award := false; v_reason := 'daily_sessions_limit';
      ELSIF v_point IS NOT NULL AND v_prev_n >= v_per_point THEN
        v_award := false; v_reason := 'point_daily_limit';
      ELSIF v_point IS NOT NULL AND v_prev_last IS NOT NULL AND v_at < v_prev_last + v_gap THEN
        v_award := false; v_reason := 'point_too_soon';
      ELSIF (SELECT count(*) FROM public.buky_passes
             WHERE user_id = p_user_id AND local_day = v_day AND awarded) >= v_day_cap THEN
        v_award := false; v_reason := 'daily_total_cap';
      ELSIF v_point_kind = 'athlete' AND (SELECT count(*) FROM public.buky_passes
             WHERE user_id = p_user_id AND local_day = v_day AND awarded AND route_kind = 'athlete') >= v_cap THEN
        v_award := false; v_reason := 'daily_cap';
      END IF;
    END IF;

    INSERT INTO public.buky_passes (session_id, user_id, route_id, route_kind, point_id, passed_at, local_day,
                                    distance_m, accuracy_m, speed_kmh, valid, awarded, reject_reason, km_mark)
    VALUES (p_session_id, p_user_id, v_point_route, v_point_kind, v_point, v_at, v_day,
            (v_p ->> 'distance_m')::numeric, (v_p ->> 'accuracy_m')::numeric, (v_p ->> 'speed_kmh')::numeric,
            v_valid, v_award, CASE WHEN v_award THEN NULL ELSE v_reason END, (v_p ->> 'km_mark')::numeric);

    IF v_award THEN v_awarded := v_awarded + 1; END IF;
    IF v_valid THEN v_valid_n := v_valid_n + 1; ELSE v_rejected := v_rejected + 1; END IF;
  END LOOP;

  IF v_awarded > 0 THEN
    v_balance := (public.apply_buky_movement(p_user_id, 'found', v_awarded, 'session', p_session_id::text,
                                             'session:' || p_session_id, CASE WHEN v_session.mode = 'free' THEN 'Treino livre' ELSE v_route.name END) ->> 'balance')::integer;
  END IF;

  UPDATE public.buky_sessions SET
    status = p_status,
    invalid_reason = CASE WHEN p_status = 'invalid' THEN coalesce(p_reason, 'session_invalid') END,
    ended_at = coalesce((p_stats ->> 'ended_at')::timestamptz, now()),
    distance_m = (p_stats ->> 'distance_m')::numeric,
    duration_s = (p_stats ->> 'duration_s')::numeric,
    max_speed_kmh = (p_stats ->> 'max_speed_kmh')::numeric,
    avg_speed_kmh = (p_stats ->> 'avg_speed_kmh')::numeric,
    passes_valid = v_valid_n,
    passes_rejected = v_rejected,
    bukys_awarded = v_awarded,
    track_path = p_track_path,
    route_polyline = p_polyline,
    free_km_per_buky = CASE WHEN v_session.mode = 'free' THEN CASE WHEN (p_stats ->> 'free_km_per_buky')::numeric BETWEEN 0.1 AND 10 THEN (p_stats ->> 'free_km_per_buky')::numeric ELSE public.buky_free_km_per_buky() END ELSE NULL END,
    start_city_code = public.buky_city_at((p_stats ->> 'start_lat')::double precision, (p_stats ->> 'start_lon')::double precision),
    stop_reason = v_stop,
    bike_warnings = least(greatest(coalesce((p_stats ->> 'bike_warnings')::integer, 0), 0), 100),
    finalized_at = now()
  WHERE id = p_session_id;

  RETURN jsonb_build_object('status', p_status, 'bukys', v_awarded, 'passes_valid', v_valid_n,
                            'passes_rejected', v_rejected, 'reason', p_reason, 'duplicate', false,
                            'stop_reason', v_stop,
                            'balance', coalesce(v_balance,
                              (SELECT balance FROM public.buky_balances WHERE user_id = p_user_id)));
END;
$$;

REVOKE ALL ON FUNCTION public.buky_finalize_session(uuid, uuid, text, text, jsonb, jsonb, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.buky_finalize_session(uuid, uuid, text, text, jsonb, jsonb, text, text) TO service_role;

DELETE FROM public.app_settings WHERE key = 'buky_sponsorship_min_found';

DO $$ BEGIN
  RAISE EXCEPTION 'DRYRUN76_OK_ROLLED_BACK %', jsonb_build_object('kit_min', public.buky_setting_num('buky_kit_min_found', 30), 'free_km_per_buky', public.buky_free_km_per_buky());
END $$;
ROLLBACK;
