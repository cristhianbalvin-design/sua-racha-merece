-- Paso 58: cierre de prueba reversible del ranking mensual.
BEGIN;
INSERT INTO public.app_settings(key,value,description) VALUES
 ('ranking_modo_prueba','false'::jsonb,'Modo de prueba administrativo del ranking mensual')
ON CONFLICT (key) DO NOTHING;
ALTER TABLE public.buky_ranking_cycles
 ADD COLUMN IF NOT EXISTS is_test boolean NOT NULL DEFAULT false,
 ADD COLUMN IF NOT EXISTS closed_by uuid REFERENCES public.users(id);

CREATE OR REPLACE FUNCTION public.buky_ranking_monthly(p_scope text DEFAULT 'city', p_limit integer DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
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
   SELECT r.*, u.name, u.nickname, u.avatar_url FROM ranked r JOIN public.users u ON u.id = r.user_id
 )
 SELECT (SELECT count(*)::integer FROM display),
   coalesce((SELECT jsonb_agg(jsonb_build_object('pos', x.pos, 'initials', public.buky_initials(x.name),
     'nickname', x.nickname, 'avatar_url', x.avatar_url, 'bukys', x.bukys, 'score', x.score,
     'days_done', x.days_done, 'month_days', x.month_days, 'multiplier', x.multiplier,
     'premium', x.premium, 'me', x.user_id = v_uid) ORDER BY x.pos)
     FROM display x WHERE x.pos <= v_limit OR x.user_id = v_uid), '[]'::jsonb),
   (SELECT jsonb_build_object('pos', x.pos, 'bukys', x.bukys, 'score', x.score, 'days_done', x.days_done,
      'month_days', x.month_days, 'multiplier', x.multiplier, 'premium', x.premium) FROM display x WHERE x.user_id = v_uid)
 INTO v_total, v_items, v_me;
 RETURN jsonb_build_object('cycle_start', v_cycle.cycle_start, 'cycle_end', v_cycle.cycle_end,
   'state', v_cycle.state, 'closes_at', v_cycle.closes_at, 'resumes_at', v_cycle.resumes_at,
   'scope', p_scope, 'city_code', v_city, 'limit', v_limit, 'total', v_total, 'items', v_items, 'me', v_me);
END $$;

-- Solo invocada bajo el bloqueo del ciclo por funciones privilegiadas.
CREATE OR REPLACE FUNCTION public.buky_ranking_undo_test_core(p_cycle date)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE r record; v_mov jsonb; v_balances jsonb := '[]'::jsonb; v_key text;
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended(p_cycle::text, 5301));
 IF NOT EXISTS (SELECT 1 FROM public.buky_ranking_cycles c WHERE c.cycle_start=p_cycle AND c.is_test) THEN
   RAISE EXCEPTION 'not_a_test_cycle';
 END IF;
 FOR r IN SELECT x.user_id,x.amount FROM public.buky_ranking_resets x WHERE x.cycle_start=p_cycle ORDER BY x.user_id LOOP
   v_key := 'ranking_reset_undo:'||p_cycle::text||':'||r.user_id::text;
   -- Cada prueba posterior necesita otra clave: el libro conserva la reversión anterior.
   IF EXISTS (SELECT 1 FROM public.buky_ledger l WHERE l.user_id=r.user_id AND l.idempotency_key=v_key) THEN
     v_key := v_key || ':' || clock_timestamp()::text;
   END IF;
   v_mov := public.apply_buky_movement(r.user_id,'adjust',r.amount,'ranking_reset_undo',p_cycle::text,v_key,'Reversão do teste do ranking');
   v_balances := v_balances || jsonb_build_array(jsonb_build_object('user_id',r.user_id,'restored',r.amount,'balance',(v_mov->>'balance')::integer));
 END LOOP;
 DELETE FROM public.buky_ranking_resets x WHERE x.cycle_start=p_cycle;
 DELETE FROM public.buky_ranking_announcements x WHERE x.cycle_start=p_cycle;
 DELETE FROM public.buky_ranking_results x WHERE x.cycle_start=p_cycle;
 DELETE FROM public.notification_event_keys k WHERE k.kind='ranking_top3_announced' AND k.event_id='ranking-top3:'||p_cycle::text;
 DELETE FROM public.buky_ranking_cycles c WHERE c.cycle_start=p_cycle;
 RETURN jsonb_build_object('cycle_start',p_cycle,'balances_restored',v_balances);
END $$;

