-- Paso 53: ranking mensual único. Aplicar después de 52 (y de 48/51).
-- Reejecutable. No se eliminan ni se reescriben campañas, premios ni resultados históricos.
-- Se deprecian la generación, el envío y el reinicio automático de saldo de las campañas
-- del paso 48: el tick pasa al ciclo mensual y el RPC de envío antiguo deja de estar
-- disponible para atletas. Los RPC históricos de lectura y de administración permanecen.
-- No migra envíos históricos de campaña: el nuevo ranking comienza con envíos de este modelo.
-- La constancia sigue la definición del paso 48: días locales con una pasada premiada
-- de una sesión válida; treino livre depende de free_training_counts_as_day. El denominador
-- es siempre el número total de días del mes, no los días transcurridos.
-- El tope de 21 se interpreta aquí como suma diaria de Bukys ENVIADOS al nuevo ranking,
-- además del tope existente de recolección. Envíos repetidos están permitidos hasta ese tope.
-- La firma solicitada no incluye clave de idempotencia: cada llamada exitosa es un envío
-- independiente; ante una respuesta incierta el cliente debe consultar antes de repetir.
-- Si se habilitan envíos durante la congelación, se asignan al mes siguiente para no alterar
-- un resultado ya cerrado. El saldo no enviado nunca se borra y pasa al mes siguiente.
-- Para cierres tardíos, solo se cuentan pasadas registradas antes de la hora de cierre;
-- no se reconstruye retroactivamente el estado anterior de sesiones invalidadas después.
BEGIN;

INSERT INTO public.app_settings (key, value, description) VALUES
 ('ranking_permitir_entrenar_congelado', 'true'::jsonb, 'Permitir iniciar entrenamientos durante la congelación'),
 ('ranking_permitir_enviar_congelado', 'false'::jsonb, 'Permitir enviar durante la congelación al mes siguiente'),
 ('ranking_top3_notifica', '"top3"'::jsonb, 'Destinatarios del anuncio: top3, todos o ninguno'),
 ('ranking_close_time', '"12:00"'::jsonb, 'Hora local de cierre el último día del mes'),
 ('ranking_resume_time', '"00:01"'::jsonb, 'Hora local de apertura el primer día'),
 ('ranking_reminder_time', '"09:00"'::jsonb, 'Hora de Brasília del recordatorio del último día'),
 ('ranking_list_default', '30'::jsonb, 'Tamaño predeterminado de la lista'),
 ('ranking_list_max', '50'::jsonb, 'Tamaño máximo de la lista, limitado a 50')
ON CONFLICT (key) DO NOTHING;

INSERT INTO public.notification_types(kind, label, description, audience, in_app_enabled, email_enabled, push_enabled, legacy, implemented) VALUES
 ('ranking_top3_announced', 'Top 3 do ranking mensal', 'Anúncio informativo do ranking mensal.', 'athlete', true, false, true, false, true),
 ('ranking_last_day_reminder', 'Último dia do ranking', 'Lembrete de encerramento do ranking mensal.', 'athlete', true, false, true, false, true)
ON CONFLICT (kind) DO NOTHING;

