import { describe, it, expect, vi } from "vitest";
import { render, screen } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { MemoryRouter } from "react-router-dom";
import Saldo from "./Saldo";

const m = vi.hoisted(() => ({ balance: 0 }));
vi.mock("@/lib/platform", () => ({ IS_NATIVE: true }));
vi.mock("@capacitor/app", () => ({ App: { addListener: vi.fn(() => Promise.resolve({ remove: vi.fn() })) } }));
vi.mock("@/lib/walletApi", () => ({
  apiGetMyWallet: async () => ({ balance_cents: m.balance, premium: null, premium_price_cents: 5000, topup_options: [2000], photo_price_cents: 1000, movements: [] }),
  apiSyncPayments: async () => ({ applied: false }),
  apiCreateCheckout: vi.fn(),
  brl: (cents: number) => (cents / 100).toLocaleString("pt-BR", { style: "currency", currency: "BRL" }),
  formatCents: vi.fn(),
  topupCents: vi.fn(),
  walletReasonLabel: vi.fn(),
}));
vi.mock("@/lib/libraryApi", () => ({ apiGetDownloadStatus: async () => null }));
vi.mock("../lib/hooks", () => ({ useBukyProfile: () => ({}) }));
vi.mock("../components/PaymentsConfig", () => ({ usePaymentsConfig: () => ({ data: { mode: "mercadopago" } }), ManualPaymentCard: () => null }));

describe("saldo no aplicativo nativo", () => {
  it("mostra os valores de recarga no app, sem mandar para o site", async () => {
    const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(<QueryClientProvider client={client}><MemoryRouter><Saldo /></MemoryRouter></QueryClientProvider>);

    expect(await screen.findByRole("button", { name: /R\$\s*20,00/ })).toBeTruthy();
    expect(screen.queryByText(/Para recarregar seu saldo, acesse o site/)).toBeNull();
    expect(screen.queryByRole("link", { name: "Abrir 3buk.com para recarregar" })).toBeNull();
  });
  it("mostra o retorno para fotos quando o saldo cobre a compra pendente", async () => {
    m.balance = 2000;
    localStorage.setItem("buky_pending_photo_purchase", JSON.stringify({ photos: [{ id: "p1", preview_url: null }], amountCents: 1000, createdAt: Date.now() }));
    const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(<QueryClientProvider client={client}><MemoryRouter initialEntries={["/app/perfil/saldo?voltar=fotos&valor=1000"]}><Saldo /></MemoryRouter></QueryClientProvider>);
    expect(await screen.findByRole("link", { name: "Concluir a compra das fotos" })).toHaveAttribute("href", "/app/fotos");
    localStorage.clear(); m.balance = 0;
  });

});
