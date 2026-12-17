// ============================================================
// 3BUK · Compra de fotos · Mercado Pago Checkout Pro
// Edge Function create-photo-checkout  (verify_jwt ACTIVADO)
//
// Cuerpo, uno de los dos:
//   { photo_ids: string[] }  → usuario con sesión en la web.
//   { token: string }        → enlace de un solo uso creado en la app (photo_link_create). Lo llama la
//                              página pública /comprar-fotos con la anon key: el enlace identifica la compra.
//
// Qué hace:
//   1. La base valida las fotos, calcula el monto y crea el pago pendiente (paso 66).
//   2. Crea la preferencia de Checkout Pro con external_reference = payments.id.
//   3. Devuelve la URL de pago. Si Mercado Pago falla, cancela el pago y el enlace vuelve a servir.
// Las fotos NO se entregan aquí: lo hace mercadopago-webhook (o sync-premium-payment) al aprobarse.
//
// Secrets: MP_ACCESS_TOKEN y, opcional, SITE_URL (los mismos de create-premium-checkout).
// ============================================================
import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.39.3";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...corsHeaders, "Content-Type": "application/json" } });

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "method_not_allowed" }, 405);

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) return json({ error: "not_authenticated" }, 401);

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const mpToken = Deno.env.get("MP_ACCESS_TOKEN") ?? "";
    const siteUrl = (Deno.env.get("SITE_URL") ?? "https://www.3buk.com").replace(/\/+$/, "");
    const admin = createClient(supabaseUrl, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");

    const { data: config, error: configError } = await admin.rpc("app_payments_config");
    if (configError || config?.mode !== "mercadopago") return json({ error: "payments_manual" }, 409);
    if (!mpToken) return json({ error: "payment_unavailable" }, 503);

    const body = await req.json().catch(() => ({})) as { photo_ids?: unknown; token?: unknown };
    const fromApp = typeof body.token === "string" && body.token.length > 0;

    // 1. Pago pendiente, validado en la base
    let order;
    if (fromApp) {
      order = await admin.rpc("photo_checkout_begin_link", { p_token: body.token });
    } else {
      const caller = createClient(supabaseUrl, Deno.env.get("SUPABASE_ANON_KEY") ?? "", {
        global: { headers: { Authorization: authHeader } },
      });
      const { data: { user } } = await caller.auth.getUser(authHeader.replace("Bearer ", ""));
      if (!user) return json({ error: "not_authenticated" }, 401);
      const ids = body.photo_ids;
      if (!Array.isArray(ids) || ids.length < 1 || ids.length > 20 || !ids.every((id) => typeof id === "string" && UUID_RE.test(id))) {
        return json({ error: "invalid_selection" }, 400);
      }
      order = await admin.rpc("photo_checkout_begin", { p_user_id: user.id, p_photo_ids: ids });
    }
    if (order.error) {
      console.error("photo checkout begin failed:", order.error);
      return json({ error: "internal_error" }, 500);
    }
    if (order.data?.ok !== true) return json({ error: order.data?.reason ?? "internal_error" }, 409);
    const { payment_id: paymentId, user_id: userId, count, price_cents: priceCents } = order.data;

    // 2. Preferencia de Checkout Pro
    const abort = async () => {
      const { error } = await admin.rpc("photo_checkout_abort", { p_payment_id: paymentId });
      if (error) console.error("photo_checkout_abort failed:", error);
    };
    const { data: buyer } = await admin.from("users").select("email").eq("id", userId).maybeSingle();
    // Desde la app vuelve a una página pública que reabre la app; desde la web, a Minhas fotos.
    const back = fromApp ? `${siteUrl}/pagamento-concluido?tipo=fotos&pagamento=` : `${siteUrl}/app/fotos/minhas?pagamento=`;
    let mpBody;
    try {
      const mpRes = await fetch("https://api.mercadopago.com/checkout/preferences", {
        method: "POST",
        headers: { Authorization: `Bearer ${mpToken}`, "Content-Type": "application/json", "X-Idempotency-Key": paymentId },
        body: JSON.stringify({
          items: [{
            id: "photo_purchase",
            title: count === 1 ? "3BUK — Foto de evento" : "3BUK — Fotos de evento",
            quantity: count,
            currency_id: "BRL",
            unit_price: priceCents / 100,
          }],
          external_reference: paymentId,
          payer: buyer?.email ? { email: buyer.email } : undefined,
          back_urls: { success: `${back}success`, pending: `${back}pending`, failure: `${back}failure` },
          auto_return: "approved",
          notification_url: `${supabaseUrl}/functions/v1/mercadopago-webhook`,
          statement_descriptor: "3BUK",
          payment_methods: { excluded_payment_types: [{ id: "ticket" }] },
        }),
      });
      mpBody = await mpRes.json().catch(() => null);
      if (!mpRes.ok || !mpBody?.id) {
        console.error("MP preference failed:", mpRes.status, JSON.stringify(mpBody));
        await abort();
        return json({ error: "payment_unavailable" }, 502);
      }
    } catch (err) {
      console.error("MP request failed:", err);
      await abort();
      return json({ error: "payment_unavailable" }, 502);
    }

    await admin.from("payments").update({ preference_id: mpBody.id }).eq("id", paymentId);

    // Con credenciales de prueba se usa el checkout sandbox.
    return json({
      checkout_url: mpToken.startsWith("TEST-") ? (mpBody.sandbox_init_point ?? mpBody.init_point) : mpBody.init_point,
      payment_id: paymentId,
    });
  } catch (err) {
    console.error("create-photo-checkout error:", err);
    return json({ error: "internal_error" }, 500);
  }
});
