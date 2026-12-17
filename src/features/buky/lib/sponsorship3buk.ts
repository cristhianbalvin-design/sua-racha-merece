import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/lib/supabase";

export type ApplicationStatus = "submitted" | "evaluating" | "winner" | "rejected";
export type SponsorshipStatus = {
  state: "locked_free" | "locked_history" | "no_edition" | "awaiting_invite" | "invited" | "applied";
  plan: string; history_total: number; min_history: number; video_max_seconds: number; video_max_mb: number;
  edition: { id: string; name: string; starts_on: string; ends_on: string; days_left: number } | null;
  question: string | null; attempts_used: number; attempts_max: number;
  application: { id: string; status: ApplicationStatus; created_at: string; carousel_consent: boolean } | null;
};
export const sponsorshipKey = ["buky", "sponsorship-3buk"] as const;
export async function getSponsorshipStatus(): Promise<SponsorshipStatus> {
  const { data, error } = await supabase.rpc("buky_sponsorship_premium_status");
  if (error) throw error;
  return data as SponsorshipStatus;
}
export function useSponsorshipStatus() {
  return useQuery({ queryKey: sponsorshipKey, queryFn: getSponsorshipStatus });
}
export type KitStatus = { cycle_start: string; found_total: number; minimum: number; invited: boolean; participation_id: string | null; campaign_id: string | null };
export function useKitStatus() {
  return useQuery({ queryKey: ["buky", "kit-status"], queryFn: async () => {
    const { data, error } = await supabase.rpc("buky_kit_status");
    if (error) throw error;
    return data as KitStatus;
  } });
}
type Attempts = { attempts_used: number; attempts_left: number; attempts_max: number };
export function useSponsorshipStart() {
  return useMutation({ mutationFn: async (editionId: string) => { const { data, error } = await supabase.rpc("buky_sponsorship_premium_start", { p_edition_id: editionId }); if (error) throw error; return data as Attempts & { question: string }; } });
}
export function useSponsorshipRecordAttempt() {
  return useMutation({ mutationFn: async (editionId: string) => { const { data, error } = await supabase.rpc("buky_sponsorship_premium_record_attempt", { p_edition_id: editionId }); if (error) throw error; return data as Attempts; } });
}
export function useSponsorshipApply() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (input: { editionId: string; path: string; seconds: number; consent: boolean }) => {
      const { data, error } = await supabase.rpc("buky_sponsorship_apply_with_consent", { p_edition_id: input.editionId, p_video_path: input.path, p_video_seconds: input.seconds, p_consent: input.consent });
      if (error) throw error;
      return data as { id: string; status: ApplicationStatus };
    },
    onSettled: () => qc.invalidateQueries({ queryKey: sponsorshipKey }),
  });
}

export { sponsorshipError } from "./sponsorship3bukLogic";

/** R11: mes calendario en horario de Brasília y días que faltan para terminar (incluye hoy). */
export function brasiliaMonthLeft(now: Date = new Date()): { month: string; daysLeft: number } {
  const parts = new Intl.DateTimeFormat("en-CA", { timeZone: "America/Sao_Paulo", year: "numeric", month: "2-digit", day: "2-digit" }).formatToParts(now);
  const get = (t: string) => Number(parts.find((p) => p.type === t)?.value);
  const y = get("year"), m = get("month"), d = get("day");
  const last = new Date(Date.UTC(y, m, 0)).getUTCDate();
  const month = new Intl.DateTimeFormat("pt-BR", { month: "long", timeZone: "UTC" }).format(new Date(Date.UTC(y, m - 1, 15)));
  return { month, daysLeft: last - d + 1 };
}
export const faltamDias = (n: number) => n <= 1 ? "último dia" : `faltam ${n} dias`;
