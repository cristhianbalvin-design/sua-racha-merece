import assert from "node:assert/strict";
const assertEquals = (a: unknown, b: unknown) => assert.deepEqual(a, b);
const assertThrows = (fn: () => unknown, cls: new (...args: never[]) => Error, msg?: string) =>
  assert.throws(fn, (e: Error) => e instanceof cls && (msg === undefined || e.message === msg));
import { BadRequest, buildFinalize, encodeTrack, gzipJson, parseCloseRequest, rulesFromSettings, toEnginePoints } from "./logic.ts";

const SID = "5e000000-0000-0000-0000-000000000001";
const M = 1 / 111_320;
const T0 = 1_800_000_000_000;

function compactTrack(kmh: number, secs: number, simulated = 0) {
  const out: number[][] = [];
  for (let s = 0; s < secs; s++) out.push([s, T0 + s * 1000, T0 + s * 1000 + 300, -22.9035 + (-100 + (s * kmh) / 3.6) * M, -43.1153, 6, simulated]);
  return out;
}
const points = [0, 400, 800].map((m, i) => ({ id: `p${i}`, label: "", lat: -22.9035 + m * M, lon: -43.1153, radiusM: 50 }));

Deno.test("rechaza entradas inválidas", () => {
  assertThrows(() => parseCloseRequest(null), BadRequest);
  assertThrows(() => parseCloseRequest({ session_id: "x", readings: [] }), BadRequest, "session_id_invalid");
  assertThrows(() => parseCloseRequest({ session_id: SID, readings: [[1, 2, 3]] }), BadRequest, "reading_invalid:0");
  assertThrows(() => parseCloseRequest({ session_id: SID, readings: [[0, 1, 1, 95, 0, 5, 0]] }), BadRequest);
});

Deno.test("reglas desde app_settings con valores por defecto", () => {
  const r = rulesFromSettings([{ key: "buky_speed_min_kmh", value: 7 }, { key: "buky_speed_max_kmh", value: "x" }]);
  assertEquals(r.speedMinKmh, 7);
  assertEquals(r.speedMaxKmh, 25);
});

Deno.test("trote: arma la llamada con 3 pasadas válidas", () => {
  const { readings } = parseCloseRequest({ session_id: SID, readings: compactTrack(10, 400) });
  const { evaluation, params } = buildFinalize({
    sessionId: SID, userId: "u", startedAt: T0, now: T0 + 500_000, points, readings,
    rules: rulesFromSettings([]), trackPath: "u/s.json.gz",
  });
  assertEquals(evaluation.status, "valid");
  assertEquals(params.p_status, "valid");
  const passes = params.p_passes as { valid: boolean }[];
  assertEquals(passes.length, 3);
  assertEquals(passes.every((p) => p.valid), true);
});

Deno.test("ubicación falsa: sesión inválida", () => {
  const { readings } = parseCloseRequest({ session_id: SID, readings: compactTrack(10, 400, 1) });
  const { params } = buildFinalize({
    sessionId: SID, userId: "u", startedAt: T0, now: T0 + 500_000, points, readings,
    rules: rulesFromSettings([]), trackPath: null,
  });
  assertEquals(params.p_status, "invalid");
  assertEquals(params.p_reason, "mock_location");
});

Deno.test("reloj adelantado: lecturas del futuro se descartan", () => {
  const { readings } = parseCloseRequest({ session_id: SID, readings: compactTrack(10, 400) });
  const { evaluation } = buildFinalize({
    sessionId: SID, userId: "u", startedAt: T0 + 3_600_000, now: T0 + 3_700_000, points, readings,
    rules: rulesFromSettings([]), trackPath: null,
  });
  assertEquals(evaluation.reason, "no_readings");
});

Deno.test("comprime el recorrido", async () => {
  const gz = await gzipJson({ a: compactTrack(10, 2400) });
  assertEquals(gz[0], 0x1f);
  assertEquals(gz[1], 0x8b);
});

