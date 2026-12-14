-- Paso 63 - Eventos: solicitud y habilitacion de organizadores
BEGIN;

CREATE TABLE public.buky_event_creator_requests (
  id uuid PRIMARY KEY DEFAULT pg_catalog.gen_random_uuid(),
  user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  kind text NOT NULL CHECK (kind IN ('photographer', 'leader')),
  display_name text NOT NULL CHECK (pg_catalog.char_length(pg_catalog.btrim(display_name)) BETWEEN 2 AND 80),
  message text CHECK (message IS NULL OR pg_catalog.char_length(message) <= 500),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected')),
  reject_reason text,
  reviewed_by uuid,
  reviewed_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT pg_catalog.now(),
  updated_at timestamptz NOT NULL DEFAULT pg_catalog.now()
);
CREATE UNIQUE INDEX buky_event_creator_requests_one_pending
  ON public.buky_event_creator_requests (user_id) WHERE status = 'pending';
ALTER TABLE public.buky_event_creator_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.buky_event_creator_requests FROM PUBLIC, anon, authenticated;

INSERT INTO public.notification_types (kind, label, description, audience, in_app_enabled, email_enabled, push_enabled, legacy, implemented) VALUES
  ('event_creator_approved', 'Organizador habilitado', 'Você já pode criar eventos no 3buk.', 'athlete', true, false, true, false, true),
  ('event_creator_rejected', 'Solicitação de organizador', 'Sua solicitação para organizar eventos foi analisada.', 'athlete', true, false, true, false, true)
ON CONFLICT (kind) DO NOTHING;

-- Se conservan la firma, la logica y los permisos existentes de esta funcion.
CREATE OR REPLACE FUNCTION public.buky_admin_set_event_creator(p_user uuid, p_kind text, p_display_name text, p_pix_key text DEFAULT NULL::text, p_active boolean DEFAULT true)
 RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
DECLARE
  v_created boolean;
  v_was_active boolean;
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.users u WHERE u.id = p_user) THEN
    RAISE EXCEPTION 'user_not_found';
  END IF;
  IF p_kind IS NULL OR p_kind NOT IN ('photographer', 'leader') THEN
    RAISE EXCEPTION 'invalid_kind';
  END IF;
  IF p_display_name IS NULL OR pg_catalog.btrim(p_display_name) = '' THEN
    RAISE EXCEPTION 'invalid_name';
  END IF;

  INSERT INTO public.buky_event_creators (user_id, kind, display_name, pix_key, active, enabled_by)
  VALUES (p_user, p_kind, p_display_name, p_pix_key, p_active, auth.uid())
  ON CONFLICT (user_id) DO NOTHING;
  v_created := FOUND;
  IF NOT v_created THEN
    SELECT c.active INTO v_was_active FROM public.buky_event_creators c
    WHERE c.user_id = p_user FOR UPDATE;
    UPDATE public.buky_event_creators
    SET kind = p_kind, display_name = p_display_name, pix_key = p_pix_key,
        active = p_active, enabled_by = auth.uid(), updated_at = pg_catalog.now()
    WHERE user_id = p_user;
  END IF;
  IF p_active IS TRUE AND (v_created OR v_was_active IS FALSE) THEN
    PERFORM public.notify_event(p_user, 'event_creator_approved', p_user::text || ':' || pg_catalog.to_char(pg_catalog.now(), 'YYYYMMDDHH24MISS'),
      'Você já pode organizar eventos', 'Você foi habilitado como organizador. Acesse Meus eventos para criar seu primeiro evento.');
  END IF;
  RETURN pg_catalog.jsonb_build_object('user_id', p_user, 'kind', p_kind, 'active', p_active, 'created', v_created);
END $function$;

