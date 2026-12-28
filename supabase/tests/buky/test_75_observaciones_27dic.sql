-- 75: libre + ruta, mínimo del kit, rutas por ciudad y parceiros.
\c - postgres
\i :sqldir/52_fase1_limites.sql
\i :sqldir/53_ranking_mensual.sql
\i :sqldir/54_admin_ranking.sql
\i :sqldir/55_kit_patrocinio_flujo.sql
\i :sqldir/57_ajustes_ronda2.sql
\i :sqldir/75_observaciones_cliente_27dic.sql
\i :sqldir/75_observaciones_cliente_27dic.sql
BEGIN;
INSERT INTO public.users(id, email, name, role, plan, city_code) VALUES
 ('75000000-0000-0000-0000-000000000001', 'mix75@buky.test', 'Mixto 75', 'USUARIO', 'Freemium', 3302700),
 ('75000000-0000-0000-0000-000000000002', 'adm75@buky.test', 'Admin 75', 'ADMIN', 'Premium', 3302700);
UPDATE public.br_cities SET buky_free_enabled = true WHERE code = 3302700;
UPDATE public.app_settings SET value = '5' WHERE key IN ('buky_daily_sessions_freemium', 'buky_daily_sessions_premium');
INSERT INTO public.buky_routes(id, name, city_code, kind, length_m) VALUES
 ('75000000-0000-0000-0000-000000000003', 'Oficial 75', 3302700, 'official', 1000);
INSERT INTO public.buky_points(id, route_id, seq, label, lat, lon) VALUES
 ('75000000-0000-0000-0000-000000000004', '75000000-0000-0000-0000-000000000003', 1, 'P1', -22.9, -43.1);
SELECT set_config('request.jwt.claim.sub', '75000000-0000-0000-0000-000000000001', true);
DO $$ DECLARE r jsonb; BEGIN
 -- Sesión libre: cuenta una marca por distancia y un punto de ruta oficial.
 PERFORM public.buky_start_session('75000000-0000-0000-0000-000000000101', NULL, '{"platform":"native"}', 'free');
 r := public.buky_finalize_session('75000000-0000-0000-0000-000000000101', '75000000-0000-0000-0000-000000000001', 'valid', NULL, '{}',
   jsonb_build_array(
     jsonb_build_object('km_mark', 0.5, 'passed_at', now(), 'valid', true),
     jsonb_build_object('point_id', '75000000-0000-0000-0000-000000000004', 'passed_at', now(), 'valid', true)));
 IF (r->>'bukys')::int <> 2 THEN RAISE EXCEPTION 'libre + punto: %', r; END IF;
 IF NOT EXISTS (SELECT 1 FROM public.buky_passes WHERE session_id = '75000000-0000-0000-0000-000000000101'
                AND route_kind = 'official' AND route_id = '75000000-0000-0000-0000-000000000003') THEN RAISE EXCEPTION 'punto sin ruta'; END IF;
 -- Sesión de ruta: también acepta la marca por distancia recorrida fuera.
 PERFORM public.buky_start_session('75000000-0000-0000-0000-000000000102', '75000000-0000-0000-0000-000000000003', '{"platform":"native"}', 'route');
 r := public.buky_finalize_session('75000000-0000-0000-0000-000000000102', '75000000-0000-0000-0000-000000000001', 'valid', NULL, '{}',
   jsonb_build_array(jsonb_build_object('km_mark', 0.5, 'passed_at', now(), 'valid', true)));
 IF (r->>'bukys')::int <> 1 THEN RAISE EXCEPTION 'ruta + marca: %', r; END IF;
 -- Kit: mínimo configurable.
 IF (public.buky_kit_status()->>'minimum')::int <> 30 THEN RAISE EXCEPTION 'mínimo kit'; END IF;
 -- Rutas por ciudad.
 UPDATE public.br_cities SET buky_athlete_routes_enabled = false WHERE code = 3302700;
 BEGIN
  INSERT INTO public.buky_routes(name, city_code, kind, owner_id, length_m) VALUES ('Bloqueada', 3302700, 'athlete', '75000000-0000-0000-0000-000000000001', 1000);
  RAISE EXCEPTION 'ruta aceptada';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'city_routes_disabled' THEN RAISE; END IF; END;
END $$;
SELECT set_config('request.jwt.claim.sub', '75000000-0000-0000-0000-000000000002', true);
DO $$ DECLARE s uuid; BEGIN
 s := public.admin_buky_sponsor_save(NULL, '{"name":"Parceiro 75"}');
 PERFORM public.admin_buky_sponsor_delete(s);
 IF EXISTS (SELECT 1 FROM public.buky_sponsors WHERE id = s) THEN RAISE EXCEPTION 'no borrado'; END IF;
 s := public.admin_buky_sponsor_save(NULL, '{"name":"Con equipo 75"}');
 INSERT INTO public.buky_sponsor_members(sponsor_id, user_id, role) VALUES (s, '75000000-0000-0000-0000-000000000001', 'owner');
 BEGIN
  PERFORM public.admin_buky_sponsor_delete(s);
  RAISE EXCEPTION 'borrado con historial';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM <> 'sponsor_in_use' THEN RAISE; END IF; END;
END $$;
ROLLBACK;
