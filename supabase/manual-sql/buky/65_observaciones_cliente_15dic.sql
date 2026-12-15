-- 65 · Observaciones del cliente (video del 15/12/2026)
-- 1. Envío de Bukys al ranking sin límite diario: el tope de 21 queda solo al juntar Bukys en el entrenamiento.
-- 2. Al aprobar un evento se avisa (in-app y push) a los usuarios de la ciudad del evento.
-- 3. Kit 3buk abierto a quien tenga 100 Bukys encontrados, sin invitación (ajuste kit_requires_invite = false).
-- Reemplaza funciones con CREATE OR REPLACE (conserva permisos) y agrega 1 tipo de aviso y 1 ajuste. No toca datos.

INSERT INTO public.notification_types (kind, label, legacy, audience, description, implemented, push_enabled, email_enabled, in_app_enabled)
VALUES ('event_new_in_city', 'Novo evento na sua cidade', false, 'athlete', 'Um evento foi publicado na sua cidade.', true, true, false, true)
ON CONFLICT (kind) DO NOTHING;

INSERT INTO public.app_settings (key, value) VALUES ('kit_requires_invite', 'false'::jsonb)
ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.buky_ranking_send(p_bukys integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_uid uuid := auth.uid(); v_at timestamptz; v_cycle record; v_target date;
 v_city integer; v_daily integer; v_move jsonb; v_id uuid; v_total integer;
BEGIN
 IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
 IF p_bukys IS NULL OR p_bukys <= 0 THEN RAISE EXCEPTION 'invalid_amount' USING ERRCODE = '22023'; END IF;
 SELECT u.city_code INTO v_city FROM public.users u WHERE u.id = v_uid;
 IF NOT FOUND THEN RAISE EXCEPTION 'user_not_found' USING ERRCODE = 'P0002'; END IF;
 IF v_city IS NULL THEN RAISE EXCEPTION 'city_required' USING ERRCODE = 'P0001'; END IF;
 INSERT INTO public.buky_balances(user_id) VALUES (v_uid) ON CONFLICT (user_id) DO NOTHING;
 PERFORM 1 FROM public.buky_balances b WHERE b.user_id = v_uid FOR UPDATE;
 v_at := clock_timestamp();
 SELECT * INTO v_cycle FROM public.buky_month_cycle(v_at);
 IF v_cycle.state = 'frozen' AND public.buky_setting_text('ranking_permitir_enviar_congelado', 'false') <> 'true' THEN
   RAISE EXCEPTION 'ranking_frozen' USING ERRCODE = 'P0001';
 END IF;
 v_target := CASE WHEN v_cycle.state = 'frozen' THEN (v_cycle.cycle_start + interval '1 month')::date ELSE v_cycle.cycle_start END;
 PERFORM pg_advisory_xact_lock(hashtextextended(v_target::text, 5301));
 -- Se comprueba nuevamente el reloj tras esperar el bloqueo, para no enviar al mes cerrado.
 v_at := clock_timestamp();
 SELECT * INTO v_cycle FROM public.buky_month_cycle(v_at);
 IF v_cycle.state = 'frozen' AND public.buky_setting_text('ranking_permitir_enviar_congelado', 'false') <> 'true' THEN
   RAISE EXCEPTION 'ranking_frozen' USING ERRCODE = 'P0001';
 END IF;
 IF v_target <> (CASE WHEN v_cycle.state = 'frozen' THEN (v_cycle.cycle_start + interval '1 month')::date ELSE v_cycle.cycle_start END)
    OR EXISTS (SELECT 1 FROM public.buky_ranking_cycles c WHERE c.cycle_start = v_target) THEN
   RAISE EXCEPTION 'ranking_cycle_changed' USING ERRCODE = 'P0001';
 END IF;
 -- 65: sin límite diario de envío (pedido del cliente). El saldo disponible es el único tope.
 SELECT coalesce(sum(s.amount), 0)::integer INTO v_daily FROM public.buky_ranking_sends s
 WHERE s.user_id = v_uid AND s.local_day = (v_at AT TIME ZONE public.buky_tz())::date;
 v_move := public.apply_buky_movement(v_uid, 'sent', -p_bukys, 'ranking_month', v_target::text, NULL, 'Ranking mensal');
 INSERT INTO public.buky_ranking_sends(cycle_start, user_id, city_code, amount, local_day, ledger_id, created_at)
 VALUES (v_target, v_uid, v_city, p_bukys, (v_at AT TIME ZONE public.buky_tz())::date, (v_move->>'ledger_id')::bigint, v_at)
 RETURNING id INTO v_id;
 SELECT sum(s.amount)::integer INTO v_total FROM public.buky_ranking_sends s WHERE s.cycle_start = v_target AND s.user_id = v_uid;
 RETURN jsonb_build_object('send_id', v_id, 'cycle_start', v_target, 'sent', p_bukys,
   'total_sent', v_total, 'sent_today', v_daily + p_bukys, 'daily_limit', NULL, 'balance', (v_move->>'balance')::integer);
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
  v_user uuid;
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
    -- 65: aviso a los usuarios de la ciudad del evento (sin el organizador). notify_event evita duplicados.
    IF v_event.city_code IS NOT NULL THEN
      FOR v_user IN SELECT u.id FROM public.users u
                    WHERE u.city_code = v_event.city_code AND u.id <> v_event.creator_id LOOP
        PERFORM public.notify_event(v_user, 'event_new_in_city', p_event::text, 'Novo evento na sua cidade',
          v_event.title || ' · ' || pg_catalog.to_char(v_event.starts_at AT TIME ZONE public.buky_tz(), 'DD/MM "às" HH24:MI'));
      END LOOP;
    END IF;
  ELSE
    IF p_reason IS NULL OR pg_catalog.btrim(p_reason) = '' THEN RAISE EXCEPTION 'reason_required'; END IF;
    UPDATE public.buky_events SET status = 'rejected', reject_reason = pg_catalog.btrim(p_reason),
      updated_at = pg_catalog.now() WHERE id = p_event RETURNING * INTO v_event;
    PERFORM public.notify_event(v_event.creator_id, 'event_rejected', p_event::text, 'Evento recusado',
      'Seu evento foi recusado. Motivo: ' || v_event.reject_reason);
  END IF;
  RETURN pg_catalog.jsonb_build_object('id', v_event.id, 'status', v_event.status);
END $function$;


CREATE OR REPLACE FUNCTION public.buky_kit_status()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE u uuid:=auth.uid(); m date:=date_trunc('month',now() AT TIME ZONE public.buky_tz())::date; n integer; k public.buky_kit_participations;
BEGIN
 IF u IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE='42501'; END IF;
 SELECT coalesce((SELECT b.found_total FROM public.buky_balances b WHERE b.user_id=u),0) INTO n;
 SELECT * INTO k FROM public.buky_kit_participations x WHERE x.user_id=u AND x.cycle_start=m;
 RETURN jsonb_build_object('cycle_start',m,'found_total',n,'minimum',100,
   -- 65: sin invitación cuando kit_requires_invite es false (por defecto).
   'invited', public.buky_setting_text('kit_requires_invite','false') <> 'true'
              OR EXISTS(SELECT 1 FROM public.buky_admin_kit_invites i WHERE i.user_id=u AND i.cycle_start=m),
   'participation_id',k.participation_id,
   'campaign_id',(SELECT p.campaign_id FROM public.participations p WHERE p.id=k.participation_id));
END $function$;

CREATE OR REPLACE FUNCTION public.buky_kit_begin(p_campaign_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE u uuid:=auth.uid(); m date:=date_trunc('month',now() AT TIME ZONE public.buky_tz())::date; v_id uuid; k public.buky_kit_participations;
BEGIN
 IF u IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(u::text||':'||m::text,5501));
 IF coalesce((SELECT b.found_total FROM public.buky_balances b WHERE b.user_id=u),0)<100 THEN RAISE EXCEPTION 'kit_min_found' USING ERRCODE='P0001'; END IF;
 -- 65: la invitación solo se exige si kit_requires_invite es true.
 IF public.buky_setting_text('kit_requires_invite','false') = 'true'
    AND NOT EXISTS(SELECT 1 FROM public.buky_admin_kit_invites i WHERE i.user_id=u AND i.cycle_start=m) THEN
   RAISE EXCEPTION 'kit_not_invited' USING ERRCODE='P0001';
 END IF;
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
END $function$;
