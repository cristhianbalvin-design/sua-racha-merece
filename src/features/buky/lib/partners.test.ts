import { describe, expect, it } from "vitest";
import type { PartnerCoupon } from "./api";
import { groupPartners } from "./partners";

const partner = (id: string, city_code: number | null) => ({ id, name: id, logo_url: null, city_code });
const coupon = (sponsor: string, kind: "physical" | "digital", benefit: string) =>
  ({ id: `${sponsor}-${kind}`, kind, benefit, sponsor: { id: sponsor, name: sponsor, logo_url: null } }) as unknown as PartnerCoupon;
const ids = (list: { id: string }[]) => list.map((p) => p.id);

describe("grupos de parceiros", () => {
  it("con ciudad es físico; sin ciudad es digital", () => {
    const g = groupPartners([partner("Loja", 1), partner("App", null)], []);
    expect([ids(g.physical), ids(g.digital)]).toEqual([["Loja"], ["App"]]);
  });
  it("muestra el beneficio y pone primero a quien lo tiene", () => {
    const g = groupPartners([partner("A", 1), partner("B", 1)], [coupon("B", "physical", "10%")]);
    expect(g.physical.map((p) => [p.id, p.benefit])).toEqual([["B", "10%"], ["A", null]]);
  });
  it("una tienda física con cupón digital sale en los dos grupos", () => {
    const g = groupPartners([partner("Loja", 1)], [coupon("Loja", "digital", "5%")]);
    expect([ids(g.physical), ids(g.digital)]).toEqual([["Loja"], ["Loja"]]);
  });
  it("sin ciudad pero solo con cupón físico no aparece como digital", () => {
    const g = groupPartners([partner("Loja", null)], [coupon("Loja", "physical", "5%")]);
    expect([ids(g.physical), ids(g.digital)]).toEqual([["Loja"], []]);
  });
});
