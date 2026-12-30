/**
 * Controlador del entrenamiento (un solo entrenamiento a la vez en el dispositivo).
 *
 * Flujo: start → (lecturas GPS → motor en vivo → "+1 Buky") → finish → la Edge Function
 * buky-close-session decide y acredita. El conteo en vivo es solo una guía: los Bukys
 * los confirma el servidor.
 *
 * Robustez:
 *  - cada lectura se guarda en el dispositivo (IndexedDB) en lotes;
 *  - si la app se recarga a mitad del entrenamiento, restore() reconstruye el motor con las
 *    lecturas guardadas y vuelve a encender el GPS;
 *  - si al terminar no hay internet, queda "pendiente" y se reenvía al volver la conexión
 *    (el servidor es idempotente: reenviar no duplica Bukys).
 *
 * Reglas del paso 24 (también las aplica el servidor):
 *  - el entrenamiento se cierra solo al cumplir rules.session_max_min (1 h);
 *  - bicicleta: avisos con BikeDetector (velocidad + podómetro si lo hay); al 3.º se corta;
 *  - en vivo solo se cuenta "+1" con las mismas reglas del servidor (velocidad, límite por punto y día, 3 min, tope diario).
 */
import { BikeDetector, CollectionEngine, evaluateFreeSession, evaluateSession, routeMask, type GpsReading } from "@/features/buky/engine";
import * as api from "../lib/api";
import type { BukyRoute, CloseResult, CompactReading, StopReason } from "../lib/api";
import { DEFAULT_TRAINING_RULES, type TrainingRules } from "./rules";
import { startStepCounter, type StepCounter } from "./stepSource";
import { LiveStats } from "./liveStats";
import { getGpsSource, keepScreenOn, type RawFix } from "./gpsSource";
import * as storage from "./storage";

export type TrainingStatus = "idle" | "starting" | "running" | "closing" | "pending" | "done" | "error";

export interface LivePass {
  pointId: string;
  label: string;
  at: number;
}

export interface TrainingState {
  status: TrainingStatus;
  sessionId: string | null;
  routeId: string | null;
  mode: "route" | "free";
  routeName: string;
  routeKind: "official" | "athlete" | null;
  cityName: string;
  points: api.RoutePoint[];
  path: { lat: number; lon: number }[] | null;
  traces: { lat: number; lon: number }[][];
  freeAllowed: boolean;
  /** Recorrido hecho, distancia y velocidad en vivo (informativos). */
  track: { lat: number; lon: number }[];
  distanceM: number;
  /** Metros fuera de ruta (los que suman para el próximo Buky por distancia). */
  markDistanceM?: number;
  speedKmh: number | null;
  startedAt: number | null;
  passes: LivePass[];
  /** Puntos visitados en este entrenamiento (para pintar el mapa). */
  visited: string[];
  lastFix: { lat: number; lon: number; accuracy: number; at: number } | null;
  /** Precisión mala o sin lecturas en los últimos 20 s. */
  weakGps: boolean;
  readings: number;
  /** El GPS sigue con la pantalla apagada (app nativa). */
  background: boolean;
  /** Reglas vigentes (límite de tiempo y bicicleta). */
  rules: TrainingRules;
  /** Avisos de bicicleta en este entrenamiento. */
  bikeWarnings: number;
  /** true si hay podómetro (app con permiso); false sin él; null mientras se averigua. */
  steps: boolean | null;
  /** Motivo del cierre automático, si lo hubo. */
  stopReason: StopReason | null;
  result: CloseResult | null;
  error: string | null;
}

const INITIAL: TrainingState = {
  status: "idle",
  sessionId: null,
  routeId: null,
  mode: "route",
  routeName: "",
  routeKind: null,
  cityName: "",
  points: [],
  path: null,
  traces: [],
  freeAllowed: false,
  track: [],
  distanceM: 0,
  speedKmh: null,
  startedAt: null,
  passes: [],
  visited: [],
  lastFix: null,
  weakGps: false,
  readings: 0,
  background: false,
  rules: DEFAULT_TRAINING_RULES,
  bikeWarnings: 0,
  steps: null,
  stopReason: null,
  result: null,
  error: null,
};

