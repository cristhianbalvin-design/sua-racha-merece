-- Paso 60 - Eventos: RPC de creador, aprobacion admin y listado publico
BEGIN;

CREATE OR REPLACE FUNCTION public.buky_creator_save_event(
  p_event uuid, p_title text, p_description text, p_location text, p_city_code text,
  p_starts_at timestamptz, p_ends_at timestamptz, p_notice_closes_at timestamptz,
  p_price_cents integer, p_people_requested integer, p_min_participants integer
)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_event public.buky_events%ROWTYPE;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.buky_event_creators c WHERE c.user_id = auth.uid() AND c.active) THEN
    RAISE EXCEPTION 'not_creator';
  END IF;
  IF p_event IS NOT NULL THEN
    SELECT * INTO v_event FROM public.buky_events e
    WHERE e.id = p_event AND e.creator_id = auth.uid() FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
    IF v_event.status NOT IN ('draft', 'rejected') THEN RAISE EXCEPTION 'event_locked'; END IF;
  END IF;
  IF p_title IS NULL OR pg_catalog.char_length(pg_catalog.btrim(p_title)) NOT BETWEEN 3 AND 120 THEN
    RAISE EXCEPTION 'invalid_title';
  END IF;
  IF p_starts_at IS NULL OR p_ends_at IS NULL OR p_ends_at <= p_starts_at THEN
    RAISE EXCEPTION 'invalid_dates';
  END IF;
  IF p_notice_closes_at IS NULL OR p_notice_closes_at > p_starts_at THEN
    RAISE EXCEPTION 'invalid_notice';
  END IF;
  IF p_price_cents IS NULL OR p_price_cents NOT BETWEEN 0 AND 10000000 THEN
    RAISE EXCEPTION 'invalid_price';
  END IF;
  IF p_people_requested IS NULL OR p_people_requested < 1 THEN RAISE EXCEPTION 'invalid_people'; END IF;
  IF p_min_participants IS NULL OR p_min_participants < 1 OR p_min_participants > p_people_requested THEN
    RAISE EXCEPTION 'invalid_min';
  END IF;

  IF p_event IS NULL THEN
    INSERT INTO public.buky_events (creator_id, title, description, location, city_code, starts_at,
      ends_at, notice_closes_at, price_cents, people_requested, min_participants, status)
    VALUES (auth.uid(), pg_catalog.btrim(p_title), p_description, p_location, p_city_code::integer,
      p_starts_at, p_ends_at, p_notice_closes_at, p_price_cents, p_people_requested, p_min_participants, 'draft')
    RETURNING * INTO v_event;
  ELSE
    UPDATE public.buky_events SET title = pg_catalog.btrim(p_title), description = p_description,
      location = p_location, city_code = p_city_code::integer, starts_at = p_starts_at,
      ends_at = p_ends_at, notice_closes_at = p_notice_closes_at, price_cents = p_price_cents,
      people_requested = p_people_requested, min_participants = p_min_participants,
      status = 'draft', reject_reason = NULL, updated_at = pg_catalog.now()
    WHERE id = p_event RETURNING * INTO v_event;
  END IF;
  RETURN pg_catalog.jsonb_build_object('id', v_event.id, 'status', v_event.status);
END $$;

CREATE OR REPLACE FUNCTION public.buky_creator_submit_event(p_event uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_event public.buky_events%ROWTYPE;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.buky_event_creators c WHERE c.user_id = auth.uid() AND c.active) THEN
    RAISE EXCEPTION 'not_creator';
  END IF;
  SELECT * INTO v_event FROM public.buky_events e
  WHERE e.id = p_event AND e.creator_id = auth.uid() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_event.status <> 'draft' THEN RAISE EXCEPTION 'invalid_status'; END IF;
  IF v_event.starts_at <= pg_catalog.now() OR v_event.notice_closes_at <= pg_catalog.now() THEN
    RAISE EXCEPTION 'event_in_past';
  END IF;
  UPDATE public.buky_events SET status = 'pending', updated_at = pg_catalog.now()
  WHERE id = p_event RETURNING * INTO v_event;
  RETURN pg_catalog.jsonb_build_object('id', v_event.id, 'status', v_event.status);
END $$;

CREATE OR REPLACE FUNCTION public.buky_creator_cancel_event(p_event uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_event public.buky_events%ROWTYPE;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.buky_event_creators c WHERE c.user_id = auth.uid() AND c.active) THEN
    RAISE EXCEPTION 'not_creator';
  END IF;
  SELECT * INTO v_event FROM public.buky_events e
  WHERE e.id = p_event AND e.creator_id = auth.uid() FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_event.status NOT IN ('draft', 'pending', 'rejected') THEN RAISE EXCEPTION 'invalid_status'; END IF;
  UPDATE public.buky_events SET status = 'cancelled', updated_at = pg_catalog.now()
  WHERE id = p_event RETURNING * INTO v_event;
  RETURN pg_catalog.jsonb_build_object('id', v_event.id, 'status', v_event.status);
END $$;

CREATE OR REPLACE FUNCTION public.buky_my_creator_events()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.buky_event_creators c WHERE c.user_id = auth.uid() AND c.active) THEN
    RAISE EXCEPTION 'not_creator';
  END IF;
  RETURN (SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'id', e.id, 'title', e.title, 'description', e.description, 'location', e.location,
    'city_code', e.city_code, 'starts_at', e.starts_at, 'ends_at', e.ends_at,
    'notice_closes_at', e.notice_closes_at, 'price_cents', e.price_cents,
    'people_requested', e.people_requested, 'min_participants', e.min_participants,
    'status', e.status, 'reject_reason', e.reject_reason, 'creator_share_bps', e.creator_share_bps,
    'created_at', e.created_at, 'updated_at', e.updated_at,
    'participants', (SELECT pg_catalog.count(*) FROM public.buky_event_participants p
      WHERE p.event_id = e.id AND p.status IN ('reserved', 'charged'))
  ) ORDER BY e.starts_at DESC, e.id), '[]'::jsonb)
  FROM public.buky_events e WHERE e.creator_id = auth.uid());
