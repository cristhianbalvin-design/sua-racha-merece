-- Paso 54: administración del ranking mensual. Aplicar después de 52 y 53.
-- Reejecutable; no borra ni altera resultados históricos de campañas.
-- Las RPC son SECURITY DEFINER, verifican is_admin() y solo conceden acceso autenticado.
-- Cupón no acumulativo = una copia vigente por usuario Y cupón, igual que el paso 49;
-- respeta ciudad, disponibilidad, stock, límite mensual y horas del código.
-- Kit: invitación informativa por ciclo mensual; no crea participación en campañas.
-- Patrocinio: usa la edición abierta vigente del paso 50 y su invitación del paso 51.
-- Premium manual: activar usa admin_grant_premium (12 meses, pago manual aprobado y
-- bono de cartera del paso 38). Desactivar solo revierte la activación creada aquí
-- si su fecha no cambió; nunca modifica un Premium pagado o extendido posteriormente.
-- El bono ya acreditado no se retira al desactivar; queda constancia en la auditoría.
BEGIN;

CREATE TABLE IF NOT EXISTS public.buky_admin_coupon_assignments (
 download_id uuid PRIMARY KEY REFERENCES public.buky_coupon_downloads(id),
 admin_id uuid NOT NULL REFERENCES public.users(id), note text, created_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE IF NOT EXISTS public.buky_admin_manual_premium (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), user_id uuid NOT NULL REFERENCES public.users(id),
 grant_id uuid NOT NULL UNIQUE REFERENCES public.manual_premium_grants(id),
 admin_id uuid NOT NULL REFERENCES public.users(id), granted_until timestamptz NOT NULL,
 revoked_at timestamptz, revoked_by uuid REFERENCES public.users(id), created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS buky_admin_manual_premium_active_idx ON public.buky_admin_manual_premium(user_id) WHERE revoked_at IS NULL;
CREATE TABLE IF NOT EXISTS public.buky_admin_kit_invites (
 cycle_start date NOT NULL, user_id uuid NOT NULL REFERENCES public.users(id),
 invited_by uuid NOT NULL REFERENCES public.users(id), invited_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(cycle_start, user_id), CHECK (extract(day FROM cycle_start) = 1)
);
ALTER TABLE public.buky_admin_coupon_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_admin_manual_premium ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_admin_kit_invites ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.buky_admin_coupon_assignments, public.buky_admin_manual_premium, public.buky_admin_kit_invites FROM PUBLIC, anon, authenticated;

INSERT INTO public.notification_types(kind, label, description, audience, in_app_enabled, email_enabled, push_enabled, legacy, implemented) VALUES
 ('buky_admin_coupon_assigned', 'Cupom atribuído', 'Um cupom foi atribuído ao atleta.', 'athlete', true, false, false, false, true),
 ('buky_kit_invite', 'Convite para Kit 3buk', 'Convite informativo para o Kit 3buk.', 'athlete', true, true, false, false, true)
ON CONFLICT (kind) DO NOTHING;

-- La ciudad muestra todos los grupos, con posición dentro de cada ciudad.
-- Ciclos cerrados usan la instantánea; abiertos usan el cálculo de 53.
CREATE OR REPLACE FUNCTION public.buky_admin_ranking_table(p_scope text DEFAULT 'brazil', p_cycle date DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_month date := date_trunc('month', coalesce(p_cycle, (now() AT TIME ZONE public.buky_tz())::date)::timestamp)::date;
 v_close timestamptz; v_rows jsonb;
BEGIN
 IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 IF p_scope IS NULL OR p_scope NOT IN ('city','brazil') THEN RAISE EXCEPTION 'invalid_scope' USING ERRCODE='22023'; END IF;
 v_close := (((v_month + interval '1 month - 1 day')::date + public.buky_setting_text('ranking_close_time','12:00')::time) AT TIME ZONE public.buky_tz());
 WITH source AS (
   SELECT r.user_id, r.city_code, r.bukys, r.days_done, r.month_days, r.multiplier, r.score, r.first_sent_at, r.premium
   FROM public.buky_ranking_results r WHERE r.cycle_start=v_month
   UNION ALL
   SELECT c.* FROM public.buky_ranking_candidates(v_month, least(now(), v_close)) c
   WHERE NOT EXISTS (SELECT 1 FROM public.buky_ranking_cycles z WHERE z.cycle_start=v_month)
 ), ranked AS (
   SELECT s.*, CASE WHEN p_scope='city' THEN row_number() OVER (PARTITION BY s.city_code ORDER BY s.score DESC,s.days_done DESC,s.first_sent_at,s.user_id)
     ELSE row_number() OVER (ORDER BY s.score DESC,s.days_done DESC,s.first_sent_at,s.user_id) END AS pos
   FROM source s
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('user_id',r.user_id,'pos',r.pos,'name',u.name,'nickname',u.nickname,
   'city_code',r.city_code,'city',c.name,'email',u.email,'phone',u.phone,'score',r.score,'bukys',r.bukys,
   'days_done',r.days_done,'month_days',r.month_days,'multiplier',r.multiplier,'premium',public.user_is_premium(r.user_id),'top3',r.pos<=3)
   ORDER BY CASE WHEN p_scope='city' THEN c.name ELSE NULL END, r.pos, r.user_id), '[]'::jsonb)
 INTO v_rows FROM ranked r JOIN public.users u ON u.id=r.user_id LEFT JOIN public.br_cities c ON c.code=r.city_code;
 RETURN v_rows;
END $$;

-- Busca acotada, incluyendo usuarios sin envíos. Los comodines del texto son literales.
CREATE OR REPLACE FUNCTION public.buky_admin_search_users(p_q text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE q text := trim(coalesce(p_q,''));
BEGIN
 IF NOT coalesce(public.is_admin(), false) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 IF char_length(q)<2 THEN RETURN '[]'::jsonb; END IF;
 RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('user_id',x.id,'name',x.name,'nickname',x.nickname,'email',x.email,
   'phone',x.phone,'city_code',x.city_code,'city',x.city_name,'premium',public.user_is_premium(x.id),
   'found_total',coalesce(x.found_total,0)) ORDER BY x.name,x.id)
 FROM (SELECT u.id,u.name,u.nickname,u.email,u.phone,u.city_code,c.name AS city_name,b.found_total
   FROM public.users u LEFT JOIN public.br_cities c ON c.code=u.city_code LEFT JOIN public.buky_balances b ON b.user_id=u.id
   WHERE position(lower(q) IN lower(coalesce(u.name,'')))>0 OR position(lower(q) IN lower(coalesce(u.nickname,'')))>0
      OR position(lower(q) IN lower(coalesce(u.email,'')))>0 OR position(q IN coalesce(u.phone,''))>0
   ORDER BY u.name,u.id LIMIT 50) x), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.buky_admin_assign_coupon(p_user uuid, p_coupon uuid, p_note text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE c public.buky_partner_coupons; d public.buky_coupon_downloads; v_city integer;
 v_today date := (now() AT TIME ZONE public.buky_tz())::date; v_month date := date_trunc('month',v_today::timestamp)::date;
 v_used integer; v_exp timestamptz; v_hours integer; v_try integer:=0;
BEGIN
 IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 SELECT * INTO c FROM public.buky_partner_coupons WHERE id=p_coupon FOR UPDATE;
 IF NOT FOUND OR NOT c.active OR NOT EXISTS (SELECT 1 FROM public.buky_sponsors s WHERE s.id=c.sponsor_id AND s.active) THEN RAISE EXCEPTION 'coupon_not_found'; END IF;
 IF (c.valid_from IS NOT NULL AND c.valid_from>v_today) OR (c.valid_until IS NOT NULL AND c.valid_until<v_today) THEN RAISE EXCEPTION 'coupon_unavailable'; END IF;
 SELECT u.city_code INTO v_city FROM public.users u WHERE u.id=p_user;
 IF NOT FOUND THEN RAISE EXCEPTION 'user_not_found'; END IF;
 IF c.kind='physical' AND c.city_code IS DISTINCT FROM v_city THEN RAISE EXCEPTION 'coupon_other_city'; END IF;
 SELECT * INTO d FROM public.buky_coupon_downloads x WHERE x.coupon_id=c.id AND x.user_id=p_user AND x.redeemed_at IS NULL AND x.expires_at>now() ORDER BY x.downloaded_at DESC LIMIT 1;
 IF FOUND THEN RETURN jsonb_build_object('duplicate',true,'download_id',d.id,'expires_at',d.expires_at); END IF;
 SELECT count(*) INTO v_used FROM public.buky_coupon_downloads x WHERE x.coupon_id=c.id AND x.user_id=p_user AND (x.downloaded_at AT TIME ZONE public.buky_tz())::date>=v_month;
 IF v_used>=c.monthly_limit THEN RAISE EXCEPTION 'monthly_limit_reached'; END IF;
 IF public.buky_coupon_stock_left(c.id) IS NOT NULL AND public.buky_coupon_stock_left(c.id)<=0 THEN RAISE EXCEPTION 'out_of_stock'; END IF;
 v_hours:=coalesce(c.code_hours,public.buky_setting_num('coupon_code_hours',48)::integer);
 v_exp:=now()+make_interval(hours=>v_hours);
 IF c.valid_until IS NOT NULL THEN v_exp:=least(v_exp,((c.valid_until+1)::timestamp AT TIME ZONE public.buky_tz())); END IF;
 LOOP
   v_try:=v_try+1;
   BEGIN
     INSERT INTO public.buky_coupon_downloads(coupon_id,user_id,code,token,expires_at)
     VALUES(c.id,p_user,public.buky_coupon_new_code(),encode(extensions.gen_random_bytes(24),'hex'),v_exp) RETURNING * INTO d;
     EXIT;
   EXCEPTION WHEN unique_violation THEN IF v_try>=8 THEN RAISE EXCEPTION 'code_generation_failed'; END IF;
   END;
 END LOOP;
 INSERT INTO public.buky_admin_coupon_assignments(download_id,admin_id,note) VALUES(d.id,auth.uid(),nullif(trim(p_note),''));
 PERFORM public.notify_event(p_user,'buky_admin_coupon_assigned','admin-coupon:'||d.id::text,'Você recebeu um cupom!',
   'O cupom "'||c.title||'" está disponível no app. Confira sua validade.');
 RETURN jsonb_build_object('duplicate',false,'download_id',d.id,'expires_at',d.expires_at);
END $$;

-- Solo puede deshacerse la concesión creada por esta RPC sin extender ni revocar
-- pagos posteriores. No se simula un reembolso ni se retira saldo de cartera.
CREATE OR REPLACE FUNCTION public.buky_admin_set_manual_premium(p_user uuid, p_on boolean)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE u public.users; g public.buky_admin_manual_premium; v_grant uuid; v_result jsonb; v_until timestamptz;
BEGIN
 IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 IF p_on IS NULL THEN RAISE EXCEPTION 'invalid_state'; END IF;
 SELECT * INTO u FROM public.users WHERE id=p_user FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'user_not_found'; END IF;
 SELECT * INTO g FROM public.buky_admin_manual_premium WHERE user_id=p_user AND revoked_at IS NULL FOR UPDATE;
 IF p_on THEN
   IF public.user_is_premium(p_user) THEN RETURN jsonb_build_object('changed',false,'premium',true); END IF;
   IF g.id IS NOT NULL THEN UPDATE public.buky_admin_manual_premium SET revoked_at=now(),revoked_by=auth.uid() WHERE id=g.id; END IF;
   v_result:=public.admin_grant_premium(p_user,12,'Ranking mensal - ativação manual');
   SELECT id INTO v_grant FROM public.manual_premium_grants WHERE user_id=p_user AND admin_id=auth.uid() ORDER BY created_at DESC,id DESC LIMIT 1;
   SELECT premium_until INTO v_until FROM public.users WHERE id=p_user;
   INSERT INTO public.buky_admin_manual_premium(user_id,grant_id,admin_id,granted_until) VALUES(p_user,v_grant,auth.uid(),v_until);
   RETURN jsonb_build_object('changed',true,'premium',true,'premium_until',v_until,'payment',v_result);
 END IF;
 IF NOT public.user_is_premium(p_user) THEN RETURN jsonb_build_object('changed',false,'premium',false); END IF;
 IF g.id IS NULL OR u.premium_until IS DISTINCT FROM g.granted_until THEN RAISE EXCEPTION 'premium_not_managed_or_extended'; END IF;
 UPDATE public.users SET plan='Freemium',premium_until=now() WHERE id=p_user;
 UPDATE public.buky_admin_manual_premium SET revoked_at=now(),revoked_by=auth.uid() WHERE id=g.id;
 RETURN jsonb_build_object('changed',true,'premium',false);
END $$;

CREATE OR REPLACE FUNCTION public.buky_admin_invite_sponsorship(p_user uuid, p_kind text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_month date := date_trunc('month',now() AT TIME ZONE public.buky_tz())::date; v_edition uuid; v_created boolean;
BEGIN
 IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 IF p_kind IS NULL OR p_kind NOT IN ('kit','patrocinio') THEN RAISE EXCEPTION 'invalid_kind'; END IF;
 PERFORM 1 FROM public.users WHERE id=p_user;
 IF NOT FOUND THEN RAISE EXCEPTION 'user_not_found'; END IF;
 IF p_kind='kit' THEN
   IF coalesce((SELECT b.found_total FROM public.buky_balances b WHERE b.user_id=p_user),0)<100 THEN RAISE EXCEPTION 'kit_min_found'; END IF;
   INSERT INTO public.buky_admin_kit_invites(cycle_start,user_id,invited_by) VALUES(v_month,p_user,auth.uid()) ON CONFLICT DO NOTHING;
   v_created:=FOUND;
   IF v_created THEN PERFORM public.notify_event(p_user,'buky_kit_invite','kit-invite:'||v_month::text,
     'Convite para o Kit 3buk','Você recebeu um convite para o Kit 3buk. Confira as informações no app.'); END IF;
   RETURN jsonb_build_object('created',v_created,'cycle_start',v_month);
 END IF;
 IF NOT coalesce(public.user_is_premium(p_user),false) THEN RAISE EXCEPTION 'premium_required'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_user::text, 5401));
 SELECT e.id INTO v_edition FROM public.buky_sponsorship_editions e WHERE e.status='open'
   AND (now() AT TIME ZONE public.buky_tz())::date BETWEEN e.starts_on AND e.ends_on ORDER BY e.starts_on DESC,e.id LIMIT 1;
 IF v_edition IS NULL THEN RAISE EXCEPTION 'no_open_edition'; END IF;
 SELECT NOT EXISTS(SELECT 1 FROM public.buky_sponsorship_invites i WHERE i.edition_id=v_edition AND i.user_id=p_user) INTO v_created;
 PERFORM public.admin_buky_sponsorship_invite(v_edition,p_user,true);
 RETURN jsonb_build_object('created',v_created,'edition_id',v_edition);
