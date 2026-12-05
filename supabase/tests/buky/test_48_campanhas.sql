\c - postgres
\i :sqldir/48_campanhas.sql
\i :sqldir/48_campanhas.sql

-- Pruebas del paso 48 (campañas por mérito). Todo dentro de una transacción que se revierte.
BEGIN;

-- ---------- 1. Calendario (hora de São Paulo) ----------
DO $$ DECLARE r record; n integer; BEGIN
  -- Noviembre 2026 (30 días): 1–14 cierre 15 · 16–29 cierre 30
  PERFORM public.buky_campaign_generate(timestamptz '2026-11-10 12:00-03');
  SELECT * INTO r FROM public.buky_campaigns WHERE code = '2026-11-1' AND plan = 'free';
  IF r.name <> 'Novembro 1' OR r.send_starts_on <> date '2026-11-01' OR r.send_ends_on <> date '2026-11-14' OR r.close_day <> date '2026-11-15' OR r.status <> 'open' THEN
    RAISE EXCEPTION 'nov campaña 1: %', to_jsonb(r); END IF;
  SELECT * INTO r FROM public.buky_campaigns WHERE code = '2026-11-2' AND plan = 'premium';
  IF r.name <> 'Novembro 2' OR r.send_starts_on <> date '2026-11-16' OR r.send_ends_on <> date '2026-11-29' OR r.close_day <> date '2026-11-30' OR r.status <> 'scheduled' THEN
    RAISE EXCEPTION 'nov campaña 2: %', to_jsonb(r); END IF;
  -- Diciembre 2026 (31 días): 16–30 cierre 31 → 15 días de envío
  PERFORM public.buky_campaign_generate(timestamptz '2026-12-03 12:00-03');
  SELECT * INTO r FROM public.buky_campaigns WHERE code = '2026-12-2' AND plan = 'free';
  IF r.send_ends_on <> date '2026-12-30' OR r.close_day <> date '2026-12-31' OR r.send_ends_on - r.send_starts_on + 1 <> 15 THEN
    RAISE EXCEPTION 'dic campaña 2: %', to_jsonb(r); END IF;
  -- Febrero 2027 (28 días): 1–14 · 16–27 cierre 28 → 14 y 12 días
  PERFORM public.buky_campaign_generate(timestamptz '2027-02-05 12:00-03');
  SELECT * INTO r FROM public.buky_campaigns WHERE code = '2027-02-1' AND plan = 'free';
  IF r.send_ends_on - r.send_starts_on + 1 <> 14 THEN RAISE EXCEPTION 'feb 1: %', to_jsonb(r); END IF;
  SELECT * INTO r FROM public.buky_campaigns WHERE code = '2027-02-2' AND plan = 'premium';
  IF r.send_ends_on <> date '2027-02-27' OR r.close_day <> date '2027-02-28' OR r.send_ends_on - r.send_starts_on + 1 <> 12 THEN
    RAISE EXCEPTION 'feb 2: %', to_jsonb(r); END IF;
  -- Generar en la segunda mitad de mayo: la campaña 1 (cierre 15) ya pasó y no se crea; la 2 abre hoy
  n := public.buky_campaign_generate(timestamptz '2027-05-16 12:00-03');
  IF EXISTS (SELECT 1 FROM public.buky_campaigns WHERE code = '2027-05-1') THEN RAISE EXCEPTION 'creó una campaña ya vencida'; END IF;
  IF n <> 10 THEN RAISE EXCEPTION 'mayo: se esperaban 10 campañas nuevas y fueron %', n; END IF;
  IF (SELECT status FROM public.buky_campaigns WHERE code = '2027-05-2' AND plan = 'free') <> 'open' THEN RAISE EXCEPTION 'mayo 2 debe estar abierta'; END IF;
  IF public.buky_campaign_generate(timestamptz '2027-05-16 12:00-03') <> 0 THEN RAISE EXCEPTION 'generate no es idempotente'; END IF;
END $$;

-- El calendario simulado no debe mezclarse con las campañas de prueba que siguen
DELETE FROM public.buky_campaigns WHERE code !~ '^T48';

-- ---------- 2. Multiplicador y puntaje ----------
DO $$ DECLARE n integer; h integer; s integer; BEGIN
  FOREACH n IN ARRAY ARRAY[12, 13, 14, 15] LOOP
    h := ceil(n::numeric * 0.5)::integer; s := ceil(n::numeric * 0.7)::integer;
    IF public.buky_campaign_multiplier(h - 1, n) <> 1 OR public.buky_campaign_multiplier(h, n) <> 1.1
       OR public.buky_campaign_multiplier(s - 1, n) <> 1.1 OR public.buky_campaign_multiplier(s, n) <> 1.3
       OR public.buky_campaign_multiplier(n - 1, n) <> 1.3 OR public.buky_campaign_multiplier(n, n) <> 1.5 THEN
      RAISE EXCEPTION 'umbrales incorrectos para % días', n; END IF;
  END LOOP;
  -- Días necesarios según el documento: 15 → 15/11/8 · 14 → 14/10/7 · 13 → 13/10/7 · 12 → 12/9/6
  IF public.buky_campaign_multiplier(11, 15) <> 1.3 OR public.buky_campaign_multiplier(10, 15) <> 1.1 OR public.buky_campaign_multiplier(8, 15) <> 1.1 OR public.buky_campaign_multiplier(7, 15) <> 1
     OR public.buky_campaign_multiplier(10, 13) <> 1.3 OR public.buky_campaign_multiplier(9, 13) <> 1.1 OR public.buky_campaign_multiplier(7, 13) <> 1.1 OR public.buky_campaign_multiplier(6, 13) <> 1
     OR public.buky_campaign_multiplier(9, 12) <> 1.3 OR public.buky_campaign_multiplier(8, 12) <> 1.1 OR public.buky_campaign_multiplier(6, 12) <> 1.1 OR public.buky_campaign_multiplier(5, 12) <> 1 THEN
    RAISE EXCEPTION 'tabla de días del documento'; END IF;
  IF 88::numeric * public.buky_campaign_multiplier(7, 14) <> 96.8::numeric THEN RAISE EXCEPTION '88 x 1,1 debe dar 96,8'; END IF;
  BEGIN PERFORM public.buky_campaign_multiplier(1, 0); RAISE EXCEPTION 'debió rechazar cero días';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM public.buky_campaign_multiplier(15, 14); RAISE EXCEPTION 'debió rechazar más días que los de envío';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END $$;

