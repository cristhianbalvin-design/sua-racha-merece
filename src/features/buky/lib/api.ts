import { saoPauloDay } from "./raffleCalendar";
/**
 * Capa de datos de Buky: todas las llamadas a Supabase de la app del atleta.
 * Las reglas viven en el servidor (SQL 15–17 y la Edge Function buky-close-session);
 * aquí solo se leen datos y se llaman funciones.
 */
import { decodePolyline } from "./polyline";
export { decodePolyline };
import { supabase } from "@/lib/supabase";
import type { BukyPoint } from "@/features/buky/engine";
import { normalizeName } from "./validation";

// ------------------------------------------------------------------ tipos

export interface BukyProfile {
  id: string;
  name: string | null;
  email: string | null;
  avatar_url: string | null;
  city: string | null;
  country: string | null;
  city_code: number | null;
  state_code: number | null;
  instagram: string | null;
  neighborhood: string | null;
  nickname: string | null;
  phone: string | null;
  sport: string | null;
  gender: string | null;
  birth_date: string | null;
  whatsapp: string | null;
  campaigns_participated: number | null;
}

export interface City {
  code: number;
  name: string;
  state_code: number;
  uf: string;
  lat: number;
  lon: number;
}

export interface BrState {
  code: number;
  uf: string;
  name: string;
}

export interface RoutePoint extends BukyPoint {
  seq: number;
}

export interface BukyRoute {
  id: string;
  name: string;
  city_code: number;
  kind: "official" | "athlete";
  owner_id: string | null;
  active: boolean;
  length_m: number | null;
  /** Trazo dibujado (rutas del atleta, paso 21); null en rutas por puntos. */
  path?: { lat: number; lon: number }[] | null;
  points: RoutePoint[];
}

export interface LastSession {
  id: string;
  status: "valid" | "invalid";
  ended_at: string | null;
  bukys: number;
  passes: number;
  route: string;
  city: string;
  invalid_reason: string | null;
}

export interface OpenPeriod {
  id: string;
  name: string;
  ends_at: string;
  draw_at: string;
  my_bukys: number;
  my_tickets: string[];
}

export interface Win {
  period: string;
  coupon: string;
  benefit: string | null;
  sponsor: string;
  kind: "physical" | "digital";
  ticket: string | null;
  redeem_code: string | null;
  redeem_instructions: string | null;
  valid_until: string | null;
  delivery_status: string;
  drawn_at: string;
}

export interface BukySummary {
  balance: number;
  found_total: number;
  gift_total: number;
  sent_total: number;
  passes_valid_total: number;
  sessions_total: number;
  last_session: LastSession | null;
  open_period: OpenPeriod | null;
  wins: Win[];
}

export interface ZoneCoupon {
  coupon_id: string;
  period_id: string;
  period_name: string;
  period_status: "open" | "scheduled";
  ends_at: string;
  title: string;
  description: string | null;
  benefit: string | null;
  image_url: string | null;
  kind: "physical" | "digital";
  scope: "city" | "state" | "national";
  winners_count: number;
  valid_until: string | null;
  sponsor_name: string;
  sponsor_logo_url: string | null;
  sponsor_instagram: string | null;
}

export interface SessionHistoryItem {
  id: string;
  status: string;
  started_at: string;
  ended_at: string | null;
  bukys_awarded: number;
  passes_valid: number;
  distance_m: number | null;
  invalid_reason: string | null;
  route_name: string;
  city_name: string | null;
  /** Paso 24/26: datos para la tarjeta del historial (estilo Strava). */
  duration_s: number | null;
  avg_speed_kmh: number | null;
  start_city: string | null;
  /** Trazo de la ruta (o sus Bukys en orden) para el croquis de la tarjeta. */
  shape: { lat: number; lon: number }[];
}

export interface CloseResult {
  status: "valid" | "invalid";
  reason: string | null;
  bukys: number;
  balance: number;
  passes_valid?: number;
  passes_rejected?: number;
  duplicate?: boolean;
  route_polyline?: string | null;
  passes?: { point_id: string; km_mark?: number | null; at: string; speed_kmh: number | null; valid: boolean; awarded?: boolean; reject_reason: string | null }[];
  stats?: { distanceM: number; durationS: number; maxSpeedKmh: number; avgSpeedKmh: number; bikeWarnings?: number };
  /** Por qué terminó: el atleta, el límite de tiempo o la bicicleta (paso 24). */
  stop_reason?: StopReason | null;
}

