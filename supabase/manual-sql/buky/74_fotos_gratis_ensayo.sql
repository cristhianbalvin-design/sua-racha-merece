-- 74 · ENSAYO. Ejecutar completo en el SQL Editor ANTES del archivo real.
-- Aplica los cambios, descarga fotos de prueba de un atleta real (sin CPF) y SIEMPRE termina en error para deshacer todo.
-- Resultado esperado: ERROR ... DRYRUN74_OK_ROLLED_BACK {...}. No queda ninguna descarga, ajuste ni cambio.
BEGIN;

INSERT INTO public.app_settings (key, value, description) VALUES
  ('buky_photos_free_mode', '1'::jsonb, 'Fotos gratis: 1 = descarga sin cobro y sin CPF (con reconocimiento facial); 0 = vuelve el cobro y la cortesía anual.'),
  ('buky_photos_daily_limit', '0'::jsonb, 'Fotos gratis: máximo de fotos nuevas por atleta cada 24 h (solo en modo gratis). 0 = sin límite.')
ON CONFLICT (key) DO NOTHING;

ALTER TABLE public.photo_downloads DROP CONSTRAINT IF EXISTS photo_downloads_charge;
ALTER TABLE public.photo_downloads ADD CONSTRAINT photo_downloads_charge CHECK (charge IN ('free', 'paid', 'admin', 'legacy', 'launch'));

CREATE OR REPLACE FUNCTION public.get_my_download_status()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_premium boolean;
  v_start timestamptz;
  v_total integer;
  v_used integer;
  v_found integer;
  v_min integer;
  v_eligible boolean;
  v_price integer;
  v_balance bigint;
  v_free_mode boolean;
  v_limit integer;
  v_daily_used integer;
