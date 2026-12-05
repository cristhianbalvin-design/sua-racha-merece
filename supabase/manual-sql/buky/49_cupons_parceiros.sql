-- Paso 49: cupones gratuitos de los parceiros (catálogo + descarga con código de vigencia corta). Reejecutable.
-- Aditivo: no toca buky_coupons ni los sorteos legados. Valores provisionales en app_settings.
BEGIN;

INSERT INTO public.app_settings (key, value, description) VALUES
  ('coupon_code_hours', '48', 'Horas de vigencia del código de un cupón descargado (provisional)'),
  ('coupon_monthly_default', '1', 'Máximo de descargas por usuario y mes de un cupón nuevo (provisional)')
ON CONFLICT (key) DO NOTHING;

-- Catálogo
CREATE TABLE IF NOT EXISTS public.buky_partner_coupons (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sponsor_id uuid NOT NULL REFERENCES public.buky_sponsors(id),
  title text NOT NULL CHECK (char_length(trim(title)) BETWEEN 3 AND 80),
  description text,
  benefit text,
  image_url text,
  kind text NOT NULL CHECK (kind IN ('physical', 'digital')),
  city_code integer REFERENCES public.br_cities(code),
  stock integer CHECK (stock IS NULL OR stock >= 0),
  monthly_limit smallint NOT NULL DEFAULT 1 CHECK (monthly_limit BETWEEN 1 AND 31),
  code_hours smallint CHECK (code_hours IS NULL OR code_hours BETWEEN 1 AND 720),
  valid_from date,
  valid_until date,
  redeem_instructions text,
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  -- físico: ciudad obligatoria · digital: todo Brasil (sin ciudad)
  CONSTRAINT buky_partner_coupons_scope CHECK ((kind = 'physical' AND city_code IS NOT NULL) OR (kind = 'digital' AND city_code IS NULL)),
  CONSTRAINT buky_partner_coupons_dates CHECK (valid_from IS NULL OR valid_until IS NULL OR valid_from <= valid_until)
);
CREATE INDEX IF NOT EXISTS buky_partner_coupons_active_idx ON public.buky_partner_coupons (active, kind, city_code);
CREATE INDEX IF NOT EXISTS buky_partner_coupons_sponsor_idx ON public.buky_partner_coupons (sponsor_id);

-- Descargas (cada una con su código y QR)
CREATE TABLE IF NOT EXISTS public.buky_coupon_downloads (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  coupon_id uuid NOT NULL REFERENCES public.buky_partner_coupons(id),
  user_id uuid NOT NULL REFERENCES public.users(id),
  code text NOT NULL,
  token text NOT NULL,
  downloaded_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  redeemed_at timestamptz,
  redeemed_by uuid REFERENCES public.users(id),
  redeemed_channel text CHECK (redeemed_channel IN ('qr', 'code', 'admin')),
  UNIQUE (code), UNIQUE (token),
  CONSTRAINT buky_coupon_downloads_window CHECK (expires_at > downloaded_at)
);
CREATE INDEX IF NOT EXISTS buky_coupon_downloads_user_idx ON public.buky_coupon_downloads (user_id, downloaded_at DESC);
CREATE INDEX IF NOT EXISTS buky_coupon_downloads_coupon_idx ON public.buky_coupon_downloads (coupon_id, downloaded_at);
-- Una copia activa por cupón y usuario: las vencidas o canjeadas no estorban, así que la regla se valida en la función.

ALTER TABLE public.buky_partner_coupons ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_coupon_downloads ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.buky_partner_coupons, public.buky_coupon_downloads FROM PUBLIC, anon, authenticated;

-- Código legible sin caracteres ambiguos: 3BUK-XXXX-XXXX
CREATE OR REPLACE FUNCTION public.buky_coupon_new_code()
RETURNS text LANGUAGE plpgsql VOLATILE SET search_path TO '' AS $$
DECLARE v_alpha constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; v_b bytea := extensions.gen_random_bytes(8); v_s text := ''; i integer;
BEGIN
  FOR i IN 0 .. 7 LOOP v_s := v_s || substr(v_alpha, (get_byte(v_b, i) % 32) + 1, 1); END LOOP;
  RETURN '3BUK-' || substr(v_s, 1, 4) || '-' || substr(v_s, 5, 4);