export type StopReason = "user" | "time_limit" | "bike";

import { DEFAULT_TRAINING_RULES, type TrainingRules } from "../training/rules";
export { DEFAULT_TRAINING_RULES, type TrainingRules };

export interface MyStatus {
  found_total: number;
  gift_total: number;
  sponsorship_min: number;
  free_photo_min: number;
  tester: boolean;
  free_enabled: boolean;
  plan: "freemium" | "premium";
  sessions_today: number;
  sessions_max: number;
  bukys_today: number;
  bukys_max: number;
  bike_stops_today: number;
  blocked_today: boolean;
  rules: TrainingRules;
}

export async function getMyStatus(): Promise<MyStatus> {
  const { data, error } = await supabase.rpc("buky_my_status");
  if (error) fail(error);
  const s = data as MyStatus;
  return { ...s, rules: { ...DEFAULT_TRAINING_RULES, ...(s?.rules ?? {}) } };
}

/** Error con el código que devuelve el SQL (p. ej. "no_open_period"). */
export class BukyApiError extends Error {
  constructor(public code: string, message?: string) {
    super(message ?? code);
  }
}

// Filas tal como las devuelve PostgREST (con las relaciones embebidas)
type One<T> = T | T[] | null;
const one = <T,>(v: One<T>): T | null => (Array.isArray(v) ? v[0] ?? null : v);
interface CityRow { code: number; name: string; state_code: number; lat: number; lon: number; br_states: One<{ uf: string }> }
interface PointRow { id: string; seq: number; label: string | null; lat: number; lon: number; radius_m: number }
interface RouteRow { id: string; name: string; city_code: number; kind: "official" | "athlete"; owner_id: string | null; active: boolean; length_m: number | null; path: { lat: number; lon: number }[] | null; buky_points: PointRow[] | null }
interface SessionRow {
  id: string; status: string; mode: "route" | "free"; route_polyline: string | null; started_at: string; ended_at: string | null; bukys_awarded: number; passes_valid: number;
  distance_m: number | null; invalid_reason: string | null; duration_s: number | null; avg_speed_kmh: number | null;
  start_city: One<{ name: string }>;
  buky_routes: One<{ name: string; path: { lat: number; lon: number }[] | null; buky_points: { lat: number; lon: number; seq: number }[]; br_cities: One<{ name: string }> }>;
}
const toCity = (c: CityRow): City => ({ code: c.code, name: c.name, state_code: c.state_code, lat: c.lat, lon: c.lon, uf: one(c.br_states)?.uf ?? "" });

function fail(error: { message?: string; code?: string } | null): never {
  const msg = error?.message ?? "unknown_error";
  throw new BukyApiError(msg.split(":")[0].trim(), msg);
}

// ------------------------------------------------------------------ perfil y ciudades

const PROFILE_COLUMNS =
  "id, name, email, avatar_url, city, country, city_code, state_code, instagram, neighborhood, nickname, phone, sport, gender, birth_date, whatsapp, campaigns_participated";

export async function getProfile(userId: string): Promise<BukyProfile> {
  const { data, error } = await supabase.from("users").select(PROFILE_COLUMNS).eq("id", userId).single();
  if (error) fail(error);
  return data as BukyProfile;
}

export async function updateProfile(
  userId: string,
  patch: Partial<Pick<BukyProfile, "name" | "city_code" | "instagram" | "neighborhood" | "avatar_url" | "nickname" | "phone" | "whatsapp">>,
): Promise<BukyProfile> {
  const { data, error } = await supabase.from("users").update(patch).eq("id", userId).select(PROFILE_COLUMNS).single();
  if (error) fail(error);
  return data as BukyProfile;
}

export { normalizeName };

export async function searchCities(query: string, stateCode?: number | null, limit = 12): Promise<City[]> {
  const q = normalizeName(query);
  if (q.length < 2) return [];
  let req = supabase
    .from("br_cities")
    .select("code, name, state_code, lat, lon, br_states!inner(uf)")
    .like("name_norm", `${q}%`)
    .order("is_capital", { ascending: false })
    .order("name")
    .limit(limit);
  if (stateCode) req = req.eq("state_code", stateCode);
  const { data, error } = await req;
  if (error) fail(error);
  return ((data ?? []) as unknown as CityRow[]).map(toCity);
}

