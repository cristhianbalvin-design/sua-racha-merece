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
    'point_passes_today', coalesce((SELECT jsonb_object_agg(point_id::text, jsonb_build_object('n', n, 'last_at', last_at)) FROM (SELECT point_id, count(*) AS n, max(passed_at) AS last_at FROM public.buky_passes WHERE user_id = auth.uid() AND awarded AND point_id IS NOT NULL AND local_day = (now() AT TIME ZONE public.buky_tz())::date GROUP BY point_id) p), '{}'::jsonb),
    'athlete_bukys_today', (SELECT count(*) FROM public.buky_passes WHERE user_id = auth.uid() AND awarded AND route_kind = 'athlete' AND local_day = (now() AT TIME ZONE public.buky_tz())::date),
    'athlete_daily_cap', public.buky_setting_num('buky_athlete_route_daily_cap', 10),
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


REVOKE ALL ON FUNCTION public.buky_my_status() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_my_status() TO authenticated;

DO $$ BEGIN
  RAISE EXCEPTION 'DRYRUN77_OK_ROLLED_BACK %', public.buky_my_status();
END $$;
ROLLBACK;
