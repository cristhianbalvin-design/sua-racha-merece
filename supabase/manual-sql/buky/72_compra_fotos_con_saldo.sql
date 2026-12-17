-- 72 · Compra de fotos solo con el saldo de la billetera (decisión de Cristhian, 17/12/2026). Programado por Codex (GPT-6.1 Terra, high).
--   * Función nueva buky_photo_buy_with_balance(ids): compra atómica de 1 a 20 fotos con el saldo; si no alcanza no cobra
--     nada y devuelve cuánto falta. Misma validación que check_and_register_download (reconocimiento, CPF, ya comprada).
--   * Cobra con apply_wallet_movement (photo_purchase, clave photo:<id>) e inserta photo_downloads 'paid', así se mantiene
--     el reparto al fotógrafo. No reemplaza ninguna función existente. Ejecutar antes 72_compra_fotos_con_saldo_ensayo.sql.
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
COMMIT;
