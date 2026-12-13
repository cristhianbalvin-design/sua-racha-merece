-- Paso 57: ajustes de patrocinio, cupones y cierre mensual.
BEGIN;
INSERT INTO public.app_settings(key,value,description) VALUES
 ('sponsor3buk_requires_premium','false'::jsonb,'Exigir Premium para el Patrocinio 3buk'),
 ('admin_coupon_days','15'::jsonb,'Días de vigencia de cupones asignados por administrador'),
 ('ranking_reset_saldo_al_cerrar','true'::jsonb,'Reiniciar saldo al cierre del ranking mensual')
ON CONFLICT (key) DO NOTHING;

CREATE TABLE IF NOT EXISTS public.buky_ranking_resets (
 cycle_start date NOT NULL, user_id uuid NOT NULL REFERENCES public.users(id),
 amount integer NOT NULL CHECK (amount > 0), ledger_id bigint UNIQUE REFERENCES public.buky_ledger(id),
 created_at timestamptz DEFAULT now(), PRIMARY KEY(cycle_start,user_id)
);
ALTER TABLE public.buky_ranking_resets ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.buky_ranking_resets FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.buky_sponsor_requires_premium()
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 SELECT coalesce((SELECT value = 'true'::jsonb FROM public.app_settings WHERE key='sponsor3buk_requires_premium'), false)
$$;
REVOKE ALL ON FUNCTION public.buky_sponsor_requires_premium() FROM PUBLIC, anon, authenticated;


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
  v_state := CASE WHEN public.buky_sponsor_requires_premium() AND NOT coalesce(v_premium, false) THEN 'locked_free'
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

CREATE OR REPLACE FUNCTION public.buky_sponsorship_premium_guard(p_edition_id uuid, p_uid uuid)
RETURNS public.buky_sponsorship_editions LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_today date := (now() AT TIME ZONE public.buky_tz())::date; e public.buky_sponsorship_editions;
BEGIN
  IF p_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
  IF public.buky_sponsor_requires_premium() AND NOT coalesce(public.user_is_premium(p_uid),false) THEN RAISE EXCEPTION 'premium_required' USING ERRCODE = 'P0001'; END IF;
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
    IF public.buky_sponsor_requires_premium() AND NOT coalesce(public.user_is_premium(p_user_id),false) THEN RAISE EXCEPTION 'premium_required' USING ERRCODE = 'P0001'; END IF;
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
    WHERE NOT public.buky_sponsor_requires_premium() OR public.user_is_premium(u.id)
    ORDER BY h.total DESC, u.id
    LIMIT least(greatest(coalesce(p_limit, 50), 1), 200) OFFSET greatest(coalesce(p_offset, 0), 0)) q), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.admin_buky_sponsorship_edition_save(p_id uuid,p_name text,p_starts_on date,p_ends_on date,p_status text)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_id uuid; v_n numeric := public.buky_setting_num('sponsor3buk_editions_per_year', 4); v_months integer; v_period date; v_period_end date;