-- ---------- 3. Datos del ciclo completo ----------
INSERT INTO public.users(id, email, name, nickname, role, city_code) VALUES
 ('48000000-0000-0000-0000-000000000001', 'u1@t48', 'Ana Um',       'ana48',   'USUARIO', 1100015),
 ('48000000-0000-0000-0000-000000000002', 'u2@t48', 'Bia Dois',     'bia48',   'USUARIO', 1100015),
 ('48000000-0000-0000-0000-000000000003', 'u3@t48', 'Caio Tres',    'caio48',  'USUARIO', 1100015),
 ('48000000-0000-0000-0000-000000000004', 'u4@t48', 'Duda Quatro',  'duda48',  'USUARIO', 1100015),
 ('48000000-0000-0000-0000-000000000005', 'u5@t48', 'Edu Cinco',    'edu48',   'USUARIO', 1100015),
 ('48000000-0000-0000-0000-000000000006', 'u6@t48', 'Fabi Seis',    'fabi48',  'USUARIO', 1100015),
 ('48000000-0000-0000-0000-000000000007', 'u7@t48', 'Gui Premium',  'gui48',   'USUARIO', 1100015),
 ('48000000-0000-0000-0000-000000000008', 'u8@t48', 'Hugo Rio',     'hugo48',  'USUARIO', 3304557),
 ('48000000-0000-0000-0000-000000000009', 'u9@t48', 'Ivo Nove',     'ivo48',   'USUARIO', 1100015),
 ('48000000-0000-0000-0000-000000000011', 'u11@t48','Kaka Onze',    'kaka48',  'USUARIO', 1100015),
 ('48000000-0000-0000-0000-000000000012', 'u12@t48','Lia Doze',     'lia48',   'USUARIO', 1100015),
 ('48000000-0000-0000-0000-000000000013', 'u13@t48','Malu Treze',   'malu48',  'USUARIO', 1100015),
 ('48000000-0000-0000-0000-000000000099', 'adm@t48','Admin Teste',  'adm48',   'ADMIN',   1100015);
UPDATE public.users SET plan = 'Premium', premium_until = now() + interval '30 days' WHERE id = '48000000-0000-0000-0000-000000000007';

INSERT INTO public.buky_routes(id, name, city_code, kind) VALUES ('48000000-0000-0000-0000-000000000100', 'Rota 48', 1100015, 'official');
INSERT INTO public.buky_points(id, route_id, seq, lat, lon) VALUES ('48000000-0000-0000-0000-000000000101', '48000000-0000-0000-0000-000000000100', 1, -22.9, -43.1);

-- Campañas de prueba con ventana de 14 días que incluye hoy (7 días atrás .. 6 días adelante)
INSERT INTO public.buky_campaigns(id, code, plan, name, send_starts_on, send_ends_on, close_day, status, is_test)
SELECT x.id, 'T48-1', x.plan, 'Teste 48 ' || x.plan, t - 7, t + 6, t + 7, 'open', true
FROM (SELECT (now() AT TIME ZONE public.buky_tz())::date AS t) d,
     (VALUES ('48000000-0000-0000-0000-0000000000a1'::uuid, 'free'), ('48000000-0000-0000-0000-0000000000a2'::uuid, 'premium')) AS x(id, plan);

CREATE FUNCTION pg_temp.t48_days(p_user uuid, p_days integer, p_status text DEFAULT 'valid', p_kind text DEFAULT 'official') RETURNS void LANGUAGE plpgsql AS $f$
DECLARE v_sess uuid := gen_random_uuid(); v_start date; i integer;
BEGIN
  SELECT send_starts_on INTO v_start FROM public.buky_campaigns WHERE id = '48000000-0000-0000-0000-0000000000a1';
  IF p_kind = 'free' THEN
    INSERT INTO public.buky_sessions(id, user_id, route_id, status, mode) VALUES (v_sess, p_user, NULL, p_status, 'free');
  ELSE
    INSERT INTO public.buky_sessions(id, user_id, route_id, status) VALUES (v_sess, p_user, '48000000-0000-0000-0000-000000000100', p_status);
  END IF;
  FOR i IN 0 .. p_days - 1 LOOP
    IF p_kind = 'free' THEN
      INSERT INTO public.buky_passes(session_id, user_id, route_id, route_kind, point_id, passed_at, local_day, valid, awarded, km_mark)
      VALUES (v_sess, p_user, NULL, 'free', NULL, now(), v_start + i, true, true, 1.5);
    ELSE
      INSERT INTO public.buky_passes(session_id, user_id, route_id, route_kind, point_id, passed_at, local_day, valid, awarded)
      VALUES (v_sess, p_user, '48000000-0000-0000-0000-000000000100', 'official', '48000000-0000-0000-0000-000000000101', now(), v_start + i, true, true);
    END IF;
  END LOOP;
END $f$;

-- Días cumplidos: u1 14 · u2 10 · u3 7 · u4 6 · u9 6 · u11 4 · u12 6 · u8 14 · u5 14 con entrenamiento anulado · u6 14 de treino livre
SELECT pg_temp.t48_days('48000000-0000-0000-0000-000000000001', 14);
SELECT pg_temp.t48_days('48000000-0000-0000-0000-000000000002', 10);
SELECT pg_temp.t48_days('48000000-0000-0000-0000-000000000003', 7);
SELECT pg_temp.t48_days('48000000-0000-0000-0000-000000000004', 6);
SELECT pg_temp.t48_days('48000000-0000-0000-0000-000000000009', 6);
SELECT pg_temp.t48_days('48000000-0000-0000-0000-000000000011', 4);
SELECT pg_temp.t48_days('48000000-0000-0000-0000-000000000012', 6);
SELECT pg_temp.t48_days('48000000-0000-0000-0000-000000000008', 14);
SELECT pg_temp.t48_days('48000000-0000-0000-0000-000000000005', 14, 'invalid');
SELECT pg_temp.t48_days('48000000-0000-0000-0000-000000000006', 14, 'valid', 'free');

-- Saldo inicial por regalo (los regalos no cuentan como día cumplido: no son pasadas)
SELECT public.apply_buky_movement(u, 'gift', 100, 'test', NULL, 'gift48:' || u, 'saldo test')
FROM unnest(ARRAY['48000000-0000-0000-0000-000000000001','48000000-0000-0000-0000-000000000002','48000000-0000-0000-0000-000000000003',
  '48000000-0000-0000-0000-000000000004','48000000-0000-0000-0000-000000000005','48000000-0000-0000-0000-000000000007',
  '48000000-0000-0000-0000-000000000008','48000000-0000-0000-0000-000000000009','48000000-0000-0000-0000-000000000011',
  '48000000-0000-0000-0000-000000000012','48000000-0000-0000-0000-000000000013']::uuid[]) AS u;
SELECT public.apply_buky_movement('48000000-0000-0000-0000-000000000003', 'gift', 100, 'test', NULL, 'gift48b', 'saldo test');  -- u3 llega a 200

-- ---------- 4. Días cumplidos ----------
DO $$ BEGIN
  IF public.buky_campaign_days_done('48000000-0000-0000-0000-000000000001', '48000000-0000-0000-0000-0000000000a1') <> 14 THEN RAISE EXCEPTION 'u1 debe tener 14 días'; END IF;
  IF public.buky_campaign_days_done('48000000-0000-0000-0000-000000000005', '48000000-0000-0000-0000-0000000000a1') <> 0 THEN RAISE EXCEPTION 'entrenamiento anulado no cuenta'; END IF;
  IF public.buky_campaign_days_done('48000000-0000-0000-0000-000000000006', '48000000-0000-0000-0000-0000000000a1') <> 14 THEN RAISE EXCEPTION 'treino livre cuenta por defecto'; END IF;
  UPDATE public.app_settings SET value = 'false'::jsonb WHERE key = 'free_training_counts_as_day';
  IF public.buky_campaign_days_done('48000000-0000-0000-0000-000000000006', '48000000-0000-0000-0000-0000000000a1') <> 0 THEN RAISE EXCEPTION 'treino livre no cuenta si el ajuste está apagado'; END IF;
  UPDATE public.app_settings SET value = 'true'::jsonb WHERE key = 'free_training_counts_as_day';
  IF public.buky_campaign_days_done('48000000-0000-0000-0000-000000000007', '48000000-0000-0000-0000-0000000000a1') <> 0 THEN RAISE EXCEPTION 'un regalo no es día cumplido'; END IF;
