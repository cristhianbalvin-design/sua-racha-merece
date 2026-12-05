-- Paso 48 (03/12/2026): campañas por mérito (reemplazan a los sorteos). Re-ejecutable.
-- Especificación: docs/BUKY_CAMPANHAS_SPEC.md. Solo suma: no toca tablas ni funciones de sorteo (legado de solo lectura).
-- Decisiones de diseño:
--  · Plan = public.user_is_premium(). Freemium y Premium comparten calendario, con campañas separadas por plan.
--  · Día cumplido = día local con al menos 1 pasada premiada de un entrenamiento válido (no anulado) dentro de los
--    días de envío. Los Bukys de regalo no son pasadas, así que no cuentan. El treino livre cuenta según un ajuste.
--  · El saldo se reinicia al terminar cada campaña (respuesta del cliente 05/12/2026): movimiento 'adjust' con ref_type 'campaign_reset'.
--  · El admin puede definir campañas con fechas y duración propias (admin_buky_campaign_define); el calendario automático de 15 días es el valor por defecto.
--  · Los topes diarios ya existen (buky_daily_cap_*, buky_daily_sessions_*); aquí solo se sube Premium a 3 entrenos/día.
--  · Todo valor de negocio dudoso queda en app_settings. Las funciones con p_now permiten probar el calendario.
BEGIN;

-- ---------------------------------------------------------------------------
-- Ajustes (valores provisionales; no pisan lo que el admin ya configuró)
-- ---------------------------------------------------------------------------
INSERT INTO public.app_settings (key, value, description) VALUES
 ('campaign_reset_time', '"23:59"'::jsonb, 'Hora local (São Paulo) del reseteo del saldo el último día de envío de cada campaña'),
 ('campaign_auto_generate', 'true'::jsonb, 'Genera automáticamente el calendario por defecto de campañas de 15 días'),
 ('campaign_compute_time', '"08:00"'::jsonb, 'Hora local del día de cierre en que se calcula la campaña automáticamente'),
 ('campaign_city_prizes_mode', '"only_with_prizes"'::jsonb, 'Ciudades premiadas: only_with_prizes (solo con premios cargados) o all'),
 ('campaign_city_min_participants', '0'::jsonb, 'Participantes mínimos para que un ranking de ciudad tenga ganadores'),
 ('free_training_counts_as_day', 'true'::jsonb, 'El treino livre cuenta como día cumplido'),
 ('winner_response_days', '15'::jsonb, 'Días que tiene un ganador para responder antes de pasar el premio al suplente'),
 ('sponsor3buk_video_max_seconds', '60'::jsonb, 'Patrocínio 3buk: duración máxima del video'),
 ('sponsor3buk_video_max_mb', '50'::jsonb, 'Patrocínio 3buk: tope técnico del archivo de video en MB (el cliente no fijó límite; la app comprime)')
ON CONFLICT (key) DO NOTHING;
-- Premium pasa de 1 a 3 entrenamientos por día (el paso 36 lo dejó en 1). Solo si sigue en ese valor.
UPDATE public.app_settings SET value = '3'::jsonb
WHERE key = 'buky_daily_sessions_premium' AND value = '1'::jsonb;