END $$;

CREATE OR REPLACE FUNCTION public.buky_admin_list_events(p_status text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  RETURN (SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'id', e.id, 'creator_id', e.creator_id, 'title', e.title, 'description', e.description,
    'location', e.location, 'city_code', e.city_code, 'starts_at', e.starts_at, 'ends_at', e.ends_at,
    'notice_closes_at', e.notice_closes_at, 'price_cents', e.price_cents,
    'people_requested', e.people_requested, 'min_participants', e.min_participants,
    'status', e.status, 'creator_share_bps', e.creator_share_bps, 'approved_by', e.approved_by,
    'approved_at', e.approved_at, 'reject_reason', e.reject_reason, 'closed_at', e.closed_at,
    'closed_by', e.closed_by, 'close_is_test', e.close_is_test, 'created_at', e.created_at,
    'updated_at', e.updated_at, 'creator_name', c.display_name, 'creator_kind', c.kind,
    'participants', (SELECT pg_catalog.count(*) FROM public.buky_event_participants p
      WHERE p.event_id = e.id AND p.status IN ('reserved', 'charged'))
  ) ORDER BY (e.status = 'pending') DESC, e.starts_at, e.id), '[]'::jsonb)
  FROM public.buky_events e JOIN public.buky_event_creators c ON c.user_id = e.creator_id
  WHERE p_status IS NULL OR e.status = p_status);
END $$;

CREATE OR REPLACE FUNCTION public.buky_admin_review_event(p_event uuid, p_approve boolean, p_reason text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_event public.buky_events%ROWTYPE;
  v_share integer;
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  SELECT * INTO v_event FROM public.buky_events e WHERE e.id = p_event FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_event.status <> 'pending' THEN RAISE EXCEPTION 'invalid_status'; END IF;
  IF p_approve IS NULL THEN RAISE EXCEPTION 'invalid_approval'; END IF;
  IF p_approve THEN
    IF v_event.starts_at <= pg_catalog.now() OR v_event.notice_closes_at <= pg_catalog.now() THEN
      RAISE EXCEPTION 'event_in_past';
    END IF;
    SELECT coalesce((SELECT s.value::text::integer FROM public.app_settings s
      WHERE s.key = 'event_split_creator_bps'), 7000) INTO v_share;
    UPDATE public.buky_events SET status = 'published', approved_by = auth.uid(),
      approved_at = pg_catalog.now(), creator_share_bps = v_share, reject_reason = NULL,
      updated_at = pg_catalog.now() WHERE id = p_event RETURNING * INTO v_event;
  ELSE
    IF p_reason IS NULL OR pg_catalog.btrim(p_reason) = '' THEN RAISE EXCEPTION 'reason_required'; END IF;
    UPDATE public.buky_events SET status = 'rejected', reject_reason = pg_catalog.btrim(p_reason),
      updated_at = pg_catalog.now() WHERE id = p_event RETURNING * INTO v_event;
  END IF;
  RETURN pg_catalog.jsonb_build_object('id', v_event.id, 'status', v_event.status);
END $$;

CREATE OR REPLACE FUNCTION public.buky_list_published_events(p_city_code text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'forbidden'; END IF;
  RETURN (SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'id', e.id, 'title', e.title, 'description', e.description, 'location', e.location,
    'city_code', e.city_code, 'starts_at', e.starts_at, 'ends_at', e.ends_at,
    'notice_closes_at', e.notice_closes_at, 'price_cents', e.price_cents,
    'people_requested', e.people_requested, 'min_participants', e.min_participants,
    'creator_name', c.display_name, 'creator_kind', c.kind, 'participants', counts.participants,
    'spots_left', greatest(e.people_requested::bigint - counts.participants, 0),
    'i_joined', counts.i_joined
  ) ORDER BY e.starts_at, e.id), '[]'::jsonb)
  FROM public.buky_events e JOIN public.buky_event_creators c ON c.user_id = e.creator_id
  CROSS JOIN LATERAL (SELECT pg_catalog.count(*) AS participants,
    coalesce(pg_catalog.bool_or(p.user_id = auth.uid()), false) AS i_joined
    FROM public.buky_event_participants p
    WHERE p.event_id = e.id AND p.status IN ('reserved', 'charged')) counts
  WHERE e.status = 'published' AND e.starts_at > pg_catalog.now()
    AND e.notice_closes_at > pg_catalog.now()
    AND (p_city_code IS NULL OR e.city_code = p_city_code::integer));
END $$;

REVOKE ALL ON FUNCTION public.buky_creator_save_event(uuid, text, text, text, text, timestamptz, timestamptz, timestamptz, integer, integer, integer),
  public.buky_creator_submit_event(uuid), public.buky_creator_cancel_event(uuid),
  public.buky_my_creator_events(), public.buky_admin_list_events(text),
  public.buky_admin_review_event(uuid, boolean, text), public.buky_list_published_events(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_creator_save_event(uuid, text, text, text, text, timestamptz, timestamptz, timestamptz, integer, integer, integer),
  public.buky_creator_submit_event(uuid), public.buky_creator_cancel_event(uuid),
  public.buky_my_creator_events(), public.buky_admin_list_events(text),
  public.buky_admin_review_event(uuid, boolean, text), public.buky_list_published_events(text) TO authenticated, service_role;

COMMIT;
