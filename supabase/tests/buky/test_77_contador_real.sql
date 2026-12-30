-- Ejecutar despu?s de los pasos anteriores, como test_76.
\c - postgres
\i :sqldir/76_kit_livre.sql
\i :sqldir/77_contador_real.sql
\i :sqldir/77_contador_real.sql
BEGIN;
INSERT INTO public.users(id, email, name, role, plan, city_code) VALUES
 ('77000000-0000-0000-0000-000000000001', 'test77@buky.test', 'Teste 77', 'USUARIO', 'Freemium', 3302700),
 ('77000000-0000-0000-0000-000000000002', 'test77b@buky.test', 'Teste 77b', 'USUARIO', 'Freemium', 3302700);
INSERT INTO public.buky_routes(id, name, city_code, kind, length_m) VALUES
 ('77000000-0000-0000-0000-000000000003', 'Oficial 77', 3302700, 'official', 1000);
INSERT INTO public.buky_points(id, route_id, seq, label, lat, lon) VALUES
 ('77000000-0000-0000-0000-000000000004', '77000000-0000-0000-0000-000000000003', 1, 'P1', -22.9, -43.1);
SELECT set_config('request.jwt.claim.sub', '77000000-0000-0000-0000-000000000001', true);
DO $$ DECLARE s jsonb; BEGIN
 IF public.buky_my_status()->'point_passes_today' <> '{}'::jsonb THEN RAISE EXCEPTION 'hist?rico inicial'; END IF;
 PERFORM public.buky_start_session('77000000-0000-0000-0000-000000000005', '77000000-0000-0000-0000-000000000003', '{"platform":"native"}', 'route');
 PERFORM public.buky_finalize_session('77000000-0000-0000-0000-000000000005', '77000000-0000-0000-0000-000000000001', 'valid', NULL, '{}', jsonb_build_array(jsonb_build_object('point_id', '77000000-0000-0000-0000-000000000004', 'passed_at', now(), 'valid', true)));
 s := public.buky_my_status()->'point_passes_today'->'77000000-0000-0000-0000-000000000004';
 IF (s->>'n')::int <> 1 OR (s->>'last_at')::timestamptz <> now() THEN RAISE EXCEPTION 'hist?rico incorreto: %', s; END IF;
 IF has_function_privilege('anon', 'public.buky_my_status()', 'EXECUTE') OR NOT has_function_privilege('authenticated', 'public.buky_my_status()', 'EXECUTE') THEN RAISE EXCEPTION 'permisos'; END IF;
 PERFORM set_config('request.jwt.claim.sub', '77000000-0000-0000-0000-000000000002', true);
 IF public.buky_my_status()->'point_passes_today' <> '{}'::jsonb THEN RAISE EXCEPTION 'hist?rico de outro usu?rio'; END IF;
END $$;
ROLLBACK;
