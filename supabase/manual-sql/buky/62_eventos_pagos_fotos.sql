-- Paso 62 - Eventos: configuracion, pagos a organizadores y ganancias por fotos
BEGIN;

INSERT INTO public.notification_types (kind, label, description, audience, in_app_enabled, email_enabled, push_enabled, legacy, implemented) VALUES
  ('event_payout_paid', 'Pagamento enviado', 'O pagamento foi enviado por Pix.', 'athlete', true, false, true, false, true)
ON CONFLICT (kind) DO NOTHING;

CREATE OR REPLACE FUNCTION public.buky_admin_get_event_settings()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  RETURN pg_catalog.jsonb_build_object(
    'event_split_creator_bps', coalesce((SELECT s.value::text::integer FROM public.app_settings s WHERE s.key = 'event_split_creator_bps'), 7000),
    'event_photo_split_creator_bps', coalesce((SELECT s.value::text::integer FROM public.app_settings s WHERE s.key = 'event_photo_split_creator_bps'), 8000),
    'event_payout_days', coalesce((SELECT s.value::text::integer FROM public.app_settings s WHERE s.key = 'event_payout_days'), 7),
    'photo_price_cents', coalesce((SELECT s.value::text::integer FROM public.app_settings s WHERE s.key = 'photo_price_cents'), 1000)
  );
END $$;

-- El reparto de eventos ya aprobados no cambia: se guarda al aprobar.
CREATE OR REPLACE FUNCTION public.buky_admin_set_event_settings(
  p_event_split_bps integer DEFAULT NULL, p_photo_split_bps integer DEFAULT NULL,
  p_payout_days integer DEFAULT NULL, p_photo_price_cents integer DEFAULT NULL
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF (p_event_split_bps IS NOT NULL AND p_event_split_bps NOT BETWEEN 0 AND 10000)
    OR (p_photo_split_bps IS NOT NULL AND p_photo_split_bps NOT BETWEEN 0 AND 10000) THEN
    RAISE EXCEPTION 'invalid_split';
  END IF;
  IF p_payout_days IS NOT NULL AND p_payout_days NOT BETWEEN 0 AND 60 THEN RAISE EXCEPTION 'invalid_days'; END IF;
  IF p_photo_price_cents IS NOT NULL AND p_photo_price_cents NOT BETWEEN 0 AND 1000000 THEN RAISE EXCEPTION 'invalid_price'; END IF;
  INSERT INTO public.app_settings (key, value, updated_at)
  SELECT v.key, pg_catalog.to_jsonb(v.value), pg_catalog.now()
  FROM (VALUES ('event_split_creator_bps', p_event_split_bps),
    ('event_photo_split_creator_bps', p_photo_split_bps), ('event_payout_days', p_payout_days),
    ('photo_price_cents', p_photo_price_cents)) AS v(key, value)
  WHERE v.value IS NOT NULL
  ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, updated_at = EXCLUDED.updated_at;
  RETURN public.buky_admin_get_event_settings();
END $$;

CREATE OR REPLACE FUNCTION public.buky_creator_me()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  RETURN (SELECT pg_catalog.jsonb_build_object('kind', c.kind, 'display_name', c.display_name,
    'pix_key', c.pix_key, 'active', c.active)
  FROM public.buky_event_creators c WHERE c.user_id = auth.uid());
END $$;

CREATE OR REPLACE FUNCTION public.buky_creator_update_payment(p_display_name text DEFAULT NULL, p_pix_key text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_creator public.buky_event_creators%ROWTYPE;
BEGIN
  SELECT * INTO v_creator FROM public.buky_event_creators c
  WHERE c.user_id = auth.uid() AND c.active FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_creator'; END IF;
  IF p_display_name IS NOT NULL AND pg_catalog.char_length(pg_catalog.btrim(p_display_name)) NOT BETWEEN 2 AND 80 THEN
    RAISE EXCEPTION 'invalid_name';
  END IF;
  IF p_pix_key IS NOT NULL AND pg_catalog.btrim(p_pix_key) <> ''
    AND pg_catalog.char_length(pg_catalog.btrim(p_pix_key)) NOT BETWEEN 3 AND 140 THEN
    RAISE EXCEPTION 'invalid_pix';
  END IF;
  UPDATE public.buky_event_creators SET
    display_name = CASE WHEN p_display_name IS NULL THEN display_name ELSE pg_catalog.btrim(p_display_name) END,
    pix_key = CASE WHEN p_pix_key IS NULL THEN pix_key ELSE nullif(pg_catalog.btrim(p_pix_key), '') END,
    updated_at = pg_catalog.now()
  WHERE user_id = auth.uid() RETURNING * INTO v_creator;
  RETURN pg_catalog.jsonb_build_object('kind', v_creator.kind, 'display_name', v_creator.display_name, 'pix_key', v_creator.pix_key);
END $$;

CREATE OR REPLACE FUNCTION public.buky_admin_list_payouts(p_status text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  RETURN (SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'id', p.id, 'event_id', p.event_id, 'event_title', e.title, 'closed_at', e.closed_at,
    'close_is_test', e.close_is_test, 'creator_id', p.creator_id, 'creator_name', c.display_name,
    'creator_kind', c.kind, 'pix_key', c.pix_key, 'gross_cents', p.gross_cents,
    'creator_share_bps', p.creator_share_bps, 'creator_cents', p.creator_cents,
    'platform_cents', p.platform_cents, 'due_at', p.due_at, 'status', p.status,
    'paid_at', p.paid_at, 'pix_reference', p.pix_reference,
    'overdue', (p.status = 'pending' AND p.due_at <= pg_catalog.now())
  ) ORDER BY (p.status = 'pending' AND p.due_at <= pg_catalog.now()) DESC, p.due_at ASC, p.paid_at DESC, p.id), '[]'::jsonb)
  FROM public.buky_event_payouts p JOIN public.buky_events e ON e.id = p.event_id
  JOIN public.buky_event_creators c ON c.user_id = p.creator_id
  WHERE p_status IS NULL OR p.status = p_status);