END $$;

-- ---------- 5. Envío ----------
CREATE FUNCTION pg_temp.t48_send(p_user text, p_campaign text, p_amount integer, p_key text) RETURNS jsonb LANGUAGE plpgsql AS $f$
BEGIN
  PERFORM set_config('request.jwt.claim.sub', p_user, true);
  RETURN public.buky_campaign_send(p_campaign::uuid, p_amount, p_key);
END $f$;

DO $$ DECLARE j jsonb; A text := '48000000-0000-0000-0000-0000000000a1'; B text := '48000000-0000-0000-0000-0000000000a2'; u1 text := '48000000-0000-0000-0000-000000000001'; BEGIN
  -- Permisos: anon no ejecuta nada nuevo; el atleta no ejecuta las internas
  IF has_function_privilege('anon', 'public.buky_campaign_send(uuid,integer,text)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.buky_campaign_current()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.admin_buky_campaign_close(uuid,boolean)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.buky_campaign_compute(uuid,boolean,timestamptz)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.buky_campaign_tick(timestamptz)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.buky_campaign_reset_run(timestamptz,boolean)', 'EXECUTE')
     OR has_table_privilege('authenticated', 'public.buky_campaign_entries', 'SELECT')
     OR has_table_privilege('authenticated', 'public.buky_campaign_results', 'SELECT') THEN
    RAISE EXCEPTION 'permisos demasiado abiertos'; END IF;
  IF NOT has_function_privilege('authenticated', 'public.buky_campaign_send(uuid,integer,text)', 'EXECUTE') THEN RAISE EXCEPTION 'el atleta debe poder enviar'; END IF;

  -- Envío válido (u1 manda 10)
  j := pg_temp.t48_send(u1, A, 10, 'key-u1-000001');
  IF (j->>'duplicate')::boolean OR (j->>'total_sent')::int <> 10 OR (j->>'balance')::int <> 90 THEN RAISE EXCEPTION 'envío válido: %', j; END IF;
  -- Mismo envío repetido: idempotente, no descuenta otra vez
  j := pg_temp.t48_send(u1, A, 10, 'key-u1-000001');
  IF NOT (j->>'duplicate')::boolean OR (j->>'balance')::int <> 90 OR (SELECT count(*) FROM public.buky_campaign_sends WHERE user_id = u1::uuid) <> 1 THEN RAISE EXCEPTION 'idempotencia: %', j; END IF;
  -- Freemium: un solo envío por campaña
  BEGIN PERFORM pg_temp.t48_send(u1, A, 5, 'key-u1-000002'); RAISE EXCEPTION 'Freemium envió dos veces';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'free_single_send' THEN RAISE; END IF; END;
  -- Plan equivocado
  BEGIN PERFORM pg_temp.t48_send(u1, B, 5, 'key-u1-000003'); RAISE EXCEPTION 'Freemium entró a campaña Premium';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'wrong_plan' THEN RAISE; END IF; END;
  -- Monto inválido y saldo insuficiente
  BEGIN PERFORM pg_temp.t48_send('48000000-0000-0000-0000-000000000002', A, 0, 'key-u2-000000'); RAISE EXCEPTION 'aceptó monto 0';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  BEGIN PERFORM pg_temp.t48_send('48000000-0000-0000-0000-000000000002', A, 101, 'key-u2-000001'); RAISE EXCEPTION 'envió más que el saldo';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'insufficient_bukys' THEN RAISE; END IF; END;
  BEGIN PERFORM pg_temp.t48_send('48000000-0000-0000-0000-000000000002', A, 5, 'corta'); RAISE EXCEPTION 'aceptó clave corta';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  -- Sin sesión
  PERFORM set_config('request.jwt.claim.sub', '', true);
  BEGIN PERFORM public.buky_campaign_send(A::uuid, 1, 'key-anon-0001'); RAISE EXCEPTION 'envió sin sesión';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;

  -- Premium: varios envíos que se suman
  j := pg_temp.t48_send('48000000-0000-0000-0000-000000000007', B, 10, 'key-u7-000001');
  j := pg_temp.t48_send('48000000-0000-0000-0000-000000000007', B, 5, 'key-u7-000002');
  IF (j->>'total_sent')::int <> 15 OR (j->>'sends_count')::int <> 2 OR (j->>'balance')::int <> 85 THEN RAISE EXCEPTION 'premium varios envíos: %', j; END IF;

  -- Resto de participantes de la campaña Freemium (monto → puntaje esperado con su constancia)
  PERFORM pg_temp.t48_send('48000000-0000-0000-0000-000000000002', A, 10, 'key-u2-000002');  -- 10 días → x1,3 = 13
  PERFORM pg_temp.t48_send('48000000-0000-0000-0000-000000000003', A, 88, 'key-u3-000001');  --  7 días → x1,1 = 96,8
  PERFORM pg_temp.t48_send('48000000-0000-0000-0000-000000000004', A, 20, 'key-u4-000001');  --  6 días → x1 = 20
  PERFORM pg_temp.t48_send('48000000-0000-0000-0000-000000000009', A, 20, 'key-u9-000001');  --  6 días → x1 = 20 (empata con u4)
  PERFORM pg_temp.t48_send('48000000-0000-0000-0000-000000000011', A, 30, 'key-u11-00001');  --  4 días → x1 = 30
  PERFORM pg_temp.t48_send('48000000-0000-0000-0000-000000000012', A, 30, 'key-u12-00001');  --  6 días → x1 = 30 (empata con u11, más días)
  PERFORM pg_temp.t48_send('48000000-0000-0000-0000-000000000008', A, 7, 'key-u8-000001');   -- otra ciudad, 14 días → x1,5 = 10,5
  PERFORM pg_temp.t48_send('48000000-0000-0000-0000-000000000005', A, 3, 'key-u5-000001');   -- entrenamiento anulado → x1 = 3
  -- El orden de llegada decide el último desempate: u4 antes que u9
  UPDATE public.buky_campaign_entries SET first_sent_at = now() - interval '2 hours' WHERE campaign_id = A::uuid AND user_id = '48000000-0000-0000-0000-000000000004';
  UPDATE public.buky_campaign_entries SET first_sent_at = now() - interval '1 hour' WHERE campaign_id = A::uuid AND user_id = '48000000-0000-0000-0000-000000000009';

  -- Fuera de ventana: campaña cerrada y campaña futura
  INSERT INTO public.buky_campaigns(id, code, plan, name, send_starts_on, send_ends_on, close_day, status, is_test)
  SELECT '48000000-0000-0000-0000-0000000000b1', 'T48-OLD', 'free', 'Vieja', t - 30, t - 17, t - 16, 'closing', true FROM (SELECT (now() AT TIME ZONE public.buky_tz())::date t) d;
  INSERT INTO public.buky_campaigns(id, code, plan, name, send_starts_on, send_ends_on, close_day, status, is_test)
  SELECT '48000000-0000-0000-0000-0000000000b2', 'T48-NEW', 'free', 'Futura', t + 10, t + 23, t + 24, 'scheduled', true FROM (SELECT (now() AT TIME ZONE public.buky_tz())::date t) d;
  BEGIN PERFORM pg_temp.t48_send('48000000-0000-0000-0000-000000000013', '48000000-0000-0000-0000-0000000000b1', 1, 'key-u13-old01'); RAISE EXCEPTION 'envió a campaña vencida';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'campaign_closed' THEN RAISE; END IF; END;
  BEGIN PERFORM pg_temp.t48_send('48000000-0000-0000-0000-000000000013', '48000000-0000-0000-0000-0000000000b2', 1, 'key-u13-new01'); RAISE EXCEPTION 'envió a campaña futura';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'campaign_not_open' THEN RAISE; END IF; END;
