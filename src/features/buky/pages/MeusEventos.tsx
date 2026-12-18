import { useEffect, useMemo, useState, type ReactNode } from "react";
import { Link, useSearchParams } from "react-router-dom";
import { CalendarDays, ChevronLeft, ChevronRight, Flag, Play, Plus, Share2, Wallet, X } from "lucide-react";
import { toast } from "sonner";
import { brl } from "@/lib/walletApi";
import { ErrorBox, Spinner } from "../components/ui";
import CityPicker from "../components/CityPicker";
import type { City } from "../lib/api";
import { useAllCities } from "../lib/hooks";
import { canMarkEvent, whatsappShareUrl, centsFromBrl, computeEventTimes, errorCode, eventErrorMessage, eventTimesProblem, isLiveEvent, localZoneIfDifferent, toLocalInput, useCreatorEventActions, useMyCreatorEvents, type CreatorEvent, type EventStatus, type EventTimes, type SaveEventInput } from "../events/eventsApi";
import { Chip, DateBlock, dateParts, type ChipTone } from "../events/eventUi";
import CreatorPayments from "../events/CreatorPayments";
import CancelEventSheet from "../events/CancelEventSheet";
import EventParticipants from "../events/EventParticipants";
import EventPointPicker, { type EventPoint } from "../events/EventPointPicker";

const DURATIONS = [60, 120, 180];
const LEADS = [12, 24, 48];
const statusChip: Record<EventStatus, { label: string; tone: ChipTone }> = {
  draft: { label: "Rascunho", tone: "muted" }, pending: { label: "Em análise", tone: "blue" }, published: { label: "Publicado", tone: "soft" }, rejected: { label: "Rejeitado", tone: "red" },
  closed_ok: { label: "Realizado", tone: "soft" }, closed_failed: { label: "Sem mínimo", tone: "muted" }, cancelled: { label: "Cancelado", tone: "muted" },
};
type Form = { title: string; description: string; location: string; date: string; time: string; duration: string; customHours: string; lead: string; customLead: string; price: string; people: string; minimum: string };
const num = (text: string) => Number(text.trim().replace(",", "."));
const fmtHours = (h: number) => String(Math.round(h * 100) / 100).replace(".", ",");

function initialForm(event: CreatorEvent | null): Form {
  if (!event) return { title: "", description: "", location: "", date: "", time: "", duration: "120", customHours: "", lead: "24", customLead: "", price: "", people: "", minimum: "1" };
  const local = toLocalInput(event.starts_at);
  const minutes = Math.round((Date.parse(event.ends_at) - Date.parse(event.starts_at)) / 60000);
  const hours = (Date.parse(event.starts_at) - Date.parse(event.notice_closes_at)) / 3600000;
  return {
    title: event.title, description: event.description || "", location: event.location || "", date: local.slice(0, 10), time: local.slice(11, 16),
    duration: DURATIONS.includes(minutes) ? String(minutes) : "custom", customHours: DURATIONS.includes(minutes) ? "" : fmtHours(minutes / 60),
    lead: LEADS.includes(hours) ? String(hours) : "custom", customLead: LEADS.includes(hours) ? "" : fmtHours(hours),
    price: (event.price_cents / 100).toFixed(2).replace(".", ","), people: String(event.people_requested), minimum: String(event.min_participants),
  };
}

function Choice({ options, value, onChange, label }: { options: { value: string; label: string }[]; value: string; onChange: (v: string) => void; label: string }) {
  return <div role="radiogroup" aria-label={label} className="flex gap-2">{options.map((o) => (
    <button key={o.value} type="button" role="radio" aria-checked={o.value === value} onClick={() => onChange(o.value)}
      className={`h-11 flex-1 rounded-full border text-sm ${o.value === value ? "border-[var(--buky-neon)] bg-[var(--buky-neon)] font-bold text-black" : "border-[var(--buky-line)] bg-[var(--buky-surface)] font-semibold"}`}>{o.label}</button>
  ))}</div>;
}
const input = "mt-1.5 block h-[52px] w-full rounded-[14px] border border-[var(--buky-line)] bg-[var(--buky-surface)] px-3.5 text-[15px] text-white disabled:opacity-50";
function Field({ label, children, hint }: { label: string; children: ReactNode; hint?: string }) {
  return <label className="block text-[13px] font-semibold text-[var(--buky-muted)]">{label}{children}{hint && <span className="mt-1 block text-xs font-normal text-[var(--buky-faint)]">{hint}</span>}</label>;
}

