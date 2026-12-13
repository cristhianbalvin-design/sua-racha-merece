import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/lib/supabase";
import { sponsorshipKey, type ApplicationStatus } from "../lib/sponsorship3buk";

export type Edition = { id: string; name: string; starts_on: string; ends_on: string; status: "open" | "closed"; created_at: string; invites: number; applications: number };
export type Question = { id: string; question: string; active: boolean; created_at: string; assigned: number };
export type Candidate = { pos: number; user_id: string; name: string; nickname: string | null; email: string | null; phone: string | null; city_code: string | null; history_total: number; invited: boolean; applied: boolean };
export type Application = { id: string; status: ApplicationStatus; admin_note: string | null; created_at: string; video_path: string; video_seconds: number; question: string; user_id: string; name: string; nickname: string | null; email: string | null; phone: string | null; history_total: number; received_at: string | null };
const key = ["admin-buky", "sponsorship-3buk"] as const;
async function rpc<T>(name: string, args?: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw error;
  return data as T;
}
export function useEditions() { return useQuery({ queryKey: [...key, "editions"], queryFn: () => rpc<Edition[]>("admin_buky_sponsorship_editions") }); }
export function useQuestions() { return useQuery({ queryKey: [...key, "questions"], queryFn: () => rpc<Question[]>("admin_buky_sponsorship_questions") }); }
export function useCandidates(id: string | null, offset: number) { return useQuery({ queryKey: [...key, "candidates", id, offset], queryFn: () => rpc<Candidate[]>("admin_buky_sponsorship_candidates", { p_edition_id: id, p_limit: 50, p_offset: offset }), enabled: !!id }); }
export function useApplications(id: string | null) { return useQuery({ queryKey: [...key, "applications", id], queryFn: () => rpc<Application[]>("admin_buky_sponsorship_applications", { p_edition_id: id }), enabled: !!id }); }
export function useSponsorshipAdminMutations() {
  const qc = useQueryClient();
  const refresh = () => { void qc.invalidateQueries({ queryKey: key }); void qc.invalidateQueries({ queryKey: sponsorshipKey }); };
  const save = useMutation({ mutationFn: (e: Pick<Edition, "name" | "starts_on" | "ends_on" | "status"> & { id?: string }) => rpc<string>("admin_buky_sponsorship_edition_save", { p_id: e.id ?? null, p_name: e.name, p_starts_on: e.starts_on, p_ends_on: e.ends_on, p_status: e.status }), onSuccess: refresh });
  const saveQuestion = useMutation({ mutationFn: (q: { id?: string; question: string; active: boolean }) => rpc<string>("admin_buky_sponsorship_question_save", { p_id: q.id ?? null, p_question: q.question, p_active: q.active }), onSuccess: refresh });
  const deleteQuestion = useMutation({ mutationFn: (id: string) => rpc<boolean>("admin_buky_sponsorship_question_delete", { p_id: id }), onSuccess: refresh });
  const invite = useMutation({ mutationFn: (input: { editionId: string; userId: string; invited: boolean }) => rpc<boolean>("admin_buky_sponsorship_invite", { p_edition_id: input.editionId, p_user_id: input.userId, p_invited: input.invited }), onSuccess: refresh });
  const setStatus = useMutation({ mutationFn: (input: { id: string; status: ApplicationStatus; note: string }) => rpc<{ id: string; status: ApplicationStatus }>("admin_buky_sponsorship_set_status", { p_application_id: input.id, p_status: input.status, p_note: input.note }), onSuccess: refresh });
  const setReceived = useMutation({ mutationFn: (input: { id: string; received: boolean }) => rpc<boolean>("admin_buky_sponsorship_set_received", { p_application_id: input.id, p_received: input.received }), onSuccess: refresh });
  return { save, invite, setStatus, setReceived, saveQuestion, deleteQuestion };
}
export async function signedVideo(path: string): Promise<string> {
  const { data, error } = await supabase.storage.from("buky-sponsor-videos").createSignedUrl(path, 3600);
  if (error) throw error;
  return data.signedUrl;
}