BEGIN
  IF v_user_id IS NULL THEN
    RETURN NULL;
  END IF;
  v_premium := public.user_is_premium(v_user_id);
  v_start := public.photo_year_start(v_user_id);
  v_total := CASE WHEN v_premium THEN public.setting_int('free_photos_premium_per_year', 3)
                  ELSE public.setting_int('free_photos_freemium_per_year', 1) END;
  v_found := coalesce((SELECT found_total FROM public.buky_balances WHERE user_id = v_user_id), 0);
  v_min := public.buky_setting_num('buky_free_photo_min_found', 300);
  v_eligible := v_premium OR v_found >= v_min;
  SELECT count(*) INTO v_used FROM public.photo_downloads
  WHERE user_id = v_user_id AND charge = 'free' AND first_downloaded_at >= v_start;
  v_free_mode := public.buky_setting_num('buky_photos_free_mode', 0) = 1;
  v_limit := greatest(public.buky_setting_num('buky_photos_daily_limit', 0), 0)::integer;
  SELECT count(*) INTO v_daily_used FROM public.photo_downloads
  WHERE user_id = v_user_id AND charge = 'launch' AND first_downloaded_at >= now() - interval '24 hours';
  v_price := CASE WHEN v_free_mode THEN 0 ELSE public.setting_int('photo_price_cents', 1000) END;
  v_balance := coalesce((SELECT balance_cents FROM public.wallet_balances WHERE user_id = v_user_id), 0);
  RETURN jsonb_build_object(
    'plan', CASE WHEN v_premium THEN 'Premium' ELSE 'Freemium' END,
    'premium_until', (SELECT premium_until FROM public.users WHERE id = v_user_id),
    'free_total', v_total,
    'free_used', LEAST(v_used, v_total),
    'free_remaining', CASE WHEN v_eligible THEN GREATEST(v_total - v_used, 0) ELSE 0 END,
    'free_eligible', v_eligible,
    'found_total', v_found,
    'found_min', v_min,
    'year_start', v_start,
    'next_free_at', v_start + interval '1 year',
    'price_cents', v_price,
    'balance_cents', v_balance,
    'photos_affordable', CASE WHEN v_price > 0 THEN v_balance / v_price ELSE 0 END,
    'free_mode', v_free_mode,
    'daily_limit', v_limit,
    'daily_used', v_daily_used
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.check_and_register_download(p_event_photo_id uuid, p_confirm_purchase boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_status jsonb;
  v_charge text;
  v_price integer := 0;
  v_cpf text;
  v_url text;
  v_free_mode boolean;
  v_limit integer;
BEGIN
  IF v_user_id IS NULL THEN
    RETURN jsonb_build_object('allowed', false, 'reason', 'not_authenticated');
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(v_user_id::text, 12));

  SELECT image_url INTO v_url FROM public.event_photos WHERE id = p_event_photo_id AND status = 'published';
  IF NOT FOUND THEN
    RETURN jsonb_build_object('allowed', false, 'reason', 'photo_not_available');
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.photo_face_matches WHERE user_id = v_user_id AND photo_id = p_event_photo_id)
     AND (public.setting_int('photo_require_face_match', 1) = 1
          OR NOT EXISTS (SELECT 1 FROM public.participations
                         WHERE user_id = v_user_id AND status <> 'Não concluído')) THEN
    RETURN jsonb_build_object('allowed', false, 'reason', 'not_recognized');
  END IF;

  v_free_mode := public.buky_setting_num('buky_photos_free_mode', 0) = 1;
  SELECT cpf INTO v_cpf FROM public.user_private WHERE user_id = v_user_id;
  -- El CPF solo se exige cuando hay cobro. En modo gratis se guarda si el atleta ya lo tiene.
  IF v_cpf IS NULL AND NOT v_free_mode THEN
    RETURN jsonb_build_object('allowed', false, 'reason', 'cpf_required');
  END IF;

  IF EXISTS (SELECT 1 FROM public.photo_downloads WHERE user_id = v_user_id AND event_photo_id = p_event_photo_id) THEN
    v_charge := 'again';  -- volver a bajar es gratis
  ELSIF public.is_admin() THEN
    v_charge := 'admin';
  ELSIF v_free_mode THEN
    v_limit := greatest(public.buky_setting_num('buky_photos_daily_limit', 0), 0)::integer;
    IF v_limit > 0 AND (SELECT count(*) FROM public.photo_downloads
                        WHERE user_id = v_user_id AND charge = 'launch'
                          AND first_downloaded_at >= now() - interval '24 hours') >= v_limit THEN
      RETURN jsonb_build_object('allowed', false, 'reason', 'daily_limit', 'daily_limit', v_limit,
                                'status', public.get_my_download_status());
    END IF;
    v_charge := 'launch';
  ELSE
    v_status := public.get_my_download_status();
    IF (v_status ->> 'free_remaining')::integer > 0 THEN
      v_charge := 'free';
    ELSE
      v_price := (v_status ->> 'price_cents')::integer;
      IF NOT coalesce(p_confirm_purchase, false) THEN
        RETURN jsonb_build_object('allowed', false, 'reason', 'purchase_required', 'price_cents', v_price, 'status', v_status);
      END IF;
      BEGIN
        PERFORM public.apply_wallet_movement(v_user_id, -v_price, 'photo_purchase', 'event_photo', p_event_photo_id::text,
                                             'photo:' || p_event_photo_id::text, NULL);
      EXCEPTION WHEN SQLSTATE 'P0001' THEN
        IF SQLERRM <> 'insufficient_balance' THEN RAISE; END IF;
        RETURN jsonb_build_object('allowed', false, 'reason', 'insufficient_balance', 'price_cents', v_price, 'status', v_status);
      END;
      v_charge := 'paid';
    END IF;
  END IF;

  IF v_charge = 'again' THEN
    UPDATE public.photo_downloads SET last_downloaded_at = now(), download_count = download_count + 1, cpf = coalesce(v_cpf, cpf)
    WHERE user_id = v_user_id AND event_photo_id = p_event_photo_id;
  ELSE
    INSERT INTO public.photo_downloads (user_id, event_photo_id, charge, amount_cents, cpf)
    VALUES (v_user_id, p_event_photo_id, v_charge, v_price, v_cpf);
  END IF;
  RETURN jsonb_build_object('allowed', true, 'charged', CASE v_charge WHEN 'paid' THEN 'wallet' WHEN 'free' THEN 'free' ELSE 'none' END,
                            'price_cents', v_price, 'status', public.get_my_download_status(), 'image_url', v_url);
