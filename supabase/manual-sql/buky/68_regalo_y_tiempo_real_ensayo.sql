-- 68 · ENSAYO. Ejecutar completo en el SQL Editor ANTES del archivo real.
-- Aplica los mismos cambios, regala 7 Bukys de prueba a un atleta existente y SIEMPRE termina en error para deshacer todo.
-- Resultado esperado: ERROR ... DRYRUN68_OK_ROLLED_BACK {...}. Cualquier otro error significa que algo falló.
-- No queda ningún saldo ni aviso, y no se envía ningún push (la cola de envío también se deshace).
BEGIN;

INSERT INTO public.notification_types (kind, label, description, audience, in_app_enabled, email_enabled, push_enabled, legacy, implemented) VALUES
  ('buky_gift', 'Bukys de presente', 'O atleta recebeu Bukys de presente da 3buk.', 'athlete', true, false, true, false, true)
ON CONFLICT (kind) DO NOTHING;

-- B11: el regalo del administrador avisa al atleta (en la app y por push).
-- Igual que la versión vigente; solo se agrega el aviso cuando el movimiento no es duplicado.
CREATE OR REPLACE FUNCTION public.admin_buky_gift(p_user_id uuid, p_amount integer, p_note text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_move jsonb;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501';
  END IF;
  IF p_amount IS NULL OR p_amount < 1 OR p_amount > 1000 THEN
    RAISE EXCEPTION 'invalid_amount' USING ERRCODE = '22023';
  END IF;
  IF p_note IS NULL OR char_length(trim(p_note)) < 3 THEN
    RAISE EXCEPTION 'note_required' USING ERRCODE = '22023';
  END IF;
  v_move := public.apply_buky_movement(p_user_id, 'gift', p_amount, 'admin', auth.uid()::text, NULL, trim(p_note));
  IF coalesce((v_move->>'duplicate')::boolean, false) = false THEN
    PERFORM public.notify_user(p_user_id, 'buky_gift',
      CASE WHEN p_amount = 1 THEN 'Você recebeu 1 Buky de presente' ELSE 'Você recebeu ' || p_amount || ' Bukys de presente' END,
      'A 3buk ' || CASE WHEN p_amount = 1 THEN 'colocou 1 Buky' ELSE 'colocou ' || p_amount || ' Bukys' END
        || ' na sua bolsa. Você pode enviá-los ao ranking mensal; presentes não contam para o Kit 3buk.');
  END IF;
  RETURN v_move;
END;
$$;

-- B13: los avisos nuevos llegan a la app abierta en tiempo real (Realtime respeta la política
-- "Users see own notifications": cada usuario solo recibe los suyos).
DO $pub$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_catalog.pg_publication WHERE pubname = 'supabase_realtime')
     AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'notifications') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.notifications;
  END IF;
END $pub$;

DO $dry$
DECLARE
  v_admin uuid; v_user uuid; v_bal integer; v_gift integer; v_res jsonb; v_n integer; v_checks integer := 0; v_title text; v_msg text;
