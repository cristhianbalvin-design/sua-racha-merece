import { describe, expect, it, vi } from "vitest";
import { centsFromBrl, eventErrorMessage, eventStatusLabel, fromLocalInput, toLocalInput } from "./eventsApi";

vi.mock("@/lib/platform", () => ({ IS_NATIVE: false }));
vi.mock("@/lib/supabase", () => ({ supabase: {} }));

describe("centsFromBrl", () => {
  it("interpreta valores em reais sem perda de centavos", () => {
    expect(centsFromBrl("50")).toBe(5000);
    expect(centsFromBrl("50,00")).toBe(5000);
    expect(centsFromBrl("R$ 1.234,5")).toBe(123450);
    expect(centsFromBrl("0,01")).toBe(1);
  });
  it("rejeita formatos inválidos", () => {
    for (const value of ["", "-1", "50.00", "1,234", "abc", "R$ "]) expect(centsFromBrl(value)).toBeNull();
  });
});
describe("eventErrorMessage", () => {
  it("traduz códigos conhecidos e usa uma mensagem genérica", () => {
    expect(eventErrorMessage("request_pending")).toBe("Você já tem uma solicitação em análise.");
    expect(eventErrorMessage("already_creator")).toBe("Você já está habilitado como organizador.");
    expect(eventErrorMessage("not_creator")).toContain("organizador");
    expect(eventErrorMessage("reason_required")).toContain("motivo");
    expect(eventErrorMessage("outro")).toContain("Tente novamente");
  });
});
describe("horário de Brasília", () => {
  it("converte entre ISO e data local, inclusive ao mudar de dia", () => {
    expect(toLocalInput("2026-05-01T02:30:00.000Z")).toBe("2026-04-30T23:30");
    expect(fromLocalInput("2026-04-30T23:30")).toBe("2026-05-01T02:30:00.000Z");
    expect(fromLocalInput("2018-01-15T12:00")).toBe("2018-01-15T14:00:00.000Z");
    expect(toLocalInput("2018-01-15T14:00:00.000Z")).toBe("2018-01-15T12:00");
  });
});
describe("eventStatusLabel", () => {
  it("retorna rótulo e tom para cada estado", () => {
    expect(eventStatusLabel("pending")).toEqual({ label: "Pendente", tone: "yellow" });
    expect(eventStatusLabel("published").tone).toBe("green");
    expect(eventStatusLabel("rejected").tone).toBe("red");
    expect(eventStatusLabel("draft").label).toBe("Rascunho");
    expect(eventStatusLabel("closed_ok").label).toBe("Encerrado com sucesso");
    expect(eventStatusLabel("closed_failed").label).toBe("Encerrado sem sucesso");
    expect(eventStatusLabel("cancelled").label).toBe("Cancelado");
  });
});

describe("eventErrorMessage de inscripcion", () => {
  it.each([
    ["event_not_open", "As inscrições para este evento não estão abertas."],
    ["event_full", "Não há mais vagas."],
    ["already_joined", "Você já está inscrito."],
    ["own_event", "Você não pode se inscrever no seu próprio evento."],
    ["insufficient_balance", "Saldo insuficiente. Recarregue seu saldo para se inscrever."],
    ["not_joined", "Você não está inscrito neste evento."],
    ["event_closed", "O prazo para cancelar já encerrou."],
  ])("traduz %s", (code, message) => {
    expect(eventErrorMessage(code)).toBe(message);
  });
});
