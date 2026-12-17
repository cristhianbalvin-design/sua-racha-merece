// ============================================================
// 3BUK · Edge Function generate-photo-previews (verify_jwt ACTIVADO, solo admin)
//
// Genera la vista previa con marca de agua de las fotos que aún no la tienen (SQL 70).
// Cada llamada procesa un lote pequeño y devuelve cuántas quedan; el admin la llama en bucle
// desde admin > Fotos de eventos hasta llegar a 0. Usa el servicio de Railway (/preview).
// Secrets: RAILWAY_SERVICE_URL (opcional) y SERVICE_SECRET.
// ============================================================
import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.39.3";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });

const PUBLIC_PREFIX = "/storage/v1/object/public/event-photos/";

/** Ruta dentro del bucket a partir de la URL pública guardada en image_url. */
export function storagePath(imageUrl: string): string | null {
  const i = imageUrl.indexOf(PUBLIC_PREFIX);
  if (i < 0) return null;
  return decodeURIComponent(imageUrl.slice(i + PUBLIC_PREFIX.length).split("?")[0]);
}

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) return json({ error: "Missing Authorization header" }, 401);

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const caller = createClient(supabaseUrl, Deno.env.get("SUPABASE_ANON_KEY") ?? "", {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: { user }, error: authError } = await caller.auth.getUser(authHeader.replace("Bearer ", ""));
    if (authError || !user) return json({ error: "Unauthorized" }, 401);

    const admin = createClient(supabaseUrl, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");
    const { data: me } = await admin.from("users").select("role").eq("id", user.id).maybeSingle();
    if (me?.role !== "ADMIN") return json({ error: "forbidden" }, 403);

    const body = await req.json().catch(() => ({}));
    const limit = Math.min(Math.max(Number(body?.limit) || 6, 1), 12);

    const railwayUrl = (Deno.env.get("RAILWAY_SERVICE_URL") ?? "https://sua-racha-merece-production.up.railway.app").replace(/\/$/, "");
    const serviceSecret = Deno.env.get("SERVICE_SECRET") ?? "";

    // Las que fallaron en esta misma tanda no se repiten: el cliente manda sus ids en skip.
    const skip: string[] = Array.isArray(body?.skip) ? body.skip.filter((x: unknown) => typeof x === "string").slice(0, 500) : [];
    let query = admin.from("event_photos").select("id, image_url").is("preview_url", null).order("created_at").limit(limit);
    if (skip.length) query = query.not("id", "in", `(${skip.join(",")})`);
    const { data: photos, error: listError } = await query;
    if (listError) throw listError;

    const failed: string[] = [];
    let processed = 0;
    for (const photo of photos ?? []) {
      try {
        const path = storagePath(photo.image_url);
        if (!path) throw new Error("url fuera del bucket");
        const { data: original, error: downloadError } = await admin.storage.from("event-photos").download(path);
        if (downloadError || !original) throw downloadError ?? new Error("sin archivo");

        const form = new FormData();
        form.append("file", original, "foto.jpg");
        const res = await fetch(`${railwayUrl}/preview`, {
          method: "POST",
          headers: { "X-Service-Secret": serviceSecret },
          body: form,
        });
        if (!res.ok) throw new Error(`preview ${res.status}`);
        const bytes = new Uint8Array(await res.arrayBuffer());

        const previewPath = `previews/${path.replace(/\.[^.]+$/, "")}.jpg`;
        const { error: uploadError } = await admin.storage.from("event-photos")
          .upload(previewPath, bytes, { contentType: "image/jpeg", upsert: true });
        if (uploadError) throw uploadError;
        const previewUrl = admin.storage.from("event-photos").getPublicUrl(previewPath).data.publicUrl;

        const { error: updateError } = await admin.from("event_photos").update({ preview_url: previewUrl }).eq("id", photo.id);
        if (updateError) throw updateError;
        processed++;
      } catch (err) {
        console.error("preview failed", photo.id, err);
        failed.push(photo.id);
      }
    }

    const { count } = await admin.from("event_photos").select("id", { count: "exact", head: true }).is("preview_url", null);
    return json({ processed, failed, remaining: count ?? null });
  } catch (err) {
    console.error("generate-photo-previews error:", err);
    return json({ error: "Internal error" }, 500);
  }
});
