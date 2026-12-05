\c - postgres
\i :sqldir/51_pendientes_cierre.sql
\i :sqldir/51_pendientes_cierre.sql

BEGIN;
INSERT INTO public.users(id, email, name, nickname, role, city_code) VALUES
 ('51000000-0000-0000-0000-000000000001', 'a@t51', 'Atleta Um',   'a51', 'USUARIO', 1100015),
 ('51000000-0000-0000-0000-000000000002', 'b@t51', 'Atleta Dois', 'b51', 'USUARIO', 1100015),
 ('51000000-0000-0000-0000-000000000003', 'c@t51', 'Premium Tres','c51', 'USUARIO', 1100015),
 ('51000000-0000-0000-0000-000000000099', 'adm@t51','Admin',      'adm51','ADMIN',   1100015);
UPDATE public.users SET plan = 'Premium', premium_until = now() + interval '30 days' WHERE id = '51000000-0000-0000-0000-000000000003';
SELECT public.apply_buky_movement('51000000-0000-0000-0000-000000000003', 'gift', 400, 'test', NULL, 'g51-3', 'x');
CREATE FUNCTION pg_temp.as_user(p text) RETURNS void LANGUAGE sql AS $$ SELECT set_config('request.jwt.claim.sub', p, true) $$;

INSERT INTO public.campaigns(id, name, sport, start_date, end_date, status) VALUES
 ('51000000-0000-0000-0000-0000000000c1', 'Kit Corrida', 'Corrida', current_date - 10, current_date + 10, 'active'),
 ('51000000-0000-0000-0000-0000000000c2', 'Kit Antigo',  'Ciclismo', current_date - 40, current_date - 20, 'finished');
INSERT INTO public.participations(user_id, campaign_id, status) VALUES
 ('51000000-0000-0000-0000-000000000001', '51000000-0000-0000-0000-0000000000c1', 'pending'),
 ('51000000-0000-0000-0000-000000000001', '51000000-0000-0000-0000-0000000000c1', 'pending');

DO $$ DECLARE j jsonb; n integer; BEGIN
  -- RLS de la tabla interna de avisos
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.notification_event_keys'::regclass) THEN RAISE EXCEPTION 'RLS apagado en notification_event_keys'; END IF;
  IF has_table_privilege('authenticated', 'public.notification_event_keys', 'SELECT') THEN RAISE EXCEPTION 'tabla interna visible'; END IF;
  -- Etapa inicial: la campaña vigente arranca en inicio
  PERFORM pg_temp.as_user('51000000-0000-0000-0000-000000000001');
  j := public.buky_kit_timeline('51000000-0000-0000-0000-0000000000c1');
  IF j->>'stage' <> 'inicio' OR (j->>'stage_index')::int <> 1 OR NOT (j->>'participating')::boolean OR jsonb_array_length(j->'stages') <> 5 THEN RAISE EXCEPTION 'timeline: %', j; END IF;
  PERFORM pg_temp.as_user('51000000-0000-0000-0000-000000000002');
  IF (public.buky_kit_timeline('51000000-0000-0000-0000-0000000000c1')->>'participating')::boolean THEN RAISE EXCEPTION 'no participa'; END IF;
  BEGIN PERFORM public.buky_kit_timeline('51000000-0000-0000-0000-0000000000ff'); RAISE EXCEPTION 'campaña inexistente aceptada';
  EXCEPTION WHEN no_data_found THEN NULL; END;
  -- Solo admin cambia la etapa
  BEGIN PERFORM public.admin_set_campaign_kit_stage('51000000-0000-0000-0000-0000000000c1', 'encerramento'); RAISE EXCEPTION 'atleta cambió etapa';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM pg_temp.as_user('51000000-0000-0000-0000-000000000099');
  BEGIN PERFORM public.admin_set_campaign_kit_stage('51000000-0000-0000-0000-0000000000c1', 'otra'); RAISE EXCEPTION 'etapa inválida aceptada';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  -- Avance: avisa una vez a cada participante (aunque tenga dos filas) y es idempotente por etapa
  j := public.admin_set_campaign_kit_stage('51000000-0000-0000-0000-0000000000c1', 'encerramento');
  IF (j->>'notified')::int <> 1 OR j->>'previous' <> 'inicio' THEN RAISE EXCEPTION 'avance: %', j; END IF;
  SELECT count(*) INTO n FROM public.notifications WHERE user_id = '51000000-0000-0000-0000-000000000001' AND type = 'buky_kit_stage';
  IF n <> 1 THEN RAISE EXCEPTION 'aviso de etapa: %', n; END IF;
  PERFORM public.admin_set_campaign_kit_stage('51000000-0000-0000-0000-0000000000c1', 'avaliacao', false);   -- sin avisar
  SELECT count(*) INTO n FROM public.notifications WHERE user_id = '51000000-0000-0000-0000-000000000001' AND type = 'buky_kit_stage';
  IF n <> 1 THEN RAISE EXCEPTION 'p_notify=false no debe avisar'; END IF;
  -- Volver atrás no avisa; la etapa 'avaliacao' (marcada antes sin avisar) avisa al avanzar de verdad; ninguna se repite
  PERFORM public.admin_set_campaign_kit_stage('51000000-0000-0000-0000-0000000000c1', 'encerramento');
  PERFORM public.admin_set_campaign_kit_stage('51000000-0000-0000-0000-0000000000c1', 'avaliacao');
  PERFORM public.admin_set_campaign_kit_stage('51000000-0000-0000-0000-0000000000c1', 'ganhador');
  PERFORM public.admin_set_campaign_kit_stage('51000000-0000-0000-0000-0000000000c1', 'enviando');
  SELECT count(*) INTO n FROM public.notifications WHERE user_id = '51000000-0000-0000-0000-000000000001' AND type = 'buky_kit_stage';
  IF n <> 4 THEN RAISE EXCEPTION 'avisos de etapa esperados 4 (una por etapa avanzada: encerramento, avaliacao, ganhador, enviando) y hay %', n; END IF;
  -- El relleno de campañas terminadas solo corre al crear la columna (las de esta prueba se insertan después)
  IF (SELECT kit_stage FROM public.campaigns WHERE id = '51000000-0000-0000-0000-0000000000c2') <> 'inicio' THEN RAISE EXCEPTION 'relleno fuera de lugar'; END IF;
