import { useState } from "react";
import { Link, useSearchParams } from "react-router-dom";
import { ErrorBox, ScreenHeader, Spinner } from "../components/ui";
import SendToCampaignSheet, { formatCampaignDate } from "../components/SendToCampaignSheet";
import { useCampaignCurrent, useCampaignPrizes, useCampaignRanking, useCampaignResults } from "../lib/hooks";
import type { Campaign, CampaignResultPosition, CampaignResultTop, CampaignScope } from "../lib/api";

const number = (value: number) => Number(value).toLocaleString("pt-BR", { maximumFractionDigits: 2 });
export function RankingPreview({ id, scope }: { id: string; scope: CampaignScope }) {
  const query = useCampaignRanking(id, scope, 3);
  return <div className="mt-3"><h3 className="text-sm font-semibold">{scope === "city" ? "Cidade" : "Brasil"}</h3>
    {query.isLoading ? <p className="text-xs">Carregando...</p> : query.isError ? <button type="button" className="text-xs text-[var(--buky-neon)]" onClick={() => query.refetch()}>Não foi possível carregar. Tentar novamente</button> : !query.data?.items.length ? <p className="text-xs text-[var(--buky-muted)]">Ainda não há participantes.</p> : <ol className="text-sm">{query.data.items.map((item, i) => <li key={`${item.pos}-${i}`}>{item.pos}º · {item.initials}{item.nickname && ` · @${item.nickname}`} · {query.data?.final && item.score != null ? `${number(item.score)} pontos` : `${item.bukys} Bukys`}</li>)}</ol>}
  </div>;
}
export default function Campanhas() {
  const [params, setParams] = useSearchParams();
  const resultsTab = params.get("aba") === "resultados";
  const current = useCampaignCurrent();
  const [selected, setSelected] = useState<Campaign | null>(null);
  let pendingId: string | null = null;
  try { pendingId = JSON.parse(sessionStorage.getItem("buky-campaign-attempt") ?? "null")?.campaignId ?? null; } catch { /* La clave guardada no es valida. */ }
  return <main className="pb-8"><ScreenHeader title="Campanhas" />
    <div className="mx-6 mt-4 flex gap-2" role="tablist" aria-label="Campanhas">{[["atual", "Atual"], ["resultados", "Resultados"]].map(([key, label]) => <button key={key} role="tab" aria-selected={(key === "resultados") === resultsTab} onClick={() => setParams(key === "resultados" ? { aba: key } : {})} className={`rounded-full px-4 py-2 text-sm ${(key === "resultados") === resultsTab ? "bg-[var(--buky-neon)] text-black" : "border border-[var(--buky-line)]"}`}>{label}</button>)}</div>
    {resultsTab ? <Results /> : current.isLoading ? <Spinner label="Carregando" /> : current.isError || !current.data ? <ErrorBox message="Não foi possível carregar as campanhas." onRetry={() => current.refetch()} /> : <div className="mx-6 mt-5 space-y-4">
      <p className="text-sm text-[var(--buky-muted)]">{current.data.plan === "free" ? "Freemium" : "Premium"} · Saldo: {current.data.balance} Bukys · Histórico: {current.data.history_total} Bukys</p>
      <p className="text-sm text-[var(--buky-muted)]">{current.data.balance_resets_on ? `O saldo será zerado ao fim da campanha, em ${formatCampaignDate(current.data.balance_resets_on)}; seu histórico não diminui.` : "O saldo é zerado ao fim de cada campanha; seu histórico não diminui."}</p>
      {!current.data.campaigns.length && <p>Nenhuma campanha disponível agora.</p>}
      {current.data.campaigns.map((c) => <section key={c.id} className="rounded-2xl border border-[var(--buky-line)] bg-[#111] p-4"><h2 className="font-buky text-2xl">{c.name}</h2><p className="text-sm text-[var(--buky-muted)]">Envios: {formatCampaignDate(c.send_starts_on)} a {formatCampaignDate(c.send_ends_on)} · Encerramento: {formatCampaignDate(c.close_day)}</p><p className="mt-3">{c.total_sent} Bukys enviados · Constância: {c.days_done}/{c.send_days} dias</p>
        <p className="mt-2 text-xs text-[var(--buky-muted)]">Ao fechar: 100% ×1,5 · 70% ou mais ×1,3 · 50% ou mais ×1,1 · abaixo de 50% ×1. Pontuação = Bukys enviados · multiplicador.</p>
        <button type="button" className="buky-btn mt-3" disabled={c.id !== pendingId && (!c.can_send || current.data.balance < 1)} onClick={() => setSelected(c)}>{c.id === pendingId ? "Confirmar envio pendente" : c.can_send ? "Enviar Bukys" : "Envios indisponíveis"}</button>
        <RankingPreview id={c.id} scope="city" /><RankingPreview id={c.id} scope="brasil" /><Link className="mt-3 inline-block text-sm text-[var(--buky-neon)]" to={`/app/ranking?campanha=${encodeURIComponent(c.id)}`}>Ver ranking completo →</Link>
      </section>)}
      <SendToCampaignSheet campaign={selected} balance={current.data.balance} plan={current.data.plan} resetOn={current.data.balance_resets_on} onClose={() => setSelected(null)} />
    </div>}
  </main>;
}
function Position({ title, value }: { title: string; value: CampaignResultPosition | null }) { return <p className="mt-2 text-sm">{title}: {value ? `${value.pos}º · ${number(value.score)} pontos · ${value.bukys} Bukys · ${value.days_done}/${value.send_days} dias · ×${number(value.multiplier)}${value.role === "suplente" ? " · Suplente" : ""}` : "Sem participação"}</p>; }
function Top({ title, items }: { title: string; items: CampaignResultTop[] }) { return <div className="mt-3"><h3 className="text-sm font-semibold">Top 3 · {title}</h3>{items.length ? <ol className="text-sm">{items.slice(0, 3).map((item, i) => <li key={`${item.pos}-${i}`}>{item.pos}º · {item.initials}{item.nickname && ` · @${item.nickname}`} · {number(item.score)} pontos</li>)}</ol> : <p className="text-sm text-[var(--buky-muted)]">Sem resultados.</p>}</div>; }
function Results() {
  const results = useCampaignResults(); const prizes = useCampaignPrizes();
  const status: Record<string, string> = { pending: "Pendente", contacted: "Contato realizado", awaiting_response: "Aguardando resposta", confirmed: "Confirmado", delivered: "Entregue", sent: "Enviado", expired: "Prazo encerrado", passed: "Passado ao suplente" };
  return <div className="mx-6 mt-5 space-y-4"><h2 className="font-buky text-2xl">Meus prêmios</h2>
    {prizes.isLoading ? <p>Carregando...</p> : prizes.isError ? <ErrorBox message="Não foi possível carregar seus prêmios." onRetry={() => prizes.refetch()} /> : !prizes.data?.length ? <p className="text-sm text-[var(--buky-muted)]">Você ainda não tem prêmios.</p> : prizes.data.map((p) => <section key={p.result_id} className="rounded-2xl border border-[var(--buky-line)] bg-[#111] p-4">{p.prize.image_url && <img src={p.prize.image_url} alt="" className="mb-3 h-28 w-full rounded-xl object-cover" />}<h3 className="font-semibold">{p.prize.title}</h3><p className="text-sm">{p.prize.description}</p><p className="mt-2 text-sm">{p.campaign_name} · {p.plan === "free" ? "Freemium" : "Premium"} · {p.scope === "city" ? "Cidade" : "Brasil"} · {p.rank}º {p.substitute && "· Suplente"}</p><p className="text-sm">{number(p.score)} pontos · {p.days_done}/{p.send_days} dias · ×{number(p.multiplier)}</p><p className="mt-2 text-sm">Entrega: {status[p.delivery_status] ?? p.delivery_status}{p.response_deadline && ` · Responder até ${new Date(p.response_deadline).toLocaleDateString("pt-BR", { timeZone: "America/Sao_Paulo" })}`}</p></section>)}
    <h2 className="font-buky text-2xl">Resultados</h2>{results.isLoading ? <Spinner label="Carregando" /> : results.isError ? <ErrorBox message="Não foi possível carregar os resultados." onRetry={() => results.refetch()} /> : !results.data?.length ? <p className="text-sm text-[var(--buky-muted)]">Ainda não há resultados.</p> : results.data.map((r) => <section key={r.id} className="rounded-2xl border border-[var(--buky-line)] bg-[#111] p-4"><h3 className="font-semibold">{r.name} · {r.plan === "free" ? "Freemium" : "Premium"}</h3><p className="text-xs text-[var(--buky-muted)]">Encerrada em {formatCampaignDate(r.close_day)}</p><Position title="Minha posição na cidade" value={r.my_city} /><Position title="Minha posição no Brasil" value={r.my_brasil} /><Top title="Cidade" items={r.top_city} /><Top title="Brasil" items={r.top_brasil} /></section>)}
  </div>;
}