const HEARTBEAT_MS = 30_000;
const FLUSH_EVERY = 10;

function isNetworkError(e: unknown): boolean {
  if (!navigator.onLine) return true;
  const msg = String((e as Error)?.message ?? e).toLowerCase();
  return msg.includes("failed to fetch") || msg.includes("network") || msg.includes("load failed") || msg.includes("fetch");
}

class TrainingController {
  private state: TrainingState = INITIAL;
  private listeners = new Set<() => void>();
  private engine: CollectionEngine | null = null;
  private stopGps: (() => Promise<void>) | null = null;
  private releaseScreen: (() => void) | null = null;
  private buffer: CompactReading[] = [];
  private live = new LiveStats();
  private seq = 0;
  private heartbeatTimer: ReturnType<typeof setInterval> | null = null;
  private weakTimer: ReturnType<typeof setInterval> | null = null;
  private userId: string | null = null;
  private restored = false;
  private onPass: ((p: LivePass) => void) | null = null;
  private onBike: ((n: number) => void) | null = null;
  private bike: BikeDetector | null = null;
  private steps: StepCounter | null = null;
  /** Bukys contados en vivo por punto (para no mostrar "+1" que el servidor no va a dar). */
  private pointPassesToday: NonNullable<api.MyStatus["point_passes_today"]> = {};
  private sessionsFull = false;
  private athletePointIds = new Set<string>();
  private athleteBukysToday = 0;
  private athleteDailyCap = 10;
  private finishing = false;
  /** Pasadas por puntos válidas según el motor, antes de aplicar los límites. */
  private routeCandidates: LivePass[] = [];
  private freeReadings: GpsReading[] = [];
  private onRoute: (lat: number, lon: number) => boolean = () => false;
  private routePasses: LivePass[] = [];
  private freeAllowed = false;

  // ---------------------------------------------------------------- store
  subscribe = (fn: () => void) => {
    this.listeners.add(fn);
    return () => this.listeners.delete(fn);
  };
  getSnapshot = () => this.state;
  private set(patch: Partial<TrainingState>) {
    this.state = { ...this.state, ...patch };
    this.listeners.forEach((fn) => fn());
  }

  /** Avisa a la pantalla en cada pasada nueva (animación "+1 Buky", vibración). */
  setPassListener(fn: ((p: LivePass) => void) | null) {
    this.onPass = fn;
  }

  /** Avisa a la pantalla en cada aviso de bicicleta (n = avisos acumulados). */
  setBikeListener(fn: ((n: number) => void) | null) {
    this.onBike = fn;
  }

