-- Paso 55: Kit mensual por invitación y Patrocinio Premium, después de 52 a 54.
-- Reejecutable. Kit: 100 Bukys encontrados; Patrocinio: sin minimo, video de hasta 60 s.
-- Cuatro ediciones anuales por defecto; el administrador programa las fechas.
BEGIN;
UPDATE public.app_settings SET value='4'::jsonb, updated_at=now() WHERE key='sponsor3buk_editions_per_year' AND value='3'::jsonb;

CREATE OR REPLACE FUNCTION public.buky_sponsorship_premium_status()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_uid uuid := auth.uid(); v_today date := (now() AT TIME ZONE public.buky_tz())::date;
  v_min integer := 0; v_hist integer; v_premium boolean;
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
                  WHEN e.id IS NULL THEN 'no_edition'
                  WHEN a.id IS NOT NULL THEN 'applied'
                  WHEN v_inv THEN 'invited'
                  ELSE 'awaiting_invite' END;
  RETURN jsonb_build_object('state', v_state, 'plan', CASE WHEN v_premium THEN 'premium' ELSE 'free' END,
    'history_total', v_hist, 'min_history', v_min,
    'video_max_seconds', least(60, public.buky_setting_num('sponsor3buk_video_max_seconds', 60)::integer),
    'video_max_mb', public.buky_setting_num('sponsor3buk_video_max_mb', 50)::integer,
    'edition', CASE WHEN e.id IS NULL THEN NULL ELSE jsonb_build_object('id', e.id, 'name', e.name, 'starts_on', e.starts_on, 'ends_on', e.ends_on,
        'days_left', e.ends_on - v_today) END,
    'question', CASE WHEN v_state IN ('invited', 'applied') THEN g.question_text END,
    'attempts_used', coalesce(g.attempts_used, 0), 'attempts_max', 3,
    'application', CASE WHEN a.id IS NULL THEN NULL ELSE jsonb_build_object('id', a.id, 'status', a.status, 'created_at', a.created_at) END);
END $$;

CREATE OR REPLACE FUNCTION public.buky_sponsorship_premium_guard(p_edition_id uuid, p_uid uuid)
RETURNS public.buky_sponsorship_editions LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_today date := (now() AT TIME ZONE public.buky_tz())::date; e public.buky_sponsorship_editions;
BEGIN
  IF p_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
  IF NOT coalesce(public.user_is_premium(p_uid),false) THEN RAISE EXCEPTION 'premium_required' USING ERRCODE = 'P0001'; END IF;
  SELECT * INTO e FROM public.buky_sponsorship_editions WHERE id = p_edition_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'edition_not_found' USING ERRCODE = 'P0002'; END IF;
  IF e.status <> 'open' OR v_today NOT BETWEEN e.starts_on AND e.ends_on THEN RAISE EXCEPTION 'edition_closed' USING ERRCODE = 'P0001'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.buky_sponsorship_invites WHERE edition_id = e.id AND user_id = p_uid) THEN RAISE EXCEPTION 'not_invited' USING ERRCODE = 'P0001'; END IF;
  IF EXISTS (SELECT 1 FROM public.buky_sponsorship_applications WHERE edition_id = e.id AND user_id = p_uid) THEN RAISE EXCEPTION 'already_applied' USING ERRCODE = 'P0001'; END IF;
  RETURN e;
END $$;

