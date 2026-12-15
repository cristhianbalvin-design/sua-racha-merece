import { describe, it, expect } from "vitest";
import { render, screen } from "@testing-library/react";
import { MemoryRouter } from "react-router-dom";
import PagamentoConcluido, { appReturnLink } from "./PagamentoConcluido";

describe("retorno do Mercado Pago para o app", () => {
  it("monta o link que reabre o app em Meu saldo", () => {
    expect(appReturnLink("success")).toBe("tresbuk://app/perfil/saldo?pagamento=success");
  });
  it("mostra o resultado e o botão para voltar ao app", () => {
    render(<MemoryRouter initialEntries={["/pagamento-concluido?pagamento=success"]}><PagamentoConcluido /></MemoryRouter>);
    expect(screen.getByRole("heading", { name: "Pagamento recebido" })).toBeTruthy();
    expect(screen.getByRole("link", { name: "Voltar ao app 3buk" }).getAttribute("href")).toBe("tresbuk://app/perfil/saldo?pagamento=success");
  });
  it("trata um status desconhecido como não concluído", () => {
    render(<MemoryRouter initialEntries={["/pagamento-concluido?pagamento=xyz"]}><PagamentoConcluido /></MemoryRouter>);
    expect(screen.getByRole("heading", { name: "Pagamento não concluído" })).toBeTruthy();
  });
});
