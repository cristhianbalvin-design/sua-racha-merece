-- 70 · Vista previa con marca de agua (decisión de Cristhian, 17/12/2026), parte 1 de 2
-- Base: definiciones vigentes de photo_link_view (SQL 66) y check_and_register_download (comprobadas el 17/12/2026).
--   * Columna nueva event_photos.preview_url (copia reducida con «3buk · AMOSTRA», la genera Railway /preview).
--   * photo_link_view: la página de compra muestra la vista previa en lugar del original.
--   * check_and_register_download: igual que antes; si la descarga se permite, devuelve también image_url.
--   * Función nueva buky_photo_originals(ids): URL original solo para admin, el fotógrafo de la foto o quien ya la tiene.
-- La parte 2 (71) quita a anon y authenticated la lectura directa de image_url; se aplica después de generar
-- las vistas previas de las fotos existentes. Ejecutar antes 70_vista_previa_fotos_ensayo.sql.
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

COMMIT;
