import { Link } from "react-router-dom";
import { brl } from "@/lib/walletApi";
import { ErrorBox, fmtDate, ScreenHeader, Spinner } from "../components/ui";
import { useEventsPublished, useMyCreatorEvents } from "../events/eventsApi";

const dateTime = (value: string) => fmtDate(value, { dateStyle: "short", timeStyle: "short" });
export default function Eventos() {
  const events = useEventsPublished();
  const creator = useMyCreatorEvents();
  return <div className="pb-8"><ScreenHeader title="Eventos" />
    <main className="space-y-4 px-6 pt-5">
      <p className="rounded-2xl border border-[var(--buky-line)] p-4 text-sm">Inscrições abertas em breve.</p>
      {creator.isSuccess && <Link className="inline-block text-sm font-semibold text-[var(--buky-neon)]" to="/app/eventos/meus">Organizar um evento</Link>}
      {events.isLoading ? <Spinner label="Carregando eventos" /> : events.isError ? <ErrorBox message="Não foi possível carregar os eventos." onRetry={() => void events.refetch()} /> : !events.data?.length ? <p className="text-sm text-[var(--buky-muted)]">Nenhum evento publicado no momento.</p> : events.data.map((event) => <article key={event.id} className="space-y-2 rounded-[22px] border border-[var(--buky-line)] bg-[#111] p-5">
        <h2 className="text-lg font-bold">{event.title}</h2>
        {event.description && <p className="whitespace-pre-wrap text-sm">{event.description}</p>}
        <p className="text-sm">{dateTime(event.starts_at)} · {event.location || "Local a definir"}</p>
        <p className="text-sm">{brl(event.price_cents)} por pessoa · {event.spots_left} vagas</p>
        <p className="text-sm text-[var(--buky-muted)]">Organizado por {event.creator_name} · {event.creator_kind === "photographer" ? "Fotógrafo" : "Líder"}</p>
        <p className="text-sm text-[var(--buky-muted)]">Prazo para confirmar: {dateTime(event.notice_closes_at)}</p>
        {event.i_joined && <p className="text-sm font-semibold text-[var(--buky-neon)]">Você está inscrito</p>}
      </article>)}
    </main>
  </div>;
}
