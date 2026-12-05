import { useState, type FormEvent } from "react";
import { ChevronLeft, Save, Trash2 } from "lucide-react";
import { toast } from "sonner";
import { useConfirm } from "@/hooks/useConfirm";
import { pt } from "../i18n";
import { Badge, btnDanger, btnGhost, btnPrimary, card, dt, Field, inputCls } from "./ui";
import { useAdminCampaigns, useAdminCampaignPrizes, useAdminCampaignResults, useCampaignActions, useCampaignDefinitions, type AdminCampaign, type CampaignPrize, type CampaignScope, type PrizeRank } from "./campaignApi";
import { validateCampaignForm, type CampaignForm } from "./campaignForm";

const statusLabels: Record<AdminCampaign["status"], string> = { scheduled: "Programada", open: "Aberta", closing: "Em fechamento", closed: "Fechada" };
const deliveryLabels = { pending: "Pendente", contacted: "Contatado", delivered: "Entregue", forfeited: "Desistiu" } as const;
const date = (value: string | null) => value ? (value.includes("T") ? dt(value) : value.split("-").reverse().join("/")) : "—";
function errorText(error: unknown): string {
  const message = typeof error === "object" && error !== null && "message" in error ? String(error.message) : String(error);
  const match = Object.entries(pt.adminCampanhas.erros).find(([code]) => message.includes(code));
  return match?.[1] ?? "Não foi possível concluir a operação. Tente novamente.";
}
function missingPrizesRpc(error: unknown): boolean {
  return typeof error === "object" && error !== null && "code" in error && (error.code === "PGRST202" || error.code === "42883");
}

export default function AdminCampanhas() {
  const [month, setMonth] = useState("");
  const [selected, setSelected] = useState<string | null>(null);
  const campaigns = useAdminCampaigns(month ? `${month}-01` : null);
  const campaign = campaigns.data?.find((item) => item.id === selected);
  if (campaign) return <CampaignDetail key={campaign.id} campaign={campaign} onBack={() => setSelected(null)} />;
  return <div className="space-y-4">
    <div className={`${card} p-4`}><div className="max-w-xs"><Field label="Mês"><input type="month" className={inputCls} value={month} onChange={(e) => { setMonth(e.target.value); setSelected(null); }} /></Field></div></div>
    <CampaignDefinitions campaigns={campaigns.data ?? []} />
    {campaigns.isLoading && <p className="text-sm text-muted-foreground">Carregando campanhas…</p>}
    {campaigns.isError && <p className="text-sm text-destructive">{errorText(campaigns.error)}</p>}
    {campaigns.isSuccess && campaigns.data.length === 0 && <p className="text-sm text-muted-foreground">Nenhuma campanha encontrada.</p>}
    {(["free", "premium"] as const).map((plan) => {
      const items = campaigns.data?.filter((item) => item.plan === plan) ?? [];
      if (!items.length) return null;
      return <section key={plan} className={`${card} overflow-hidden`}><h2 className="p-4 text-sm font-bold">{plan === "free" ? "Freemium" : "Premium"}</h2>
        <div className="overflow-x-auto"><table className="w-full text-left text-xs"><thead className="bg-muted text-muted-foreground"><tr>{["Campanha", "Estado", "Envio", "Fechamento", "Participantes", "Bukys enviados", "Prêmios", ""].map((s, i) => <th key={i} className="px-3 py-2">{s}</th>)}</tr></thead><tbody>
          {items.map((c) => <tr key={c.id} className="border-t border-border"><td className="px-3 py-3 font-bold">{c.name} <span className="text-muted-foreground">{c.code}</span> {c.is_test && <Badge tone="yellow">Teste</Badge>}</td><td className="px-3 py-3"><Badge>{statusLabels[c.status]}</Badge>{c.published_at && <Badge tone="green">Publicada</Badge>}</td><td className="px-3 py-3">{date(c.send_starts_on)} ? {date(c.send_ends_on)}</td><td className="px-3 py-3">{date(c.close_day)}</td><td className="px-3 py-3">{c.participants}</td><td className="px-3 py-3">{c.bukys_sent}</td><td className="px-3 py-3">{c.prizes}</td><td className="px-3 py-3"><button type="button" className={btnGhost} onClick={() => setSelected(c.id)}>Detalhes</button></td></tr>)}
        </tbody></table></div></section>;
    })}
  </div>;
}