/** Catálogo completo de ciudades (5.571) para el buscador del dispositivo. Se pide una vez. */
export async function listAllCities(): Promise<import("./citySearch").CatalogCity[]> {
  const page = 1000; // límite de filas por respuesta de la API
  const out: import("./citySearch").CatalogCity[] = [];
  for (let from = 0; ; from += page) {
    const { data, error } = await supabase
      .from("br_cities")
      .select("code, name, state_code, lat, lon, is_capital, br_states!inner(uf)")
      .order("code")
      .range(from, from + page - 1);
    if (error) fail(error);
    const rows = (data ?? []) as unknown as (CityRow & { is_capital: boolean })[];
    for (const c of rows) out.push({ ...toCity(c), is_capital: c.is_capital, norm: normalizeName(c.name) });
    if (rows.length < page) break;
  }
  return out;
}

export async function getCity(code: number): Promise<City | null> {
  const { data, error } = await supabase
    .from("br_cities")
    .select("code, name, state_code, lat, lon, br_states!inner(uf)")
    .eq("code", code)
    .maybeSingle();
  if (error) fail(error);
  if (!data) return null;
  return toCity(data as unknown as CityRow);
}

export async function listStates(): Promise<BrState[]> {
  const { data, error } = await supabase.from("br_states").select("code, uf, name").order("uf");
  if (error) fail(error);
  return (data ?? []) as BrState[];
}

// ------------------------------------------------------------------ rutas

export async function listRoutes(cityCode: number): Promise<BukyRoute[]> {
  const { data, error } = await supabase
    .from("buky_routes")
    .select("id, name, city_code, kind, owner_id, active, length_m, path, buky_points(id, seq, label, lat, lon, radius_m)")
    .eq("city_code", cityCode)
    .eq("active", true)
    .order("kind")
    .order("name");
  if (error) fail(error);
  return ((data ?? []) as unknown as RouteRow[]).map((r) => ({
    id: r.id,
    name: r.name,
    city_code: r.city_code,
    kind: r.kind,
    owner_id: r.owner_id,
    active: r.active,
    length_m: r.length_m,
    path: r.path ?? null,
    points: (r.buky_points ?? [])
      .sort((a, b) => a.seq - b.seq)
      .map((p) => ({ id: p.id, seq: p.seq, label: p.label ?? `BUKY_${String(p.seq + 1).padStart(2, "0")}`, lat: p.lat, lon: p.lon, radiusM: p.radius_m })),
  }));
}

export async function createAthleteRoute(
  name: string,
  cityCode: number,
  points: { lat: number; lon: number; label?: string }[],
): Promise<string> {
  const { data, error } = await supabase.rpc("buky_create_athlete_route", {
    p_name: name,
    p_city_code: cityCode,
    p_points: points,
  });
  if (error) fail(error);
  return data as string;
}

export async function setMyRouteActive(routeId: string, active: boolean): Promise<void> {
  const { error } = await supabase.rpc("buky_set_my_route_active", { p_route_id: routeId, p_active: active });
  if (error) fail(error);
}

export async function getSettings(keys: string[]): Promise<Record<string, number>> {
  const { data, error } = await supabase.from("app_settings").select("key, value").in("key", keys);
  if (error) fail(error);
  const out: Record<string, number> = {};
  for (const row of (data ?? []) as { key: string; value: unknown }[]) {
    const v = Number(row.value);
    if (Number.isFinite(v)) out[row.key] = v;
  }
  return out;
}

export async function listMyPassedPointsToday(userId: string, routeId: string): Promise<string[]> {
  const day = saoPauloDay(new Date().toISOString());
  const points = new Set<string>();
  const pageSize = 1000;
  for (let offset = 0; ; offset += pageSize) {
    const { data, error } = await supabase.from("buky_passes").select("point_id")
      .eq("user_id", userId).eq("route_id", routeId).eq("valid", true).eq("local_day", day)
      .order("id").range(offset, offset + pageSize - 1);
    if (error) fail(error);
    const rows = (data ?? []) as { point_id: string }[];
    for (const row of rows) points.add(row.point_id);
    if (rows.length < pageSize) break;
  }
  return [...points];
}

// ------------------------------------------------------------------ entrenamiento

