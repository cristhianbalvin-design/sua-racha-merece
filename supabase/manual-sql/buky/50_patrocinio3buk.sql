-- Paso 50: Patrocínio 3buk (solo Premium, por invitación, con video) y umbral del Kit 3buk. Reejecutable.
-- Respuestas del cliente (05/12/2026): video de máx. 60 s grabado en el momento con la cámara de la app (sin galería),
-- con una pregunta aleatoria de un banco administrable que se responde en el video; hasta 3 grabaciones, se revisan y se
-- envía UN solo video definitivo; solo el equipo 3buk lo ve en el panel. No hay límite de MB: la app comprime y el bucket
-- tiene solo un tope técnico. Las grabaciones se revisan en el celular: al servidor solo llega el video elegido.
-- El servidor cuenta las grabaciones (máx. 3 por edición) y asigna la misma pregunta durante toda la edición.
-- Valores provisionales en app_settings; los límites de video salen del paso 48.
BEGIN;

INSERT INTO public.app_settings (key, value, description) VALUES
  ('sponsor3buk_min_history', '300', 'Patrocínio 3buk: Bukys históricos mínimos (found+gift) para ser invitado y postular'),
  ('sponsor3buk_editions_per_year', '3', 'Patrocínio 3buk: máximo de ediciones por año calendario (provisional)')
ON CONFLICT (key) DO NOTHING;
-- Kit 3buk: de 200 a 100 Bukys históricos recogidos (solo si nadie lo cambió)
UPDATE public.app_settings SET value = '100'::jsonb WHERE key = 'buky_sponsorship_min_found' AND value = '200'::jsonb;

