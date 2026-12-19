import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { MemoryRouter, useLocation } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const m = vi.hoisted(() => ({
  status: {} as Record<string, unknown>, owned: [] as string[], native: false,
  download: vi.fn(), buy: vi.fn(), save: vi.fn(),
}));
vi.mock("@/config/features", () => ({ SHOW_FACE_SEARCH: true, PHOTO_SALES_ENABLED: true }));
vi.mock("@/lib/platform", () => ({ get IS_NATIVE() { return m.native; } }));
vi.mock("@/contexts/AuthContext", () => ({ useAuth: () => ({ isAdmin: false }) }));
vi.mock("@capacitor/app", () => ({ App: { addListener: () => Promise.resolve({ remove: vi.fn() }) } }));
vi.mock("@/lib/supabase", () => ({ supabase: { auth: { getUser: async () => ({ data: { user: { id: "u" } }, error: null }) } } }));
vi.mock("@/lib/libraryApi", () => ({ apiGetDownloadStatus: async () => m.status }));
vi.mock("@/lib/walletApi", () => ({ brl: (c: number) => `R$ ${c / 100}`, apiSyncPayments: vi.fn() }));
vi.mock("@/lib/photoPurchaseApi", async (original) => ({
  ...(await original<typeof import("@/lib/photoPurchaseApi")>()),
  apiGetOwnedPhotoIds: async () => new Set(m.owned), apiBuyPhotosWithBalance: m.buy,
}));
vi.mock("@/lib/savePhoto", () => ({ savePhoto: m.save }));
vi.mock("../components/ui", async (original) => ({ ...(await original<typeof import("../components/ui")>()), ScreenHeader: () => null }));
vi.mock("../components/EventCalendar", () => ({ default: ({ onPick }: { onPick: (e: unknown) => void }) => <button type="button" onClick={() => onPick({ key: "e", title: "Corrida", cityVariants: [], photographers: [] })}>evento-1</button> }));
vi.mock("../lib/fotos", async (original) => ({
  ...(await original<typeof import("../lib/fotos")>()),
  listFotoEvents: async () => [{ key: "e", title: "Corrida", cityVariants: [], photographers: [] }], getActiveFaceConsent: async () => true, downloadPhoto: m.download,
  searchMyPhotos: async () => [{ id: "p1", image_url: "https://x/1.jpg" }, { id: "p2", image_url: "https://x/2.jpg" }, { id: "p3", image_url: "https://x/3.jpg" }],
}));
import Fotos from "./Fotos";

function Location() { const location = useLocation(); return <output data-testid="location">{location.pathname + location.search}</output>; }

async function search() {
  const { container } = render(
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      <MemoryRouter><Fotos /><Location /></MemoryRouter>
    </QueryClientProvider>,
  );
  fireEvent.click(screen.getByText("Escolha o evento"));
  fireEvent.click(await screen.findByText("evento-1"));
  fireEvent.change(container.querySelector('input[type="file"]')!, { target: { files: [new File(["x"], "s.jpg", { type: "image/jpeg" })] } });
  return screen.findByRole("button", { name: "Foto 1" });
}

beforeEach(() => {
  vi.clearAllMocks();
  m.native = false;
  m.owned = [];
  m.status = { freeTotal: 1, freeRemaining: 0, freeEligible: false, foundTotal: 17, foundMin: 300, nextFreeAt: null, priceCents: 1000, balanceCents: 0 };
  vi.stubGlobal("URL", Object.assign(URL, { createObjectURL: () => "blob:x", revokeObjectURL: () => {} }));
  localStorage.clear();
  m.save.mockResolvedValue(undefined);
});
afterEach(() => { cleanup(); vi.unstubAllGlobals(); });

