-- 69 · Tope diario de envío al ranking: 21 Bukys por día para todos (decisión de Cristhian, 17/12/2026)
-- Base: definición vigente de buky_ranking_send (SQL 65, comprobada contra producción el 17/12/2026).
--   * Ajuste nuevo ranking_envio_diario_max = 21 (cambiable desde app_settings).
--   * buky_ranking_send reemplazada con CREATE OR REPLACE (conserva permisos): vuelve el error daily_send_limit
--     cuando la suma de los envíos del día (hora de Brasília) pasaría de 21. Se puede enviar varias veces.
--   * Función nueva buky_ranking_send_status(): enviados hoy, tope y lo que queda.
-- No toca saldos, envíos ni la captura de Bukys (sigue en 21 por día). Ejecutar antes 69_tope_envio_diario_ensayo.sql.
BEGIN;

INSERT INTO public.app_settings (key, value, description) VALUES
  ('ranking_envio_diario_max', '21'::jsonb, 'Máximo de Bukys que cada atleta envía al ranking por día (hora de Brasília), sumando todos los envíos. Igual para Premium y Freemium.')
ON CONFLICT (key) DO NOTHING;

-- Igual que la versión vigente (SQL 65), con el tope diario de envío de vuelta:
-- se puede enviar varias veces al día (5 + 5 + 5 + 5 + 1) mientras la suma no pase de 21.
CREATE OR REPLACE FUNCTION public.buky_ranking_send(p_bukys integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
 v_uid uuid := auth.uid(); v_at timestamptz; v_cycle record; v_target date;
 v_city integer; v_daily integer; v_limit integer; v_move jsonb; v_id uuid; v_total integer;
BEGIN
 IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
 IF p_bukys IS NULL OR p_bukys <= 0 THEN RAISE EXCEPTION 'invalid_amount' USING ERRCODE = '22023'; END IF;
 SELECT u.city_code INTO v_city FROM public.users u WHERE u.id = v_uid;
 IF NOT FOUND THEN RAISE EXCEPTION 'user_not_found' USING ERRCODE = 'P0002'; END IF;
 IF v_city IS NULL THEN RAISE EXCEPTION 'city_required' USING ERRCODE = 'P0001'; END IF;
 INSERT INTO public.buky_balances(user_id) VALUES (v_uid) ON CONFLICT (user_id) DO NOTHING;
 PERFORM 1 FROM public.buky_balances b WHERE b.user_id = v_uid FOR UPDATE;
 v_at := clock_timestamp();
 SELECT * INTO v_cycle FROM public.buky_month_cycle(v_at);
 IF v_cycle.state = 'frozen' AND public.buky_setting_text('ranking_permitir_enviar_congelado', 'false') <> 'true' THEN
   RAISE EXCEPTION 'ranking_frozen' USING ERRCODE = 'P0001';
 END IF;
 v_target := CASE WHEN v_cycle.state = 'frozen' THEN (v_cycle.cycle_start + interval '1 month')::date ELSE v_cycle.cycle_start END;
 PERFORM pg_advisory_xact_lock(hashtextextended(v_target::text, 5301));
 -- Se comprueba nuevamente el reloj tras esperar el bloqueo, para no enviar al mes cerrado.
 v_at := clock_timestamp();
 SELECT * INTO v_cycle FROM public.buky_month_cycle(v_at);
 IF v_cycle.state = 'frozen' AND public.buky_setting_text('ranking_permitir_enviar_congelado', 'false') <> 'true' THEN
   RAISE EXCEPTION 'ranking_frozen' USING ERRCODE = 'P0001';
 END IF;
 IF v_target <> (CASE WHEN v_cycle.state = 'frozen' THEN (v_cycle.cycle_start + interval '1 month')::date ELSE v_cycle.cycle_start END)
    OR EXISTS (SELECT 1 FROM public.buky_ranking_cycles c WHERE c.cycle_start = v_target) THEN
   RAISE EXCEPTION 'ranking_cycle_changed' USING ERRCODE = 'P0001';
 END IF;
 -- 69: tope diario de envío, el mismo para Premium y Freemium (ranking_envio_diario_max, 21).
 v_limit := greatest(0, public.buky_setting_num('ranking_envio_diario_max', 21)::integer);
 SELECT coalesce(sum(s.amount), 0)::integer INTO v_daily FROM public.buky_ranking_sends s
 WHERE s.user_id = v_uid AND s.local_day = (v_at AT TIME ZONE public.buky_tz())::date;
 IF p_bukys > v_limit - v_daily THEN RAISE EXCEPTION 'daily_send_limit' USING ERRCODE = 'P0001'; END IF;
 v_move := public.apply_buky_movement(v_uid, 'sent', -p_bukys, 'ranking_month', v_target::text, NULL, 'Ranking mensal');
 INSERT INTO public.buky_ranking_sends(cycle_start, user_id, city_code, amount, local_day, ledger_id, created_at)
 VALUES (v_target, v_uid, v_city, p_bukys, (v_at AT TIME ZONE public.buky_tz())::date, (v_move->>'ledger_id')::bigint, v_at)
 RETURNING id INTO v_id;
 SELECT sum(s.amount)::integer INTO v_total FROM public.buky_ranking_sends s WHERE s.cycle_start = v_target AND s.user_id = v_uid;
 RETURN jsonb_build_object('send_id', v_id, 'cycle_start', v_target, 'sent', p_bukys,
   'total_sent', v_total, 'sent_today', v_daily + p_bukys, 'daily_limit', v_limit, 'balance', (v_move->>'balance')::integer);
END $function$;

-- Cuánto envió hoy el atleta y cuánto le queda, para mostrarlo antes de enviar.
CREATE OR REPLACE FUNCTION public.buky_ranking_send_status()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_uid uuid := auth.uid(); v_limit integer; v_daily integer;
BEGIN
 IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
 v_limit := greatest(0, public.buky_setting_num('ranking_envio_diario_max', 21)::integer);
 SELECT coalesce(sum(s.amount), 0)::integer INTO v_daily FROM public.buky_ranking_sends s
 WHERE s.user_id = v_uid AND s.local_day = (clock_timestamp() AT TIME ZONE public.buky_tz())::date;
 RETURN jsonb_build_object('sent_today', v_daily, 'daily_limit', v_limit, 'remaining', greatest(0, v_limit - v_daily));
END $function$;
REVOKE ALL ON FUNCTION public.buky_ranking_send_status() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_ranking_send_status() TO authenticated, service_role;

COMMIT;
