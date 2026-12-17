import { useState, type FormEvent } from "react";
import { Navigate, Route, Routes } from "react-router-dom";
import { toast } from "sonner";
import { brl } from "@/lib/walletApi";
import { Badge, btnDanger, btnGhost, btnPrimary, card, dt, Field, FilterBar, inputCls, ListState } from "./ui";
import { useAdminRankingSearch, type AdminUser } from "./rankingApi";
import ProgramSettingsCard from "./ProgramSettingsCard";
import { errorCode, eventErrorMessage, eventStatusLabel, useAdminCloseEventNow, useAdminCreatorRequests, useAdminEventActions, useAdminEvents, useEventCreators, useReviewCreatorRequest, useSetEventCreator, type AdminCreatorRequest, type AdminEvent, type CreatorKind, type CreatorRequest, type EventStatus } from "../events/eventsApi";

const kindLabel = (kind: CreatorKind) => kind === "photographer" ? "Fotógrafo" : "Líder";
function EventCard({ event }: { event: AdminEvent }) {
  const [rejecting, setRejecting] = useState(false);
  const [reason, setReason] = useState("");
  const { review, houseBuy } = useAdminEventActions();
  // R05: cuántas participaciones faltan para el mínimo (las de 3BUK cuentan).
  const house = event.house_spots ?? 0;
  const missing = Math.max(event.min_participants - event.participants - house, 0);
  const openForHouse = event.status === "published" && Date.parse(event.notice_closes_at) > Date.now() && missing > 0;
  const [spots, setSpots] = useState(String(missing || 1));
  const buy = async () => {
    const n = Number(spots);
    if (!Number.isInteger(n) || n < 1 || n > missing) { toast.error(eventErrorMessage("too_many_spots")); return; }
    if (!window.confirm(`A 3BUK vai comprar ${n} ${n === 1 ? "participação" : "participações"} por ${brl(event.price_cents * n)}. O organizador recebe a parte dele por elas e o evento atinge o mínimo. Confirmar?`)) return;
    try { const r = await houseBuy.mutateAsync({ event: event.id, spots: n }); toast.success(`Compradas. A 3BUK tem ${r.house_spots} neste evento.`); } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  const close = useAdminCloseEventNow();
  const status = eventStatusLabel(event.status);
  const decide = async (approve: boolean) => {
    if (approve && !window.confirm("Aprovar este evento?")) return;
    if (!approve && !reason.trim()) { toast.error(eventErrorMessage("reason_required")); return; }
    try { await review.mutateAsync({ event: event.id, approve, reason: approve ? null : reason.trim() }); toast.success(approve ? "Evento aprovado." : "Evento rejeitado."); setRejecting(false); } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  const closeNow = async () => {
    if (!window.confirm("Isto encerra o prazo agora e cobra ou devolve os valores de verdade. Use só para testes.")) return;
    try {
      const result = await close.mutateAsync(event.id);
      if ("already_closed" in result) toast.info("O evento já foi encerrado.");
      else if (result.result === "closed_ok") toast.success(`Evento confirmado: ${result.participants} participantes cobrados.`);
      else toast.success(`Mínimo não atingido: ${result.refunded} reservas devolvidas.`);
    } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  return <article className={`${card} space-y-2 border-l-4 border-primary p-4`}>
    <p className="text-[11px] font-bold uppercase tracking-wide text-primary">Evento criado por organizador</p>
    <div className="flex flex-wrap items-center gap-2"><h3 className="mr-auto font-bold">{event.title}</h3><Badge tone={status.tone}>{status.label}</Badge>{event.close_is_test && (event.status === "closed_ok" || event.status === "closed_failed") && <Badge tone="yellow">Teste</Badge>}</div>
    <p className="text-sm">{event.creator_name} · {kindLabel(event.creator_kind)} · {dt(event.starts_at)}</p>
    <p className="text-sm">{brl(event.price_cents)} por pessoa · {event.people_requested} pessoas solicitadas · mínimo {event.min_participants} · {event.participants} participantes</p>
    {event.creator_share_bps !== null && <p className="text-sm">Repasse {(event.creator_share_bps / 100).toLocaleString("pt-BR")}%</p>}
    {house > 0 && <p className="text-sm font-semibold">3BUK comprou {house} {house === 1 ? "participação" : "participações"} · {brl(event.house_cents ?? 0)} (não aparecem para os inscritos)</p>}
    {(event.started_at || event.finished_at) && <p className="text-sm">{event.finished_at ? `Realizado · finalizado ${dt(event.finished_at)}` : `Em andamento desde ${dt(event.started_at!)}`}</p>}
    {event.status === "closed_ok" && !event.started_at && Date.parse(event.ends_at) < Date.now() && <p className="text-sm text-muted-foreground">O organizador não marcou início nem fim.</p>}
    {openForHouse && <div className="space-y-2 rounded-lg border border-yellow-500/40 bg-yellow-500/10 p-3">
      <p className="text-sm font-semibold">Faltam {missing} para o mínimo · fecha {dt(event.notice_closes_at)}</p>
      <div className="flex flex-wrap items-end gap-2">
        <Field label="Participações"><input className={`${inputCls} w-24`} inputMode="numeric" value={spots} onChange={(e) => setSpots(e.target.value)} /></Field>
        <button type="button" className={btnPrimary} disabled={houseBuy.isPending} onClick={() => void buy()}>3BUK compra participações</button>
      </div>
    </div>}
    {event.reject_reason && <p className="text-sm text-destructive">Motivo da rejeição: {event.reject_reason}</p>}
    {event.status === "published" && <button type="button" className={btnDanger} disabled={close.isPending} onClick={() => void closeNow()}>Encerrar prazo agora (teste)</button>}
    {event.status === "pending" && <div className="space-y-2"><div className="flex gap-2"><button type="button" className={btnPrimary} disabled={review.isPending} onClick={() => void decide(true)}>Aprovar</button><button type="button" className={btnDanger} disabled={review.isPending} onClick={() => setRejecting(true)}>Rejeitar</button></div>
      {rejecting && <div className="space-y-2"><Field label="Motivo da rejeição"><textarea className={inputCls} value={reason} onChange={(e) => setReason(e.target.value)} /></Field><div className="flex gap-2"><button type="button" className={btnDanger} disabled={review.isPending || !reason.trim()} onClick={() => void decide(false)}>Confirmar rejeição</button><button type="button" className={btnGhost} onClick={() => setRejecting(false)}>Voltar</button></div></div>}
    </div>}
  </article>;
}
function CreatorRequestCard({ request }: { request: AdminCreatorRequest }) {
  const [rejecting, setRejecting] = useState(false);
  const [reason, setReason] = useState("");
  const review = useReviewCreatorRequest();
  const status = request.status === "approved" ? { label: "Aprovada", tone: "green" as const } : request.status === "rejected" ? { label: "Rejeitada", tone: "red" as const } : { label: "Pendente", tone: "yellow" as const };
  const decide = async (approve: boolean) => {
    if (approve && !window.confirm("Aprovar esta solicitação?")) return;
    if (!approve && !reason.trim()) { toast.error(eventErrorMessage("reason_required")); return; }
    try { await review.mutateAsync({ id: request.id, approve, reason: approve ? null : reason.trim() }); toast.success(approve ? "Solicitação aprovada." : "Solicitação rejeitada."); setRejecting(false); } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  return <article className={`${card} space-y-2 border-l-4 border-sky-500 p-4`}>
    <p className="text-[11px] font-bold uppercase tracking-wide text-sky-400">Pedido para ser organizador · não é um evento</p>
    <div className="flex flex-wrap items-center gap-2"><h3 className="mr-auto font-bold">{request.display_name}</h3><Badge tone={status.tone}>{status.label}</Badge></div>
    <p className="text-sm">{kindLabel(request.kind)} · {request.email || "E-mail não informado"} · {dt(request.created_at)}</p>
    {request.message && <p className="whitespace-pre-wrap text-sm">{request.message}</p>}
    {request.reject_reason && <p className="text-sm text-destructive">Motivo da rejeição: {request.reject_reason}</p>}
    {request.status === "pending" && <div className="space-y-2"><div className="flex gap-2"><button type="button" className={btnPrimary} disabled={review.isPending} onClick={() => void decide(true)}>Aprovar</button><button type="button" className={btnDanger} disabled={review.isPending} onClick={() => setRejecting(true)}>Rejeitar</button></div>
      {rejecting && <div className="space-y-2"><Field label="Motivo da rejeição"><textarea className={inputCls} value={reason} onChange={(e) => setReason(e.target.value)} /></Field><div className="flex gap-2"><button type="button" className={btnDanger} disabled={review.isPending || !reason.trim()} onClick={() => void decide(false)}>Confirmar rejeição</button><button type="button" className={btnGhost} onClick={() => setRejecting(false)}>Voltar</button></div></div>}
    </div>}
  </article>;
}
export function CreatorRequests() {
  const [status, setStatus] = useState<CreatorRequest["status"] | "">("pending");
  const requests = useAdminCreatorRequests(status);
  return <div className="space-y-4">
    <p className="rounded-xl border border-sky-500/40 bg-sky-500/10 p-3 text-sm">Aqui ficam os pedidos de pessoas que querem <b>organizar eventos</b>. Aprovar um pedido não cria nenhum evento: a pessoa passa a poder criar os próprios eventos, que chegam depois em <b>Eventos</b> para aprovação.</p>
    <FilterBar title={requests.data ? `${requests.data.length} ${requests.data.length === 1 ? "solicitação" : "solicitações"}` : undefined}>
      <label className="text-xs font-bold text-muted-foreground">Estado<select className={inputCls} value={status} onChange={(e) => setStatus(e.target.value as CreatorRequest["status"] | "")}><option value="pending">Pendentes</option><option value="approved">Aprovadas</option><option value="rejected">Rejeitadas</option><option value="">Todas</option></select></label>
    </FilterBar>
    <ListState loading={requests.isLoading} loadingText="Carregando solicitações…" error={requests.isError} errorText="Não foi possível carregar as solicitações." onRetry={() => void requests.refetch()} empty={!requests.data?.length} emptyText={status === "pending" ? "Nenhuma solicitação pendente." : "Nenhuma solicitação."} />
    {!!requests.data?.length && <div className="grid gap-3 lg:grid-cols-2">{requests.data.map((request) => <CreatorRequestCard key={request.id} request={request} />)}</div>}
  </div>;
}
export function Organizers() {
  const creators = useEventCreators();
  const setCreator = useSetEventCreator();
  const [query, setQuery] = useState("");
  const search = useAdminRankingSearch(query);
  const [selected, setSelected] = useState<AdminUser | null>(null);
  const [kind, setKind] = useState<CreatorKind>("photographer");
  const [name, setName] = useState("");
  const [pix, setPix] = useState("");
  const save = async (e: FormEvent) => {
    e.preventDefault();
    if (!selected || !name.trim()) { toast.error("Selecione um usuário e informe o nome público."); return; }
    try { await setCreator.mutateAsync({ user: selected.user_id, kind, displayName: name.trim(), pixKey: pix.trim() || null, active: true }); toast.success("Organizador habilitado."); setSelected(null); setName(""); setPix(""); setQuery(""); } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  const toggle = async (creator: NonNullable<typeof creators.data>[number]) => {
    try { await setCreator.mutateAsync({ user: creator.user_id, kind: creator.kind, displayName: creator.display_name, pixKey: creator.pix_key, active: !creator.active }); toast.success("Organizador atualizado."); } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  return <div className="grid items-start gap-5 lg:grid-cols-[1fr_380px]">
    <section className={`${card} space-y-3 p-4`}><h2 className="text-lg font-bold">Organizadores habilitados{creators.data ? ` (${creators.data.length})` : ""}</h2>
      {creators.isLoading ? <p className="text-sm text-muted-foreground">Carregando organizadores…</p> : creators.isError ? <p className="text-sm text-destructive">Não foi possível carregar os organizadores. <button type="button" className="underline" onClick={() => void creators.refetch()}>Tentar novamente</button></p> : !creators.data?.length ? <p className="text-sm text-muted-foreground">Nenhum organizador cadastrado.</p> : creators.data.map((creator) => <div key={creator.user_id} className="flex flex-wrap items-center gap-2 border-t border-border pt-3 text-sm"><span className="mr-auto">{creator.display_name} · {kindLabel(creator.kind)} · {creator.email || "E-mail não informado"}</span><Badge tone={creator.active ? "green" : "muted"}>{creator.active ? "Ativo" : "Inativo"}</Badge><button type="button" className={btnGhost} disabled={setCreator.isPending} onClick={() => void toggle(creator)}>{creator.active ? "Desativar" : "Ativar"}</button></div>)}
    </section>
    <form onSubmit={(e) => void save(e)} className={`${card} space-y-3 p-4`}><h2 className="text-lg font-bold">Habilitar organizador</h2>
      <p className="text-sm text-muted-foreground">Líder: qualquer profissional ligado ao esporte (treinador, terapeuta etc.) que queira lançar um evento.</p>
      <Field label="Buscar usuário por nome ou e-mail"><input className={inputCls} value={query} onChange={(e) => { setQuery(e.target.value); setSelected(null); }} placeholder="Digite ao menos 2 caracteres" /></Field>
      {search.isFetching && <p className="text-sm">Buscando...</p>}{search.isError && <p className="text-sm text-destructive">Não foi possível buscar usuários.</p>}
      {query.trim().length >= 2 && search.isSuccess && !search.data.length && <p className="text-sm">Nenhum usuário encontrado.</p>}
      {!selected && search.data?.map((user) => <button key={user.user_id} type="button" className="block w-full rounded-lg p-2 text-left text-sm hover:bg-muted" onClick={() => { setSelected(user); setName(user.name || user.nickname || ""); }}>{user.name || user.nickname || "Usuário"} · {user.email || "E-mail não informado"}</button>)}
      {selected && <p className="text-sm">Usuário selecionado: {selected.name || selected.nickname || selected.email || "Usuário"}</p>}
      <Field label="Tipo"><select className={inputCls} value={kind} onChange={(e) => setKind(e.target.value as CreatorKind)}><option value="photographer">Fotógrafo</option><option value="leader">Líder</option></select></Field>
      <Field label="Nome público"><input className={inputCls} value={name} onChange={(e) => setName(e.target.value)} /></Field><Field label="Chave Pix opcional"><input className={inputCls} value={pix} onChange={(e) => setPix(e.target.value)} /></Field>
      <button type="submit" className={btnPrimary} disabled={!selected || !name.trim() || setCreator.isPending}>Salvar organizador</button>
    </form>
  </div>;
}
export function EventsList() {
  const [status, setStatus] = useState<EventStatus | "" | "below_min">("pending");
  const query = useAdminEvents(status === "below_min" ? "published" : status || null);
  // R06: eventos abiertos que no llegan al mínimo, para decidir si 3BUK compra participaciones.
  const events = status === "below_min" && query.data
    ? { ...query, data: query.data.filter((e) => Date.parse(e.notice_closes_at) > Date.now() && e.participants + (e.house_spots ?? 0) < e.min_participants) }
    : query;
  return <div className="space-y-4">
    <ProgramSettingsCard only="events" />
    <FilterBar title={events.data ? `${events.data.length} ${events.data.length === 1 ? "evento" : "eventos"}` : undefined}>
      <label className="text-xs font-bold text-muted-foreground">Estado<select className={inputCls} value={status} onChange={(e) => setStatus(e.target.value as EventStatus | "" | "below_min")}><option value="">Todos</option><option value="pending">Pendentes</option><option value="below_min">Abaixo do mínimo</option><option value="published">Publicados</option><option value="rejected">Rejeitados</option><option value="draft">Rascunhos</option><option value="closed_ok">Encerrados com sucesso</option><option value="closed_failed">Encerrados sem sucesso</option><option value="cancelled">Cancelados</option></select></label>
    </FilterBar>
    <ListState loading={events.isLoading} loadingText="Carregando eventos…" error={events.isError} errorText="Não foi possível carregar os eventos." onRetry={() => void events.refetch()} empty={!events.data?.length} emptyText={status === "pending" ? "Nenhum evento aguardando aprovação." : "Nenhum evento encontrado."} />
    {!!events.data?.length && <div className="grid gap-3 lg:grid-cols-2">{events.data.map((event) => <EventCard key={event.id} event={event} />)}</div>}
  </div>;
}
/** Eventos del admin: /admin/buky/eventos, /solicitacoes y /organizadores (cada uno en el menú lateral). */
export default function AdminEventos() {
  return <Routes>
    <Route index element={<EventsList />} />
    <Route path="solicitacoes" element={<CreatorRequests />} />
    <Route path="organizadores" element={<Organizers />} />
    <Route path="*" element={<Navigate to="/admin/buky/eventos" replace />} />
  </Routes>;
}