END $$;

-- El movimiento queda en el libro como 'sent' y el histórico no baja
DO $$ BEGIN
  IF (SELECT count(*) FROM public.buky_ledger WHERE user_id = '48000000-0000-0000-0000-000000000001' AND kind = 'sent' AND ref_type = 'campaign') <> 1 THEN RAISE EXCEPTION 'libro: movimiento sent'; END IF;
  IF (SELECT found_total + gift_total FROM public.buky_balances WHERE user_id = '48000000-0000-0000-0000-000000000001') <> 100 THEN RAISE EXCEPTION 'histórico debe ser 100'; END IF;
END $$;

-- ---------- 6. Cambio de plan a mitad de campaña ----------
DO $$ DECLARE A text := '48000000-0000-0000-0000-0000000000a1'; B text := '48000000-0000-0000-0000-0000000000a2'; u13 text := '48000000-0000-0000-0000-000000000013'; BEGIN
  PERFORM pg_temp.t48_send(u13, A, 5, 'key-u13-00001');
  IF NOT EXISTS (SELECT 1 FROM public.buky_campaign_entries WHERE campaign_id = A::uuid AND user_id = u13::uuid) THEN RAISE EXCEPTION 'u13 debe tener entrada Freemium'; END IF;
  UPDATE public.users SET plan = 'Premium', premium_until = now() + interval '30 days' WHERE id = u13::uuid;
  IF EXISTS (SELECT 1 FROM public.buky_campaign_entries WHERE campaign_id = A::uuid AND user_id = u13::uuid) THEN RAISE EXCEPTION 'la entrada Freemium debió moverse'; END IF;
  IF (SELECT total_sent FROM public.buky_campaign_entries WHERE campaign_id = B::uuid AND user_id = u13::uuid) <> 5 THEN RAISE EXCEPTION 'la entrada Premium debe tener 5'; END IF;
  IF (SELECT moved_from FROM public.buky_campaign_sends WHERE user_id = u13::uuid) <> A::uuid THEN RAISE EXCEPTION 'moved_from'; END IF;
  -- Ya Premium puede seguir enviando a la Premium
  PERFORM pg_temp.t48_send(u13, B, 5, 'key-u13-00002');
  IF (SELECT total_sent FROM public.buky_campaign_entries WHERE campaign_id = B::uuid AND user_id = u13::uuid) <> 10 THEN RAISE EXCEPTION 'suma tras el cambio'; END IF;
END $$;

-- ---------- 7. Lecturas del atleta antes del cierre ----------
DO $$ DECLARE j jsonb; A text := '48000000-0000-0000-0000-0000000000a1'; BEGIN
  PERFORM set_config('request.jwt.claim.sub', '48000000-0000-0000-0000-000000000001', true);
  j := public.buky_campaign_current();
  IF j->>'plan' <> 'free' OR (j->>'balance')::int <> 90 OR (j->>'history_total')::int <> 100 THEN RAISE EXCEPTION 'current: %', j; END IF;
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(j->'campaigns') c WHERE c->>'id' = A AND (c->>'days_done')::int = 14 AND (c->>'send_days')::int = 14
                 AND NOT (c->>'can_send')::boolean AND (c->>'participating')::boolean) THEN RAISE EXCEPTION 'current campaña: %', j; END IF;
  PERFORM set_config('request.jwt.claim.sub', '48000000-0000-0000-0000-000000000007', true);
  j := public.buky_campaign_current();
  IF j->>'plan' <> 'premium' OR NOT EXISTS (SELECT 1 FROM jsonb_array_elements(j->'campaigns') c WHERE c->>'id' = '48000000-0000-0000-0000-0000000000a2' AND (c->>'can_send')::boolean) THEN
    RAISE EXCEPTION 'current premium: %', j; END IF;
  -- Ranking abierto: por Bukys enviados, sin multiplicador y sin datos personales
  PERFORM set_config('request.jwt.claim.sub', '48000000-0000-0000-0000-000000000001', true);
  j := public.buky_campaign_ranking(A::uuid, 'brasil', 25, 0);
  IF (j->>'final')::boolean OR (j->>'total')::int <> 9 OR (j->'items'->0->>'bukys')::int <> 88 OR j->'items'->0->>'multiplier' IS NOT NULL
     OR (j->'me'->>'pos')::int <> 6 THEN RAISE EXCEPTION 'ranking abierto: %', j; END IF;
  IF j::text ~* '@t48|Ana Um|Caio Tres|phone' THEN RAISE EXCEPTION 'ranking abierto filtra datos personales: %', j; END IF;
  j := public.buky_campaign_ranking(A::uuid, 'city', 25, 0);
  IF (j->>'total')::int <> 8 OR (j->>'city_code')::int <> 1100015 THEN RAISE EXCEPTION 'ranking ciudad abierto: %', j; END IF;
  BEGIN PERFORM public.buky_campaign_ranking(A::uuid, 'otro'); RAISE EXCEPTION 'aceptó ámbito inválido';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  -- Un Freemium no ve el ranking Premium en el que no participa
  BEGIN PERFORM public.buky_campaign_ranking('48000000-0000-0000-0000-0000000000a2'::uuid, 'brasil'); RAISE EXCEPTION 'vio ranking de otro plan';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;

