-- Paso 56: carrusel de receptores Kit/Patrocínio con consentimiento. Después de 52→53→54→55.
-- Reejecutable. Sin consentimiento explícito no se muestra nada, incluidos históricos.
-- Solo se publican alias/nombre abreviado, ciudad y foto de perfil; NUNCA vídeos ni medios de la participación.
-- Kit: vinculado por 55 y entrega marcada en participations.prize_delivered.
-- Patrocínio: estado winner más entrega confirmada por el admin en el nuevo campo.
BEGIN;
-- Producción no incluye este campo; es necesario antes del trigger y la función SQL.
ALTER TABLE public.participations ADD COLUMN IF NOT EXISTS prize_delivered boolean NOT NULL DEFAULT false;
ALTER TABLE public.participations ADD COLUMN IF NOT EXISTS buky_carousel_consent boolean NOT NULL DEFAULT false;
ALTER TABLE public.buky_sponsorship_applications ADD COLUMN IF NOT EXISTS carousel_consent boolean NOT NULL DEFAULT false;
ALTER TABLE public.buky_sponsorship_applications ADD COLUMN IF NOT EXISTS received_at timestamptz;
-- La tabla de participaciones heredada permite edición propia; no se confía en
-- prize_delivered sin confirmación de un administrador en la transición.
CREATE TABLE IF NOT EXISTS public.buky_kit_receipts (
 participation_id uuid PRIMARY KEY REFERENCES public.buky_kit_participations(participation_id),
 confirmed_by uuid NOT NULL REFERENCES public.users(id), confirmed_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.buky_kit_receipts ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.buky_kit_receipts FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION public.buky_kit_record_receipt()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF coalesce(public.is_admin(),false) AND EXISTS (SELECT 1 FROM public.buky_kit_participations k WHERE k.participation_id=NEW.id) THEN
   IF NEW.prize_delivered THEN
     INSERT INTO public.buky_kit_receipts(participation_id,confirmed_by) VALUES(NEW.id,auth.uid()) ON CONFLICT(participation_id) DO NOTHING;
   ELSE DELETE FROM public.buky_kit_receipts WHERE participation_id=NEW.id; END IF;
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS buky_kit_receipt ON public.participations;
CREATE TRIGGER buky_kit_receipt AFTER UPDATE OF prize_delivered ON public.participations FOR EACH ROW EXECUTE FUNCTION public.buky_kit_record_receipt();
REVOKE ALL ON FUNCTION public.buky_kit_record_receipt() FROM PUBLIC,anon,authenticated;

-- El consentimiento es opcional y pertenece al propio atleta. Puede revocarse.
CREATE OR REPLACE FUNCTION public.buky_kit_set_carousel_consent(p_participation_id uuid, p_consent boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE='42501'; END IF;
 UPDATE public.participations p SET buky_carousel_consent=coalesce(p_consent,false)
 WHERE p.id=p_participation_id AND p.user_id=auth.uid()
   AND EXISTS(SELECT 1 FROM public.buky_kit_participations k WHERE k.participation_id=p.id AND k.user_id=auth.uid());
 IF NOT FOUND THEN RAISE EXCEPTION 'participation_not_found' USING ERRCODE='P0002'; END IF;
END $$;
-- El envío y la opción de consentimiento se guardan en una misma transacción.
CREATE OR REPLACE FUNCTION public.buky_sponsorship_apply_with_consent(p_edition_id uuid,p_video_path text,p_video_seconds integer,p_consent boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE r jsonb;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE='42501'; END IF;
 r:=public.buky_sponsorship_premium_apply(p_edition_id,p_video_path,p_video_seconds);
 UPDATE public.buky_sponsorship_applications SET carousel_consent=coalesce(p_consent,false)
 WHERE id=(r->>'id')::uuid AND user_id=auth.uid();
 RETURN r;
END $$;
CREATE OR REPLACE FUNCTION public.buky_sponsorship_set_carousel_consent(p_application_id uuid,p_consent boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE='42501'; END IF;
 UPDATE public.buky_sponsorship_applications SET carousel_consent=coalesce(p_consent,false)
 WHERE id=p_application_id AND user_id=auth.uid();
 IF NOT FOUND THEN RAISE EXCEPTION 'application_not_found' USING ERRCODE='P0002'; END IF;
END $$;
-- Permite retirar autorizaciones antiguas incluso después del fin de una edición.
CREATE OR REPLACE FUNCTION public.buky_my_carousel_consents()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE='42501'; END IF;
 RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',x.id,'kind',x.kind,'label',x.label) ORDER BY x.created_at DESC)
 FROM (
   SELECT p.id,'kit'::text AS kind,'Kit 3buk · '||k.cycle_start::text AS label,p.created_at
   FROM public.buky_kit_participations k JOIN public.participations p ON p.id=k.participation_id
   WHERE k.user_id=auth.uid() AND p.buky_carousel_consent
   UNION ALL
   SELECT a.id,'patrocinio'::text,'Patrocínio 3buk · '||e.name,a.created_at
   FROM public.buky_sponsorship_applications a JOIN public.buky_sponsorship_editions e ON e.id=a.edition_id
   WHERE a.user_id=auth.uid() AND a.carousel_consent
 ) x),'[]'::jsonb);
END $$;
-- La selección como ganador por sí sola no prueba la entrega efectiva.
CREATE OR REPLACE FUNCTION public.admin_buky_sponsorship_set_received(p_application_id uuid,p_received boolean)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 UPDATE public.buky_sponsorship_applications SET received_at=CASE WHEN coalesce(p_received,false) THEN coalesce(received_at,now()) ELSE NULL END
 WHERE id=p_application_id AND (NOT coalesce(p_received,false) OR status='winner');
 IF NOT FOUND THEN RAISE EXCEPTION 'winner_required' USING ERRCODE='P0001'; END IF;
 RETURN true;
END $$;
CREATE OR REPLACE FUNCTION public.admin_buky_sponsorship_applications(p_edition_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id',a.id,'status',a.status,'admin_note',a.admin_note,'created_at',a.created_at,
   'video_path',a.video_path,'video_seconds',a.video_seconds,'question',a.question_text,'user_id',u.id,'name',u.name,'nickname',u.nickname,
   'email',u.email,'phone',u.phone,'history_total',public.buky_history_total(u.id),'received_at',a.received_at) ORDER BY a.created_at)
   FROM public.buky_sponsorship_applications a JOIN public.users u ON u.id=a.user_id WHERE a.edition_id=p_edition_id),'[]'::jsonb);