function CampaignDefinitions({ campaigns }: { campaigns: AdminCampaign[] }) {
  const actions = useCampaignDefinitions();
  const [confirm, dialog] = useConfirm();
  const [editing, setEditing] = useState<string | null>(null);
  const [form, setForm] = useState<CampaignForm>({ name: "", startsOn: "", endsOn: "", responseDays: "" });
  const groups = Array.from(new Set(campaigns.map((c) => c.code))).map((code) => campaigns.filter((c) => c.code === code));
  const reset = () => { setEditing(null); setForm({ name: "", startsOn: "", endsOn: "", responseDays: "" }); };
  const current = groups.find((g) => g[0].code === editing);
  const hasParticipants = current?.some((c) => c.participants > 0) ?? false;
  const busy = actions.define.isPending || actions.update.isPending || actions.cancel.isPending;
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    const problem = validateCampaignForm(form);
    if (problem) { toast.error(problem === "invalid_response_days" ? "Informe um prazo válido em dias." : errorText(problem)); return; }
    const value = { name: form.name.trim(), startsOn: form.startsOn, endsOn: form.endsOn, responseDays: form.responseDays ? Number(form.responseDays) : null };
    try { if (editing) await actions.update.mutateAsync({ ...value, code: editing }); else await actions.define.mutateAsync(value); reset(); toast.success("Campanha salva."); } catch (error) { toast.error(errorText(error)); }
  };
  return <section className={`${card} space-y-3 p-4`}>
    {dialog}<h2 className="font-bold">{editing ? "Editar campanha" : "Nova campanha"}</h2>
    <p className="text-sm text-muted-foreground">Campanhas automáticas de 15 dias são criadas por padrão; uma campanha definida aqui substitui as automáticas que ainda não abriram.</p>
    <form onSubmit={(e) => void submit(e)} className="grid gap-3 md:grid-cols-2">
      <Field label="Nome"><input className={inputCls} value={form.name} onChange={(e) => setForm({ ...form, name: e.target.value })} /></Field>
      <Field label="Início"><input type="date" className={inputCls} disabled={hasParticipants} value={form.startsOn} onChange={(e) => setForm({ ...form, startsOn: e.target.value })} /></Field>
      <Field label="Fim"><input type="date" className={inputCls} disabled={hasParticipants} value={form.endsOn} onChange={(e) => setForm({ ...form, endsOn: e.target.value })} /></Field>
      <Field label="Prazo de resposta do ganhador em dias (vazio = padrão das configurações)"><input type="number" min="1" className={inputCls} value={form.responseDays} onChange={(e) => setForm({ ...form, responseDays: e.target.value })} /></Field>
      <div className="flex gap-2"><button className={btnPrimary} disabled={busy}>{editing ? "Salvar" : "Criar"}</button>{editing && <button type="button" className={btnGhost} onClick={reset}>Cancelar edição</button>}</div>
    </form>
    {groups.map((group) => { const c = group[0]; const participants = group.some((item) => item.participants > 0); return <div key={c.code} className="flex flex-wrap items-center justify-between gap-2 border-t border-border pt-3"><span>{c.name} · {c.code}</span><div className="flex gap-2"><button type="button" className={btnGhost} disabled={busy} onClick={() => { setEditing(c.code); setForm({ name: c.name, startsOn: c.send_starts_on, endsOn: c.send_ends_on, responseDays: c.response_days?.toString() ?? "" }); }}>Editar</button><button type="button" className={btnDanger} disabled={busy || participants} onClick={() => void (async () => { if (!await confirm({ title: "Cancelar campanha", description: `Deseja cancelar ${c.name}?`, confirmLabel: "Cancelar campanha", destructive: true })) return; try { await actions.cancel.mutateAsync(c.code); if (editing === c.code) reset(); toast.success("Campanha cancelada."); } catch (error) { toast.error(errorText(error)); } })()}>Cancelar</button></div></div>; })}
  </section>;
}