END $$;

CREATE OR REPLACE FUNCTION public.buky_admin_list_invitations(p_kind text)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 IF p_kind IS NULL OR p_kind NOT IN ('kit','patrocinio') THEN RAISE EXCEPTION 'invalid_kind'; END IF;
 RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('user_id',x.user_id,'name',u.name,'nickname',u.nickname,'email',u.email,
   'phone',u.phone,'cycle_start',x.cycle_start,'edition_name',x.edition_name,'invited_at',x.invited_at) ORDER BY x.invited_at DESC)
 FROM (
   SELECT i.user_id,i.cycle_start,NULL::text AS edition_name,i.invited_at FROM public.buky_admin_kit_invites i WHERE p_kind='kit'
   UNION ALL
   SELECT i.user_id,NULL::date,e.name,i.invited_at FROM public.buky_sponsorship_invites i JOIN public.buky_sponsorship_editions e ON e.id=i.edition_id WHERE p_kind='patrocinio'
 ) x JOIN public.users u ON u.id=x.user_id),'[]'::jsonb);
END $$;

REVOKE ALL ON FUNCTION public.buky_admin_ranking_table(text,date), public.buky_admin_search_users(text),
 public.buky_admin_assign_coupon(uuid,uuid,text), public.buky_admin_set_manual_premium(uuid,boolean),
 public.buky_admin_invite_sponsorship(uuid,text), public.buky_admin_list_invitations(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_admin_ranking_table(text,date), public.buky_admin_search_users(text),
 public.buky_admin_assign_coupon(uuid,uuid,text), public.buky_admin_set_manual_premium(uuid,boolean),
 public.buky_admin_invite_sponsorship(uuid,text), public.buky_admin_list_invitations(text) TO authenticated, service_role;
COMMIT;