CREATE OR REPLACE FUNCTION public.buky_ranking_close_core(p_month date, p_cutoff timestamptz, p_now timestamptz, p_is_test boolean, p_notify boolean, p_reset boolean, p_admin uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
 v_month date := date_trunc('month', p_month::timestamp)::date;
 v_end date := (v_month + interval '1 month - 1 day')::date;
 v_close timestamptz := (v_end + public.buky_setting_text('ranking_close_time', '12:00')::time) AT TIME ZONE public.buky_tz();
 v_mode text := CASE WHEN NOT p_notify THEN 'ninguno' WHEN p_is_test THEN 'top3' ELSE public.buky_setting_text('ranking_top3_notifica', 'top3') END; v_count integer; r record;
 v_notifications integer := 0; v_key text;
 v_balance integer; v_at_close integer; v_amount integer; v_mov jsonb; v_reset_count integer := 0; v_reset_sum bigint := 0;
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended(v_month::text, 5301));
 INSERT INTO public.buky_ranking_cycles(cycle_start, cycle_end, closes_at, closed_at, is_test, closed_by)
 VALUES (v_month, v_end, v_close, p_now, p_is_test, p_admin) ON CONFLICT (cycle_start) DO NOTHING;
 IF NOT FOUND THEN RETURN jsonb_build_object('closed', false, 'reason', 'already_closed'); END IF;
 WITH candidates AS (SELECT * FROM public.buky_ranking_candidates(v_month, p_cutoff)),
 ranked AS (
   SELECT c.*, row_number() OVER (PARTITION BY c.city_code ORDER BY c.score DESC, c.days_done DESC, c.first_sent_at, c.user_id)::integer AS city_pos,
     row_number() OVER (ORDER BY c.score DESC, c.days_done DESC, c.first_sent_at, c.user_id)::integer AS brazil_pos
   FROM candidates c
 )
 INSERT INTO public.buky_ranking_results(cycle_start, user_id, city_code, bukys, days_done, month_days,
   multiplier, score, city_position, brazil_position, premium, first_sent_at)
 SELECT v_month, x.user_id, x.city_code, x.bukys, x.days_done, x.month_days,
   x.multiplier, x.score, x.city_pos, x.brazil_pos, x.premium, x.first_sent_at FROM ranked x;
 GET DIAGNOSTICS v_count = ROW_COUNT;
 INSERT INTO public.buky_ranking_announcements(cycle_start, scope, city_code, position, user_id, bukys, score, multiplier, days_done, premium)
 SELECT v_month, 'city', x.city_code, x.city_position, x.user_id, x.bukys, x.score, x.multiplier, x.days_done, x.premium
 FROM public.buky_ranking_results x WHERE x.cycle_start = v_month AND x.city_position <= 3
 UNION ALL
 SELECT v_month, 'brazil', NULL, x.brazil_position, x.user_id, x.bukys, x.score, x.multiplier, x.days_done, x.premium
 FROM public.buky_ranking_results x WHERE x.cycle_start = v_month AND x.brazil_position <= 3;
 IF p_reset THEN
   FOR r IN SELECT b.user_id FROM public.buky_balances b WHERE b.balance > 0 ORDER BY b.user_id LOOP
     SELECT b.balance INTO v_balance FROM public.buky_balances b WHERE b.user_id=r.user_id FOR UPDATE;
     SELECT coalesce((SELECT l.balance_after FROM public.buky_ledger l WHERE l.user_id=r.user_id AND l.created_at <= p_cutoff ORDER BY l.created_at DESC, l.id DESC LIMIT 1), 0) INTO v_at_close;
     -- Si la reversión automática ocurrió después del corte real, el saldo
     -- histórico aún incluye el descuento de prueba que acabamos de compensar.
     IF NOT p_is_test THEN
       v_at_close := v_at_close + coalesce((nullif(current_setting('buky.test_undo_at_close',true),'')::jsonb ->> r.user_id::text)::integer,0);
     END IF;
     v_amount := least(v_balance, v_at_close);
     IF v_amount > 0 THEN
       v_key := 'ranking_reset:'||v_month::text||':'||r.user_id::text;
       IF p_is_test THEN v_key := v_key || ':test:' || clock_timestamp()::text; END IF;
       v_mov := public.apply_buky_movement(r.user_id,'adjust',-v_amount,'ranking_reset',v_month::text,
         v_key,'Zerados · fim do ranking mensal');
       INSERT INTO public.buky_ranking_resets(cycle_start,user_id,amount,ledger_id)
       VALUES(v_month,r.user_id,v_amount,(v_mov->>'ledger_id')::bigint);
       v_reset_count := v_reset_count + 1;
       v_reset_sum := v_reset_sum + v_amount;
     END IF;
   END LOOP;
 END IF;
 IF v_mode = 'todos' THEN
   FOR r IN SELECT u.id FROM public.users u LOOP
     IF NOT EXISTS (SELECT 1 FROM public.notification_event_keys k WHERE k.user_id = r.id AND k.kind = 'ranking_top3_announced' AND k.event_id = 'ranking-top3:' || v_month::text)
        AND coalesce((SELECT t.in_app_enabled OR t.email_enabled OR t.push_enabled FROM public.notification_types t WHERE t.kind='ranking_top3_announced'),true) THEN
       v_notifications := v_notifications + 1;
     END IF;
     PERFORM public.notify_event(r.id, 'ranking_top3_announced', 'ranking-top3:' || v_month::text,
       'Ranking mensal encerrado', 'O top 3 da sua cidade e do Brasil já está disponível no ranking.');
   END LOOP;
 ELSIF v_mode = 'top3' THEN
   FOR r IN SELECT DISTINCT a.user_id AS id FROM public.buky_ranking_announcements a WHERE a.cycle_start = v_month LOOP
     IF NOT EXISTS (SELECT 1 FROM public.notification_event_keys k WHERE k.user_id = r.id AND k.kind = 'ranking_top3_announced' AND k.event_id = 'ranking-top3:' || v_month::text)
        AND coalesce((SELECT t.in_app_enabled OR t.email_enabled OR t.push_enabled FROM public.notification_types t WHERE t.kind='ranking_top3_announced'),true) THEN
       v_notifications := v_notifications + 1;
     END IF;
     PERFORM public.notify_event(r.id, 'ranking_top3_announced', 'ranking-top3:' || v_month::text,
       'Você está no top 3!', 'Confira o resultado do ranking mensal da sua cidade e do Brasil no app.');
   END LOOP;
 END IF;
 RETURN jsonb_build_object('closed', true, 'cycle_start', v_month, 'participants', v_count, 'balances_reset', v_reset_count, 'balances_reset_total', v_reset_sum) || CASE WHEN p_is_test THEN jsonb_build_object('notifications_sent', v_notifications) ELSE '{}'::jsonb END;