CREATE OR REPLACE FUNCTION public.buky_request_event_creator(p_kind text, p_display_name text, p_message text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_request public.buky_event_creator_requests%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'unauthorized'; END IF;
  IF p_kind IS NULL OR p_kind NOT IN ('photographer', 'leader') THEN RAISE EXCEPTION 'invalid_kind'; END IF;
  IF p_display_name IS NULL OR pg_catalog.char_length(pg_catalog.btrim(p_display_name)) NOT BETWEEN 2 AND 80 THEN
    RAISE EXCEPTION 'invalid_name';
  END IF;
  IF p_message IS NOT NULL AND pg_catalog.char_length(p_message) > 500 THEN RAISE EXCEPTION 'invalid_message'; END IF;
  IF EXISTS (SELECT 1 FROM public.buky_event_creators c WHERE c.user_id = v_uid AND c.active) THEN
    RAISE EXCEPTION 'already_creator';
  END IF;
  IF EXISTS (SELECT 1 FROM public.buky_event_creator_requests r WHERE r.user_id = v_uid AND r.status = 'pending') THEN
    RAISE EXCEPTION 'request_pending';
  END IF;
  BEGIN
    INSERT INTO public.buky_event_creator_requests (user_id, kind, display_name, message)
    VALUES (v_uid, p_kind, pg_catalog.btrim(p_display_name), p_message) RETURNING * INTO v_request;
  EXCEPTION WHEN unique_violation THEN
    RAISE EXCEPTION 'request_pending';
  END;
  RETURN pg_catalog.jsonb_build_object('id', v_request.id, 'status', v_request.status);
END $$;

CREATE OR REPLACE FUNCTION public.buky_my_creator_request()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'unauthorized'; END IF;
  RETURN (SELECT pg_catalog.jsonb_build_object('id', r.id, 'status', r.status, 'kind', r.kind,
    'display_name', r.display_name, 'reject_reason', r.reject_reason, 'created_at', r.created_at)
    FROM public.buky_event_creator_requests r WHERE r.user_id = auth.uid()
    ORDER BY r.created_at DESC, r.id DESC LIMIT 1);
END $$;

CREATE OR REPLACE FUNCTION public.buky_admin_list_creator_requests(p_status text DEFAULT 'pending')
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  IF p_status IS NOT NULL AND p_status <> '' AND p_status NOT IN ('pending', 'approved', 'rejected') THEN
    RAISE EXCEPTION 'invalid_status';
  END IF;
  RETURN (SELECT coalesce(pg_catalog.jsonb_agg(pg_catalog.jsonb_build_object(
    'id', r.id, 'user_id', r.user_id, 'email', u.email, 'kind', r.kind, 'display_name', r.display_name,
    'message', r.message, 'status', r.status, 'reject_reason', r.reject_reason,
    'created_at', r.created_at, 'reviewed_at', r.reviewed_at
  ) ORDER BY CASE WHEN r.status = 'pending' THEN 0 ELSE 1 END,
    CASE WHEN r.status = 'pending' THEN r.created_at END ASC,
    CASE WHEN r.status <> 'pending' THEN r.created_at END DESC, r.id), '[]'::jsonb)
  FROM public.buky_event_creator_requests r LEFT JOIN auth.users u ON u.id = r.user_id
  WHERE p_status IS NULL OR p_status = '' OR r.status = p_status);
END $$;

CREATE OR REPLACE FUNCTION public.buky_admin_review_creator_request(p_id uuid, p_approve boolean, p_reason text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_request public.buky_event_creator_requests%ROWTYPE;
  v_pix_key text;
BEGIN
  IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden'; END IF;
  SELECT * INTO v_request FROM public.buky_event_creator_requests r WHERE r.id = p_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'not_found'; END IF;
  IF v_request.status <> 'pending' THEN RAISE EXCEPTION 'already_reviewed'; END IF;
  IF p_approve IS NULL THEN RAISE EXCEPTION 'invalid_approval'; END IF;
  IF p_approve THEN
    SELECT c.pix_key INTO v_pix_key FROM public.buky_event_creators c WHERE c.user_id = v_request.user_id FOR UPDATE;
    PERFORM public.buky_admin_set_event_creator(v_request.user_id, v_request.kind, v_request.display_name, v_pix_key, true);
    UPDATE public.buky_event_creator_requests SET status = 'approved', reject_reason = NULL,
      reviewed_by = auth.uid(), reviewed_at = pg_catalog.now(), updated_at = pg_catalog.now()
    WHERE id = p_id RETURNING * INTO v_request;
    -- La notificacion de aprobacion la emite public.buky_admin_set_event_creator.
  ELSE
    IF p_reason IS NULL OR pg_catalog.btrim(p_reason) = '' THEN RAISE EXCEPTION 'reason_required'; END IF;
    UPDATE public.buky_event_creator_requests SET status = 'rejected', reject_reason = pg_catalog.btrim(p_reason),
      reviewed_by = auth.uid(), reviewed_at = pg_catalog.now(), updated_at = pg_catalog.now()
    WHERE id = p_id RETURNING * INTO v_request;
    PERFORM public.notify_event(v_request.user_id, 'event_creator_rejected', p_id::text,
      'Solicitação não aprovada', 'Sua solicitação para organizar eventos não foi aprovada. Motivo: ' || p_reason);
  END IF;
  RETURN pg_catalog.jsonb_build_object('id', v_request.id, 'status', v_request.status);
END $$;

REVOKE ALL ON FUNCTION public.buky_request_event_creator(text, text, text), public.buky_my_creator_request(),
  public.buky_admin_list_creator_requests(text), public.buky_admin_review_creator_request(uuid, boolean, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_request_event_creator(text, text, text), public.buky_my_creator_request(),
  public.buky_admin_list_creator_requests(text), public.buky_admin_review_creator_request(uuid, boolean, text) TO authenticated;

COMMIT;

-- Rollback: DROP FUNCTION public.buky_admin_review_creator_request(uuid, boolean, text),
-- public.buky_admin_list_creator_requests(text), public.buky_my_creator_request(),
-- public.buky_request_event_creator(text, text, text); DROP TABLE public.buky_event_creator_requests;
-- Restaurar la version previa de public.buky_admin_set_event_creator desde
-- ref63/buky_admin_set_event_creator_actual.sql. Los tipos de notificacion se pueden
-- eliminar si ya no se usan y sus referencias lo permiten.
