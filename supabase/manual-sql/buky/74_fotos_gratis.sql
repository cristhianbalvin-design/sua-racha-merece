-- 74 · Fotos gratis durante el lanzamiento (decisión de Cristhian, 19/12/2026). Programado por Claude.
--   * Ajustes nuevos (editables en el admin, pantalla de parámetros buky_*):
--       buky_photos_free_mode   1 = fotos gratis (sin cobro y sin CPF), 0 = vuelve el cobro anterior. Queda en 1.
--       buky_photos_daily_limit máximo de fotos nuevas por atleta cada 24 h en modo gratis. 0 = sin límite. Queda en 0.
--   * photo_downloads_charge admite el tipo 'launch' (descarga gratis de lanzamiento, monto 0, no genera ganancia de fotógrafo).
--   * check_and_register_download: en modo gratis exige reconocimiento facial pero NO exige CPF ni cobra ni gasta la cortesía anual.
--     Con el modo apagado se comporta exactamente como antes (CPF, cortesía, compra con saldo).
--   * get_my_download_status: añade free_mode / daily_limit / daily_used y en modo gratis informa price_cents = 0
--     (las versiones anteriores de la app dejan de mostrar «comprar»).
--   * No toca buky_photo_buy_with_balance ni el reparto 80/20: quedan listos para reactivar el cobro.
-- Los permisos de las funciones no cambian (CREATE OR REPLACE los conserva). Ejecutar antes 74_fotos_gratis_ensayo.sql.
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
COMMIT;