  // ---------------------------------------------------------------- ciclo de vida
  async start(
    userId: string,
    route: BukyRoute | null,
    cityName: string,
    rules: TrainingRules = DEFAULT_TRAINING_RULES,
    /** Rutas oficiales de la ciudad (cuentan en cualquier modo) y si hay treino livre fuera de ellas. */
    extra: { officialRoutes?: BukyRoute[]; freeAllowed?: boolean; pointPassesToday?: api.MyStatus["point_passes_today"]; athleteBukysToday?: number; athleteDailyCap?: number; sessionsFull?: boolean } = {},
  ): Promise<void> {
    if (this.state.status === "running" || this.state.status === "starting") return;
    if (route && route.points.length === 0) throw new Error("route_without_points");
    const inPlay = [...(route ? [route] : []), ...(extra.officialRoutes ?? []).filter((r) => r.id !== route?.id)];
    this.userId = userId;
    const sessionId = crypto.randomUUID();
    this.set({ ...INITIAL, status: "starting", routeName: route?.name ?? "Treino livre", cityName });

    try {
      await api.startSession(sessionId, route?.id ?? null, {
        platform: getGpsSource().kind,
        ua: navigator.userAgent.slice(0, 200),
        app: "buky-web-1",
      }, route ? "route" : "free");
    } catch (e) {
      this.set({ ...INITIAL, status: "error", error: isNetworkError(e) ? "offline" : (e as Error).message });
      throw e;
    }

    const meta: storage.TrainingMeta = {
      sessionId,
      userId,
      routeId: route?.id ?? null,
      routeName: route?.name ?? "Treino livre",
      routeKind: route?.kind ?? null,
      mode: route ? "route" : "free",
      cityName,
      points: inPlay.flatMap((r) => r.points),
      path: route?.path ?? null,
      traces: inPlay.map((r) => r.path?.length ? r.path : r.points).map((t) => t.map((p) => ({ lat: p.lat, lon: p.lon }))),
      freeAllowed: route ? Boolean(extra.freeAllowed) : true,
      pointPassesToday: extra.pointPassesToday,
      sessionsFull: extra.sessionsFull,
      athletePointIds: inPlay.filter((r) => r.kind === "athlete").flatMap((r) => r.points.map((p) => p.id)),
      athleteBukysToday: extra.athleteBukysToday,
      athleteDailyCap: extra.athleteDailyCap,
      startedAt: Date.now(),
      phase: "running",
      rules,
    };
    storage.saveMeta(meta);
    await this.beginTracking(meta, []);
  }

  /** Reanuda tras recargar la app: entrenamiento en curso o envío pendiente. */
  async restore(userId: string): Promise<void> {
    if (this.restored) return;
    this.restored = true;
    const meta = storage.loadMeta();
    if (!meta || meta.userId !== userId) return;
    this.userId = userId;
    if (meta.phase === "pending") {
      this.set({
        ...INITIAL,
        status: "pending",
        sessionId: meta.sessionId,
        routeId: meta.routeId,
        mode: meta.mode ?? "route",
        routeName: meta.routeName,
        routeKind: meta.routeKind,
        cityName: meta.cityName,
        points: meta.points,
        path: meta.path ?? null,
        traces: meta.traces ?? [],
        freeAllowed: meta.freeAllowed ?? meta.mode === "free",
        startedAt: meta.startedAt,
        rules: { ...DEFAULT_TRAINING_RULES, ...meta.rules },
        bikeWarnings: meta.bikeWarnings ?? 0,
        stopReason: meta.stopReason ?? null,
      });
      void this.sendPending();
      return;
    }
    const readings = await storage.readReadings(meta.sessionId).catch(() => [] as CompactReading[]);
    await this.beginTracking(meta, readings);
  }