export async function startSession(sessionId: string, routeId: string | null, client: Record<string, unknown>, mode: "route" | "free" = "route"): Promise<void> {
  const { error } = await supabase.rpc("buky_start_session", {
    p_session_id: sessionId,
    p_route_id: routeId,
    p_client: client,
    p_mode: mode,
  });
  if (error) fail(error);
}

export async function heartbeat(sessionId: string, livePasses: number, lastPointId: string | null): Promise<void> {
  const { error } = await supabase.rpc("buky_heartbeat", {
    p_session_id: sessionId,
    p_live_passes: livePasses,
    p_last_point_id: lastPointId,
  });
  if (error) fail(error);
}

/** Lectura compacta: [seq, fixTime, receivedAt, lat, lon, accuracy, simulated]. */
export type CompactReading = [number, number, number, number, number, number, number];

export async function closeSession(
  sessionId: string,
  readings: CompactReading[],
  info: { stop_reason?: StopReason; bike_warnings?: number } = {},
): Promise<CloseResult> {
  const { data, error } = await supabase.functions.invoke("buky-close-session", {
    body: { session_id: sessionId, readings, ...info },
  });
  if (error) {
    // FunctionsHttpError trae la respuesta: se extrae el código de error del cuerpo
    let code = "close_failed";
    try {
      const body = await (error as { context?: { json?: () => Promise<{ error?: string }> } }).context?.json?.();
      if (body?.error) code = body.error;
    } catch {
      /* sin cuerpo */
    }
    throw new BukyApiError(code, error.message);
  }
  return data as CloseResult;
}

export async function listMySessions(userId: string, limit = 25, offset = 0, month?: string | null): Promise<SessionHistoryItem[]> {
  if (month && !/^\d{4}-(0[1-9]|1[0-2])$/.test(month)) throw new Error("Mês inválido");
  const nextMonth = month ? new Date(`${month}-01T12:00:00Z`) : null;
  nextMonth?.setUTCMonth(nextMonth.getUTCMonth() + 1);
  const range = supabase
    .from("buky_sessions")
    .select(
      "id, status, mode, route_polyline, started_at, ended_at, bukys_awarded, passes_valid, distance_m, invalid_reason, duration_s, avg_speed_kmh, start_city:br_cities!buky_sessions_start_city_code_fkey(name), buky_routes(name, path, buky_points(lat, lon, seq), br_cities(name))",
    )
    .eq("user_id", userId)
    .in("status", ["valid", "invalid"]);
  const filtered = month ? range.gte("started_at", `${month}-01T00:00:00-03:00`).lt("started_at", `${nextMonth!.toISOString().slice(0, 7)}-01T00:00:00-03:00`) : range;
  const { data, error } = await filtered.order("started_at", { ascending: false }).order("id").range(offset, offset + limit - 1);
  if (error) fail(error);
  return ((data ?? []) as unknown as SessionRow[]).map((s) => ({
    id: s.id,
    status: s.status,
    started_at: s.started_at,
    ended_at: s.ended_at,
    bukys_awarded: s.bukys_awarded,
    passes_valid: s.passes_valid,
    distance_m: s.distance_m,
    invalid_reason: s.invalid_reason,
    route_name: s.mode === "free" ? "Treino livre" : one(s.buky_routes)?.name ?? "",
    city_name: one(one(s.buky_routes)?.br_cities ?? null)?.name ?? null,
    duration_s: s.duration_s,
    avg_speed_kmh: s.avg_speed_kmh,
    start_city: one(s.start_city)?.name ?? null,
    shape:
      (s.route_polyline ? decodePolyline(s.route_polyline) : null) ?? one(s.buky_routes)?.path ??
      [...(one(s.buky_routes)?.buky_points ?? [])].sort((a, b) => a.seq - b.seq).map((p) => ({ lat: p.lat, lon: p.lon })),
  }));
}

// ------------------------------------------------------------------ bolsa y sorteos

export async function getSummary(): Promise<BukySummary> {
  const { data, error } = await supabase.rpc("buky_my_summary");
  if (error) fail(error);
  return data as BukySummary;
}

export async function getZoneCoupons(cityCode?: number | null): Promise<ZoneCoupon[]> {
  const { data, error } = await supabase.rpc("buky_zone_coupons", cityCode ? { p_city_code: cityCode } : {});
  if (error) fail(error);
  return (data ?? []) as ZoneCoupon[];
}