END;
$function$;

DO $dry$
DECLARE
  v_user uuid; v_ids uuid[]; v_other uuid; v_res jsonb; v_checks integer := 0;
BEGIN
  SELECT m.user_id, array_agg(DISTINCT m.photo_id) INTO v_user, v_ids
  FROM public.photo_face_matches m
  JOIN public.event_photos p ON p.id = m.photo_id AND p.status = 'published'
  JOIN public.users u ON u.id = m.user_id AND u.role <> 'ADMIN'
  WHERE NOT EXISTS (SELECT 1 FROM public.photo_downloads d WHERE d.user_id = m.user_id AND d.event_photo_id = m.photo_id)
  GROUP BY m.user_id HAVING count(DISTINCT m.photo_id) >= 3 LIMIT 1;
  IF v_user IS NULL THEN RAISE EXCEPTION 'DRYRUN74_FAIL sin datos: falta atleta no admin con tres fotos publicadas reconocidas y no descargadas'; END IF;
  v_ids := v_ids[1:3];
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_user::text, true);
  -- Sin CPF (la columna no admite NULL: se borra la fila dentro de la transacción de ensayo): en modo gratis debe pasar igual.
  DELETE FROM public.user_private WHERE user_id = v_user;

  -- 1) Modo gratis activo: estado sin precio y descarga sin CPF ni cobro.
  UPDATE public.app_settings SET value = '1'::jsonb WHERE key = 'buky_photos_free_mode';
  UPDATE public.app_settings SET value = '0'::jsonb WHERE key = 'buky_photos_daily_limit';
  v_res := public.get_my_download_status();
  IF (v_res->>'free_mode')::boolean IS NOT TRUE OR (v_res->>'price_cents')::integer <> 0 OR (v_res->>'daily_limit')::integer <> 0 THEN RAISE EXCEPTION 'DRYRUN74_FAIL estado %', v_res; END IF;
  v_checks := v_checks + 1;
  v_res := public.check_and_register_download(v_ids[1], false);
  IF v_res->>'allowed' <> 'true' OR v_res->>'charged' <> 'none' OR (v_res->>'price_cents')::integer <> 0 OR v_res->>'image_url' IS NULL
     OR (SELECT count(*) FROM public.photo_downloads WHERE user_id = v_user AND event_photo_id = v_ids[1] AND charge = 'launch' AND amount_cents = 0) <> 1 THEN RAISE EXCEPTION 'DRYRUN74_FAIL gratis %', v_res; END IF;
  v_checks := v_checks + 1;
  IF EXISTS (SELECT 1 FROM public.buky_photo_earnings e JOIN public.photo_downloads d ON d.id = e.download_id WHERE d.user_id = v_user AND d.event_photo_id = v_ids[1]) THEN RAISE EXCEPTION 'DRYRUN74_FAIL ganancia indebida'; END IF;
  v_checks := v_checks + 1;
  -- Repetir la foto no vuelve a contar.
  v_res := public.check_and_register_download(v_ids[1], false);
  IF v_res->>'allowed' <> 'true' OR (SELECT count(*) FROM public.photo_downloads WHERE user_id = v_user AND event_photo_id = v_ids[1]) <> 1 THEN RAISE EXCEPTION 'DRYRUN74_FAIL repetición %', v_res; END IF;
  v_checks := v_checks + 1;

  -- 2) Límite diario = 1: la segunda foto nueva se bloquea; la ya descargada sigue disponible.
  UPDATE public.app_settings SET value = '1'::jsonb WHERE key = 'buky_photos_daily_limit';
  v_res := public.check_and_register_download(v_ids[2], false);
  IF v_res->>'allowed' <> 'false' OR v_res->>'reason' <> 'daily_limit' OR (v_res->>'daily_limit')::integer <> 1
     OR EXISTS (SELECT 1 FROM public.photo_downloads WHERE user_id = v_user AND event_photo_id = v_ids[2]) THEN RAISE EXCEPTION 'DRYRUN74_FAIL límite %', v_res; END IF;
  IF public.check_and_register_download(v_ids[1], false)->>'allowed' <> 'true' THEN RAISE EXCEPTION 'DRYRUN74_FAIL repetición con límite'; END IF;
  v_checks := v_checks + 2;
  UPDATE public.app_settings SET value = '0'::jsonb WHERE key = 'buky_photos_daily_limit';
  IF public.check_and_register_download(v_ids[2], false)->>'allowed' <> 'true' THEN RAISE EXCEPTION 'DRYRUN74_FAIL sin límite'; END IF;
  v_checks := v_checks + 1;

  -- 3) El reconocimiento facial sigue siendo obligatorio.
  SELECT p.id INTO v_other FROM public.event_photos p WHERE p.status = 'published' AND NOT EXISTS (SELECT 1 FROM public.photo_face_matches m WHERE m.user_id = v_user AND m.photo_id = p.id) LIMIT 1;
  IF v_other IS NULL THEN RAISE EXCEPTION 'DRYRUN74_FAIL sin datos: falta foto publicada no reconocida'; END IF;
  INSERT INTO public.app_settings (key, value) VALUES ('photo_require_face_match', '1') ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value;
  IF public.check_and_register_download(v_other, false)->>'reason' <> 'not_recognized' THEN RAISE EXCEPTION 'DRYRUN74_FAIL reconocimiento'; END IF;
  IF public.check_and_register_download('00000000-0000-0000-0000-000000000000'::uuid, false)->>'reason' <> 'photo_not_available' THEN RAISE EXCEPTION 'DRYRUN74_FAIL foto inexistente'; END IF;
  v_checks := v_checks + 2;

  -- 4) Modo gratis apagado: vuelve el comportamiento anterior (CPF obligatorio, precio normal).
  UPDATE public.app_settings SET value = '0'::jsonb WHERE key = 'buky_photos_free_mode';
  v_res := public.check_and_register_download(v_ids[3], false);
  IF v_res->>'reason' <> 'cpf_required' THEN RAISE EXCEPTION 'DRYRUN74_FAIL sin modo gratis %', v_res; END IF;
  IF (public.get_my_download_status()->>'price_cents')::integer <> public.setting_int('photo_price_cents', 1000) OR (public.get_my_download_status()->>'free_mode')::boolean IS NOT FALSE THEN RAISE EXCEPTION 'DRYRUN74_FAIL precio restaurado'; END IF;
  v_checks := v_checks + 2;

  -- 5) Permisos y constraint.
  IF has_function_privilege('anon', 'public.check_and_register_download(uuid,boolean)', 'EXECUTE') OR NOT has_function_privilege('authenticated', 'public.check_and_register_download(uuid,boolean)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.get_my_download_status()', 'EXECUTE') OR NOT has_function_privilege('authenticated', 'public.get_my_download_status()', 'EXECUTE') THEN RAISE EXCEPTION 'DRYRUN74_FAIL permisos'; END IF;
  v_checks := v_checks + 1;
  RAISE EXCEPTION 'DRYRUN74_OK_ROLLED_BACK %', jsonb_build_object('comprobaciones', v_checks, 'usuario', v_user);
END $dry$;
ROLLBACK;