END $$;

CREATE OR REPLACE FUNCTION public.buky_admin_mark_payout_paid(p_payout uuid, p_pix_reference text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_payout public.buky_event_payouts%ROWTYPE;
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  SELECT * INTO v_payout FROM public.buky_event_payouts p WHERE p.id = p_payout FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_payout.status = 'paid' THEN RAISE EXCEPTION 'already_paid'; END IF;
  UPDATE public.buky_event_payouts SET status = 'paid', paid_at = pg_catalog.now(), paid_by = auth.uid(),
    pix_reference = nullif(pg_catalog.btrim(p_pix_reference), '')
  WHERE id = p_payout RETURNING * INTO v_payout;
  PERFORM public.notify_event(v_payout.creator_id, 'event_payout_paid', 'payout:' || v_payout.id::text,
    'Pagamento enviado', 'Enviamos o pagamento do seu evento por Pix.');
  RETURN pg_catalog.jsonb_build_object('id', v_payout.id, 'status', v_payout.status, 'paid_at', v_payout.paid_at);
END $$;

CREATE OR REPLACE FUNCTION public.buky_my_payouts()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.buky_event_creators c WHERE c.user_id = auth.uid() AND c.active) THEN
    RAISE EXCEPTION 'not_creator';
  END IF;
  RETURN (SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'event_title', e.title, 'event_id', p.event_id, 'gross_cents', p.gross_cents,
    'creator_share_bps', p.creator_share_bps, 'creator_cents', p.creator_cents,
    'due_at', p.due_at, 'status', p.status, 'paid_at', p.paid_at
  ) ORDER BY p.due_at DESC, p.id), '[]'::jsonb)
  FROM public.buky_event_payouts p JOIN public.buky_events e ON e.id = p.event_id
  WHERE p.creator_id = auth.uid());
END $$;