  private async beginTracking(meta: storage.TrainingMeta, previous: CompactReading[]) {
    const rules = { ...DEFAULT_TRAINING_RULES, ...meta.rules };
    this.engine = new CollectionEngine(meta.points);
    this.live = new LiveStats();
    this.freeReadings = previous.map((r) => toReading(meta.sessionId, r));
    this.pointPassesToday = meta.pointPassesToday ?? {};
    this.sessionsFull = meta.sessionsFull ?? false;
    this.athletePointIds = new Set(meta.athletePointIds ?? []);
    this.athleteBukysToday = meta.athleteBukysToday ?? 0;
    this.athleteDailyCap = meta.athleteDailyCap ?? 10;
    this.bike = new BikeDetector({ speedKmh: rules.bike_speed_kmh, windowS: rules.bike_window_s, windowNoStepsS: rules.bike_window_nosteps_s });
    this.bike.warnings = meta.bikeWarnings ?? 0;
    this.onRoute = routeMask(meta.traces ?? []);
    this.freeAllowed = meta.freeAllowed ?? meta.mode === "free";
    // Reconstruye el estado del motor y el recorrido con lo ya registrado
    for (const r of previous) {
      const res = this.engine.process(toReading(meta.sessionId, r), r[2]);
      if (res.accepted) this.live.add(r[3], r[4], r[1]);
    }
    this.evaluateRoutePasses(meta.points, rules);
    const free = this.freeEvaluation(meta.startedAt, rules);
    const merged = this.mergePasses(free.marks, rules);
    this.seq = previous.length ? previous[previous.length - 1][0] + 1 : 0;
    this.buffer = [];
    const source = getGpsSource();
    this.set({
      ...INITIAL,
      status: "running",
      sessionId: meta.sessionId,
      routeId: meta.routeId,
      mode: meta.mode ?? "route",
      routeName: meta.routeName,
      routeKind: meta.routeKind,
      cityName: meta.cityName,
      points: meta.points,
      path: meta.path ?? null,
      traces: meta.traces ?? [],
      freeAllowed: this.freeAllowed,
      startedAt: meta.startedAt,
      passes: merged,
      visited: [...new Set(this.routePasses.map((p) => p.pointId))],
      readings: previous.length,
      background: source.background,
      rules,
      bikeWarnings: this.bike.warnings,
      steps: null,
      ...this.live.snapshot(),
      ...(this.freeAllowed ? { markDistanceM: free.markedM } : {}),
      ...(meta.mode === "free" ? { distanceM: free.stats.distanceM } : {}),
    });

    this.stopGps = await source.start(
      (fix) => this.handleFix(fix),
      (err) => this.set({ error: err, weakGps: true }),
    );
    if (!source.background) this.releaseScreen = await keepScreenOn();
    void startStepCounter().then((c) => {
      if (this.state.status !== "running" || this.state.sessionId !== meta.sessionId) {
        void c?.stop();
        return;
      }
      this.steps = c;
      this.set({ steps: Boolean(c) });
    });

    this.heartbeatTimer = setInterval(() => void this.sendHeartbeat(), HEARTBEAT_MS);
    this.weakTimer = setInterval(() => {
      const f = this.state.lastFix;
      const weak = !f || Date.now() - f.at > 20_000 || f.accuracy > 25;
      if (weak !== this.state.weakGps) this.set({ weakGps: weak });
      // Límite de tiempo: se cierra solo y conserva los Bukys
      if (this.state.status === "running" && this.state.startedAt && Date.now() - this.state.startedAt >= rules.session_max_min * 60_000) {
        void this.finish("time_limit");
      }
    }, 5_000);
  }

  private freeEvaluation(startedAt: number, rules: TrainingRules) {
    return evaluateFreeSession(
      this.freeReadings, engineRules(rules),
      { from: startedAt - 60_000, to: startedAt + rules.session_max_min * 60_000 },
      rules.free_km_per_buky,
      (a, b) => this.onRoute((a.lat + b.lat) / 2, (a.lon + b.lon) / 2),
    );
  }

  /** Bukys de puntos + Bukys por distancia fuera de ruta, por hora y con el tope diario. */
  private mergePasses(marks: { kmMark: number; at: number; valid: boolean }[], rules: TrainingRules): LivePass[] {
    if (this.sessionsFull) { this.routePasses = []; return []; }
    const candidates = [
      ...this.routeCandidates,
      ...(this.freeAllowed ? marks.filter((m) => m.valid).map((m) => ({ pointId: "", label: `${m.kmMark} km`, at: m.at })) : []),
    ].sort((a, b) => a.at - b.at);
    const accepted = countEligiblePasses(candidates, rules, this.pointPassesToday, this.sessionsFull, this.athletePointIds, this.athleteBukysToday, this.athleteDailyCap);
    this.routePasses = accepted.filter((p) => p.pointId);
    return accepted;
  }

  /** Recalcula todo el recorrido (caro): solo cuando el motor detecta una pasada o al reanudar. */
  private evaluateRoutePasses(points: api.RoutePoint[], rules: TrainingRules) {
    // Sin ventana de tiempo: el reloj del GPS puede no coincidir con el del teléfono.
    const evaluation = evaluateSession(points, this.freeReadings, engineRules(rules));
    const labels = new Map(points.map((p) => [p.id, p.label]));
    this.routeCandidates = evaluation.status !== "valid" ? [] : evaluation.passes
      .filter((p) => p.valid)
      .map((p) => ({ pointId: p.pointId, label: labels.get(p.pointId) ?? "", at: p.at }));
  }

