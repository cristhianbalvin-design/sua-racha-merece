-- Paso 51 (05/12/2026): pendientes del cierre. Re-ejecutable.
--  · RLS activado en notification_event_keys (tabla interna: sin políticas, solo funciones SECURITY DEFINER y service_role).
--  · Línea de tiempo del Kit 3buk en 5 etapas, marcada a mano por el admin (campaigns.kit_stage).
--  · Avisos: invitación al Patrocínio 3buk y cambio de etapa del Kit 3buk.
BEGIN;

ALTER TABLE public.notification_event_keys ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.notification_event_keys FROM PUBLIC, anon, authenticated;

INSERT INTO public.notification_types(kind, label, description, audience, in_app_enabled, email_enabled, push_enabled, legacy, implemented) VALUES
 ('buky_sponsorship_invite', 'Convite Patrocínio 3buk', 'Convite para participar de uma edição do Patrocínio 3buk.', 'athlete', true, true, true, false, true),
 ('buky_kit_stage', 'Etapa do Kit 3buk', 'Mudança de etapa de uma campanha do Kit 3buk em que o atleta participa.', 'athlete', true, false, true, false, true)
ON CONFLICT (kind) DO NOTHING;

-- Etapas: inicio → encerramento → avaliacao → ganhador → enviando. Las campañas que ya habían terminado
-- antes de crear la columna arrancan en 'encerramento'; el admin las ajusta a mano.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'campaigns' AND column_name = 'kit_stage') THEN
    ALTER TABLE public.campaigns ADD COLUMN kit_stage text NOT NULL DEFAULT 'inicio'
      CHECK (kit_stage IN ('inicio', 'encerramento', 'avaliacao', 'ganhador', 'enviando'));
    UPDATE public.campaigns SET kit_stage = 'encerramento' WHERE end_date < (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.buky_kit_stage_order(p_stage text)
RETURNS integer LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
  SELECT CASE p_stage WHEN 'inicio' THEN 1 WHEN 'encerramento' THEN 2 WHEN 'avaliacao' THEN 3 WHEN 'ganhador' THEN 4 WHEN 'enviando' THEN 5 END
$$;

-- Línea de tiempo que ve el atleta
CREATE OR REPLACE FUNCTION public.buky_kit_timeline(p_campaign_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_uid uuid := auth.uid(); c public.campaigns;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
  SELECT * INTO c FROM public.campaigns WHERE id = p_campaign_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'campaign_not_found' USING ERRCODE = 'P0002'; END IF;
  RETURN jsonb_build_object('campaign_id', c.id, 'stage', c.kit_stage, 'stage_index', public.buky_kit_stage_order(c.kit_stage),
    'stages', jsonb_build_array('inicio', 'encerramento', 'avaliacao', 'ganhador', 'enviando'),
    'participating', EXISTS (SELECT 1 FROM public.participations p WHERE p.campaign_id = c.id AND p.user_id = v_uid),
    'start_date', c.start_date, 'end_date', c.end_date);
END $$;

-- El admin marca la etapa. Al avanzar, avisa a quienes participan (idempotente por campaña y etapa).
CREATE OR REPLACE FUNCTION public.admin_set_campaign_kit_stage(p_campaign_id uuid, p_stage text, p_notify boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE c public.campaigns; v_old text; v_msg text; v_title text; v_n integer := 0; r record;
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  IF public.buky_kit_stage_order(p_stage) IS NULL THEN RAISE EXCEPTION 'invalid_stage' USING ERRCODE = '22023'; END IF;
  SELECT * INTO c FROM public.campaigns WHERE id = p_campaign_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'campaign_not_found' USING ERRCODE = 'P0002'; END IF;
  v_old := c.kit_stage;
  UPDATE public.campaigns SET kit_stage = p_stage WHERE id = p_campaign_id;
  IF coalesce(p_notify, true) AND public.buky_kit_stage_order(p_stage) > public.buky_kit_stage_order(v_old) AND p_stage <> 'inicio' THEN
    v_title := CASE p_stage WHEN 'encerramento' THEN 'Kit 3buk encerrado' WHEN 'avaliacao' THEN 'Kit 3buk em avaliação'
                            WHEN 'ganhador' THEN 'Ganhador do Kit 3buk definido' ELSE 'Kit 3buk a caminho' END;
    v_msg := CASE p_stage
      WHEN 'encerramento' THEN 'As participações do Kit 3buk "' || coalesce(c.name, c.sport) || '" foram encerradas.'
      WHEN 'avaliacao' THEN 'Estamos avaliando as participações do Kit 3buk "' || coalesce(c.name, c.sport) || '".'
      WHEN 'ganhador' THEN 'O ganhador do Kit 3buk "' || coalesce(c.name, c.sport) || '" foi definido. Abra o app para ver.'
      ELSE 'O prêmio do Kit 3buk "' || coalesce(c.name, c.sport) || '" está sendo enviado.' END;
    FOR r IN SELECT DISTINCT user_id FROM public.participations WHERE campaign_id = p_campaign_id LOOP
      PERFORM public.notify_event(r.user_id, 'buky_kit_stage', 'kit-stage:' || p_campaign_id || ':' || p_stage, v_title, v_msg);
      v_n := v_n + 1;
    END LOOP;
  END IF;
  RETURN jsonb_build_object('campaign_id', p_campaign_id, 'stage', p_stage, 'previous', v_old, 'notified', v_n);
END $$;

-- Invitación al Patrocínio 3buk: igual que el paso 50, y avisa (campana, correo y push) al invitar por primera vez.
CREATE OR REPLACE FUNCTION public.admin_buky_sponsorship_invite(p_edition_id uuid, p_user_id uuid, p_invited boolean DEFAULT true)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE e public.buky_sponsorship_editions;
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  SELECT * INTO e FROM public.buky_sponsorship_editions WHERE id = p_edition_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'edition_not_found' USING ERRCODE = 'P0002'; END IF;
  IF coalesce(p_invited, true) THEN
    IF NOT public.user_is_premium(p_user_id) THEN RAISE EXCEPTION 'premium_required' USING ERRCODE = 'P0001'; END IF;
    IF public.buky_history_total(p_user_id) < public.buky_setting_num('sponsor3buk_min_history', 300) THEN RAISE EXCEPTION 'history_too_low' USING ERRCODE = 'P0001'; END IF;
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

REVOKE ALL ON FUNCTION public.buky_kit_stage_order(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.buky_kit_timeline(uuid), public.admin_set_campaign_kit_stage(uuid, text, boolean),
  public.admin_buky_sponsorship_invite(uuid, uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_kit_timeline(uuid), public.admin_set_campaign_kit_stage(uuid, text, boolean),
  public.admin_buky_sponsorship_invite(uuid, uuid, boolean) TO authenticated, service_role;
COMMIT;