CREATE TABLE IF NOT EXISTS public.buky_photo_earnings (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  download_id bigint NOT NULL UNIQUE REFERENCES public.photo_downloads(id) ON DELETE RESTRICT,
  photographer_id uuid NOT NULL,
  event_photo_id uuid NOT NULL,
  gross_cents integer NOT NULL CHECK (gross_cents > 0),
  creator_share_bps integer NOT NULL CHECK (creator_share_bps BETWEEN 0 AND 10000),
  creator_cents integer NOT NULL CHECK (creator_cents >= 0),
  platform_cents integer NOT NULL CHECK (platform_cents >= 0),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'paid')),
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  paid_at timestamptz,
  paid_by uuid,
  pix_reference text,
  CHECK (creator_cents + platform_cents = gross_cents)
);
CREATE INDEX IF NOT EXISTS buky_photo_earnings_photographer_status_idx
  ON public.buky_photo_earnings (photographer_id, status);

ALTER TABLE public.buky_photo_earnings ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS buky_photo_earnings_select ON public.buky_photo_earnings;
CREATE POLICY buky_photo_earnings_select ON public.buky_photo_earnings FOR SELECT TO authenticated
  USING ((SELECT public.is_admin()) OR EXISTS (SELECT 1 FROM public.photographers p
    WHERE p.id = photographer_id AND p.auth_user_id = (SELECT auth.uid())));
REVOKE ALL ON public.buky_photo_earnings FROM PUBLIC, anon;
REVOKE INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES, TRIGGER ON public.buky_photo_earnings FROM authenticated;
GRANT SELECT ON public.buky_photo_earnings TO authenticated;
GRANT ALL ON public.buky_photo_earnings TO service_role;

-- Solo cuenta descargas pagadas desde la aplicacion de este paso.
CREATE OR REPLACE FUNCTION public.buky_photo_download_earning()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_photographer uuid;
  v_share integer;
  v_creator_cents integer;
BEGIN
  BEGIN
    SELECT p.photographer_id INTO v_photographer FROM public.event_photos p WHERE p.id = NEW.event_photo_id;
    IF v_photographer IS NOT NULL THEN
      SELECT coalesce((SELECT s.value::text::integer FROM public.app_settings s
        WHERE s.key = 'event_photo_split_creator_bps'), 8000) INTO v_share;
      v_creator_cents := pg_catalog.floor(NEW.amount_cents::numeric * v_share / 10000)::integer;
      INSERT INTO public.buky_photo_earnings (download_id, photographer_id, event_photo_id, gross_cents,
        creator_share_bps, creator_cents, platform_cents)
      VALUES (NEW.id, v_photographer, NEW.event_photo_id, NEW.amount_cents,
        v_share, v_creator_cents, NEW.amount_cents - v_creator_cents)
      ON CONFLICT (download_id) DO NOTHING;
    END IF;
  EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'buky_photo_download_earning: %', SQLERRM;
  END;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS buky_photo_download_earning ON public.photo_downloads;
CREATE TRIGGER buky_photo_download_earning AFTER INSERT ON public.photo_downloads
  FOR EACH ROW WHEN (NEW.charge = 'paid' AND NEW.amount_cents > 0)
  EXECUTE FUNCTION public.buky_photo_download_earning();
REVOKE ALL ON FUNCTION public.buky_photo_download_earning() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.buky_admin_photo_earnings()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  RETURN (SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'photographer_id', t.photographer_id, 'name', t.name, 'email', t.email, 'pix_key', t.pix_key,
    'pending_cents', t.pending_cents, 'pending_count', t.pending_count,
    'paid_cents', t.paid_cents, 'last_earning_at', t.last_earning_at
  ) ORDER BY t.pending_cents DESC, t.photographer_id), '[]'::jsonb)
  FROM (SELECT e.photographer_id, p.name, p.email, c.pix_key,
    coalesce(pg_catalog.sum(e.creator_cents) FILTER (WHERE e.status = 'pending'), 0) AS pending_cents,
    pg_catalog.count(*) FILTER (WHERE e.status = 'pending') AS pending_count,
    coalesce(pg_catalog.sum(e.creator_cents) FILTER (WHERE e.status = 'paid'), 0) AS paid_cents,
    pg_catalog.max(e.created_at) AS last_earning_at
    FROM public.buky_photo_earnings e JOIN public.photographers p ON p.id = e.photographer_id
    LEFT JOIN public.buky_event_creators c ON c.user_id = p.auth_user_id
    GROUP BY e.photographer_id, p.name, p.email, c.pix_key) t);
