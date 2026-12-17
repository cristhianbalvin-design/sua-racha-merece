-- 70 · ENSAYO. Ejecutar completo en el SQL Editor ANTES del archivo real.
-- Aplica los mismos cambios, prueba con una foto que un atleta ya descargó y SIEMPRE termina en error
-- para deshacer todo. Resultado esperado: ERROR ... DRYRUN70_OK_ROLLED_BACK {...}.
BEGIN;

-- Vista previa con marca de agua (la genera el servicio de Railway, /preview).
ALTER TABLE public.event_photos ADD COLUMN IF NOT EXISTS preview_url text;
GRANT SELECT (preview_url) ON public.event_photos TO anon, authenticated;

-- La página de compra (/comprar-fotos) muestra la vista previa, nunca el original.
CREATE OR REPLACE FUNCTION public.photo_link_view(p_token text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
  v_link public.photo_purchase_links%ROWTYPE;
  v_quote jsonb;
BEGIN
  SELECT * INTO v_link FROM public.photo_purchase_links WHERE token_hash = public.photo_link_hash(p_token);
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'reason', 'link_invalid'); END IF;
  IF v_link.used_at IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'reason', 'link_used'); END IF;
  IF v_link.expires_at <= now() THEN RETURN jsonb_build_object('ok', false, 'reason', 'link_expired'); END IF;
  v_quote := public.photo_purchase_quote(v_link.user_id, v_link.photo_ids);
  IF NOT (v_quote ->> 'ok')::boolean THEN RETURN v_quote; END IF;
  RETURN jsonb_build_object('ok', true, 'expires_at', v_link.expires_at, 'count', v_quote -> 'count',
    'price_cents', v_quote -> 'price_cents', 'amount_cents', v_quote -> 'amount_cents',
    'photos', (SELECT jsonb_agg(jsonb_build_object('id', p.id, 'image_url', p.preview_url) ORDER BY p.id)
               FROM public.event_photos p WHERE p.id = ANY (v_link.photo_ids)));
END $function$;