-- ---------- 8. Premios, cierre y desempates ----------
DO $$ DECLARE A text := '48000000-0000-0000-0000-0000000000a1'; j jsonb; r record; BEGIN
  -- Solo el admin carga premios
  PERFORM set_config('request.jwt.claim.sub', '48000000-0000-0000-0000-000000000001', true);
  BEGIN PERFORM public.admin_buky_campaign_set_prize(A::uuid, 'brasil', NULL, 1, 'X', '', 'virtual'); RAISE EXCEPTION 'un atleta cargó un premio';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM public.admin_buky_campaign_close(A::uuid, true); RAISE EXCEPTION 'un atleta cerró la campaña';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM set_config('request.jwt.claim.sub', '48000000-0000-0000-0000-000000000099', true);
  PERFORM public.admin_buky_campaign_set_prize(A::uuid, 'brasil', NULL, 1, 'Kit Brasil 1', 'Kit completo', 'physical');
  PERFORM public.admin_buky_campaign_set_prize(A::uuid, 'brasil', NULL, 2, 'Camiseta Brasil', '', 'physical');
  PERFORM public.admin_buky_campaign_set_prize(A::uuid, 'brasil', NULL, 3, 'Voucher Brasil', '', 'virtual');
  PERFORM public.admin_buky_campaign_set_prize(A::uuid, 'city', 1100015, 1, 'Prêmio cidade 1', '', 'physical');
  PERFORM public.admin_buky_campaign_set_prize(A::uuid, 'city', 1100015, 1, 'Prêmio cidade 1 (editado)', '', 'physical');  -- upsert
  PERFORM public.admin_buky_campaign_set_prize(A::uuid, 'city', 1100015, 2, 'Prêmio cidade 2', '', 'virtual');
  IF (SELECT count(*) FROM public.buky_campaign_prizes WHERE campaign_id = A::uuid) <> 5 THEN RAISE EXCEPTION 'upsert de premios'; END IF;

  -- Antes de tiempo sin forzar: no se calcula
  BEGIN PERFORM public.buky_campaign_compute(A::uuid, false, now()); RAISE EXCEPTION 'calculó antes del día de cierre';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'campaign_not_ready' THEN RAISE; END IF; END;

  j := public.admin_buky_campaign_close(A::uuid, true);
  IF j->>'status' <> 'closed' OR (j->>'duplicate')::boolean OR (j->>'rows')::int <> 18 THEN RAISE EXCEPTION 'cierre: %', j; END IF;
  IF (SELECT status FROM public.buky_campaigns WHERE id = A::uuid) <> 'closed' OR (SELECT candidates_sha256 FROM public.buky_campaigns WHERE id = A::uuid) <> j->>'sha256' THEN RAISE EXCEPTION 'estado del cierre'; END IF;
  -- Idempotente: un segundo cierre no cambia nada
  IF NOT (public.admin_buky_campaign_close(A::uuid, true)->>'duplicate')::boolean OR (SELECT count(*) FROM public.buky_campaign_results WHERE campaign_id = A::uuid) <> 18 THEN RAISE EXCEPTION 'cierre no idempotente'; END IF;

  -- Brasil: u3 96,8 · u12 30 (6 días) · u11 30 (4 días) · u4 20 · u9 20 · u1 15 · u2 13 · u8 10,5 · u5 3
  FOR r IN SELECT * FROM (VALUES (1,'03',96.8,'titular'),(2,'12',30,'titular'),(3,'11',30,'titular'),(4,'04',20,'suplente'),(5,'09',20,'suplente'),
                                 (6,'01',15,'suplente'),(7,'02',13,'participante'),(8,'08',10.5,'participante'),(9,'05',3,'participante')) AS e(pos, u, score, role) LOOP
    IF NOT EXISTS (SELECT 1 FROM public.buky_campaign_results x
                   WHERE x.campaign_id = A::uuid AND x.scope = 'brasil' AND x.position = r.pos AND x.user_id::text = '480000' || '00-0000-0000-0000-0000000000' || r.u
                     AND x.score = r.score AND x.role = r.role) THEN
      RAISE EXCEPTION 'brasil posición %: esperaba u% score % rol %', r.pos, r.u, r.score, r.role; END IF;
  END LOOP;
  -- Ciudad 1100015 (con premios): u3 u12 u11 titulares · u4 u9 u1 suplentes; la otra ciudad no tiene premios
  IF (SELECT array_agg(substr(user_id::text, 35, 2) ORDER BY position) FROM public.buky_campaign_results WHERE campaign_id = A::uuid AND scope = 'city' AND city_code = 1100015 AND role IN ('titular','suplente'))
     <> ARRAY['03','12','11','04','09','01'] THEN RAISE EXCEPTION 'ciudad: orden de titulares y suplentes'; END IF;
  IF (SELECT role FROM public.buky_campaign_results WHERE campaign_id = A::uuid AND scope = 'city' AND user_id = '48000000-0000-0000-0000-000000000008') <> 'participante' THEN RAISE EXCEPTION 'ciudad sin premios debe ser participante'; END IF;
  -- Constancia y multiplicador guardados
  IF (SELECT constancy FROM public.buky_campaign_results WHERE campaign_id = A::uuid AND scope = 'brasil' AND user_id = '48000000-0000-0000-0000-000000000003') <> 0.5 OR
     (SELECT multiplier FROM public.buky_campaign_results WHERE campaign_id = A::uuid AND scope = 'brasil' AND user_id = '48000000-0000-0000-0000-000000000003') <> 1.1 THEN RAISE EXCEPTION 'constancia u3'; END IF;
  -- Cerrada: ya no se envía
  BEGIN PERFORM pg_temp.t48_send('48000000-0000-0000-0000-000000000002', A, 1, 'key-u2-late01'); RAISE EXCEPTION 'envió a campaña cerrada';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'campaign_closed' THEN RAISE; END IF; END;
  -- No se editan premios tras publicar
  PERFORM public.admin_buky_campaign_publish(A::uuid);
  BEGIN PERFORM public.admin_buky_campaign_set_prize(A::uuid, 'brasil', NULL, 3, 'Otro', '', 'virtual'); RAISE EXCEPTION 'editó premio publicado';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'campaign_published' THEN RAISE; END IF; END;
END $$;

