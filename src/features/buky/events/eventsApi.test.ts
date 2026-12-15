import { describe, expect, it, vi } from "vitest";
import { centsFromBrl, computeEventTimes, eventErrorMessage, eventStatusLabel, eventTimesProblem, fromLocalInput, toLocalInput } from "./eventsApi";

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

describe("computeEventTimes (horário de Brasília)", () => {
  const now = Date.parse("2026-12-15T03:00:00Z"); // 15/12 00:00 em Brasília
  it("calcula início, fim e fechamento das inscrições", () => {
    expect(computeEventTimes({ date: "2026-12-22", time: "10:00", durationMinutes: 120, noticeHoursBefore: 24 }, now)).toEqual({
      startsAt: "2026-12-22T13:00:00.000Z", endsAt: "2026-12-22T15:00:00.000Z", noticeClosesAt: "2026-12-21T13:00:00.000Z",
    });
  });
  it("recusa datas no passado e campos vazios", () => {
    expect(computeEventTimes({ date: "2026-12-14", time: "22:50", durationMinutes: 60, noticeHoursBefore: 12 }, now)).toEqual({ error: "event_in_past" });
    expect(computeEventTimes({ date: "", time: "", durationMinutes: 60, noticeHoursBefore: 12 }, now)).toEqual({ error: "missing_dates" });
    expect(computeEventTimes({ date: "22/12/2026", time: "10:00", durationMinutes: 60, noticeHoursBefore: 12 }, now)).toEqual({ error: "invalid_dates" });
  });
  it("exige que as inscrições fiquem abertas pelo menos 2 horas", () => {
    expect(computeEventTimes({ date: "2026-12-15", time: "02:00", durationMinutes: 60, noticeHoursBefore: 1 }, now)).toEqual({ error: "notice_too_soon" });
    expect("error" in computeEventTimes({ date: "2026-12-15", time: "03:00", durationMinutes: 60, noticeHoursBefore: 1 }, now)).toBe(false);
  });
  it("valida duração e antecedência", () => {
    expect(computeEventTimes({ date: "2026-12-22", time: "10:00", durationMinutes: 10, noticeHoursBefore: 24 }, now)).toEqual({ error: "invalid_duration" });
    expect(computeEventTimes({ date: "2026-12-22", time: "10:00", durationMinutes: 60, noticeHoursBefore: 0 }, now)).toEqual({ error: "invalid_lead" });
  });
});

describe("eventTimesProblem", () => {
  const now = Date.parse("2026-12-15T03:00:00Z");
  it("detecta os rascunhos com datas cruzadas", () => {
    expect(eventTimesProblem({ starts_at: "2026-12-15T02:54:00Z", notice_closes_at: "2026-12-15T02:54:00Z" }, now)).toBe("event_in_past");
    expect(eventTimesProblem({ starts_at: "2026-12-22T13:00:00Z", notice_closes_at: "2026-12-22T13:00:00Z" }, now)).toBe("invalid_notice");
    expect(eventTimesProblem({ starts_at: "2026-12-22T13:00:00Z", notice_closes_at: "2026-12-21T13:00:00Z" }, now)).toBeNull();
  });
});