CREATE TABLE IF NOT EXISTS public.buky_sponsorship_editions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL CHECK (char_length(trim(name)) BETWEEN 3 AND 80),
  starts_on date NOT NULL,
  ends_on date NOT NULL,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'closed')),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT buky_sponsorship_editions_dates CHECK (ends_on > starts_on)
);
CREATE TABLE IF NOT EXISTS public.buky_sponsorship_questions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  question text NOT NULL CHECK (char_length(trim(question)) BETWEEN 5 AND 500),
  active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS public.buky_sponsorship_invites (
  edition_id uuid NOT NULL REFERENCES public.buky_sponsorship_editions(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.users(id),
  invited_by uuid REFERENCES public.users(id),
  invited_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (edition_id, user_id)
);
CREATE TABLE IF NOT EXISTS public.buky_sponsorship_applications (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  edition_id uuid NOT NULL REFERENCES public.buky_sponsorship_editions(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.users(id),
  video_path text NOT NULL,
  video_seconds integer NOT NULL CHECK (video_seconds > 0),
  question_text text NOT NULL,
  status text NOT NULL DEFAULT 'submitted' CHECK (status IN ('submitted', 'evaluating', 'winner', 'rejected')),
  admin_note text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (edition_id, user_id)
);
-- Pregunta asignada y grabaciones usadas por atleta y edición (la pregunta no cambia entre grabaciones).
CREATE TABLE IF NOT EXISTS public.buky_sponsorship_assignments (
  edition_id uuid NOT NULL REFERENCES public.buky_sponsorship_editions(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.users(id),
  question_id uuid REFERENCES public.buky_sponsorship_questions(id) ON DELETE SET NULL,
  question_text text NOT NULL,
  attempts_used smallint NOT NULL DEFAULT 0 CHECK (attempts_used BETWEEN 0 AND 3),
  assigned_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (edition_id, user_id)
);
CREATE INDEX IF NOT EXISTS buky_sponsorship_applications_edition_idx ON public.buky_sponsorship_applications (edition_id, status);
ALTER TABLE public.buky_sponsorship_editions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_sponsorship_questions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_sponsorship_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_sponsorship_invites ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_sponsorship_applications ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.buky_sponsorship_editions, public.buky_sponsorship_invites, public.buky_sponsorship_applications,
  public.buky_sponsorship_questions, public.buky_sponsorship_assignments FROM PUBLIC, anon, authenticated;

-- Bucket privado de videos: cada atleta solo puede subir a su carpeta "<user_id>/…" y no puede leer; solo el admin ve los videos.
INSERT INTO storage.buckets (id, name, public) VALUES ('buky-sponsor-videos', 'buky-sponsor-videos', false)
ON CONFLICT (id) DO UPDATE SET public = false;
DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'storage' AND table_name = 'buckets' AND column_name = 'file_size_limit') THEN
    UPDATE storage.buckets SET file_size_limit = (public.buky_setting_num('sponsor3buk_video_max_mb', 100)::bigint * 1024 * 1024),
      allowed_mime_types = ARRAY['video/mp4', 'video/quicktime', 'video/webm', 'video/x-m4v', 'video/3gpp'] WHERE id = 'buky-sponsor-videos';
  END IF;
END $$;
DROP POLICY IF EXISTS buky_sponsor_videos_insert ON storage.objects;
CREATE POLICY buky_sponsor_videos_insert ON storage.objects FOR INSERT TO authenticated
  WITH CHECK (bucket_id = 'buky-sponsor-videos' AND split_part(name, '/', 1) = (SELECT auth.uid())::text);
DROP POLICY IF EXISTS buky_sponsor_videos_read ON storage.objects;
CREATE POLICY buky_sponsor_videos_read ON storage.objects FOR SELECT TO authenticated
  USING (bucket_id = 'buky-sponsor-videos' AND (SELECT public.is_admin()));

CREATE OR REPLACE FUNCTION public.buky_history_total(p_user uuid)
RETURNS integer LANGUAGE sql STABLE SET search_path TO '' AS $$
  SELECT coalesce((SELECT found_total + gift_total FROM public.buky_balances WHERE user_id = p_user), 0)
$$;

-- Estado del atleta frente al Patrocínio 3buk
CREATE OR REPLACE FUNCTION public.buky_sponsorship_premium_status()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_uid uuid := auth.uid(); v_today date := (now() AT TIME ZONE public.buky_tz())::date;
  v_min integer := public.buky_setting_num('sponsor3buk_min_history', 300)::integer; v_hist integer; v_premium boolean;
  e public.buky_sponsorship_editions; a public.buky_sponsorship_applications; v_inv boolean; v_state text; g public.buky_sponsorship_assignments;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
  v_premium := public.user_is_premium(v_uid); v_hist := public.buky_history_total(v_uid);
  SELECT * INTO e FROM public.buky_sponsorship_editions WHERE status = 'open' AND v_today BETWEEN starts_on AND ends_on ORDER BY starts_on DESC LIMIT 1;
  IF FOUND THEN
    SELECT * INTO a FROM public.buky_sponsorship_applications WHERE edition_id = e.id AND user_id = v_uid;
    v_inv := EXISTS (SELECT 1 FROM public.buky_sponsorship_invites WHERE edition_id = e.id AND user_id = v_uid);
    SELECT * INTO g FROM public.buky_sponsorship_assignments WHERE edition_id = e.id AND user_id = v_uid;
  END IF;
  v_state := CASE WHEN NOT v_premium THEN 'locked_free'
                  WHEN v_hist < v_min THEN 'locked_history'
                  WHEN e.id IS NULL THEN 'no_edition'
                  WHEN a.id IS NOT NULL THEN 'applied'
                  WHEN v_inv THEN 'invited'
                  ELSE 'awaiting_invite' END;
  RETURN jsonb_build_object('state', v_state, 'plan', CASE WHEN v_premium THEN 'premium' ELSE 'free' END,
    'history_total', v_hist, 'min_history', v_min,
    'video_max_seconds', public.buky_setting_num('sponsor3buk_video_max_seconds', 60)::integer,
    'video_max_mb', public.buky_setting_num('sponsor3buk_video_max_mb', 50)::integer,
    'edition', CASE WHEN e.id IS NULL THEN NULL ELSE jsonb_build_object('id', e.id, 'name', e.name, 'starts_on', e.starts_on, 'ends_on', e.ends_on,
        'days_left', e.ends_on - v_today) END,
    'question', CASE WHEN v_state IN ('invited', 'applied') THEN g.question_text END,
    'attempts_used', coalesce(g.attempts_used, 0), 'attempts_max', 3,
    'application', CASE WHEN a.id IS NULL THEN NULL ELSE jsonb_build_object('id', a.id, 'status', a.status, 'created_at', a.created_at) END);
END $$;

-- Valida que el atleta pueda grabar/postular en la edición abierta; devuelve la edición.
CREATE OR REPLACE FUNCTION public.buky_sponsorship_premium_guard(p_edition_id uuid, p_uid uuid)
RETURNS public.buky_sponsorship_editions LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_today date := (now() AT TIME ZONE public.buky_tz())::date; e public.buky_sponsorship_editions;
  v_min integer := public.buky_setting_num('sponsor3buk_min_history', 300)::integer;
BEGIN
  IF p_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
  IF NOT public.user_is_premium(p_uid) THEN RAISE EXCEPTION 'premium_required' USING ERRCODE = 'P0001'; END IF;
  IF public.buky_history_total(p_uid) < v_min THEN RAISE EXCEPTION 'history_too_low' USING ERRCODE = 'P0001'; END IF;
  SELECT * INTO e FROM public.buky_sponsorship_editions WHERE id = p_edition_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'edition_not_found' USING ERRCODE = 'P0002'; END IF;
  IF e.status <> 'open' OR v_today NOT BETWEEN e.starts_on AND e.ends_on THEN RAISE EXCEPTION 'edition_closed' USING ERRCODE = 'P0001'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.buky_sponsorship_invites WHERE edition_id = e.id AND user_id = p_uid) THEN RAISE EXCEPTION 'not_invited' USING ERRCODE = 'P0001'; END IF;
  IF EXISTS (SELECT 1 FROM public.buky_sponsorship_applications WHERE edition_id = e.id AND user_id = p_uid) THEN RAISE EXCEPTION 'already_applied' USING ERRCODE = 'P0001'; END IF;
  RETURN e;
END $$;

-- Antes de grabar: entrega la pregunta aleatoria (la misma durante toda la edición) y las grabaciones usadas.
CREATE OR REPLACE FUNCTION public.buky_sponsorship_premium_start(p_edition_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_uid uuid := auth.uid(); g public.buky_sponsorship_assignments; q public.buky_sponsorship_questions;
BEGIN
  PERFORM public.buky_sponsorship_premium_guard(p_edition_id, v_uid);
  SELECT * INTO g FROM public.buky_sponsorship_assignments WHERE edition_id = p_edition_id AND user_id = v_uid;
  IF NOT FOUND THEN
    SELECT * INTO q FROM public.buky_sponsorship_questions WHERE active ORDER BY random() LIMIT 1;
    IF NOT FOUND THEN RAISE EXCEPTION 'no_questions' USING ERRCODE = 'P0001'; END IF;
    INSERT INTO public.buky_sponsorship_assignments (edition_id, user_id, question_id, question_text)
    VALUES (p_edition_id, v_uid, q.id, q.question)
    ON CONFLICT (edition_id, user_id) DO NOTHING;
    SELECT * INTO g FROM public.buky_sponsorship_assignments WHERE edition_id = p_edition_id AND user_id = v_uid;
  END IF;
  RETURN jsonb_build_object('question', g.question_text, 'attempts_used', g.attempts_used, 'attempts_left', 3 - g.attempts_used, 'attempts_max', 3);
END $$;

-- Registra el inicio de una grabación (máx. 3 por edición). Se llama al empezar a grabar, no al subir.
CREATE OR REPLACE FUNCTION public.buky_sponsorship_premium_record_attempt(p_edition_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_uid uuid := auth.uid(); g public.buky_sponsorship_assignments;
BEGIN
  PERFORM public.buky_sponsorship_premium_guard(p_edition_id, v_uid);
  SELECT * INTO g FROM public.buky_sponsorship_assignments WHERE edition_id = p_edition_id AND user_id = v_uid FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'question_not_assigned' USING ERRCODE = 'P0001'; END IF;
  IF g.attempts_used >= 3 THEN RAISE EXCEPTION 'attempts_exhausted' USING ERRCODE = 'P0001'; END IF;
  UPDATE public.buky_sponsorship_assignments SET attempts_used = attempts_used + 1
  WHERE edition_id = p_edition_id AND user_id = v_uid RETURNING * INTO g;
  RETURN jsonb_build_object('attempts_used', g.attempts_used, 'attempts_left', 3 - g.attempts_used, 'attempts_max', 3);
END $$;

-- Envío del video definitivo (no gasta Bukys). El video ya se subió a buky-sponsor-videos/<user_id>/…
CREATE OR REPLACE FUNCTION public.buky_sponsorship_premium_apply(p_edition_id uuid, p_video_path text, p_video_seconds integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_uid uuid := auth.uid(); e public.buky_sponsorship_editions; g public.buky_sponsorship_assignments; v_id uuid;
BEGIN
  e := public.buky_sponsorship_premium_guard(p_edition_id, v_uid);
  SELECT * INTO g FROM public.buky_sponsorship_assignments WHERE edition_id = e.id AND user_id = v_uid;
  IF NOT FOUND OR g.attempts_used < 1 THEN RAISE EXCEPTION 'no_recording' USING ERRCODE = 'P0001'; END IF;
  IF p_video_path IS NULL OR split_part(p_video_path, '/', 1) <> v_uid::text OR char_length(p_video_path) > 300 OR p_video_path ~ '\.\.' THEN
    RAISE EXCEPTION 'invalid_video' USING ERRCODE = '22023'; END IF;
  IF p_video_seconds IS NULL OR p_video_seconds < 1 OR p_video_seconds > public.buky_setting_num('sponsor3buk_video_max_seconds', 60) THEN
    RAISE EXCEPTION 'video_too_long' USING ERRCODE = '22023'; END IF;
  INSERT INTO public.buky_sponsorship_applications (edition_id, user_id, video_path, video_seconds, question_text)
  VALUES (e.id, v_uid, p_video_path, p_video_seconds, g.question_text) RETURNING id INTO v_id;
  RETURN jsonb_build_object('id', v_id, 'status', 'submitted');
END $$;

-- Admin
CREATE OR REPLACE FUNCTION public.admin_buky_sponsorship_editions()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  RETURN coalesce((SELECT jsonb_agg(to_jsonb(e) || jsonb_build_object(
      'invites', (SELECT count(*) FROM public.buky_sponsorship_invites i WHERE i.edition_id = e.id),
      'applications', (SELECT count(*) FROM public.buky_sponsorship_applications a WHERE a.edition_id = e.id)) ORDER BY e.starts_on DESC)
    FROM public.buky_sponsorship_editions e), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.admin_buky_sponsorship_edition_save(p_id uuid, p_name text, p_starts_on date, p_ends_on date, p_status text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_id uuid; v_max integer := public.buky_setting_num('sponsor3buk_editions_per_year', 3)::integer;
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  IF p_status NOT IN ('open', 'closed') THEN RAISE EXCEPTION 'invalid_status' USING ERRCODE = '22023'; END IF;
  IF p_id IS NULL THEN
    IF (SELECT count(*) FROM public.buky_sponsorship_editions WHERE extract(year FROM starts_on) = extract(year FROM p_starts_on)) >= v_max THEN
      RAISE EXCEPTION 'edition_limit_reached' USING ERRCODE = 'P0001'; END IF;
    INSERT INTO public.buky_sponsorship_editions (name, starts_on, ends_on, status) VALUES (trim(p_name), p_starts_on, p_ends_on, p_status) RETURNING id INTO v_id;
  ELSE
    UPDATE public.buky_sponsorship_editions SET name = trim(p_name), starts_on = p_starts_on, ends_on = p_ends_on, status = p_status
    WHERE id = p_id RETURNING id INTO v_id;
    IF v_id IS NULL THEN RAISE EXCEPTION 'edition_not_found' USING ERRCODE = 'P0002'; END IF;
  END IF;
  RETURN v_id;
END $$;

-- Candidatos: ranking Premium por Bukys históricos, solo quienes cumplen el mínimo
CREATE OR REPLACE FUNCTION public.admin_buky_sponsorship_candidates(p_edition_id uuid, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_min integer := public.buky_setting_num('sponsor3buk_min_history', 300)::integer;
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  RETURN coalesce((SELECT jsonb_agg(x ORDER BY (x->>'pos')::int) FROM (
    SELECT jsonb_build_object('pos', row_number() OVER (ORDER BY h.total DESC, u.id), 'user_id', u.id, 'name', u.name, 'nickname', u.nickname,
        'email', u.email, 'phone', u.phone, 'city_code', u.city_code, 'history_total', h.total,
        'invited', EXISTS (SELECT 1 FROM public.buky_sponsorship_invites i WHERE i.edition_id = p_edition_id AND i.user_id = u.id),
        'applied', EXISTS (SELECT 1 FROM public.buky_sponsorship_applications a WHERE a.edition_id = p_edition_id AND a.user_id = u.id)) AS x
    FROM public.users u
    CROSS JOIN LATERAL (SELECT public.buky_history_total(u.id) AS total) h
    WHERE public.user_is_premium(u.id) AND h.total >= v_min
    ORDER BY h.total DESC, u.id
    LIMIT least(greatest(coalesce(p_limit, 50), 1), 200) OFFSET greatest(coalesce(p_offset, 0), 0)) q), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.admin_buky_sponsorship_invite(p_edition_id uuid, p_user_id uuid, p_invited boolean DEFAULT true)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.buky_sponsorship_editions WHERE id = p_edition_id) THEN RAISE EXCEPTION 'edition_not_found' USING ERRCODE = 'P0002'; END IF;
  IF coalesce(p_invited, true) THEN
    IF NOT public.user_is_premium(p_user_id) THEN RAISE EXCEPTION 'premium_required' USING ERRCODE = 'P0001'; END IF;
    IF public.buky_history_total(p_user_id) < public.buky_setting_num('sponsor3buk_min_history', 300) THEN RAISE EXCEPTION 'history_too_low' USING ERRCODE = 'P0001'; END IF;
    INSERT INTO public.buky_sponsorship_invites (edition_id, user_id, invited_by) VALUES (p_edition_id, p_user_id, auth.uid()) ON CONFLICT DO NOTHING;
  ELSE
    IF EXISTS (SELECT 1 FROM public.buky_sponsorship_applications WHERE edition_id = p_edition_id AND user_id = p_user_id) THEN RAISE EXCEPTION 'already_applied' USING ERRCODE = 'P0001'; END IF;
    DELETE FROM public.buky_sponsorship_invites WHERE edition_id = p_edition_id AND user_id = p_user_id;
  END IF;
  RETURN true;
END $$;

CREATE OR REPLACE FUNCTION public.admin_buky_sponsorship_questions()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', q.id, 'question', q.question, 'active', q.active, 'created_at', q.created_at,
      'assigned', (SELECT count(*) FROM public.buky_sponsorship_assignments g WHERE g.question_id = q.id)) ORDER BY q.created_at)
    FROM public.buky_sponsorship_questions q), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.admin_buky_sponsorship_question_save(p_id uuid, p_question text, p_active boolean DEFAULT true)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_id uuid;
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  IF p_question IS NULL OR char_length(trim(p_question)) NOT BETWEEN 5 AND 500 THEN RAISE EXCEPTION 'invalid_question' USING ERRCODE = '22023'; END IF;
  IF p_id IS NULL THEN
    INSERT INTO public.buky_sponsorship_questions (question, active) VALUES (trim(p_question), coalesce(p_active, true)) RETURNING id INTO v_id;
  ELSE
    UPDATE public.buky_sponsorship_questions SET question = trim(p_question), active = coalesce(p_active, true) WHERE id = p_id RETURNING id INTO v_id;
    IF v_id IS NULL THEN RAISE EXCEPTION 'question_not_found' USING ERRCODE = 'P0002'; END IF;
  END IF;
  RETURN v_id;
END $$;

-- Borra una pregunta del banco; las asignaciones y postulaciones ya hechas conservan el texto.
CREATE OR REPLACE FUNCTION public.admin_buky_sponsorship_question_delete(p_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  DELETE FROM public.buky_sponsorship_questions WHERE id = p_id;
  RETURN FOUND;
END $$;

CREATE OR REPLACE FUNCTION public.admin_buky_sponsorship_applications(p_edition_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', a.id, 'status', a.status, 'admin_note', a.admin_note, 'created_at', a.created_at,
      'video_path', a.video_path, 'video_seconds', a.video_seconds, 'question', a.question_text, 'user_id', u.id, 'name', u.name, 'nickname', u.nickname,
      'email', u.email, 'phone', u.phone, 'history_total', public.buky_history_total(u.id)) ORDER BY a.created_at)
    FROM public.buky_sponsorship_applications a JOIN public.users u ON u.id = a.user_id WHERE a.edition_id = p_edition_id), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.admin_buky_sponsorship_set_status(p_application_id uuid, p_status text, p_note text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE a public.buky_sponsorship_applications;
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  IF p_status NOT IN ('submitted', 'evaluating', 'winner', 'rejected') THEN RAISE EXCEPTION 'invalid_status' USING ERRCODE = '22023'; END IF;
  UPDATE public.buky_sponsorship_applications SET status = p_status, admin_note = coalesce(p_note, admin_note), updated_at = now()
  WHERE id = p_application_id RETURNING * INTO a;
  IF NOT FOUND THEN RAISE EXCEPTION 'application_not_found' USING ERRCODE = 'P0002'; END IF;
  RETURN jsonb_build_object('id', a.id, 'status', a.status);
END $$;

REVOKE ALL ON FUNCTION public.buky_history_total(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.buky_sponsorship_premium_guard(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.buky_sponsorship_premium_status(), public.buky_sponsorship_premium_apply(uuid, text, integer),
  public.buky_sponsorship_premium_start(uuid), public.buky_sponsorship_premium_record_attempt(uuid),
  public.admin_buky_sponsorship_editions(), public.admin_buky_sponsorship_edition_save(uuid, text, date, date, text),
  public.admin_buky_sponsorship_candidates(uuid, integer, integer), public.admin_buky_sponsorship_invite(uuid, uuid, boolean),
  public.admin_buky_sponsorship_questions(), public.admin_buky_sponsorship_question_save(uuid, text, boolean),
  public.admin_buky_sponsorship_question_delete(uuid),
  public.admin_buky_sponsorship_applications(uuid), public.admin_buky_sponsorship_set_status(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_sponsorship_premium_status(), public.buky_sponsorship_premium_apply(uuid, text, integer),
  public.buky_sponsorship_premium_start(uuid), public.buky_sponsorship_premium_record_attempt(uuid),
  public.admin_buky_sponsorship_editions(), public.admin_buky_sponsorship_edition_save(uuid, text, date, date, text),
  public.admin_buky_sponsorship_candidates(uuid, integer, integer), public.admin_buky_sponsorship_invite(uuid, uuid, boolean),
  public.admin_buky_sponsorship_questions(), public.admin_buky_sponsorship_question_save(uuid, text, boolean),
  public.admin_buky_sponsorship_question_delete(uuid),
  public.admin_buky_sponsorship_applications(uuid), public.admin_buky_sponsorship_set_status(uuid, text, text) TO authenticated, service_role;
COMMIT;
