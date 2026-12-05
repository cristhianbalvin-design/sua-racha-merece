import { pt } from "../i18n";

export function couponCountdown(expiresAt: string, now = Date.now()): string {
  const remaining = Date.parse(expiresAt) - now;
  const seconds = Number.isFinite(remaining) ? Math.max(0, Math.ceil(remaining / 1000)) : 0;
  const h = Math.floor(seconds / 3600);
  const m = Math.floor((seconds % 3600) / 60);
  return `${String(h).padStart(2, "0")}:${String(m).padStart(2, "0")}:${String(seconds % 60).padStart(2, "0")}`;
}
export function partnerCouponError(error: unknown): string {
  const message = String((error as { message?: string })?.message ?? error ?? "");
  return Object.entries(pt.cuponsParceiros.erros).find(([key]) => message.includes(key))?.[1] ?? pt.cuponsParceiros.erroGenerico;
}