function CampaignDetail({ campaign, onBack }: { campaign: AdminCampaign; onBack: () => void }) {
  const prizes = useAdminCampaignPrizes(campaign.id);
  const results = useAdminCampaignResults(campaign.id);
  const actions = useCampaignActions(campaign.id);
  const [confirm, dialog] = useConfirm();
  const [editing, setEditing] = useState<CampaignPrize | null>(null);
  const [sha, setSha] = useState<string | null>(null);
  const published = !!campaign.published_at;
  const run = async (operation: () => Promise<void>) => { try { await operation(); } catch (error) { toast.error(errorText(error)); } };
  return <div className="space-y-4">
    {dialog}
    <button type="button" className={btnGhost} onClick={onBack}><ChevronLeft size={14} /> Voltar</button>
    <section className={`${card} space-y-3 p-4`}><h2 className="text-lg font-bold">{campaign.name} <Badge>{campaign.plan === "free" ? "Freemium" : "Premium"}</Badge> {campaign.is_test && <Badge tone="yellow">Teste</Badge>}</h2>
      <p className="text-sm text-muted-foreground">{statusLabels[campaign.status]} ? Envio: {date(campaign.send_starts_on)} ? {date(campaign.send_ends_on)} ? Fechamento: {date(campaign.close_day)} ? {campaign.participants} participantes ? {campaign.bukys_sent} Bukys ? {campaign.prizes} prêmios</p>
      {published && <p className="text-sm font-bold text-primary">Publicada em {dt(campaign.published_at)}</p>}
      <div className="flex flex-wrap gap-2"><button type="button" className={btnPrimary} disabled={actions.close.isPending || published} onClick={() => void run(async () => { if (!await confirm({ title: "Fechar e calcular", description: "Deseja forçar o fechamento e calcular os resultados desta campanha?", confirmLabel: "Fechar e calcular" })) return; const result = await actions.close.mutateAsync(); setSha(result.sha256); toast.success(result.duplicate ? "Campanha já estava fechada." : "Campanha fechada e resultados calculados."); })}>Fechar e calcular</button>
      <button type="button" className={btnPrimary} disabled={campaign.status !== "closed" || published || actions.publish.isPending} onClick={() => void run(async () => { if (!await confirm({ title: "Publicar resultados", description: "Deseja publicar os resultados desta campanha? Os prêmios não poderão mais ser alterados.", confirmLabel: "Publicar" })) return; const result = await actions.publish.mutateAsync(); toast.success(result.duplicate ? "Resultados já estavam publicados." : `Resultados publicados: ${result.winners} vencedores.`); })}>Publicar resultados</button></div>
      {(sha || campaign.sha256) && <p className="break-all text-xs text-muted-foreground">SHA-256: {sha || campaign.sha256}</p>}
    </section>
    <section className={`${card} space-y-4 p-4`}><h3 className="font-bold">Prêmios ({campaign.prizes})</h3>
      {published && <p className="text-sm text-muted-foreground">Os prêmios estão bloqueados após a publicação.</p>}
      {prizes.isLoading && <p className="text-sm text-muted-foreground">Carregando prêmios…</p>}
      {prizes.isError && <p className="text-sm text-destructive">{missingPrizesRpc(prizes.error) ? "A lista de prêmios ainda não está disponível. O total aparece acima; ao salvar, um prêmio existente no mesmo âmbito e posição pode ser substituído." : errorText(prizes.error)}</p>}
      {prizes.isSuccess && prizes.data.length === 0 && <p className="text-sm text-muted-foreground">Nenhum prêmio cadastrado.</p>}
      {prizes.data && prizes.data.length > 0 && <div className="overflow-x-auto"><table className="w-full text-left text-xs"><thead className="bg-muted"><tr>{["âmbito", "Posição", "Prêmio", "Tipo", ""].map((s, i) => <th className="px-3 py-2" key={i}>{s}</th>)}</tr></thead><tbody>{prizes.data.map((p) => <tr className="border-t border-border" key={p.id}><td className="px-3 py-2">{p.scope === "brasil" ? "Brasil" : `Cidade ${p.city_code}`}</td><td className="px-3 py-2">{p.rank}?</td><td className="px-3 py-2">{p.title}</td><td className="px-3 py-2">{p.kind === "physical" ? "Físico" : "Virtual"}</td><td className="flex gap-2 px-3 py-2"><button type="button" className={btnGhost} disabled={published} onClick={() => setEditing(p)}>Editar</button><button type="button" className={btnDanger} disabled={published || actions.remove.isPending} onClick={() => void run(async () => { if (!await confirm({ title: "Excluir prêmio", description: `Deseja excluir ${p.title}?`, confirmLabel: "Excluir", destructive: true })) return; const deleted = await actions.remove.mutateAsync(p.id); if (!deleted) throw new Error("delete_failed"); if (editing?.id === p.id) setEditing(null); toast.success("Prêmio excluído."); })}><Trash2 size={14} /> Excluir</button></td></tr>)}</tbody></table></div>}
      {!published && <PrizeForm key={editing?.id ?? "new"} campaignId={campaign.id} prize={editing} pending={actions.save.isPending} onCancel={() => setEditing(null)} onSave={(input) => void run(async () => { await actions.save.mutateAsync(input); setEditing(null); toast.success("Prêmio salvo."); })} />}
    </section>
    <section className={`${card} space-y-3 p-4`}><h3 className="font-bold">Resultados</h3>
      {results.isLoading && <p className="text-sm text-muted-foreground">Carregando resultados…</p>}
      {results.isError && <p className="text-sm text-destructive">{errorText(results.error)}</p>}
      {results.isSuccess && results.data.filter((r) => r.role !== "participante").length === 0 && <p className="text-sm text-muted-foreground">Nenhum titular ou suplente encontrado.</p>}
      {results.data && results.data.some((r) => r.role !== "participante") && <div className="overflow-x-auto"><table className="w-full text-left text-xs"><thead className="bg-muted"><tr>{["âmbito", "Posição / função", "Pontuação", "Multiplicador", "Constância", "Contato", "Entrega", "Prazo", ""].map((s, i) => <th key={i} className="px-3 py-2">{s}</th>)}</tr></thead><tbody>{results.data.filter((r) => r.role !== "participante").map((r) => <tr key={r.result_id} className="border-t border-border"><td className="px-3 py-2">{r.scope === "brasil" ? "Brasil" : `Cidade ${r.city_code}`}</td><td className="px-3 py-2">{r.position}? ? {r.role === "titular" ? "Titular" : "Suplente"}{r.takes_rank != null && ` · prêmio ${r.takes_rank}º`}</td><td className="px-3 py-2">{r.score}</td><td className="px-3 py-2">{r.multiplier}</td><td className="px-3 py-2">{r.days_done}/{r.send_days}</td><td className="px-3 py-2">{r.name || r.nickname || "—"}{r.name && r.nickname && ` (${r.nickname})`}<br />{r.email || "—"}<br />{r.phone || "—"}</td><td className="px-3 py-2">{deliveryLabels[r.delivery_status]}</td><td className="px-3 py-2">{date(r.response_deadline)}</td><td className="px-3 py-2">{r.delivery_status === "pending" && <button type="button" className={btnGhost} disabled={!published || actions.pass.isPending} onClick={() => void run(async () => { if (!await confirm({ title: "Passar para o suplente", description: `Deseja passar o prêmio de ${r.name || r.nickname || "este vencedor"} para o próximo suplente?`, confirmLabel: "Passar prêmio" })) return; const result = await actions.pass.mutateAsync(r.result_id); if (!result.passed) throw new Error("pass_failed"); toast.success("Prêmio passado para o suplente."); })}>Passar para o suplente</button>}</td></tr>)}</tbody></table></div>}
    </section>
  </div>;
}

