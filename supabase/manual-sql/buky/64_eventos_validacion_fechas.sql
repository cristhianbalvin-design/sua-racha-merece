-- 64 · Eventos: reglas de fechas (cruce de fechas al crear eventos, 14/12/2026)
-- Mismas reglas que el formulario de la app (computeEventTimes / eventTimesProblem):
--   * el inicio no puede estar en el pasado;
--   * las inscripciones cierran al menos 1 hora antes del inicio;
--   * las inscripciones quedan abiertas al menos 2 horas desde ahora (al guardar y al enviar);
--   * el admin no aprueba si al cierre de inscripciones le queda menos de 1 hora.
-- Solo reemplaza 3 funciones (CREATE OR REPLACE conserva los permisos). No toca datos.

CREATE OR REPLACE FUNCTION public.buky_creator_save_event(p_event uuid, p_title text, p_description text, p_location text, p_city_code text, p_starts_at timestamp with time zone, p_ends_at timestamp with time zone, p_notice_closes_at timestamp with time zone, p_price_cents integer, p_people_requested integer, p_min_participants integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  IF p_starts_at <= pg_catalog.now() THEN
    RAISE EXCEPTION 'event_in_past';
  END IF;
  IF p_notice_closes_at IS NULL OR p_notice_closes_at > p_starts_at - interval '1 hour' THEN
    RAISE EXCEPTION 'invalid_notice';
  END IF;
  IF p_notice_closes_at < pg_catalog.now() + interval '2 hours' THEN
    RAISE EXCEPTION 'notice_too_soon';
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
END $function$;

CREATE OR REPLACE FUNCTION public.buky_creator_submit_event(p_event uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  IF v_event.starts_at <= pg_catalog.now() THEN
    RAISE EXCEPTION 'event_in_past';
  END IF;
  IF v_event.notice_closes_at > v_event.starts_at - interval '1 hour' THEN
    RAISE EXCEPTION 'invalid_notice';
  END IF;
  IF v_event.notice_closes_at < pg_catalog.now() + interval '2 hours' THEN
    RAISE EXCEPTION 'notice_too_soon';
  END IF;
  UPDATE public.buky_events SET status = 'pending', updated_at = pg_catalog.now()
  WHERE id = p_event RETURNING * INTO v_event;
  RETURN pg_catalog.jsonb_build_object('id', v_event.id, 'status', v_event.status);
END $function$;

CREATE OR REPLACE FUNCTION public.buky_admin_review_event(p_event uuid, p_approve boolean, p_reason text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
    IF v_event.notice_closes_at < pg_catalog.now() + interval '1 hour' THEN
      RAISE EXCEPTION 'approve_too_late';
    END IF;
    SELECT coalesce((SELECT s.value::text::integer FROM public.app_settings s
      WHERE s.key = 'event_split_creator_bps'), 7000) INTO v_share;
    UPDATE public.buky_events SET status = 'published', approved_by = auth.uid(),
      approved_at = pg_catalog.now(), creator_share_bps = v_share, reject_reason = NULL,
      updated_at = pg_catalog.now() WHERE id = p_event RETURNING * INTO v_event;
    PERFORM public.notify_event(v_event.creator_id, 'event_approved', p_event::text, 'Evento aprovado',
      'Seu evento foi aprovado e está publicado.');
  ELSE
    IF p_reason IS NULL OR pg_catalog.btrim(p_reason) = '' THEN RAISE EXCEPTION 'reason_required'; END IF;
    UPDATE public.buky_events SET status = 'rejected', reject_reason = pg_catalog.btrim(p_reason),
      updated_at = pg_catalog.now() WHERE id = p_event RETURNING * INTO v_event;
    PERFORM public.notify_event(v_event.creator_id, 'event_rejected', p_event::text, 'Evento recusado',
      'Seu evento foi recusado. Motivo: ' || v_event.reject_reason);
  END IF;
  RETURN pg_catalog.jsonb_build_object('id', v_event.id, 'status', v_event.status);
END $function$;
