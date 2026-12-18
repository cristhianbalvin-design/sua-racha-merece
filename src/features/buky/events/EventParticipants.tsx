import { useState } from "react";
import { UserRound } from "lucide-react";
import { useEventParticipants, type EventParticipant } from "./eventsApi";
import { Chip } from "./eventUi";

function Photo({ person }: { person: EventParticipant }) {
  const [broken, setBroken] = useState(false);
  return <span className="flex h-9 w-9 shrink-0 items-center justify-center overflow-hidden rounded-full bg-[var(--buky-surface-2)] text-sm font-bold">
    {person.avatar_url && !broken
      ? <img src={person.avatar_url} alt="" loading="lazy" onError={() => setBroken(true)} className="h-full w-full object-cover" />
      : person.initials || person.name.charAt(0).toUpperCase() || <UserRound size={18} aria-hidden="true" />}
  </span>;
}

/** Quién reservó o confirmó. El servidor solo responde al organizador del evento o a un admin. */
export default function EventParticipants({ eventId }: { eventId: string }) {
  const query = useEventParticipants(eventId);
  const note = "py-2 text-[13px] text-[var(--buky-muted)]";
  if (query.isLoading) return <p role="status" className={note}>Carregando participantes…</p>;
  if (!query.data) return <p className={note}>Não foi possível carregar os participantes. <button type="button" className="font-semibold text-[var(--buky-neon)]" onClick={() => void query.refetch()}>Tentar de novo</button></p>;
  if (!query.data.length) return <p className={note}>Ninguém se inscreveu ainda.</p>;
  return <ul aria-label="Participantes" className="divide-y divide-[var(--buky-line)]">{query.data.map((person, index) => (
    <li key={`${index}-${person.name}-${person.avatar_url ?? ""}`} className="flex items-center gap-3 py-2.5">
      <Photo person={person} />
      <span className="min-w-0 flex-1">
        {/* R08: iniciales · @alias · ciudad – UF, sin el nombre completo. */}
        <span className="block truncate text-sm font-semibold">{[person.initials, person.alias ? `@${person.alias}` : person.name].filter(Boolean).join(" · ")}</span>
        {person.city && <span className="block truncate text-[12px] text-[var(--buky-muted)]">{person.uf ? `${person.city} – ${person.uf}` : person.city}</span>}
      </span>
      <Chip tone={person.status === "charged" ? "soft" : "muted"}>{person.status === "charged" ? "Confirmado" : "Reservado"}</Chip>
    </li>
  ))}</ul>;
}