END $$;

-- Invitación al Patrocínio 3buk: avisa una sola vez
DO $$ DECLARE ed uuid; n integer; BEGIN
  PERFORM pg_temp.as_user('51000000-0000-0000-0000-000000000099');
  ed := public.admin_buky_sponsorship_edition_save(NULL, 'Edição 51', current_date - 1, current_date + 30, 'open');
  PERFORM public.admin_buky_sponsorship_invite(ed, '51000000-0000-0000-0000-000000000003');
  PERFORM public.admin_buky_sponsorship_invite(ed, '51000000-0000-0000-0000-000000000003');
  SELECT count(*) INTO n FROM public.notifications WHERE user_id = '51000000-0000-0000-0000-000000000003' AND type = 'buky_sponsorship_invite';
  IF n <> 1 THEN RAISE EXCEPTION 'la invitación debe avisar una vez y avisó %', n; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = '51000000-0000-0000-0000-000000000003' AND type = 'buky_sponsorship_invite' AND message LIKE '%Edição 51%' AND message LIKE '%60 segundos%') THEN RAISE EXCEPTION 'texto de la invitación'; END IF;
  -- Retirar y volver a invitar no repite el aviso
  PERFORM public.admin_buky_sponsorship_invite(ed, '51000000-0000-0000-0000-000000000003', false);
  PERFORM public.admin_buky_sponsorship_invite(ed, '51000000-0000-0000-0000-000000000003');
  SELECT count(*) INTO n FROM public.notifications WHERE user_id = '51000000-0000-0000-0000-000000000003' AND type = 'buky_sponsorship_invite';
  IF n <> 1 THEN RAISE EXCEPTION 'reinvitar no debe duplicar el aviso: %', n; END IF;
  -- Invitar a un Freemium sigue fallando
  BEGIN PERFORM public.admin_buky_sponsorship_invite(ed, '51000000-0000-0000-0000-000000000001'); RAISE EXCEPTION 'invitó a un Freemium';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN NULL; END;
END $$;
ROLLBACK;
