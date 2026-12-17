import { describe, expect, it } from "vitest";
import { canMarkEvent, googleMapsUrl, whatsappShareUrl } from "./eventsApi";
import { brasiliaMonthLeft, faltamDias } from "../lib/sponsorship3buk";

const ev = { status: "closed_ok" as const, starts_at: "2026-12-20T10:00:00Z", ends_at: "2026-12-20T12:00:00Z" };
describe("informe 2", () => {
  it("R04: el organizador marca inicio/fin solo cerca del evento", () => {
    expect(canMarkEvent(ev, Date.parse("2026-12-20T07:59:00Z"))).toBe(false);
    expect(canMarkEvent(ev, Date.parse("2026-12-20T08:00:00Z"))).toBe(true);
    expect(canMarkEvent(ev, Date.parse("2026-12-21T00:00:00Z"))).toBe(true);
    expect(canMarkEvent(ev, Date.parse("2026-12-21T00:01:00Z"))).toBe(false);
    expect(canMarkEvent({ ...ev, status: "cancelled" as never }, Date.parse("2026-12-20T10:00:00Z"))).toBe(false);
  });
  it("R07/R06: enlaces de mapa y WhatsApp", () => {
    expect(googleMapsUrl(-22.9, -43.1)).toBe("https://www.google.com/maps/search/?api=1&query=-22.900000,-43.100000");
    const url = whatsappShareUrl({ id: "e1", title: "Treino & corrida", starts_at: ev.starts_at }, "20/12 às 07:00");
    expect(url.startsWith("https://wa.me/?text=")).toBe(true);
    expect(decodeURIComponent(url.split("text=")[1])).toContain("https://www.3buk.com/app/eventos/e1");
  });
  it("R11: días que faltan del mes en horario de Brasília", () => {
    // 01/01 02:00 UTC todavía es 31/12 en Brasília.
    expect(brasiliaMonthLeft(new Date("2027-01-01T02:00:00Z"))).toEqual({ month: "dezembro", daysLeft: 1 });
    expect(brasiliaMonthLeft(new Date("2026-12-17T15:00:00Z")).daysLeft).toBe(15);
    expect(faltamDias(1)).toBe("último dia");
    expect(faltamDias(15)).toBe("faltam 15 dias");
  });
});
