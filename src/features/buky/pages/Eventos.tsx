import { useState, type FormEvent } from "react";
import { useQuery } from "@tanstack/react-query";
import { Link, useSearchParams } from "react-router-dom";
import { ChevronRight, Plus, Wallet } from "lucide-react";
import { toast } from "sonner";
import { apiGetMyWallet, brl } from "@/lib/walletApi";
import { ErrorBox, ScreenHeader, Sheet, Spinner } from "../components/ui";
import { errorCode, eventErrorMessage, useEventsPublished, useMyCreatorEvents, useMyCreatorRequest, useMyParticipations, useRequestCreator, type CreatorKind, type EventParticipation, type ParticipationStatus, type PublishedEvent } from "../events/eventsApi";
import { Chip, DateBlock, dateParts, Segmented, SpotsBar, type ChipTone } from "../events/eventUi";

type Tab = "proximos" | "inscricoes";
const participation: Record<ParticipationStatus, { label: string; tone: ChipTone }> = {
  reserved: { label: "Reservado", tone: "yellow" }, charged: { label: "Confirmado", tone: "soft" }, refunded: { label: "Devolvido", tone: "muted" }, cancelled: { label: "Cancelado", tone: "muted" },
};

function EventCard({ event, own }: { event: PublishedEvent; own: boolean }) {
  const d = dateParts(event.starts_at);
  const open = Date.parse(event.notice_closes_at) > Date.now();
  const status = own ? <Chip tone="muted">Seu evento</Chip> : event.i_joined ? <Chip tone="neon">Inscrito</Chip> : event.spots_left <= 0 ? <Chip tone="muted">Esgotado</Chip> : !open ? <Chip tone="muted">Encerrado</Chip> : null;
  return (
    <Link to={`/app/eventos/${event.id}`} className={`flex gap-3.5 rounded-[22px] border bg-[var(--buky-surface)] p-3.5 ${event.i_joined ? "border-[var(--buky-neon)]" : "border-[var(--buky-line)]"}`}>
      <DateBlock iso={event.starts_at} active={event.i_joined || (open && event.spots_left > 0)} />
      <div className="flex min-w-0 flex-1 flex-col gap-1.5">
        <div className="flex items-start justify-between gap-2"><strong className="text-base leading-tight">{event.title}</strong>{status}</div>
        <span className="truncate text-[13px] text-[var(--buky-muted)]">{d.weekday} · {d.time} · {event.location || "Local a definir"}</span>
        <div className="mt-0.5 flex items-center justify-between">
          <span className="text-[15px] font-bold">{event.price_cents === 0 ? "Grátis" : brl(event.price_cents)}</span>
          <span className="text-xs text-[var(--buky-muted)]">{event.spots_left <= 0 ? "Sem vagas" : `${event.spots_left} de ${event.people_requested} vagas`}</span>
        </div>
        <SpotsBar total={event.people_requested} left={event.spots_left} />
      </div>
    </Link>
  );
}

function Proximos() {
  const events = useEventsPublished();
  const mine = useMyCreatorEvents();
  const ownIds = new Set(mine.data?.map((e) => e.id) ?? []);
  if (events.isLoading) return <Spinner label="Carregando eventos" />;
  if (events.isError) return <ErrorBox message="Não foi possível carregar os eventos." onRetry={() => void events.refetch()} />;
  if (!events.data?.length) return <p className="py-10 text-center text-sm text-[var(--buky-muted)]">Nenhum evento publicado no momento.</p>;
  const groups = events.data.reduce<Record<string, PublishedEvent[]>>((acc, e) => { (acc[dateParts(e.starts_at).monthLong] ??= []).push(e); return acc; }, {});
  return <>{Object.entries(groups).map(([month, list]) => (
    <section key={month} className="space-y-3">
      <h2 className="buky-label text-[var(--buky-muted)]">{month}</h2>
      {list.map((e) => <EventCard key={e.id} event={e} own={ownIds.has(e.id)} />)}
    </section>
  ))}</>;
}