  private handleFix(fix: RawFix) {
    const sessionId = this.state.sessionId;
    if (!sessionId || !this.engine || this.state.status !== "running") return;
    const compact: CompactReading = [
      this.seq++,
      Math.round(fix.fixTime),
      Math.round(fix.receivedAt),
      round6(fix.lat),
      round6(fix.lon),
      Math.round(fix.accuracy * 10) / 10,
      fix.simulated ? 1 : 0,
    ];
    this.buffer.push(compact);
    if (this.buffer.length >= FLUSH_EVERY) void this.flush();

    const res = this.engine.process(toReading(sessionId, compact), fix.receivedAt);
    let snap: ReturnType<LiveStats["snapshot"]> | null = null;
    let warned = false;
    if (res.accepted) {
      this.live.add(fix.lat, fix.lon, fix.fixTime);
      snap = this.live.snapshot();
      warned = this.bike?.update(fix.fixTime, snap.speedKmh, this.steps?.current() ?? null) ?? false;
    }
    const patch: Partial<TrainingState> = {
      ...(snap ?? {}),
      ...(warned ? { bikeWarnings: this.bike!.warnings } : {}),
      lastFix: { lat: fix.lat, lon: fix.lon, accuracy: fix.accuracy, at: fix.receivedAt },
      readings: this.state.readings + 1,
      weakGps: fix.accuracy > 25,
      error: null,
    };
    const rules = this.state.rules;
    this.freeReadings.push(toReading(sessionId, compact));
    const free = this.freeEvaluation(this.state.startedAt ?? 0, rules);
    if (this.freeAllowed) patch.markDistanceM = free.markedM;
    if (this.state.mode === "free") patch.distanceM = free.stats.distanceM;
    if (res.passes.length) this.evaluateRoutePasses(this.state.points, rules);
    const merged = this.mergePasses(free.marks, rules);
    patch.visited = [...new Set(this.routePasses.map((p) => p.pointId))];
    const known = new Set(this.state.passes.map((p) => `${p.pointId}:${p.label}:${p.at}`));
    merged.filter((p) => !known.has(`${p.pointId}:${p.label}:${p.at}`)).forEach((p) => this.onPass?.(p));
    patch.passes = merged;
    this.set(patch);
    if (warned) {
      const n = this.bike!.warnings;
      const meta = storage.loadMeta();
      if (meta) storage.saveMeta({ ...meta, bikeWarnings: n });
      this.onBike?.(n);
      if (n >= rules.bike_warnings_to_stop) void this.finish("bike");
    }
  }

  private async flush() {
    const sessionId = this.state.sessionId;
    if (!sessionId || this.buffer.length === 0) return;
    const chunk = this.buffer;
    this.buffer = [];
    try {
      await storage.appendReadings(sessionId, chunk);
    } catch {
      this.buffer = chunk.concat(this.buffer); // reintenta en el próximo lote
    }
  }

  private async sendHeartbeat() {
    const s = this.state;
    if (s.status !== "running" || !s.sessionId) return;
    try {
      await api.heartbeat(s.sessionId, s.passes.length, s.passes.at(-1)?.pointId ?? null);
    } catch {
      /* sin conexión: el latido es informativo */
    }
  }

  private async stopTracking() {
    if (this.heartbeatTimer) clearInterval(this.heartbeatTimer);
    if (this.weakTimer) clearInterval(this.weakTimer);
    this.heartbeatTimer = this.weakTimer = null;
    await this.stopGps?.().catch(() => {});
    this.stopGps = null;
    this.releaseScreen?.();
    this.releaseScreen = null;
    await this.steps?.stop().catch(() => {});
    this.steps = null;
    await this.flush();
  }

