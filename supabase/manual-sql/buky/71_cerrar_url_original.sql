-- 71 · Vista previa con marca de agua, parte 2 de 2: cerrar la lectura directa de la URL original.
-- Aplicar SOLO después de: SQL 70, desplegar las Edge Functions (match-face, upload-event-photo,
-- generate-photo-previews), fusionar el front y generar las vistas previas de todas las fotos.
-- Desde aquí, anon y authenticated ya no leen event_photos.image_url; la URL original llega por
-- check_and_register_download (al descargar) y buky_photo_originals (admin, fotógrafo o dueño).
-- Reversible: GRANT SELECT (image_url) ON public.event_photos TO anon, authenticated;
BEGIN;

REVOKE SELECT (image_url) ON public.event_photos FROM anon, authenticated;

DO $chk$
BEGIN
  IF has_column_privilege('anon', 'public.event_photos', 'image_url', 'SELECT')
     OR has_column_privilege('authenticated', 'public.event_photos', 'image_url', 'SELECT') THEN
    RAISE EXCEPTION '71_FAIL image_url sigue legible';
  END IF;
  IF EXISTS (SELECT 1 FROM public.event_photos WHERE status = 'published' AND preview_url IS NULL) THEN
    RAISE EXCEPTION '71_FAIL hay fotos publicadas sin vista previa: generar antes desde admin > Fotos de eventos';
  END IF;
END $chk$;

COMMIT;
