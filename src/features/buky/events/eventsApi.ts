import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/lib/supabase";

export type EventStatus = "draft" | "pending" | "published" | "rejected" | "closed_ok" | "closed_failed" | "cancelled";
export type CreatorKind = "photographer" | "leader";
export type EventFields = { id: string; title: string; description: string | null; location: string | null; city_code: number | string | null; starts_at: string; ends_at: string; notice_closes_at: string; price_cents: number; people_requested: number; min_participants: number; participants: number; lat?: number | null; lon?: number | null };
export type PublishedEvent = EventFields & { creator_name: string; creator_kind: CreatorKind; spots_left: number; i_joined: boolean };
export type CreatorEvent = EventFields & { status: EventStatus; reject_reason: string | null; creator_share_bps: number | null; created_at: string; updated_at: string; house_spots?: number; started_at?: string | null; finished_at?: string | null };
export type AdminEvent = CreatorEvent & { creator_id: string; creator_name: string; creator_kind: CreatorKind; approved_by: string | null; approved_at: string | null; closed_at: string | null; close_is_test: boolean | null; house_cents?: number };
export type CreatorRequest = { id: string; status: "pending" | "approved" | "rejected"; kind: CreatorKind; display_name: string; reject_reason: string | null; created_at: string };
export type AdminCreatorRequest = CreatorRequest & { user_id: string; email: string | null; message: string | null; reviewed_at: string | null };
export type EventCreator = { user_id: string; kind: CreatorKind; display_name: string; active: boolean; pix_key: string | null; email: string | null; name: string | null };
export type SaveEventInput = { event: string | null; title: string; description: string | null; location: string | null; cityCode: string | null; startsAt: string; endsAt: string; noticeClosesAt: string; priceCents: number; peopleRequested: number; minParticipants: number };
export type UpdatePublishedEventInput = { event: string; description: string | null; location: string | null; startsAt: string; endsAt: string; noticeClosesAt: string; peopleRequested: number };
export type EventParticipant = { name: string; avatar_url: string | null; status: "reserved" | "charged"; initials?: string | null; alias?: string | null; city?: string | null; uf?: string | null };
/** SQL 73: ajustes que el admin edita (Patrocínio, cortesía y plazas de 3BUK). */
export type ProgramSettings = { sponsor_editions_per_year: number; free_photos_freemium: number; free_photos_premium: number; house_enabled: boolean; house_monthly_cap_cents: number; house_month_spent_cents: number; house_month_spots: number };
export type SetCreatorInput = { user: string; kind: CreatorKind; displayName: string; pixKey: string | null; active: boolean };
export type ParticipationStatus = "reserved" | "charged" | "refunded" | "cancelled";
export type EventParticipation = { id: string; title: string; starts_at: string; notice_closes_at: string; price_cents: number; status: ParticipationStatus; event_status: EventStatus; location: string | null };
export type ParticipationResult = { event_id: string; status: "reserved" | "cancelled"; balance_cents: number };
export type CloseEventResult = { event_id: string; result: "closed_ok" | "closed_failed"; participants: number; gross_cents: number; refunded: number } | { event_id: string; already_closed: true };
type EventResult = { id: string; status: EventStatus };
async function rpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw error;
  return data as T;
}
const key = ["buky", "events"] as const;
export function useEventsPublished(cityCode?: string | null) {
  return useQuery({ queryKey: [...key, "published", cityCode ?? null], queryFn: () => rpc<PublishedEvent[]>("buky_list_published_events", { p_city_code: cityCode || null }) });
}
export function useMyCreatorEvents() {
  return useQuery({ queryKey: [...key, "mine"], queryFn: () => rpc<CreatorEvent[]>("buky_my_creator_events", {}), retry: false });
}
/** Inscritos de un evento propio. Se vuelve a pedir siempre al abrir la pantalla o al volver a la app. */
export function useEventParticipants(event: string) {
  return useQuery({ queryKey: [...key, "participants", event], queryFn: () => rpc<EventParticipant[]>("buky_creator_event_participants", { p_event: event }), retry: false, staleTime: 0, refetchOnMount: "always", refetchOnWindowFocus: "always" });
}
export function useMyCreatorRequest() {
  return useQuery({ queryKey: [...key, "creator-request"], queryFn: () => rpc<CreatorRequest | null>("buky_my_creator_request", {}), retry: false });
}
export function useRequestCreator() {
  const qc = useQueryClient();
  return useMutation({ mutationFn: (v: { kind: CreatorKind; displayName: string; message: string | null }) => rpc<{ id: string; status: CreatorRequest["status"] }>("buky_request_event_creator", { p_kind: v.kind, p_display_name: v.displayName, p_message: v.message }), onSuccess: () => { void qc.invalidateQueries({ queryKey: key }); } });
}
export function useAdminCreatorRequests(status: CreatorRequest["status"] | "") {
  return useQuery({ queryKey: [...key, "creator-requests", status], queryFn: () => rpc<AdminCreatorRequest[]>("buky_admin_list_creator_requests", { p_status: status }) });
}
export function useReviewCreatorRequest() {
  const qc = useQueryClient();
  return useMutation({ mutationFn: (v: { id: string; approve: boolean; reason: string | null }) => rpc<{ id: string; status: CreatorRequest["status"] }>("buky_admin_review_creator_request", { p_id: v.id, p_approve: v.approve, p_reason: v.reason }), onSuccess: () => { void qc.invalidateQueries({ queryKey: key }); } });
}
export function useCreatorEventActions() {
  const qc = useQueryClient();
  const refresh = () => { void qc.invalidateQueries({ queryKey: key }); };
  const save = useMutation({ mutationFn: (v: SaveEventInput) => rpc<EventResult>("buky_creator_save_event", { p_event: v.event, p_title: v.title, p_description: v.description, p_location: v.location, p_city_code: v.cityCode, p_starts_at: v.startsAt, p_ends_at: v.endsAt, p_notice_closes_at: v.noticeClosesAt, p_price_cents: v.priceCents, p_people_requested: v.peopleRequested, p_min_participants: v.minParticipants }), onSuccess: refresh });
  const submit = useMutation({ mutationFn: (event: string) => rpc<EventResult>("buky_creator_submit_event", { p_event: event }), onSuccess: refresh });
  const cancel = useMutation({ mutationFn: (event: string) => rpc<EventResult>("buky_creator_cancel_event", { p_event: event }), onSuccess: () => { refresh(); void qc.invalidateQueries({ queryKey: ["wallet"] }); } });
  const update = useMutation({ mutationFn: (v: UpdatePublishedEventInput) => rpc<EventResult & { notified: number }>("buky_creator_update_published_event", { p_event: v.event, p_description: v.description, p_location: v.location, p_starts_at: v.startsAt, p_ends_at: v.endsAt, p_notice_closes_at: v.noticeClosesAt, p_people_requested: v.peopleRequested }), onSuccess: refresh });
  // SQL 73 (R07): punto en el mapa; (R04): evento iniciado / finalizado.
  const setPoint = useMutation({ mutationFn: (v: { event: string; lat: number | null; lon: number | null }) => rpc<{ id: string }>("buky_creator_set_event_point", { p_event: v.event, p_lat: v.lat, p_lon: v.lon }), onSuccess: refresh });
  const mark = useMutation({ mutationFn: (v: { event: string; stage: "started" | "finished" }) => rpc<{ id: string; stage: string; notified: number }>("buky_creator_mark_event", { p_event: v.event, p_stage: v.stage }), onSuccess: refresh });
  return { save, submit, cancel, update, setPoint, mark };
}
export function useMyParticipations() {
  return useQuery({ queryKey: [...key, "participations"], queryFn: () => rpc<EventParticipation[]>("buky_event_my_participation", {}) });
}
function useParticipationMutation(name: "buky_event_join" | "buky_event_cancel_participation") {
  const qc = useQueryClient();
  return useMutation({ mutationFn: (event: string) => rpc<ParticipationResult>(name, { p_event: event }), onSuccess: () => { void qc.invalidateQueries({ queryKey: key }); void qc.invalidateQueries({ queryKey: ["wallet"] }); } });
}
export function useJoinEvent() { return useParticipationMutation("buky_event_join"); }
export function useCancelParticipation() { return useParticipationMutation("buky_event_cancel_participation"); }
export function useAdminCloseEventNow() {
  const qc = useQueryClient();
  return useMutation({ mutationFn: (event: string) => rpc<CloseEventResult>("buky_admin_close_event_now", { p_event: event }), onSuccess: () => { void qc.invalidateQueries({ queryKey: key }); void qc.invalidateQueries({ queryKey: ["wallet"] }); } });
}
export function useAdminEvents(status: EventStatus | null) {
  return useQuery({ queryKey: [...key, "admin", status], queryFn: () => rpc<AdminEvent[]>("buky_admin_list_events", { p_status: status }) });
}
export function useAdminEventActions() {
  const qc = useQueryClient();
  const review = useMutation({ mutationFn: (v: { event: string; approve: boolean; reason: string | null }) => rpc<EventResult>("buky_admin_review_event", { p_event: v.event, p_approve: v.approve, p_reason: v.reason }), onSuccess: () => { void qc.invalidateQueries({ queryKey: key }); } });
  // SQL 73 (R05): 3BUK compra participaciones para que el evento llegue al mínimo.
  const houseBuy = useMutation({ mutationFn: (v: { event: string; spots: number }) => rpc<{ house_spots: number; amount_cents: number; month_spent_cents: number; month_cap_cents: number }>("buky_admin_house_buy_spots", { p_event: v.event, p_spots: v.spots }), onSuccess: () => { void qc.invalidateQueries({ queryKey: key }); void qc.invalidateQueries({ queryKey: ["buky", "program-settings"] }); } });
  return { review, houseBuy };
}
export function useProgramSettings() {
  return useQuery({ queryKey: ["buky", "program-settings"], queryFn: () => rpc<ProgramSettings>("buky_admin_get_program_settings", {}) });
}
export function useSaveProgramSettings() {
  const qc = useQueryClient();
  return useMutation({ mutationFn: (v: Pick<ProgramSettings, "sponsor_editions_per_year" | "free_photos_freemium" | "free_photos_premium" | "house_enabled" | "house_monthly_cap_cents">) => rpc<ProgramSettings>("buky_admin_set_program_settings", { p_sponsor_editions: v.sponsor_editions_per_year, p_free_freemium: v.free_photos_freemium, p_free_premium: v.free_photos_premium, p_house_enabled: v.house_enabled, p_house_cap_cents: v.house_monthly_cap_cents }), onSuccess: (data) => { qc.setQueryData(["buky", "program-settings"], data); } });
}
/** R04: el organizador marca el inicio desde 2 h antes y hasta 12 h después del término (igual que el servidor). */
export function canMarkEvent(event: Pick<CreatorEvent, "status" | "starts_at" | "ends_at">, now = Date.now()): boolean {
  if (event.status !== "published" && event.status !== "closed_ok") return false;
  return now >= Date.parse(event.starts_at) - 2 * 3600000 && now <= Date.parse(event.ends_at) + 12 * 3600000;
}
/** R07: enlace para abrir el punto del evento en Google Maps. */
export function googleMapsUrl(lat: number, lon: number): string {
  return `https://www.google.com/maps/search/?api=1&query=${lat.toFixed(6)},${lon.toFixed(6)}`;
}
/** R06: texto y enlace para compartir el evento por WhatsApp. */
export function whatsappShareUrl(event: Pick<EventFields, "id" | "title" | "starts_at">, when: string): string {
  const link = `https://www.3buk.com/app/eventos/${event.id}`;
  return `https://wa.me/?text=${encodeURIComponent(`Bora? ${event.title} · ${when}. Inscreva-se no 3buk: ${link}`)}`;
}
export function useEventCreators() {
  return useQuery({ queryKey: [...key, "creators"], queryFn: () => rpc<EventCreator[]>("buky_admin_list_event_creators", {}) });
}
export function useSetEventCreator() {
  const qc = useQueryClient();
  return useMutation({ mutationFn: (v: SetCreatorInput) => rpc<{ user_id: string; kind: CreatorKind; active: boolean; created: boolean }>("buky_admin_set_event_creator", { p_user: v.user, p_kind: v.kind, p_display_name: v.displayName, p_pix_key: v.pixKey, p_active: v.active }), onSuccess: () => { void qc.invalidateQueries({ queryKey: key }); } });
}
const errors: Record<string, string> = {
  request_pending: "Você já tem uma solicitação em análise.",
  already_creator: "Você já está habilitado como organizador.",
  invalid_kind: "Escolha o tipo de organizador.",
  invalid_name: "Informe um nome público entre 2 e 80 caracteres.",
  invalid_message: "A mensagem pode ter no máximo 500 caracteres.",
  already_reviewed: "Esta solicitação já foi analisada.",
  invalid_approval: "Ação inválida.",
  event_not_open: "As inscrições para este evento não estão abertas.",
  event_full: "Não há mais vagas.",
  already_joined: "Você já está inscrito.",
  own_event: "Você não pode se inscrever no seu próprio evento.",
  insufficient_balance: "Saldo insuficiente. Recarregue seu saldo para se inscrever.",
  not_joined: "Você não está inscrito neste evento.",
  event_closed: "O prazo para cancelar já encerrou.",
  people_below_joined: "As vagas não podem ser menos que as pessoas já inscritas.",
  people_below_min: "As vagas não podem ser menos que o mínimo para o evento acontecer.",
  not_creator: "Você ainda não foi habilitado como organizador. Fale com a equipe 3buk.", not_found: "Evento não encontrado.", event_locked: "Este evento não pode mais ser editado.", invalid_title: "O título deve ter entre 3 e 120 caracteres.", invalid_dates: "O fim deve ser posterior ao início.", invalid_notice: "As inscrições devem fechar pelo menos 1 hora antes do início.", missing_dates: "Escolha a data e a hora de início.", notice_too_soon: "As inscrições precisam ficar abertas por pelo menos 2 horas a partir de agora.", approve_too_late: "Faltam menos de 1 hora para o fechamento das inscrições. Peça ao organizador uma nova data.", invalid_duration: "Informe uma duração entre 30 minutos e 72 horas.", invalid_lead: "Informe com quantas horas de antecedência as inscrições fecham (1 a 336).", invalid_price: "Informe um preço entre R$ 0,00 e R$ 100.000,00.", invalid_people: "Informe pelo menos uma pessoa.", invalid_min: "O mínimo deve estar entre 1 e o total de pessoas solicitadas.", invalid_status: "Estado inválido.", event_in_past: "A data do evento já passou. Escolha uma data futura.", reason_required: "Informe o motivo da rejeição.", forbidden: "Você não tem permissão para realizar esta ação.", invalid_point: "Ponto do mapa inválido.", invalid_stage: "Ação inválida.", event_not_active: "Este evento não está ativo.", not_event_time: "Só é possível avisar no dia do evento (a partir de 2 horas antes do início).", already_started: "Você já avisou que o evento começou.", already_finished: "Você já avisou que o evento terminou.", house_disabled: "A compra de participações pela 3BUK está desligada.", invalid_spots: "Informe quantas participações comprar.", min_already_reached: "O evento já atingiu o mínimo.", too_many_spots: "São mais participações do que faltam para o mínimo.", house_cap_reached: "O limite mensal de gasto da 3BUK com participações foi atingido.", invalid_editions: "Informe de 1 a 12 edições por ano.", invalid_free_photos: "Informe de 0 a 20 fotos de cortesia.", invalid_house: "Revise o limite mensal.",
};
export function eventErrorMessage(code: string): string { return errors[code] ?? "Não foi possível concluir a ação. Tente novamente."; }
export function errorCode(error: unknown): string { return typeof error === "object" && error !== null && "message" in error && typeof error.message === "string" ? error.message : ""; }
export function centsFromBrl(text: string): number | null {
  const value = text.trim().replace(/^R\$\s*/, "");
  if (!/^(?:\d+|\d{1,3}(?:\.\d{3})+)(?:,\d{1,2})?$/.test(value)) return null;
  const [whole, fraction = ""] = value.replace(/\./g, "").split(",");
  const cents = Number(whole) * 100 + Number(fraction.padEnd(2, "0"));
  return Number.isSafeInteger(cents) ? cents : null;
}
export function eventStatusLabel(status: EventStatus): { label: string; tone: "muted" | "green" | "yellow" | "red" | "blue" } {
  const labels: Record<EventStatus, { label: string; tone: "muted" | "green" | "yellow" | "red" | "blue" }> = {
    draft: { label: "Rascunho", tone: "muted" }, pending: { label: "Pendente", tone: "yellow" }, published: { label: "Publicado", tone: "green" }, rejected: { label: "Rejeitado", tone: "red" }, closed_ok: { label: "Encerrado com sucesso", tone: "blue" }, closed_failed: { label: "Encerrado sem sucesso", tone: "red" }, cancelled: { label: "Cancelado", tone: "muted" },
  };
  return labels[status];
}
export function toLocalInput(iso: string): string {
  return new Intl.DateTimeFormat("sv-SE", { timeZone: "America/Sao_Paulo", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23" }).format(new Date(iso)).replace(" ", "T");
}
export function fromLocalInput(value: string): string {
  if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}$/.test(value)) throw new RangeError("Data inválida");
  const target = Date.parse(`${value}:00Z`);
  if (!Number.isFinite(target)) throw new RangeError("Data inválida");
  let instant = target;
  for (let i = 0; i < 4; i += 1) {
    const local = toLocalInput(new Date(instant).toISOString());
    const diff = target - Date.parse(`${local}:00Z`);
    if (diff === 0) return new Date(instant).toISOString();
    instant += diff;
  }
  throw new RangeError("Data inválida no horário de Brasília");
}

