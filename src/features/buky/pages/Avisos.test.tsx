import { describe, it, expect, vi } from "vitest";
import { fireEvent, render, screen, waitFor } from "@testing-library/react";
import { QueryClient, QueryClientProvider } from "@tanstack/react-query";
import { MemoryRouter } from "react-router-dom";
import Avisos from "./Avisos";

const mocks = vi.hoisted(() => ({ navigate: vi.fn(), eq: vi.fn(), notices: [] as { id: string; type: string; title: string; message: string; read: boolean; created_at: string }[] }));
vi.mock("@/contexts/AuthContext", () => ({ useAuth: () => ({ user: { id: "u1" } }) }));
vi.mock("@/lib/supabase", () => ({ supabase: { from: () => ({ update: () => ({ eq: mocks.eq }) }) } }));
vi.mock("react-router-dom", async (original) => ({ ...await original<typeof import("react-router-dom")>(), useNavigate: () => mocks.navigate }));
vi.mock("../lib/avisosApi", async (original) => ({ ...await original<typeof import("../lib/avisosApi")>(), useAvisos: () => ({ data: mocks.notices }) }));

describe("navegação dos avisos", () => {
  it.each([
    ["event_creator_approved", "/app/eventos/meus"],
    ["event_joined", "/app/eventos?aba=inscricoes"],
    ["event_updated", "/app/eventos?aba=inscricoes"],
    ["event_org_joined", "/app/eventos/meus"],
    ["event_org_left", "/app/eventos/meus"],
    ["event_org_closed_ok", "/app/eventos/meus"],
    ["event_org_closed_failed", "/app/eventos/meus"],
    ["event_org_cancelled", "/app/eventos/meus"],
    ["event_new_in_city", "/app/eventos"],
    ["buky_raffle_won", "/app/campanhas?aba=resultados"],
  ])("abre o destino de %s após marcar como lido", async (type, destination) => {
    mocks.navigate.mockClear();
    mocks.eq.mockReset();
    mocks.eq.mockReturnValueOnce({ eq: mocks.eq }).mockResolvedValueOnce({ error: null });
    mocks.notices = [{ id: "n1", type, title: "Aviso de teste", message: "Mensagem", read: false, created_at: "2026-01-01T12:00:00Z" }];
    const client = new QueryClient({ defaultOptions: { queries: { retry: false } } });
    render(<QueryClientProvider client={client}><MemoryRouter><Avisos /></MemoryRouter></QueryClientProvider>);
    fireEvent.click(screen.getByRole("button", { name: /Aviso de teste/ }));
    await waitFor(() => expect(mocks.navigate).toHaveBeenCalledWith(destination));
    expect(mocks.eq).toHaveBeenCalledWith("user_id", "u1");
    expect(mocks.eq).toHaveBeenCalledWith("id", "n1");
    expect(mocks.eq.mock.invocationCallOrder[1]).toBeLessThan(mocks.navigate.mock.invocationCallOrder[0]);
  });
});
