import { supabase } from '@/lib/supabase';

/**
 * SQL 70/71: las listas ya no leen event_photos.image_url. Muestran la vista previa con marca de agua
 * (preview_url) y, si aún falta, piden la URL original por buky_photo_originals, que solo responde a
 * admin, al fotógrafo de la foto o a quien ya la tiene.
 */
export async function withDisplayUrls<T extends { id: string; preview_url?: string | null }>(rows: T[]): Promise<(T & { image_url: string })[]> {
  const missing = rows.filter((r) => !r.preview_url).map((r) => r.id);
  const originals = new Map<string, string>();
  if (missing.length) {
    const { data, error } = await supabase.rpc('buky_photo_originals', { p_ids: missing });
    if (!error) for (const o of (data ?? []) as { id: string; image_url: string }[]) originals.set(o.id, o.image_url);
  }
  return rows.map((r) => ({ ...r, image_url: r.preview_url || originals.get(r.id) || '' }));
}