/** Reglas de fechas (las mismas del servidor, SQL 64). */
export const NOTICE_MIN_LEAD_HOURS = 2;
export const NOTICE_MIN_GAP_HOURS = 1;
const HOUR = 3600000;
export type EventTimesInput = { date: string; time: string; durationMinutes: number; noticeHoursBefore: number };
export type EventTimes = { startsAt: string; endsAt: string; noticeClosesAt: string };
/** Calcula inicio, fin y cierre de inscripciones en horario de Brasília. Devuelve un código de error o las fechas. */
export function computeEventTimes(input: EventTimesInput, now = Date.now()): EventTimes | { error: string } {
  if (!input.date || !input.time) return { error: "missing_dates" };
  if (!/^\d{4}-\d{2}-\d{2}$/.test(input.date) || !/^\d{2}:\d{2}$/.test(input.time)) return { error: "invalid_dates" };
  let startsAt: string;
  try { startsAt = fromLocalInput(`${input.date}T${input.time}`); } catch { return { error: "invalid_dates" }; }
  if (!Number.isFinite(input.durationMinutes) || input.durationMinutes < 30 || input.durationMinutes > 72 * 60) return { error: "invalid_duration" };
  if (!Number.isFinite(input.noticeHoursBefore) || input.noticeHoursBefore < NOTICE_MIN_GAP_HOURS || input.noticeHoursBefore > 336) return { error: "invalid_lead" };
  const start = Date.parse(startsAt);
  if (start <= now) return { error: "event_in_past" };
  const notice = start - Math.round(input.noticeHoursBefore * HOUR);
  if (notice < now + NOTICE_MIN_LEAD_HOURS * HOUR) return { error: "notice_too_soon" };
  return { startsAt, endsAt: new Date(start + Math.round(input.durationMinutes) * 60000).toISOString(), noticeClosesAt: new Date(notice).toISOString() };
}
/** Problema de fechas de un evento ya guardado (para avisar antes de enviarlo). */
export function eventTimesProblem(event: Pick<EventFields, "starts_at" | "notice_closes_at">, now = Date.now()): string | null {
  const start = Date.parse(event.starts_at), notice = Date.parse(event.notice_closes_at);
  if (start <= now) return "event_in_past";
  if (notice > start - NOTICE_MIN_GAP_HOURS * HOUR) return "invalid_notice";
  if (notice < now + NOTICE_MIN_LEAD_HOURS * HOUR) return "notice_too_soon";
  return null;
}
/** Un evento publicado se edita y se cancela mientras las inscripciones sigan abiertas. */
export function isLiveEvent(event: Pick<CreatorEvent, "status" | "notice_closes_at">, now = Date.now()): boolean {
  return event.status === "published" && Date.parse(event.notice_closes_at) > now;
}
/** Zona horaria del teléfono cuando no es la de Brasília (para mostrar la hora local). */
export function localZoneIfDifferent(): string | null {
  try { const zone = Intl.DateTimeFormat().resolvedOptions().timeZone; return zone && zone !== "America/Sao_Paulo" ? zone : null; } catch { return null; }
}