describe("elegir una foto", () => {
  it("sin saldo guarda la seleccion", async () => {
    fireEvent.click(await search());
    fireEvent.click(await screen.findByRole("button", { name: /Comprar esta foto/ }));
    expect(screen.getByText(/Faltam R\$ 10/)).toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: /Recarregar saldo/ }));
    expect(JSON.parse(localStorage.getItem("buky_pending_photo_purchase")!).photos[0].id).toBe("p1");
    expect(screen.getByTestId("location")).toHaveTextContent("/app/perfil/saldo?valor=1000&voltar=fotos");
  });
  it("completa una compra pendiente sin buscar", async () => {
    localStorage.setItem("buky_pending_photo_purchase", JSON.stringify({ photos: [{ id: "p1", preview_url: "https://x/1" }], amountCents: 1000, createdAt: Date.now() }));
    m.buy.mockResolvedValue({ photos: [{ id: "p1", image_url: "https://original/1" }], amount_cents: 1000, balance_cents: 0 });
    render(<QueryClientProvider client={new QueryClient()}><MemoryRouter><Fotos /></MemoryRouter></QueryClientProvider>);
    fireEvent.click(await screen.findByRole("button", { name: "Pagar R$ 10 com seu saldo" }));
    await waitFor(() => expect(m.buy).toHaveBeenCalledWith(["p1"]));
    await waitFor(() => expect(m.save).toHaveBeenCalledWith("https://original/1", "p1"));
    expect(localStorage.getItem("buky_pending_photo_purchase")).toBeNull();
  });
  it("la cortesía pide confirmación antes de gastarse", async () => {
    m.status = { ...m.status, freeEligible: true, freeRemaining: 1 };
    m.download.mockResolvedValue({ ok: true });
    fireEvent.click(await search());
    fireEvent.click(await screen.findByRole("button", { name: "Usar minha foto de cortesia" }));
    expect(m.download).not.toHaveBeenCalled();
    fireEvent.click(screen.getByRole("button", { name: "Usar cortesia" }));
    await waitFor(() => expect(m.download).toHaveBeenCalledWith(expect.objectContaining({ id: "p1" }), false));
  });
  it("una foto que ya es suya solo ofrece descargar", async () => {
    m.owned = ["p2"];
    await search();
    fireEvent.click(await screen.findByRole("button", { name: /Foto 2 · Esta foto já é sua/ }));
    expect(screen.getByRole("button", { name: "Baixar foto" })).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: /Comprar/ })).not.toBeInTheDocument();
  });
  it("compra varias con saldo suficiente", async () => {
    m.status.balanceCents = 3000;
    m.buy.mockResolvedValue({ photos: [{ id: "p1", image_url: "https://original/1" }, { id: "p3", image_url: "https://original/3" }], amount_cents: 2000, balance_cents: 1000 });
    const first = await search();
    fireEvent.click(await screen.findByRole("button", { name: /Selecionar v/ }));
    fireEvent.click(first);
    fireEvent.click(screen.getByRole("button", { name: "Foto 3" }));
    fireEvent.click(screen.getByRole("button", { name: /Comprar 2 fotos/ }));
    fireEvent.click(screen.getByRole("button", { name: "Pagar R$ 20 com seu saldo" }));
    await waitFor(() => expect(m.buy).toHaveBeenCalledWith(["p1", "p3"]));
    await waitFor(() => expect(m.save).toHaveBeenCalledTimes(2));
  });
  it("en la app nativa con cobro apagado no vende ni enlaza a otro medio de pago", async () => {
    m.native = true;
    m.status.balanceCents = 3000;
    localStorage.setItem("buky_pending_photo_purchase", JSON.stringify({ photos: [{ id: "p1", preview_url: "https://x/1" }], amountCents: 1000, createdAt: Date.now() }));
    fireEvent.click(await search());
    expect(screen.queryByRole("button", { name: /Selecionar v/ })).not.toBeInTheDocument();
    expect(screen.queryByRole("button", { name: /Comprar/ })).not.toBeInTheDocument();
    expect(screen.queryByRole("button", { name: /Pagar R\$ 10 com seu saldo/ })).not.toBeInTheDocument();
    expect(m.buy).not.toHaveBeenCalled();
  });
  it("en modo gratis baja la foto sin cobro, sin CPF y sin botones de compra", async () => {
    m.status = { ...m.status, freeMode: true, priceCents: 0, freeEligible: true, freeRemaining: 1 };
    m.download.mockResolvedValue({ ok: true });
    fireEvent.click(await search());
    expect(screen.queryByRole("button", { name: /Selecionar v/ })).not.toBeInTheDocument();
    expect(screen.queryByRole("button", { name: /Comprar/ })).not.toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "Usar minha foto de cortesia" })).not.toBeInTheDocument();
    fireEvent.click(await screen.findByRole("button", { name: "Baixar foto grátis" }));
    await waitFor(() => expect(m.download).toHaveBeenCalledWith(expect.objectContaining({ id: "p1" }), false));
    expect(m.buy).not.toHaveBeenCalled();
  });
  it("en modo gratis avisa cuando se alcanza el límite diario", async () => {
    m.status = { ...m.status, freeMode: true, priceCents: 0 };
    m.download.mockResolvedValue({ ok: false, message: "Você chegou ao limite de 3 fotos novas por dia. Volte amanhã." });
    fireEvent.click(await search());
    fireEvent.click(await screen.findByRole("button", { name: "Baixar foto grátis" }));
    await waitFor(() => expect(m.download).toHaveBeenCalledTimes(1));
    expect(m.save).not.toHaveBeenCalled();
  });
});
