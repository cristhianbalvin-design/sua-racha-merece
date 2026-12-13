-- Fase 1: límites comunes y elegibilidad del Patrocínio 3buk.
-- Ejecutar después del paso 51. Reejecutable; vuelve a fijar estos valores de lanzamiento.
-- No altera el historial ni concede Premium: la asignación sigue siendo manual (paso 38).
BEGIN;

INSERT INTO public.app_settings (key, value, description) VALUES
  ('buky_daily_cap_total', '21'::jsonb, 'Máximo diario de Bukys Freemium'),
  ('buky_daily_cap_premium', '21'::jsonb, 'Máximo diario de Bukys Premium'),
  ('buky_daily_sessions_freemium', '1'::jsonb, 'Entrenamientos diarios Freemium'),
  ('buky_daily_sessions_premium', '3'::jsonb, 'Entrenamientos diarios Premium'),
  ('sponsor3buk_min_history', '0'::jsonb, 'Sin mínimo histórico para Patrocínio 3buk; sigue requiriendo Premium e invitación')
ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value, description = EXCLUDED.description, updated_at = now();

COMMIT;