BEGIN
 IF NOT coalesce(public.is_admin(),false) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
 IF p_starts_on IS NULL OR p_ends_on IS NULL OR p_ends_on<=p_starts_on OR p_status IS NULL OR p_status NOT IN ('open','closed') THEN RAISE EXCEPTION 'invalid_period' USING ERRCODE='22023'; END IF;
 IF v_n IS NULL OR v_n NOT IN (1,2,3,4,6,12) THEN v_n := 4; END IF;
 v_months := 12 / v_n::integer;
 v_period := (date_trunc('year', p_starts_on::timestamp) + make_interval(months => ((extract(month FROM p_starts_on)::integer - 1) / v_months) * v_months))::date;
 v_period_end := (v_period + make_interval(months => v_months))::date;
 IF p_ends_on >= v_period_end THEN RAISE EXCEPTION 'edition_not_in_period' USING ERRCODE='22023'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(v_period::text,5502));
 IF EXISTS (SELECT 1 FROM public.buky_sponsorship_editions e WHERE e.id IS DISTINCT FROM p_id AND e.starts_on < v_period_end AND e.ends_on >= v_period) THEN RAISE EXCEPTION 'edition_limit_reached' USING ERRCODE='P0001'; END IF;
 IF p_id IS NULL THEN
   INSERT INTO public.buky_sponsorship_editions(name,starts_on,ends_on,status) VALUES(trim(p_name),p_starts_on,p_ends_on,p_status) RETURNING id INTO v_id;
 ELSE
   UPDATE public.buky_sponsorship_editions SET name=trim(p_name),starts_on=p_starts_on,ends_on=p_ends_on,status=p_status WHERE id=p_id RETURNING id INTO v_id;
   IF v_id IS NULL THEN RAISE EXCEPTION 'edition_not_found' USING ERRCODE='P0002'; END IF;
 END IF;
 RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION public.buky_admin_assign_coupon(p_user uuid, p_coupon uuid, p_note text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE c public.buky_partner_coupons; d public.buky_coupon_downloads; v_city integer;
 v_today date := (now() AT TIME ZONE public.buky_tz())::date; v_month date := date_trunc('month',v_today::timestamp)::date;
 v_used integer; v_exp timestamptz; v_days integer; v_try integer:=0;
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
 v_days:=greatest(1,public.buky_setting_num('admin_coupon_days',15)::integer);
 v_exp:=now()+make_interval(days=>v_days);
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
 IF public.buky_sponsor_requires_premium() AND NOT coalesce(public.user_is_premium(p_user),false) THEN RAISE EXCEPTION 'premium_required'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_user::text, 5401));
 SELECT e.id INTO v_edition FROM public.buky_sponsorship_editions e WHERE e.status='open'
   AND (now() AT TIME ZONE public.buky_tz())::date BETWEEN e.starts_on AND e.ends_on ORDER BY e.starts_on DESC,e.id LIMIT 1;
 IF v_edition IS NULL THEN RAISE EXCEPTION 'no_open_edition'; END IF;
 SELECT NOT EXISTS(SELECT 1 FROM public.buky_sponsorship_invites i WHERE i.edition_id=v_edition AND i.user_id=p_user) INTO v_created;
 PERFORM public.admin_buky_sponsorship_invite(v_edition,p_user,true);
 RETURN jsonb_build_object('created',v_created,'edition_id',v_edition);
END $$;

CREATE OR REPLACE FUNCTION public.buky_ranking_close_month(p_month date, p_now timestamptz)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
 v_month date := date_trunc('month', p_month::timestamp)::date;
 v_end date := (v_month + interval '1 month - 1 day')::date;
 v_close timestamptz := (v_end + public.buky_setting_text('ranking_close_time', '12:00')::time) AT TIME ZONE public.buky_tz();
 v_mode text := public.buky_setting_text('ranking_top3_notifica', 'top3'); v_count integer; r record;
 v_balance integer; v_at_close integer; v_amount integer; v_mov jsonb; v_reset_count integer := 0; v_reset_sum bigint := 0;
