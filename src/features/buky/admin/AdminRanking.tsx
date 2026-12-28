import { useMemo, useState } from "react";
import { toast } from "sonner";
import { useConfirm } from "@/hooks/useConfirm";
import { Badge, btnGhost, btnPrimary, card, dt, inputCls } from "./ui";
import { usePartnerCoupons } from "./partnerCouponsApi";
import { useAdminRanking, useAdminRankingActions, useAdminRankingSearch, useRankingInvitations, useRankingTestMode, type AdminScope, type AdminUser, type InviteKind } from "./rankingApi";

const initialMonth = () => {
  const parts = new Intl.DateTimeFormat("en-US", { timeZone: "America/Sao_Paulo", year: "numeric", month: "2-digit" }).formatToParts(new Date());
  return `${parts.find((part) => part.type === "year")?.value}-${parts.find((part) => part.type === "month")?.value}`;
};
const errorMessage = (error: unknown) => {
  const message = String((error as { message?: string })?.message ?? error);
  const errors: Record<string, string> = {
    test_mode_off: "Ative o modo de teste primeiro.", already_closed: "Este ciclo já foi encerrado.", not_a_test_cycle: "Este ciclo não é um fechamento de teste.",
    kit_min_found: "O atleta precisa ter encontrado o mínimo de Bukys encontrados do Kit (Configurações → Kit 3buk).", premium_required: "O atleta precisa ser Premium.",
    no_open_edition: "Não há edição de Patrocínio 3buk aberta no momento.", premium_not_managed_or_extended: "Este Premium não foi ativado aqui ou foi prorrogado; use a gestão de pagamentos.",
    grant_too_recent: "Aguarde um minuto antes de uma nova ativação.", coupon_other_city: "O cupom físico não é da cidade do atleta.",
    coupon_unavailable: "O cupom está fora da vigência.", coupon_not_found: "O cupom ou parceiro não está ativo.",
    monthly_limit_reached: "O atleta atingiu o limite mensal deste cupom.", out_of_stock: "O cupom está sem estoque."
  };
  return Object.entries(errors).find(([key]) => message.includes(key))?.[1] ?? "Não foi possível concluir a operação. Tente novamente.";
};
async function copy(value: string) { try { await navigator.clipboard.writeText(value); toast.success("Copiado."); } catch { toast.error("Não foi possível copiar."); } }
function Contact({ value }: { value: string | null }) {
  return value ? <button type="button" className="block max-w-48 truncate text-left underline" title="Copiar" onClick={() => void copy(value)}>{value}</button> : <span>—</span>;
}
export default function AdminRanking() {
  const [scope, setScope] = useState<AdminScope>("city");
  const [cycle, setCycle] = useState(initialMonth);
  const [city, setCity] = useState("");
  const [query, setQuery] = useState("");
  const [selected, setSelected] = useState<AdminUser | null>(null);
  const [couponId, setCouponId] = useState("");
  const [note, setNote] = useState("");
  const [kind, setKind] = useState<InviteKind>("kit");
  const [confirm, dialog] = useConfirm();
  const [notifyTop3, setNotifyTop3] = useState(true);
  const [resetBalances, setResetBalances] = useState(false);
  const test = useRankingTestMode();
  const ranking = useAdminRanking(scope, cycle);
  const search = useAdminRankingSearch(query.trim());
  const invitations = useRankingInvitations(kind);
  const coupons = usePartnerCoupons();
  const actions = useAdminRankingActions();
  const rows = useMemo(() => ranking.data ?? [], [ranking.data]);
  const cityOptions = useMemo(() => Array.from(new Map(rows.filter((r) => r.city_code != null).map((r) => [r.city_code!, r.city || String(r.city_code)])).entries()).sort((a, b) => a[1].localeCompare(b[1], "pt-BR")), [rows]);
  const visible = scope === "city" && city ? rows.filter((r) => String(r.city_code) === city) : rows;
  const outside = (search.data ?? []).filter((u) => !rows.some((r) => r.user_id === u.user_id));
  const busy = actions.coupon.isPending || actions.premium.isPending || actions.invite.isPending;
  const assign = async () => {
    if (!selected || !couponId) return;
    try { const result = await actions.coupon.mutateAsync({ user: selected.user_id, coupon: couponId, note }); toast.success(result.duplicate ? "Este atleta já possui uma cópia vigente." : "Cupom atribuído."); setSelected(null); setNote(""); }
    catch (e) { toast.error(errorMessage(e)); }
  };
  const premium = async (user: AdminUser) => {
    const on = !user.premium;
    if (!await confirm({ title: on ? "Ativar Premium manual" : "Desativar Premium manual", description: on ? `Ativar 12 meses para ${user.name ?? "o atleta"}? A operação registra pagamento manual aprovado e aplica o bônus de carteira configurado.` : `Desativar a concessão manual de ${user.name ?? "o atleta"}? O bônus de carteira já creditado será mantido.`, confirmLabel: on ? "Ativar" : "Desativar" })) return;
    try { const result = await actions.premium.mutateAsync({ user: user.user_id, on }); toast.success(result.changed ? "Premium atualizado." : "O plano já estava nesse estado."); }
    catch (e) { toast.error(errorMessage(e)); }
  };
  const invite = async (user: AdminUser, inviteKind: InviteKind) => {
    if (!await confirm({ title: "Enviar convite", description: `Convidar ${user.name ?? "o atleta"} para ${inviteKind === "kit" ? "o Kit 3buk" : "o Patrocínio 3buk"}? Será criado um aviso no app e um e-mail conforme as configurações de avisos.`, confirmLabel: "Convidar" })) return;
    try { const result = await actions.invite.mutateAsync({ user: user.user_id, kind: inviteKind }); toast.success(result.created ? "Convite registrado." : "Este convite já existe."); }
    catch (e) { toast.error(errorMessage(e)); }
  };
  const testBusy = test.toggle.isPending || test.close.isPending || test.undo.isPending;
  const toggleTest = async () => {
    const on = !test.status.data?.enabled;
    if (!await confirm({ title: on ? "Ativar modo de teste" : "Desativar modo de teste", description: on ? "Permitir encerramentos de teste do ranking?" : "Desativar o modo de teste? Um fechamento de teste existente continua congelado até ser desfeito ou substituído pelo fechamento real.", confirmLabel: on ? "Ativar" : "Desativar" })) return;
    try { await test.toggle.mutateAsync(on); toast.success("Modo de teste atualizado."); } catch (e) { toast.error(errorMessage(e)); }
  };
  const closeTest = async () => {
    if (!await confirm({ title: "Encerrar ranking de teste", description: `Congelar o ranking e definir o top 3 agora? ${notifyTop3 ? "Os atletas do top 3 receberão avisos." : "Não serão enviados avisos pessoais."} ${resetBalances ? "Os saldos serão reiniciados." : "Os saldos serão mantidos."}`, confirmLabel: "Encerrar agora" })) return;
    try { const result = await test.close.mutateAsync({ notify: notifyTop3, reset: resetBalances }); toast.success(`Teste encerrado. ${result.notifications_sent} avisos enviados.`); } catch (e) { toast.error(errorMessage(e)); }
  };
  const undoTest = async () => {
    if (!test.status.data || !await confirm({ title: "Desfazer fechamento de teste", description: "Reabrir o ciclo e restaurar os saldos reiniciados? Os avisos já entregues serão mantidos.", confirmLabel: "Desfazer fechamento" })) return;
    try { await test.undo.mutateAsync(test.status.data.cycle_start); toast.success("Fechamento de teste desfeito."); } catch (e) { toast.error(errorMessage(e)); }
  };
  const rowActions = (user: AdminUser) => <div className="flex min-w-64 flex-wrap gap-1"><button type="button" className={btnGhost} disabled={busy} onClick={() => setSelected(user)}>Cupom</button><button type="button" className={btnGhost} disabled={busy} onClick={() => void premium(user)}>{user.premium ? "Premium off" : "Premium on"}</button><button type="button" className={btnGhost} disabled={busy} onClick={() => void invite(user, "kit")}>Convidar Kit</button><button type="button" className={btnGhost} disabled={busy} onClick={() => void invite(user, "patrocinio")}>Convidar Patrocínio</button></div>;
  return <div className="space-y-5">{dialog}
    <div className="flex flex-wrap items-end gap-3"><h2 className="mr-auto text-xl font-bold">Ranking mensal</h2><label className="text-xs">Ciclo<input type="month" className={inputCls} value={cycle} onChange={(e) => setCycle(e.target.value)} /></label><label className="text-xs">Âmbito<select className={inputCls} value={scope} onChange={(e) => { setScope(e.target.value as AdminScope); setCity(""); }}><option value="city">Cidade</option><option value="brazil">Brasil</option></select></label>{scope === "city" && <label className="text-xs">Cidade<select className={inputCls} value={city} onChange={(e) => setCity(e.target.value)}><option value="">Todas</option>{cityOptions.map(([code, name]) => <option key={code} value={code}>{name}</option>)}</select></label>}</div>
    <section className={`${card} space-y-3 p-4`} aria-label="Modo de teste">
      <h3 className="font-bold">Modo de teste</h3>
      {test.status.isLoading ? <p>Carregando...</p> : test.status.isError || !test.status.data ? <p className="text-destructive">Não foi possível carregar o estado. <button type="button" className="underline" onClick={() => void test.status.refetch()}>Tentar novamente</button></p> : <>
        <label className="flex items-center gap-2 text-sm"><input type="checkbox" role="switch" checked={test.status.data.enabled} disabled={testBusy} onChange={() => void toggleTest()} /> Modo de teste {test.status.data.enabled ? "ativado" : "desativado"}</label>
        <p className="text-sm">Ciclo {test.status.data.cycle_start.slice(0, 7)} · {test.status.data.closed ? (test.status.data.is_test ? "fechado em teste" : "fechado") : test.status.data.cycle_state === "open" ? "aberto" : "congelado"} · {test.status.data.participants} participantes{test.status.data.last_closed_at && ` · encerrado em ${dt(test.status.data.last_closed_at)}`}</p>
        {test.status.data.enabled && !test.status.data.closed && test.status.data.cycle_state === "open" && <div className="space-y-2"><label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={notifyTop3} onChange={(e) => setNotifyTop3(e.target.checked)} /> Enviar notificações ao top 3</label><label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={resetBalances} onChange={(e) => setResetBalances(e.target.checked)} /> Reiniciar saldos</label><button type="button" className={btnPrimary} disabled={testBusy} onClick={() => void closeTest()}>Encerrar agora e definir top 3</button></div>}
        {test.status.data.is_test && <div className="space-y-2"><h4 className="font-semibold">Top 3 do teste</h4>{test.status.data.top3.length ? <ul className="space-y-1 text-sm">{test.status.data.top3.map((item) => <li key={`${item.scope}-${item.city_code}-${item.position}`}>{item.scope === "city" ? `Cidade · ${item.city || item.city_code}` : "Brasil"} · {item.position}º · {item.alias || "Atleta"}{item.nickname && ` · @${item.nickname}`} · {Number(item.score).toLocaleString("pt-BR", { maximumFractionDigits: 2 })} pontos</li>)}</ul> : <p className="text-sm">Nenhum participante neste ciclo.</p>}{test.status.data.enabled && <button type="button" className={btnGhost} disabled={testBusy} onClick={() => void undoTest()}>Desfazer fechamento de teste</button>}</div>}
      </>}
    </section>
    <section className={`${card} overflow-x-auto`} aria-label="Tabela do ranking">{ranking.isLoading ? <p className="p-4">Carregando...</p> : ranking.isError ? <p className="p-4 text-destructive">Não foi possível carregar o ranking. <button type="button" className="underline" onClick={() => void ranking.refetch()}>Tentar novamente</button></p> : !visible.length ? <p className="p-4 text-sm">Nenhum participante neste ciclo.</p> : <table className="w-full text-left text-sm"><thead><tr>{["Posição", "Atleta", "Cidade", "Contato (copiar)", "Pontos", "Plano", "Ações"].map((h) => <th key={h} className="p-3">{h}</th>)}</tr></thead><tbody>{visible.map((r) => <tr key={r.user_id} className={`border-t border-border ${r.top3 ? "bg-primary/10" : ""}`}><td className="p-3 font-bold">{r.pos}º {r.top3 && <Badge tone="green">TOP 3</Badge>}</td><td className="p-3">{r.name || "—"}{r.nickname && <span className="block text-xs text-muted-foreground">@{r.nickname}</span>}</td><td className="p-3">{r.city || "—"}</td><td className="p-3 text-xs"><Contact value={r.email} /><Contact value={r.phone} /></td><td className="p-3">{Number(r.score).toLocaleString("pt-BR", { maximumFractionDigits: 2 })}</td><td className="p-3">{r.premium ? <Badge tone="green">PREM</Badge> : "Freemium"}</td><td className="p-3">{rowActions(r)}</td></tr>)}</tbody></table>}</section>
    <section className={`${card} space-y-3 p-4`}><h3 className="font-bold">Atribuir cupom</h3><p className="text-sm text-muted-foreground">Selecione um atleta no ranking ou pesquise alguém fora dele.</p><input className={inputCls} placeholder="Buscar por nome, apelido, e-mail ou telefone" value={query} onChange={(e) => setQuery(e.target.value)} />{search.isFetching && <p className="text-sm">Buscando...</p>}{search.isError && <p className="text-sm text-destructive">Não foi possível buscar usuários.</p>}{query.trim().length >= 2 && search.isSuccess && !outside.length && <p className="text-sm">Nenhum usuário fora do ranking encontrado.</p>}{outside.map((u) => <div key={u.user_id} className="flex flex-wrap items-center gap-2 border-t border-border pt-2 text-sm"><span className="mr-auto">{u.name || "—"} {u.nickname && `· @${u.nickname}`} · {u.city || "—"} · {u.email || "—"}</span>{rowActions(u)}</div>)}
      <p className="text-sm">Atleta selecionado: <strong>{selected?.name ?? "nenhum"}</strong></p><select className={inputCls} value={couponId} onChange={(e) => setCouponId(e.target.value)}><option value="">Selecione um cupom ativo</option>{coupons.data?.filter((c) => c.active).map((c) => <option key={c.id} value={c.id}>{c.sponsor_name} · {c.title}</option>)}</select>{coupons.isError && <p className="text-sm text-destructive">Não foi possível carregar os cupons.</p>}<input className={inputCls} placeholder="Observação interna (opcional)" value={note} onChange={(e) => setNote(e.target.value)} /><button type="button" className={btnPrimary} disabled={!selected || !couponId || busy} onClick={() => void assign()}>Atribuir cupom</button>
    </section>
    <section className={`${card} space-y-3 p-4`}><div className="flex flex-wrap items-center gap-3"><h3 className="mr-auto font-bold">Convidados</h3><select aria-label="Tipo de convite" className={`${inputCls} max-w-52`} value={kind} onChange={(e) => setKind(e.target.value as InviteKind)}><option value="kit">Kit 3buk</option><option value="patrocinio">Patrocínio 3buk</option></select></div>{invitations.isLoading ? <p>Carregando...</p> : invitations.isError ? <p className="text-destructive">Não foi possível carregar os convites.</p> : !invitations.data?.length ? <p className="text-sm">Nenhum convite registrado.</p> : <div className="overflow-x-auto"><table className="w-full text-left text-sm"><thead><tr>{["Atleta", "Contato (copiar)", "Ciclo / edição", "Convidado em"].map((h) => <th key={h} className="p-2">{h}</th>)}</tr></thead><tbody>{invitations.data.map((i) => <tr className="border-t border-border" key={`${i.user_id}-${i.invited_at}`}><td className="p-2">{i.name || "—"}{i.nickname && ` · @${i.nickname}`}</td><td className="p-2 text-xs"><Contact value={i.email} /><Contact value={i.phone} /></td><td className="p-2">{i.edition_name ?? i.cycle_start?.slice(0, 7)}</td><td className="p-2">{dt(i.invited_at)}</td></tr>)}</tbody></table></div>}</section>
  </div>;
}
