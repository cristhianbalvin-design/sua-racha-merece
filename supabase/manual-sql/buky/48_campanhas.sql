BEGIN;

-- Valores nuevos: no sobrescribir decisiones ya configuradas por el administrador.
INSERT INTO public.app_settings (key, value, description) VALUES
 ('campaign_reset_time', '"23:59"'::jsonb, 'Hora local del reseteo mensual'),
 ('campaign_city_prizes_mode', '"only_with_prizes"'::jsonb, 'Ciudades premiadas'),
 ('campaign_city_min_participants', '0'::jsonb, 'Participantes mínimos por ciudad'),
 ('trainings_per_day_free', '1'::jsonb, 'Entrenamientos diarios Freemium con Bukys'),
 ('trainings_per_day_premium', '3'::jsonb, 'Entrenamientos diarios Premium con Bukys'),
 ('free_training_counts_as_day', 'true'::jsonb, 'Treino livre cuenta para constancia'),
 ('winner_response_days', '15'::jsonb, 'Plazo de respuesta del ganador'),
 ('sponsor3buk_video_max_seconds', '60'::jsonb, 'Duración máxima del video'),
 ('sponsor3buk_video_max_mb', '100'::jsonb, 'Tamaño máximo del video')
ON CONFLICT (key) DO NOTHING;
-- Los topes de Bukys existentes son buky_daily_cap_total y buky_daily_cap_premium.

CREATE TABLE IF NOT EXISTS public.buky_campaigns (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 code text NOT NULL,
 plan text NOT NULL CHECK (plan IN ('free','premium')),
 name text NOT NULL,
 send_starts_on date NOT NULL,
 send_ends_on date NOT NULL,
 close_day date NOT NULL,
 status text NOT NULL DEFAULT 'open' CHECK (status IN ('open','closing','closed')),
 is_test boolean NOT NULL DEFAULT false,
 closed_at timestamptz,
 candidates_snapshot jsonb,
 candidates_sha256 text,
 UNIQUE (code, plan),
 CHECK (send_starts_on <= send_ends_on AND close_day = send_ends_on + 1)
);

CREATE TABLE IF NOT EXISTS public.buky_campaign_sends (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 campaign_id uuid NOT NULL REFERENCES public.buky_campaigns(id),
 user_id uuid NOT NULL REFERENCES public.users(id),
 amount integer NOT NULL CHECK (amount > 0),
 city_code integer NOT NULL REFERENCES public.br_cities(code),
 plan_at_send text NOT NULL CHECK (plan_at_send IN ('free','premium')),
 ledger_id bigint NOT NULL UNIQUE REFERENCES public.buky_ledger(id),
 idempotency_key text NOT NULL,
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
 plan text NOT NULL CHECK (plan IN ('free','premium')),
 first_sent_at timestamptz NOT NULL,
 PRIMARY KEY (campaign_id, user_id)
);