  /** Terminar (el atleta, el límite de tiempo o la bicicleta): detiene el GPS y envía el recorrido. */
  async finish(reason: StopReason = "user"): Promise<CloseResult | null> {
    if (this.state.status !== "running" || this.finishing) return null;
    this.finishing = true;
    this.set({ stopReason: reason });
    try {
      await this.stopTracking();
    } finally {
      this.finishing = false;
    }
    const meta = storage.loadMeta();
    if (meta) storage.saveMeta({ ...meta, phase: "pending", endedAt: Date.now(), stopReason: reason, bikeWarnings: this.state.bikeWarnings });
    this.set({ status: "pending" });
    return this.sendPending();
  }

  /** Envía el entrenamiento pendiente. Si falla por red, lo deja pendiente y reintenta. */
  async sendPending(): Promise<CloseResult | null> {
    const sessionId = this.state.sessionId;
    if (!sessionId || this.state.status === "closing") return null;
    this.set({ status: "closing", error: null });
    try {
      const readings = await storage.readReadings(sessionId);
      const result = await api.closeSession(sessionId, readings, {
        stop_reason: this.state.stopReason ?? "user",
        bike_warnings: this.state.bikeWarnings,
      });
      storage.saveMeta(null);
      await storage.deleteReadings(sessionId).catch(() => {});
      this.set({ status: "done", result });
      return result;
    } catch (e) {
      const offline = isNetworkError(e);
      this.set({ status: "pending", error: offline ? "offline" : (e as api.BukyApiError).code ?? "close_failed" });
      if (offline) window.addEventListener("online", () => void this.sendPending(), { once: true });
      return null;
    }
  }

  /** Vuelve al estado inicial después de ver el resumen. */
  reset() {
    if (this.state.status === "done" || this.state.status === "error") this.set(INITIAL);
  }
}

/** Apply the same point, session and total limits to chronologically ordered candidates. */
export function countEligiblePasses(candidates: LivePass[], rules: TrainingRules, history: NonNullable<api.MyStatus["point_passes_today"]> = {}, sessionsFull = false, athletePointIds = new Set<string>(), athleteToday = 0, athleteCap = 10): LivePass[] {
  if (sessionsFull) return [];
  const perPoint = new Map(Object.entries(history).map(([id, p]) => [id, { n: p.n, last: Date.parse(p.last_at) }]));
  const accepted: LivePass[] = [];
  for (const p of candidates) {
    if (accepted.length + rules.bukys_today >= rules.daily_cap) break;
    if (athletePointIds.has(p.pointId) && athleteToday >= athleteCap) continue;
    if (p.pointId) {
      const prior = perPoint.get(p.pointId) ?? { n: 0, last: -Infinity };
      if (prior.n >= rules.point_max_per_day || p.at < prior.last + rules.point_min_gap_min * 60_000) continue;
      perPoint.set(p.pointId, { n: prior.n + 1, last: p.at });
    }
    accepted.push(p);
    if (athletePointIds.has(p.pointId)) athleteToday++;
  }
  return accepted;
}

function engineRules(r: TrainingRules) {
  return { speedMinKmh: r.speed_min_kmh, speedMaxKmh: r.speed_max_kmh, speedWindowS: r.speed_window_s,
    vehicleWindowS: r.vehicle_window_s, maxAccuracyM: r.max_accuracy_m, mockMaxRatio: r.mock_max_ratio,
    bikeSpeedKmh: r.bike_speed_kmh, bikeWindowNoStepsS: r.bike_window_nosteps_s };
}

function round6(x: number) {
  return Math.round(x * 1e6) / 1e6;
}

function toReading(sessionId: string, r: CompactReading): GpsReading {
  return {
    id: `${sessionId}:${r[0]}`,
    sessionId,
    seq: r[0],
    fixTime: r[1],
    receivedAt: r[2],
    lat: r[3],
    lon: r[4],
    accuracy: r[5],
    speed: null,
    altitude: null,
    bearing: null,
    simulated: r[6] === 1,
  };
}

export const training = new TrainingController();
