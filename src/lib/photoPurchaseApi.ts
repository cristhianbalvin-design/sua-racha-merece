/** Compra de fotos con Mercado Pago (paso 66). El precio y las reglas se validan siempre en el servidor. */
import { WEB_URL } from "@/config/appLinks";
import { supabase } from "@/lib/supabase";

export const MAX_PHOTOS_PER_PURCHASE = 20;

const REASONS: Record<string, string> = {
  insufficient_balance: "Saldo insuficiente para comprar as fotos.",
  not_authenticated: "Faça login para comprar a foto.",
  invalid_selection: `Escolha de 1 a ${MAX_PHOTOS_PER_PURCHASE} fotos.`,
  not_for_sale: "A venda de fotos não está disponível agora.",
  photo_not_available: "Uma das fotos não está mais disponível.",
  not_recognized: "Esta foto não foi reconhecida como sua. Faça uma nova busca facial.",
  already_owned: "Você já tem uma destas fotos. Ela está em Minhas fotos.",
  cpf_required: "Informe seu CPF para comprar a foto.",
  too_many_links: "Muitas tentativas seguidas. Tente de novo mais tarde.",
  link_invalid: "Este link de compra não é válido.",
  link_used: "Este link já foi usado.",
  link_expired: "Este link expirou.",
  payments_manual: "O pagamento pelo site não está disponível agora.",
};

export class PhotoPurchaseError extends Error {
  constructor(public reason: string) {
    super(REASONS[reason] ?? "Não foi possível concluir a compra. Tente de novo.");
    this.name = "PhotoPurchaseError";
  }
}

export const purchaseErrorMessage = (e: unknown) => (e instanceof PhotoPurchaseError ? e : new PhotoPurchaseError("generic")).message;

type Quote = { ok?: boolean; reason?: string; token?: string; amount_cents?: number; price_cents?: number; photos?: { id: string; image_url: string | null }[] };

function checked(data: unknown): Quote {
  const q = (data ?? {}) as Quote;
  if (q.ok !== true) throw new PhotoPurchaseError(q.reason ?? "generic");
  return q;
}

/** Crea el pago y devuelve la URL de Mercado Pago. Con sesión: photoIds; desde el enlace de la app: token. */
export async function apiCreatePhotoCheckout(input: { photoIds: string[] } | { token: string }): Promise<string> {
  const { data, error } = await supabase.functions.invoke("create-photo-checkout", {
    body: "token" in input ? { token: input.token } : { photo_ids: input.photoIds },
  });
  if (error) {
    const body = await (error as { context?: Response }).context?.json?.().catch(() => null);
    throw new PhotoPurchaseError(typeof body?.error === "string" ? body.error : "generic");
  }
  const url = (data as { checkout_url?: unknown } | null)?.checkout_url;
  if (typeof url !== "string" || !url.startsWith("https://")) throw new PhotoPurchaseError("generic");
  return url;
}

/**
 * Enlace de un solo uso (15 min) para pagar en el navegador sin iniciar sesión. Solo permite pagar esas fotos.
 * El código va después de # para que no llegue a servidores ni registros.
 */
export async function apiCreatePhotoLink(photoIds: string[]): Promise<string> {
  const { data, error } = await supabase.rpc("photo_link_create", { p_photo_ids: photoIds });
  if (error) throw new PhotoPurchaseError("generic");
  const { token } = checked(data);
  if (!token) throw new PhotoPurchaseError("generic");
  return `${WEB_URL}/comprar-fotos#t=${token}`;
}

export interface PhotoLink { photos: { id: string; imageUrl: string | null }[]; priceCents: number; amountCents: number }

export async function apiViewPhotoLink(token: string): Promise<PhotoLink> {
  const { data, error } = await supabase.rpc("photo_link_view", { p_token: token });
  if (error) throw new PhotoPurchaseError("generic");
  const q = checked(data);
  return {
    photos: (q.photos ?? []).map((p) => ({ id: p.id, imageUrl: p.image_url })),
    priceCents: Number(q.price_cents) || 0,
    amountCents: Number(q.amount_cents) || 0,
  };
}

/** Fotos que el atleta ya tiene (compradas, de cortesía o descargadas antes): volver a bajarlas es gratis. */
export async function apiGetOwnedPhotoIds(): Promise<Set<string>> {
  const { data: s } = await supabase.auth.getSession();
  const userId = s.session?.user.id;
  if (!userId) return new Set();
  const { data, error } = await supabase.from("photo_downloads").select("event_photo_id").eq("user_id", userId);
  if (error) throw error;
  return new Set((data ?? []).map((r) => r.event_photo_id as string));
}

/** Compra en una sola transacción; las URL originales solo se devuelven tras el cobro. */
export async function apiBuyPhotosWithBalance(ids: string[]): Promise<{ photos: { id: string; image_url: string }[]; amount_cents: number; balance_cents: number }> {
  const { data, error } = await supabase.rpc("buky_photo_buy_with_balance" as never, { p_photo_ids: ids } as never);
  if (error) throw new PhotoPurchaseError("generic");
  const result = data as unknown as { ok: boolean; reason?: string; photos: { id: string; image_url: string }[]; amount_cents: number; balance_cents: number; missing_cents?: number };
  if (!result?.ok) {
    const failure = new PhotoPurchaseError(result?.reason ?? "generic");
    Object.assign(failure, { amountCents: result?.amount_cents, balanceCents: result?.balance_cents, missingCents: result?.missing_cents });
    throw failure;
  }
  return result;
}