END $$;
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
    'application', CASE WHEN a.id IS NULL THEN NULL ELSE jsonb_build_object('id', a.id, 'status', a.status, 'created_at', a.created_at, 'carousel_consent', a.carousel_consent) END);
END $$;
-- Mantiene el contrato anterior de la RPC, pero no lee photo_url ni video_path.
CREATE OR REPLACE FUNCTION public.buky_sponsorship_winners(p_limit integer DEFAULT 12)
RETURNS TABLE(name text,avatar_url text,media jsonb,campaign text,prize text,city text,created_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 WITH recipients AS (
   SELECT u.id,coalesce(nullif(u.nickname,''),public.buky_short_name(u.name)) AS display_name,u.avatar_url,
     'Kit 3buk'::text AS kind,coalesce(c.name,u.city) AS city_name,p.created_at AS at
   FROM public.buky_kit_participations k JOIN public.buky_kit_receipts kr ON kr.participation_id=k.participation_id JOIN public.participations p ON p.id=k.participation_id
   JOIN public.users u ON u.id=k.user_id LEFT JOIN public.br_cities c ON c.code=u.city_code
   WHERE p.status='Ganhador' AND p.prize_delivered AND p.buky_carousel_consent
   UNION ALL
   SELECT u.id,coalesce(nullif(u.nickname,''),public.buky_short_name(u.name)),u.avatar_url,
     'Patrocínio 3buk'::text,coalesce(c.name,u.city),a.received_at
   FROM public.buky_sponsorship_applications a JOIN public.users u ON u.id=a.user_id
   LEFT JOIN public.br_cities c ON c.code=u.city_code
   WHERE a.status='winner' AND a.received_at IS NOT NULL AND a.carousel_consent
 )
 SELECT r.display_name,r.avatar_url,'[]'::jsonb,r.kind,NULL::text,r.city_name,r.at
 FROM recipients r WHERE auth.uid() IS NOT NULL ORDER BY r.at DESC,r.id
 LIMIT least(greatest(coalesce(p_limit,12),1),30)
$$;
REVOKE ALL ON FUNCTION public.buky_kit_set_carousel_consent(uuid,boolean),public.buky_sponsorship_apply_with_consent(uuid,text,integer,boolean),
 public.buky_sponsorship_set_carousel_consent(uuid,boolean),public.buky_my_carousel_consents(),public.admin_buky_sponsorship_set_received(uuid,boolean),public.buky_sponsorship_winners(integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.buky_kit_set_carousel_consent(uuid,boolean),public.buky_sponsorship_apply_with_consent(uuid,text,integer,boolean),
 public.buky_sponsorship_set_carousel_consent(uuid,boolean),public.buky_my_carousel_consents(),public.admin_buky_sponsorship_set_received(uuid,boolean),public.buky_sponsorship_winners(integer) TO authenticated;
COMMIT;
