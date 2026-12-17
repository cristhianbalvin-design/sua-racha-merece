-- 72 · ENSAYO. Ejecutar completo en el SQL Editor ANTES del archivo real.
-- Crea la función, compra 2 fotos de prueba con saldo de prueba de un atleta real y SIEMPRE termina en error
-- para deshacer todo. Resultado esperado: ERROR ... DRYRUN72_OK_ROLLED_BACK {...}. No queda ningún cobro ni descarga.
BEGIN;
CREATE OR REPLACE FUNCTION public.buky_photo_buy_with_balance(p_photo_ids uuid[])
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
  v_user uuid := auth.uid();
  v_count integer;
  v_price integer;
  v_total bigint;
  v_balance bigint;
  v_cpf text;
  v_id uuid;
  v_photos jsonb;
BEGIN
  IF v_user IS NULL THEN RETURN jsonb_build_object('ok', false, 'reason', 'not_authenticated'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(v_user::text, 12));
  v_count := cardinality(p_photo_ids);
  IF v_count IS NULL OR v_count NOT BETWEEN 1 AND 20 OR array_ndims(p_photo_ids) <> 1 THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_selection');
  END IF;
  IF array_position(p_photo_ids, NULL) IS NOT NULL
     OR (SELECT count(DISTINCT id) FROM unnest(p_photo_ids) AS id) <> v_count THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'invalid_selection');
  END IF;
  IF (SELECT count(*) FROM public.event_photos WHERE id = ANY(p_photo_ids) AND status = 'published') <> v_count THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'photo_not_available');
  END IF;
  IF (SELECT count(DISTINCT photo_id) FROM public.photo_face_matches WHERE user_id = v_user AND photo_id = ANY(p_photo_ids)) <> v_count
     AND (public.setting_int('photo_require_face_match', 1) = 1 OR NOT EXISTS
       (SELECT 1 FROM public.participations WHERE user_id = v_user AND status <> 'Não concluído')) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'not_recognized');
  END IF;
  SELECT cpf INTO v_cpf FROM public.user_private WHERE user_id = v_user;
  IF v_cpf IS NULL THEN RETURN jsonb_build_object('ok', false, 'reason', 'cpf_required'); END IF;
  IF EXISTS (SELECT 1 FROM public.photo_downloads WHERE user_id = v_user AND event_photo_id = ANY(p_photo_ids)) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'already_owned');
  END IF;
  v_price := (public.get_my_download_status()->>'price_cents')::integer;
  IF v_price IS NULL OR v_price <= 0 THEN RETURN jsonb_build_object('ok', false, 'reason', 'not_for_sale'); END IF;
  v_total := v_price::bigint * v_count;
  SELECT balance_cents INTO v_balance FROM public.wallet_balances WHERE user_id = v_user FOR UPDATE;
  v_balance := coalesce(v_balance, 0);
  IF v_balance < v_total THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'insufficient_balance', 'amount_cents', v_total,
      'balance_cents', v_balance, 'missing_cents', v_total - v_balance);
  END IF;
  FOREACH v_id IN ARRAY p_photo_ids LOOP
    IF EXISTS (SELECT 1 FROM public.wallet_ledger WHERE user_id = v_user AND idempotency_key = 'photo:' || v_id::text) THEN
      RAISE EXCEPTION 'photo_purchase_ledger_conflict';
    END IF;
    PERFORM public.apply_wallet_movement(v_user, -v_price, 'photo_purchase', 'event_photo', v_id::text, 'photo:' || v_id::text, NULL);
    INSERT INTO public.photo_downloads (user_id, event_photo_id, charge, amount_cents, cpf)
    VALUES (v_user, v_id, 'paid', v_price, v_cpf);
  END LOOP;
  SELECT jsonb_agg(jsonb_build_object('id', id, 'image_url', image_url) ORDER BY id) INTO v_photos
    FROM public.event_photos WHERE id = ANY(p_photo_ids);
  SELECT balance_cents INTO v_balance FROM public.wallet_balances WHERE user_id = v_user;
  RETURN jsonb_build_object('ok', true, 'photos', v_photos, 'amount_cents', v_total, 'balance_cents', v_balance);
