import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Link, useNavigate, useParams } from "react-router-dom";
import { ChevronLeft, Clock, RotateCcw, Share2 } from "lucide-react";
import { toast } from "sonner";
import { apiGetMyWallet, brl } from "@/lib/walletApi";
import { ErrorBox, Sheet, Spinner } from "../components/ui";
import { whatsappShareUrl, errorCode, eventErrorMessage, useCancelParticipation, useEventsPublished, useJoinEvent, useMyCreatorEvents } from "../events/eventsApi";
import { dateParts } from "../events/eventUi";
import CancelEventSheet from "../events/CancelEventSheet";
import EventParticipants from "../events/EventParticipants";
import { EventPointView } from "../events/EventPointPicker";

export default function EventoDetalhe() {
  const { id } = useParams();
  const navigate = useNavigate();
  const events = useEventsPublished();
  const mine = useMyCreatorEvents();
  const wallet = useQuery({ queryKey: ["wallet"], queryFn: apiGetMyWallet });
  const join = useJoinEvent();
  const cancel = useCancelParticipation();
  const [sheet, setSheet] = useState<"join" | "cancel" | "cancel-event" | null>(null);
  const back = <Link to="/app/eventos" className="inline-flex items-center gap-1 text-sm text-[var(--buky-muted)]"><ChevronLeft size={18} />Eventos</Link>;
  const shell = (children: React.ReactNode) => <main className="px-5 pb-8 pt-[calc(env(safe-area-inset-top,0px)+28px)]">{back}{children}</main>;

  if (events.isLoading) return shell(<Spinner label="Carregando evento" />);
  if (events.isError) return shell(<ErrorBox message="Não foi possível carregar o evento." onRetry={() => void events.refetch()} />);
  const event = events.data?.find((e) => e.id === id);
  if (!event && mine.data?.some((e) => e.id === id)) return shell(<>
    <p className="mb-4 mt-10 text-center text-sm text-[var(--buky-muted)]">Este evento não está mais aberto.</p>
    <Link to="/app/eventos/meus" className="buky-btn buky-btn-ghost">Ver em Meus eventos</Link>
  </>);
  if (!event) return shell(<p className="mt-10 text-center text-sm text-[var(--buky-muted)]">Este evento não está mais aberto. Veja seus resultados em Minhas inscrições.</p>);

  const s = dateParts(event.starts_at), n = dateParts(event.notice_closes_at), end = dateParts(event.ends_at);
  const open = Date.parse(event.notice_closes_at) > Date.now();
  const balance = wallet.data?.balance_cents ?? null;
  const short = balance !== null && balance < event.price_cents;
  const free = event.price_cents === 0;
  const own = !!mine.data?.some((e) => e.id === event.id);
  const act = async (action: "join" | "cancel") => {
    try {
      await (action === "join" ? join : cancel).mutateAsync(event.id);
      toast.success(action === "join" ? "Vaga reservada." : "Inscrição cancelada. O valor voltou ao seu saldo.");
      setSheet(null);
    } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  const info = "rounded-2xl border border-[var(--buky-line)] bg-[var(--buky-surface)] p-3";

  return shell(<>
    <p className="buky-label mt-5 text-[var(--buky-neon)]">{s.weekday} · {s.day} {s.month} · {s.time}–{end.time}</p>
    <h1 className="font-buky mt-2 text-[40px]">{event.title}</h1>
    <div className="mt-5 grid grid-cols-2 gap-2.5">
      <div className={info}><p className="buky-label !text-[11px] text-[var(--buky-muted)]">Local</p><p className="mt-1.5 text-sm font-semibold">{event.location || "A definir"}</p></div>
      <div className={info}><p className="buky-label !text-[11px] text-[var(--buky-muted)]">Vagas</p><p className="mt-1.5 text-sm font-semibold">{event.spots_left <= 0 ? "Esgotado" : `${event.spots_left} de ${event.people_requested} livres`}</p></div>
    </div>
    {event.description && <p className="mt-4 whitespace-pre-wrap text-sm leading-relaxed text-[#d4d4d4]">{event.description}</p>}
    {/* R07: punto del organizador en el mapa. */}
    {event.lat != null && event.lon != null && <EventPointView lat={event.lat} lon={event.lon} />}
    <p className="mt-3 text-[13px] text-[var(--buky-muted)]">Organizado por <b className="text-white">{event.creator_name}</b> · {event.creator_kind === "photographer" ? "Fotógrafo" : "Líder"}</p>
    <p className="mt-1 text-[13px] text-[var(--buky-muted)]">Inscrições até {n.short} às {n.time} · horário de Brasília</p>
    {/* R06: compartir el evento para llegar al mínimo. */}
    {open && <a href={whatsappShareUrl(event, `${s.short} às ${s.time}`)} target="_blank" rel="noreferrer" className="mt-3 inline-flex items-center gap-1.5 text-sm font-semibold text-[var(--buky-neon)]"><Share2 size={16} aria-hidden="true" />Compartilhar no WhatsApp</a>}

    <div className="mt-6">
      {own ? <>
        <p className="mb-3 text-center text-sm text-[var(--buky-muted)]">Este é o seu evento.</p>
        {open && <Link to={`/app/eventos/meus?editar=${event.id}`} className="buky-btn">Editar evento</Link>}
        <Link to="/app/eventos/meus" className="buky-btn buky-btn-ghost mt-2.5">Ver em Meus eventos</Link>
        {open && <button type="button" className="mt-2 h-11 w-full text-sm font-semibold text-[var(--buky-muted)]" onClick={() => setSheet("cancel-event")}>Cancelar evento</button>}
        <section className="mt-5">
          <h2 className="buky-label text-[var(--buky-muted)]">Participantes</h2>
          <div className="mt-1.5"><EventParticipants eventId={event.id} /></div>
        </section>
      </> : event.i_joined ? <>
        <p className="mb-3 text-center text-sm font-semibold text-[var(--buky-neon)]">Você está inscrito</p>
        {open && <button type="button" className="buky-btn buky-btn-ghost" onClick={() => setSheet("cancel")}>Cancelar inscrição</button>}
      </> : event.spots_left <= 0 ? <p className="text-center text-sm font-semibold">Esgotado</p>
        : !open ? <p className="text-center text-sm text-[var(--buky-muted)]">Inscrições encerradas.</p>
        : <button type="button" className="buky-btn" onClick={() => setSheet("join")}>{free ? "Participar grátis" : `Reservar vaga · ${brl(event.price_cents)}`}</button>}
    </div>

    <Sheet open={sheet === "join"} onClose={() => setSheet(null)} label="Reservar vaga">
      <h2 className="font-buky text-[28px]">{free ? "Confirmar inscrição" : "Reservar vaga"}</h2>
      {!free && <div className="mt-4 flex items-center justify-between rounded-2xl border border-[var(--buky-line)] bg-[#0b0b0b] px-3.5 py-3">
        <span className="text-sm text-[var(--buky-muted)]">Do seu saldo{balance !== null ? ` (${brl(balance)})` : ""}</span><span className="text-lg font-bold">{brl(event.price_cents)}</span>
      </div>}
      {!free && <ul className="mt-4 space-y-3 text-sm leading-snug">
        <li className="flex gap-2.5"><Clock size={18} className="mt-0.5 shrink-0 text-[var(--buky-neon)]" /><span>Só é cobrado em <b>{n.short} às {n.time}</b>, se o evento atingir o mínimo de pessoas.</span></li>
        <li className="flex gap-2.5"><RotateCcw size={18} className="mt-0.5 shrink-0 text-[var(--buky-neon)]" /><span>Se não atingir, ou se você cancelar antes, o valor volta inteiro ao saldo.</span></li>
      </ul>}
      {short ? <>
        <p className="mt-4 rounded-xl bg-red-500/10 p-3 text-sm text-red-300">Saldo insuficiente para esta vaga.</p>
        <Link to="/app/perfil/saldo" className="buky-btn mt-4">Recarregar saldo</Link>
      </> : <button type="button" className="buky-btn mt-5" disabled={join.isPending} onClick={() => void act("join")}>{free ? "Confirmar" : `Confirmar · ${brl(event.price_cents)}`}</button>}
      <button type="button" className="mt-2 h-11 w-full text-sm font-semibold text-[var(--buky-muted)]" onClick={() => setSheet(null)}>Agora não</button>
    </Sheet>

    <Sheet open={sheet === "cancel"} onClose={() => setSheet(null)} label="Cancelar inscrição">
      <h2 className="font-buky text-[28px]">Cancelar inscrição?</h2>
      <p className="mt-3 text-sm text-[var(--buky-muted)]">{free ? "Sua vaga será liberada." : `O valor reservado (${brl(event.price_cents)}) volta inteiro ao seu saldo.`}</p>
      <button type="button" className="buky-btn mt-5" disabled={cancel.isPending} onClick={() => void act("cancel")}>Cancelar inscrição</button>
      <button type="button" className="mt-2 h-11 w-full text-sm font-semibold text-[var(--buky-muted)]" onClick={() => setSheet(null)}>Manter vaga</button>
    </Sheet>

    <CancelEventSheet event={sheet === "cancel-event" ? { id: event.id, status: "published" } : null} onClose={() => setSheet(null)} onCancelled={() => navigate("/app/eventos/meus", { replace: true })} />
  </>);
}
