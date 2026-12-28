-- 75 · ENSAYO. Ejecutar completo en el SQL Editor ANTES del archivo real.
-- Aplica los cambios y SIEMPRE termina en error para deshacer todo.
-- Resultado esperado: ERROR ... DRYRUN75_OK_ROLLED_BACK {...}. No queda ningún cambio.
BEGIN;

-- ---------------------------------------------------------------- libre + ruta
CREATE OR REPLACE FUNCTION public.buky_free_allowed(p_user_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT EXISTS (SELECT 1 FROM public.buky_route_testers WHERE user_id = p_user_id)
      OR EXISTS (SELECT 1 FROM public.users u JOIN public.br_cities c ON c.code = u.city_code
                  WHERE u.id = p_user_id AND c.buky_free_enabled)
$$;
REVOKE ALL ON FUNCTION public.buky_free_allowed(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.buky_free_allowed(uuid) TO service_role;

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
    free_km_per_buky = CASE WHEN v_session.mode = 'free' THEN CASE WHEN (p_stats ->> 'free_km_per_buky')::numeric BETWEEN 0.5 AND 10 THEN (p_stats ->> 'free_km_per_buky')::numeric ELSE public.buky_free_km_per_buky() END ELSE NULL END,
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

-- ---------------------------------------------------------------- Kit 3buk
INSERT INTO public.app_settings (key, value) VALUES ('buky_kit_min_found', '30') ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.buky_kit_status()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE u uuid:=auth.uid(); m date:=date_trunc('month',now() AT TIME ZONE public.buky_tz())::date; n integer; k public.buky_kit_participations;
BEGIN
 IF u IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE='42501'; END IF;
 SELECT coalesce((SELECT b.found_total FROM public.buky_balances b WHERE b.user_id=u),0) INTO n;
 SELECT * INTO k FROM public.buky_kit_participations x WHERE x.user_id=u AND x.cycle_start=m;
 RETURN jsonb_build_object('cycle_start',m,'found_total',n,'minimum',public.buky_setting_num('buky_kit_min_found',30)::integer,
   -- 65: sin invitación cuando kit_requires_invite es false (por defecto).
   'invited', public.buky_setting_text('kit_requires_invite','false') <> 'true'
              OR EXISTS(SELECT 1 FROM public.buky_admin_kit_invites i WHERE i.user_id=u AND i.cycle_start=m),
   'participation_id',k.participation_id,
   'campaign_id',(SELECT p.campaign_id FROM public.participations p WHERE p.id=k.participation_id));
END $function$;

CREATE OR REPLACE FUNCTION public.buky_kit_begin(p_campaign_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE u uuid:=auth.uid(); m date:=date_trunc('month',now() AT TIME ZONE public.buky_tz())::date; v_id uuid; k public.buky_kit_participations;
BEGIN
 IF u IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text||':'||m::text,5501));
 IF coalesce((SELECT b.found_total FROM public.buky_balances b WHERE b.user_id=u),0)<public.buky_setting_num('buky_kit_min_found',30) THEN RAISE EXCEPTION 'kit_min_found' USING ERRCODE='P0001'; END IF;
 -- 65: la invitación solo se exige si kit_requires_invite es true.
 IF public.buky_setting_text('kit_requires_invite','false') = 'true'
    AND NOT EXISTS(SELECT 1 FROM public.buky_admin_kit_invites i WHERE i.user_id=u AND i.cycle_start=m) THEN
   RAISE EXCEPTION 'kit_not_invited' USING ERRCODE='P0001';
 END IF;
 SELECT * INTO k FROM public.buky_kit_participations x WHERE x.user_id=u AND x.cycle_start=m;
 IF FOUND THEN
   IF NOT EXISTS(SELECT 1 FROM public.participations p WHERE p.id=k.participation_id AND p.campaign_id=p_campaign_id) THEN RAISE EXCEPTION 'kit_already_started' USING ERRCODE='P0001'; END IF;
   RETURN jsonb_build_object('id',k.participation_id,'duplicate',true);
 END IF;
 IF NOT EXISTS(SELECT 1 FROM public.campaigns c WHERE c.id=p_campaign_id AND c.status='Aberto'
   AND (now() AT TIME ZONE public.buky_tz())::date BETWEEN c.start_date AND c.end_date) THEN RAISE EXCEPTION 'campaign_not_open' USING ERRCODE='P0001'; END IF;
 INSERT INTO public.participations(user_id,campaign_id,status) VALUES(u,p_campaign_id,'Em curso') ON CONFLICT(user_id,campaign_id) DO NOTHING;
 SELECT p.id INTO v_id FROM public.participations p WHERE p.user_id=u AND p.campaign_id=p_campaign_id;
 INSERT INTO public.buky_kit_participations(cycle_start,user_id,participation_id) VALUES(m,u,v_id);
 RETURN jsonb_build_object('id',v_id,'duplicate',false);
END $function$;

CREATE OR REPLACE FUNCTION public.buky_admin_invite_sponsorship(p_user uuid, p_kind text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_month date := date_trunc('month',now() AT TIME ZONE public.buky_tz())::date; v_edition uuid; v_created boolean;
BEGIN
 IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 IF p_kind IS NULL OR p_kind NOT IN ('kit','patrocinio') THEN RAISE EXCEPTION 'invalid_kind'; END IF;
 PERFORM 1 FROM public.users WHERE id=p_user;
 IF NOT FOUND THEN RAISE EXCEPTION 'user_not_found'; END IF;
 IF p_kind='kit' THEN
   IF coalesce((SELECT b.found_total FROM public.buky_balances b WHERE b.user_id=p_user),0)<public.buky_setting_num('buky_kit_min_found',30) THEN RAISE EXCEPTION 'kit_min_found'; END IF;
   INSERT INTO public.buky_admin_kit_invites(cycle_start,user_id,invited_by) VALUES(v_month,p_user,auth.uid()) ON CONFLICT DO NOTHING;
   v_created:=FOUND;
   IF v_created THEN PERFORM public.notify_event(p_user,'buky_kit_invite','kit-invite:'||v_month::text,
     'Convite para o Kit 3buk','Você recebeu um convite para o Kit 3buk. Confira as informações no app.'); END IF;
   RETURN jsonb_build_object('created',v_created,'cycle_start',v_month);
 END IF;
 IF public.buky_sponsor_requires_premium() AND NOT coalesce(public.user_is_premium(p_user),false) THEN RAISE EXCEPTION 'premium_required'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_user::text, 5401));
 SELECT e.id INTO v_edition FROM public.buky_sponsorship_editions e WHERE e.status='open'
   AND (now() AT TIME ZONE public.buky_tz())::date BETWEEN e.starts_on AND e.ends_on ORDER BY e.starts_on DESC,e.id LIMIT 1;
 IF v_edition IS NULL THEN RAISE EXCEPTION 'no_open_edition'; END IF;
 SELECT NOT EXISTS(SELECT 1 FROM public.buky_sponsorship_invites i WHERE i.edition_id=v_edition AND i.user_id=p_user) INTO v_created;
 PERFORM public.admin_buky_sponsorship_invite(v_edition,p_user,true);
 RETURN jsonb_build_object('created',v_created,'edition_id',v_edition);
