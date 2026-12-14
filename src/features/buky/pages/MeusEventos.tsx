import { useState, type FormEvent } from "react";
import { Link } from "react-router-dom";
import { toast } from "sonner";
import { brl } from "@/lib/walletApi";
import { ErrorBox, fmtDate, ScreenHeader, Spinner } from "../components/ui";
import { centsFromBrl, errorCode, eventErrorMessage, eventStatusLabel, fromLocalInput, toLocalInput, useCreatorEventActions, useMyCreatorEvents, type CreatorEvent, type SaveEventInput } from "../events/eventsApi";
import CreatorPayments from "../events/CreatorPayments";

type Form = { title: string; description: string; location: string; city: string; start: string; end: string; notice: string; price: string; people: string; minimum: string };
const blank: Form = { title: "", description: "", location: "", city: "", start: "", end: "", notice: "", price: "", people: "", minimum: "" };
const input = "mt-1 w-full rounded-xl border border-[var(--buky-line)] bg-[#111] p-3 text-sm";
const tones = { muted: "bg-white/10 text-white", green: "bg-green-500/15 text-green-300", yellow: "bg-yellow-500/15 text-yellow-300", red: "bg-red-500/15 text-red-300", blue: "bg-blue-500/15 text-blue-300" };
const button = "rounded-full border border-[var(--buky-line)] px-4 py-2 text-sm font-semibold disabled:opacity-50";
function EventForm({ event, onClose }: { event: CreatorEvent | null; onClose: () => void }) {
  const [form, setForm] = useState<Form>(() => event ? { title: event.title, description: event.description || "", location: event.location || "", city: event.city_code == null ? "" : String(event.city_code), start: toLocalInput(event.starts_at), end: toLocalInput(event.ends_at), notice: toLocalInput(event.notice_closes_at), price: (event.price_cents / 100).toFixed(2).replace(".", ","), people: String(event.people_requested), minimum: String(event.min_participants) } : blank);
  const { save } = useCreatorEventActions();
  const change = (key: keyof Form, value: string) => setForm((prev) => ({ ...prev, [key]: value }));
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    const price = centsFromBrl(form.price), people = Number(form.people), minimum = Number(form.minimum);
    let start = NaN, end = NaN, notice = NaN;
    try { start = Date.parse(fromLocalInput(form.start)); end = Date.parse(fromLocalInput(form.end)); } catch { /* Datas inválidas. */ }
    try { notice = Date.parse(fromLocalInput(form.notice)); } catch { /* Prazo inválido. */ }
    let code = "";
    if (form.title.trim().length < 3 || form.title.trim().length > 120) code = "invalid_title";
    else if (!Number.isFinite(start) || !Number.isFinite(end) || end <= start) code = "invalid_dates";
    else if (!Number.isFinite(notice) || notice > start) code = "invalid_notice";
    else if (price === null || price > 10000000) code = "invalid_price";
    else if (!/^\d+$/.test(form.people) || !Number.isSafeInteger(people) || people < 1 || people > 2147483647) code = "invalid_people";
    else if (!/^\d+$/.test(form.minimum) || !Number.isSafeInteger(minimum) || minimum < 1 || minimum > people) code = "invalid_min";
    if (code) { toast.error(eventErrorMessage(code)); return; }
    if (form.city && (!/^\d+$/.test(form.city) || Number(form.city) > 2147483647)) { toast.error("Informe um código IBGE numérico válido."); return; }
    const payload: SaveEventInput = { event: event?.id ?? null, title: form.title.trim(), description: form.description.trim() || null, location: form.location.trim() || null, cityCode: form.city || null, startsAt: fromLocalInput(form.start), endsAt: fromLocalInput(form.end), noticeClosesAt: fromLocalInput(form.notice), priceCents: price as number, peopleRequested: people, minParticipants: minimum };
    try { await save.mutateAsync(payload); toast.success("Evento salvo como rascunho."); onClose(); } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  const field = (label: string, key: keyof Form, type = "text") => <label className="block text-sm">{label}<input className={input} type={type} value={form[key]} onChange={(e) => change(key, e.target.value)} /></label>;
  return <form onSubmit={(e) => void submit(e)} className="space-y-3 rounded-2xl border border-[var(--buky-line)] p-4">
    <h2 className="font-bold">{event ? "Editar evento" : "Novo evento"}</h2>
    {field("Título", "title")}
    <label className="block text-sm">Descrição<textarea className={input} value={form.description} onChange={(e) => change("description", e.target.value)} /></label>
    {field("Local", "location")}{field("Cidade · código IBGE opcional", "city")}{field("Início", "start", "datetime-local")}{field("Fim", "end", "datetime-local")}{field("Prazo para confirmar", "notice", "datetime-local")}{field("Preço por pessoa em R$", "price")}{field("Pessoas solicitadas", "people", "number")}{field("Mínimo para aceitar", "minimum", "number")}
    <p className="text-xs text-[var(--buky-muted)]">Datas e horários de Brasília.</p>
    <div className="flex gap-2"><button className={button} disabled={save.isPending} type="submit">Salvar</button><button className={button} type="button" onClick={onClose}>Fechar</button></div>
  </form>;
}
export default function MeusEventos() {
  const query = useMyCreatorEvents();
  const actions = useCreatorEventActions();
  const [editing, setEditing] = useState<CreatorEvent | null | undefined>(undefined);
  const busy = actions.submit.isPending || actions.cancel.isPending;
  const act = async (event: CreatorEvent, action: "submit" | "cancel") => {
    if (action === "cancel" && !window.confirm(event.status === "published" ? "Cancelar este evento? Todos os participantes serão reembolsados." : "Cancelar este evento?")) return;
    try { await actions[action].mutateAsync(event.id); toast.success(action === "submit" ? "Evento enviado para aprovação." : "Evento cancelado."); } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  return <div className="pb-8"><ScreenHeader title="Meus eventos" /><main className="space-y-4 px-6 pt-5">
    <Link className="text-sm text-[var(--buky-muted)]" to="/app/eventos">Voltar para eventos</Link>
    {query.isLoading ? <Spinner label="Carregando eventos" /> : query.isError ? <ErrorBox message={eventErrorMessage(errorCode(query.error))} onRetry={() => void query.refetch()} /> : <>
      {editing === undefined ? <button type="button" className={button} onClick={() => setEditing(null)}>Novo evento</button> : <EventForm key={editing?.id ?? "new"} event={editing} onClose={() => setEditing(undefined)} />}
      {!query.data?.length && <p className="text-sm text-[var(--buky-muted)]">Você ainda não criou eventos.</p>}
      {query.data?.map((event) => { const status = eventStatusLabel(event.status); return <article key={event.id} className="space-y-2 rounded-2xl border border-[var(--buky-line)] p-4">
        <h2 className="font-bold">{event.title}</h2><span className={`inline-block rounded-full px-2 py-1 text-xs ${tones[status.tone]}`}>{status.label}</span>
        <p className="text-sm">{fmtDate(event.starts_at, { dateStyle: "short", timeStyle: "short" })} · {brl(event.price_cents)} por pessoa · {event.participants} participantes</p>
        {event.status === "published" && <p className="text-sm text-[var(--buky-muted)]">Prazo para confirmar: {fmtDate(event.notice_closes_at, { dateStyle: "short", timeStyle: "short" })}</p>}
        {event.status === "rejected" && <p className="rounded-xl bg-red-500/15 p-3 text-sm text-red-300">Motivo da rejeição: {event.reject_reason || "Não informado"}</p>}
        <div className="flex flex-wrap gap-2">{(event.status === "draft" || event.status === "rejected") && <button type="button" className={button} onClick={() => setEditing(event)}>Editar</button>}{event.status === "draft" && <button type="button" className={button} disabled={busy} onClick={() => void act(event, "submit")}>Enviar para aprovação</button>}{["draft", "pending", "rejected", "published"].includes(event.status) && <button type="button" className={button} disabled={busy} onClick={() => void act(event, "cancel")}>Cancelar</button>}</div>
      </article>; })}
    </>}
    <CreatorPayments />
  </main></div>;
}