END $$;

CREATE OR REPLACE FUNCTION public.buky_ranking_close_month(p_month date, p_now timestamptz)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
 v_month date := date_trunc('month', p_month::timestamp)::date;
 v_end date := (v_month + interval '1 month - 1 day')::date;
 v_close timestamptz := (v_end + public.buky_setting_text('ranking_close_time', '12:00')::time) AT TIME ZONE public.buky_tz();
 v_result jsonb; v_adjustments jsonb := '{}'::jsonb;
BEGIN
 IF p_now < v_close THEN RETURN jsonb_build_object('closed', false, 'reason', 'not_due'); END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(v_month::text, 5301));
 IF EXISTS (SELECT 1 FROM public.buky_ranking_cycles c WHERE c.cycle_start=v_month AND c.is_test) THEN
   IF now() > v_close THEN
     SELECT coalesce(jsonb_object_agg(x.user_id::text,x.amount),'{}'::jsonb) INTO v_adjustments
       FROM public.buky_ranking_resets x JOIN public.buky_ledger l ON l.id=x.ledger_id
       WHERE x.cycle_start=v_month AND l.created_at <= v_close;
   END IF;
   PERFORM public.buky_ranking_undo_test_core(v_month);
 END IF;
 PERFORM set_config('buky.test_undo_at_close',v_adjustments::text,true);
 v_result := public.buky_ranking_close_core(v_month,v_close,p_now,false,
   public.buky_setting_text('ranking_top3_notifica','top3') IN ('top3','todos'),
   coalesce((SELECT value = 'true'::jsonb FROM public.app_settings WHERE key='ranking_reset_saldo_al_cerrar'),true),NULL);
 PERFORM set_config('buky.test_undo_at_close','',true);
 RETURN v_result;
END $$;

-- Vista interna reutilizada por el cierre y por el estado tras recargar la página.
CREATE OR REPLACE FUNCTION public.buky_ranking_test_top3(p_cycle date)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT coalesce(jsonb_agg(jsonb_build_object('scope',a.scope,'position',a.position,
   'nickname',u.nickname,'alias',public.buky_initials(u.name),'city',bc.name,'city_code',r.city_code,'score',a.score)
   ORDER BY a.scope,bc.name,a.position), '[]'::jsonb)
 FROM public.buky_ranking_announcements a
 JOIN public.buky_ranking_results r ON r.cycle_start=a.cycle_start AND r.user_id=a.user_id
 JOIN public.users u ON u.id=a.user_id LEFT JOIN public.br_cities bc ON bc.code=r.city_code
 WHERE a.cycle_start=p_cycle