END $$;

-- ---------------------------------------------------------------- creación de rutas por ciudad
ALTER TABLE public.br_cities ADD COLUMN IF NOT EXISTS buky_athlete_routes_enabled boolean NOT NULL DEFAULT true;

CREATE OR REPLACE FUNCTION public.buky_check_city_routes()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NEW.kind = 'athlete' AND NOT public.buky_is_route_tester()
     AND EXISTS (SELECT 1 FROM public.br_cities WHERE code = NEW.city_code AND NOT buky_athlete_routes_enabled) THEN
    RAISE EXCEPTION 'city_routes_disabled' USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.buky_check_city_routes() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS buky_routes_city_enabled ON public.buky_routes;
CREATE TRIGGER buky_routes_city_enabled BEFORE INSERT ON public.buky_routes
  FOR EACH ROW EXECUTE FUNCTION public.buky_check_city_routes();

CREATE OR REPLACE FUNCTION public.buky_admin_set_athlete_routes_enabled(p_city_code integer, p_enabled boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  IF p_enabled IS NULL THEN RAISE EXCEPTION 'invalid_value' USING ERRCODE = '22023'; END IF;
  UPDATE public.br_cities SET buky_athlete_routes_enabled = p_enabled WHERE code = p_city_code;
  IF NOT FOUND THEN RAISE EXCEPTION 'city_not_found' USING ERRCODE = 'P0002'; END IF;
END $$;
REVOKE ALL ON FUNCTION public.buky_admin_set_athlete_routes_enabled(integer, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_admin_set_athlete_routes_enabled(integer, boolean) TO authenticated;

-- ---------------------------------------------------------------- mapa de calor
CREATE OR REPLACE FUNCTION public.admin_buky_heat(p_city_code integer, p_days integer DEFAULT NULL::integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE result jsonb;
BEGIN
  IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
  IF p_days IS NOT NULL AND p_days NOT IN (7,30) THEN RAISE EXCEPTION 'invalid_period' USING ERRCODE='22023'; END IF;
  WITH selected AS (SELECT * FROM public.buky_heat_ingested WHERE city_code=p_city_code AND (p_days IS NULL OR day >= (now() AT TIME ZONE public.buky_tz())::date - (p_days-1))),
    totals AS (SELECT count(*) sessions,count(DISTINCT user_id) athletes FROM selected),
    cells AS (SELECT c.cell_x x,c.cell_y y,sum(c.hits)::integer hits,count(DISTINCT s.user_id)::integer athletes FROM selected s JOIN public.buky_heat_contributions c ON c.session_id=s.session_id GROUP BY c.cell_x,c.cell_y)
  SELECT jsonb_build_object('sessions',t.sessions,'athletes',t.athletes,'cells',coalesce((SELECT jsonb_agg(to_jsonb(c)) FROM cells c),'[]'::jsonb)) INTO result FROM totals t;
  RETURN result;
END $$;

-- Una sola vez: vacía el mapa (datos derivados) para rehacerlo sin los 200 m iniciales y finales.
-- Después, en Admin → Mapa de calor, pulsar «Recalcular histórico».
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.app_settings WHERE key = 'heat_trim_applied') THEN
    DELETE FROM public.buky_heat_cells;
    DELETE FROM public.buky_heat_ingested;  -- las contribuciones caen en cascada
    INSERT INTO public.app_settings (key, value) VALUES ('heat_trim_applied', 'true');
  END IF;
END $$;

-- ---------------------------------------------------------------- parceiros
CREATE OR REPLACE FUNCTION public.admin_buky_sponsor_delete(p_id uuid)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
  BEGIN
    DELETE FROM public.buky_sponsors WHERE id = p_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'sponsor_not_found' USING ERRCODE = 'P0002'; END IF;
  EXCEPTION WHEN foreign_key_violation THEN
    -- Con cupones, descuentos o equipo no se borra: se desactiva para no perder historial.
    RAISE EXCEPTION 'sponsor_in_use' USING ERRCODE = 'P0001';
  END;
END $$;
REVOKE ALL ON FUNCTION public.admin_buky_sponsor_delete(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_buky_sponsor_delete(uuid) TO authenticated;

DO $$
BEGIN
  RAISE EXCEPTION 'DRYRUN75_OK_ROLLED_BACK %', jsonb_build_object(
    'kit_min', public.buky_setting_num('buky_kit_min_found', 0),
    'kit_elegibles', (SELECT count(*) FROM public.buky_balances WHERE found_total >= public.buky_setting_num('buky_kit_min_found', 30)),
    'mapa_por_recalcular', (SELECT count(*) FROM public.buky_sessions WHERE mode = 'free' AND status = 'valid' AND track_path IS NOT NULL AND start_city_code IS NOT NULL));
END $$;
ROLLBACK;