END;
$function$;
REVOKE ALL ON FUNCTION public.buky_photo_buy_with_balance(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_photo_buy_with_balance(uuid[]) TO authenticated;

DO $dry$
DECLARE
  v_user uuid; v_ids uuid[]; v_other uuid; v_price integer; v_before bigint; v_after bigint; v_res jsonb; v_checks integer := 0;
BEGIN
  SELECT m.user_id, array_agg(DISTINCT m.photo_id) INTO v_user, v_ids
  FROM public.photo_face_matches m
  JOIN public.event_photos p ON p.id = m.photo_id AND p.status = 'published'
  JOIN public.users u ON u.id = m.user_id AND u.role <> 'ADMIN'
  JOIN public.user_private up ON up.user_id = m.user_id AND up.cpf IS NOT NULL
  WHERE NOT EXISTS (SELECT 1 FROM public.photo_downloads d WHERE d.user_id = m.user_id AND d.event_photo_id = m.photo_id)
    AND NOT EXISTS (SELECT 1 FROM public.wallet_ledger l WHERE l.user_id = m.user_id AND l.idempotency_key = 'photo:' || m.photo_id::text)
  GROUP BY m.user_id HAVING count(DISTINCT m.photo_id) >= 2 LIMIT 1;
  IF v_user IS NULL THEN RAISE EXCEPTION 'DRYRUN72_FAIL sin datos: falta atleta no admin con CPF y dos fotos publicadas reconocidas y no compradas'; END IF;
  v_ids := v_ids[1:2];
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_user::text, true);
  v_price := (public.get_my_download_status()->>'price_cents')::integer;
  IF v_price IS NULL OR v_price <= 0 THEN RAISE EXCEPTION 'DRYRUN72_FAIL sin datos: precio de foto inválido'; END IF;
  SELECT coalesce((SELECT balance_cents FROM public.wallet_balances WHERE user_id = v_user), 0) INTO v_before;
  IF v_before > 0 THEN PERFORM public.apply_wallet_movement(v_user, -v_before, 'admin_adjustment', 'dryrun', '72', 'dryrun72:debit', NULL); END IF;
  v_res := public.buky_photo_buy_with_balance(v_ids);
  SELECT coalesce((SELECT balance_cents FROM public.wallet_balances WHERE user_id = v_user), 0) INTO v_after;
  IF v_res->>'reason' <> 'insufficient_balance' OR v_after <> 0 OR EXISTS (SELECT 1 FROM public.photo_downloads WHERE user_id = v_user AND event_photo_id = ANY(v_ids)) THEN RAISE EXCEPTION 'DRYRUN72_FAIL insuficiente %', v_res; END IF;
  v_checks := v_checks + 1;
  PERFORM public.apply_wallet_movement(v_user, v_price * 2, 'admin_adjustment', 'dryrun', '72', 'dryrun72:credit', NULL);
  v_res := public.buky_photo_buy_with_balance(v_ids);
  SELECT balance_cents INTO v_after FROM public.wallet_balances WHERE user_id = v_user;
  IF v_res->>'ok' <> 'true' OR (v_res->>'amount_cents')::integer <> v_price * 2 OR v_after <> 0 OR (SELECT count(*) FROM public.photo_downloads WHERE user_id = v_user AND event_photo_id = ANY(v_ids) AND charge = 'paid' AND amount_cents = v_price) <> 2 THEN RAISE EXCEPTION 'DRYRUN72_FAIL compra %', v_res; END IF;
  v_checks := v_checks + 1;
  IF public.buky_photo_buy_with_balance(v_ids)->>'reason' <> 'already_owned' THEN RAISE EXCEPTION 'DRYRUN72_FAIL repetición'; END IF;
  IF public.buky_photo_buy_with_balance(ARRAY[]::uuid[])->>'reason' <> 'invalid_selection' OR public.buky_photo_buy_with_balance(array_fill(v_ids[1], ARRAY[21]))->>'reason' <> 'invalid_selection' OR public.buky_photo_buy_with_balance(ARRAY[v_ids[1], v_ids[1]])->>'reason' <> 'invalid_selection' OR public.buky_photo_buy_with_balance(ARRAY[NULL]::uuid[])->>'reason' <> 'invalid_selection' THEN RAISE EXCEPTION 'DRYRUN72_FAIL selección'; END IF;
  IF public.buky_photo_buy_with_balance(ARRAY['00000000-0000-0000-0000-000000000000'::uuid])->>'reason' <> 'photo_not_available' THEN RAISE EXCEPTION 'DRYRUN72_FAIL foto inexistente'; END IF;
  v_checks := v_checks + 3;
  SELECT p.id INTO v_other FROM public.event_photos p WHERE p.status = 'published' AND NOT EXISTS (SELECT 1 FROM public.photo_face_matches m WHERE m.user_id = v_user AND m.photo_id = p.id) LIMIT 1;
  IF v_other IS NULL THEN RAISE EXCEPTION 'DRYRUN72_FAIL sin datos: falta foto publicada no reconocida'; END IF;
  -- Fuerza la regla estricta solo dentro de esta transacción de ensayo.
  INSERT INTO public.app_settings (key, value) VALUES ('photo_require_face_match', '1') ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value;
  IF public.buky_photo_buy_with_balance(ARRAY[v_other])->>'reason' <> 'not_recognized' THEN RAISE EXCEPTION 'DRYRUN72_FAIL reconocimiento'; END IF;
  IF has_function_privilege('anon', 'public.buky_photo_buy_with_balance(uuid[])', 'EXECUTE') OR NOT has_function_privilege('authenticated', 'public.buky_photo_buy_with_balance(uuid[])', 'EXECUTE') THEN RAISE EXCEPTION 'DRYRUN72_FAIL permisos'; END IF;
  v_checks := v_checks + 2;
  RAISE EXCEPTION 'DRYRUN72_OK_ROLLED_BACK %', jsonb_build_object('comprobaciones', v_checks, 'usuario', v_user);
END $dry$;
ROLLBACK;