-- ---------- 9. Publicación, resultados y suplentes ----------
DO $$ DECLARE A text := '48000000-0000-0000-0000-0000000000a1'; j jsonb; v_id uuid; v_u3 uuid; v_u4 uuid; v_u9 uuid; v_u1 uuid; BEGIN
  PERFORM set_config('request.jwt.claim.sub', '48000000-0000-0000-0000-000000000099', true);
  IF NOT (public.admin_buky_campaign_publish(A::uuid)->>'duplicate')::boolean THEN RAISE EXCEPTION 'publicar dos veces debe ser idempotente'; END IF;
  IF (SELECT count(*) FROM public.notifications WHERE type = 'buky_raffle_won' AND user_id::text LIKE '48000000%' AND title LIKE 'Você ficou em %') <> 5 THEN RAISE EXCEPTION 'avisos a los ganadores'; END IF;
  IF EXISTS (SELECT 1 FROM public.notifications WHERE type = 'buky_raffle_won' AND user_id::text LIKE '48000000%' AND (title ~* 'sorteio' OR message ~* 'sorteio')) THEN RAISE EXCEPTION 'aviso con lenguaje de sorteo'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = '48000000-0000-0000-0000-000000000003' AND title = 'Você ficou em 1º no Brasil! 🎉' AND message ~ 'Kit Brasil 1') THEN RAISE EXCEPTION 'texto del aviso'; END IF;
  -- Plazo de respuesta solo para titulares con premio: brasil 1-3 (3) + ciudad 1-2 (2)
  IF (SELECT count(*) FROM public.buky_campaign_results WHERE campaign_id = A::uuid AND response_deadline IS NOT NULL) <> 5 THEN RAISE EXCEPTION 'plazos de respuesta'; END IF;
  IF (SELECT max(response_deadline) FROM public.buky_campaign_results WHERE campaign_id = A::uuid) < now() + interval '14 days' THEN RAISE EXCEPTION 'plazo de 15 días'; END IF;

  -- Lectura del atleta tras publicar
  PERFORM set_config('request.jwt.claim.sub', '48000000-0000-0000-0000-000000000003', true);
  j := public.buky_campaign_ranking(A::uuid, 'brasil', 3, 0);
  IF NOT (j->>'final')::boolean OR (j->'items'->0->>'score')::numeric <> 96.8 OR (j->'items'->0->>'multiplier')::numeric <> 1.1 OR (j->'me'->>'pos')::int <> 1 THEN RAISE EXCEPTION 'ranking final: %', j; END IF;
  j := public.buky_campaign_results_list();
  IF jsonb_array_length(j) < 1 OR (j->0->'my_brasil'->>'pos')::int <> 1 OR jsonb_array_length(j->0->'top_brasil') <> 3 OR j::text ~* '@t48|Caio Tres' THEN RAISE EXCEPTION 'resultados: %', j; END IF;
  j := public.buky_my_campaign_prizes();
  IF jsonb_array_length(j) <> 2 OR NOT (j @> '[{"scope":"brasil","rank":1}]'::jsonb) OR j->0->'prize'->>'title' IS NULL THEN RAISE EXCEPTION 'mis premios u3 (brasil 1 y ciudad 1): %', j; END IF;
  PERFORM set_config('request.jwt.claim.sub', '48000000-0000-0000-0000-000000000004', true);
  IF jsonb_array_length(public.buky_my_campaign_prizes()) <> 0 THEN RAISE EXCEPTION 'un suplente no tiene premio todavía'; END IF;

  -- Pasar el premio de Brasil 1: u3 → u4 → u9 → u1 → sin suplentes
  PERFORM set_config('request.jwt.claim.sub', '48000000-0000-0000-0000-000000000099', true);
  SELECT id INTO v_u3 FROM public.buky_campaign_results WHERE campaign_id = A::uuid AND scope = 'brasil' AND position = 1;
  SELECT id INTO v_u4 FROM public.buky_campaign_results WHERE campaign_id = A::uuid AND scope = 'brasil' AND position = 4;
  SELECT id INTO v_u9 FROM public.buky_campaign_results WHERE campaign_id = A::uuid AND scope = 'brasil' AND position = 5;
  SELECT id INTO v_u1 FROM public.buky_campaign_results WHERE campaign_id = A::uuid AND scope = 'brasil' AND position = 6;
  j := public.admin_buky_campaign_pass_prize(v_u3);
  IF (j->>'rank')::int <> 1 OR (j->>'to_result_id')::uuid <> v_u4 THEN RAISE EXCEPTION 'pasar a u4: %', j; END IF;
  IF (SELECT delivery_status FROM public.buky_campaign_results WHERE id = v_u3) <> 'forfeited' THEN RAISE EXCEPTION 'u3 debe quedar sin premio'; END IF;
  IF (SELECT count(*) FROM public.notifications WHERE user_id = '48000000-0000-0000-0000-000000000004' AND title = 'O prêmio da campanha passou para você! 🎉') <> 1 THEN RAISE EXCEPTION 'aviso al suplente'; END IF;
  PERFORM set_config('request.jwt.claim.sub', '48000000-0000-0000-0000-000000000004', true);
  j := public.buky_my_campaign_prizes();
  IF jsonb_array_length(j) <> 1 OR NOT (j->0->>'substitute')::boolean OR (j->0->>'rank')::int <> 1 THEN RAISE EXCEPTION 'u4 recibe el premio 1: %', j; END IF;
  PERFORM set_config('request.jwt.claim.sub', '48000000-0000-0000-0000-000000000003', true);
  IF jsonb_array_length(public.buky_my_campaign_prizes()) <> 1 THEN RAISE EXCEPTION 'u3 conserva solo el premio de ciudad'; END IF;
  PERFORM set_config('request.jwt.claim.sub', '48000000-0000-0000-0000-000000000099', true);
  j := public.admin_buky_campaign_pass_prize(v_u4);                       -- u4 no responde → u9
  IF (j->>'to_result_id')::uuid <> v_u9 OR (j->>'rank')::int <> 1 THEN RAISE EXCEPTION 'pasar a u9: %', j; END IF;
  j := public.admin_buky_campaign_pass_prize(v_u9);                       -- u9 no responde → u1
  IF (j->>'to_result_id')::uuid <> v_u1 THEN RAISE EXCEPTION 'pasar a u1: %', j; END IF;
  BEGIN PERFORM public.admin_buky_campaign_pass_prize(v_u1); RAISE EXCEPTION 'pasó sin suplentes';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'no_substitute_left' THEN RAISE; END IF; END;
  BEGIN PERFORM public.admin_buky_campaign_pass_prize(v_u3); RAISE EXCEPTION 'pasó un premio ya perdido';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'not_a_pending_winner' THEN RAISE; END IF; END;
  -- El admin ve datos de contacto de titulares y suplentes
  j := public.admin_buky_campaign_results(A::uuid);
  IF NOT (j::text ~ 'u3@t48') THEN RAISE EXCEPTION 'el admin debe ver el correo del ganador'; END IF;
  IF jsonb_array_length(public.admin_buky_campaign_prizes(A::uuid)) <> 5 THEN RAISE EXCEPTION 'lista de premios admin'; END IF;
  PERFORM set_config('request.jwt.claim.sub', '48000000-0000-0000-0000-000000000001', true);
  BEGIN PERFORM public.admin_buky_campaign_prizes(A::uuid); RAISE EXCEPTION 'un atleta listó premios admin';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;

-- ---------- 10. Tick programado: cierre automático solo a partir de la hora configurada ----------
DO $$ DECLARE t date := (now() AT TIME ZONE public.buky_tz())::date; c uuid := '48000000-0000-0000-0000-0000000000c1'; j jsonb; cd date; BEGIN
  cd := t - 40;
  INSERT INTO public.buky_campaigns(id, code, plan, name, send_starts_on, send_ends_on, close_day, status, is_test)
  VALUES (c, 'T48-AUTO', 'premium', 'Auto', cd - 14, cd - 1, cd, 'open', false);
  INSERT INTO public.buky_campaign_entries(campaign_id, user_id, total_sent, sends_count, city_code, plan, first_sent_at)
  VALUES (c, '48000000-0000-0000-0000-000000000007', 10, 1, 1100015, 'premium', now());
  -- Día de cierre a las 07:00 locales: todavía no
  PERFORM public.buky_campaign_tick(((cd + time '07:00') AT TIME ZONE 'America/Sao_Paulo'));
  IF (SELECT status FROM public.buky_campaigns WHERE id = c) = 'closed' THEN RAISE EXCEPTION 'cerró antes de la hora de cálculo'; END IF;
  -- A las 12:00 locales del día de cierre: se calcula
  PERFORM public.buky_campaign_tick(((cd + time '12:00') AT TIME ZONE 'America/Sao_Paulo'));
  IF (SELECT status FROM public.buky_campaigns WHERE id = c) <> 'closed' THEN RAISE EXCEPTION 'el tick debió cerrar la campaña'; END IF;
  IF (SELECT count(*) FROM public.buky_campaign_results WHERE campaign_id = c) <> 2 THEN RAISE EXCEPTION 'resultados del cierre automático'; END IF;
  -- Las campañas de prueba (is_test) no se cierran solas
  INSERT INTO public.buky_campaigns(id, code, plan, name, send_starts_on, send_ends_on, close_day, status, is_test)
  VALUES ('48000000-0000-0000-0000-0000000000c2', 'T48-TEST', 'free', 'Prueba', cd - 14, cd - 1, cd, 'open', true);
  PERFORM public.buky_campaign_tick(((cd + time '12:00') AT TIME ZONE 'America/Sao_Paulo'));
  IF (SELECT status FROM public.buky_campaigns WHERE id = '48000000-0000-0000-0000-0000000000c2') = 'closed' THEN RAISE EXCEPTION 'una campaña de prueba se cerró sola'; END IF;
