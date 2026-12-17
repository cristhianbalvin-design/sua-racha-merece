import { readFileSync } from "node:fs";
import { JSDOM } from "jsdom";
import { describe, expect, it } from "vitest";

const html = readFileSync("public/pagamento-concluido/index.html", "utf8");
const open = (query: string) =>
  new JSDOM(html, { url: `https://www.3buk.com/pagamento-concluido${query}`, runScripts: "dangerously" }).window.document;
const href = (d: Document, id: string) => d.getElementById(id)!.getAttribute("href");

describe("página estática de retorno de Mercado Pago", () => {
  it("recarga de saldo: muestra el resultado y vuelve a Meu saldo", () => {
    const d = open("?pagamento=success&collection_status=approved");
    expect(d.querySelector("h1")!.textContent).toBe("Pagamento recebido");
    expect(href(d, "voltar")).toBe("tresbuk://app/perfil/saldo?pagamento=success");
  });
  it("compra de fotos: vuelve a Minhas fotos", () => {
    const d = open("?tipo=fotos&pagamento=pending");
    expect(d.querySelector("h1")!.textContent).toBe("Pagamento em análise");
    expect(href(d, "voltar")).toBe("tresbuk://app/fotos/minhas?pagamento=pending");
    expect(href(d, "site")).toBe("/app/fotos/minhas?pagamento=pending");
  });
  it("un resultado desconocido no afirma nada y conserva el botón", () => {
    for (const q of ["", "?pagamento=xyz", "?pagamento=toString", "?pagamento=%22%3E%3Cscript%3E"]) {
      const d = open(q);
      expect(d.querySelector("h1")!.textContent).toBe("Pagamento");
      expect(href(d, "voltar")).toBe("tresbuk://app/perfil/saldo");
    }
  });
  it("no depende de archivos de la versión compilada", () => {
    expect(html).not.toMatch(/\/assets\/|type="module"/);
  });
});

describe("vercel.json y service worker", () => {
  it("la reescritura general no tapa la página de retorno", () => {
    const { rewrites } = JSON.parse(readFileSync("vercel.json", "utf8"));
    expect(rewrites[0]).toEqual({ source: "/pagamento-concluido", destination: "/pagamento-concluido/index.html" });
    expect(rewrites.at(-1).source).toBe("/(.*)");
  });
});
