import { describe, expect, it } from "vitest";
import { buildAdminNav, findAdminNavGroup, findAdminNavItem } from "@/components/admin/adminNavConfig";

describe("menu do admin", () => {
  const groups = buildAdminNav(true);
  const items = groups.flatMap((g) => g.items);

  it("não repete rotas nem rótulos", () => {
    expect(new Set(items.map((i) => i.to)).size).toBe(items.length);
    expect(new Set(items.map((i) => i.label)).size).toBe(items.length);
  });

  it("usa rótulos em sentence case e com descrição", () => {
    for (const item of items) {
      expect(item.label).not.toBe(item.label.toUpperCase());
      expect(item.description.length).toBeGreaterThan(10);
    }
  });

  it("distingue as duas campanhas", () => {
    expect(findAdminNavItem("/admin/campanhas", groups)?.label).toBe("Campanhas de patrocínio");
    expect(findAdminNavItem("/admin/buky/campanhas", groups)?.label).toBe("Sorteios Buky");
  });

  it("escolhe o item mais específico", () => {
    expect(findAdminNavItem("/admin/buky/eventos", groups)?.label).toBe("Eventos");
    expect(findAdminNavItem("/admin/buky/eventos/solicitacoes", groups)?.label).toBe("Solicitações de organizador");
    expect(findAdminNavItem("/admin/buky/pagamentos-eventos/ajustes", groups)?.label).toBe("Pagamentos de eventos");
    expect(findAdminNavItem("/admin/fotos/moderacao", groups)?.label).toBe("Moderação de fotos");
    expect(findAdminNavGroup("/admin/buky/rotas", groups)?.label).toBe("Jogo Buky");
  });

  it("esconde fotos quando a busca facial está desligada", () => {
    const off = buildAdminNav(false).flatMap((g) => g.items).map((i) => i.to);
    expect(off).not.toContain("/admin/fotos");
    expect(off).not.toContain("/admin/fotografos");
  });
});
