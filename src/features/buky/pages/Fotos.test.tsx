import { cleanup, fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { MemoryRouter } from "react-router-dom";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const m = vi.hoisted(() => ({
  status: {} as Record<string, unknown>, owned: [] as string[], native: false,
  download: vi.fn(), checkout: vi.fn(), link: vi.fn(), assign: vi.fn(),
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
  apiGetOwnedPhotoIds: async () => new Set(m.owned), apiCreatePhotoCheckout: m.checkout, apiCreatePhotoLink: m.link,
}));
vi.mock("../components/ui", async (original) => ({ ...(await original<typeof import("../components/ui")>()), ScreenHeader: () => null }));
vi.mock("../components/EventCalendar", () => ({ default: ({ onPick }: { onPick: (e: unknown) => void }) => <button type="button" onClick={() => onPick({ key: "e", title: "Corrida", cityVariants: [], photographers: [] })}>evento-1</button> }));
vi.mock("../lib/fotos", async (original) => ({
  ...(await original<typeof import("../lib/fotos")>()),
  listFotoEvents: async () => [{ key: "e", title: "Corrida", cityVariants: [], photographers: [] }], getActiveFaceConsent: async () => true, downloadPhoto: m.download,
  searchMyPhotos: async () => [{ id: "p1", image_url: "https://x/1.jpg" }, { id: "p2", image_url: "https://x/2.jpg" }, { id: "p3", image_url: "https://x/3.jpg" }],
}));
import Fotos from "./Fotos";

async function search() {
  const { container } = render(
    <QueryClientProvider client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}>
      <MemoryRouter><Fotos /></MemoryRouter>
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
  vi.stubGlobal("location", { ...window.location, assign: m.assign });
});
afterEach(() => { cleanup(); vi.unstubAllGlobals(); });

describe("elegir una foto", () => {
  it("sin cortesía todavía: compra y progreso «17 de 300 Bukys», sin «recursos pagos indisponíveis»", async () => {
    m.checkout.mockResolvedValue("https://mp/1");
    fireEvent.click(await search());
    expect(await screen.findByText("17 de 300 Bukys")).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: /cortesia/i })).not.toBeInTheDocument();
    expect(screen.queryByText(/indisponíveis/)).not.toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: /Comprar esta foto · R\$ 10/ }));
    await waitFor(() => expect(m.assign).toHaveBeenCalledWith("https://mp/1"));
    expect(m.checkout).toHaveBeenCalledWith({ photoIds: ["p1"] });
  });
  it("en la app abre 3buk.com y nunca Mercado Pago directo", async () => {
    m.native = true;
    m.link.mockResolvedValue("https://www.3buk.com/comprar-fotos#t=abc");
    fireEvent.click(await search());
    fireEvent.click(await screen.findByRole("button", { name: /Comprar esta foto/ }));
    await waitFor(() => expect(m.assign).toHaveBeenCalledWith("https://www.3buk.com/comprar-fotos#t=abc"));
    expect(m.checkout).not.toHaveBeenCalled();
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
  it("compra varias en un solo pago", async () => {
    m.checkout.mockResolvedValue("https://mp/2");
    const first = await search();
    fireEvent.click(await screen.findByRole("button", { name: "Selecionar várias" }));
    fireEvent.click(first);
    fireEvent.click(screen.getByRole("button", { name: "Foto 3" }));
    fireEvent.click(screen.getByRole("button", { name: /Comprar 2 fotos · R\$ 20/ }));
    await waitFor(() => expect(m.checkout).toHaveBeenCalledWith({ photoIds: ["p1", "p3"] }));
  });
});