/** Envía Bukys a un sorteo elegido (paso 25): desde donde está el atleta y con el reglamento aceptado. */
export async function sendToRaffle(input: {
  periodId: string;
  amount: number;
  lat: number | null;
  lon: number | null;
  rulesVersion: number;
  idempotencyKey: string;
}): Promise<{ ticket: string; amount: number; period_name?: string; ends_at?: string; balance?: number; duplicate: boolean }> {
  const { data, error } = await supabase.rpc("buky_send_to_raffle_v2", {
    p_period_id: input.periodId,
    p_amount: input.amount,
    p_lat: input.lat,
    p_lon: input.lon,
    p_rules_version: input.rulesVersion,
    p_idempotency_key: input.idempotencyKey,
  });
  if (error) fail(error);
  return data;
}

/** Testador de rutas o admin (paso 19): puede crear rutas propias fuera de su ciudad. */
export async function isRouteTester(): Promise<boolean> {
  const { data, error } = await supabase.rpc("buky_is_route_tester");
  if (error) return false; // si el paso 19 aún no está aplicado, se comporta como atleta común
  return data === true;
}

// ------------------------------------------------------------------ pantalla Sorteios (paso 20)

export interface Prize {
  id: string;
  title: string;
  description: string | null;
  benefit: string | null;
  image_url: string | null;
  kind: "physical" | "digital";
  scope: "raffle" | "city" | "state" | "national";
  /** % de descuento (paso 25): los premios se sortean de mayor a menor %. */
  discount_pct?: number | null;
  city: string | null;
  uf: string | null;
  winners_count: number;
  valid_until: string | null;
  redeem_instructions: string | null;
  sponsor: { name: string; logo_url: string | null; instagram: string | null; website: string | null };
}

export interface RafflePeriod {
  id: string;
  name: string;
  status: "scheduled" | "open" | "closed" | "drawn" | "cancelled" | "merged";
  cadence?: "weekly" | "biweekly" | "monthly" | "none";
  starts_at: string;
  ends_at: string;
  draw_at: string;
  drawn_at: string | null;
  /** Ciudades del sorteo; national = todo Brasil. */
  national?: boolean;
  cities?: string[];
  /** Vale para la ciudad donde está el atleta ahora (puede enviar). */
  available_here?: boolean;
  participants?: number;
  min_participants?: number;
  redeem_days?: number;
  rules?: { version: number; text: string; provisional: boolean; accepted: boolean };
  my_bukys: number;
  my_tickets: string[];
  prizes: Prize[];
}

/** Resultado anónimo de un premio: cuántos ganaron y en qué ciudades, nunca quiénes. */
export interface PrizeResult {
  prize_id: string;
  title: string;
  benefit: string | null;
  image_url: string | null;
  discount_pct?: number | null;
  sponsor: string;
  winners: number;
  cities: string[];
  mine: boolean;
  public_winners?: PublicRaffleWinner[];
}

export interface PublicRaffleWinner {
  period_id: string;
  coupon_id: string;
  initials: string;
  nickname: string | null;
}

export async function getPublicRaffleWinners(): Promise<PublicRaffleWinner[]> {
  const { data, error } = await supabase.rpc("buky_public_winners");
  if (error) fail(error);
  return (data ?? []) as PublicRaffleWinner[];
}

export interface PastRaffle extends RafflePeriod {
  my_wins: number;
  participants: number;
  results: PrizeResult[];
}

export interface MyPrize extends Prize {
  result_id: string;
  period: string;
  ticket: string | null;
  redeem_code: string | null;
  redeem_token?: string | null;
  redeemed_at?: string | null;
  delivery_status: "pending" | "notified" | "delivered" | "unclaimed" | "standby" | "expired";
  /** winner = ganador; substitute = suplente (recibe el premio si el ganador no canjea a tiempo). */
  role?: "winner" | "substitute";
  redeem_deadline?: string | null;
  drawn_at: string;
}

export interface MyRaffles {
  /** Ciudad donde está el atleta ahora (null sin ubicación o fuera de Brasil). */
  here: { code: number; name: string } | null;
  /** Sorteos abiertos (y cerrados esperando el sorteo), primero los que valen donde está. */
  open: RafflePeriod[];
  upcoming: RafflePeriod[];
  past: PastRaffle[];
  my_prizes: MyPrize[];
}