END $$;

-- Vigencia efectiva y disponibilidad (el stock se consume por descarga canjeada o aún vigente)
CREATE OR REPLACE FUNCTION public.buky_coupon_stock_left(p_coupon_id uuid)
RETURNS integer LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT CASE WHEN c.stock IS NULL THEN NULL
         ELSE greatest(c.stock - (SELECT count(*)::integer FROM public.buky_coupon_downloads d
                                  WHERE d.coupon_id = c.id AND (d.redeemed_at IS NOT NULL OR d.expires_at > now())), 0) END
  FROM public.buky_partner_coupons c WHERE c.id = p_coupon_id
$$;

CREATE OR REPLACE FUNCTION public.buky_coupon_json(c public.buky_partner_coupons, p_uid uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SET search_path TO '' AS $$
DECLARE v_month date := date_trunc('month', now() AT TIME ZONE public.buky_tz())::date; v_used integer; v_active public.buky_coupon_downloads;
  v_left integer := public.buky_coupon_stock_left(c.id);
BEGIN
  SELECT count(*) INTO v_used FROM public.buky_coupon_downloads d
  WHERE d.coupon_id = c.id AND d.user_id = p_uid AND (d.downloaded_at AT TIME ZONE public.buky_tz())::date >= v_month;
  SELECT * INTO v_active FROM public.buky_coupon_downloads d
  WHERE d.coupon_id = c.id AND d.user_id = p_uid AND d.redeemed_at IS NULL AND d.expires_at > now() ORDER BY d.downloaded_at DESC LIMIT 1;
  RETURN jsonb_build_object(
    'id', c.id, 'title', c.title, 'description', c.description, 'benefit', c.benefit, 'image_url', c.image_url, 'kind', c.kind,
    'city_code', c.city_code, 'valid_until', c.valid_until, 'redeem_instructions', c.redeem_instructions,
    'sponsor', (SELECT jsonb_build_object('id', s.id, 'name', s.name, 'logo_url', s.logo_url, 'instagram', s.instagram, 'website', s.website)
                FROM public.buky_sponsors s WHERE s.id = c.sponsor_id),
    'monthly_limit', c.monthly_limit, 'used_this_month', v_used, 'stock_left', v_left,
    'can_download', v_active.id IS NULL AND v_used < c.monthly_limit AND (v_left IS NULL OR v_left > 0),
    'active_download', CASE WHEN v_active.id IS NULL THEN NULL
        ELSE jsonb_build_object('id', v_active.id, 'code', v_active.code, 'token', v_active.token, 'expires_at', v_active.expires_at) END);
END $$;

-- Catálogo del atleta: físicos de su ciudad de registro, digitales de todo Brasil.
CREATE OR REPLACE FUNCTION public.buky_coupon_catalog(p_kind text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_uid uuid := auth.uid(); v_city integer; v_today date := (now() AT TIME ZONE public.buky_tz())::date;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
  IF p_kind IS NOT NULL AND p_kind NOT IN ('physical', 'digital') THEN RAISE EXCEPTION 'invalid_kind' USING ERRCODE = '22023'; END IF;
  SELECT city_code INTO v_city FROM public.users WHERE id = v_uid;
  RETURN coalesce((SELECT jsonb_agg(public.buky_coupon_json(c, v_uid) ORDER BY c.kind DESC, c.created_at DESC)
    FROM public.buky_partner_coupons c JOIN public.buky_sponsors s ON s.id = c.sponsor_id AND s.active
    WHERE c.active AND (p_kind IS NULL OR c.kind = p_kind)
      AND (c.kind = 'digital' OR c.city_code = v_city)
      AND (c.valid_from IS NULL OR c.valid_from <= v_today) AND (c.valid_until IS NULL OR c.valid_until >= v_today)), '[]'::jsonb);
END $$;

-- BAIXAR CUPOM: genera el código en el servidor. Idempotente mientras la copia siga vigente.
CREATE OR REPLACE FUNCTION public.buky_coupon_download(p_coupon_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_uid uuid := auth.uid(); c public.buky_partner_coupons; v_city integer; v_today date := (now() AT TIME ZONE public.buky_tz())::date;
  v_month date := date_trunc('month', now() AT TIME ZONE public.buky_tz())::date; v_hours integer; v_exp timestamptz;
  v_dl public.buky_coupon_downloads; v_code text; v_try integer := 0; v_used integer;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
  SELECT * INTO c FROM public.buky_partner_coupons WHERE id = p_coupon_id FOR UPDATE;   -- serializa stock por cupón
  IF NOT FOUND OR NOT c.active OR NOT EXISTS (SELECT 1 FROM public.buky_sponsors s WHERE s.id = c.sponsor_id AND s.active) THEN
    RAISE EXCEPTION 'coupon_not_found' USING ERRCODE = 'P0002'; END IF;
  IF (c.valid_from IS NOT NULL AND c.valid_from > v_today) OR (c.valid_until IS NOT NULL AND c.valid_until < v_today) THEN
    RAISE EXCEPTION 'coupon_unavailable' USING ERRCODE = 'P0001'; END IF;
  SELECT city_code INTO v_city FROM public.users WHERE id = v_uid;
  IF c.kind = 'physical' AND c.city_code IS DISTINCT FROM v_city THEN RAISE EXCEPTION 'coupon_other_city' USING ERRCODE = 'P0001'; END IF;
  -- No acumulativo: si ya tiene una copia vigente se devuelve la misma
  SELECT * INTO v_dl FROM public.buky_coupon_downloads
  WHERE coupon_id = c.id AND user_id = v_uid AND redeemed_at IS NULL AND expires_at > now() ORDER BY downloaded_at DESC LIMIT 1;
  IF FOUND THEN
    RETURN jsonb_build_object('duplicate', true, 'download', jsonb_build_object('id', v_dl.id, 'code', v_dl.code, 'token', v_dl.token, 'expires_at', v_dl.expires_at));
  END IF;
  SELECT count(*) INTO v_used FROM public.buky_coupon_downloads
  WHERE coupon_id = c.id AND user_id = v_uid AND (downloaded_at AT TIME ZONE public.buky_tz())::date >= v_month;
  IF v_used >= c.monthly_limit THEN RAISE EXCEPTION 'monthly_limit_reached' USING ERRCODE = 'P0001'; END IF;
  IF public.buky_coupon_stock_left(c.id) IS NOT NULL AND public.buky_coupon_stock_left(c.id) <= 0 THEN
    RAISE EXCEPTION 'out_of_stock' USING ERRCODE = 'P0001'; END IF;
  v_hours := coalesce(c.code_hours, public.buky_setting_num('coupon_code_hours', 48)::integer);
  v_exp := now() + make_interval(hours => v_hours);
  IF c.valid_until IS NOT NULL THEN   -- no dura más que el propio cupón (fin del día valid_until, hora de São Paulo)
    v_exp := least(v_exp, ((c.valid_until + 1)::timestamp AT TIME ZONE public.buky_tz()));
  END IF;
  LOOP
    v_code := public.buky_coupon_new_code(); v_try := v_try + 1;
    BEGIN
      INSERT INTO public.buky_coupon_downloads (coupon_id, user_id, code, token, expires_at)
      VALUES (c.id, v_uid, v_code, encode(extensions.gen_random_bytes(24), 'hex'), v_exp) RETURNING * INTO v_dl;
      EXIT;
    EXCEPTION WHEN unique_violation THEN
      IF v_try >= 8 THEN RAISE EXCEPTION 'code_generation_failed' USING ERRCODE = 'P0001'; END IF;
    END;
  END LOOP;
  RETURN jsonb_build_object('duplicate', false, 'download', jsonb_build_object('id', v_dl.id, 'code', v_dl.code, 'token', v_dl.token, 'expires_at', v_dl.expires_at));
END $$;

-- Mis cupones descargados (vigentes primero)
CREATE OR REPLACE FUNCTION public.buky_my_coupon_downloads()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object(
      'id', d.id, 'code', d.code, 'token', d.token, 'downloaded_at', d.downloaded_at, 'expires_at', d.expires_at, 'redeemed_at', d.redeemed_at,
      'status', CASE WHEN d.redeemed_at IS NOT NULL THEN 'redeemed' WHEN d.expires_at <= now() THEN 'expired' ELSE 'active' END,
      'coupon', jsonb_build_object('id', c.id, 'title', c.title, 'benefit', c.benefit, 'kind', c.kind, 'image_url', c.image_url,
                 'redeem_instructions', c.redeem_instructions, 'sponsor_name', s.name, 'sponsor_logo', s.logo_url))
    ORDER BY (d.redeemed_at IS NULL AND d.expires_at > now()) DESC, d.downloaded_at DESC)
    FROM (SELECT * FROM public.buky_coupon_downloads WHERE user_id = v_uid ORDER BY downloaded_at DESC LIMIT 50) d
    JOIN public.buky_partner_coupons c ON c.id = d.coupon_id JOIN public.buky_sponsors s ON s.id = c.sponsor_id), '[]'::jsonb);