BEGIN
  SELECT u.id INTO v_admin FROM public.users u WHERE u.role = 'ADMIN' ORDER BY u.id LIMIT 1;
  SELECT u.id INTO v_user FROM public.users u WHERE u.role <> 'ADMIN' AND u.id <> v_admin ORDER BY u.id LIMIT 1;
  IF v_admin IS NULL OR v_user IS NULL THEN RAISE EXCEPTION 'DRYRUN68_FAIL sin usuarios'; END IF;
  INSERT INTO public.buky_balances(user_id) VALUES (v_user) ON CONFLICT (user_id) DO NOTHING;
  SELECT balance, gift_total INTO v_bal, v_gift FROM public.buky_balances WHERE user_id = v_user;

  -- Un atleta no puede regalar.
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_user::text, true);
  BEGIN PERFORM public.admin_buky_gift(v_user, 7, 'ensayo 68'); RAISE EXCEPTION 'DRYRUN68_FAIL regalo sin admin';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  v_checks := v_checks + 1;

  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_admin::text, true);
  -- Validaciones de siempre.
  BEGIN PERFORM public.admin_buky_gift(v_user, 0, 'ensayo 68'); RAISE EXCEPTION 'DRYRUN68_FAIL monto 0';
  EXCEPTION WHEN invalid_parameter_value THEN IF SQLERRM <> 'invalid_amount' THEN RAISE; END IF; END;
  BEGIN PERFORM public.admin_buky_gift(v_user, 7, 'x'); RAISE EXCEPTION 'DRYRUN68_FAIL nota corta';
  EXCEPTION WHEN invalid_parameter_value THEN IF SQLERRM <> 'note_required' THEN RAISE; END IF; END;
  v_checks := v_checks + 2;

  v_res := public.admin_buky_gift(v_user, 7, 'ensayo 68');
  IF (v_res->>'balance')::integer <> v_bal + 7 THEN RAISE EXCEPTION 'DRYRUN68_FAIL saldo %', v_res; END IF;
  IF (SELECT gift_total FROM public.buky_balances WHERE user_id = v_user) <> v_gift + 7 THEN RAISE EXCEPTION 'DRYRUN68_FAIL gift_total'; END IF;
  SELECT count(*), max(title), max(message) INTO v_n, v_title, v_msg FROM public.notifications
   WHERE user_id = v_user AND type = 'buky_gift' AND created_at >= pg_catalog.transaction_timestamp();
  IF v_n <> 1 OR v_title <> 'Você recebeu 7 Bukys de presente' THEN RAISE EXCEPTION 'DRYRUN68_FAIL aviso % %', v_n, v_title; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.notification_outbox o JOIN public.notifications n ON n.id = o.notification_id
     WHERE n.user_id = v_user AND n.type = 'buky_gift' AND o.channel = 'push') THEN RAISE EXCEPTION 'DRYRUN68_FAIL push en cola'; END IF;
  IF EXISTS (SELECT 1 FROM public.notification_outbox o JOIN public.notifications n ON n.id = o.notification_id
     WHERE n.user_id = v_user AND n.type = 'buky_gift' AND o.channel = 'email') THEN RAISE EXCEPTION 'DRYRUN68_FAIL email no esperado'; END IF;
  v_checks := v_checks + 5;

  -- 1 Buky: texto en singular.
  PERFORM public.admin_buky_gift(v_user, 1, 'ensayo 68');
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE user_id = v_user AND type = 'buky_gift' AND title = 'Você recebeu 1 Buky de presente') THEN RAISE EXCEPTION 'DRYRUN68_FAIL singular'; END IF;
  v_checks := v_checks + 1;

  -- Realtime: la tabla está publicada y la política de lectura sigue limitada al dueño.
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'notifications') THEN RAISE EXCEPTION 'DRYRUN68_FAIL realtime'; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_policies WHERE schemaname = 'public' AND tablename = 'notifications' AND cmd = 'SELECT' AND qual = '(auth.uid() = user_id)') THEN RAISE EXCEPTION 'DRYRUN68_FAIL politica'; END IF;
  -- La función conserva sus permisos.
  IF has_function_privilege('anon', 'public.admin_buky_gift(uuid,integer,text)', 'EXECUTE') OR NOT has_function_privilege('authenticated', 'public.admin_buky_gift(uuid,integer,text)', 'EXECUTE') THEN RAISE EXCEPTION 'DRYRUN68_FAIL permisos'; END IF;
  v_checks := v_checks + 2;

  RAISE EXCEPTION 'DRYRUN68_OK_ROLLED_BACK %', pg_catalog.jsonb_build_object('comprobaciones', v_checks, 'ejemplo_aviso', v_title || ' — ' || v_msg);
END $dry$;

ROLLBACK;