$$;
CREATE OR REPLACE FUNCTION public.buky_admin_ranking_close_now(p_notify boolean DEFAULT true, p_reset boolean DEFAULT false)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_cycle record; v_at timestamptz; v_result jsonb;
BEGIN
 IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'forbidden'; END IF;
 IF NOT coalesce((SELECT value='true'::jsonb FROM public.app_settings WHERE key='ranking_modo_prueba'),false) THEN RAISE EXCEPTION 'test_mode_off'; END IF;
 SELECT * INTO v_cycle FROM public.buky_month_cycle(now());
 PERFORM pg_advisory_xact_lock(hashtextextended(v_cycle.cycle_start::text,5301));
 IF EXISTS (SELECT 1 FROM public.buky_ranking_cycles c WHERE c.cycle_start=v_cycle.cycle_start) THEN RAISE EXCEPTION 'already_closed'; END IF;
 v_at := clock_timestamp();
 v_result := public.buky_ranking_close_core(v_cycle.cycle_start,v_at,v_at,true,coalesce(p_notify,true),coalesce(p_reset,false),auth.uid());
 RETURN v_result || jsonb_build_object('top3',public.buky_ranking_test_top3(v_cycle.cycle_start));
END $$;
CREATE OR REPLACE FUNCTION public.buky_admin_ranking_undo_test(p_cycle date DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_cycle date;
BEGIN
 IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'forbidden'; END IF;
 IF NOT coalesce((SELECT value='true'::jsonb FROM public.app_settings WHERE key='ranking_modo_prueba'),false) THEN RAISE EXCEPTION 'test_mode_off'; END IF;
 SELECT coalesce(p_cycle,c.cycle_start) INTO v_cycle FROM public.buky_month_cycle(now()) c;
 RETURN public.buky_ranking_undo_test_core(v_cycle);
END $$;
CREATE OR REPLACE FUNCTION public.buky_admin_test_mode_status()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_cycle record; v_closed public.buky_ranking_cycles%ROWTYPE; v_participants integer;
BEGIN
 IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'forbidden'; END IF;
 SELECT * INTO v_cycle FROM public.buky_month_cycle(now());
 SELECT * INTO v_closed FROM public.buky_ranking_cycles c WHERE c.cycle_start=v_cycle.cycle_start;
 IF v_closed.cycle_start IS NOT NULL THEN
   SELECT count(*)::integer INTO v_participants FROM public.buky_ranking_results r WHERE r.cycle_start=v_cycle.cycle_start;
 ELSE
   SELECT count(*)::integer INTO v_participants FROM public.buky_ranking_candidates(v_cycle.cycle_start,least(now(),v_cycle.closes_at));
 END IF;
 RETURN jsonb_build_object('enabled',coalesce((SELECT value='true'::jsonb FROM public.app_settings WHERE key='ranking_modo_prueba'),false),
   'cycle_start',v_cycle.cycle_start,'cycle_state',CASE WHEN v_closed.cycle_start IS NOT NULL THEN 'frozen' ELSE v_cycle.state END,
   'closed',v_closed.cycle_start IS NOT NULL,'is_test',coalesce(v_closed.is_test,false),'participants',v_participants,
   'last_closed_at',v_closed.closed_at,'top3',CASE WHEN v_closed.is_test THEN public.buky_ranking_test_top3(v_cycle.cycle_start) ELSE '[]'::jsonb END);
END $$;
CREATE OR REPLACE FUNCTION public.buky_admin_set_test_mode(p_on boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'forbidden'; END IF;
 IF p_on IS NULL THEN RAISE EXCEPTION 'invalid_value'; END IF;
 UPDATE public.app_settings SET value=to_jsonb(p_on),updated_at=now() WHERE key='ranking_modo_prueba';
 RETURN jsonb_build_object('enabled',p_on);
END $$;
REVOKE ALL ON FUNCTION public.buky_ranking_close_core(date,timestamptz,timestamptz,boolean,boolean,boolean,uuid),
 public.buky_ranking_undo_test_core(date), public.buky_ranking_test_top3(date), public.buky_ranking_close_month(date,timestamptz)
 FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.buky_admin_ranking_close_now(boolean,boolean), public.buky_admin_ranking_undo_test(date),
 public.buky_admin_test_mode_status(), public.buky_admin_set_test_mode(boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_admin_ranking_close_now(boolean,boolean), public.buky_admin_ranking_undo_test(date),
 public.buky_admin_test_mode_status(), public.buky_admin_set_test_mode(boolean) TO authenticated, service_role;
COMMIT;
