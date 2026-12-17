-- 68 · Avisos de regalo de Bukys (B11) y avisos en tiempo real (B13)
-- Base: definición vigente de admin_buky_gift (comprobada contra producción el 17/12/2026).
--   * 1 tipo de aviso nuevo: buky_gift (en la app y push).
--   * admin_buky_gift reemplazada con CREATE OR REPLACE (conserva permisos); solo agrega el aviso.
--   * La tabla notifications entra en la publicación supabase_realtime.
-- No toca saldos ni movimientos existentes. Ejecutar antes el ensayo 68_regalo_y_tiempo_real_ensayo.sql.
BEGIN;

INSERT INTO public.notification_types (kind, label, description, audience, in_app_enabled, email_enabled, push_enabled, legacy, implemented) VALUES
  ('buky_gift', 'Bukys de presente', 'O atleta recebeu Bukys de presente da 3buk.', 'athlete', true, false, true, false, true)
ON CONFLICT (kind) DO NOTHING;

-- B11: el regalo del administrador avisa al atleta (en la app y por push).
-- Igual que la versión vigente; solo se agrega el aviso cuando el movimiento no es duplicado.
CREATE OR REPLACE FUNCTION public.admin_buky_gift(p_user_id uuid, p_amount integer, p_note text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO '' AS $$
DECLARE
  v_move jsonb;
BEGIN
  IF NOT public.is_admin() THEN
    RAISE EXCEPTION 'forbidden' USING ERRCODE = '42501';
  END IF;
  IF p_amount IS NULL OR p_amount < 1 OR p_amount > 1000 THEN
    RAISE EXCEPTION 'invalid_amount' USING ERRCODE = '22023';
  END IF;
  IF p_note IS NULL OR char_length(trim(p_note)) < 3 THEN
    RAISE EXCEPTION 'note_required' USING ERRCODE = '22023';
  END IF;
  v_move := public.apply_buky_movement(p_user_id, 'gift', p_amount, 'admin', auth.uid()::text, NULL, trim(p_note));
  IF coalesce((v_move->>'duplicate')::boolean, false) = false THEN
    PERFORM public.notify_user(p_user_id, 'buky_gift',
      CASE WHEN p_amount = 1 THEN 'Você recebeu 1 Buky de presente' ELSE 'Você recebeu ' || p_amount || ' Bukys de presente' END,
      'A 3buk ' || CASE WHEN p_amount = 1 THEN 'colocou 1 Buky' ELSE 'colocou ' || p_amount || ' Bukys' END
        || ' na sua bolsa. Você pode enviá-los ao ranking mensal; presentes não contam para o Kit 3buk.');
  END IF;
  RETURN v_move;
END;
$$;

-- B13: los avisos nuevos llegan a la app abierta en tiempo real (Realtime respeta la política
-- "Users see own notifications": cada usuario solo recibe los suyos).
DO $pub$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_catalog.pg_publication WHERE pubname = 'supabase_realtime')
     AND NOT EXISTS (SELECT 1 FROM pg_catalog.pg_publication_tables WHERE pubname = 'supabase_realtime' AND schemaname = 'public' AND tablename = 'notifications') THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.notifications;
  END IF;
END $pub$;

COMMIT;