function InscricaoRow({ item }: { item: EventParticipation }) {
  const st = participation[item.status];
  const upcoming = Date.parse(item.starts_at) > Date.now();
  const detail = item.status === "reserved" ? `Cobrança em ${dateParts(item.notice_closes_at).short} às ${dateParts(item.notice_closes_at).time}`
    : item.status === "charged" ? `${brl(item.price_cents)} cobrado` : item.status === "refunded" ? "Valor devolvido ao saldo" : "Inscrição cancelada";
  const body = <>
    <DateBlock iso={item.starts_at} active={upcoming && (item.status === "reserved" || item.status === "charged")} compact />
    <div className="min-w-0 flex-1"><strong className="block truncate text-[15px]">{item.title}</strong><span className="mt-1 block text-[13px] text-[var(--buky-muted)]">{detail}</span></div>
    <Chip tone={st.tone}>{st.label}</Chip>
  </>;
  const cls = "flex items-center gap-3.5 rounded-[20px] border border-[var(--buky-line)] bg-[var(--buky-surface)] p-3.5";
  return item.event_status === "published" ? <Link to={`/app/eventos/${item.id}`} className={cls}>{body}</Link> : <div className={cls}>{body}</div>;
}

function Inscricoes() {
  const query = useMyParticipations();
  if (query.isLoading) return <Spinner label="Carregando inscrições" />;
  if (query.isError) return <ErrorBox message="Não foi possível carregar suas inscrições." onRetry={() => void query.refetch()} />;
  if (!query.data?.length) return <p className="py-10 text-center text-sm text-[var(--buky-muted)]">Você ainda não tem inscrições.</p>;
  const now = Date.now();
  const next = query.data.filter((i) => Date.parse(i.starts_at) > now && i.status !== "cancelled" && i.status !== "refunded");
  const past = query.data.filter((i) => !next.includes(i));
  return <>
    {next.length > 0 && <section className="space-y-2.5"><h2 className="buky-label text-[var(--buky-muted)]">Próximas</h2>{next.map((i) => <InscricaoRow key={i.id} item={i} />)}</section>}
    {past.length > 0 && <section className="space-y-2.5"><h2 className="buky-label text-[var(--buky-muted)]">Anteriores</h2>{past.map((i) => <InscricaoRow key={i.id} item={i} />)}</section>}
  </>;
}

function CreatorRequestSheet({ open, onClose }: { open: boolean; onClose: () => void }) {
  const request = useRequestCreator();
  const [kind, setKind] = useState<CreatorKind>("leader");
  const [name, setName] = useState("");
  const [message, setMessage] = useState("");
  const input = "mt-1.5 block w-full rounded-2xl border border-[var(--buky-line)] bg-[var(--buky-surface)] p-3.5 text-sm";
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    try { await request.mutateAsync({ kind, displayName: name.trim(), message: message.trim() || null }); toast.success("Solicitação enviada. Avisaremos quando for analisada."); onClose(); } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  return <Sheet open={open} onClose={onClose} label="Quero organizar eventos">
    <h2 className="font-buky text-[28px]">Organize eventos</h2>
    <p className="mt-2 text-sm text-[var(--buky-muted)]">Este é o pedido para poder organizar eventos. Depois de aprovado, você cria cada evento em "Organizar um evento". A equipe 3buk analisa o pedido.</p>
    <form onSubmit={(e) => void submit(e)} className="mt-4 space-y-3">
      <Segmented<CreatorKind> label="Tipo" value={kind} onChange={setKind} options={[{ value: "leader", label: "Líder" }, { value: "photographer", label: "Fotógrafo" }]} />
      {/* B14: descripción corta de cada rol. */}
      <p className="text-sm text-[var(--buky-muted)]" aria-live="polite">{kind === "leader" ? "Líder: pessoa que organiza um evento ou encontro, como um treino em grupo, uma corrida ou uma reunião." : "Fotógrafo: tira e envia as fotos dos eventos para os atletas encontrarem."}</p>
      <label className="block text-sm font-semibold text-[var(--buky-muted)]">Nome público<input className={input} value={name} onChange={(e) => setName(e.target.value)} minLength={2} maxLength={80} required /></label>
      <label className="block text-sm font-semibold text-[var(--buky-muted)]">Mensagem (opcional)<textarea className={input} rows={2} value={message} onChange={(e) => setMessage(e.target.value)} maxLength={500} /></label>
      <button type="submit" className="buky-btn" disabled={request.isPending}>Enviar pedido</button>
    </form>
  </Sheet>;
}

