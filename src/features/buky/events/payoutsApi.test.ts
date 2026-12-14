import { describe, expect, it, vi } from "vitest";
vi.mock("@/lib/supabase", () => ({ supabase: {} }));
import { eventErrorMessage } from "./eventsApi";
import { bpsToPercent, payoutErrorMessage, percentToBps } from "./payoutsApi";

describe("payout helpers", () => {
  it("formata percentuais em português", () => {
    expect(bpsToPercent(7000)).toBe("70%");
    expect(bpsToPercent(7050)).toBe("70,5%");
    expect(bpsToPercent(7001)).toBe("70,01%");
  });
  it("converte percentuais válidos em pontos-base", () => {
    expect(percentToBps("70")).toBe(7000);
    expect(percentToBps(" 70,5 ")).toBe(7050);
    expect(percentToBps("0")).toBe(0);
    expect(percentToBps("100")).toBe(10000);
  });
  it("rejeita percentuais inválidos", () => {
    for (const value of ["", "-1", "100,01", "70.5", "1,234", "abc"]) expect(percentToBps(value)).toBeNull();
  });
  it("traduz erros de pagamento e preserva o fallback de eventos", () => {
    expect(payoutErrorMessage("already_paid")).toBe("Este pagamento já foi marcado como pago.");
    expect(payoutErrorMessage("event_full")).toBe(eventErrorMessage("event_full"));
    expect(payoutErrorMessage("desconhecido")).toBe(eventErrorMessage("desconhecido"));
  });
});