export async function getMyRaffles(pos?: { lat: number; lon: number } | null): Promise<MyRaffles> {
  const { data, error } = await supabase.rpc("buky_my_raffles", { p_lat: pos?.lat ?? null, p_lon: pos?.lon ?? null });
  if (error) fail(error);
  return (data ?? { here: null, open: [], upcoming: [], past: [], my_prizes: [] }) as MyRaffles;
}

export interface RaffleHistory {
  months: { month: string; count: number }[];
  items: PastRaffle[];
  total: number;
  my_prizes: MyPrize[];
}

export async function getRaffleHistory(month: string | null, offset = 0): Promise<RaffleHistory> {
  const { data, error } = await supabase.rpc("buky_my_raffle_history", { p_month: month, p_limit: 12, p_offset: offset });
  if (error) fail(error);
  return (data ?? { months: [], items: [], total: 0, my_prizes: [] }) as RaffleHistory;
}

export async function getRaffleCalendar(from: string, to: string): Promise<import("./raffleCalendar").CalendarPeriod[]> {
  const { data, error } = await supabase.rpc("buky_raffle_calendar", { p_from: from, p_to: to });
  if (error) fail(error);
  return (data ?? []) as import("./raffleCalendar").CalendarPeriod[];
}

/** Premio por canjear: ganador (o suplente activado) con el plazo corriendo. */
export const isToRedeem = (p: Pick<MyPrize, "delivery_status">) => p.delivery_status === "pending" || p.delivery_status === "notified";

// ------------------------------------------------------------------ historial de un entrenamiento

export interface SessionPass {
  point_id: string;
  km_mark: number | null;
  passed_at: string;
  speed_kmh: number | null;
  valid: boolean;
  awarded: boolean;
  reject_reason: string | null;
}

export interface SessionDetail {
  id: string;
  status: "running" | "valid" | "invalid" | "abandoned";
  started_at: string;
  ended_at: string | null;
  distance_m: number | null;
  duration_s: number | null;
  avg_speed_kmh: number | null;
  max_speed_kmh: number | null;
  passes_valid: number;
  passes_rejected: number;
  bukys_awarded: number;
  invalid_reason: string | null;
  track_path: string | null;
  mode: "route" | "free";
  route_polyline: string | null;
  route: { id: string; name: string; kind: "official" | "athlete"; path: { lat: number; lon: number }[] | null; city: string | null; points: RoutePoint[] } | null;
  passes: SessionPass[];
}

export async function getSessionDetail(id: string): Promise<SessionDetail> {
  const { data, error } = await supabase
    .from("buky_sessions")
    .select(
      "id, status, started_at, ended_at, distance_m, duration_s, avg_speed_kmh, max_speed_kmh, passes_valid, passes_rejected, bukys_awarded, invalid_reason, track_path, mode, route_polyline, " +
        "buky_routes(id, name, kind, path, br_cities(name), buky_points(id, seq, label, lat, lon, radius_m)), " +
        "buky_passes(point_id, km_mark, passed_at, speed_kmh, valid, awarded, reject_reason)",
    )
    .eq("id", id)
    .single();
  if (error) fail(error);
  type Row = Omit<SessionDetail, "route" | "passes"> & {
    buky_routes: One<RouteRow & { br_cities: One<{ name: string }> }>;
    buky_passes: SessionPass[] | null;
  };
  const r = data as unknown as Row;
  const route = one(r.buky_routes);
  const num = (v: unknown) => (v == null ? null : Number(v));
  return {
    ...r,
    avg_speed_kmh: num(r.avg_speed_kmh),
    max_speed_kmh: num(r.max_speed_kmh),
    route: route
      ? {
          id: route.id,
          name: route.name,
          kind: route.kind,
          path: route.path ?? null,
          city: one(route.br_cities)?.name ?? null,
          points: (route.buky_points ?? [])
            .sort((a, b) => a.seq - b.seq)
            .map((p) => ({ id: p.id, seq: p.seq, label: p.label ?? `BUKY_${String(p.seq + 1).padStart(2, "0")}`, lat: p.lat, lon: p.lon, radiusM: p.radius_m })),
        }
      : null,
    passes: (r.buky_passes ?? []).sort((a, b) => a.passed_at.localeCompare(b.passed_at)),
  };
}

