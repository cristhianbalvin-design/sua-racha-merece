import { describe, expect, it, vi, beforeEach } from "vitest";
import { render, screen, fireEvent } from "@testing-library/react";

const m = vi.hoisted(() => ({ status: { sent_today: 16, daily_limit: 21, remaining: 5 }, mutate: vi.fn() }));
vi.mock("@/contexts/AuthContext", () => ({ useAuth: () => ({ user: { id: "u1" } }) }));
vi.mock("../lib/hooks", () => ({ useSummary: () => ({ data: { found_total: 17, gift_total: 10 } }) }));
vi.mock("./MonthlyRankingPanel", () => ({ CycleStatus: () => null }));
vi.mock("../lib/monthlyRanking", () => ({
  cycleIsFrozen: () => false,
  getMonthCycle: async () => ({ state: "open" }),
  useMonthCycle: () => ({ data: { state: "open" }, isError: false, refetch: vi.fn() }),
  useMonthlyRanking: () => ({ data: { state: "open" } }),
  useSendRanking: () => ({ isPending: false, mutateAsync: m.mutate }),
  useSendStatus: () => ({ data: m.status, isLoading: false, isError: false, refetch: vi.fn() }),
}));
import SendToCampaignSheet from "./SendToCampaignSheet";

describe("SQL 69 · tope diario de envío", () => {
  beforeEach(() => { m.mutate.mockReset(); m.status = { sent_today: 16, daily_limit: 21, remaining: 5 }; });

  it("con 30 de saldo y 16 enviados hoy, solo deja enviar 5", () => {
    render(<SendToCampaignSheet open balance={30} onClose={() => {}} />);
    expect(screen.getByText("Hoje você já enviou 16. Ainda pode enviar 5.")).toBeInTheDocument();
    expect(screen.getByRole("button", { name: "Enviar 5 Bukys" })).toBeEnabled();
    expect(screen.getByRole("button", { name: "Aumentar" })).toBeDisabled();
    expect(screen.getByRole("button", { name: "Até 5" })).toBeInTheDocument();
  });

  it("con el tope del día lleno no deja enviar", () => {
    m.status = { sent_today: 21, daily_limit: 21, remaining: 0 };
    render(<SendToCampaignSheet open balance={30} onClose={() => {}} />);
    expect(screen.getByText(/o limite do dia/)).toBeInTheDocument();
    fireEvent.click(screen.getByRole("button", { name: /Enviar 1 Bukys/ }));
    expect(m.mutate).not.toHaveBeenCalled();
  });
});
