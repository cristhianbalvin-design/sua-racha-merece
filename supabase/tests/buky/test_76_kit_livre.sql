-- Ejecutar en la base local de pruebas, después de los pasos anteriores, como test_75.
\c - postgres
\i :sqldir/52_fase1_limites.sql
\i :sqldir/53_ranking_mensual.sql
\i :sqldir/54_admin_ranking.sql
\i :sqldir/55_kit_patrocinio_flujo.sql
\i :sqldir/57_ajustes_ronda2.sql
\i :sqldir/75_observaciones_cliente_27dic.sql
\i :sqldir/76_kit_livre.sql
\i :sqldir/76_kit_livre.sql
BEGIN;
INSERT INTO public.users(id, email, name, role, plan, city_code) VALUES
 ('76000000-0000-0000-0000-000000000001', 'test76@buky.test', 'Teste 76', 'USUARIO', 'Freemium', 3302700);
UPDATE public.br_cities SET buky_free_enabled = true WHERE code = 3302700;
UPDATE public.app_settings SET value = '47' WHERE key = 'buky_kit_min_found';
UPDATE public.app_settings SET value = '0.45' WHERE key = 'buky_free_km_per_buky';
SELECT set_config('request.jwt.claim.sub', '76000000-0000-0000-0000-000000000001', true);
DO $$ DECLARE r jsonb; BEGIN
 IF EXISTS (SELECT 1 FROM public.app_settings WHERE key = 'buky_sponsorship_min_found') THEN RAISE EXCEPTION 'ajuste duplicado'; END IF;
 IF (public.buky_my_status()->>'sponsorship_min')::numeric <> 47 OR (public.buky_kit_status()->>'minimum')::numeric <> 47 THEN RAISE EXCEPTION 'mínimos divergentes'; END IF;
 IF public.buky_free_km_per_buky() <> 0.45 THEN RAISE EXCEPTION '0.45 rechazado'; END IF;
 PERFORM public.buky_start_session('76000000-0000-0000-0000-000000000002', NULL, '{"platform":"native"}', 'free');
 r := public.buky_finalize_session('76000000-0000-0000-0000-000000000002', '76000000-0000-0000-0000-000000000001', 'valid', NULL, '{"free_km_per_buky":0.45}', '[]');
 IF (SELECT free_km_per_buky FROM public.buky_sessions WHERE id = '76000000-0000-0000-0000-000000000002') <> 0.45 THEN RAISE EXCEPTION '0.45 no persistido: %', r; END IF;
 UPDATE public.app_settings SET value = '0.09' WHERE key = 'buky_free_km_per_buky';
 IF public.buky_free_km_per_buky() <> 1.5 THEN RAISE EXCEPTION 'límite inferior'; END IF;
 UPDATE public.app_settings SET value = '10.01' WHERE key = 'buky_free_km_per_buky';
 IF public.buky_free_km_per_buky() <> 1.5 THEN RAISE EXCEPTION 'límite superior'; END IF;
 IF has_function_privilege('authenticated', 'public.buky_free_km_per_buky()', 'EXECUTE') OR NOT has_function_privilege('authenticated', 'public.buky_my_status()', 'EXECUTE') OR NOT has_function_privilege('service_role', 'public.buky_finalize_session(uuid,uuid,text,text,jsonb,jsonb,text,text)', 'EXECUTE') THEN RAISE EXCEPTION 'permisos'; END IF;
END $$;
ROLLBACK;