END $$;

-- ---------- 11. Reinicio del saldo al terminar cada campaña ----------
DO $$ DECLARE n integer; b0 integer; found0 integer; gift0 integer; u uuid := '48000000-0000-0000-0000-000000000002'; k text := 'T48-RESET'; BEGIN
  INSERT INTO public.buky_campaigns(code, plan, name, send_starts_on, send_ends_on, close_day, status, is_test, balance_reset_at)
  VALUES (k, 'free', 'Reset 48', date '2030-03-01', date '2030-03-15', date '2030-03-16', 'open', false, NULL),
         (k, 'premium', 'Reset 48', date '2030-03-01', date '2030-03-15', date '2030-03-16', 'open', false, NULL);
  -- Las demás campañas de la prueba no deben intervenir en este reinicio
  UPDATE public.buky_campaigns SET balance_reset_at = now() WHERE code <> k AND balance_reset_at IS NULL;
  PERFORM public.apply_buky_movement(u, 'gift', 9, 'test', NULL, 'gift48-pre-reset', 'previo');
  SELECT balance, found_total, gift_total INTO b0, found0, gift0 FROM public.buky_balances WHERE user_id = u;
  IF b0 <= 0 THEN RAISE EXCEPTION 'u2 debe tener saldo antes del reinicio'; END IF;
  -- Ni antes del último día de envío ni antes de la hora configurada
  IF public.buky_campaign_reset_run(timestamptz '2030-03-14 23:59:30-03') <> 0 THEN RAISE EXCEPTION 'reinició antes del último día'; END IF;
  IF public.buky_campaign_reset_run(timestamptz '2030-03-15 20:00:00-03') <> 0 THEN RAISE EXCEPTION 'reinició antes de la hora'; END IF;
  n := public.buky_campaign_reset_run(timestamptz '2030-03-15 23:59:30-03');
  IF n < 1 THEN RAISE EXCEPTION 'no reinició a nadie'; END IF;
  IF (SELECT balance FROM public.buky_balances WHERE user_id = u) <> 0 THEN RAISE EXCEPTION 'el saldo debe quedar en 0'; END IF;
  IF (SELECT found_total + gift_total FROM public.buky_balances WHERE user_id = u) <> found0 + gift0 THEN RAISE EXCEPTION 'el histórico no debe cambiar'; END IF;
  IF (SELECT amount FROM public.buky_campaign_resets WHERE user_id = u AND code = k) <> b0 THEN RAISE EXCEPTION 'registro del reinicio'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.buky_ledger WHERE user_id = u AND ref_type = 'campaign_reset' AND amount = -b0 AND note = 'Zerados · fim da campanha Reset 48') THEN RAISE EXCEPTION 'movimiento de reinicio'; END IF;
  IF EXISTS (SELECT 1 FROM public.buky_campaigns WHERE code = k AND balance_reset_at IS NULL) THEN RAISE EXCEPTION 'la campaña debe quedar marcada como reiniciada'; END IF;
  -- Idempotente: una campaña reinicia una sola vez; lo ganado después queda para la siguiente
  IF public.buky_campaign_reset_run(timestamptz '2030-03-15 23:59:45-03') <> 0 THEN RAISE EXCEPTION 'reinicio duplicado'; END IF;
  PERFORM public.apply_buky_movement(u, 'gift', 4, 'test', NULL, 'gift48-late', 'tarde');
  IF public.buky_campaign_reset_run(timestamptz '2030-03-16 10:00:00-03') <> 0 OR (SELECT balance FROM public.buky_balances WHERE user_id = u) <> 4 THEN RAISE EXCEPTION 'un reinicio no se repite'; END IF;
  -- Una campaña de prueba (is_test) no reinicia saldos
  INSERT INTO public.buky_campaigns(code, plan, name, send_starts_on, send_ends_on, close_day, status, is_test)
  VALUES ('T48-RESET-TEST', 'free', 'Reset test', date '2030-04-01', date '2030-04-10', date '2030-04-11', 'open', true);
  IF public.buky_campaign_reset_run(timestamptz '2030-04-12 10:00:00-03') <> 0 OR (SELECT balance FROM public.buky_balances WHERE user_id = u) <> 4 THEN RAISE EXCEPTION 'is_test no debe reiniciar'; END IF;
  -- Siguiente campaña: reinicia lo acumulado
  INSERT INTO public.buky_campaigns(code, plan, name, send_starts_on, send_ends_on, close_day, status, is_test)
  VALUES ('T48-RESET2', 'free', 'Reset 48 B', date '2030-03-16', date '2030-03-30', date '2030-03-31', 'open', false);
  n := public.buky_campaign_reset_run(timestamptz '2030-03-30 23:59:30-03');
  IF n < 1 OR (SELECT balance FROM public.buky_balances WHERE user_id = u) <> 0 THEN RAISE EXCEPTION 'reinicio de la campaña siguiente: n=%, balance=%', n, (SELECT balance FROM public.buky_balances WHERE user_id = u); END IF;
  -- El tick programado también reinicia (campaña ya terminada, sin reinicio previo)
  PERFORM public.apply_buky_movement(u, 'gift', 3, 'test', NULL, 'gift48-tick', 'tick');
  INSERT INTO public.buky_campaigns(code, plan, name, send_starts_on, send_ends_on, close_day, status, is_test)
  VALUES ('T48-RESET3', 'free', 'Reset 48 C', date '2030-05-01', date '2030-05-14', date '2030-05-15', 'open', false);
  PERFORM public.buky_campaign_tick(timestamptz '2030-05-14 23:59:40-03');
  IF (SELECT balance FROM public.buky_balances WHERE user_id = u) <> 0 THEN RAISE EXCEPTION 'el tick debe reiniciar el saldo'; END IF;
END $$;

-- ---------- 12. Campañas definidas por el admin ----------
-- Cada llamada del admin va con el rol authenticated; las comprobaciones, como postgres.
CREATE FUNCTION pg_temp.as_admin() RETURNS void LANGUAGE sql AS $f$ SELECT 1 $f$;
DELETE FROM public.buky_campaign_prizes; DELETE FROM public.buky_campaign_results; DELETE FROM public.buky_campaign_sends;
DELETE FROM public.buky_campaign_entries; DELETE FROM public.buky_campaigns;
SELECT public.buky_campaign_generate();

