\c - postgres
\i :sqldir/50_patrocinio3buk.sql
\i :sqldir/50_patrocinio3buk.sql

BEGIN;
INSERT INTO public.users(id, email, name, nickname, role, city_code) VALUES
 ('50000000-0000-0000-0000-000000000001', 'f@t50', 'Free Um',     'free50', 'USUARIO', 1100015),
 ('50000000-0000-0000-0000-000000000002', 'p1@t50', 'Prem Rico',   'rico50', 'USUARIO', 1100015),
 ('50000000-0000-0000-0000-000000000003', 'p2@t50', 'Prem Pobre',  'pobre50','USUARIO', 1100015),
 ('50000000-0000-0000-0000-000000000004', 'p3@t50', 'Prem Rico 2', 'rico250','USUARIO', 1100015),
 ('50000000-0000-0000-0000-000000000099', 'adm@t50','Admin',       'adm50',  'ADMIN',   1100015);
UPDATE public.users SET plan = 'Premium', premium_until = now() + interval '30 days' WHERE id IN ('50000000-0000-0000-0000-000000000002','50000000-0000-0000-0000-000000000003','50000000-0000-0000-0000-000000000004');
SELECT public.apply_buky_movement('50000000-0000-0000-0000-000000000001', 'gift', 500, 'test', NULL, 'g50-1', 'x');
SELECT public.apply_buky_movement('50000000-0000-0000-0000-000000000002', 'gift', 350, 'test', NULL, 'g50-2', 'x');
SELECT public.apply_buky_movement('50000000-0000-0000-0000-000000000003', 'gift', 100, 'test', NULL, 'g50-3', 'x');
SELECT public.apply_buky_movement('50000000-0000-0000-0000-000000000004', 'gift', 300, 'test', NULL, 'g50-4', 'x');
CREATE FUNCTION pg_temp.as_user(p text) RETURNS void LANGUAGE sql AS $$ SELECT set_config('request.jwt.claim.sub', p, true) $$;

