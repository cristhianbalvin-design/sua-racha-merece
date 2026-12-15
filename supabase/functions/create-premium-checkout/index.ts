// ============================================================
// 3BUK · Premium anual (R$ 50, pago único) y recargas de saldo · Mercado Pago Checkout Pro
// Edge Function create-premium-checkout  (verify_jwt ACTIVADO)
//
// Cuerpo (opcional): { product?: "premium_annual" | "wallet_topup", amount_cents?: number, return_to?: "app" | "web" | "native" }
//   · premium_annual (por defecto): R$ 50. Siempre dinero nuevo: el saldo no paga el Premium.
//   · wallet_topup: solo los montos de app_settings.wallet_topup_options (hoy R$20, R$30 y R$50).
//
// Qué hace (usuario autenticado):
//   1. Crea una fila en public.payments (status 'pending', con el producto y el monto validados aquí).
//   2. Crea una preferencia de Checkout Pro con external_reference = payments.id.
//   3. Devuelve la URL de pago (tarjeta y Pix; se excluye boleto).
// La compra de Premium se bloquea salvo que app_settings.premium_purchase_enabled sea true.
// El Premium NO se activa aquí: lo activa mercadopago-webhook cuando el pago se aprueba.
//
// Variables de entorno (secrets):
//   MP_ACCESS_TOKEN  → Access Token de Mercado Pago (TEST-... en pruebas, APP_USR-... en producción)
//   SITE_URL         → opcional; por defecto https://www.3buk.com
// El precio vive aquí (servidor), nunca viene del cliente.
// ============================================================
import { serve } from "https://deno.land/std@0.168.0/http/server.ts";
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.39.3";

const PREMIUM_PRICE_CENTS = 5000; // R$ 50,00
const CURRENCY = "BRL";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });

serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) return json({ error: "Missing Authorization header" }, 401);

    const supabaseUrl = Deno.env.get("SUPABASE_URL") ?? "";
    const anonKey = Deno.env.get("SUPABASE_ANON_KEY") ?? "";
    const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
    const mpToken = Deno.env.get("MP_ACCESS_TOKEN") ?? "";
    const siteUrl = (Deno.env.get("SITE_URL") ?? "https://www.3buk.com").replace(/\/+$/, "");



    const callerClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const { data: { user }, error: authError } = await callerClient.auth.getUser(authHeader.replace("Bearer ", ""));
    if (authError || !user) return json({ error: "Unauthorized" }, 401);

    const admin = createClient(supabaseUrl, serviceKey);

    const { data: config, error: configError } = await callerClient.rpc("app_payments_config");
    if (configError || config?.mode !== "mercadopago") return json({ error: "payments_manual", contact_email: config?.contact_email ?? "contato@3buk.com" }, 409);
    if (!mpToken) return json({ error: "Payment provider not configured" }, 500);

    // Producto y monto: se validan en el servidor, nunca se confía en el cliente
    const body = await req.json().catch(() => ({})) as { product?: string; amount_cents?: number; return_to?: string };
    const product = body.product === "wallet_topup" ? "wallet_topup" : "premium_annual";
    if (product === "premium_annual") {
      const { data: setting } = await admin.from("app_settings").select("value")
        .eq("key", "premium_purchase_enabled").maybeSingle();
      if (setting?.value !== true) return json({ error: "premium_purchase_disabled" }, 403);
    }
    let amountCents = PREMIUM_PRICE_CENTS;
    if (product === "wallet_topup") {
      const { data: settings, error: settingsError } = await admin.from("app_settings").select("key, value")
        .in("key", ["wallet_topup_options", "wallet_topup_min_cents", "wallet_topup_max_cents"]);
      if (settingsError) throw settingsError;
      const values = Object.fromEntries((settings ?? []).map((row) => [row.key, row.value]));
      const options = Array.isArray(values.wallet_topup_options) ? values.wallet_topup_options.map(Number) : [2000, 3000, 5000];
      const min = Number(values.wallet_topup_min_cents ?? 1000);
      const max = Number(values.wallet_topup_max_cents ?? 20000);
      const amount = body.amount_cents;
      if (typeof amount !== "number" || !Number.isSafeInteger(amount) || amount % 100 !== 0 ||
          (!options.includes(amount) && (amount < min || amount > max))) {
        return json({ error: "invalid_amount", message: "Informe um valor inteiro entre R$10 e R$200." }, 400);
      }
      amountCents = amount;
    }
    // "native": la app abre Mercado Pago en el navegador del sistema; al terminar vuelve a una página
    // pública (sin inicio de sesión) que reabre la app con tresbuk://app/perfil/saldo.
    const back = body.return_to === "native" ? `${siteUrl}/pagamento-concluido?pagamento=`
      : body.return_to === "app" ? `${siteUrl}/app/perfil/saldo?pagamento=` : `${siteUrl}/creditos?premium=`;

    // 1. Registro del pago pendiente
    const { data: payment, error: insertError } = await admin
      .from("payments")
      .insert({
        user_id: user.id,
        provider: "mercadopago",
        product,
        amount_cents: amountCents,
        currency: CURRENCY,
        status: "pending",
      })
      .select("id")
      .single();
    if (insertError || !payment) {
      console.error("payments insert failed:", insertError);
      return json({ error: "Could not create payment" }, 500);
    }

    // 2. Preferencia de Checkout Pro
    const preference = {
      items: [{
        id: product,
        title: product === "wallet_topup" ? `3BUK — Recarga de saldo R$ ${amountCents / 100}` : "3BUK Premium — 1 ano",
        quantity: 1,
        currency_id: CURRENCY,
        unit_price: amountCents / 100,
      }],
      external_reference: payment.id,
      payer: user.email ? { email: user.email } : undefined,
      back_urls: {
        success: `${back}success`,
        pending: `${back}pending`,
        failure: `${back}failure`,
      },
      auto_return: "approved",
      notification_url: `${supabaseUrl}/functions/v1/mercadopago-webhook`,
      statement_descriptor: "3BUK",
      payment_methods: { excluded_payment_types: [{ id: "ticket" }] },
    };

    const mpRes = await fetch("https://api.mercadopago.com/checkout/preferences", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${mpToken}`,
        "Content-Type": "application/json",
        "X-Idempotency-Key": payment.id,
      },
      body: JSON.stringify(preference),
    });
    const mpBody = await mpRes.json().catch(() => null);

    if (!mpRes.ok || !mpBody?.id) {
      console.error("MP preference failed:", mpRes.status, JSON.stringify(mpBody));
      await admin.from("payments").update({ status: "cancelled" }).eq("id", payment.id);
      return json({ error: "Could not create checkout" }, 502);
    }

    await admin.from("payments").update({ preference_id: mpBody.id }).eq("id", payment.id);

    // Con credenciales de prueba se usa el checkout sandbox.
    const checkoutUrl = mpToken.startsWith("TEST-") ? (mpBody.sandbox_init_point ?? mpBody.init_point) : mpBody.init_point;
    return json({ checkout_url: checkoutUrl, payment_id: payment.id });
  } catch (err) {
    console.error("create-premium-checkout error:", err);
    return json({ error: "Internal error" }, 500);
  }
});
