import { describe, expect, it } from "vitest";
import { couponDraft, couponError, couponInput, emptyCoupon, validateCoupon } from "../../features/buky/admin/partnerCouponForm";
import type { PartnerCoupon } from "../../features/buky/admin/partnerCouponsApi";

const valid = () => ({ ...emptyCoupon(), sponsor_id: "sponsor", title: "Cupom", city_code: 3550308 });

describe("formulário de cupons parceiros", () => {
  it("exige cidade para cupom físico e remove cidade do digital", () => {
    expect(validateCoupon({ ...valid(), city_code: null })).toMatch(/cidade/i);
    const digital = { ...valid(), kind: "digital" as const };
    expect(validateCoupon({ ...digital, city_code: null })).toBeNull();
    expect(couponInput(digital).city_code).toBeNull();
  });
  it("converte valores opcionais vazios e preserva estoque zero", () => {
    expect(couponInput(valid())).toMatchObject({ stock: null, code_hours: null, valid_from: null, valid_until: null });
    expect(couponInput({ ...valid(), stock: "0" }).stock).toBe(0);
    expect(validateCoupon({ ...valid(), stock: "-1" })).toMatch(/estoque/i);
  });
  it("valida limites inteiros e datas", () => {
    for (const monthly_limit of ["0", "32", "1.5", ""]) expect(validateCoupon({ ...valid(), monthly_limit })).toMatch(/limite mensal/i);
    for (const code_hours of ["0", "721", "1.5"]) expect(validateCoupon({ ...valid(), code_hours })).toMatch(/validade do código/i);
    expect(validateCoupon({ ...valid(), monthly_limit: "31", code_hours: "720" })).toBeNull();
    expect(validateCoupon({ ...valid(), valid_from: "2026-12-02", valid_until: "2026-12-01" })).toMatch(/data final/i);
  });
  it("mantém dados ao editar e traduz erros conhecidos", () => {
    const coupon = { ...couponInput(valid()), id: "id", sponsor_name: "Parceiro", created_at: "2026-01-01", stock_left: 0, downloads: 2, redeemed: 1, stock: 0, code_hours: 24 } as PartnerCoupon;
    expect(couponInput(couponDraft(coupon))).toMatchObject({ id: "id", stock: 0, code_hours: 24, city_code: 3550308 });
    expect(couponError({ message: "forbidden" })).toMatch(/permissão/i);
    expect(couponError({ code: "23514" })).toMatch(/cidade/i);
    expect(couponError({ message: "coupon_not_found" })).toMatch(/não encontrado/i);
    expect(couponError({ message: "invalid_kind" })).toMatch(/tipo/i);
  });
});
