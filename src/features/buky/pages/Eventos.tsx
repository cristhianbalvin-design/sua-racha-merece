import { useState, type FormEvent } from "react";
import { useQuery } from "@tanstack/react-query";
import { Link } from "react-router-dom";
import { toast } from "sonner";
import { apiGetMyWallet, brl } from "@/lib/walletApi";
import { ErrorBox, fmtDate, ScreenHeader, Spinner } from "../components/ui";
import { errorCode, eventErrorMessage, eventStatusLabel, useCancelParticipation, useEventsPublished, useJoinEvent, useMyCreatorEvents, useMyCreatorRequest, useMyParticipations, useRequestCreator, type CreatorKind, type ParticipationStatus, type PublishedEvent } from "../events/eventsApi";

const dateTime = (value: string) => fmtDate(value, { dateStyle: "short", timeStyle: "short" });
const button = "rounded-full border border-[var(--buky-line)] px-4 py-2 text-sm font-semibold disabled:opacity-50";
const participationLabels: Record<ParticipationStatus, string> = {
  reserved: "Reservado (aguardando o prazo)", charged: "Confirmado", refunded: "Devolvido", cancelled: "Cancelado",
};

function EventCard({ event }: { event: PublishedEvent }) {
  const join = useJoinEvent();
  const cancel = useCancelParticipation();
  const open = new Date(event.notice_closes_at).getTime() > Date.now();
  const act = async (action: "join" | "cancel") => {
    const message = action === "join"
      ? "O valor será reservado do seu saldo agora. Se o mínimo de pessoas não for atingido até o prazo, ou se você cancelar antes dele, o valor volta integralmente ao seu saldo."
      : "Cancelar sua inscrição? O valor reservado será devolvido integralmente ao seu saldo.";
    if (!window.confirm(message)) return;
    try {
      await (action === "join" ? join : cancel).mutateAsync(event.id);
      toast.success(action === "join" ? "Inscrição realizada." : "Inscrição cancelada. O valor reservado será devolvido ao seu saldo.");
    } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  return <article className="space-y-2 rounded-[22px] border border-[var(--buky-line)] bg-[#111] p-5">
    <h2 className="text-lg font-bold">{event.title}</h2>
    {event.description && <p className="whitespace-pre-wrap text-sm">{event.description}</p>}
    <p className="text-sm">{dateTime(event.starts_at)} · {event.location || "Local a definir"}</p>
    <p className="text-sm">{brl(event.price_cents)} por pessoa · {event.spots_left} vagas</p>
    <p className="text-sm text-[var(--buky-muted)]">Organizado por {event.creator_name} · {event.creator_kind === "photographer" ? "Fotógrafo" : "Líder"}</p>
    <p className="text-sm text-[var(--buky-muted)]">Prazo para confirmar: {dateTime(event.notice_closes_at)}</p>
    {event.i_joined ? <div className="space-y-2"><p className="text-sm font-semibold text-[var(--buky-neon)]">Você está inscrito</p><button type="button" className={button} disabled={cancel.isPending} onClick={() => void act("cancel")}>Cancelar inscrição</button></div>
      : event.spots_left <= 0 ? <p className="text-sm font-semibold">Esgotado</p>
      : open ? <button type="button" className={button} disabled={join.isPending} onClick={() => void act("join")}>{event.price_cents === 0 ? "Participar gratuitamente" : `Reservar vaga por ${brl(event.price_cents)}`}</button>
      : <p className="text-sm text-[var(--buky-muted)]">Prazo de inscrição encerrado.</p>}
  </article>;
}

function MyParticipations() {
  const query = useMyParticipations();
  return <section className="space-y-3"><h2 className="text-lg font-bold">Minhas inscrições</h2>
    {query.isLoading ? <Spinner label="Carregando inscrições" /> : query.isError ? <ErrorBox message="Não foi possível carregar suas inscrições." onRetry={() => void query.refetch()} /> : !query.data?.length ? <p className="text-sm text-[var(--buky-muted)]">Você ainda não tem inscrições.</p> : query.data.map((item) => <article key={item.id} className="space-y-1 rounded-2xl border border-[var(--buky-line)] p-4">
      <h3 className="font-bold">{item.title}</h3>
      <p className="text-sm">{dateTime(item.starts_at)} · {item.location || "Local a definir"} · {brl(item.price_cents)}</p>
      <p className="text-sm">{participationLabels[item.status]}</p>
      <p className="text-sm text-[var(--buky-muted)]">Evento: {eventStatusLabel(item.event_status).label}</p>
    </article>)}
  </section>;
}

function CreatorRequest() {
  const query = useMyCreatorRequest();
  const request = useRequestCreator();
  const [kind, setKind] = useState<CreatorKind>("photographer");
  const [name, setName] = useState("");
  const [message, setMessage] = useState("");
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    try { await request.mutateAsync({ kind, displayName: name.trim(), message: message.trim() || null }); toast.success("Solicitação enviada."); } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  return <section className="space-y-3 rounded-[22px] border border-[var(--buky-line)] bg-[#111] p-5"><h2 className="text-lg font-bold">Quero organizar eventos</h2>
    {query.isLoading ? <Spinner label="Carregando solicitação" /> : query.isError ? <ErrorBox message="Não foi possível carregar sua solicitação." onRetry={() => void query.refetch()} /> : query.data?.status === "pending" ? <p className="text-sm">Sua solicitação está em análise.</p> : query.data?.status === "approved" ? <p className="text-sm">Sua solicitação foi aprovada.</p> : <>
      {query.data?.status === "rejected" && <div className="text-sm"><p>Sua última solicitação não foi aprovada.</p>{query.data.reject_reason && <p>Motivo: {query.data.reject_reason}</p>}</div>}
      <form onSubmit={(e) => void submit(e)} className="space-y-3">
        <label className="block text-sm">Tipo<select className="block w-full rounded-2xl border border-[var(--buky-line)] bg-[#111] p-4 text-sm" value={kind} onChange={(e) => setKind(e.target.value as CreatorKind)}><option value="photographer">Fotógrafo</option><option value="leader">Líder</option></select></label>
        <label className="block text-sm">Nome público<input className="block w-full rounded-2xl border border-[var(--buky-line)] bg-[#111] p-4 text-sm" value={name} onChange={(e) => setName(e.target.value)} minLength={2} maxLength={80} required /></label>
        <label className="block text-sm">Mensagem opcional<textarea className="block w-full rounded-2xl border border-[var(--buky-line)] bg-[#111] p-4 text-sm" value={message} onChange={(e) => setMessage(e.target.value)} maxLength={500} /></label>
        <button type="submit" className={button} disabled={request.isPending}>Enviar solicitação</button>
      </form>
    </>}
  </section>;
}

export default function Eventos() {
  const events = useEventsPublished();
  const creator = useMyCreatorEvents();
  const wallet = useQuery({ queryKey: ["wallet"], queryFn: apiGetMyWallet });
  return <div className="pb-8"><ScreenHeader title="Eventos" />
    <main className="space-y-4 px-6 pt-5">
      <div className="flex flex-wrap items-center gap-3 text-sm"><span>{wallet.isLoading ? "Carregando saldo..." : wallet.isError ? "Não foi possível carregar seu saldo." : `Seu saldo: ${brl(wallet.data?.balance_cents ?? 0)}`}</span><Link className="font-semibold text-[var(--buky-neon)]" to="/app/perfil/saldo">Recarregar</Link></div>
      {creator.isSuccess && <Link className="inline-block text-sm font-semibold text-[var(--buky-neon)]" to="/app/eventos/meus">Organizar um evento</Link>}
      {!creator.isLoading && !creator.isSuccess && <CreatorRequest />}
      {events.isLoading ? <Spinner label="Carregando eventos" /> : events.isError ? <ErrorBox message="Não foi possível carregar os eventos." onRetry={() => void events.refetch()} /> : !events.data?.length ? <p className="text-sm text-[var(--buky-muted)]">Nenhum evento publicado no momento.</p> : events.data.map((event) => <EventCard key={event.id} event={event} />)}
      <MyParticipations />
    </main>
  </div>;
}