SELECT set_config('request.jwt.claim.sub', '48000000-0000-0000-0000-000000000001', true);
SET LOCAL ROLE authenticated;
DO $$ DECLARE t date := (now() AT TIME ZONE public.buky_tz())::date; BEGIN
  BEGIN PERFORM public.admin_buky_campaign_define('X', t + 1, t + 15); RAISE EXCEPTION 'un atleta pudo definir campañas';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;

SELECT set_config('request.jwt.claim.sub', '48000000-0000-0000-0000-000000000099', true);
SET LOCAL ROLE authenticated;
CREATE TEMP TABLE t48_def AS SELECT public.admin_buky_campaign_define('Campanha Especial', ((now() AT TIME ZONE public.buky_tz())::date) + 100, ((now() AT TIME ZONE public.buky_tz())::date) + 119, 7) AS j;
RESET ROLE;
GRANT ALL ON t48_def TO PUBLIC;

DO $$ DECLARE t date := (now() AT TIME ZONE public.buky_tz())::date; c text := (SELECT j ->> 'code' FROM t48_def); BEGIN
  IF (SELECT count(*) FROM public.buky_campaigns WHERE code = c) <> 2 THEN RAISE EXCEPTION 'debe crear el par free + premium'; END IF;
  IF EXISTS (SELECT 1 FROM public.buky_campaigns WHERE code = c AND (close_day <> send_ends_on + 1 OR NOT is_custom OR response_days <> 7 OR status <> 'scheduled')) THEN RAISE EXCEPTION 'campos de la campaña definida'; END IF;
  IF (SELECT send_ends_on - send_starts_on + 1 FROM public.buky_campaigns WHERE code = c AND plan = 'free') <> 20 THEN RAISE EXCEPTION 'duración personalizada'; END IF;
  -- Las automáticas que se cruzaban se reemplazaron y generate no las vuelve a crear
  IF EXISTS (SELECT 1 FROM public.buky_campaigns WHERE code <> c AND send_starts_on <= t + 119 AND send_ends_on >= t + 100) THEN RAISE EXCEPTION 'una automática se cruza con la definida'; END IF;
  PERFORM public.buky_campaign_generate(((t + 100)::timestamp AT TIME ZONE 'America/Sao_Paulo') + interval '12 hours');
  IF EXISTS (SELECT 1 FROM public.buky_campaigns WHERE code <> c AND send_starts_on <= t + 119 AND send_ends_on >= t + 100) THEN RAISE EXCEPTION 'generate pisó la campaña definida'; END IF;
END $$;

SET LOCAL ROLE authenticated;
DO $$ DECLARE t date := (now() AT TIME ZONE public.buky_tz())::date; BEGIN
  BEGIN PERFORM public.admin_buky_campaign_define('Mala', t + 200, t + 190); RAISE EXCEPTION 'aceptó un período invertido';
  EXCEPTION WHEN sqlstate '22023' THEN NULL; END;
  BEGIN PERFORM public.admin_buky_campaign_define('Larga', t + 200, t + 300); RAISE EXCEPTION 'aceptó más de 62 días';
  EXCEPTION WHEN sqlstate '22023' THEN NULL; END;
  BEGIN PERFORM public.admin_buky_campaign_define('Pasada', t - 3, t + 3); RAISE EXCEPTION 'aceptó un inicio pasado';
  EXCEPTION WHEN sqlstate '22023' THEN NULL; END;
  BEGIN PERFORM public.admin_buky_campaign_define('Cruce', t + 110, t + 130); RAISE EXCEPTION 'aceptó un cruce con otra definida';
  EXCEPTION WHEN sqlstate 'P0001' THEN NULL; END;
END $$;
SELECT public.admin_buky_campaign_update((SELECT j ->> 'code' FROM t48_def), 'Campanha Especial II', ((now() AT TIME ZONE public.buky_tz())::date) + 100, ((now() AT TIME ZONE public.buky_tz())::date) + 114, NULL);
RESET ROLE;

DO $$ DECLARE t date := (now() AT TIME ZONE public.buky_tz())::date; c text := (SELECT j ->> 'code' FROM t48_def); BEGIN
  IF (SELECT send_ends_on FROM public.buky_campaigns WHERE code = c AND plan = 'premium') <> t + 114 OR (SELECT close_day FROM public.buky_campaigns WHERE code = c AND plan = 'premium') <> t + 115 THEN RAISE EXCEPTION 'update de fechas'; END IF;
  IF (SELECT response_days FROM public.buky_campaigns WHERE code = c AND plan = 'free') IS NOT NULL THEN RAISE EXCEPTION 'update de plazo a NULL'; END IF;
  INSERT INTO public.buky_campaign_entries(campaign_id, user_id, total_sent, sends_count, city_code, plan, first_sent_at)
  SELECT id, '48000000-0000-0000-0000-000000000001', 5, 1, 1100015, 'free', now() FROM public.buky_campaigns WHERE code = c AND plan = 'free';
END $$;

SET LOCAL ROLE authenticated;
DO $$ DECLARE t date := (now() AT TIME ZONE public.buky_tz())::date; c text := (SELECT j ->> 'code' FROM t48_def); j jsonb; BEGIN
  BEGIN PERFORM public.admin_buky_campaign_update(c, 'Campanha Especial II', t + 100, t + 118, NULL); RAISE EXCEPTION 'cambió fechas con participantes';
  EXCEPTION WHEN sqlstate 'P0001' THEN NULL; END;
  PERFORM public.admin_buky_campaign_update(c, 'Nome novo', t + 100, t + 114, 12);
  BEGIN PERFORM public.admin_buky_campaign_cancel(c); RAISE EXCEPTION 'canceló con participantes';
  EXCEPTION WHEN sqlstate 'P0001' THEN NULL; END;
  j := public.admin_buky_campaign_define('Efímera', t + 300, t + 310);
  IF NOT public.admin_buky_campaign_cancel(j ->> 'code') THEN RAISE EXCEPTION 'cancelar'; END IF;
  -- Cruza con una automática ya abierta: se rechaza
  BEGIN PERFORM public.admin_buky_campaign_define('Abierta', t, t + 9); RAISE EXCEPTION 'pisó una campaña abierta';
  EXCEPTION WHEN sqlstate 'P0001' THEN NULL; END;
END $$;
RESET ROLE;
DELETE FROM public.buky_campaigns WHERE NOT is_custom;
SET LOCAL ROLE authenticated;
DO $$ DECLARE t date := (now() AT TIME ZONE public.buky_tz())::date; BEGIN
  IF (public.admin_buky_campaign_define('Abierta', t, t + 9)) ->> 'status' <> 'open' THEN RAISE EXCEPTION 'debe nacer abierta'; END IF;
END $$;
RESET ROLE;

DO $$ DECLARE c text := (SELECT j ->> 'code' FROM t48_def); BEGIN
  IF (SELECT name || response_days FROM public.buky_campaigns WHERE code = c AND plan = 'free') <> 'Nome novo12' THEN RAISE EXCEPTION 'cambio de nombre y plazo con participantes'; END IF;
  IF EXISTS (SELECT 1 FROM public.buky_campaigns WHERE name = 'Efímera') THEN RAISE EXCEPTION 'la cancelada sigue existiendo'; END IF;
END $$;

ROLLBACK;