CREATE OR REPLACE FUNCTION public.admin_buky_sponsorship_invite(p_edition_id uuid, p_user_id uuid, p_invited boolean DEFAULT true)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE e public.buky_sponsorship_editions;
BEGIN
  IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  SELECT * INTO e FROM public.buky_sponsorship_editions WHERE id = p_edition_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'edition_not_found' USING ERRCODE = 'P0002'; END IF;
  IF coalesce(p_invited, true) THEN
    IF NOT coalesce(public.user_is_premium(p_user_id),false) THEN RAISE EXCEPTION 'premium_required' USING ERRCODE = 'P0001'; END IF;
    INSERT INTO public.buky_sponsorship_invites (edition_id, user_id, invited_by) VALUES (p_edition_id, p_user_id, auth.uid()) ON CONFLICT DO NOTHING;
    IF FOUND THEN
      PERFORM public.notify_event(p_user_id, 'buky_sponsorship_invite', 'sponsor3buk:' || p_edition_id,
        'Você foi convidado para o Patrocínio 3buk! 🎉',
        'Você foi convidado para a edição "' || e.name || '". Abra o app, veja a pergunta e grave seu vídeo de até '
        || public.buky_setting_num('sponsor3buk_video_max_seconds', 60)::integer || ' segundos até '
        || to_char(e.ends_on, 'DD/MM/YYYY') || '.');
    END IF;
  ELSE
    IF EXISTS (SELECT 1 FROM public.buky_sponsorship_applications WHERE edition_id = p_edition_id AND user_id = p_user_id) THEN RAISE EXCEPTION 'already_applied' USING ERRCODE = 'P0001'; END IF;
    DELETE FROM public.buky_sponsorship_invites WHERE edition_id = p_edition_id AND user_id = p_user_id;
  END IF;
  RETURN true;
END $$;

