-- Aplicar somente após revisão e testes em banco isolado. Não executado aqui.
BEGIN;
-- Um GRANT na tabela prevalece sobre REVOKE de coluna. Inclui PUBLIC para evitar herança.
REVOKE SELECT ON public.event_photos FROM PUBLIC, anon, authenticated;
DO $$ DECLARE cols text; BEGIN
 SELECT string_agg(quote_ident(attname), ', ' ORDER BY attnum) INTO cols
 FROM pg_attribute WHERE attrelid = 'public.event_photos'::regclass AND attnum > 0 AND NOT attisdropped AND attname <> 'embedding';
 EXECUTE format('GRANT SELECT (%s) ON public.event_photos TO anon, authenticated', cols);
END $$;
-- Revoga também privilégios de coluna anteriores, se existirem.
REVOKE SELECT (embedding) ON public.event_photos FROM PUBLIC, anon, authenticated;
CREATE TABLE IF NOT EXISTS public.biometric_consents (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
 consent_version text NOT NULL, accepted_at timestamptz NOT NULL DEFAULT now(), revoked_at timestamptz, user_agent text
);
CREATE INDEX IF NOT EXISTS biometric_consents_user_version_idx ON public.biometric_consents(user_id, consent_version);
ALTER TABLE public.biometric_consents ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.biometric_consents FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.biometric_consents TO authenticated;
GRANT INSERT (user_id, consent_version, user_agent) ON public.biometric_consents TO authenticated;
GRANT UPDATE (revoked_at) ON public.biometric_consents TO authenticated;
GRANT ALL ON public.biometric_consents TO service_role;
DROP POLICY IF EXISTS biometric_consents_read ON public.biometric_consents;
CREATE POLICY biometric_consents_read ON public.biometric_consents FOR SELECT TO authenticated USING (user_id = auth.uid() OR public.is_admin());
DROP POLICY IF EXISTS biometric_consents_insert ON public.biometric_consents;
CREATE POLICY biometric_consents_insert ON public.biometric_consents FOR INSERT TO authenticated WITH CHECK (user_id = auth.uid());
DROP POLICY IF EXISTS biometric_consents_update ON public.biometric_consents;
CREATE POLICY biometric_consents_update ON public.biometric_consents FOR UPDATE TO authenticated USING (user_id = auth.uid() AND revoked_at IS NULL) WITH CHECK (user_id = auth.uid() AND revoked_at IS NOT NULL);
CREATE TABLE IF NOT EXISTS public.face_search_log (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE, created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS face_search_log_user_created_idx ON public.face_search_log(user_id, created_at);
ALTER TABLE public.face_search_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.face_search_log FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.face_search_log TO service_role;
INSERT INTO public.app_settings(key,value,description) VALUES
 ('face_search_max_per_hour','10','Limite de buscas faciais por hora'),
 ('face_search_max_per_day','30','Limite de buscas faciais por dia') ON CONFLICT (key) DO NOTHING;
CREATE OR REPLACE FUNCTION public.check_and_log_face_search(p_user uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE h integer; d integer; hc integer; dc integer; retry integer := 0; t timestamptz := now();
BEGIN
 IF p_user IS NULL THEN RAISE EXCEPTION 'user_required'; END IF;
 -- Serializa por usuário, inclusive buscas simultâneas.
 PERFORM pg_advisory_xact_lock(hashtextextended(p_user::text, 479));
 DELETE FROM public.face_search_log WHERE created_at < t - interval '30 days';
 SELECT greatest(1, coalesce((value #>> '{}')::integer, 10)) INTO h FROM public.app_settings WHERE key='face_search_max_per_hour'; h := coalesce(h,10);
 SELECT greatest(1, coalesce((value #>> '{}')::integer, 30)) INTO d FROM public.app_settings WHERE key='face_search_max_per_day'; d := coalesce(d,30);
 SELECT count(*) FILTER (WHERE created_at > t - interval '1 hour'), count(*) INTO hc, dc FROM public.face_search_log WHERE user_id=p_user AND created_at > t - interval '1 day';
 IF hc >= h THEN SELECT greatest(retry, ceil(extract(epoch FROM (created_at + interval '1 hour' - t)))::integer) INTO retry FROM public.face_search_log WHERE user_id=p_user AND created_at > t - interval '1 hour' ORDER BY created_at OFFSET (hc - h) LIMIT 1; END IF;
 IF dc >= d THEN SELECT greatest(retry, ceil(extract(epoch FROM (created_at + interval '1 day' - t)))::integer) INTO retry FROM public.face_search_log WHERE user_id=p_user AND created_at > t - interval '1 day' ORDER BY created_at OFFSET (dc - d) LIMIT 1; END IF;
 IF retry > 0 THEN RETURN jsonb_build_object('ok',false,'retry_after',retry); END IF;
 INSERT INTO public.face_search_log(user_id,created_at) VALUES(p_user,t);
 RETURN jsonb_build_object('ok',true,'retry_after',0);
END $$;
REVOKE ALL ON FUNCTION public.check_and_log_face_search(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.check_and_log_face_search(uuid) TO service_role;
CREATE OR REPLACE FUNCTION public.delete_my_face_history() RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE u uuid := auth.uid(); BEGIN
 IF u IS NULL THEN RAISE EXCEPTION 'unauthorized'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text,479));
 DELETE FROM public.photo_face_matches WHERE user_id=u;
 DELETE FROM public.face_search_log WHERE user_id=u;
 UPDATE public.biometric_consents SET revoked_at=now() WHERE user_id=u AND revoked_at IS NULL;
END $$;
REVOKE ALL ON FUNCTION public.delete_my_face_history() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.delete_my_face_history() TO authenticated;
-- Serializa a gravação com revogação e remoção administrativa da foto.
CREATE OR REPLACE FUNCTION public.save_face_search_matches(p_user uuid, p_version text, p_matches jsonb) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE item jsonb; photo uuid; BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended(p_user::text,479));
 IF NOT EXISTS (SELECT 1 FROM public.biometric_consents WHERE user_id=p_user AND consent_version=p_version AND revoked_at IS NULL) THEN RETURN false; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(p_matches) ORDER BY value->>'id' LOOP
  photo := (item->>'id')::uuid;
  PERFORM 1 FROM public.event_photos WHERE id=photo AND embedding IS NOT NULL FOR UPDATE;
  IF FOUND THEN
   INSERT INTO public.photo_face_matches(user_id,photo_id,similarity,matched_at)
   VALUES(p_user,photo,(item->>'similarity')::double precision,now())
   ON CONFLICT (user_id,photo_id) DO UPDATE SET similarity=excluded.similarity,matched_at=excluded.matched_at;
  END IF;
 END LOOP;
 RETURN true;
END $$;
REVOKE ALL ON FUNCTION public.save_face_search_matches(uuid,text,jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.save_face_search_matches(uuid,text,jsonb) TO service_role;
CREATE TABLE IF NOT EXISTS public.face_removal_requests (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), photo_id uuid NOT NULL REFERENCES public.event_photos(id) ON DELETE CASCADE,
 admin_id uuid REFERENCES public.users(id) ON DELETE SET NULL, reason text NOT NULL, created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.face_removal_requests ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.face_removal_requests FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.face_removal_requests TO authenticated;
DROP POLICY IF EXISTS face_removal_requests_admin ON public.face_removal_requests;
CREATE POLICY face_removal_requests_admin ON public.face_removal_requests FOR SELECT TO authenticated USING (public.is_admin());
CREATE OR REPLACE FUNCTION public.admin_remove_event_photo_face(p_photo uuid, p_reason text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
 IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'admin_only'; END IF;
 IF nullif(btrim(p_reason),'') IS NULL THEN RAISE EXCEPTION 'reason_required'; END IF;
 -- rejected é um estado de moderação existente; NULL impede busca mesmo se republicada.
 UPDATE public.event_photos SET embedding=NULL, status='rejected' WHERE id=p_photo;
 IF FOUND THEN
  DELETE FROM public.photo_face_matches WHERE photo_id=p_photo;
  INSERT INTO public.face_removal_requests(photo_id,admin_id,reason) VALUES(p_photo,auth.uid(),btrim(p_reason));
 END IF;
END $$;
REVOKE ALL ON FUNCTION public.admin_remove_event_photo_face(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_remove_event_photo_face(uuid,text) TO authenticated;
-- A RPC de comparação deve ser chamada somente pela Edge Function com service role.
DO $$ DECLARE f record; BEGIN FOR f IN SELECT oid::regprocedure AS sig FROM pg_proc WHERE pronamespace='public'::regnamespace AND proname='match_event_photos' LOOP
 EXECUTE format('REVOKE EXECUTE ON FUNCTION %s FROM PUBLIC, anon, authenticated', f.sig);
 EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f.sig);
END LOOP; END $$;
COMMIT;
-- Verificação (executar separadamente):
-- SELECT has_column_privilege('anon','public.event_photos','embedding','SELECT'), has_column_privilege('authenticated','public.event_photos','embedding','SELECT'), has_column_privilege('anon','public.event_photos','image_url','SELECT'); -- false, false, true
-- SELECT conrelid::regclass, confrelid::regclass, confdeltype FROM pg_constraint WHERE contype='f' AND conrelid IN ('public.biometric_consents'::regclass,'public.face_search_log'::regclass,'public.photo_face_matches'::regclass); -- user FK: c
-- Verificar exclusão de usuário em transação revertida, RLS, concorrência, funções e triggers imutáveis de SQL 46.
-- ROLLBACK MANUAL (destrutivo para dados novos; revisar antes de executar):
-- BEGIN;
-- DROP FUNCTION IF EXISTS public.admin_remove_event_photo_face(uuid,text), public.delete_my_face_history(), public.check_and_log_face_search(uuid), public.save_face_search_matches(uuid,text,jsonb);
-- DROP TABLE IF EXISTS public.face_removal_requests, public.face_search_log, public.biometric_consents;
-- DELETE FROM public.app_settings WHERE key IN ('face_search_max_per_hour','face_search_max_per_day');
-- Estado anterior em produção (30/11/2026): anon e authenticated tinham GRANT SELECT só por coluna (todas exceto embedding), nunca na tabela inteira.
-- NÃO restaurar com GRANT SELECT na tabela: exporia embedding. Basta manter os grants por coluna que este script já cria.
-- match_event_photos: restaurar EXECUTE a PUBLIC, anon, authenticated e service_role (snapshot prévio: {=X, postgres=X, anon=X, authenticated=X, service_role=X}).
-- GRANT EXECUTE ON FUNCTION public.match_event_photos(vector,double precision,integer,uuid,uuid,date,uuid,text) TO PUBLIC, anon, authenticated, service_role;
-- COMMIT;
