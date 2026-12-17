import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { useAuth } from "@/contexts/AuthContext";
import { supabase } from "@/lib/supabase";

export type MonthlyScope = "city" | "brazil";
export interface MonthCycle {
  cycle_start: string;
  cycle_end: string;
  state: "open" | "frozen";
  closes_at: string;
  resumes_at: string;
}
export interface MonthlyRankingItem {
  pos: number;
  initials: string;
  nickname: string | null;
  avatar_url: string | null;
  bukys: number;
  score: number;
  days_done: number;
  month_days: number;
  multiplier: number;
  premium: boolean;
  me: boolean;
  /** R09 (SQL 73): ciudad de la persona. */
  city?: string | null;
  uf?: string | null;
}
export interface MonthlyRanking extends MonthCycle {
  scope: MonthlyScope;
  city_code: number | null;
  city_name?: string | null;
  city_uf?: string | null;
  limit: number;
  total: number;
  items: MonthlyRankingItem[];
  me: Pick<MonthlyRankingItem, "pos" | "bukys" | "score" | "days_done" | "month_days" | "multiplier" | "premium"> | null;
}
export interface RankingAnnouncement {
  cycle_start: string;
  scope: MonthlyScope;
  city_code: number | null;
  pos: number;
  initials: string;
  nickname: string | null;
  avatar_url: string | null;
  bukys: number;
  score: number;
  multiplier: number;
  days_done: number;
  premium: boolean;
  me: boolean;
}
export interface RankingSendResult {
  send_id: string;
  cycle_start: string;
  sent: number;
  total_sent: number;
  sent_today: number;
  daily_limit: number;
  balance: number;
}

export async function getMonthlyRanking(scope: MonthlyScope, limit: number): Promise<MonthlyRanking> {
  const { data, error } = await supabase.rpc("buky_ranking_monthly", { p_scope: scope, p_limit: limit });
  if (error) throw error;
  return data as MonthlyRanking;
}
export async function getMonthCycle(): Promise<MonthCycle> {
  const { data, error } = await supabase.rpc("buky_month_cycle");
  if (error) throw error;
  const cycle = (data as MonthCycle[] | null)?.[0];
  if (!cycle) throw new Error("missing_cycle");
  return cycle;
}
export async function getRankingAnnouncements(): Promise<RankingAnnouncement[]> {
  // El paso 53 expone la tabla privada a través de esta RPC, no de acceso directo.
  const { data, error } = await supabase.rpc("buky_ranking_announcements_list");
  if (error) throw error;
  return (data ?? []) as RankingAnnouncement[];
}
export async function sendRanking(amount: number): Promise<RankingSendResult> {
  const { data, error } = await supabase.rpc("buky_ranking_send", { p_bukys: amount });
  if (error) throw error;
  return data as RankingSendResult;
}
function cycleRefreshInterval(cycle?: MonthCycle): number {
  if (!cycle) return 30_000;
  const boundary = Date.parse(cycle.state === "frozen" ? cycle.resumes_at : cycle.closes_at);
  if (!Number.isFinite(boundary)) return 30_000;
  return Math.min(30_000, Math.max(1000, boundary - Date.now() + 250));
}
export function useMonthlyRanking(scope: MonthlyScope, limit = 30) {
  const { user } = useAuth();
  return useQuery({ queryKey: ["buky", "monthly-ranking", user?.id, scope, limit], queryFn: () => getMonthlyRanking(scope, limit), enabled: !!user, staleTime: 15_000, refetchInterval: (query) => cycleRefreshInterval(query.state.data) });
}
export function useMonthCycle() {
  const { user } = useAuth();
  return useQuery({ queryKey: ["buky", "month-cycle", user?.id], queryFn: getMonthCycle, enabled: !!user, staleTime: 0, refetchInterval: (query) => cycleRefreshInterval(query.state.data) });
}
export function useRankingAnnouncements() {
  const { user } = useAuth();
  return useQuery({ queryKey: ["buky", "ranking-announcements", user?.id], queryFn: getRankingAnnouncements, enabled: !!user, staleTime: 30_000, refetchInterval: 60_000 });
}
/** SQL 69: tope diario de envío (21 por día, sumando todos los envíos). */
export interface RankingSendStatus { sent_today: number; daily_limit: number; remaining: number }
export async function getSendStatus(): Promise<RankingSendStatus> {
  const { data, error } = await supabase.rpc("buky_ranking_send_status");
  if (error) throw error;
  return data as RankingSendStatus;
}
export function useSendStatus(enabled = true) {
  const { user } = useAuth();
  return useQuery({ queryKey: ["buky", "send-status", user?.id], queryFn: getSendStatus, enabled: !!user && enabled, staleTime: 0 });
}
export function useSendRanking() {
  const qc = useQueryClient();
  return useMutation({ mutationFn: sendRanking, retry: false, onSuccess: () => {
    void qc.invalidateQueries({ queryKey: ["buky", "send-status"] });
    void qc.invalidateQueries({ queryKey: ["buky", "summary"] });
    void qc.invalidateQueries({ queryKey: ["buky", "monthly-ranking"] });
    void qc.invalidateQueries({ queryKey: ["buky", "month-cycle"] });
  } });
}

export function cycleIsFrozen(cycle: MonthCycle, now: number): boolean {
  return cycle.state === "frozen" || (now >= Date.parse(cycle.closes_at) && now < Date.parse(cycle.resumes_at));
}