CREATE OR REPLACE FUNCTION public.buky_setting_text(p_key text, p_default text)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT coalesce((SELECT value #>> '{}' FROM public.app_settings WHERE key = p_key), p_default)
$$;

-- ---------------------------------------------------------------------------
-- Tablas
-- ---------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.buky_campaigns (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  code text NOT NULL,                                   -- AAAA-MM-1 | AAAA-MM-2
  plan text NOT NULL CHECK (plan IN ('free', 'premium')),
  name text NOT NULL,
  send_starts_on date NOT NULL,
  send_ends_on date NOT NULL,
  close_day date NOT NULL,
  status text NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled', 'open', 'closing', 'closed')),
  is_test boolean NOT NULL DEFAULT false,
  closed_at timestamptz,
  published_at timestamptz,
  candidates_snapshot jsonb,
  candidates_sha256 text,
  response_days integer CHECK (response_days BETWEEN 1 AND 120),   -- plazo del ganador; NULL = ajuste winner_response_days
  balance_reset_at timestamptz,                                    -- cuándo se reinició el saldo al terminar la campaña
  is_custom boolean NOT NULL DEFAULT false,                        -- definida o editada por el admin
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (code, plan),
  CHECK (send_starts_on <= send_ends_on AND close_day = send_ends_on + 1)
);

ALTER TABLE public.buky_campaigns ADD COLUMN IF NOT EXISTS response_days integer CHECK (response_days BETWEEN 1 AND 120);
ALTER TABLE public.buky_campaigns ADD COLUMN IF NOT EXISTS balance_reset_at timestamptz;
ALTER TABLE public.buky_campaigns ADD COLUMN IF NOT EXISTS is_custom boolean NOT NULL DEFAULT false;

CREATE TABLE IF NOT EXISTS public.buky_campaign_sends (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  campaign_id uuid NOT NULL REFERENCES public.buky_campaigns(id),
  user_id uuid NOT NULL REFERENCES public.users(id),
  amount integer NOT NULL CHECK (amount > 0),
  city_code integer NOT NULL REFERENCES public.br_cities(code),
  plan_at_send text NOT NULL CHECK (plan_at_send IN ('free', 'premium')),
  ledger_id bigint NOT NULL UNIQUE REFERENCES public.buky_ledger(id),
  idempotency_key text NOT NULL,
  moved_from uuid REFERENCES public.buky_campaigns(id),  -- campaña Freemium de origen si pasó a Premium
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, idempotency_key)
);
CREATE INDEX IF NOT EXISTS buky_campaign_sends_campaign_user_idx ON public.buky_campaign_sends (campaign_id, user_id);

CREATE TABLE IF NOT EXISTS public.buky_campaign_entries (
  campaign_id uuid NOT NULL REFERENCES public.buky_campaigns(id),
  user_id uuid NOT NULL REFERENCES public.users(id),
  total_sent integer NOT NULL CHECK (total_sent > 0),
  sends_count integer NOT NULL CHECK (sends_count > 0),
  city_code integer NOT NULL REFERENCES public.br_cities(code),
  plan text NOT NULL CHECK (plan IN ('free', 'premium')),
  first_sent_at timestamptz NOT NULL,
  PRIMARY KEY (campaign_id, user_id)
);
CREATE INDEX IF NOT EXISTS buky_campaign_entries_rank_idx ON public.buky_campaign_entries (campaign_id, total_sent DESC, first_sent_at);

CREATE TABLE IF NOT EXISTS public.buky_campaign_prizes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  campaign_id uuid NOT NULL REFERENCES public.buky_campaigns(id),
  scope text NOT NULL CHECK (scope IN ('city', 'brasil')),
  city_code integer REFERENCES public.br_cities(code),
  rank smallint NOT NULL CHECK (rank BETWEEN 1 AND 3),
  title text NOT NULL,
  description text NOT NULL DEFAULT '',
  kind text NOT NULL CHECK (kind IN ('physical', 'virtual')),
  image_url text,
  CHECK ((scope = 'city' AND city_code IS NOT NULL) OR (scope = 'brasil' AND city_code IS NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS buky_campaign_prizes_city_unique
  ON public.buky_campaign_prizes (campaign_id, city_code, rank) WHERE scope = 'city';
CREATE UNIQUE INDEX IF NOT EXISTS buky_campaign_prizes_brasil_unique
  ON public.buky_campaign_prizes (campaign_id, rank) WHERE scope = 'brasil';

-- Una fila por participante y ámbito (ciudad y Brasil). El premio de un puesto se deduce de buky_campaign_prizes.
CREATE TABLE IF NOT EXISTS public.buky_campaign_results (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  campaign_id uuid NOT NULL REFERENCES public.buky_campaigns(id),
  user_id uuid NOT NULL REFERENCES public.users(id),
  scope text NOT NULL CHECK (scope IN ('city', 'brasil')),
  city_code integer REFERENCES public.br_cities(code),
  position integer NOT NULL CHECK (position > 0),
  role text NOT NULL CHECK (role IN ('titular', 'suplente', 'participante')),
  days_done integer NOT NULL CHECK (days_done >= 0),
  send_days integer NOT NULL CHECK (send_days > 0),
  constancy numeric NOT NULL,
  multiplier numeric NOT NULL,
  score numeric NOT NULL,
  total_sent integer NOT NULL,
  takes_rank smallint CHECK (takes_rank BETWEEN 1 AND 3),        -- premio que recibe un suplente
  passed_from uuid REFERENCES public.buky_campaign_results(id),
  delivery_status text NOT NULL DEFAULT 'pending' CHECK (delivery_status IN ('pending', 'contacted', 'delivered', 'forfeited')),
  response_deadline timestamptz,
  CHECK ((scope = 'city' AND city_code IS NOT NULL) OR (scope = 'brasil' AND city_code IS NULL)),
  UNIQUE (campaign_id, user_id, scope)
);
CREATE UNIQUE INDEX IF NOT EXISTS buky_campaign_results_city_pos
  ON public.buky_campaign_results (campaign_id, city_code, position) WHERE scope = 'city';
CREATE UNIQUE INDEX IF NOT EXISTS buky_campaign_results_brasil_pos
  ON public.buky_campaign_results (campaign_id, position) WHERE scope = 'brasil';
CREATE INDEX IF NOT EXISTS buky_campaign_results_user_idx ON public.buky_campaign_results (user_id);

-- Un reinicio por usuario y campaña (código compartido por los dos planes).
CREATE TABLE IF NOT EXISTS public.buky_campaign_resets (
  user_id uuid NOT NULL REFERENCES public.users(id),
  code text NOT NULL,
  amount integer NOT NULL CHECK (amount > 0),
  ledger_id bigint UNIQUE REFERENCES public.buky_ledger(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, code)
);

-- Sin acceso directo: el atleta y el admin pasan por las funciones de abajo.
ALTER TABLE public.buky_campaigns ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_campaign_sends ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_campaign_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_campaign_prizes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_campaign_results ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_campaign_resets ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.buky_campaigns, public.buky_campaign_sends, public.buky_campaign_entries,
  public.buky_campaign_prizes, public.buky_campaign_results, public.buky_campaign_resets FROM PUBLIC, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Cálculos puros y auxiliares
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.buky_campaign_month_name(p_day date)
RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO '' AS $$
  SELECT (ARRAY['Janeiro','Fevereiro','Março','Abril','Maio','Junho','Julho','Agosto','Setembro','Outubro','Novembro','Dezembro'])[extract(month FROM p_day)::int]
$$;

CREATE OR REPLACE FUNCTION public.buky_campaign_plan_of(p_user_id uuid)
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT CASE WHEN public.user_is_premium(p_user_id) THEN 'premium' ELSE 'free' END
$$;

-- Multiplicador por constancia. Comparaciones enteras: nada se redondea en los umbrales.
CREATE OR REPLACE FUNCTION public.buky_campaign_multiplier(p_days_done integer, p_send_days integer)
RETURNS numeric LANGUAGE plpgsql IMMUTABLE SET search_path TO '' AS $$
BEGIN
  IF p_send_days IS NULL OR p_send_days <= 0 OR p_days_done IS NULL OR p_days_done < 0 OR p_days_done > p_send_days THEN
    RAISE EXCEPTION 'invalid_constancy' USING ERRCODE = '22023';
  END IF;
  RETURN CASE WHEN p_days_done = p_send_days THEN 1.5::numeric
              WHEN p_days_done::numeric * 10 >= p_send_days::numeric * 7 THEN 1.3::numeric
              WHEN p_days_done::numeric * 2 >= p_send_days::numeric THEN 1.1::numeric
              ELSE 1::numeric END;
END $$;

-- Días cumplidos de un usuario en una campaña: días locales con una pasada premiada de un entrenamiento válido.
CREATE OR REPLACE FUNCTION public.buky_campaign_days_done(p_user_id uuid, p_campaign_id uuid)
RETURNS integer LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO '' AS $$
  SELECT count(DISTINCT p.local_day)::integer
  FROM public.buky_campaigns c
  JOIN public.buky_passes p ON p.user_id = p_user_id AND p.local_day BETWEEN c.send_starts_on AND c.send_ends_on
  JOIN public.buky_sessions s ON s.id = p.session_id AND s.status = 'valid'
  WHERE c.id = p_campaign_id AND p.awarded
    AND (p.route_kind <> 'free' OR public.buky_setting_text('free_training_counts_as_day', 'true') = 'true')
$$;

-- ---------------------------------------------------------------------------
-- Calendario: crea las campañas del mes local actual y los 2 siguientes (solo las que aún no cerraron su día)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.buky_campaign_generate(p_now timestamptz DEFAULT now())
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_today date := (p_now AT TIME ZONE public.buky_tz())::date;
  v_month date; v_last date; v_half integer; v_plan text; v_start date; v_end date; v_close date; v_n integer := 0; v_rows integer;
  v_code text;
BEGIN
  IF public.buky_setting_text('campaign_auto_generate', 'true') <> 'true' THEN RETURN 0; END IF;
  FOR v_month IN SELECT (date_trunc('month', v_today::timestamp) + make_interval(months => n))::date
                 FROM pg_catalog.generate_series(0, 2) AS n LOOP
    v_last := (v_month + interval '1 month - 1 day')::date;
    FOR v_half IN 1..2 LOOP
      v_start := CASE WHEN v_half = 1 THEN v_month ELSE v_month + 15 END;
      v_end := CASE WHEN v_half = 1 THEN v_month + 13 ELSE v_last - 1 END;
      v_close := v_end + 1;
      CONTINUE WHEN v_close < v_today;
      v_code := to_char(v_month, 'YYYY-MM') || '-' || v_half;
      -- No pisa el período de otra campaña (por ejemplo una definida por el admin)
      CONTINUE WHEN EXISTS (SELECT 1 FROM public.buky_campaigns o
                            WHERE o.code <> v_code AND o.send_starts_on <= v_end AND o.send_ends_on >= v_start);
      FOREACH v_plan IN ARRAY ARRAY['free', 'premium'] LOOP
        INSERT INTO public.buky_campaigns (code, plan, name, send_starts_on, send_ends_on, close_day, status, balance_reset_at)
        VALUES (v_code, v_plan,
                public.buky_campaign_month_name(v_month) || ' ' || v_half, v_start, v_end, v_close,
                CASE WHEN v_today < v_start THEN 'scheduled' WHEN v_today <= v_end THEN 'open' ELSE 'closing' END,
                CASE WHEN v_today > v_end THEN p_now END)
        ON CONFLICT (code, plan) DO NOTHING;
        GET DIAGNOSTICS v_rows = ROW_COUNT;
        v_n := v_n + v_rows;
      END LOOP;
    END LOOP;
  END LOOP;
  RETURN v_n;
END $$;

-- ---------------------------------------------------------------------------
-- Cambio de plan: los envíos Freemium abiertos pasan al ranking Premium de la misma campaña
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.buky_campaign_reassign_user(p_user_id uuid)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE c record; v_moved integer := 0;
BEGIN
  IF NOT public.user_is_premium(p_user_id) THEN RETURN 0; END IF;
  FOR c IN
    SELECT f.id AS free_id, p.id AS prem_id
    FROM public.buky_campaigns f
    JOIN public.buky_campaigns p ON p.code = f.code AND p.plan = 'premium' AND p.status <> 'closed'
    WHERE f.plan = 'free' AND f.status IN ('scheduled', 'open', 'closing')
      AND EXISTS (SELECT 1 FROM public.buky_campaign_entries e WHERE e.campaign_id = f.id AND e.user_id = p_user_id)
  LOOP
    INSERT INTO public.buky_campaign_entries AS t (campaign_id, user_id, total_sent, sends_count, city_code, plan, first_sent_at)
    SELECT c.prem_id, e.user_id, e.total_sent, e.sends_count, e.city_code, 'premium', e.first_sent_at
    FROM public.buky_campaign_entries e WHERE e.campaign_id = c.free_id AND e.user_id = p_user_id
    ON CONFLICT (campaign_id, user_id) DO UPDATE SET
      total_sent = t.total_sent + EXCLUDED.total_sent,
      sends_count = t.sends_count + EXCLUDED.sends_count,
      first_sent_at = least(t.first_sent_at, EXCLUDED.first_sent_at);
    UPDATE public.buky_campaign_sends SET campaign_id = c.prem_id, moved_from = c.free_id
    WHERE campaign_id = c.free_id AND user_id = p_user_id;
    DELETE FROM public.buky_campaign_entries WHERE campaign_id = c.free_id AND user_id = p_user_id;
    v_moved := v_moved + 1;
  END LOOP;
  RETURN v_moved;
END $$;

CREATE OR REPLACE FUNCTION public.buky_users_campaign_plan_trg()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  PERFORM public.buky_campaign_reassign_user(NEW.id);
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS buky_users_campaign_plan ON public.users;
CREATE TRIGGER buky_users_campaign_plan AFTER UPDATE OF plan, premium_until ON public.users
  FOR EACH ROW WHEN (NEW.plan = 'Premium') EXECUTE FUNCTION public.buky_users_campaign_plan_trg();

-- ---------------------------------------------------------------------------
-- Envío de Bukys a una campaña (atleta)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.buky_campaign_send(p_campaign_id uuid, p_amount integer, p_idempotency_key text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_user public.users%ROWTYPE; v_c public.buky_campaigns%ROWTYPE;
  v_today date := (now() AT TIME ZONE public.buky_tz())::date;
  v_plan text; v_key text := trim(coalesce(p_idempotency_key, ''));
  v_prev public.buky_campaign_sends%ROWTYPE; v_mov jsonb; v_send uuid; v_entry public.buky_campaign_entries%ROWTYPE;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
  IF p_amount IS NULL OR p_amount < 1 THEN RAISE EXCEPTION 'invalid_amount' USING ERRCODE = '22023'; END IF;
  IF char_length(v_key) < 8 THEN RAISE EXCEPTION 'idempotency_key_required' USING ERRCODE = '22023'; END IF;
  SELECT * INTO v_user FROM public.users WHERE id = v_uid;
  IF NOT FOUND THEN RAISE EXCEPTION 'user_not_found' USING ERRCODE = 'P0002'; END IF;
  IF v_user.city_code IS NULL THEN RAISE EXCEPTION 'city_required' USING ERRCODE = 'P0001'; END IF;
  SELECT * INTO v_c FROM public.buky_campaigns WHERE id = p_campaign_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'campaign_not_found' USING ERRCODE = 'P0002'; END IF;

  -- Un solo envío a la vez por usuario: serializa el límite Freemium y los reintentos.
  INSERT INTO public.buky_balances (user_id) VALUES (v_uid) ON CONFLICT (user_id) DO NOTHING;
  PERFORM 1 FROM public.buky_balances WHERE user_id = v_uid FOR UPDATE;

  SELECT * INTO v_prev FROM public.buky_campaign_sends WHERE user_id = v_uid AND idempotency_key = v_key;
  IF FOUND THEN
    IF v_prev.campaign_id <> p_campaign_id AND v_prev.moved_from IS DISTINCT FROM p_campaign_id THEN
      RAISE EXCEPTION 'idempotency_key_reused' USING ERRCODE = 'P0001';
    END IF;
    SELECT * INTO v_entry FROM public.buky_campaign_entries WHERE campaign_id = v_prev.campaign_id AND user_id = v_uid;
    RETURN jsonb_build_object('duplicate', true, 'send_id', v_prev.id, 'campaign_id', v_prev.campaign_id,
      'sent', v_prev.amount, 'total_sent', v_entry.total_sent, 'sends_count', v_entry.sends_count,
      'balance', (SELECT balance FROM public.buky_balances WHERE user_id = v_uid));
  END IF;

  v_plan := public.buky_campaign_plan_of(v_uid);
  IF v_c.plan <> v_plan THEN RAISE EXCEPTION 'wrong_plan' USING ERRCODE = 'P0001'; END IF;
  IF v_c.status = 'closed' OR v_today > v_c.send_ends_on THEN RAISE EXCEPTION 'campaign_closed' USING ERRCODE = 'P0001'; END IF;
  IF v_today < v_c.send_starts_on THEN RAISE EXCEPTION 'campaign_not_open' USING ERRCODE = 'P0001'; END IF;
  IF v_plan = 'free' AND EXISTS (SELECT 1 FROM public.buky_campaign_sends WHERE campaign_id = p_campaign_id AND user_id = v_uid) THEN
    RAISE EXCEPTION 'free_single_send' USING ERRCODE = 'P0001';
  END IF;

  v_mov := public.apply_buky_movement(v_uid, 'sent', -p_amount, 'campaign', p_campaign_id::text,
                                      'campaign:' || p_campaign_id || ':' || v_key, v_c.name);
  INSERT INTO public.buky_campaign_sends (campaign_id, user_id, amount, city_code, plan_at_send, ledger_id, idempotency_key)
  VALUES (p_campaign_id, v_uid, p_amount, v_user.city_code, v_plan, (v_mov ->> 'ledger_id')::bigint, v_key)
  RETURNING id INTO v_send;
  INSERT INTO public.buky_campaign_entries AS t (campaign_id, user_id, total_sent, sends_count, city_code, plan, first_sent_at)
  VALUES (p_campaign_id, v_uid, p_amount, 1, v_user.city_code, v_c.plan, now())
  ON CONFLICT (campaign_id, user_id) DO UPDATE SET total_sent = t.total_sent + EXCLUDED.total_sent, sends_count = t.sends_count + 1
  RETURNING * INTO v_entry;

  RETURN jsonb_build_object('duplicate', false, 'send_id', v_send, 'campaign_id', p_campaign_id, 'sent', p_amount,
    'total_sent', v_entry.total_sent, 'sends_count', v_entry.sends_count, 'balance', (v_mov ->> 'balance')::integer);
END $$;

-- ---------------------------------------------------------------------------
-- Cierre: calcula constancia, multiplicador, puntaje y posiciones (una sola vez)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.buky_campaign_compute(p_campaign_id uuid, p_force boolean DEFAULT false, p_now timestamptz DEFAULT now())
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_c public.buky_campaigns%ROWTYPE;
  v_today date := (p_now AT TIME ZONE public.buky_tz())::date;
  v_send_days integer; v_mode text := public.buky_setting_text('campaign_city_prizes_mode', 'only_with_prizes');
  v_min integer := public.buky_setting_num('campaign_city_min_participants', 0)::integer;
  v_snap jsonb; v_n integer;
BEGIN
  SELECT * INTO v_c FROM public.buky_campaigns WHERE id = p_campaign_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'campaign_not_found' USING ERRCODE = 'P0002'; END IF;
  IF v_c.status = 'closed' THEN
    RETURN jsonb_build_object('status', 'closed', 'duplicate', true, 'sha256', v_c.candidates_sha256);
  END IF;
  IF NOT p_force AND v_today < v_c.close_day THEN RAISE EXCEPTION 'campaign_not_ready' USING ERRCODE = 'P0001'; END IF;
  v_send_days := v_c.send_ends_on - v_c.send_starts_on + 1;

  WITH scored AS (
    SELECT e.user_id, e.city_code, e.total_sent, e.first_sent_at, d.days_done,
           public.buky_campaign_multiplier(d.days_done, v_send_days) AS mult
    FROM public.buky_campaign_entries e
    CROSS JOIN LATERAL (SELECT public.buky_campaign_days_done(e.user_id, v_c.id) AS days_done) d
    WHERE e.campaign_id = v_c.id),
  city_rank AS (
    SELECT s.*, s.total_sent * s.mult AS score,
           row_number() OVER (PARTITION BY s.city_code ORDER BY s.total_sent * s.mult DESC, s.days_done DESC, s.first_sent_at, s.user_id) AS pos,
           count(*) OVER (PARTITION BY s.city_code) AS n
    FROM scored s),
  br_rank AS (
    SELECT s.*, s.total_sent * s.mult AS score,
           row_number() OVER (ORDER BY s.total_sent * s.mult DESC, s.days_done DESC, s.first_sent_at, s.user_id) AS pos
    FROM scored s)
  INSERT INTO public.buky_campaign_results (campaign_id, user_id, scope, city_code, position, role, days_done, send_days,
                                            constancy, multiplier, score, total_sent)
  SELECT v_c.id, r.user_id, 'city', r.city_code, r.pos,
         CASE WHEN r.n >= v_min AND (v_mode = 'all' OR EXISTS (
                SELECT 1 FROM public.buky_campaign_prizes z WHERE z.campaign_id = v_c.id AND z.scope = 'city' AND z.city_code = r.city_code))
              THEN CASE WHEN r.pos <= 3 THEN 'titular' WHEN r.pos <= 6 THEN 'suplente' ELSE 'participante' END
              ELSE 'participante' END,
         r.days_done, v_send_days, round(r.days_done::numeric / v_send_days, 4), r.mult, r.score, r.total_sent
  FROM city_rank r
  UNION ALL
  SELECT v_c.id, b.user_id, 'brasil', NULL, b.pos,
         CASE WHEN b.pos <= 3 THEN 'titular' WHEN b.pos <= 6 THEN 'suplente' ELSE 'participante' END,
         b.days_done, v_send_days, round(b.days_done::numeric / v_send_days, 4), b.mult, b.score, b.total_sent
  FROM br_rank b
  ON CONFLICT DO NOTHING;

  SELECT coalesce(jsonb_agg(jsonb_build_object('user_id', r.user_id, 'scope', r.scope, 'city_code', r.city_code,
           'position', r.position, 'role', r.role, 'days_done', r.days_done, 'send_days', r.send_days,
           'multiplier', r.multiplier, 'score', r.score, 'total_sent', r.total_sent)
           ORDER BY r.scope, r.city_code NULLS FIRST, r.position), '[]'::jsonb), count(*)
    INTO v_snap, v_n FROM public.buky_campaign_results r WHERE r.campaign_id = v_c.id;
  UPDATE public.buky_campaigns SET status = 'closed', closed_at = now(), candidates_snapshot = v_snap,
         candidates_sha256 = encode(sha256(convert_to(v_snap::text, 'UTF8')), 'hex')
  WHERE id = v_c.id;
  RETURN jsonb_build_object('status', 'closed', 'duplicate', false, 'rows', v_n,
                            'sha256', encode(sha256(convert_to(v_snap::text, 'UTF8')), 'hex'));
END $$;

-- ---------------------------------------------------------------------------
-- Reinicio del saldo al terminar cada campaña (el histórico found_total + gift_total no se toca).
-- Corre el último día de envío a la hora configurada. Un reinicio por usuario y campaña; los Bukys ganados después
-- quedan para la campaña siguiente. Las campañas de prueba (is_test) no reinician saldos.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.buky_campaign_reset_run(p_now timestamptz DEFAULT now(), p_force boolean DEFAULT false)
RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_local timestamp := p_now AT TIME ZONE public.buky_tz();
  v_time time := coalesce(nullif(public.buky_setting_text('campaign_reset_time', '23:59'), '')::time, '23:59'::time);
  k record; r record; v_bal integer; v_mov jsonb; v_n integer := 0;
BEGIN
  FOR k IN SELECT DISTINCT ON (c.code) c.code, c.send_ends_on, c.name
           FROM public.buky_campaigns c
           WHERE c.balance_reset_at IS NULL AND NOT c.is_test
             AND (p_force OR v_local::date > c.send_ends_on OR (v_local::date = c.send_ends_on AND v_local::time >= v_time))
           ORDER BY c.code, c.send_ends_on
  LOOP
    FOR r IN SELECT b.user_id FROM public.buky_balances b
             WHERE b.balance > 0 AND NOT EXISTS (SELECT 1 FROM public.buky_campaign_resets m WHERE m.user_id = b.user_id AND m.code = k.code)
    LOOP
      SELECT balance INTO v_bal FROM public.buky_balances WHERE user_id = r.user_id FOR UPDATE;
      CONTINUE WHEN v_bal IS NULL OR v_bal <= 0;
      v_mov := public.apply_buky_movement(r.user_id, 'adjust', -v_bal, 'campaign_reset', k.code,
                 'campaign_reset:' || k.code, 'Zerados · fim da campanha ' || k.name);
      INSERT INTO public.buky_campaign_resets (user_id, code, amount, ledger_id)
      VALUES (r.user_id, k.code, v_bal, (v_mov ->> 'ledger_id')::bigint) ON CONFLICT DO NOTHING;
      v_n := v_n + 1;
    END LOOP;
    UPDATE public.buky_campaigns SET balance_reset_at = p_now WHERE code = k.code AND balance_reset_at IS NULL;
  END LOOP;
  RETURN v_n;
END $$;

-- ---------------------------------------------------------------------------
-- Tick programado (cada 5 min): genera calendario, cambia estados, calcula y resetea
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.buky_campaign_tick(p_now timestamptz DEFAULT now())
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_local timestamp := p_now AT TIME ZONE public.buky_tz();
  v_today date := v_local::date;
  v_ctime time := coalesce(nullif(public.buky_setting_text('campaign_compute_time', '08:00'), '')::time, '08:00'::time);
  v_created integer; v_closed integer := 0; c record;
BEGIN
  v_created := public.buky_campaign_generate(p_now);
  UPDATE public.buky_campaigns SET status = 'open' WHERE status = 'scheduled' AND v_today >= send_starts_on;
  UPDATE public.buky_campaigns SET status = 'closing' WHERE status = 'open' AND v_today > send_ends_on;
  FOR c IN SELECT id FROM public.buky_campaigns
           WHERE status IN ('open', 'closing') AND NOT is_test
             AND (v_today > close_day OR (v_today = close_day AND v_local::time >= v_ctime))
           ORDER BY close_day, plan LOOP
    PERFORM public.buky_campaign_compute(c.id, false, p_now);
    v_closed := v_closed + 1;
  END LOOP;
  RETURN jsonb_build_object('created', v_created, 'closed', v_closed, 'reset', public.buky_campaign_reset_run(p_now));
END $$;

-- ---------------------------------------------------------------------------
-- Lecturas del atleta
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.buky_campaign_current()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_uid uuid := auth.uid(); v_plan text;
  v_today date := (now() AT TIME ZONE public.buky_tz())::date;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
  v_plan := public.buky_campaign_plan_of(v_uid);
  RETURN jsonb_build_object(
    'plan', v_plan,
    'balance', coalesce((SELECT balance FROM public.buky_balances WHERE user_id = v_uid), 0),
    'history_total', coalesce((SELECT found_total + gift_total FROM public.buky_balances WHERE user_id = v_uid), 0),
    'balance_resets_on', (SELECT min(c.send_ends_on) FROM public.buky_campaigns c
                          WHERE c.plan = v_plan AND NOT c.is_test AND c.balance_reset_at IS NULL AND c.send_ends_on >= v_today),
    'campaigns', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', c.id, 'code', c.code, 'name', c.name, 'status', c.status,
        'send_starts_on', c.send_starts_on, 'send_ends_on', c.send_ends_on, 'close_day', c.close_day,
        'send_days', c.send_ends_on - c.send_starts_on + 1,
        'can_send', c.status = 'open' AND v_today BETWEEN c.send_starts_on AND c.send_ends_on
                    AND (v_plan = 'premium' OR e.user_id IS NULL),
        'participating', e.user_id IS NOT NULL, 'total_sent', coalesce(e.total_sent, 0), 'sends_count', coalesce(e.sends_count, 0),
        'days_done', public.buky_campaign_days_done(v_uid, c.id)) ORDER BY c.send_starts_on)
      FROM (SELECT * FROM public.buky_campaigns WHERE plan = v_plan AND status IN ('open', 'closing', 'scheduled')
            ORDER BY send_starts_on LIMIT 2) c
      LEFT JOIN public.buky_campaign_entries e ON e.campaign_id = c.id AND e.user_id = v_uid), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION public.buky_campaign_ranking(
  p_campaign_id uuid, p_scope text DEFAULT 'city', p_limit integer DEFAULT 25, p_offset integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_uid uuid := auth.uid(); v_scope text := CASE WHEN p_scope = 'national' THEN 'brasil' ELSE p_scope END;
  v_c public.buky_campaigns%ROWTYPE; v_city integer; v_limit integer := least(greatest(coalesce(p_limit, 25), 1), 100);
  v_offset integer := greatest(coalesce(p_offset, 0), 0); v_final boolean; v_items jsonb; v_me jsonb; v_total integer;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
  IF v_scope NOT IN ('city', 'brasil') THEN RAISE EXCEPTION 'invalid_scope' USING ERRCODE = '22023'; END IF;
  SELECT * INTO v_c FROM public.buky_campaigns WHERE id = p_campaign_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'campaign_not_found' USING ERRCODE = 'P0002'; END IF;
  IF v_c.plan <> public.buky_campaign_plan_of(v_uid)
     AND NOT EXISTS (SELECT 1 FROM public.buky_campaign_entries WHERE campaign_id = v_c.id AND user_id = v_uid) THEN
    RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501';
  END IF;
  SELECT coalesce((SELECT city_code FROM public.buky_campaign_entries WHERE campaign_id = v_c.id AND user_id = v_uid),
                  (SELECT city_code FROM public.users WHERE id = v_uid)) INTO v_city;
  v_final := v_c.status = 'closed' AND v_c.published_at IS NOT NULL;

  IF v_final THEN
    WITH rows AS (SELECT r.*, u.name, u.nickname FROM public.buky_campaign_results r JOIN public.users u ON u.id = r.user_id
                  WHERE r.campaign_id = v_c.id AND r.scope = v_scope AND (v_scope = 'brasil' OR r.city_code = v_city))
    SELECT (SELECT count(*) FROM rows),
           coalesce((SELECT jsonb_agg(jsonb_build_object('pos', x.position, 'initials', public.buky_initials(x.name), 'nickname', x.nickname,
                     'bukys', x.total_sent, 'multiplier', x.multiplier, 'score', x.score, 'days_done', x.days_done,
                     'role', x.role, 'me', x.user_id = v_uid) ORDER BY x.position)
                     FROM (SELECT * FROM rows ORDER BY position LIMIT v_limit OFFSET v_offset) x), '[]'::jsonb),
           (SELECT jsonb_build_object('pos', m.position, 'bukys', m.total_sent, 'multiplier', m.multiplier, 'score', m.score,
                     'days_done', m.days_done, 'send_days', m.send_days, 'role', m.role) FROM rows m WHERE m.user_id = v_uid)
      INTO v_total, v_items, v_me;
  ELSE
    WITH rows AS (SELECT e.*, u.name, u.nickname,
                         row_number() OVER (ORDER BY e.total_sent DESC, e.first_sent_at, e.user_id) AS pos
                  FROM public.buky_campaign_entries e JOIN public.users u ON u.id = e.user_id
                  WHERE e.campaign_id = v_c.id AND (v_scope = 'brasil' OR e.city_code = v_city)),
         ranked AS (SELECT *, row_number() OVER (ORDER BY total_sent DESC, first_sent_at, user_id) AS p2 FROM rows)
    SELECT (SELECT count(*) FROM ranked),
           coalesce((SELECT jsonb_agg(jsonb_build_object('pos', x.p2, 'initials', public.buky_initials(x.name), 'nickname', x.nickname,
                     'bukys', x.total_sent, 'multiplier', NULL, 'score', NULL, 'me', x.user_id = v_uid) ORDER BY x.p2)
                     FROM (SELECT * FROM ranked ORDER BY p2 LIMIT v_limit OFFSET v_offset) x), '[]'::jsonb),
           (SELECT jsonb_build_object('pos', m.p2, 'bukys', m.total_sent, 'multiplier', NULL, 'score', NULL,
                     'days_done', public.buky_campaign_days_done(v_uid, v_c.id), 'send_days', v_c.send_ends_on - v_c.send_starts_on + 1)
                     FROM ranked m WHERE m.user_id = v_uid)
      INTO v_total, v_items, v_me;
  END IF;
  RETURN jsonb_build_object('campaign_id', v_c.id, 'name', v_c.name, 'status', v_c.status, 'final', v_final,
                            'scope', v_scope, 'city_code', v_city, 'total', v_total, 'items', v_items, 'me', v_me);
END $$;

CREATE OR REPLACE FUNCTION public.buky_campaign_results_list()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_uid uuid := auth.uid(); v_plan text; v_city integer;
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
  v_plan := public.buky_campaign_plan_of(v_uid);
  SELECT city_code INTO v_city FROM public.users WHERE id = v_uid;
  RETURN coalesce((
    SELECT jsonb_agg(jsonb_build_object(
      'id', c.id, 'code', c.code, 'name', c.name, 'plan', c.plan, 'close_day', c.close_day,
      'my_city', (SELECT jsonb_build_object('pos', r.position, 'role', r.role, 'takes_rank', r.takes_rank, 'days_done', r.days_done,
                    'send_days', r.send_days, 'multiplier', r.multiplier, 'score', r.score, 'bukys', r.total_sent)
                  FROM public.buky_campaign_results r WHERE r.campaign_id = c.id AND r.user_id = v_uid AND r.scope = 'city'),
      'my_brasil', (SELECT jsonb_build_object('pos', r.position, 'role', r.role, 'takes_rank', r.takes_rank, 'days_done', r.days_done,
                    'send_days', r.send_days, 'multiplier', r.multiplier, 'score', r.score, 'bukys', r.total_sent)
                  FROM public.buky_campaign_results r WHERE r.campaign_id = c.id AND r.user_id = v_uid AND r.scope = 'brasil'),
      'top_city', coalesce((SELECT jsonb_agg(jsonb_build_object('pos', r.position, 'initials', public.buky_initials(u.name),
                    'nickname', u.nickname, 'score', r.score) ORDER BY r.position)
                  FROM public.buky_campaign_results r JOIN public.users u ON u.id = r.user_id
                  WHERE r.campaign_id = c.id AND r.scope = 'city' AND r.city_code = v_city AND r.position <= 3), '[]'::jsonb),
      'top_brasil', coalesce((SELECT jsonb_agg(jsonb_build_object('pos', r.position, 'initials', public.buky_initials(u.name),
                    'nickname', u.nickname, 'score', r.score) ORDER BY r.position)
                  FROM public.buky_campaign_results r JOIN public.users u ON u.id = r.user_id
                  WHERE r.campaign_id = c.id AND r.scope = 'brasil' AND r.position <= 3), '[]'::jsonb)
    ) ORDER BY c.close_day DESC, c.plan)
    FROM (SELECT * FROM public.buky_campaigns
          WHERE status = 'closed' AND published_at IS NOT NULL
            AND (plan = v_plan OR EXISTS (SELECT 1 FROM public.buky_campaign_results r WHERE r.campaign_id = buky_campaigns.id AND r.user_id = v_uid))
          ORDER BY close_day DESC, plan LIMIT 12) c), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.buky_my_campaign_prizes()
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN RAISE EXCEPTION 'authentication_required' USING ERRCODE = '42501'; END IF;
  RETURN coalesce((
    SELECT jsonb_agg(jsonb_build_object(
      'result_id', r.id, 'campaign_id', c.id, 'campaign_name', c.name, 'plan', c.plan, 'scope', r.scope, 'city_code', r.city_code,
      'rank', coalesce(r.takes_rank, r.position), 'substitute', r.takes_rank IS NOT NULL,
      'score', r.score, 'days_done', r.days_done, 'send_days', r.send_days, 'multiplier', r.multiplier,
      'delivery_status', r.delivery_status, 'response_deadline', r.response_deadline,
      'prize', jsonb_build_object('title', z.title, 'description', z.description, 'kind', z.kind, 'image_url', z.image_url)
    ) ORDER BY c.close_day DESC, r.scope)
    FROM public.buky_campaign_results r
    JOIN public.buky_campaigns c ON c.id = r.campaign_id AND c.status = 'closed' AND c.published_at IS NOT NULL
    JOIN public.buky_campaign_prizes z ON z.campaign_id = r.campaign_id AND z.scope = r.scope
         AND z.city_code IS NOT DISTINCT FROM r.city_code AND z.rank = coalesce(r.takes_rank, r.position)
    WHERE r.user_id = v_uid AND r.delivery_status <> 'forfeited'
      AND ((r.role = 'titular' AND r.position <= 3) OR r.takes_rank IS NOT NULL)), '[]'::jsonb);
END $$;

-- ---------------------------------------------------------------------------
-- Funciones del admin
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.admin_buky_campaigns(p_month date DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_from date; v_to date;
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  v_from := date_trunc('month', coalesce(p_month, (now() AT TIME ZONE public.buky_tz())::date)::timestamp)::date;
  v_to := (v_from + interval '1 month')::date;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object(
      'id', c.id, 'code', c.code, 'plan', c.plan, 'name', c.name, 'status', c.status, 'is_test', c.is_test,
      'send_starts_on', c.send_starts_on, 'send_ends_on', c.send_ends_on, 'close_day', c.close_day,
      'closed_at', c.closed_at, 'published_at', c.published_at, 'sha256', c.candidates_sha256,
      'response_days', c.response_days, 'is_custom', c.is_custom,
      'participants', (SELECT count(*) FROM public.buky_campaign_entries e WHERE e.campaign_id = c.id),
      'bukys_sent', coalesce((SELECT sum(e.total_sent) FROM public.buky_campaign_entries e WHERE e.campaign_id = c.id), 0),
      'prizes', (SELECT count(*) FROM public.buky_campaign_prizes z WHERE z.campaign_id = c.id)
    ) ORDER BY c.send_starts_on, c.plan)
    FROM public.buky_campaigns c WHERE c.send_starts_on >= v_from AND c.send_starts_on < v_to), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.admin_buky_campaign_set_prize(
  p_campaign_id uuid, p_scope text, p_city_code integer, p_rank integer,
  p_title text, p_description text, p_kind text, p_image_url text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_c public.buky_campaigns%ROWTYPE; v_id uuid;
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  SELECT * INTO v_c FROM public.buky_campaigns WHERE id = p_campaign_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'campaign_not_found' USING ERRCODE = 'P0002'; END IF;
  IF v_c.published_at IS NOT NULL THEN RAISE EXCEPTION 'campaign_published' USING ERRCODE = 'P0001'; END IF;
  IF p_title IS NULL OR char_length(trim(p_title)) < 2 THEN RAISE EXCEPTION 'title_required' USING ERRCODE = '22023'; END IF;
  IF p_scope = 'brasil' THEN p_city_code := NULL; END IF;
  IF p_scope = 'city' THEN
    INSERT INTO public.buky_campaign_prizes (campaign_id, scope, city_code, rank, title, description, kind, image_url)
    VALUES (p_campaign_id, p_scope, p_city_code, p_rank, trim(p_title), coalesce(p_description, ''), p_kind, p_image_url)
    ON CONFLICT (campaign_id, city_code, rank) WHERE scope = 'city'
    DO UPDATE SET title = EXCLUDED.title, description = EXCLUDED.description, kind = EXCLUDED.kind, image_url = EXCLUDED.image_url
    RETURNING id INTO v_id;
  ELSIF p_scope = 'brasil' THEN
    INSERT INTO public.buky_campaign_prizes (campaign_id, scope, city_code, rank, title, description, kind, image_url)
    VALUES (p_campaign_id, p_scope, NULL, p_rank, trim(p_title), coalesce(p_description, ''), p_kind, p_image_url)
    ON CONFLICT (campaign_id, rank) WHERE scope = 'brasil'
    DO UPDATE SET title = EXCLUDED.title, description = EXCLUDED.description, kind = EXCLUDED.kind, image_url = EXCLUDED.image_url
    RETURNING id INTO v_id;
  ELSE
    RAISE EXCEPTION 'invalid_scope' USING ERRCODE = '22023';
  END IF;
  RETURN v_id;
END $$;

CREATE OR REPLACE FUNCTION public.admin_buky_campaign_prizes(p_campaign_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object(
      'id', z.id, 'campaign_id', z.campaign_id, 'scope', z.scope, 'city_code', z.city_code, 'rank', z.rank,
      'title', z.title, 'description', z.description, 'kind', z.kind, 'image_url', z.image_url)
    ORDER BY z.scope, z.city_code NULLS FIRST, z.rank)
    FROM public.buky_campaign_prizes z WHERE z.campaign_id = p_campaign_id), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.admin_buky_campaign_delete_prize(p_prize_id uuid)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_pub timestamptz;
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  SELECT c.published_at INTO v_pub FROM public.buky_campaign_prizes z JOIN public.buky_campaigns c ON c.id = z.campaign_id WHERE z.id = p_prize_id;
  IF v_pub IS NOT NULL THEN RAISE EXCEPTION 'campaign_published' USING ERRCODE = 'P0001'; END IF;
  DELETE FROM public.buky_campaign_prizes WHERE id = p_prize_id;
  RETURN FOUND;
END $$;

-- Define una campaña con fechas y duración propias: crea el par Freemium + Premium con el mismo código.
-- Reemplaza las campañas automáticas aún no abiertas y sin participantes que se crucen; rechaza otros cruces.
CREATE OR REPLACE FUNCTION public.admin_buky_campaign_define(
  p_name text, p_starts_on date, p_ends_on date, p_response_days integer DEFAULT NULL, p_code text DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_today date := (now() AT TIME ZONE public.buky_tz())::date;
  v_code text; v_plan text; v_status text; v_ids jsonb := '[]'::jsonb; v_id uuid; o record;
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  IF p_name IS NULL OR char_length(trim(p_name)) < 2 THEN RAISE EXCEPTION 'name_required' USING ERRCODE = '22023'; END IF;
  IF p_starts_on IS NULL OR p_ends_on IS NULL OR p_ends_on < p_starts_on OR p_ends_on - p_starts_on + 1 > 62 THEN
    RAISE EXCEPTION 'invalid_period' USING ERRCODE = '22023'; END IF;
  IF p_starts_on < v_today THEN RAISE EXCEPTION 'start_in_past' USING ERRCODE = '22023'; END IF;
  v_code := coalesce(nullif(trim(p_code), ''), 'C' || to_char(p_starts_on, 'YYYYMMDD') || '-' || to_char(p_ends_on, 'YYYYMMDD'));
  IF EXISTS (SELECT 1 FROM public.buky_campaigns WHERE code = v_code) THEN RAISE EXCEPTION 'code_exists' USING ERRCODE = 'P0001'; END IF;
  FOR o IN SELECT DISTINCT ON (c.code) c.code, c.is_custom, c.status,
                  EXISTS (SELECT 1 FROM public.buky_campaign_entries e JOIN public.buky_campaigns x ON x.id = e.campaign_id WHERE x.code = c.code) AS has_entries
           FROM public.buky_campaigns c WHERE c.send_starts_on <= p_ends_on AND c.send_ends_on >= p_starts_on ORDER BY c.code LOOP
    IF o.is_custom OR o.status <> 'scheduled' OR o.has_entries THEN RAISE EXCEPTION 'overlaps_existing' USING ERRCODE = 'P0001'; END IF;
    DELETE FROM public.buky_campaign_prizes WHERE campaign_id IN (SELECT id FROM public.buky_campaigns WHERE code = o.code);
    DELETE FROM public.buky_campaigns WHERE code = o.code;
  END LOOP;
  v_status := CASE WHEN v_today >= p_starts_on THEN 'open' ELSE 'scheduled' END;
  FOREACH v_plan IN ARRAY ARRAY['free', 'premium'] LOOP
    INSERT INTO public.buky_campaigns (code, plan, name, send_starts_on, send_ends_on, close_day, status, response_days, is_custom)
    VALUES (v_code, v_plan, trim(p_name), p_starts_on, p_ends_on, p_ends_on + 1, v_status, p_response_days, true)
    RETURNING id INTO v_id;
    v_ids := v_ids || to_jsonb(v_id);
  END LOOP;
  RETURN jsonb_build_object('code', v_code, 'status', v_status, 'campaign_ids', v_ids);
END $$;

-- Edita nombre, fechas y plazo del ganador de una campaña que aún no tiene participantes ni cierre (ambos planes).
-- Con participantes solo se puede cambiar el nombre y el plazo.
CREATE OR REPLACE FUNCTION public.admin_buky_campaign_update(
  p_code text, p_name text, p_starts_on date, p_ends_on date, p_response_days integer DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_today date := (now() AT TIME ZONE public.buky_tz())::date; v_has boolean; v_first public.buky_campaigns%ROWTYPE; v_dates boolean;
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  SELECT * INTO v_first FROM public.buky_campaigns WHERE code = p_code ORDER BY plan LIMIT 1;
  IF NOT FOUND THEN RAISE EXCEPTION 'campaign_not_found' USING ERRCODE = 'P0002'; END IF;
  IF EXISTS (SELECT 1 FROM public.buky_campaigns WHERE code = p_code AND status IN ('closing', 'closed')) THEN
    RAISE EXCEPTION 'campaign_closed' USING ERRCODE = 'P0001'; END IF;
  IF p_name IS NULL OR char_length(trim(p_name)) < 2 THEN RAISE EXCEPTION 'name_required' USING ERRCODE = '22023'; END IF;
  v_dates := p_starts_on IS DISTINCT FROM v_first.send_starts_on OR p_ends_on IS DISTINCT FROM v_first.send_ends_on;
  IF v_dates THEN
    SELECT EXISTS (SELECT 1 FROM public.buky_campaign_entries e JOIN public.buky_campaigns x ON x.id = e.campaign_id WHERE x.code = p_code) INTO v_has;
    IF v_has THEN RAISE EXCEPTION 'has_participants' USING ERRCODE = 'P0001'; END IF;
    IF p_starts_on IS NULL OR p_ends_on IS NULL OR p_ends_on < p_starts_on OR p_ends_on - p_starts_on + 1 > 62 THEN
      RAISE EXCEPTION 'invalid_period' USING ERRCODE = '22023'; END IF;
    IF p_starts_on < v_today AND p_starts_on <> v_first.send_starts_on THEN RAISE EXCEPTION 'start_in_past' USING ERRCODE = '22023'; END IF;
    IF EXISTS (SELECT 1 FROM public.buky_campaigns o WHERE o.code <> p_code AND o.send_starts_on <= p_ends_on AND o.send_ends_on >= p_starts_on) THEN
      RAISE EXCEPTION 'overlaps_existing' USING ERRCODE = 'P0001'; END IF;
    UPDATE public.buky_campaigns SET send_starts_on = p_starts_on, send_ends_on = p_ends_on, close_day = p_ends_on + 1,
           status = CASE WHEN v_today >= p_starts_on THEN 'open' ELSE 'scheduled' END
    WHERE code = p_code;
  END IF;
  UPDATE public.buky_campaigns SET name = trim(p_name), response_days = p_response_days, is_custom = true WHERE code = p_code;
  RETURN jsonb_build_object('code', p_code, 'updated', true);
END $$;

-- Cancela una campaña sin participantes (y sus premios cargados), en ambos planes.
CREATE OR REPLACE FUNCTION public.admin_buky_campaign_cancel(p_code text)
RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM public.buky_campaigns WHERE code = p_code) THEN RAISE EXCEPTION 'campaign_not_found' USING ERRCODE = 'P0002'; END IF;
  IF EXISTS (SELECT 1 FROM public.buky_campaigns WHERE code = p_code AND status <> 'scheduled' AND status <> 'open')
     OR EXISTS (SELECT 1 FROM public.buky_campaign_entries e JOIN public.buky_campaigns x ON x.id = e.campaign_id WHERE x.code = p_code) THEN
    RAISE EXCEPTION 'has_participants' USING ERRCODE = 'P0001'; END IF;
  DELETE FROM public.buky_campaign_prizes WHERE campaign_id IN (SELECT id FROM public.buky_campaigns WHERE code = p_code);
  DELETE FROM public.buky_campaigns WHERE code = p_code;
  RETURN true;
END $$;

-- Aviso (campana + correo) al ganador de un premio: reutiliza el tipo "buky_raffle_won" del paso 42 (idempotente por resultado).
CREATE OR REPLACE FUNCTION public.buky_campaign_notify_winner(p_result_id uuid, p_substitute boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE r public.buky_campaign_results; c public.buky_campaigns; v_rank smallint; v_prize text; v_place text; v_days integer;
BEGIN
  SELECT * INTO r FROM public.buky_campaign_results WHERE id = p_result_id;
  IF NOT FOUND THEN RETURN; END IF;
  SELECT * INTO c FROM public.buky_campaigns WHERE id = r.campaign_id;
  v_days := coalesce(c.response_days, public.buky_setting_num('winner_response_days', 15)::integer);
  v_rank := coalesce(r.takes_rank, r.position);
  SELECT z.title INTO v_prize FROM public.buky_campaign_prizes z
  WHERE z.campaign_id = r.campaign_id AND z.scope = r.scope AND z.city_code IS NOT DISTINCT FROM r.city_code AND z.rank = v_rank;
  IF v_prize IS NULL THEN RETURN; END IF;
  v_place := CASE WHEN r.scope = 'brasil' THEN 'no Brasil'
                  ELSE 'em ' || coalesce((SELECT name FROM public.br_cities WHERE code = r.city_code), 'sua cidade') END;
  PERFORM public.notify_event(r.user_id, 'buky_raffle_won', 'campaign-win:' || r.id::text,
    CASE WHEN p_substitute THEN 'O prêmio da campanha passou para você! 🎉' ELSE 'Você ficou em ' || v_rank || 'º ' || v_place || '! 🎉' END,
    CASE WHEN p_substitute THEN 'O prêmio "' || v_prize || '" da campanha ' || c.name || ' agora é seu (' || v_rank || 'º lugar ' || v_place || '). Abra o app e responda em até ' || v_days || ' dias.'
         ELSE 'Parabéns! Você conquistou o prêmio "' || v_prize || '" na campanha ' || c.name || '. Abra o app para ver os detalhes e responder em até ' || v_days || ' dias.' END);
END $$;

-- «Cerrar y calcular»: cierra antes de tiempo (p_force) o en el día de cierre. Idempotente.
CREATE OR REPLACE FUNCTION public.admin_buky_campaign_close(p_campaign_id uuid, p_force boolean DEFAULT true)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  RETURN public.buky_campaign_compute(p_campaign_id, coalesce(p_force, true), now());
END $$;

CREATE OR REPLACE FUNCTION public.admin_buky_campaign_publish(p_campaign_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE v_c public.buky_campaigns%ROWTYPE; v_days integer; v_n integer;
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  SELECT * INTO v_c FROM public.buky_campaigns WHERE id = p_campaign_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'campaign_not_found' USING ERRCODE = 'P0002'; END IF;
  v_days := coalesce(v_c.response_days, public.buky_setting_num('winner_response_days', 15)::integer);
  IF v_c.status <> 'closed' THEN RAISE EXCEPTION 'campaign_not_closed' USING ERRCODE = 'P0001'; END IF;
  IF v_c.published_at IS NOT NULL THEN RETURN jsonb_build_object('published', true, 'duplicate', true); END IF;
  UPDATE public.buky_campaigns SET published_at = now() WHERE id = p_campaign_id;
  UPDATE public.buky_campaign_results r SET response_deadline = now() + make_interval(days => v_days)
  WHERE r.campaign_id = p_campaign_id AND r.role = 'titular' AND r.position <= 3
    AND EXISTS (SELECT 1 FROM public.buky_campaign_prizes z WHERE z.campaign_id = r.campaign_id AND z.scope = r.scope
                AND z.city_code IS NOT DISTINCT FROM r.city_code AND z.rank = r.position);
  GET DIAGNOSTICS v_n = ROW_COUNT;
  PERFORM public.buky_campaign_notify_winner(r.id, false) FROM public.buky_campaign_results r
   WHERE r.campaign_id = p_campaign_id AND r.response_deadline IS NOT NULL;
  RETURN jsonb_build_object('published', true, 'duplicate', false, 'winners', v_n);
END $$;

-- Pasa el premio de un titular que no responde al siguiente suplente del mismo ranking.
CREATE OR REPLACE FUNCTION public.admin_buky_campaign_pass_prize(p_result_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_r public.buky_campaign_results%ROWTYPE; v_s public.buky_campaign_results%ROWTYPE;
  v_rank smallint; v_days integer;
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  SELECT * INTO v_r FROM public.buky_campaign_results WHERE id = p_result_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'result_not_found' USING ERRCODE = 'P0002'; END IF;
  v_days := coalesce((SELECT response_days FROM public.buky_campaigns WHERE id = v_r.campaign_id),
                     public.buky_setting_num('winner_response_days', 15)::integer);
  IF NOT EXISTS (SELECT 1 FROM public.buky_campaigns WHERE id = v_r.campaign_id AND published_at IS NOT NULL) THEN
    RAISE EXCEPTION 'campaign_not_published' USING ERRCODE = 'P0001'; END IF;
  IF v_r.delivery_status IN ('forfeited', 'delivered') OR NOT ((v_r.role = 'titular' AND v_r.position <= 3) OR v_r.takes_rank IS NOT NULL) THEN
    RAISE EXCEPTION 'not_a_pending_winner' USING ERRCODE = 'P0001'; END IF;
  v_rank := coalesce(v_r.takes_rank, v_r.position);
  SELECT * INTO v_s FROM public.buky_campaign_results
  WHERE campaign_id = v_r.campaign_id AND scope = v_r.scope AND city_code IS NOT DISTINCT FROM v_r.city_code
    AND role = 'suplente' AND takes_rank IS NULL ORDER BY position LIMIT 1 FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'no_substitute_left' USING ERRCODE = 'P0001'; END IF;
  UPDATE public.buky_campaign_results SET delivery_status = 'forfeited' WHERE id = v_r.id;
  UPDATE public.buky_campaign_results SET takes_rank = v_rank, passed_from = v_r.id,
         response_deadline = now() + make_interval(days => v_days) WHERE id = v_s.id;
  PERFORM public.buky_campaign_notify_winner(v_s.id, true);
  RETURN jsonb_build_object('passed', true, 'rank', v_rank, 'from_result_id', v_r.id, 'to_result_id', v_s.id, 'to_user_id', v_s.user_id);
END $$;

CREATE OR REPLACE FUNCTION public.admin_buky_campaign_results(p_campaign_id uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
  IF NOT public.is_admin() THEN RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501'; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object(
      'result_id', r.id, 'scope', r.scope, 'city_code', r.city_code, 'position', r.position, 'role', r.role,
      'takes_rank', r.takes_rank, 'score', r.score, 'multiplier', r.multiplier, 'days_done', r.days_done, 'send_days', r.send_days,
      'total_sent', r.total_sent, 'delivery_status', r.delivery_status, 'response_deadline', r.response_deadline,
      'user_id', u.id, 'name', u.name, 'nickname', u.nickname, 'email', u.email, 'phone', u.phone)
    ORDER BY r.scope, r.city_code NULLS FIRST, r.position)
    FROM public.buky_campaign_results r JOIN public.users u ON u.id = r.user_id
    WHERE r.campaign_id = p_campaign_id AND (r.role <> 'participante' OR r.position <= 10)), '[]'::jsonb);
END $$;

-- ---------------------------------------------------------------------------
-- Permisos: internas solo service_role; atleta y admin por RPC (el admin se valida dentro)
-- ---------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.buky_campaign_notify_winner(uuid, boolean) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.buky_setting_text(text, text),
  public.buky_campaign_month_name(date), public.buky_campaign_plan_of(uuid),
  public.buky_campaign_multiplier(integer, integer), public.buky_campaign_days_done(uuid, uuid),
  public.buky_campaign_generate(timestamptz), public.buky_campaign_reassign_user(uuid),
  public.buky_users_campaign_plan_trg(), public.buky_campaign_compute(uuid, boolean, timestamptz),
  public.buky_campaign_reset_run(timestamptz, boolean), public.buky_campaign_tick(timestamptz)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.buky_campaign_generate(timestamptz), public.buky_campaign_compute(uuid, boolean, timestamptz),
  public.buky_campaign_reset_run(timestamptz, boolean), public.buky_campaign_tick(timestamptz),
  public.buky_campaign_reassign_user(uuid) TO service_role;
REVOKE ALL ON FUNCTION public.buky_campaign_send(uuid, integer, text), public.buky_campaign_current(),
  public.buky_campaign_ranking(uuid, text, integer, integer), public.buky_campaign_results_list(), public.buky_my_campaign_prizes(),
  public.admin_buky_campaigns(date), public.admin_buky_campaign_set_prize(uuid, text, integer, integer, text, text, text, text),
  public.admin_buky_campaign_delete_prize(uuid), public.admin_buky_campaign_prizes(uuid), public.admin_buky_campaign_close(uuid, boolean),
  public.admin_buky_campaign_publish(uuid), public.admin_buky_campaign_pass_prize(uuid), public.admin_buky_campaign_results(uuid),
  public.admin_buky_campaign_define(text, date, date, integer, text), public.admin_buky_campaign_update(text, text, date, date, integer),
  public.admin_buky_campaign_cancel(text)
  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.buky_campaign_send(uuid, integer, text), public.buky_campaign_current(),
  public.buky_campaign_ranking(uuid, text, integer, integer), public.buky_campaign_results_list(), public.buky_my_campaign_prizes(),
  public.admin_buky_campaigns(date), public.admin_buky_campaign_set_prize(uuid, text, integer, integer, text, text, text, text),
  public.admin_buky_campaign_delete_prize(uuid), public.admin_buky_campaign_prizes(uuid), public.admin_buky_campaign_close(uuid, boolean),
  public.admin_buky_campaign_publish(uuid), public.admin_buky_campaign_pass_prize(uuid), public.admin_buky_campaign_results(uuid),
  public.admin_buky_campaign_define(text, date, date, integer, text), public.admin_buky_campaign_update(text, text, date, date, integer),
  public.admin_buky_campaign_cancel(text)
  TO authenticated, service_role;

-- Calendario inicial y tick programado cada 5 minutos (hora de São Paulo dentro de las funciones).
SELECT public.buky_campaign_generate();
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname IN ('buky-campaign-tick', 'buky-campaign-generate');
    PERFORM cron.schedule('buky-campaign-tick', '*/5 * * * *', 'SELECT public.buky_campaign_tick()');
  ELSE
    RAISE NOTICE 'pg_cron no está instalado: programar public.buky_campaign_tick() cada 5 minutos';
  END IF;
END $$;

COMMIT;
