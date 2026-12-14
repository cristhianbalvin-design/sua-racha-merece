import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/lib/supabase";

export type AdminScope = "city" | "brazil";
export type InviteKind = "kit" | "patrocinio";
export type AdminUser = { user_id: string; name: string | null; nickname: string | null; city_code: number | null; city: string | null; email: string | null; phone: string | null; premium: boolean };
export type AdminRankingRow = AdminUser & { pos: number; score: number; bukys: number; days_done: number; month_days: number; multiplier: number; top3: boolean };
export type AdminInvite = AdminUser & { cycle_start: string | null; edition_name: string | null; invited_at: string };
async function rpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw error;
  return data as T;
}
const key = ["admin-buky", "monthly-ranking"] as const;
export function useAdminRanking(scope: AdminScope, cycle: string) {
  return useQuery({ queryKey: [...key, scope, cycle], queryFn: () => rpc<AdminRankingRow[]>("buky_admin_ranking_table", { p_scope: scope, p_cycle: `${cycle}-01` }), enabled: /^\d{4}-\d{2}$/.test(cycle) });
}
export function useAdminRankingSearch(query: string) {
  return useQuery({ queryKey: [...key, "search", query], queryFn: () => rpc<AdminUser[]>("buky_admin_search_users", { p_q: query }), enabled: query.trim().length >= 2 });
}
export function useRankingInvitations(kind: InviteKind) {
  return useQuery({ queryKey: [...key, "invitations", kind], queryFn: () => rpc<AdminInvite[]>("buky_admin_list_invitations", { p_kind: kind }) });
}
export function useAdminRankingActions() {
  const qc = useQueryClient();
  const refresh = () => { void qc.invalidateQueries({ queryKey: key }); void qc.invalidateQueries({ queryKey: ["admin-buky", "partner-coupons"] }); };
  const coupon = useMutation({ mutationFn: (v: { user: string; coupon: string; note: string }) => rpc<{ duplicate: boolean }>("buky_admin_assign_coupon", { p_user: v.user, p_coupon: v.coupon, p_note: v.note || null }), onSuccess: refresh });
  const premium = useMutation({ mutationFn: (v: { user: string; on: boolean }) => rpc<{ changed: boolean }>("buky_admin_set_manual_premium", { p_user: v.user, p_on: v.on }), onSuccess: refresh });
  const invite = useMutation({ mutationFn: (v: { user: string; kind: InviteKind }) => rpc<{ created: boolean }>("buky_admin_invite_sponsorship", { p_user: v.user, p_kind: v.kind }), onSuccess: refresh });
  return { coupon, premium, invite };
}

export type TestTop3 = { scope: "city" | "brazil"; position: number; alias: string | null; nickname: string | null; city: string | null; city_code: number; score: number };
export type TestModeStatus = { enabled: boolean; cycle_start: string; cycle_state: "open" | "frozen"; closed: boolean; is_test: boolean; participants: number; last_closed_at: string | null; top3: TestTop3[] };
export function useRankingTestMode() {
  const qc = useQueryClient();
  const status = useQuery({ queryKey: [...key, "test-status"], queryFn: () => rpc<TestModeStatus>("buky_admin_test_mode_status", {}) });
  const refresh = () => {
    void qc.invalidateQueries({ queryKey: key });
    void qc.invalidateQueries({ queryKey: ["buky", "monthly-ranking"] });
    void qc.invalidateQueries({ queryKey: ["buky", "ranking-announcements"] });
    void qc.invalidateQueries({ queryKey: ["buky", "month-cycle"] });
    void qc.invalidateQueries({ queryKey: ["buky", "summary"] });
  };
  const toggle = useMutation({ mutationFn: (on: boolean) => rpc("buky_admin_set_test_mode", { p_on: on }), onSuccess: refresh });
  const close = useMutation({ mutationFn: (v: { notify: boolean; reset: boolean }) => rpc<{ top3: TestTop3[]; notifications_sent: number }>("buky_admin_ranking_close_now", { p_notify: v.notify, p_reset: v.reset }), onSuccess: refresh });
  const undo = useMutation({ mutationFn: (cycle: string) => rpc("buky_admin_ranking_undo_test", { p_cycle: cycle }), onSuccess: refresh });
  return { status, toggle, close, undo };
}