-- Igual que la versión vigente; cuando la descarga se permite devuelve también la URL original,
-- que la app ya no recibe en la búsqueda.
CREATE OR REPLACE FUNCTION public.check_and_register_download(p_event_photo_id uuid, p_confirm_purchase boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_status jsonb;
  v_charge text;
  v_price integer := 0;
  v_cpf text;
  v_url text;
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
  SELECT cpf INTO v_cpf FROM public.user_private WHERE user_id = v_user_id;
  IF v_cpf IS NULL THEN
    RETURN jsonb_build_object('allowed', false, 'reason', 'cpf_required');
  END IF;

  IF EXISTS (SELECT 1 FROM public.photo_downloads WHERE user_id = v_user_id AND event_photo_id = p_event_photo_id) THEN
    v_charge := 'again';  -- volver a bajar es gratis
  ELSIF public.is_admin() THEN
    v_charge := 'admin';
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
    UPDATE public.photo_downloads SET last_downloaded_at = now(), download_count = download_count + 1, cpf = v_cpf
    WHERE user_id = v_user_id AND event_photo_id = p_event_photo_id;
  ELSE
    INSERT INTO public.photo_downloads (user_id, event_photo_id, charge, amount_cents, cpf)
    VALUES (v_user_id, p_event_photo_id, v_charge, v_price, v_cpf);
  END IF;
  RETURN jsonb_build_object('allowed', true, 'charged', CASE v_charge WHEN 'paid' THEN 'wallet' WHEN 'free' THEN 'free' ELSE 'none' END,
                            'price_cents', v_price, 'status', public.get_my_download_status(), 'image_url', v_url);
END;
$function$;

-- URL original solo para quien puede verla: admin, el fotógrafo de la foto o quien ya la tiene.
CREATE OR REPLACE FUNCTION public.buky_photo_originals(p_ids uuid[])
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $function$
DECLARE v_uid uuid := auth.uid(); v_admin boolean; v_ph uuid;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
  IF p_ids IS NULL OR cardinality(p_ids) = 0 THEN RETURN '[]'::jsonb; END IF;
  IF cardinality(p_ids) > 200 THEN RAISE EXCEPTION 'too_many_photos' USING ERRCODE = '22023'; END IF;
  v_admin := coalesce(public.is_admin(), false);
  v_ph := public.current_photographer_id();
  RETURN coalesce((
    SELECT jsonb_agg(jsonb_build_object('id', p.id, 'image_url', p.image_url))
    FROM public.event_photos p
    WHERE p.id = ANY (p_ids)
      AND (v_admin
           OR (v_ph IS NOT NULL AND p.photographer_id = v_ph)
           OR EXISTS (SELECT 1 FROM public.photo_downloads d WHERE d.user_id = v_uid AND d.event_photo_id = p.id))
  ), '[]'::jsonb);
END $function$;
REVOKE ALL ON FUNCTION public.buky_photo_originals(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_photo_originals(uuid[]) TO authenticated, service_role;

DO $dry$
DECLARE
  v_user uuid; v_photo uuid; v_other uuid; v_url text; v_res jsonb; v_checks integer := 0;
BEGIN
  IF NOT has_column_privilege('anon', 'public.event_photos', 'preview_url', 'SELECT') THEN RAISE EXCEPTION 'DRYRUN70_FAIL permiso preview_url'; END IF;
  v_checks := v_checks + 1;

  -- Un atleta (no admin ni fotógrafo) con una descarga de una foto publicada que reconoció.
  SELECT d.user_id, d.event_photo_id, p.image_url INTO v_user, v_photo, v_url
  FROM public.photo_downloads d
  JOIN public.event_photos p ON p.id = d.event_photo_id AND p.status = 'published'
  JOIN public.user_private up ON up.user_id = d.user_id AND up.cpf IS NOT NULL
  JOIN public.users u ON u.id = d.user_id AND u.role <> 'ADMIN'
  WHERE EXISTS (SELECT 1 FROM public.photo_face_matches m WHERE m.user_id = d.user_id AND m.photo_id = d.event_photo_id)
    AND NOT EXISTS (SELECT 1 FROM public.photographers ph WHERE ph.auth_user_id = d.user_id)
  ORDER BY d.event_photo_id LIMIT 1;
  IF v_user IS NULL THEN RAISE EXCEPTION 'DRYRUN70_FAIL sin descarga de prueba'; END IF;
  SELECT p.id INTO v_other FROM public.event_photos p
   WHERE p.status = 'published' AND NOT EXISTS (SELECT 1 FROM public.photo_downloads d WHERE d.user_id = v_user AND d.event_photo_id = p.id)
   ORDER BY p.id LIMIT 1;
  UPDATE public.event_photos SET preview_url = 'https://example.invalid/previews/ensayo70.jpg' WHERE id = v_photo;
  PERFORM pg_catalog.set_config('request.jwt.claim.sub', v_user::text, true);

  -- Volver a descargar una foto propia devuelve la URL original.
  v_res := public.check_and_register_download(v_photo, false);
  IF NOT (v_res->>'allowed')::boolean OR v_res->>'image_url' IS DISTINCT FROM v_url THEN RAISE EXCEPTION 'DRYRUN70_FAIL descarga %', v_res - 'status'; END IF;
  v_checks := v_checks + 1;

  -- Originales: la propia sí, la ajena no.
  v_res := public.buky_photo_originals(ARRAY[v_photo, v_other]);
  IF jsonb_array_length(v_res) <> 1 OR v_res->0->>'id' <> v_photo::text OR v_res->0->>'image_url' <> v_url THEN RAISE EXCEPTION 'DRYRUN70_FAIL originales %', v_res; END IF;
  IF public.buky_photo_originals(ARRAY[]::uuid[]) <> '[]'::jsonb THEN RAISE EXCEPTION 'DRYRUN70_FAIL lista vacía'; END IF;
  v_checks := v_checks + 2;

  -- La página de compra usa la vista previa.
  IF position('p.preview_url' in (SELECT prosrc FROM pg_proc WHERE oid = 'public.photo_link_view(text)'::regprocedure)) = 0 THEN RAISE EXCEPTION 'DRYRUN70_FAIL photo_link_view'; END IF;
  v_checks := v_checks + 1;

  -- Permisos.
  IF has_function_privilege('anon', 'public.buky_photo_originals(uuid[])', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'public.buky_photo_originals(uuid[])', 'EXECUTE')
     OR has_function_privilege('anon', 'public.check_and_register_download(uuid,boolean)', 'EXECUTE')
     OR NOT has_function_privilege('anon', 'public.photo_link_view(text)', 'EXECUTE') THEN RAISE EXCEPTION 'DRYRUN70_FAIL permisos'; END IF;
  v_checks := v_checks + 1;

  RAISE EXCEPTION 'DRYRUN70_OK_ROLLED_BACK %', pg_catalog.jsonb_build_object('comprobaciones', v_checks, 'foto', v_photo);
END $dry$;

ROLLBACK;
