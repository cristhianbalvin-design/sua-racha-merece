import { beforeEach, describe, expect, it, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { MemoryRouter, Route, Routes } from "react-router-dom";
import MeusEventos from "./MeusEventos";
import EventoDetalhe from "./EventoDetalhe";

const mocks = vi.hoisted(() => ({ rpc: vi.fn() }));
vi.mock("@/lib/platform", () => ({ IS_NATIVE: false }));
vi.mock("@/lib/supabase", () => ({ supabase: { rpc: mocks.rpc } }));
vi.mock("@/lib/walletApi", () => ({ apiGetMyWallet: async () => ({ balance_cents: 0 }), brl: (c: number) => `R$ ${c / 100}` }));
vi.mock("../events/CreatorPayments", () => ({ default: () => null }));
vi.mock("../components/CityPicker", () => ({ default: () => null }));
vi.mock("../lib/hooks", () => ({ useAllCities: () => ({ data: [] }), useBukyProfile: () => ({ data: null }) }));

const HOUR = 3600000;
// Cierre a 90 minutos: con las fechas sin tocar, corregir texto o vagas debe seguir siendo posible.
const start = new Date(Math.ceil(Date.now() / HOUR) * HOUR + 24 * HOUR);
const event = {
  id: "ev1", title: "Treino na orla", description: null, location: "Posto 5", city_code: null, starts_at: start.toISOString(), ends_at: new Date(+start + 2 * HOUR).toISOString(),
  notice_closes_at: new Date(Date.now() + 1.5 * HOUR).toISOString(), price_cents: 1000, people_requested: 10, min_participants: 2, participants: 3,
  status: "published", reject_reason: null, creator_share_bps: 7000, created_at: "", updated_at: "", creator_name: "Org", creator_kind: "leader", spots_left: 7, i_joined: false,
};
const people = [{ name: "Maria S.", avatar_url: null, status: "reserved" }, { name: "Zezinho", avatar_url: "https://x/z.jpg", status: "charged" }];

function open(path: string) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
  return render(<QueryClientProvider client={client}><MemoryRouter initialEntries={[path]}><Routes>
    <Route path="/app/eventos/meus" element={<MeusEventos />} /><Route path="/app/eventos/:id" element={<EventoDetalhe />} />
  </Routes></MemoryRouter></QueryClientProvider>);
}
const calls = (name: string) => mocks.rpc.mock.calls.filter((c) => c[0] === name);

beforeEach(() => {
  mocks.rpc.mockReset();
  mocks.rpc.mockImplementation(async (name: string) => ({
    data: { buky_my_creator_events: [event], buky_list_published_events: [event], buky_creator_event_participants: people, buky_creator_update_published_event: { id: "ev1", status: "published", notified: 3 }, buky_creator_cancel_event: { id: "ev1", status: "cancelled" } }[name] ?? null,
    error: null,
  }));
});

describe("participantes", () => {
  it("mostra nome e estado em Meus eventos só ao abrir a lista", async () => {
    open("/app/eventos/meus");
    const toggle = await screen.findByRole("button", { name: "Participantes (3)" });
    expect(calls("buky_creator_event_participants")).toHaveLength(0);
    fireEvent.click(toggle);
    expect(await screen.findByText("Maria S.")).toBeTruthy();
    expect(screen.getByText("Reservado")).toBeTruthy();
    expect(screen.getByText("Confirmado")).toBeTruthy();
  });
  it("aparece no detalhe do próprio evento e atualiza ao voltar à tela", async () => {
    open("/app/eventos/ev1");
    expect(await screen.findByText("Zezinho")).toBeTruthy();
    const before = calls("buky_creator_event_participants").length;
    document.dispatchEvent(new Event("visibilitychange"));
    window.dispatchEvent(new Event("visibilitychange"));
    await waitFor(() => expect(calls("buky_creator_event_participants").length).toBeGreaterThan(before));
  });
});

describe("evento publicado", () => {
  it("edita a partir do detalhe, sem mudar preço nem datas intactas", async () => {
    open("/app/eventos/ev1");
    fireEvent.click(await screen.findByRole("link", { name: "Editar evento" }));
    expect((await screen.findByLabelText("Nome do evento") as HTMLInputElement).disabled).toBe(true);
    fireEvent.change(screen.getByLabelText("Descrição (opcional)"), { target: { value: "Leve água" } });
    fireEvent.click(screen.getByRole("button", { name: "Continuar" }));
    fireEvent.click(screen.getByRole("button", { name: "Continuar" }));
    expect((screen.getByLabelText(/Preço por pessoa/) as HTMLInputElement).disabled).toBe(true);
    fireEvent.change(screen.getByLabelText(/Vagas/), { target: { value: "2" } });
    fireEvent.click(screen.getByRole("button", { name: "Salvar alterações" }));
    expect(calls("buky_creator_update_published_event")).toHaveLength(0);
    fireEvent.change(screen.getByLabelText(/Vagas/), { target: { value: "12" } });
    fireEvent.click(screen.getByRole("button", { name: "Salvar alterações" }));
    await waitFor(() => expect(calls("buky_creator_update_published_event")).toHaveLength(1));
    expect(calls("buky_creator_update_published_event")[0][1]).toEqual({
      p_event: "ev1", p_description: "Leve água", p_location: "Posto 5", p_starts_at: event.starts_at, p_ends_at: event.ends_at, p_notice_closes_at: event.notice_closes_at, p_people_requested: 12,
    });
    expect(calls("buky_creator_save_event")).toHaveLength(0);
  });
  it("cancela a partir do detalhe só depois de confirmar", async () => {
    open("/app/eventos/ev1");
    fireEvent.click(await screen.findByRole("button", { name: "Cancelar evento" }));
    expect(calls("buky_creator_cancel_event")).toHaveLength(0);
    const buttons = screen.getAllByRole("button", { name: "Cancelar evento" });
    fireEvent.click(buttons[buttons.length - 1]);
    await waitFor(() => expect(calls("buky_creator_cancel_event")).toHaveLength(1));
    expect(await screen.findByRole("heading", { name: "Meus eventos" })).toBeTruthy();
  });
});