function EventForm({ event, onClose }: { event: CreatorEvent | null; onClose: () => void }) {
  const [original] = useState<Form>(() => initialForm(event));
  const [form, setForm] = useState<Form>(original);
  const [live] = useState(event?.status === "published" ? event : null);
  const [step, setStep] = useState(1);
  const [city, setCity] = useState<City | null>(null);
  const cities = useAllCities(!!event?.city_code);
  const { save, submit, update, setPoint } = useCreatorEventActions();
  // R07: punto en el mapa; se guarda aparte, después del evento.
  const [originalPoint] = useState<EventPoint>(() => event?.lat != null && event?.lon != null ? { lat: event.lat, lon: event.lon } : null);
  const [point, setPointValue] = useState<EventPoint>(originalPoint);
  const savePoint = async (id: string) => {
    if (point?.lat === originalPoint?.lat && point?.lon === originalPoint?.lon) return;
    try { await setPoint.mutateAsync({ event: id, lat: point?.lat ?? null, lon: point?.lon ?? null }); }
    catch (error) { toast.error(`O evento foi salvo, mas o ponto do mapa não. ${eventErrorMessage(errorCode(error))}`); }
  };
  useEffect(() => {
    if (!city && event?.city_code && cities.data) setCity(cities.data.find((c) => String(c.code) === String(event.city_code)) ?? null);
  }, [cities.data, event?.city_code]); // eslint-disable-line react-hooks/exhaustive-deps
  const change = (key: keyof Form) => (value: string) => setForm((prev) => ({ ...prev, [key]: value }));
  const minutes = form.duration === "custom" ? num(form.customHours) * 60 : Number(form.duration);
  const lead = form.lead === "custom" ? num(form.customLead) : Number(form.lead);
  // Publicado y con las fechas sin tocar: se conservan exactas (corregir un texto no exige las 2 horas).
  const sameTimes = !!live && (["date", "time", "duration", "customHours", "lead", "customLead"] as const).every((k) => form[k] === original[k]);
  const times = useMemo<EventTimes | { error: string }>(() => sameTimes && live
    ? { startsAt: live.starts_at, endsAt: live.ends_at, noticeClosesAt: live.notice_closes_at }
    : computeEventTimes({ date: form.date, time: form.time, durationMinutes: minutes, noticeHoursBefore: lead }), [sameTimes, live, form.date, form.time, minutes, lead]);
  const zone = localZoneIfDifferent();
  const today = toLocalInput(new Date().toISOString()).slice(0, 10);

  const stepError = (n: number): string | null => {
    if (n === 1) { const t = form.title.trim(); return t.length < 3 || t.length > 120 ? "invalid_title" : null; }
    if (n === 2) return "error" in times ? times.error : null;
    const price = centsFromBrl(form.price || "0"), people = Number(form.people), minimum = Number(form.minimum);
    if (price === null || price > 10000000) return "invalid_price";
    if (!/^\d+$/.test(form.people) || people < 1 || people > 100000) return "invalid_people";
    if (live && people < (event?.participants ?? 0)) return "people_below_joined";
    if (live && people < live.min_participants) return "people_below_min";
    if (!/^\d+$/.test(form.minimum) || minimum < 1 || minimum > people) return "invalid_min";
    return null;
  };
  const next = () => { const e = stepError(step); if (e) { toast.error(eventErrorMessage(e)); return; } setStep(step + 1); };
  const finish = async (send: boolean) => {
    for (const n of [1, 2, 3]) { const e = stepError(n); if (e) { setStep(n); toast.error(eventErrorMessage(e)); return; } }
    const t = times as EventTimes;
    if (live) {
      try {
        const { notified } = await update.mutateAsync({ event: live.id, description: form.description.trim() || null, location: form.location.trim() || null, startsAt: t.startsAt, endsAt: t.endsAt, noticeClosesAt: t.noticeClosesAt, peopleRequested: Number(form.people) });
        await savePoint(live.id);
        toast.success(notified === 0 ? "Alterações salvas." : notified === 1 ? "Alterações salvas. 1 inscrito foi avisado." : `Alterações salvas. ${notified} inscritos foram avisados.`);
        onClose();
      } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
      return;
    }
    const payload: SaveEventInput = { event: event?.id ?? null, title: form.title.trim(), description: form.description.trim() || null, location: form.location.trim() || null, cityCode: city ? String(city.code) : null, startsAt: t.startsAt, endsAt: t.endsAt, noticeClosesAt: t.noticeClosesAt, priceCents: centsFromBrl(form.price || "0") as number, peopleRequested: Number(form.people), minParticipants: Number(form.minimum) };
    try {
      const saved = await save.mutateAsync(payload);
      await savePoint(saved.id);
      if (send) { await submit.mutateAsync(saved.id); toast.success("Evento enviado para aprovação."); } else toast.success("Rascunho salvo.");
      onClose();
    } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  const busy = save.isPending || submit.isPending || update.isPending || setPoint.isPending;
  const s = "error" in times ? null : { start: dateParts(times.startsAt), end: dateParts(times.endsAt), notice: dateParts(times.noticeClosesAt) };
  const localStart = !("error" in times) && zone ? new Intl.DateTimeFormat("pt-BR", { timeZone: zone, hour: "2-digit", minute: "2-digit", hourCycle: "h23" }).format(new Date(times.startsAt)) : null;

  return <main className="px-5 pb-10 pt-[calc(env(safe-area-inset-top,0px)+20px)]">
    <div className="flex items-center justify-between">
      <button type="button" aria-label="Fechar" onClick={onClose} className="-ml-2.5 flex h-11 w-11 items-center justify-center"><X size={20} /></button>
      <span className="text-[13px] text-[var(--buky-muted)]">Passo {step} de 3</span>
    </div>
    <div aria-hidden="true" className="mt-1.5 grid grid-cols-3 gap-1.5">{[1, 2, 3].map((n) => <div key={n} className={`h-1 rounded-full ${n <= step ? "bg-[var(--buky-neon)]" : "bg-[var(--buky-line)]"}`} />)}</div>

    {step === 1 && <section className="mt-6 space-y-4">
      <h1 className="font-buky text-[38px]">{event ? "Editar evento" : "Novo evento"}</h1>
      {live && <p className="rounded-xl bg-[var(--buky-surface)] p-3 text-[13px] text-[var(--buky-muted)]">O evento continua publicado. Nome, cidade, preço e mínimo não mudam depois da aprovação. Quem já se inscreveu é avisado se você mudar a data, o local ou a descrição.</p>}
      <Field label="Nome do evento"><input className={input} disabled={!!live} value={form.title} onChange={(e) => change("title")(e.target.value)} maxLength={120} placeholder="Ex.: Treino coletivo na orla" /></Field>
      <Field label="Descrição (opcional)"><textarea className={`${input} h-24 py-3`} value={form.description} onChange={(e) => change("description")(e.target.value)} /></Field>
      <Field label="Local"><input className={input} value={form.location} onChange={(e) => change("location")(e.target.value)} placeholder="Ex.: Praia de Icaraí, posto 5" /></Field>
      {live ? city && <Field label="Cidade"><input className={input} disabled value={city.name} readOnly /></Field>
        : <div><CityPicker value={city} onChange={setCity} /><p className="mt-1 text-xs text-[var(--buky-faint)]">Opcional. Ajuda quem está perto a encontrar o evento.</p></div>}
      <EventPointPicker value={point} onChange={setPointValue} fallback={city ? { lat: city.lat, lon: city.lon } : null} />
    </section>}

    {step === 2 && <section className="mt-6 space-y-4">
      <h1 className="font-buky text-[38px]">Quando é?</h1>
      <Field label="Data"><input className={input} type="date" min={today} value={form.date} onChange={(e) => change("date")(e.target.value)} /></Field>
      <Field label="Hora de início" hint="Horário de Brasília"><input className={input} type="time" value={form.time} onChange={(e) => change("time")(e.target.value)} /></Field>
      <div><p className="mb-2 text-[13px] font-semibold text-[var(--buky-muted)]">Duração</p>
        <Choice label="Duração" value={form.duration} onChange={change("duration")} options={[{ value: "60", label: "1 h" }, { value: "120", label: "2 h" }, { value: "180", label: "3 h" }, { value: "custom", label: "Outra" }]} />
        {form.duration === "custom" && <Field label="Duração em horas"><input className={input} inputMode="decimal" value={form.customHours} onChange={(e) => change("customHours")(e.target.value)} placeholder="Ex.: 4 ou 1,5" /></Field>}
      </div>
      <div><p className="mb-2 text-[13px] font-semibold text-[var(--buky-muted)]">Inscrições fecham</p>
        <Choice label="Inscrições fecham" value={form.lead} onChange={change("lead")} options={[{ value: "12", label: "12 h antes" }, { value: "24", label: "1 dia antes" }, { value: "48", label: "2 dias" }, { value: "custom", label: "Outro" }]} />
        {form.lead === "custom" && <Field label="Horas antes do início"><input className={input} inputMode="decimal" value={form.customLead} onChange={(e) => change("customLead")(e.target.value)} placeholder="Ex.: 6" /></Field>}
      </div>
      {s ? <div className="rounded-2xl border border-[var(--buky-neon)]/35 bg-[var(--buky-neon)]/[0.08] p-3.5">
        <p className="buky-label !text-[11px] text-[var(--buky-neon)]">Resumo · horário de Brasília</p>
        <p className="mt-2 text-sm leading-relaxed">{s.start.weekday} {s.start.short}, das <b>{s.start.time}</b> às <b>{s.end.time}</b>{s.end.short !== s.start.short ? ` (${s.end.short})` : ""}<br />Inscrições até <b>{s.notice.weekday.toLowerCase()} {s.notice.short} às {s.notice.time}</b></p>
        {localStart && <p className="mt-2 text-xs text-[var(--buky-muted)]">No seu fuso ({zone!.split("/").pop()!.replace(/_/g, " ")}): início às {localStart}</p>}
      </div> : (form.date && form.time) ? <p className="rounded-xl bg-red-500/10 p-3 text-sm text-red-300">{eventErrorMessage((times as { error: string }).error)}</p> : null}
    </section>}

    {step === 3 && <section className="mt-6 space-y-4">
      <h1 className="font-buky text-[38px]">Preço e vagas</h1>
      <Field label="Preço por pessoa (R$)" hint={live ? undefined : "Deixe 0,00 para um evento grátis."}><input className={input} disabled={!!live} inputMode="decimal" value={form.price} onChange={(e) => change("price")(e.target.value)} placeholder="0,00" /></Field>
      <div className="grid grid-cols-2 gap-3">
        <Field label="Vagas" hint={live && event?.participants ? `${event.participants} já inscrito${event.participants === 1 ? "" : "s"}` : undefined}><input className={input} inputMode="numeric" value={form.people} onChange={(e) => change("people")(e.target.value)} placeholder="Ex.: 20" /></Field>
        <Field label="Mínimo para acontecer"><input className={input} disabled={!!live} inputMode="numeric" value={form.minimum} onChange={(e) => change("minimum")(e.target.value)} /></Field>
      </div>
      <p className="text-xs text-[var(--buky-muted)]">Se o mínimo não for atingido até o fechamento das inscrições, o evento é cancelado e todos recebem o valor de volta.</p>
      {!live && <p className="rounded-xl bg-[var(--buky-surface)] p-3 text-xs text-[var(--buky-muted)]">Dica: nos primeiros eventos, um mínimo baixo (2 ou 3 pessoas) ajuda o evento a acontecer.</p>}
    </section>}

    <div className="mt-8 flex gap-2.5">
      {step > 1 && <button type="button" className="buky-btn buky-btn-ghost !w-[110px] !text-[15px] !normal-case !not-italic" onClick={() => setStep(step - 1)}>Voltar</button>}
      {step < 3 ? <button type="button" className="buky-btn flex-1" onClick={next}>Continuar</button>
        : <button type="button" className="buky-btn flex-1" disabled={busy} onClick={() => void finish(true)}>{live ? "Salvar alterações" : "Enviar para aprovação"}</button>}
    </div>
    {step === 3 && !live && <button type="button" disabled={busy} onClick={() => void finish(false)} className="mt-2 h-11 w-full text-sm font-semibold text-[var(--buky-muted)]">Salvar como rascunho</button>}
  </main>;
}

function EventCard({ event, onEdit, onCancel, onSubmit, onMark, busy }: { event: CreatorEvent; onEdit: () => void; onCancel: () => void; onSubmit: () => void; onMark: (stage: "started" | "finished") => void; busy: boolean }) {
  const chip = statusChip[event.status];
  const d = dateParts(event.starts_at);
  const editable = event.status === "draft" || event.status === "rejected";
  const live = isLiveEvent(event);
  const hasList = (event.status === "published" || event.status === "closed_ok") && event.participants > 0;
  const [showList, setShowList] = useState(false);
  const problem = editable ? eventTimesProblem(event) : null;
  return <article className="rounded-[20px] border border-[var(--buky-line)] bg-[var(--buky-surface)] p-3.5">
    <div className="flex gap-3.5">
      <DateBlock iso={event.starts_at} compact active={event.status === "published"} />
      <div className="min-w-0 flex-1">
        <div className="flex items-start justify-between gap-2"><strong className="text-[15px] leading-tight">{event.title}</strong><Chip tone={chip.tone}>{chip.label}</Chip></div>
        <p className="mt-1 text-[13px] text-[var(--buky-muted)]">{d.time} · {event.price_cents === 0 ? "Grátis" : brl(event.price_cents)} · {event.status === "published" || event.status.startsWith("closed") ? `${event.participants} de ${event.people_requested} inscritos` : `${event.people_requested} vagas`}</p>
      </div>
    </div>
    {(event.house_spots ?? 0) > 0 && <p className="mt-2 text-[13px] font-semibold text-[var(--buky-neon)]">+ {event.house_spots} {event.house_spots === 1 ? "participação comprada" : "participações compradas"} pela 3BUK para chegar ao mínimo</p>}
    {event.finished_at ? <p className="mt-2 text-[13px] text-[var(--buky-muted)]">Evento finalizado · os inscritos foram avisados.</p>
      : event.started_at ? <p className="mt-2 text-[13px] font-semibold text-[var(--buky-neon)]">Evento em andamento</p> : null}
    {/* R04: avisar a los inscritos que el evento empezó o terminó (solo el día del evento). */}
    {canMarkEvent(event) && !event.finished_at && <button type="button" disabled={busy} onClick={() => onMark(event.started_at ? "finished" : "started")} className="mt-3 flex h-11 w-full items-center justify-center gap-2 rounded-full bg-[var(--buky-neon)] text-sm font-bold text-black disabled:opacity-50">
      {event.started_at ? <><Flag size={16} aria-hidden="true" />Evento finalizado</> : <><Play size={16} aria-hidden="true" />Evento iniciado</>}
    </button>}
    {/* R06: compartir mientras las inscripciones están abiertas. */}
    {live && <a href={whatsappShareUrl(event, `${d.short} às ${d.time}`)} target="_blank" rel="noreferrer" className="mt-3 flex h-11 w-full items-center justify-center gap-2 rounded-full border border-[var(--buky-line)] text-sm font-semibold"><Share2 size={16} aria-hidden="true" />Compartilhar no WhatsApp</a>}
    {event.status === "rejected" && <p className="mt-3 rounded-xl bg-red-500/10 p-3 text-[13px] text-red-300">Motivo: {event.reject_reason || "não informado"}</p>}
    {problem && <p className="mt-3 rounded-xl bg-red-500/10 p-3 text-[13px] text-red-300">{eventErrorMessage(problem)} Edite as datas antes de enviar.</p>}
    {hasList && <div className="mt-3 border-t border-[var(--buky-line)] pt-1">
      <button type="button" aria-expanded={showList} onClick={() => setShowList(!showList)} className="flex h-11 w-full items-center justify-between text-sm font-semibold">Participantes ({event.participants})<ChevronRight size={18} aria-hidden="true" className={`text-[var(--buky-muted)] transition ${showList ? "rotate-90" : ""}`} /></button>
      {showList && <EventParticipants eventId={event.id} />}
    </div>}
    {(editable || event.status === "pending" || live) && <div className="mt-3 flex flex-wrap items-center gap-2">
      {event.status === "draft" && !problem && <button type="button" disabled={busy} onClick={onSubmit} className="h-11 flex-1 rounded-full bg-[var(--buky-neon)] text-sm font-bold text-black disabled:opacity-50">Enviar para aprovação</button>}
      {(editable || live) && <button type="button" onClick={onEdit} className={`h-11 rounded-full text-sm font-bold ${problem || event.status === "rejected" ? "flex-1 bg-[var(--buky-neon)] text-black" : "border border-[var(--buky-line)] px-5"}`}>Editar</button>}
      <button type="button" disabled={busy} onClick={onCancel} className="h-11 px-3 text-sm font-semibold text-[var(--buky-muted)] disabled:opacity-50">Cancelar evento</button>
    </div>}
  </article>;
}

export default function MeusEventos() {
  const query = useMyCreatorEvents();
  const actions = useCreatorEventActions();
  const [editing, setEditing] = useState<CreatorEvent | null | undefined>(undefined);
  const [cancelling, setCancelling] = useState<CreatorEvent | null>(null);
  const busy = actions.submit.isPending || actions.mark.isPending;
  const mark = async (event: CreatorEvent, stage: "started" | "finished") => {
    try {
      const r = await actions.mark.mutateAsync({ event: event.id, stage });
      const who = r.notified === 1 ? "1 inscrito foi avisado" : `${r.notified} inscritos foram avisados`;
      toast.success(stage === "started" ? `Evento iniciado. ${who}.` : `Evento finalizado. ${who}.`);
    } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  // «Editar evento» desde el detalle llega como ?editar=<id>.
  const [params, setParams] = useSearchParams();
  const toEdit = params.get("editar");
  useEffect(() => {
    if (!toEdit || !query.data) return;
    const found = query.data.find((e) => e.id === toEdit);
    if (found && isLiveEvent(found)) setEditing(found); else toast.error(eventErrorMessage("event_locked"));
    setParams({}, { replace: true });
  }, [toEdit, query.data, setParams]);
  const submit = async (event: CreatorEvent) => {
    try { await actions.submit.mutateAsync(event.id); toast.success("Evento enviado para aprovação."); } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  if (editing !== undefined) return <EventForm key={editing?.id ?? "new"} event={editing} onClose={() => setEditing(undefined)} />;
  const active = query.data?.filter((e) => ["draft", "pending", "published", "rejected"].includes(e.status)) ?? [];
  const past = query.data?.filter((e) => !active.includes(e)) ?? [];
  return <main className="space-y-4 px-5 pb-8 pt-[calc(env(safe-area-inset-top,0px)+28px)]">
    <Link to="/app/eventos" className="inline-flex items-center gap-1 text-sm text-[var(--buky-muted)]"><ChevronLeft size={18} />Eventos</Link>
    <h1 className="font-buky text-[38px]">Meus eventos</h1>
    {query.isLoading ? <Spinner label="Carregando eventos" /> : query.isError ? <ErrorBox message={eventErrorMessage(errorCode(query.error))} onRetry={() => void query.refetch()} /> : <>
      <button type="button" className="buky-btn" onClick={() => setEditing(null)}><Plus size={20} strokeWidth={2.4} />Novo evento</button>
      {!query.data?.length && <div className="flex flex-col items-center gap-2 py-8 text-center text-sm text-[var(--buky-muted)]"><CalendarDays size={28} className="text-[var(--buky-neon)]" />Você ainda não criou eventos. Leva menos de 2 minutos.</div>}
      {active.length > 0 && <section className="space-y-2.5"><h2 className="buky-label text-[var(--buky-muted)]">Em andamento</h2>{active.map((e) => <EventCard key={e.id} event={e} busy={busy} onEdit={() => setEditing(e)} onSubmit={() => void submit(e)} onMark={(stage) => void mark(e, stage)} onCancel={() => setCancelling(e)} />)}</section>}
      {past.length > 0 && <section className="space-y-2.5"><h2 className="buky-label text-[var(--buky-muted)]">Anteriores</h2>{past.map((e) => <EventCard key={e.id} event={e} busy={busy} onEdit={() => setEditing(e)} onSubmit={() => void submit(e)} onMark={(stage) => void mark(e, stage)} onCancel={() => setCancelling(e)} />)}</section>}
    </>}
    <details className="group rounded-[20px] border border-[var(--buky-line)] bg-[var(--buky-surface)] p-4">
      <summary className="flex cursor-pointer list-none items-center justify-between text-[15px] font-semibold"><span className="flex items-center gap-2.5"><Wallet size={18} className="text-[var(--buky-neon)]" />Pagamentos e chave Pix</span><ChevronRight size={18} className="text-[var(--buky-muted)] transition group-open:rotate-90" /></summary>
      <div className="mt-4"><CreatorPayments /></div>
    </details>
    <CancelEventSheet event={cancelling} onClose={() => setCancelling(null)} />
  </main>;
}