END $$;

CREATE OR REPLACE FUNCTION public.buky_admin_mark_photo_earnings_paid(p_photographer uuid, p_pix_reference text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_count bigint;
  v_cents bigint;
  v_user uuid;
  v_now timestamptz := pg_catalog.now();
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  WITH updated AS (
    UPDATE public.buky_photo_earnings SET status = 'paid', paid_at = v_now, paid_by = auth.uid(),
      pix_reference = nullif(pg_catalog.btrim(p_pix_reference), '')
    WHERE photographer_id = p_photographer AND status = 'pending'
    RETURNING creator_cents
  ) SELECT pg_catalog.count(*), coalesce(pg_catalog.sum(creator_cents), 0) INTO v_count, v_cents FROM updated;
  IF v_count = 0 THEN RAISE EXCEPTION 'nothing_pending'; END IF;
  SELECT p.auth_user_id INTO v_user FROM public.photographers p WHERE p.id = p_photographer;
  IF v_user IS NOT NULL THEN
    PERFORM public.notify_event(v_user, 'event_payout_paid',
      'photos:' || p_photographer::text || ':' || pg_catalog.to_char(v_now, 'YYYYMMDDHH24MISS'),
      'Pagamento enviado', 'Enviamos o pagamento das suas fotos por Pix.');
  END IF;
  RETURN pg_catalog.jsonb_build_object('count', v_count, 'cents', v_cents);
END $$;

CREATE OR REPLACE FUNCTION public.buky_my_photo_earnings()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.photographers p WHERE p.auth_user_id = auth.uid()) THEN
    RAISE EXCEPTION 'not_photographer';
  END IF;
  RETURN pg_catalog.jsonb_build_object(
    'pending_cents', (SELECT coalesce(pg_catalog.sum(e.creator_cents), 0) FROM public.buky_photo_earnings e
      WHERE e.status = 'pending' AND EXISTS (SELECT 1 FROM public.photographers p WHERE p.id = e.photographer_id AND p.auth_user_id = auth.uid())),
    'paid_cents', (SELECT coalesce(pg_catalog.sum(e.creator_cents), 0) FROM public.buky_photo_earnings e
      WHERE e.status = 'paid' AND EXISTS (SELECT 1 FROM public.photographers p WHERE p.id = e.photographer_id AND p.auth_user_id = auth.uid())),
    'items', (SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
      'event_photo_id', t.event_photo_id, 'gross_cents', t.gross_cents, 'creator_cents', t.creator_cents,
      'status', t.status, 'created_at', t.created_at) ORDER BY t.created_at DESC, t.id DESC), '[]'::jsonb)
      FROM (SELECT e.id, e.event_photo_id, e.gross_cents, e.creator_cents, e.status, e.created_at
        FROM public.buky_photo_earnings e WHERE EXISTS (SELECT 1 FROM public.photographers p
          WHERE p.id = e.photographer_id AND p.auth_user_id = auth.uid())
        ORDER BY e.created_at DESC, e.id DESC LIMIT 100) t)
  );
END $$;

REVOKE ALL ON FUNCTION public.buky_admin_get_event_settings(),
  public.buky_admin_set_event_settings(integer, integer, integer, integer), public.buky_creator_me(),
  public.buky_creator_update_payment(text, text), public.buky_admin_list_payouts(text),
  public.buky_admin_mark_payout_paid(uuid, text), public.buky_my_payouts(),
  public.buky_admin_photo_earnings(), public.buky_admin_mark_photo_earnings_paid(uuid, text),
  public.buky_my_photo_earnings() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_admin_get_event_settings(),
  public.buky_admin_set_event_settings(integer, integer, integer, integer), public.buky_creator_me(),
  public.buky_creator_update_payment(text, text), public.buky_admin_list_payouts(text),
  public.buky_admin_mark_payout_paid(uuid, text), public.buky_my_payouts(),
  public.buky_admin_photo_earnings(), public.buky_admin_mark_photo_earnings_paid(uuid, text),
  public.buky_my_photo_earnings() TO authenticated, service_role;

COMMIT;