/** Lecturas GPS del recorrido guardado (archivo .json.gz privado del atleta, paso 22). */
export async function getSessionTrack(trackPath: string): Promise<{ lat: number; lon: number; t: number; acc: number }[]> {
  const { data, error } = await supabase.storage.from("buky-tracks").download(trackPath);
  if (error || !data) throw new BukyApiError("track_unavailable", error?.message ?? "track_unavailable");
  const { parseTrackFile } = await import("./trackFile");
  return parseTrackFile(data);
}

// ---------------------------------------------------------------- Início (paso 26)

export interface CityRanking {
  city: string | null;
  period: string;
  top: { pos: number; initials: string; nickname: string | null; avatar_url: string | null; bukys: number; me: boolean }[];
  me: { pos: number; bukys: number } | null;
  total: number;
}

/** Top 3 de la ciudad por Bukys recogidos corriendo (histórico) y mi posición. */
export async function getCityRanking(cityCode?: number | null): Promise<CityRanking | null> {
  const { data, error } = await supabase.rpc("buky_city_ranking", { p_city_code: cityCode ?? null });
  if (error) fail(error);
  return (data as CityRanking) ?? null;
}

export async function getNationalRanking(): Promise<CityRanking | null> {
  const { data, error } = await supabase.rpc("buky_national_ranking");
  if (error) fail(error);
  return (data as CityRanking) ?? null;
}

export interface RankingPage extends Omit<CityRanking, "top"> {
  months: string[];
  items: CityRanking["top"];
}

export async function getRankingPage(scope: "city" | "national", cityCode: number | null, month: string | null, offset: number): Promise<RankingPage> {
  const { data, error } = await supabase.rpc("buky_ranking_page", { p_scope: scope, p_city_code: cityCode, p_month: month, p_limit: 25, p_offset: offset });
  if (error) fail(error);
  return data as RankingPage;
}

export interface SponsorWinner {
  name: string;
  avatar_url: string | null;
  media: string[];
  campaign: string;
  prize: string | null;
  city: string | null;
  created_at: string;
}

/** Ganadores de patrocinio (carrusel de Início). */
export async function getSponsorshipWinners(): Promise<SponsorWinner[]> {
  const { data, error } = await supabase.rpc("buky_sponsorship_winners", { p_limit: 12 });
  if (error) fail(error);
  return (data ?? []) as SponsorWinner[];
}



// Contrato de las campañas por mérito; el servidor calcula las posiciones finales.
export type CampaignPlan = "free" | "premium";
export type CampaignScope = "city" | "brasil";
export interface Campaign { id: string; code: string; name: string; status: "open" | "closing" | "closed"; send_starts_on: string; send_ends_on: string; close_day: string; send_days: number; can_send: boolean; participating: boolean; total_sent: number; sends_count: number; days_done: number }
export interface CampaignCurrent { plan: CampaignPlan; balance: number; history_total: number; balance_resets_on: string | null; campaigns: Campaign[] }
export interface CampaignSendResult { duplicate: boolean; total_sent: number; sends_count: number; balance: number }
export interface CampaignRankingItem { pos: number; initials: string; nickname: string | null; bukys: number; multiplier: number | null; score: number | null; days_done: number; role: string | null; me: boolean }
export interface CampaignRanking { campaign_id: string; name: string; status: string; final: boolean; scope: CampaignScope; city_code: number | null; total: number; items: CampaignRankingItem[]; me: { pos: number; bukys: number; multiplier: number | null; score: number | null; days_done: number; send_days: number; role: string | null } | null }
export interface CampaignResultPosition { pos: number; role: string | null; takes_rank: number | null; days_done: number; send_days: number; multiplier: number; score: number; bukys: number }
export interface CampaignResult { id: string; code: string; name: string; plan: CampaignPlan; close_day: string; my_city: CampaignResultPosition | null; my_brasil: CampaignResultPosition | null; top_city: CampaignResultTop[]; top_brasil: CampaignResultTop[] }
export interface CampaignResultTop { pos: number; initials: string; nickname: string | null; score: number }
export interface CampaignPrize { result_id: string; campaign_id: string; campaign_name: string; plan: CampaignPlan; scope: CampaignScope; city_code: number | null; rank: number; substitute: boolean; score: number; days_done: number; send_days: number; multiplier: number; delivery_status: string; response_deadline: string | null; prize: { title: string; description: string; kind: string; image_url: string | null } }