END $$;

-- Portal del proveedor: busca por código escrito o por token del QR (también acepta la URL del QR)
CREATE OR REPLACE FUNCTION public.buky_partner_coupon_lookup(p_value text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v text := regexp_replace(upper(trim(coalesce(p_value, ''))), '^HTTPS://WWW\.3BUK\.COM/PATROCINADOR/VALIDAR/', ''); v_tok text := regexp_replace(trim(coalesce(p_value, '')), '^https://www\.3buk\.com/patrocinador/validar/', ''); r record;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
  SELECT d.*, c.title, c.benefit, c.kind, u.name AS uname INTO r
  FROM public.buky_coupon_downloads d
  JOIN public.buky_partner_coupons c ON c.id = d.coupon_id
  JOIN public.users u ON u.id = d.user_id
  WHERE (d.code = v OR d.token = v_tok)
    AND (public.is_admin() OR EXISTS (SELECT 1 FROM public.buky_sponsor_members m JOIN public.buky_sponsors s ON s.id = m.sponsor_id AND s.active
                                      WHERE m.sponsor_id = c.sponsor_id AND m.user_id = auth.uid() AND m.revoked_at IS NULL))
  ORDER BY d.downloaded_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN jsonb_build_object('status', 'not_found'); END IF;
  RETURN jsonb_build_object('status', CASE WHEN r.redeemed_at IS NOT NULL THEN 'redeemed' WHEN r.expires_at <= now() THEN 'expired' ELSE 'valid' END,
    'download_id', r.id, 'prize', jsonb_build_object('title', r.title, 'benefit', r.benefit, 'kind', r.kind),
    'athlete_short_name', public.buky_short_name(r.uname), 'expires_at', r.expires_at, 'redeemed_at', r.redeemed_at);
END $$;

CREATE OR REPLACE FUNCTION public.buky_partner_coupon_redeem(p_download_id uuid, p_channel text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE d public.buky_coupon_downloads; v_sponsor uuid; t timestamptz := now();
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
  IF p_channel IS NULL OR p_channel NOT IN ('qr', 'code', 'admin') OR (p_channel = 'admin' AND NOT public.is_admin()) THEN
    RAISE EXCEPTION 'not_member' USING ERRCODE = 'P0001'; END IF;
  SELECT * INTO d FROM public.buky_coupon_downloads WHERE id = p_download_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found' USING ERRCODE = 'P0001'; END IF;
  SELECT sponsor_id INTO v_sponsor FROM public.buky_partner_coupons WHERE id = d.coupon_id;
  IF NOT public.is_admin() AND NOT EXISTS (SELECT 1 FROM public.buky_sponsor_members m JOIN public.buky_sponsors s ON s.id = m.sponsor_id AND s.active
                                           WHERE m.sponsor_id = v_sponsor AND m.user_id = auth.uid() AND m.revoked_at IS NULL) THEN
    RAISE EXCEPTION 'not_member' USING ERRCODE = 'P0001'; END IF;
  IF d.redeemed_at IS NOT NULL THEN RAISE EXCEPTION 'already_redeemed' USING ERRCODE = 'P0001'; END IF;
  IF t > d.expires_at THEN RAISE EXCEPTION 'expired' USING ERRCODE = 'P0001'; END IF;
  UPDATE public.buky_coupon_downloads SET redeemed_at = t, redeemed_by = auth.uid(), redeemed_channel = p_channel WHERE id = d.id;
  RETURN jsonb_build_object('download_id', d.id, 'redeemed_at', t);
END $$;

-- Admin: catálogo
CREATE OR REPLACE FUNCTION public.admin_buky_partner_coupons()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  RETURN coalesce((SELECT jsonb_agg(to_jsonb(c) || jsonb_build_object('sponsor_name', s.name, 'stock_left', public.buky_coupon_stock_left(c.id),
      'downloads', (SELECT count(*) FROM public.buky_coupon_downloads d WHERE d.coupon_id = c.id),
      'redeemed', (SELECT count(*) FROM public.buky_coupon_downloads d WHERE d.coupon_id = c.id AND d.redeemed_at IS NOT NULL))
    ORDER BY c.created_at DESC)
    FROM public.buky_partner_coupons c JOIN public.buky_sponsors s ON s.id = c.sponsor_id), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.admin_buky_partner_coupon_save(
  p_id uuid, p_sponsor_id uuid, p_title text, p_description text, p_benefit text, p_image_url text, p_kind text, p_city_code integer,
  p_stock integer, p_monthly_limit integer, p_code_hours integer, p_valid_from date, p_valid_until date, p_redeem_instructions text, p_active boolean)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_id uuid;
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  IF p_kind NOT IN ('physical', 'digital') THEN RAISE EXCEPTION 'invalid_kind' USING ERRCODE = '22023'; END IF;
  IF p_kind = 'digital' THEN p_city_code := NULL; END IF;
  IF p_id IS NULL THEN
    INSERT INTO public.buky_partner_coupons (sponsor_id, title, description, benefit, image_url, kind, city_code, stock, monthly_limit, code_hours,
                                             valid_from, valid_until, redeem_instructions, active)
    VALUES (p_sponsor_id, trim(p_title), p_description, p_benefit, p_image_url, p_kind, p_city_code, p_stock,
            coalesce(p_monthly_limit, public.buky_setting_num('coupon_monthly_default', 1)::integer), p_code_hours, p_valid_from, p_valid_until,
            p_redeem_instructions, coalesce(p_active, true)) RETURNING id INTO v_id;
  ELSE
    UPDATE public.buky_partner_coupons SET sponsor_id = p_sponsor_id, title = trim(p_title), description = p_description, benefit = p_benefit,
      image_url = p_image_url, kind = p_kind, city_code = p_city_code, stock = p_stock,
      monthly_limit = coalesce(p_monthly_limit, monthly_limit), code_hours = p_code_hours, valid_from = p_valid_from, valid_until = p_valid_until,
      redeem_instructions = p_redeem_instructions, active = coalesce(p_active, active)
    WHERE id = p_id RETURNING id INTO v_id;
    IF v_id IS NULL THEN RAISE EXCEPTION 'coupon_not_found' USING ERRCODE = 'P0002'; END IF;
  END IF;
  RETURN v_id;
END $$;

-- Permisos
REVOKE ALL ON FUNCTION public.buky_coupon_new_code(), public.buky_coupon_stock_left(uuid), public.buky_coupon_json(public.buky_partner_coupons, uuid)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.buky_coupon_catalog(text), public.buky_coupon_download(uuid), public.buky_my_coupon_downloads(),
  public.buky_partner_coupon_lookup(text), public.buky_partner_coupon_redeem(uuid, text), public.admin_buky_partner_coupons(),
  public.admin_buky_partner_coupon_save(uuid, uuid, text, text, text, text, text, integer, integer, integer, integer, date, date, text, boolean)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_coupon_catalog(text), public.buky_coupon_download(uuid), public.buky_my_coupon_downloads(),
  public.buky_partner_coupon_lookup(text), public.buky_partner_coupon_redeem(uuid, text), public.admin_buky_partner_coupons(),
  public.admin_buky_partner_coupon_save(uuid, uuid, text, text, text, text, text, integer, integer, integer, integer, date, date, text, boolean)
  TO authenticated, service_role;
-- buky_coupon_json y stock_left se llaman desde funciones SECURITY DEFINER (corren como su dueño)
COMMIT;
