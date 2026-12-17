import type { Partner, PartnerCoupon } from "./api";

export interface PartnerItem { id: string; name: string; logoUrl: string | null; benefit: string | null }
export interface PartnerGroups { physical: PartnerItem[]; digital: PartnerItem[] }

/**
 * Separa los parceiros en físicos y digitales. El tipo sale de la ciudad del parceiro (con ciudad = físico)
 * y de sus cupones vigentes: uno con tienda en la ciudad que además tiene un cupón digital sale en los dos grupos.
 * El catálogo ya viene filtrado por el servidor a la ciudad de registro del atleta.
 */
export function groupPartners(partners: Partner[], coupons: PartnerCoupon[]): PartnerGroups {
  const kinds = (id: string) => new Set(coupons.filter((c) => c.sponsor.id === id).map((c) => c.kind));
  const isPhysical = (p: Partner) => {
    const k = kinds(p.id);
    // Sin ciudad registrada, pero con cupones solo físicos: también es físico.
    return p.city_code != null || (k.has("physical") && !k.has("digital"));
  };
  const build = (kind: "physical" | "digital"): PartnerItem[] => {
    const items = new Map<string, PartnerItem>();
    for (const p of partners) {
      if (isPhysical(p) === (kind === "physical")) items.set(p.id, { id: p.id, name: p.name, logoUrl: p.logo_url, benefit: null });
    }
    for (const c of coupons) {
      if (c.kind !== kind) continue;
      const item = items.get(c.sponsor.id) ?? { id: c.sponsor.id, name: c.sponsor.name, logoUrl: c.sponsor.logo_url, benefit: null };
      items.set(item.id, { ...item, benefit: item.benefit ?? c.benefit });
    }
    // Primero los que tienen beneficio.
    return [...items.values()].sort((a, b) => Number(Boolean(b.benefit)) - Number(Boolean(a.benefit)) || a.name.localeCompare(b.name, "pt-BR"));
  };
  return { physical: build("physical"), digital: build("digital") };
}