BEGIN
 IF p_now < v_close THEN RETURN jsonb_build_object('closed', false, 'reason', 'not_due'); END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(v_month::text, 5301));
 INSERT INTO public.buky_ranking_cycles(cycle_start, cycle_end, closes_at, closed_at)
 VALUES (v_month, v_end, v_close, p_now) ON CONFLICT (cycle_start) DO NOTHING;
 IF NOT FOUND THEN RETURN jsonb_build_object('closed', false, 'reason', 'already_closed'); END IF;
 WITH candidates AS (SELECT * FROM public.buky_ranking_candidates(v_month, v_close)),
 ranked AS (
   SELECT c.*, row_number() OVER (PARTITION BY c.city_code ORDER BY c.score DESC, c.days_done DESC, c.first_sent_at, c.user_id)::integer AS city_pos,
     row_number() OVER (ORDER BY c.score DESC, c.days_done DESC, c.first_sent_at, c.user_id)::integer AS brazil_pos
   FROM candidates c
 )
 INSERT INTO public.buky_ranking_results(cycle_start, user_id, city_code, bukys, days_done, month_days,
   multiplier, score, city_position, brazil_position, premium, first_sent_at)
 SELECT v_month, x.user_id, x.city_code, x.bukys, x.days_done, x.month_days,
   x.multiplier, x.score, x.city_pos, x.brazil_pos, x.premium, x.first_sent_at FROM ranked x;
 GET DIAGNOSTICS v_count = ROW_COUNT;
 INSERT INTO public.buky_ranking_announcements(cycle_start, scope, city_code, position, user_id, bukys, score, multiplier, days_done, premium)
 SELECT v_month, 'city', x.city_code, x.city_position, x.user_id, x.bukys, x.score, x.multiplier, x.days_done, x.premium
 FROM public.buky_ranking_results x WHERE x.cycle_start = v_month AND x.city_position <= 3
 UNION ALL
 SELECT v_month, 'brazil', NULL, x.brazil_position, x.user_id, x.bukys, x.score, x.multiplier, x.days_done, x.premium
 FROM public.buky_ranking_results x WHERE x.cycle_start = v_month AND x.brazil_position <= 3;
 IF coalesce((SELECT value = 'true'::jsonb FROM public.app_settings WHERE key='ranking_reset_saldo_al_cerrar'), true) THEN
   FOR r IN SELECT b.user_id FROM public.buky_balances b WHERE b.balance > 0 ORDER BY b.user_id LOOP
     SELECT b.balance INTO v_balance FROM public.buky_balances b WHERE b.user_id=r.user_id FOR UPDATE;
     SELECT coalesce((SELECT l.balance_after FROM public.buky_ledger l WHERE l.user_id=r.user_id AND l.created_at <= v_close ORDER BY l.created_at DESC, l.id DESC LIMIT 1), 0) INTO v_at_close;
     v_amount := least(v_balance, v_at_close);
     IF v_amount > 0 THEN
       v_mov := public.apply_buky_movement(r.user_id,'adjust',-v_amount,'ranking_reset',v_month::text,
         'ranking_reset:'||v_month::text||':'||r.user_id::text,'Zerados · fim do ranking mensal');
       INSERT INTO public.buky_ranking_resets(cycle_start,user_id,amount,ledger_id)
       VALUES(v_month,r.user_id,v_amount,(v_mov->>'ledger_id')::bigint);
       v_reset_count := v_reset_count + 1;
       v_reset_sum := v_reset_sum + v_amount;
     END IF;
   END LOOP;
 END IF;
 IF v_mode = 'todos' THEN
   FOR r IN SELECT u.id FROM public.users u LOOP
     PERFORM public.notify_event(r.id, 'ranking_top3_announced', 'ranking-top3:' || v_month::text,
       'Ranking mensal encerrado', 'O top 3 da sua cidade e do Brasil já está disponível no ranking.');
   END LOOP;
 ELSIF v_mode = 'top3' THEN
   FOR r IN SELECT DISTINCT a.user_id AS id FROM public.buky_ranking_announcements a WHERE a.cycle_start = v_month LOOP
     PERFORM public.notify_event(r.id, 'ranking_top3_announced', 'ranking-top3:' || v_month::text,
       'Você está no top 3!', 'Confira o resultado do ranking mensal da sua cidade e do Brasil no app.');
   END LOOP;
 END IF;
 RETURN jsonb_build_object('closed', true, 'cycle_start', v_month, 'participants', v_count, 'balances_reset', v_reset_count, 'balances_reset_total', v_reset_sum);
END $$;

REVOKE ALL ON FUNCTION public.buky_sponsorship_premium_guard(uuid,uuid), public.buky_ranking_close_month(date,timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.buky_sponsorship_premium_status(), public.admin_buky_sponsorship_invite(uuid,uuid,boolean),
 public.admin_buky_sponsorship_candidates(uuid,integer,integer), public.admin_buky_sponsorship_edition_save(uuid,text,date,date,text),
 public.buky_admin_assign_coupon(uuid,uuid,text), public.buky_admin_invite_sponsorship(uuid,text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_sponsorship_premium_status(), public.admin_buky_sponsorship_invite(uuid,uuid,boolean),
 public.admin_buky_sponsorship_candidates(uuid,integer,integer), public.admin_buky_sponsorship_edition_save(uuid,text,date,date,text),
 public.buky_admin_assign_coupon(uuid,uuid,text), public.buky_admin_invite_sponsorship(uuid,text) TO authenticated, service_role;
COMMIT;
