import { useInfiniteQuery, useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { haversineMeters } from "@/features/buky/engine";
import { useAuth } from "@/contexts/AuthContext";
import * as api from "./api";

export const qk = {
  profile: (id?: string) => ["buky", "profile", id] as const,
  summary: ["buky", "summary"] as const,
  raffles: ["buky", "raffles"] as const,
  city: (code?: number | null) => ["buky", "city", code] as const,
  routes: (city?: number | null) => ["buky", "routes", city] as const,
  coupons: (city?: number | null) => ["buky", "coupons", city] as const,
  sessions: (id?: string) => ["buky", "sessions", id] as const,
  states: ["buky", "states"] as const,
  routeRules: ["buky", "route-rules"] as const,
  status: ["buky", "status"] as const,
};

export function useRaffleHistory(month: string | null, offset = 0) {
  const { user } = useAuth();
  return useQuery({ queryKey: [...qk.raffles, "history", month, offset], queryFn: () => api.getRaffleHistory(month, offset), enabled: Boolean(user), staleTime: 30_000 });
}

export function useRaffleCalendar(from: string, to: string) {
  const { user } = useAuth();
  return useQuery({ queryKey: [...qk.raffles, "calendar", from, to], queryFn: () => api.getRaffleCalendar(from, to), enabled: Boolean(user), staleTime: 30_000 });
}

export function useRankingPage(scope: "city" | "national", cityCode: number | null, month: string | null) {
  const { user } = useAuth();
  return useInfiniteQuery({ queryKey: ["buky", "ranking-page", scope, cityCode, month], queryFn: ({ pageParam }) => api.getRankingPage(scope, cityCode, month, pageParam), initialPageParam: 0, getNextPageParam: (last, pages) => pages.reduce((n, p) => n + p.items.length, 0) < last.total ? pages.reduce((n, p) => n + p.items.length, 0) : undefined, enabled: Boolean(user), staleTime: 60_000 });
}

export function useBukyProfile() {
  const { user } = useAuth();
  return useQuery({
    queryKey: qk.profile(user?.id),
    queryFn: () => api.getProfile(user!.id),
    enabled: Boolean(user?.id),
    staleTime: 60_000,
  });
}

/**
 * Para jugar basta la ciudad del catálogo (decisión del cliente, 3/11/2026): barrio e Instagram
 * son obligatorios al crear cuenta nueva, pero opcionales para los atletas que ya existían.
 */
export function isProfileComplete(p?: api.BukyProfile | null): boolean {
  return Boolean((p?.city_code || (p?.city && p?.country)) && p?.sport && p?.gender && p?.birth_date && p?.phone);
}

export function useUpdateProfile() {
  const { user, updateUserContext } = useAuth();
  const qc = useQueryClient();
  return useMutation({
    mutationFn: (patch: Parameters<typeof api.updateProfile>[1]) => api.updateProfile(user!.id, patch),
    onSuccess: (p) => {
      qc.setQueryData(qk.profile(user?.id), p);
      updateUserContext({ name: p.name ?? undefined, city: p.city ?? "", country: p.country ?? "", avatar: p.avatar_url ?? "" });
      qc.invalidateQueries({ queryKey: ["buky", "coupons"] });
    },
  });
}

export function useCity(code?: number | null) {
  return useQuery({
    queryKey: qk.city(code),
    queryFn: () => api.getCity(code!),
    enabled: Boolean(code),
    staleTime: Infinity,
  });
}

/** Catálogo completo en memoria (se descarga una vez por sesión). */
export function useAllCities(enabled = true) {
  return useQuery({ queryKey: ["buky", "all-cities"], queryFn: api.listAllCities, staleTime: Infinity, gcTime: Infinity, enabled });
}

export function useStates() {
  return useQuery({ queryKey: qk.states, queryFn: api.listStates, staleTime: Infinity });
}

export function useSummary() {
  const { user } = useAuth();
  return useQuery({ queryKey: qk.summary, queryFn: api.getSummary, enabled: Boolean(user), staleTime: 15_000 });
}

/** Progreso histórico (Fase 1), bloqueo por bicicleta y reglas del entrenamiento (paso 24). */
export function useMyStatus() {
  const { user } = useAuth();
  return useQuery({ queryKey: qk.status, queryFn: api.getMyStatus, enabled: Boolean(user), staleTime: 15_000 });
}

export function useMyPassedPointsToday(routeId?: string | null) {
  const { user } = useAuth();
  return useQuery({
    queryKey: ["buky", "passed-points-today", user?.id, routeId],
    queryFn: () => api.listMyPassedPointsToday(user!.id, routeId!),
    enabled: Boolean(user?.id && routeId),
    staleTime: 15_000,
    refetchInterval: 30_000,
  });
}

export function useRoutes(cityCode?: number | null) {
  return useQuery({
    queryKey: qk.routes(cityCode),
    queryFn: () => api.listRoutes(cityCode!),
    enabled: Boolean(cityCode),
    staleTime: 60_000,
  });
}

export function useZoneCoupons(cityCode?: number | null) {
  const { user } = useAuth();
  return useQuery({
    queryKey: qk.coupons(cityCode),
    queryFn: () => api.getZoneCoupons(cityCode),
    enabled: Boolean(user),
    staleTime: 60_000,
  });
}

export function useMySessions(month: string | null = null, offset = 0) {
  const { user } = useAuth();
  return useQuery({
    queryKey: [...qk.sessions(user?.id), month, offset],
    queryFn: () => api.listMySessions(user!.id, 25, offset, month),
    enabled: Boolean(user?.id),
  });
}

export interface RouteRules {
  /** Distancia entre Bukys a lo largo del trazo (m). */
  minGapM: number;
  /** Radio de cada Buky (m). */
  radiusM: number;
  minLengthM: number;
  minPoints: number;
  maxPoints: number;
  dailyCap: number;
  maxCityKm: number;
}

export function useRouteRules() {
  return useQuery({
    queryKey: qk.routeRules,
    staleTime: 5 * 60_000,
    queryFn: async (): Promise<RouteRules> => {
      const s = await api.getSettings([
        "buky_athlete_route_min_point_gap_m",
        "buky_athlete_route_min_length_m",
        "buky_athlete_route_min_points",
        "buky_athlete_route_max_points",
        "buky_athlete_route_daily_cap",
        "buky_athlete_route_max_city_km",
        "buky_point_radius_default_m",
      ]);
      return {
        minGapM: s.buky_athlete_route_min_point_gap_m ?? 200,
        minLengthM: s.buky_athlete_route_min_length_m ?? 1000,
        minPoints: s.buky_athlete_route_min_points ?? 3,
        maxPoints: s.buky_athlete_route_max_points ?? 30,
        dailyCap: s.buky_athlete_route_daily_cap ?? 10,
        maxCityKm: s.buky_athlete_route_max_city_km ?? 60,
        radiusM: s.buky_point_radius_default_m ?? 50,
      };
    },
  });
}

export function useSendToRaffle() {
  const qc = useQueryClient();
  return useMutation({
    // La clave la genera la pantalla al confirmar: si la red falla y se reintenta, no se duplica el envío.
    mutationFn: (input: Parameters<typeof api.sendToRaffle>[0]) => api.sendToRaffle(input),
    onSuccess: () => {
      void qc.invalidateQueries({ queryKey: qk.summary });
      void qc.invalidateQueries({ queryKey: qk.raffles });
      void qc.invalidateQueries({ queryKey: qk.status });
    },
  });
}

/**
 * Sorteios del atleta (paso 25): abiertos (marcando cuáles valen donde está ahora), próximos,
 * resultados y mis premios. La posición se redondea (~1 km) para no recargar a cada paso.
 */
export function useMyRaffles(pos?: { lat: number; lon: number } | null) {
  const { user } = useAuth();
  const key = pos ? `${pos.lat.toFixed(2)},${pos.lon.toFixed(2)}` : "none";
  return useQuery({
    queryKey: [...qk.raffles, key],
    queryFn: () => api.getMyRaffles(pos ? { lat: Number(pos.lat.toFixed(3)), lon: Number(pos.lon.toFixed(3)) } : null),
    enabled: Boolean(user),
    staleTime: 30_000,
    placeholderData: (prev) => prev,
  });
}

export function usePublicRaffleWinners() {
  const { user } = useAuth();
  return useQuery({
    queryKey: ["buky", "public-raffle-winners"],
    queryFn: api.getPublicRaffleWinners,
    enabled: Boolean(user),
    staleTime: 60_000,
  });
}

export function useIsRouteTester() {
  const { user } = useAuth();
  return useQuery({ queryKey: ["buky", "route-tester", user?.id], queryFn: api.isRouteTester, enabled: Boolean(user), staleTime: 5 * 60_000 });
}

/**
 * Cupones "en esta zona": los de la ciudad del atleta solo cuentan si está físicamente en ella
 * (dentro del radio de la ciudad). Lejos de su ciudad (p. ej. probando desde otro país) solo
 * quedan los digitales, que se usan en la app. Sin ubicación se muestran todos.
 */
export function useCouponsHere(pos?: { lat: number; lon: number } | null) {
  const { data: profile } = useBukyProfile();
  const { data: city } = useCity(profile?.city_code);
  const { data: rules } = useRouteRules();
  const { data: all = [] } = useZoneCoupons(profile?.city_code);
  const away = Boolean(pos && city && haversineMeters(pos.lat, pos.lon, city.lat, city.lon) > (rules?.maxCityKm ?? 60) * 1000);
  return { coupons: away ? all.filter((c) => c.kind === "digital") : all, away };
}

/** Ranking de la ciudad y ganadores de patrocinio para Início (paso 26). */
export function useCityRanking(cityCode?: number | null) {
  const { user } = useAuth();
  return useQuery({ queryKey: ["buky", "ranking", cityCode ?? null], queryFn: () => api.getCityRanking(cityCode), enabled: Boolean(user), staleTime: 60_000 });
}

export function useSponsorshipWinners() {
  const { user } = useAuth();
  return useQuery({ queryKey: ["buky", "sponsor-winners"], queryFn: api.getSponsorshipWinners, enabled: Boolean(user), staleTime: 5 * 60_000 });
}

export function useNationalRanking() {
  const { user } = useAuth();
  return useQuery({ queryKey: ["buky", "ranking", "national"], queryFn: api.getNationalRanking, enabled: Boolean(user), staleTime: 60_000 });
}


// Las claves incluyen el usuario para evitar compartir datos entre sesiones.
export function useCampaignCurrent() {
  const { user } = useAuth();
  return useQuery({ queryKey: ["buky", "campaigns", user?.id, "current"], queryFn: api.getCampaignCurrent, enabled: !!user, staleTime: 30000 });
}
export function useCampaignRanking(id: string | undefined, scope: api.CampaignScope, limit = 25, offset = 0) {
  const { user } = useAuth();
  return useQuery({ queryKey: ["buky", "campaigns", user?.id, "ranking", id, scope, limit, offset], queryFn: () => api.getCampaignRanking(id!, scope, limit, offset), enabled: !!user && !!id, staleTime: 30000 });
}
export function useCampaignResults() {
  const { user } = useAuth();
  return useQuery({ queryKey: ["buky", "campaigns", user?.id, "results"], queryFn: api.getCampaignResults, enabled: !!user });
}
export function useCampaignPrizes() {
  const { user } = useAuth();
  return useQuery({ queryKey: ["buky", "campaigns", user?.id, "prizes"], queryFn: api.getCampaignPrizes, enabled: !!user });
}
export function useSendToCampaign() {
  const qc = useQueryClient();
  return useMutation({ mutationFn: api.sendToCampaign, onSuccess: () => {
    void qc.invalidateQueries({ queryKey: ["buky", "campaigns"] });
    void qc.invalidateQueries({ queryKey: qk.summary });
  } });
}


export function usePartnerCouponCatalog(kind: api.PartnerCouponKind | null) {
  const { user } = useAuth();
  return useQuery({ queryKey: ["buky", "partner-coupon-catalog", user?.id, kind], queryFn: () => api.getPartnerCouponCatalog(kind), enabled: Boolean(user), staleTime: 15_000, refetchInterval: 30_000 });
}
export function useMyPartnerCoupons() {
  const { user } = useAuth();
  return useQuery({ queryKey: ["buky", "my-partner-coupons", user?.id], queryFn: api.getMyPartnerCoupons, enabled: Boolean(user), staleTime: 15_000, refetchInterval: 30_000 });
}
export function useDownloadPartnerCoupon() {
  const qc = useQueryClient();
  return useMutation({ mutationFn: api.downloadPartnerCoupon, onSuccess: async () => {
    await Promise.all([qc.invalidateQueries({ queryKey: ["buky", "partner-coupon-catalog"] }), qc.invalidateQueries({ queryKey: ["buky", "my-partner-coupons"] })]);
  } });
}
export function usePartnerCouponLookup() {
  return useMutation({ mutationFn: api.lookupPartnerCoupon });
}
export function usePartnerCouponRedeem() {
  const qc = useQueryClient();
  return useMutation({ mutationFn: ({ id, channel }: { id: string; channel: "qr" | "code" }) => api.redeemPartnerCoupon(id, channel), onSuccess: async () => {
    await Promise.all([qc.invalidateQueries({ queryKey: ["buky", "partner-coupon-catalog"] }), qc.invalidateQueries({ queryKey: ["buky", "my-partner-coupons"] })]);
  } });
}