CREATE OR REPLACE FUNCTION public.admin_buky_sponsorship_candidates(p_edition_id uuid, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  RETURN coalesce((SELECT jsonb_agg(x ORDER BY (x->>'pos')::int) FROM (
    SELECT jsonb_build_object('pos', row_number() OVER (ORDER BY h.total DESC, u.id), 'user_id', u.id, 'name', u.name, 'nickname', u.nickname,
        'email', u.email, 'phone', u.phone, 'city_code', u.city_code, 'history_total', h.total,
        'invited', EXISTS (SELECT 1 FROM public.buky_sponsorship_invites i WHERE i.edition_id = p_edition_id AND i.user_id = u.id),
        'applied', EXISTS (SELECT 1 FROM public.buky_sponsorship_applications a WHERE a.edition_id = p_edition_id AND a.user_id = u.id)) AS x
    FROM public.users u
    CROSS JOIN LATERAL (SELECT public.buky_history_total(u.id) AS total) h
    WHERE public.user_is_premium(u.id)
    ORDER BY h.total DESC, u.id
    LIMIT least(greatest(coalesce(p_limit, 50), 1), 200) OFFSET greatest(coalesce(p_offset, 0), 0)) q), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.buky_sponsorship_premium_apply(p_edition_id uuid, p_video_path text, p_video_seconds integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_uid uuid := auth.uid(); e public.buky_sponsorship_editions; g public.buky_sponsorship_assignments; v_id uuid;
BEGIN
  e := public.buky_sponsorship_premium_guard(p_edition_id, v_uid);
  SELECT * INTO g FROM public.buky_sponsorship_assignments WHERE edition_id = e.id AND user_id = v_uid;
  IF NOT FOUND OR g.attempts_used < 1 THEN RAISE EXCEPTION 'no_recording' USING ERRCODE = 'P0001'; END IF;
  IF p_video_path IS NULL OR split_part(p_video_path, '/', 1) <> v_uid::text OR char_length(p_video_path) > 300 OR p_video_path ~ '\.\.' THEN
    RAISE EXCEPTION 'invalid_video' USING ERRCODE = '22023'; END IF;
  IF p_video_seconds IS NULL OR p_video_seconds < 1 OR p_video_seconds > least(60, public.buky_setting_num('sponsor3buk_video_max_seconds', 60)) THEN
    RAISE EXCEPTION 'video_too_long' USING ERRCODE = '22023'; END IF;
  -- Storage no ofrece una duración fiable: este dato sigue siendo declarado por el cliente.
  -- Se exige al menos que el objeto exista en el bucket privado y en la carpeta propia.
  IF NOT EXISTS (SELECT 1 FROM storage.objects o WHERE o.bucket_id='buky-sponsor-videos' AND o.name=p_video_path) THEN
    RAISE EXCEPTION 'invalid_video' USING ERRCODE = '22023'; END IF;
  INSERT INTO public.buky_sponsorship_applications (edition_id, user_id, video_path, video_seconds, question_text)
  VALUES (e.id, v_uid, p_video_path, p_video_seconds, g.question_text) RETURNING id INTO v_id;
  RETURN jsonb_build_object('id', v_id, 'status', 'submitted');
END $$;
-- Vínculo explícito de participación Kit e invitación mensual; el historial anterior se conserva.
CREATE TABLE IF NOT EXISTS public.buky_kit_participations (
 cycle_start date NOT NULL, user_id uuid NOT NULL REFERENCES public.users(id),
 participation_id uuid NOT NULL UNIQUE REFERENCES public.participations(id),
 created_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(cycle_start,user_id),
 FOREIGN KEY(cycle_start,user_id) REFERENCES public.buky_admin_kit_invites(cycle_start,user_id)
);
ALTER TABLE public.buky_kit_participations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.buky_kit_participations FROM PUBLIC,anon,authenticated;
-- La inserción heredada directa eludía los requisitos de Kit. Solo la RPC
-- privilegiada buky_kit_begin crea participaciones; la edición del atleta se
-- limita a sus participaciones Kit vinculadas y a sus campos de evidencia.
-- Esto también cierra la vía genérica de otras pantallas que insertaban en la tabla.
REVOKE INSERT ON public.participations FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION public.buky_kit_can_update(p_id uuid)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT auth.uid() IS NOT NULL AND EXISTS (
   SELECT 1 FROM public.buky_kit_participations k WHERE k.participation_id=p_id AND k.user_id=auth.uid())
$$;
REVOKE ALL ON FUNCTION public.buky_kit_can_update(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.buky_kit_can_update(uuid) TO authenticated;
DROP POLICY IF EXISTS buky_kit_restrict_participation_update ON public.participations;
CREATE POLICY buky_kit_restrict_participation_update ON public.participations AS RESTRICTIVE FOR UPDATE TO authenticated
 USING (coalesce(public.is_admin(),false) OR public.buky_kit_can_update(id))
 WITH CHECK (coalesce(public.is_admin(),false) OR (user_id=auth.uid() AND public.buky_kit_can_update(id)));
CREATE OR REPLACE FUNCTION public.buky_kit_guard_participation_update()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF auth.uid() IS NOT NULL AND NOT coalesce(public.is_admin(),false) THEN
   IF NOT public.buky_kit_can_update(OLD.id) OR
      (to_jsonb(NEW) - ARRAY['status','comment','photo_url','instagram_posted','buky_carousel_consent'])
        IS DISTINCT FROM (to_jsonb(OLD) - ARRAY['status','comment','photo_url','instagram_posted','buky_carousel_consent']) OR
      (NEW.status IS DISTINCT FROM OLD.status AND NOT (OLD.status='Em curso' AND NEW.status='Concluído')) THEN
     RAISE EXCEPTION 'forbidden_participation_update' USING ERRCODE='42501';
   END IF;
 END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.buky_kit_guard_participation_update() FROM PUBLIC,anon,authenticated;
DROP TRIGGER IF EXISTS buky_kit_guard_participation_update ON public.participations;
CREATE TRIGGER buky_kit_guard_participation_update BEFORE UPDATE ON public.participations
 FOR EACH ROW EXECUTE FUNCTION public.buky_kit_guard_participation_update();
CREATE OR REPLACE FUNCTION public.buky_kit_status() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE u uuid:=auth.uid(); m date:=date_trunc('month',now() AT TIME ZONE public.buky_tz())::date; n integer; k public.buky_kit_participations;
BEGIN
 IF u IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE='42501'; END IF;
 SELECT coalesce((SELECT b.found_total FROM public.buky_balances b WHERE b.user_id=u),0) INTO n;
 SELECT * INTO k FROM public.buky_kit_participations x WHERE x.user_id=u AND x.cycle_start=m;
 RETURN jsonb_build_object('cycle_start',m,'found_total',n,'minimum',100,
   'invited',EXISTS(SELECT 1 FROM public.buky_admin_kit_invites i WHERE i.user_id=u AND i.cycle_start=m),
   'participation_id',k.participation_id,
   'campaign_id',(SELECT p.campaign_id FROM public.participations p WHERE p.id=k.participation_id));
END $$;
CREATE OR REPLACE FUNCTION public.buky_kit_begin(p_campaign_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE u uuid:=auth.uid(); m date:=date_trunc('month',now() AT TIME ZONE public.buky_tz())::date; v_id uuid; k public.buky_kit_participations;
BEGIN
 IF u IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text||':'||m::text,5501));
 IF coalesce((SELECT b.found_total FROM public.buky_balances b WHERE b.user_id=u),0)<100 THEN RAISE EXCEPTION 'kit_min_found' USING ERRCODE='P0001'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.buky_admin_kit_invites i WHERE i.user_id=u AND i.cycle_start=m) THEN RAISE EXCEPTION 'kit_not_invited' USING ERRCODE='P0001'; END IF;
 SELECT * INTO k FROM public.buky_kit_participations x WHERE x.user_id=u AND x.cycle_start=m;
 IF FOUND THEN
   IF NOT EXISTS(SELECT 1 FROM public.participations p WHERE p.id=k.participation_id AND p.campaign_id=p_campaign_id) THEN RAISE EXCEPTION 'kit_already_started' USING ERRCODE='P0001'; END IF;
   RETURN jsonb_build_object('id',k.participation_id,'duplicate',true);
 END IF;
 IF NOT EXISTS(SELECT 1 FROM public.campaigns c WHERE c.id=p_campaign_id AND c.status='Aberto'
   AND (now() AT TIME ZONE public.buky_tz())::date BETWEEN c.start_date AND c.end_date) THEN RAISE EXCEPTION 'campaign_not_open' USING ERRCODE='P0001'; END IF;
 INSERT INTO public.participations(user_id,campaign_id,status) VALUES(u,p_campaign_id,'Em curso') ON CONFLICT(user_id,campaign_id) DO NOTHING;
 SELECT p.id INTO v_id FROM public.participations p WHERE p.user_id=u AND p.campaign_id=p_campaign_id;
 INSERT INTO public.buky_kit_participations(cycle_start,user_id,participation_id) VALUES(m,u,v_id);
 RETURN jsonb_build_object('id',v_id,'duplicate',false);
END $$;
-- Una edición como máximo por trimestre calendario; no se alteran las existentes.
CREATE OR REPLACE FUNCTION public.admin_buky_sponsorship_edition_save(p_id uuid,p_name text,p_starts_on date,p_ends_on date,p_status text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_id uuid;
BEGIN
 IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 IF p_starts_on IS NULL OR p_ends_on IS NULL OR p_ends_on<=p_starts_on OR p_status IS NULL OR p_status NOT IN ('open','closed') THEN RAISE EXCEPTION 'invalid_period' USING ERRCODE='22023'; END IF;
 IF date_trunc('quarter',p_starts_on::timestamp) <> date_trunc('quarter',p_ends_on::timestamp) THEN RAISE EXCEPTION 'edition_not_quarterly' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(date_trunc('quarter',p_starts_on::timestamp)::text,5502));
 IF EXISTS (SELECT 1 FROM public.buky_sponsorship_editions e WHERE e.id IS DISTINCT FROM p_id AND date_trunc('quarter',e.starts_on::timestamp)=date_trunc('quarter',p_starts_on::timestamp)) THEN RAISE EXCEPTION 'edition_limit_reached' USING ERRCODE='P0001'; END IF;
 IF p_id IS NULL THEN
   INSERT INTO public.buky_sponsorship_editions(name,starts_on,ends_on,status) VALUES(trim(p_name),p_starts_on,p_ends_on,p_status) RETURNING id INTO v_id;
 ELSE
   UPDATE public.buky_sponsorship_editions SET name=trim(p_name),starts_on=p_starts_on,ends_on=p_ends_on,status=p_status WHERE id=p_id RETURNING id INTO v_id;
   IF v_id IS NULL THEN RAISE EXCEPTION 'edition_not_found' USING ERRCODE='P0002'; END IF;
 END IF;
 RETURN v_id;
END $$;
REVOKE ALL ON FUNCTION public.buky_kit_status(),public.buky_kit_begin(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.buky_kit_status(),public.buky_kit_begin(uuid) TO authenticated;
COMMIT;