Deno.test("paso 24: lo que pasa después del límite de tiempo no cuenta y se informa la bicicleta", () => {
  const sid = "11111111-1111-4111-8111-111111111111";
  const T = Date.UTC(2026, 10, 9, 9, 0, 0);
  const M = 1 / 111_320;
  // 70 min a 10 km/h hacia el sur; el punto está a ~11,5 km del inicio (minuto ~69)
  const readings: number[][] = [];
  for (let s = 0; s < 70 * 60; s += 2) readings.push([s / 2, T + s * 1000, T + s * 1000 + 200, -22.9 - s * (10 / 3.6) * M, -43.1, 5, 0]);
  const late = { id: "p-late", label: "late", lat: -22.9 - 69 * 60 * (10 / 3.6) * M, lon: -43.1, radiusM: 50 };
  const early = { id: "p-early", label: "early", lat: -22.9 - 10 * 60 * (10 / 3.6) * M, lon: -43.1, radiusM: 50 };
  const parsed = parseCloseRequest({ session_id: sid, readings, stop_reason: "time_limit", bike_warnings: 1 });
  const { params } = buildFinalize({
    sessionId: sid, userId: "u", startedAt: T, now: T + 71 * 60_000, points: [early, late],
    readings: parsed.readings, rules: rulesFromSettings([{ key: "buky_session_max_min", value: 60 }]), trackPath: null, info: parsed.info,
  });
  const passes = params.p_passes as { point_id: string }[];
  assertEquals(passes.map((p) => p.point_id), ["p-early"]);
  const stats = params.p_stats as Record<string, unknown>;
  assertEquals(stats.stop_reason, "time_limit");
  assertEquals(stats.bike_warnings, 1);
  assertEquals(typeof stats.start_lat, "number");
});

Deno.test("entrenamiento libre produce marcas y usa distancia decimal", () => {
  const { readings } = parseCloseRequest({ session_id: SID, readings: compactTrack(10, 1200) });
  const rules = rulesFromSettings([{ key: "buky_free_km_per_buky", value: 1.5 }]);
  const { params } = buildFinalize({ sessionId: SID, userId: "u", startedAt: T0, now: T0 + 1200000, points: [], readings, rules, trackPath: null, mode: "free" });
  const marks = params.p_passes as { km_mark: number; valid: boolean }[];
  assertEquals(marks.length, 2);
  assertEquals(marks.map((m) => m.km_mark), [1.5, 3]);
  assertEquals(marks.every((m) => m.valid), true);
  assertEquals(typeof params.p_polyline, "string");
  assertEquals(rulesFromSettings([{ key: "buky_free_km_per_buky", value: 0.09 }]).freeKmPerBuky, 1.5);
});

Deno.test("polyline codifica puntos conocidos", () => {
  const { readings } = parseCloseRequest({ session_id: SID, readings: [[0,T0,T0,38.5,-120.2,5,0],[1,T0+1000,T0+1000,40.7,-120.95,5,0],[2,T0+2000,T0+2000,43.252,-126.453,5,0]] });
  assertEquals(encodeTrack(readings), "_p~iF~ps|U_ulLnnqC_mqNvxq`@");
});

Deno.test("libre + ruta: sobre el trazo cuentan los puntos y fuera de él la distancia", () => {
  const sid = "5e000000-0000-0000-0000-0000000000d1";
  const m = 1 / 111_320;
  const readings = Array.from({ length: 721 }, (_, s) => [s, s * 1000, s * 1000, -22.9 - s * (10 / 3.6) * m, -43.1, 5, 0]);
  const parsed = parseCloseRequest({ session_id: sid, readings });
  const points = toEnginePoints([{ id: sid, label: "P1", lat: -22.902, lon: -43.1, radius_m: 50 }]);
  const base = { sessionId: sid, userId: sid, startedAt: 0, now: 800_000, points, readings: parsed.readings,
    rules: rulesFromSettings([{ key: "buky_free_km_per_buky", value: 0.5 }]), trackPath: null,
    traces: [[{ lat: -22.9, lon: -43.1 }, { lat: -22.909, lon: -43.1 }]] };
  const passes = (p: Record<string, unknown>) => p.p_passes as { km_mark?: number; point_id?: string }[];
  const mixed = passes(buildFinalize({ ...base, mode: "route", freeAllowed: true }).params);
  if (mixed.filter((p) => p.point_id).length !== 1) throw new Error("falta el punto de ruta");
  if (mixed.filter((p) => p.km_mark).length !== 1) throw new Error("falta la marca fuera de ruta");
  if (passes(buildFinalize({ ...base, mode: "route" }).params).some((p) => p.km_mark)) throw new Error("marca sin permiso");
});

Deno.test("distância livre aceita 0,45 km e respeita os limites", () => {
  for (const [value, expected] of [[0.1, 0.1], [0.45, 0.45], [10, 10], [0.09, 1.5], [10.01, 1.5]]) {
    assertEquals(rulesFromSettings([{ key: "buky_free_km_per_buky", value }]).freeKmPerBuky, expected);
  }
});

Deno.test("buildFinalize gera marcas a cada 450 metros", () => {
  const { readings } = parseCloseRequest({ session_id: SID, readings: compactTrack(10, 400) });
  const rules = rulesFromSettings([{ key: "buky_free_km_per_buky", value: 0.45 }]);
  const { params } = buildFinalize({ sessionId: SID, userId: "u", startedAt: T0, now: T0 + 400000, points: [], readings, rules, trackPath: null, mode: "free" });
  assertEquals((params.p_passes as { km_mark: number }[]).map((p) => p.km_mark), [0.45, 0.9]);
});
