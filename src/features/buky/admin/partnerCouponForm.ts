import type { CouponKind, CouponSave, PartnerCoupon } from "./partnerCouponsApi";

export type CouponDraft = {
  id: string | null; sponsor_id: string; title: string; description: string; benefit: string;
  image_url: string; kind: CouponKind; city_code: number | null; stock: string;
  monthly_limit: string; code_hours: string; valid_from: string; valid_until: string;
  redeem_instructions: string; active: boolean;
};
export const emptyCoupon = (): CouponDraft => ({ id: null, sponsor_id: "", title: "", description: "", benefit: "", image_url: "", kind: "physical", city_code: null, stock: "", monthly_limit: "1", code_hours: "", valid_from: "", valid_until: "", redeem_instructions: "", active: false });
export function couponDraft(c: PartnerCoupon): CouponDraft {
  return { ...c, description: c.description ?? "", benefit: c.benefit ?? "", image_url: c.image_url ?? "", redeem_instructions: c.redeem_instructions ?? "", stock: c.stock == null ? "" : String(c.stock), monthly_limit: String(c.monthly_limit), code_hours: c.code_hours == null ? "" : String(c.code_hours), valid_from: c.valid_from?.slice(0, 10) ?? "", valid_until: c.valid_until?.slice(0, 10) ?? "" };
}
const integer = (v: string, min: number, max: number) => /^\d+$/.test(v) && Number.isSafeInteger(Number(v)) && Number(v) >= min && Number(v) <= max;
export function validateCoupon(d: CouponDraft): string | null {
  if (!d.sponsor_id) return "Selecione um parceiro.";
  if (!d.title.trim()) return "Informe o título.";
  if (d.kind === "physical" && !d.city_code) return "Selecione a cidade do cupom físico.";
  if (d.stock !== "" && !integer(d.stock, 0, 2147483647)) return "Informe um estoque inteiro não negativo ou deixe em branco.";
  if (!integer(d.monthly_limit, 1, 31)) return "O limite mensal deve ser um número inteiro entre 1 e 31.";
  if (d.code_hours !== "" && !integer(d.code_hours, 1, 720)) return "A validade do código deve ser um número inteiro entre 1 e 720 horas.";
  if (d.valid_from && d.valid_until && d.valid_from > d.valid_until) return "A data final deve ser igual ou posterior ? data inicial.";
  return null;
}
export function couponInput(d: CouponDraft): CouponSave {
  return { ...d, title: d.title.trim(), city_code: d.kind === "physical" ? d.city_code : null, stock: d.stock === "" ? null : Number(d.stock), monthly_limit: Number(d.monthly_limit), code_hours: d.code_hours === "" ? null : Number(d.code_hours), valid_from: d.valid_from || null, valid_until: d.valid_until || null };
}
export function couponError(error: unknown): string {
  const e = error as { message?: string; code?: string } | null;
  const text = `${e?.message ?? ""} ${e?.code ?? ""}`.toLowerCase();
  if (text.includes("forbidden")) return "Você não tem permissão para gerenciar cupons.";
  if (text.includes("coupon_not_found")) return "Cupom não encontrado. Atualize a lista e tente novamente.";
  if (text.includes("invalid_kind")) return "Tipo de cupom inválido.";
  if (text.includes("check_violation") || text.includes("23514")) return "Verifique a cidade e os dados do cupom.";
  return "Não foi possível concluir a operação. Tente novamente.";
}
