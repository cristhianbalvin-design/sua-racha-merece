import { describe, expect, it } from "vitest";
import { couponCountdown, partnerCouponError } from "./partnerCoupons";

describe("cupones de parceiros", () => {
  it("formatea el tiempo restante y llega a cero", () => {
    expect(couponCountdown("2026-01-03T00:00:00Z", Date.parse("2026-01-01T00:00:00Z"))).toBe("48:00:00");
    expect(couponCountdown("2026-01-01T00:00:00Z", Date.parse("2026-01-02T00:00:00Z"))).toBe("00:00:00");
  });
  it("traduce errores conocidos y desconocidos", () => {
    expect(partnerCouponError({ message: "out_of_stock" })).toBe("Estoque esgotado.");
    expect(partnerCouponError(new Error("unknown"))).toContain("Tente novamente");
  });
});