CREATE TABLE IF NOT EXISTS public.buky_campaign_prizes (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 campaign_id uuid NOT NULL REFERENCES public.buky_campaigns(id),
 scope text NOT NULL CHECK (scope IN ('city','brasil')),
 city_code integer REFERENCES public.br_cities(code),
 rank smallint NOT NULL CHECK (rank BETWEEN 1 AND 3),
 title text NOT NULL,
 description text NOT NULL DEFAULT '',
 kind text NOT NULL CHECK (kind IN ('physical','virtual')),
 image_url text,
 CHECK ((scope = 'city' AND city_code IS NOT NULL) OR (scope = 'brasil' AND city_code IS NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS buky_campaign_prizes_city_unique ON public.buky_campaign_prizes (campaign_id, city_code, rank) WHERE scope = 'city';
CREATE UNIQUE INDEX IF NOT EXISTS buky_campaign_prizes_brasil_unique ON public.buky_campaign_prizes (campaign_id, rank) WHERE scope = 'brasil';

CREATE TABLE IF NOT EXISTS public.buky_campaign_results (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 campaign_id uuid NOT NULL REFERENCES public.buky_campaigns(id),
 user_id uuid NOT NULL REFERENCES public.users(id),
 scope text NOT NULL CHECK (scope IN ('city','brasil')),
 city_code integer REFERENCES public.br_cities(code),
 position integer NOT NULL CHECK (position > 0),
 role text NOT NULL CHECK (role IN ('titular','suplente')),
 days_done integer NOT NULL CHECK (days_done >= 0),
 send_days integer NOT NULL CHECK (send_days > 0),
 constancy numeric NOT NULL,
 multiplier numeric NOT NULL,
 score numeric NOT NULL,
 total_sent integer NOT NULL,
 prize_id uuid REFERENCES public.buky_campaign_prizes(id),
 delivery_status text NOT NULL DEFAULT 'pending',
 response_deadline timestamptz,
 passed_from uuid REFERENCES public.buky_campaign_results(id),
 CHECK ((scope = 'city' AND city_code IS NOT NULL) OR (scope = 'brasil' AND city_code IS NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS buky_campaign_results_city_unique ON public.buky_campaign_results (campaign_id, city_code, position) WHERE scope = 'city';
CREATE UNIQUE INDEX IF NOT EXISTS buky_campaign_results_brasil_unique ON public.buky_campaign_results (campaign_id, position) WHERE scope = 'brasil';
CREATE INDEX IF NOT EXISTS buky_campaign_results_user_idx ON public.buky_campaign_results (user_id);

CREATE TABLE IF NOT EXISTS public.buky_monthly_resets (
 user_id uuid NOT NULL REFERENCES public.users(id),
 month date NOT NULL CHECK (month = date_trunc('month', month::timestamp)::date),
 amount integer NOT NULL CHECK (amount >= 0),
 ledger_id bigint UNIQUE REFERENCES public.buky_ledger(id),
 created_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY (user_id, month)
);

ALTER TABLE public.buky_campaigns ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_campaign_sends ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_campaign_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_campaign_prizes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_campaign_results ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buky_monthly_resets ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.buky_campaigns, public.buky_campaign_sends, public.buky_campaign_entries,
 public.buky_campaign_prizes, public.buky_campaign_results, public.buky_monthly_resets FROM PUBLIC, anon, authenticated;

-- Crea ambos planes para el mes local actual y los dos meses siguientes.
CREATE OR REPLACE FUNCTION public.buky_campaign_generate()
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
 v_month date;
 v_last date;
 v_half integer;
 v_plan text;
BEGIN
 FOR v_month IN SELECT (date_trunc('month', now() AT TIME ZONE public.buky_tz()) + (n || ' months')::interval)::date
                FROM pg_catalog.generate_series(0, 2) AS n LOOP
  v_last := (v_month + interval '1 month - 1 day')::date;
  FOR v_half IN 1..2 LOOP
   FOREACH v_plan IN ARRAY ARRAY['free','premium'] LOOP
    INSERT INTO public.buky_campaigns (code, plan, name, send_starts_on, send_ends_on, close_day)
    VALUES (to_char(v_month, 'YYYY-MM') || '-' || v_half, v_plan,
            'Campanha ' || to_char(v_month, 'MM/YYYY') || ' - ' || v_half,
            v_month + CASE WHEN v_half = 1 THEN 0 ELSE 15 END,
            CASE WHEN v_half = 1 THEN v_month + 13 ELSE v_last - 1 END,
            CASE WHEN v_half = 1 THEN v_month + 14 ELSE v_last END)
    ON CONFLICT (code, plan) DO NOTHING;
   END LOOP;
  END LOOP;
 END LOOP;
END;
$$;
REVOKE ALL ON FUNCTION public.buky_campaign_generate() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.buky_campaign_generate() TO service_role;
SELECT public.buky_campaign_generate();
DO $$
BEGIN
 IF EXISTS (SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'pg_cron') THEN
  PERFORM cron.unschedule(jobid) FROM cron.job WHERE jobname = 'buky-campaign-generate';
  -- Mediodía UTC cae en el mismo día de São Paulo; la función calcula el mes local.
  PERFORM cron.schedule('buky-campaign-generate', '0 12 * * *', 'SELECT public.buky_campaign_generate()');
 ELSE
  RAISE NOTICE 'pg_cron no está instalado: programar buky_campaign_generate() diariamente';
 END IF;
END;
$$;
COMMIT;
BEGIN;

-- Cálculo puro: las comparaciones enteras evitan redondear los umbrales.
CREATE OR REPLACE FUNCTION public.buky_campaign_multiplier(p_days_done integer, p_send_days integer)
RETURNS numeric LANGUAGE plpgsql IMMUTABLE SECURITY DEFINER SET search_path TO '' AS $$
BEGIN
 IF p_send_days IS NULL OR p_send_days <= 0 OR p_days_done IS NULL
    OR p_days_done < 0 OR p_days_done > p_send_days THEN
  RAISE EXCEPTION 'invalid_constancy' USING ERRCODE = '22023';
 END IF;
 RETURN CASE WHEN p_days_done = p_send_days THEN 1.5::numeric
             WHEN p_days_done::numeric * 10 >= p_send_days::numeric * 7 THEN 1.3::numeric
             WHEN p_days_done::numeric * 2 >= p_send_days::numeric THEN 1.1::numeric
             ELSE 1::numeric END;
END;
$$;
REVOKE ALL ON FUNCTION public.buky_campaign_multiplier(integer, integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.buky_campaign_multiplier(integer, integer) TO service_role;

COMMIT;