DO $$ DECLARE ed uuid; j jsonb; app jsonb; BEGIN
  -- Kit 3buk: umbral a 100 (si seguía en 200)
  IF (SELECT value FROM public.app_settings WHERE key = 'buky_sponsorship_min_found') <> '100'::jsonb THEN RAISE EXCEPTION 'umbral del kit'; END IF;
  -- Solo admin gestiona
  PERFORM pg_temp.as_user('50000000-0000-0000-0000-000000000002');
  BEGIN PERFORM public.admin_buky_sponsorship_editions(); RAISE EXCEPTION 'atleta listó ediciones'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM pg_temp.as_user('50000000-0000-0000-0000-000000000099');
  -- Sin edición abierta
  PERFORM pg_temp.as_user('50000000-0000-0000-0000-000000000002');
  IF public.buky_sponsorship_premium_status()->>'state' <> 'no_edition' THEN RAISE EXCEPTION 'sin edición: %', public.buky_sponsorship_premium_status(); END IF;
  PERFORM pg_temp.as_user('50000000-0000-0000-0000-000000000099');
  ed := public.admin_buky_sponsorship_edition_save(NULL, 'Edição 1', (now() AT TIME ZONE public.buky_tz())::date - 5, (now() AT TIME ZONE public.buky_tz())::date + 100, '¿Por qué mereces el patrocinio?', 'open');
  PERFORM set_config('t50.ed', ed::text, false);
  -- Límite de ediciones por año (3)
  PERFORM public.admin_buky_sponsorship_edition_save(NULL, 'Edição 2', date '2099-01-01', date '2099-04-30', 'Pergunta dois ok?', 'closed');
  PERFORM public.admin_buky_sponsorship_edition_save(NULL, 'Edição 3', date '2099-05-01', date '2099-08-31', 'Pergunta tres ok?', 'closed');
  PERFORM public.admin_buky_sponsorship_edition_save(NULL, 'Edição 3b', date '2099-09-01', date '2099-10-31', 'Pergunta tres b?', 'closed');
  BEGIN PERFORM public.admin_buky_sponsorship_edition_save(NULL, 'Edição 4', date '2099-09-01', date '2099-12-31', 'Pergunta cuatro?', 'closed'); RAISE EXCEPTION 'cuarta edición del año aceptada';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'edition_limit_reached' THEN RAISE; END IF; END;
  -- Estados del atleta
  PERFORM pg_temp.as_user('50000000-0000-0000-0000-000000000001');
  IF public.buky_sponsorship_premium_status()->>'state' <> 'locked_free' THEN RAISE EXCEPTION 'freemium bloqueado'; END IF;
  PERFORM pg_temp.as_user('50000000-0000-0000-0000-000000000003');
  IF public.buky_sponsorship_premium_status()->>'state' <> 'locked_history' THEN RAISE EXCEPTION 'historial insuficiente'; END IF;
  PERFORM pg_temp.as_user('50000000-0000-0000-0000-000000000002');
  j := public.buky_sponsorship_premium_status();
  IF j->>'state' <> 'awaiting_invite' OR j->'edition'->>'question' IS NOT NULL THEN RAISE EXCEPTION 'esperando invitación y sin ver la pregunta: %', j; END IF;
  -- Postular sin invitación
  BEGIN PERFORM public.buky_sponsorship_premium_apply(ed, '50000000-0000-0000-0000-000000000002/v.mp4', 30, 'Mi respuesta larga y sincera.'); RAISE EXCEPTION 'postuló sin invitación';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'not_invited' THEN RAISE; END IF; END;
  -- Candidatos desde el ranking Premium: solo ≥300 (rico 350, rico2 300), ordenados por historial
  PERFORM pg_temp.as_user('50000000-0000-0000-0000-000000000099');
  j := public.admin_buky_sponsorship_candidates(ed);
  IF jsonb_array_length(j) <> 2 OR (j->0->>'user_id') <> '50000000-0000-0000-0000-000000000002' OR (j->0->>'history_total')::int <> 350 THEN RAISE EXCEPTION 'candidatos: %', j; END IF;
  -- Invitar: no a Freemium ni a quien no llega al mínimo
  BEGIN PERFORM public.admin_buky_sponsorship_invite(ed, '50000000-0000-0000-0000-000000000001'); RAISE EXCEPTION 'invitó a un Freemium';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'premium_required' THEN RAISE; END IF; END;
  BEGIN PERFORM public.admin_buky_sponsorship_invite(ed, '50000000-0000-0000-0000-000000000003'); RAISE EXCEPTION 'invitó con historial bajo';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'history_too_low' THEN RAISE; END IF; END;
  PERFORM public.admin_buky_sponsorship_invite(ed, '50000000-0000-0000-0000-000000000002');
  PERFORM public.admin_buky_sponsorship_invite(ed, '50000000-0000-0000-0000-000000000002');   -- idempotente
  IF (SELECT count(*) FROM public.buky_sponsorship_invites WHERE edition_id = ed) <> 1 THEN RAISE EXCEPTION 'invitación duplicada'; END IF;
  -- Invitado ve la pregunta
  PERFORM pg_temp.as_user('50000000-0000-0000-0000-000000000002');
  j := public.buky_sponsorship_premium_status();
  IF j->>'state' <> 'invited' OR j->'edition'->>'question' IS NULL OR (j->>'video_max_seconds')::int <> 60 THEN RAISE EXCEPTION 'invitado: %', j; END IF;
  -- Validaciones de la postulación
  BEGIN PERFORM public.buky_sponsorship_premium_apply(ed, '50000000-0000-0000-0000-000000000099/v.mp4', 30, 'Mi respuesta larga y sincera.'); RAISE EXCEPTION 'video de otra carpeta';
  EXCEPTION WHEN invalid_parameter_value THEN IF SQLERRM <> 'invalid_video' THEN RAISE; END IF; END;
  BEGIN PERFORM public.buky_sponsorship_premium_apply(ed, '50000000-0000-0000-0000-000000000002/v.mp4', 61, 'Mi respuesta larga y sincera.'); RAISE EXCEPTION 'video muy largo';
  EXCEPTION WHEN invalid_parameter_value THEN IF SQLERRM <> 'video_too_long' THEN RAISE; END IF; END;
  BEGIN PERFORM public.buky_sponsorship_premium_apply(ed, '50000000-0000-0000-0000-000000000002/v.mp4', 30, 'corta'); RAISE EXCEPTION 'respuesta corta';
  EXCEPTION WHEN invalid_parameter_value THEN IF SQLERRM <> 'invalid_answer' THEN RAISE; END IF; END;
  app := public.buky_sponsorship_premium_apply(ed, '50000000-0000-0000-0000-000000000002/v.mp4', 45, 'Mi respuesta larga y sincera.');
  IF app->>'status' <> 'submitted' THEN RAISE EXCEPTION 'postulación: %', app; END IF;
  BEGIN PERFORM public.buky_sponsorship_premium_apply(ed, '50000000-0000-0000-0000-000000000002/v2.mp4', 45, 'Otra respuesta larga y sincera.'); RAISE EXCEPTION 'postuló dos veces';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'already_applied' THEN RAISE; END IF; END;
  IF public.buky_sponsorship_premium_status()->>'state' <> 'applied' THEN RAISE EXCEPTION 'estado applied'; END IF;
  -- No gasta Bukys
  IF public.buky_history_total('50000000-0000-0000-0000-000000000002') <> 350 OR (SELECT balance FROM public.buky_balances WHERE user_id = '50000000-0000-0000-0000-000000000002') <> 350 THEN RAISE EXCEPTION 'postular no debe gastar Bukys'; END IF;
  -- Evaluación por el admin; no se puede retirar la invitación tras postular
  PERFORM pg_temp.as_user('50000000-0000-0000-0000-000000000099');
  j := public.admin_buky_sponsorship_applications(ed);
  IF jsonb_array_length(j) <> 1 OR j->0->>'email' <> 'p1@t50' THEN RAISE EXCEPTION 'lista de postulaciones'; END IF;
  PERFORM public.admin_buky_sponsorship_set_status((j->0->>'id')::uuid, 'winner', 'Aprobado');
  IF (SELECT status FROM public.buky_sponsorship_applications WHERE edition_id = ed) <> 'winner' THEN RAISE EXCEPTION 'estado winner'; END IF;
  BEGIN PERFORM public.admin_buky_sponsorship_invite(ed, '50000000-0000-0000-0000-000000000002', false); RAISE EXCEPTION 'retiró invitación tras postular';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'already_applied' THEN RAISE; END IF; END;
  BEGIN PERFORM public.admin_buky_sponsorship_set_status((j->0->>'id')::uuid, 'otro'); RAISE EXCEPTION 'estado inválido';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  -- Edición cerrada: no se postula
  UPDATE public.buky_sponsorship_editions SET status = 'closed' WHERE id = ed;
  PERFORM public.admin_buky_sponsorship_invite(ed, '50000000-0000-0000-0000-000000000004');
  PERFORM pg_temp.as_user('50000000-0000-0000-0000-000000000004');
  BEGIN PERFORM public.buky_sponsorship_premium_apply(ed, '50000000-0000-0000-0000-000000000004/v.mp4', 30, 'Mi respuesta larga y sincera.'); RAISE EXCEPTION 'postuló a edición cerrada';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'edition_closed' THEN RAISE; END IF; END;
  -- Permisos y RLS
  IF has_function_privilege('anon', 'public.buky_sponsorship_premium_apply(uuid,text,integer,text)', 'EXECUTE') OR has_function_privilege('anon', 'public.admin_buky_sponsorship_editions()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.buky_history_total(uuid)', 'EXECUTE')
     OR has_table_privilege('authenticated', 'public.buky_sponsorship_applications', 'SELECT') OR has_table_privilege('authenticated', 'public.buky_sponsorship_invites', 'SELECT') THEN
    RAISE EXCEPTION 'permisos demasiado abiertos'; END IF;
  IF (SELECT public FROM storage.buckets WHERE id = 'buky-sponsor-videos') THEN RAISE EXCEPTION 'bucket de videos debe ser privado'; END IF;
END $$;
ROLLBACK;
