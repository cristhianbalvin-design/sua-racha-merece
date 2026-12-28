import { describe, expect, it } from "vitest";
import { DEFAULT_SESSION_RULES, evaluateFreeSession, routeMask, type GpsReading } from "../../../../supabase/functions/_shared/buky/engine";

const M = 1 / 111_320;
/** Trote hacia el sur a 10 km/h: una lectura por segundo. */
const readings: GpsReading[] = Array.from({ length: 721 }, (_, s) => ({
  id: `s:${s}`, sessionId: "s", seq: s, fixTime: s * 1000, receivedAt: s * 1000,
  lat: -22.9 - s * (10 / 3.6) * M, lon: -43.1, accuracy: 5, speed: null, altitude: null, bearing: null, simulated: false,
}));
const window = { from: -1000, to: 800_000 };

describe("libre + ruta en un mismo entrenamiento", () => {
  it("routeMask reconoce lo cercano al trazo y descarta lo lejano", () => {
    const on = routeMask([[{ lat: -22.9, lon: -43.1 }, { lat: -22.91, lon: -43.1 }]]);
    expect(on(-22.905, -43.1)).toBe(true);
    expect(on(-22.905, -43.1003)).toBe(true);
    expect(on(-22.905, -43.102)).toBe(false);
  });

  it("sobre la ruta no suma Bukys por distancia, pero la distancia total no cambia", () => {
    const all = evaluateFreeSession(readings, DEFAULT_SESSION_RULES, window, 0.5);
    const on = routeMask([[{ lat: -22.9, lon: -43.1 }, { lat: -22.909, lon: -43.1 }]]);
    const mixed = evaluateFreeSession(readings, DEFAULT_SESSION_RULES, window, 0.5, (a) => on(a.lat, a.lon));
    expect(all.marks.length).toBe(3); // ~2 km
    expect(mixed.marks.length).toBe(1); // solo ~950 m fuera de la ruta
    expect(mixed.stats.distanceM).toBeCloseTo(all.stats.distanceM, 0);
  });
});
