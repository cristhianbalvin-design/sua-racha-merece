import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/lib/supabase";
import { eventErrorMessage, type CreatorKind } from "./eventsApi";

export type PayoutStatus = "pending" | "paid";
export type EventSettings = { event_split_creator_bps: number; event_photo_split_creator_bps: number; event_payout_days: number; photo_price_cents: number };
export type SetEventSettingsInput = { eventSplitBps?: number; photoSplitBps?: number; payoutDays?: number; photoPriceCents?: number };
export type CreatorPayment = { kind: CreatorKind; display_name: string; pix_key: string | null; active: boolean };
export type UpdateCreatorPaymentInput = { displayName: string | null; pixKey: string | null };
export type AdminPayout = { id: string; event_id: string; event_title: string; closed_at: string; close_is_test: boolean; creator_id: string; creator_name: string; creator_kind: CreatorKind; pix_key: string | null; gross_cents: number; creator_share_bps: number; creator_cents: number; platform_cents: number; due_at: string; status: PayoutStatus; paid_at: string | null; pix_reference: string | null; overdue: boolean };
export type MyPayout = Pick<AdminPayout, "event_title" | "event_id" | "gross_cents" | "creator_share_bps" | "creator_cents" | "due_at" | "status" | "paid_at">;
export type AdminPhotoEarning = { photographer_id: string; name: string; email: string | null; pix_key: string | null; pending_cents: number; pending_count: number; paid_cents: number; last_earning_at: string | null };
export type PhotoEarning = { event_photo_id: string; gross_cents: number; creator_cents: number; status: PayoutStatus; created_at: string };
export type MyPhotoEarnings = { pending_cents: number; paid_cents: number; items: PhotoEarning[] };

async function rpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw error;
  return data as T;
}
const key = ["buky", "events"] as const;
export function useEventSettings() { return useQuery({ queryKey: [...key, "settings"], queryFn: () => rpc<EventSettings>("buky_admin_get_event_settings", {}) }); }
export function useSetEventSettings() {
  const qc = useQueryClient();
  return useMutation({ mutationFn: (v: SetEventSettingsInput) => rpc<EventSettings>("buky_admin_set_event_settings", { p_event_split_bps: v.eventSplitBps, p_photo_split_bps: v.photoSplitBps, p_payout_days: v.payoutDays, p_photo_price_cents: v.photoPriceCents }), onSuccess: () => { void qc.invalidateQueries({ queryKey: key }); } });
}
export function useCreatorMe() { return useQuery({ queryKey: [...key, "creator-me"], queryFn: () => rpc<CreatorPayment | null>("buky_creator_me", {}), retry: false }); }
export function useUpdateCreatorPayment() {
  const qc = useQueryClient();
  return useMutation({ mutationFn: (v: UpdateCreatorPaymentInput) => rpc<Omit<CreatorPayment, "active">>("buky_creator_update_payment", { p_display_name: v.displayName, p_pix_key: v.pixKey }), onSuccess: () => { void qc.invalidateQueries({ queryKey: key }); } });
}
export function useAdminPayouts(status: PayoutStatus | null) { return useQuery({ queryKey: [...key, "admin-payouts", status], queryFn: () => rpc<AdminPayout[]>("buky_admin_list_payouts", { p_status: status }) }); }
export function useMarkPayoutPaid() {
  const qc = useQueryClient();
  return useMutation({ mutationFn: (v: { payout: string; pixReference: string | null }) => rpc<{ id: string; status: PayoutStatus; paid_at: string }>("buky_admin_mark_payout_paid", { p_payout: v.payout, p_pix_reference: v.pixReference }), onSuccess: () => { void qc.invalidateQueries({ queryKey: key }); } });
}
export function useMyPayouts() { return useQuery({ queryKey: [...key, "my-payouts"], queryFn: () => rpc<MyPayout[]>("buky_my_payouts", {}), retry: false }); }
export function useAdminPhotoEarnings() { return useQuery({ queryKey: [...key, "admin-photo-earnings"], queryFn: () => rpc<AdminPhotoEarning[]>("buky_admin_photo_earnings", {}) }); }
export function useMarkPhotoEarningsPaid() {
  const qc = useQueryClient();
  return useMutation({ mutationFn: (v: { photographer: string; pixReference: string | null }) => rpc<{ count: number; cents: number }>("buky_admin_mark_photo_earnings_paid", { p_photographer: v.photographer, p_pix_reference: v.pixReference }), onSuccess: () => { void qc.invalidateQueries({ queryKey: key }); } });
}
export function useMyPhotoEarnings() { return useQuery({ queryKey: [...key, "my-photo-earnings"], queryFn: () => rpc<MyPhotoEarnings>("buky_my_photo_earnings", {}), retry: false }); }

export function bpsToPercent(bps: number): string { return `${(bps / 100).toLocaleString("pt-BR", { maximumFractionDigits: 2 })}%`; }
export function percentToBps(text: string): number | null {
  const value = text.trim();
  if (!/^\d+(?:,\d{1,2})?$/.test(value)) return null;
  const [whole, fraction = ""] = value.split(",");
  const bps = Number(whole) * 100 + Number(fraction.padEnd(2, "0"));
  return Number.isSafeInteger(bps) && bps <= 10000 ? bps : null;
}
const payoutErrors: Record<string, string> = {
  invalid_split: "Informe um percentual entre 0% e 100%.", invalid_days: "Informe um prazo de pagamento válido.", invalid_price: "Informe um preço de foto válido.",
  forbidden: "Você não tem permissão para realizar esta ação.", not_creator: "Você não está cadastrado como organizador.", invalid_name: "Informe um nome público válido.", invalid_pix: "Informe uma chave Pix válida.",
  not_found: "Pagamento não encontrado.", already_paid: "Este pagamento já foi marcado como pago.", nothing_pending: "Não há ganhos pendentes para este fotógrafo.", not_photographer: "Esta área é só para fotógrafos cadastrados.",
};
export function payoutErrorMessage(code: string): string { return payoutErrors[code] ?? eventErrorMessage(code); }