function PrizeForm({ campaignId, prize, pending, onSave, onCancel }: { campaignId: string; prize: CampaignPrize | null; pending: boolean; onSave: (input: import("./campaignApi").PrizeInput) => void; onCancel: () => void }) {
  const [scope, setScope] = useState<CampaignScope>(prize?.scope ?? "brasil");
  const [city, setCity] = useState(prize?.city_code?.toString() ?? "");
  const [rank, setRank] = useState<PrizeRank>(prize?.rank ?? 1);
  const [title, setTitle] = useState(prize?.title ?? "");
  const [description, setDescription] = useState(prize?.description ?? "");
  const [kind, setKind] = useState<"physical" | "virtual">(prize?.kind ?? "physical");
  const [image, setImage] = useState(prize?.image_url ?? "");
  const submit = (e: FormEvent) => { e.preventDefault(); if (!title.trim()) { toast.error(pt.adminCampanhas.erros.title_required); return; } if (scope === "city" && (!/^\d+$/.test(city) || !Number.isSafeInteger(Number(city)) || Number(city) < 1 || Number(city) > 2147483647)) { toast.error(pt.adminCampanhas.erros.invalid_scope); return; } onSave({ campaign_id: campaignId, scope, city_code: scope === "city" ? Number(city) : null, rank, title: title.trim(), description: description.trim(), kind, image_url: image.trim() || null }); };
  return <form onSubmit={submit} className="grid gap-3 rounded-xl bg-muted/40 p-4 md:grid-cols-3"><h4 className="font-bold md:col-span-3">{prize ? "Editar prêmio" : "Cadastrar prêmio"}</h4>
    <Field label="âmbito"><select className={inputCls} value={scope} disabled={!!prize} onChange={(e) => setScope(e.target.value as CampaignScope)}><option value="brasil">Brasil</option><option value="city">Cidade</option></select></Field>
    {scope === "city" && <Field label="Código da cidade"><input className={inputCls} inputMode="numeric" required value={city} disabled={!!prize} onChange={(e) => setCity(e.target.value)} /></Field>}
    <Field label="Posição"><select className={inputCls} value={rank} disabled={!!prize} onChange={(e) => setRank(Number(e.target.value) as PrizeRank)}><option value={1}>1º</option><option value={2}>2º</option><option value={3}>3º</option></select></Field>
    <Field label="Título"><input className={inputCls} required value={title} onChange={(e) => setTitle(e.target.value)} /></Field>
    <Field label="Tipo"><select className={inputCls} value={kind} onChange={(e) => setKind(e.target.value as "physical" | "virtual")}><option value="physical">Físico</option><option value="virtual">Virtual</option></select></Field>
    <Field label="URL da imagem"><input className={inputCls} type="url" value={image} onChange={(e) => setImage(e.target.value)} /></Field>
    <div className="md:col-span-3"><Field label="Descrição"><textarea className={inputCls} value={description} onChange={(e) => setDescription(e.target.value)} /></Field></div>
    <div className="flex gap-2 md:col-span-3"><button className={btnPrimary} type="submit" disabled={pending}><Save size={14} /> Salvar prêmio</button>{prize && <button className={btnGhost} type="button" onClick={onCancel}>Cancelar edição</button>}</div>
  </form>;
}