-- El ciclo que se muestra de 00:00 a 00:01 el día 1 sigue siendo el anterior,
-- congelado. Los instantes de cierre y reapertura se calculan en buky_tz().
CREATE OR REPLACE FUNCTION public.buky_month_cycle(p_at timestamptz DEFAULT now())
RETURNS TABLE (cycle_start date, cycle_end date, state text, closes_at timestamptz, resumes_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
 v_local timestamp := p_at AT TIME ZONE public.buky_tz();
 v_start date := date_trunc('month', v_local)::date;
 v_close time := public.buky_setting_text('ranking_close_time', '12:00')::time;
 v_resume time := public.buky_setting_text('ranking_resume_time', '00:01')::time;
BEGIN
 IF v_local::date = v_start AND v_local::time < v_resume THEN
   v_start := (v_start - interval '1 month')::date;
 END IF;
 cycle_start := v_start;
 cycle_end := (v_start + interval '1 month - 1 day')::date;
 closes_at := (cycle_end + v_close) AT TIME ZONE public.buky_tz();
 resumes_at := ((cycle_end + 1) + v_resume) AT TIME ZONE public.buky_tz();
 state := CASE WHEN p_at >= closes_at AND p_at < resumes_at THEN 'frozen' ELSE 'open' END;
 RETURN NEXT;
END $$;

-- Un envío es una operación contable inmutable. La ciudad se fija al primer envío
-- del mes; cambios posteriores de perfil no desplazan a un participante entre ciudades.
CREATE TABLE IF NOT EXISTS public.buky_ranking_sends (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 cycle_start date NOT NULL CHECK (extract(day FROM cycle_start) = 1),
 user_id uuid NOT NULL REFERENCES public.users(id),
 city_code integer NOT NULL REFERENCES public.br_cities(code),
 amount integer NOT NULL CHECK (amount > 0),
 local_day date NOT NULL,
 ledger_id bigint NOT NULL UNIQUE REFERENCES public.buky_ledger(id),
 created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS buky_ranking_sends_cycle_user_idx ON public.buky_ranking_sends (cycle_start, user_id);
CREATE INDEX IF NOT EXISTS buky_ranking_sends_user_day_idx ON public.buky_ranking_sends (user_id, local_day);

-- Marca de cierre también para meses sin participantes. La instantánea completa
-- permite conservar el puesto real durante la congelación y evita recálculos cambiantes.
CREATE TABLE IF NOT EXISTS public.buky_ranking_cycles (
 cycle_start date PRIMARY KEY CHECK (extract(day FROM cycle_start) = 1),
 cycle_end date NOT NULL,
 closes_at timestamptz NOT NULL,
 closed_at timestamptz NOT NULL DEFAULT now(),
 CHECK (cycle_end = (cycle_start + interval '1 month - 1 day')::date)
);
CREATE TABLE IF NOT EXISTS public.buky_ranking_results (
 cycle_start date NOT NULL REFERENCES public.buky_ranking_cycles(cycle_start),
 user_id uuid NOT NULL REFERENCES public.users(id),
 city_code integer NOT NULL REFERENCES public.br_cities(code),
 bukys integer NOT NULL CHECK (bukys > 0),
 days_done integer NOT NULL CHECK (days_done >= 0),
 month_days integer NOT NULL CHECK (month_days BETWEEN 28 AND 31),
 multiplier numeric NOT NULL,
 score numeric NOT NULL,
 city_position integer NOT NULL CHECK (city_position > 0),
 brazil_position integer NOT NULL CHECK (brazil_position > 0),
 premium boolean NOT NULL,
 first_sent_at timestamptz NOT NULL,
 PRIMARY KEY (cycle_start, user_id),
 UNIQUE (cycle_start, brazil_position),
 UNIQUE (cycle_start, city_code, city_position)
);
CREATE TABLE IF NOT EXISTS public.buky_ranking_announcements (
 id bigint GENERATED BY DEFAULT AS IDENTITY PRIMARY KEY,
 cycle_start date NOT NULL REFERENCES public.buky_ranking_cycles(cycle_start),
 scope text NOT NULL CHECK (scope IN ('city', 'brazil')),
 city_code integer REFERENCES public.br_cities(code),
 position integer NOT NULL CHECK (position BETWEEN 1 AND 3),
 user_id uuid NOT NULL REFERENCES public.users(id),
 bukys integer NOT NULL,
 score numeric NOT NULL,
 multiplier numeric NOT NULL,
 days_done integer NOT NULL,
 premium boolean NOT NULL,
 announced_at timestamptz NOT NULL DEFAULT now(),
 CHECK ((scope = 'city' AND city_code IS NOT NULL) OR (scope = 'brazil' AND city_code IS NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS buky_ranking_announcement_city_unique
 ON public.buky_ranking_announcements (cycle_start, city_code, position) WHERE scope = 'city';
CREATE UNIQUE INDEX IF NOT EXISTS buky_ranking_announcement_brazil_unique
 ON public.buky_ranking_announcements (cycle_start, position) WHERE scope = 'brazil';

ALTER TABLE public.buky_ranking_sends ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_ranking_cycles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_ranking_results ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_ranking_announcements ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.buky_ranking_sends, public.buky_ranking_cycles, public.buky_ranking_results,
 public.buky_ranking_announcements FROM PUBLIC, anon, authenticated;

-- Devuelve candidatos de un mes, con desempate estable idéntico al paso 48.
-- Se usa únicamente dentro de funciones privilegiadas; no expone identificadores por API.
CREATE OR REPLACE FUNCTION public.buky_ranking_candidates(p_month date, p_cutoff timestamptz)
RETURNS TABLE (user_id uuid, city_code integer, bukys integer, days_done integer,
 month_days integer, multiplier numeric, score numeric, first_sent_at timestamptz, premium boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
 WITH totals AS (
   SELECT s.user_id, (array_agg(s.city_code ORDER BY s.created_at, s.id))[1] AS city_code,
          sum(s.amount)::integer AS bukys, min(s.created_at) AS first_sent_at
   FROM public.buky_ranking_sends s
   WHERE s.cycle_start = p_month AND s.created_at < p_cutoff
   GROUP BY s.user_id
 ), days AS (
   SELECT t.*, (SELECT count(DISTINCT p.local_day)::integer
     FROM public.buky_passes p JOIN public.buky_sessions bs ON bs.id = p.session_id AND bs.status = 'valid'
     WHERE p.user_id = t.user_id AND p.awarded
       AND p.local_day >= p_month AND p.local_day < (p_month + interval '1 month')::date
       AND p.passed_at < p_cutoff AND p.created_at < p_cutoff
       AND (p.route_kind <> 'free' OR public.buky_setting_text('free_training_counts_as_day', 'true') = 'true')) AS days_done,
     ((p_month + interval '1 month')::date - p_month)::integer AS month_days
   FROM totals t
 ), scored AS (
   SELECT d.*, public.buky_campaign_multiplier(d.days_done, d.month_days) AS multiplier FROM days d
 )
 SELECT s.user_id, s.city_code, s.bukys, s.days_done, s.month_days, s.multiplier,
        s.bukys * s.multiplier, s.first_sent_at, public.user_is_premium(s.user_id)
 FROM scored s
$$;

-- La misma clave de bloqueo serializa envíos y cierre de cada mes. El bloqueo del
-- saldo serializa también el tope diario entre dos envíos simultáneos del usuario.
CREATE OR REPLACE FUNCTION public.buky_ranking_send(p_bukys integer)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
 v_uid uuid := auth.uid(); v_at timestamptz; v_cycle record; v_target date;
 v_city integer; v_daily integer; v_limit integer; v_move jsonb; v_id uuid; v_total integer;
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
 v_limit := least(21, greatest(0, CASE WHEN public.user_is_premium(v_uid)
   THEN public.buky_setting_num('buky_daily_cap_premium', 21)::integer
   ELSE public.buky_setting_num('buky_daily_cap_total', 21)::integer END));
 SELECT coalesce(sum(s.amount), 0)::integer INTO v_daily FROM public.buky_ranking_sends s
 WHERE s.user_id = v_uid AND s.local_day = (v_at AT TIME ZONE public.buky_tz())::date;
 IF p_bukys > v_limit - v_daily THEN RAISE EXCEPTION 'daily_send_limit' USING ERRCODE = 'P0001'; END IF;
 v_move := public.apply_buky_movement(v_uid, 'sent', -p_bukys, 'ranking_month', v_target::text, NULL, 'Ranking mensal');
 INSERT INTO public.buky_ranking_sends(cycle_start, user_id, city_code, amount, local_day, ledger_id, created_at)
 VALUES (v_target, v_uid, v_city, p_bukys, (v_at AT TIME ZONE public.buky_tz())::date, (v_move->>'ledger_id')::bigint, v_at)
 RETURNING id INTO v_id;
 SELECT sum(s.amount)::integer INTO v_total FROM public.buky_ranking_sends s WHERE s.cycle_start = v_target AND s.user_id = v_uid;
 RETURN jsonb_build_object('send_id', v_id, 'cycle_start', v_target, 'sent', p_bukys,
   'total_sent', v_total, 'sent_today', v_daily + p_bukys, 'daily_limit', v_limit, 'balance', (v_move->>'balance')::integer);
END $$;

-- El ajuste de entrenamiento controla los nuevos inicios. Un entrenamiento ya
-- iniciado puede terminar y acreditarse; no cambia una instantánea cerrada.
CREATE OR REPLACE FUNCTION public.buky_ranking_check_training_freeze()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF public.buky_setting_text('ranking_permitir_entrenar_congelado', 'true') <> 'true'
    AND (SELECT c.state FROM public.buky_month_cycle(clock_timestamp()) c) = 'frozen' THEN
   RAISE EXCEPTION 'ranking_training_frozen' USING ERRCODE = 'P0001';
 END IF;
 RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS buky_ranking_training_freeze ON public.buky_sessions;
CREATE TRIGGER buky_ranking_training_freeze BEFORE INSERT ON public.buky_sessions
 FOR EACH ROW EXECUTE FUNCTION public.buky_ranking_check_training_freeze();

-- Lectura autenticada: 30 por defecto, máximo configurable hasta 50, más la fila
-- propia si queda fuera. Se usa la ciudad fijada en el primer envío del mes.
CREATE OR REPLACE FUNCTION public.buky_ranking_monthly(p_scope text DEFAULT 'city', p_limit integer DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
 v_uid uuid := auth.uid(); v_cycle record; v_city integer; v_limit integer; v_items jsonb; v_me jsonb; v_total integer;
BEGIN
 IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
 IF p_scope IS NULL OR p_scope NOT IN ('city', 'brazil') THEN RAISE EXCEPTION 'invalid_scope' USING ERRCODE = '22023'; END IF;
 SELECT * INTO v_cycle FROM public.buky_month_cycle(now());
 SELECT coalesce((SELECT s.city_code FROM public.buky_ranking_sends s WHERE s.cycle_start = v_cycle.cycle_start AND s.user_id = v_uid ORDER BY s.created_at, s.id LIMIT 1),
                 (SELECT u.city_code FROM public.users u WHERE u.id = v_uid)) INTO v_city;
 v_limit := least(greatest(coalesce(p_limit, public.buky_setting_num('ranking_list_default', 30)::integer), 1),
                  greatest(1, least(50, public.buky_setting_num('ranking_list_max', 50)::integer)));
 WITH source AS (
   SELECT r.user_id, r.city_code, r.bukys, r.days_done, r.month_days, r.multiplier, r.score, r.first_sent_at, r.premium
   FROM public.buky_ranking_results r WHERE r.cycle_start = v_cycle.cycle_start
   UNION ALL
   SELECT c.* FROM public.buky_ranking_candidates(v_cycle.cycle_start, least(now(), v_cycle.closes_at)) c
   WHERE NOT EXISTS (SELECT 1 FROM public.buky_ranking_cycles cy WHERE cy.cycle_start = v_cycle.cycle_start)
 ), ranked AS (
   SELECT s.*, row_number() OVER (ORDER BY s.score DESC, s.days_done DESC, s.first_sent_at, s.user_id) AS pos
   FROM source s WHERE p_scope = 'brazil' OR s.city_code = v_city
 ), display AS (
   SELECT r.*, u.name, u.nickname, u.avatar_url FROM ranked r JOIN public.users u ON u.id = r.user_id
 )
 SELECT (SELECT count(*)::integer FROM display),
   coalesce((SELECT jsonb_agg(jsonb_build_object('pos', x.pos, 'initials', public.buky_initials(x.name),
     'nickname', x.nickname, 'avatar_url', x.avatar_url, 'bukys', x.bukys, 'score', x.score,
     'days_done', x.days_done, 'month_days', x.month_days, 'multiplier', x.multiplier,
     'premium', x.premium, 'me', x.user_id = v_uid) ORDER BY x.pos)
     FROM display x WHERE x.pos <= v_limit OR x.user_id = v_uid), '[]'::jsonb),
   (SELECT jsonb_build_object('pos', x.pos, 'bukys', x.bukys, 'score', x.score, 'days_done', x.days_done,
      'month_days', x.month_days, 'multiplier', x.multiplier, 'premium', x.premium) FROM display x WHERE x.user_id = v_uid)
 INTO v_total, v_items, v_me;
 RETURN jsonb_build_object('cycle_start', v_cycle.cycle_start, 'cycle_end', v_cycle.cycle_end,
   'state', v_cycle.state, 'closes_at', v_cycle.closes_at, 'resumes_at', v_cycle.resumes_at,
   'scope', p_scope, 'city_code', v_city, 'limit', v_limit, 'total', v_total, 'items', v_items, 'me', v_me);
END $$;

-- Cierra un mes exactamente una vez, bajo el mismo bloqueo que los envíos.
-- Los destinatarios pueden ser top3 (un aviso por atleta), todos o ninguno.
CREATE OR REPLACE FUNCTION public.buky_ranking_close_month(p_month date, p_now timestamptz)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
 v_month date := date_trunc('month', p_month::timestamp)::date;
 v_end date := (v_month + interval '1 month - 1 day')::date;
 v_close timestamptz := (v_end + public.buky_setting_text('ranking_close_time', '12:00')::time) AT TIME ZONE public.buky_tz();
 v_mode text := public.buky_setting_text('ranking_top3_notifica', 'top3'); v_count integer; r record;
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
 RETURN jsonb_build_object('closed', true, 'cycle_start', v_month, 'participants', v_count);
END $$;

-- Cierre público solo para el servicio, sin posibilidad de forzar la hora.
CREATE OR REPLACE FUNCTION public.buky_ranking_close_cycle()
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_cycle record;
BEGIN
 SELECT * INTO v_cycle FROM public.buky_month_cycle(clock_timestamp());
 RETURN public.buky_ranking_close_month(v_cycle.cycle_start, clock_timestamp());
END $$;

-- Anuncios históricos visibles para cualquier atleta autenticado, limitados a la
-- ciudad actual y Brasil. Nunca contienen datos de contacto ni promesas de premios.
CREATE OR REPLACE FUNCTION public.buky_ranking_announcements_list(p_month date DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_uid uuid := auth.uid(); v_city integer; v_month date;
BEGIN
 IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
 SELECT u.city_code INTO v_city FROM public.users u WHERE u.id = v_uid;
 v_month := date_trunc('month', coalesce(p_month, (SELECT max(c.cycle_start) FROM public.buky_ranking_cycles c),
   (SELECT c.cycle_start FROM public.buky_month_cycle(now()) c))::timestamp)::date;
 RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('cycle_start', a.cycle_start, 'scope', a.scope,
   'city_code', a.city_code, 'pos', a.position, 'initials', public.buky_initials(u.name), 'nickname', u.nickname,
   'avatar_url', u.avatar_url, 'bukys', a.bukys, 'score', a.score, 'multiplier', a.multiplier,
   'days_done', a.days_done, 'premium', a.premium, 'me', a.user_id = v_uid)
   ORDER BY a.scope, a.position)
   FROM public.buky_ranking_announcements a JOIN public.users u ON u.id = a.user_id
   WHERE a.cycle_start = v_month AND (a.scope = 'brazil' OR a.city_code = v_city)), '[]'::jsonb);
END $$;

-- Recordatorio a todos los usuarios a partir de las 09:00 de Brasília el último
-- día, hasta el cierre. notify_event evita duplicados entre ticks y reintentos.
CREATE OR REPLACE FUNCTION public.buky_ranking_last_day_reminder(p_now timestamptz DEFAULT now())
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_local timestamp := p_now AT TIME ZONE 'America/Sao_Paulo'; v_month date := date_trunc('month', v_local)::date;
 v_last date := (v_month + interval '1 month - 1 day')::date; v_n integer := 0; r record;
BEGIN
 IF v_local::date <> v_last OR v_local::time < public.buky_setting_text('ranking_reminder_time', '09:00')::time THEN RETURN 0; END IF;
 IF p_now >= ((v_last + public.buky_setting_text('ranking_close_time', '12:00')::time) AT TIME ZONE public.buky_tz()) THEN RETURN 0; END IF;
 FOR r IN SELECT u.id FROM public.users u WHERE NOT EXISTS (
   SELECT 1 FROM public.notification_event_keys k WHERE k.user_id = u.id
     AND k.kind = 'ranking_last_day_reminder' AND k.event_id = 'ranking-reminder:' || v_month::text
 ) LOOP
   PERFORM public.notify_event(r.id, 'ranking_last_day_reminder', 'ranking-reminder:' || v_month::text,
     'Último dia do ranking', 'Hoje é o último dia do ranking mensal. Envie seus Bukys antes do encerramento às '
       || to_char(public.buky_setting_text('ranking_close_time', '12:00')::time, 'HH24:MI') || '.');
   v_n := v_n + 1;
 END LOOP;
 RETURN v_n;
END $$;

-- Reemplaza el cuerpo del tick de 48 manteniendo nombre, firma y job existente.
-- Recupera meses con envíos pendientes si el cron estuvo detenido, sin generar
-- campañas ni ejecutar el antiguo reinicio de saldos. No crea un segundo job.
CREATE OR REPLACE FUNCTION public.buky_campaign_tick(p_now timestamptz DEFAULT now())
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_cycle record; v_reminders integer; v_closed integer := 0; v_result jsonb; r record;
BEGIN
 v_reminders := public.buky_ranking_last_day_reminder(p_now);
 FOR r IN SELECT DISTINCT s.cycle_start FROM public.buky_ranking_sends s
   WHERE NOT EXISTS (SELECT 1 FROM public.buky_ranking_cycles c WHERE c.cycle_start = s.cycle_start)
   ORDER BY s.cycle_start LOOP
   v_result := public.buky_ranking_close_month(r.cycle_start, p_now);
   IF (v_result->>'closed')::boolean THEN v_closed := v_closed + 1; END IF;
 END LOOP;
 SELECT * INTO v_cycle FROM public.buky_month_cycle(p_now);
 v_result := public.buky_ranking_close_month(v_cycle.cycle_start, p_now);
 IF (v_result->>'closed')::boolean THEN v_closed := v_closed + 1; END IF;
 RETURN jsonb_build_object('ranking_closed', v_closed, 'reminders_checked', v_reminders);
END $$;

-- Bloquea la antigua vía de envío directo a campañas para evitar eludir el modelo.
-- El servicio conserva acceso para operaciones históricas explícitas; el tick no la usa.
REVOKE ALL ON FUNCTION public.buky_campaign_send(uuid, integer, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.buky_month_cycle(timestamptz), public.buky_ranking_send(integer),
 public.buky_ranking_monthly(text, integer), public.buky_ranking_announcements_list(date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_month_cycle(timestamptz), public.buky_ranking_send(integer),
 public.buky_ranking_monthly(text, integer), public.buky_ranking_announcements_list(date) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.buky_ranking_candidates(date, timestamptz), public.buky_ranking_close_month(date, timestamptz),
 public.buky_ranking_close_cycle(), public.buky_ranking_last_day_reminder(timestamptz),
 public.buky_ranking_check_training_freeze(), public.buky_campaign_tick(timestamptz) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.buky_ranking_close_cycle(), public.buky_ranking_last_day_reminder(timestamptz),
 public.buky_campaign_tick(timestamptz) TO service_role;

-- Si el job de 48 ya existe se conserva. Si falta, se crea uno solo; se elimina
-- el antiguo job de generación independiente para impedir nuevas campañas.
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'pg_cron') THEN
   PERFORM cron.unschedule(j.jobid) FROM cron.job j WHERE j.jobname = 'buky-campaign-generate';
   IF NOT EXISTS (SELECT 1 FROM cron.job j WHERE j.jobname = 'buky-campaign-tick') THEN
     PERFORM cron.schedule('buky-campaign-tick', '*/5 * * * *', 'SELECT public.buky_campaign_tick()');
   END IF;
 ELSE
   RAISE NOTICE 'pg_cron no instalado: programar public.buky_campaign_tick() cada 5 minutos';
 END IF;
END $$;
COMMIT;