export async function getCampaignCurrent(): Promise<CampaignCurrent> {
  const { data, error } = await supabase.rpc("buky_campaign_current");
  if (error) throw error;
  return data as unknown as CampaignCurrent;
}
export async function sendToCampaign(input: { campaignId: string; amount: number; idempotencyKey: string }): Promise<CampaignSendResult> {
  const { data, error } = await supabase.rpc("buky_campaign_send", { p_campaign_id: input.campaignId, p_amount: input.amount, p_idempotency_key: input.idempotencyKey });
  if (error) throw error;
  return data as unknown as CampaignSendResult;
}
export async function getCampaignRanking(id: string, scope: CampaignScope, limit = 25, offset = 0): Promise<CampaignRanking> {
  const { data, error } = await supabase.rpc("buky_campaign_ranking", { p_campaign_id: id, p_scope: scope, p_limit: limit, p_offset: offset });
  if (error) throw error;
  return data as unknown as CampaignRanking;
}
export async function getCampaignResults(): Promise<CampaignResult[]> {
  const { data, error } = await supabase.rpc("buky_campaign_results_list");
  if (error) throw error;
  return (data ?? []) as unknown as CampaignResult[];
}
export async function getCampaignPrizes(): Promise<CampaignPrize[]> {
  const { data, error } = await supabase.rpc("buky_my_campaign_prizes");
  if (error) throw error;
  return (data ?? []) as unknown as CampaignPrize[];
}


// Cupones gratuitos de parceiros: las restricciones se comprueban en el servidor.
export type PartnerCouponKind = "physical" | "digital";
export interface PartnerCouponDownload { id: string; code: string; token: string; expires_at: string }
export interface PartnerCoupon {
  id: string; title: string; description: string | null; benefit: string | null; image_url: string | null;
  kind: PartnerCouponKind; city_code: number | null; valid_until: string | null; redeem_instructions: string | null;
  sponsor: { id: string; name: string; logo_url: string | null; instagram: string | null; website: string | null };
  monthly_limit: number; used_this_month: number; stock_left: number | null; can_download: boolean;
  active_download: PartnerCouponDownload | null;
}
export interface MyPartnerCoupon extends PartnerCouponDownload {
  downloaded_at: string; redeemed_at: string | null; status: "active" | "redeemed" | "expired";
  coupon: { id: string; title: string; benefit: string | null; kind: PartnerCouponKind; image_url: string | null; redeem_instructions: string | null; sponsor_name: string; sponsor_logo: string | null };
}
export interface PartnerCouponLookup {
  status: "not_found" | "valid" | "expired" | "redeemed"; download_id?: string;
  prize?: { title: string; benefit: string; kind: PartnerCouponKind }; athlete_short_name?: string;
  expires_at?: string; redeemed_at?: string | null;
}
export async function getPartnerCouponCatalog(kind: PartnerCouponKind | null): Promise<PartnerCoupon[]> {
  const { data, error } = await supabase.rpc("buky_coupon_catalog", { p_kind: kind });
  if (error) throw error;
  return (data ?? []) as PartnerCoupon[];
}
export async function downloadPartnerCoupon(couponId: string): Promise<{ duplicate: boolean; download: PartnerCouponDownload }> {
  const { data, error } = await supabase.rpc("buky_coupon_download", { p_coupon_id: couponId });
  if (error) throw error;
  return data as { duplicate: boolean; download: PartnerCouponDownload };
}
export async function getMyPartnerCoupons(): Promise<MyPartnerCoupon[]> {
  const { data, error } = await supabase.rpc("buky_my_coupon_downloads");
  if (error) throw error;
  return (data ?? []) as MyPartnerCoupon[];
}
export async function lookupPartnerCoupon(value: string): Promise<PartnerCouponLookup> {
  const { data, error } = await supabase.rpc("buky_partner_coupon_lookup", { p_value: value });
  if (error) throw error;
  return data as PartnerCouponLookup;
}
export async function redeemPartnerCoupon(id: string, channel: "qr" | "code"): Promise<{ download_id: string; redeemed_at: string }> {
  const { data, error } = await supabase.rpc("buky_partner_coupon_redeem", { p_download_id: id, p_channel: channel });
  if (error) throw error;
  return data as { download_id: string; redeemed_at: string };
}
