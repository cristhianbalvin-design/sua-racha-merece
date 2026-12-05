import { supabase } from "@/lib/supabase";
import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";

export type CampaignScope = "city" | "brasil";
export type PrizeRank = 1 | 2 | 3;
export interface AdminCampaign {
  id: string; code: string; plan: "free" | "premium"; name: string;
  status: "scheduled" | "open" | "closing" | "closed"; is_test: boolean;
  send_starts_on: string; send_ends_on: string; close_day: string;
  closed_at: string | null; published_at: string | null; sha256: string | null;
  participants: number; bukys_sent: number; prizes: number;
  response_days: number | null; is_custom: boolean;
}
export interface CampaignPrize {
  id: string; campaign_id: string; scope: CampaignScope; city_code: number | null;
  rank: PrizeRank; title: string; description: string; kind: "physical" | "virtual"; image_url: string | null;
}
export type PrizeInput = Omit<CampaignPrize, "id">;
export interface CampaignResult {
  result_id: string; scope: CampaignScope; city_code: number | null; position: number;
  role: "titular" | "suplente" | "participante"; takes_rank: number | null;
  score: number; multiplier: number; days_done: number; send_days: number; total_sent: number;
  delivery_status: "pending" | "contacted" | "delivered" | "forfeited";
  response_deadline: string | null; user_id: string; name: string | null; nickname: string | null;
  email: string | null; phone: string | null;
}
export interface CloseResult { status: string; duplicate: boolean; rows: number; sha256: string | null }
export interface PublishResult { published: boolean; duplicate: boolean; winners: number }
export interface PassResult { passed: boolean; rank: number; from_result_id: string; to_result_id: string; to_user_id: string }

export async function listCampaigns(month: string | null): Promise<AdminCampaign[]> {
  const { data, error } = await supabase.rpc("admin_buky_campaigns", { p_month: month });
  if (error) throw error;
  return (data ?? []) as AdminCampaign[];
}
// TODO: requiere la RPC admin_buky_campaign_prizes(p_campaign_id) con el contrato CampaignPrize[].
export async function listCampaignPrizes(id: string): Promise<CampaignPrize[]> {
  const { data, error } = await supabase.rpc("admin_buky_campaign_prizes", { p_campaign_id: id });
  if (error) throw error;
  return (data ?? []) as CampaignPrize[];
}
export async function listCampaignResults(id: string): Promise<CampaignResult[]> {
  const { data, error } = await supabase.rpc("admin_buky_campaign_results", { p_campaign_id: id });
  if (error) throw error;
  return (data ?? []) as CampaignResult[];
}
export async function setCampaignPrize(p: PrizeInput): Promise<string> {
  const { data, error } = await supabase.rpc("admin_buky_campaign_set_prize", {
    p_campaign_id: p.campaign_id, p_scope: p.scope, p_city_code: p.city_code, p_rank: p.rank,
    p_title: p.title, p_description: p.description, p_kind: p.kind, p_image_url: p.image_url,
  });
  if (error) throw error;
  return data as string;
}
export async function deleteCampaignPrize(id: string): Promise<boolean> {
  const { data, error } = await supabase.rpc("admin_buky_campaign_delete_prize", { p_prize_id: id });
  if (error) throw error;
  return data as boolean;
}
export async function closeCampaign(id: string, force = true): Promise<CloseResult> {
  const { data, error } = await supabase.rpc("admin_buky_campaign_close", { p_campaign_id: id, p_force: force });
  if (error) throw error;
  return data as CloseResult;
}
export async function publishCampaign(id: string): Promise<PublishResult> {
  const { data, error } = await supabase.rpc("admin_buky_campaign_publish", { p_campaign_id: id });
  if (error) throw error;
  return data as PublishResult;
}
export async function passCampaignPrize(id: string): Promise<PassResult> {
  const { data, error } = await supabase.rpc("admin_buky_campaign_pass_prize", { p_result_id: id });
  if (error) throw error;
  return data as PassResult;
}
const key = ["admin-buky", "campaigns"] as const;
export type CampaignDefinition = { name: string; startsOn: string; endsOn: string; responseDays: number | null };
export function useCampaignDefinitions() {
  const qc = useQueryClient();
  const refresh = () => qc.invalidateQueries({ queryKey: key });
  const args = (v: CampaignDefinition) => ({ p_name: v.name, p_starts_on: v.startsOn, p_ends_on: v.endsOn, p_response_days: v.responseDays });
  const define = useMutation({ mutationFn: async (v: CampaignDefinition) => { const { data, error } = await supabase.rpc("admin_buky_campaign_define", { ...args(v), p_code: null }); if (error) throw error; return data; }, onSuccess: refresh });
  const update = useMutation({ mutationFn: async (v: CampaignDefinition & { code: string }) => { const { data, error } = await supabase.rpc("admin_buky_campaign_update", { ...args(v), p_code: v.code }); if (error) throw error; return data; }, onSuccess: refresh });
  const cancel = useMutation({ mutationFn: async (code: string) => { const { data, error } = await supabase.rpc("admin_buky_campaign_cancel", { p_code: code }); if (error) throw error; return data; }, onSuccess: refresh });
  return { define, update, cancel };
}
export function useAdminCampaigns(month: string | null) {
  return useQuery({ queryKey: [...key, "list", month], queryFn: () => listCampaigns(month) });
}
export function useAdminCampaignPrizes(id: string) {
  return useQuery({ queryKey: [...key, "prizes", id], queryFn: () => listCampaignPrizes(id), retry: false });
}
export function useAdminCampaignResults(id: string) {
  return useQuery({ queryKey: [...key, "results", id], queryFn: () => listCampaignResults(id), retry: false });
}
export function useCampaignActions(id: string) {
  const qc = useQueryClient();
  const refresh = () => qc.invalidateQueries({ queryKey: key });
  return {
    save: useMutation({ mutationFn: setCampaignPrize, onSuccess: refresh }),
    remove: useMutation({ mutationFn: deleteCampaignPrize, onSuccess: refresh }),
    close: useMutation({ mutationFn: () => closeCampaign(id), onSuccess: refresh }),
    publish: useMutation({ mutationFn: () => publishCampaign(id), onSuccess: refresh }),
    pass: useMutation({ mutationFn: passCampaignPrize, onSuccess: refresh }),
  };
}