function OrganizerRow() {
  const creator = useMyCreatorEvents();
  const request = useMyCreatorRequest();
  const [open, setOpen] = useState(false);
  const row = "flex w-full items-center gap-3 rounded-[18px] border border-dashed border-[#3a3a3a] p-3.5 text-left";
  const icon = <span className="flex h-9 w-9 items-center justify-center rounded-full bg-[var(--buky-surface-2)]"><Plus size={18} className="text-[var(--buky-neon)]" /></span>;
  if (creator.isLoading) return null;
  if (creator.isSuccess) return <Link to="/app/eventos/meus" className={row}>{icon}<span className="flex-1 text-sm font-semibold">Organizar um evento</span><ChevronRight size={18} className="text-[var(--buky-muted)]" /></Link>;
  if (request.isLoading) return null;
  if (request.data?.status === "pending") return <div className={row}>{icon}<span className="flex-1 text-sm"><b className="block">Pedido para organizar em análise</b><span className="text-[var(--buky-muted)]">Avisaremos quando for aprovado.</span></span></div>;
  return <>
    <button type="button" className={row} onClick={() => setOpen(true)}>{icon}<span className="flex-1 text-sm"><b className="block">Quer organizar eventos?</b><span className="text-[var(--buky-muted)]">{request.data?.status === "rejected" ? "Seu último pedido não foi aprovado. Envie outro." : "Treinadores, líderes e fotógrafos."}</span></span><ChevronRight size={18} className="text-[var(--buky-muted)]" /></button>
    <CreatorRequestSheet open={open} onClose={() => setOpen(false)} />
  </>;
}

export default function Eventos() {
  const [params, setParams] = useSearchParams();
  const tab: Tab = params.get("aba") === "inscricoes" ? "inscricoes" : "proximos";
  const wallet = useQuery({ queryKey: ["wallet"], queryFn: apiGetMyWallet });
  return <div className="pb-8"><ScreenHeader title="Eventos" />
    <main className="space-y-4 px-5 pt-5">
      <div className="flex items-center justify-between rounded-2xl border border-[var(--buky-line)] bg-[var(--buky-surface)] px-3.5 py-3">
        <div className="flex items-center gap-2.5"><Wallet size={20} className="text-[var(--buky-neon)]" /><span className="text-sm text-[var(--buky-muted)]">Saldo</span>
          <span className="font-bold">{wallet.isLoading ? "…" : wallet.isError ? "—" : brl(wallet.data?.balance_cents ?? 0)}</span></div>
        <Link className="text-sm font-bold text-[var(--buky-neon)]" to="/app/perfil/saldo">Recarregar</Link>
      </div>
      <Segmented<Tab> label="Eventos" value={tab} onChange={(v) => setParams(v === "inscricoes" ? { aba: "inscricoes" } : {}, { replace: true })} options={[{ value: "proximos", label: "Próximos" }, { value: "inscricoes", label: "Minhas inscrições" }]} />
      {tab === "proximos" ? <Proximos /> : <Inscricoes />}
      {tab === "proximos" && <OrganizerRow />}
    </main>
  </div>;
}
