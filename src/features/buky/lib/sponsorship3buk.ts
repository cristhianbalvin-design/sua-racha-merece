import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/lib/supabase";

export type ApplicationStatus = "submitted" | "evaluating" | "winner" | "rejected";
export type SponsorshipStatus = {
  state: "locked_free" | "locked_history" | "no_edition" | "awaiting_invite" | "invited" | "applied";
  plan: string; history_total: number; min_history: number; video_max_seconds: number; video_max_mb: number;
  edition: { id: string; name: string; starts_on: string; ends_on: string; days_left: number; question: string | null } | null;
  application: { id: string; status: ApplicationStatus; created_at: string } | null;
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
export function useSponsorshipApply() {
  const qc = useQueryClient();
  return useMutation({
    mutationFn: async (input: { editionId: string; path: string; seconds: number; answer: string }) => {
      const { data, error } = await supabase.rpc("buky_sponsorship_premium_apply", { p_edition_id: input.editionId, p_video_path: input.path, p_video_seconds: input.seconds, p_answer: input.answer });
      if (error) throw error;
      return data as { id: string; status: ApplicationStatus };
    },
    onSettled: () => qc.invalidateQueries({ queryKey: sponsorshipKey }),
  });
}

export { videoTypes, validateVideo, validateAnswer, sponsorshipErrors, sponsorshipError, readVideoDuration } from "./sponsorship3bukLogic";
