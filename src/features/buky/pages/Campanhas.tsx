import { Link } from "react-router-dom";
import { ErrorBox, ScreenHeader, Spinner } from "../components/ui";
import { useCampaignPrizes, useCampaignResults } from "../lib/hooks";
import type { CampaignResultPosition, CampaignResultTop } from "../lib/api";

const number = (value: number) => Number(value).toLocaleString("pt-BR", { maximumFractionDigits: 2 });
const date = (value: string) => new Date(`${value.slice(0, 10)}T12:00:00Z`).toLocaleDateString("pt-BR", { timeZone: "UTC" });
function Position({ title, value }: { title: string; value: CampaignResultPosition | null }) {
  return <p className="mt-2 text-sm">{title}: {value ? `${value.pos}º · ${number(value.score)} pontos · ${value.bukys} Bukys · ${value.days_done}/${value.send_days} dias · ×${number(value.multiplier)}` : "Sem participação"}</p>;
}
function Top({ title, items }: { title: string; items: CampaignResultTop[] }) {
  return <div className="mt-3"><h3 className="text-sm font-semibold">Top 3 · {title}</h3>{items.length ? <ol className="text-sm">{items.slice(0, 3).map((item, i) => <li key={`${item.pos}-${i}`}>{item.pos}º · {item.initials}{item.nickname && ` · @${item.nickname}`} · {number(item.score)} pontos</li>)}</ol> : <p className="text-sm text-[var(--buky-muted)]">Sem resultados.</p>}</div>;
}
// A rota antiga continua acessível apenas como histórico; os envios atuais vão para o ranking.
export default function Campanhas() {
  const results = useCampaignResults();
  const prizes = useCampaignPrizes();
  const status: Record<string, string> = { pending: "Pendente", contacted: "Contato realizado", awaiting_response: "Aguardando resposta", confirmed: "Confirmado", delivered: "Entregue", sent: "Enviado", expired: "Prazo encerrado", passed: "Encerrado" };
  return <main className="pb-8"><ScreenHeader title="Histórico" /><div className="mx-6 mt-5 space-y-4">
    <p className="text-sm text-[var(--buky-muted)]">Resultados e registros de campanhas anteriores.</p>
    <Link className="buky-btn" to="/app/ranking">Ver ranking mensal</Link>
    <h2 className="font-buky text-2xl">Registros anteriores</h2>
    {prizes.isLoading ? <p>Carregando...</p> : prizes.isError ? <ErrorBox message="Não foi possível carregar seus registros." onRetry={() => void prizes.refetch()} /> : !prizes.data?.length ? <p className="text-sm text-[var(--buky-muted)]">Nenhum registro anterior.</p> : prizes.data.map((p) => <section key={p.result_id} className="rounded-2xl border border-[var(--buky-line)] bg-[#111] p-4">{p.prize.image_url && <img src={p.prize.image_url} alt="" className="mb-3 h-28 w-full rounded-xl object-cover" />}<h3 className="font-semibold">{p.prize.title}</h3><p className="text-sm">{p.prize.description}</p><p className="mt-2 text-sm">{p.campaign_name} · {p.scope === "city" ? "Cidade" : "Brasil"}</p><p className="text-sm">Entrega: {status[p.delivery_status] ?? p.delivery_status}{p.response_deadline && ` · Responder até ${new Date(p.response_deadline).toLocaleDateString("pt-BR", { timeZone: "America/Sao_Paulo" })}`}</p></section>)}
    <h2 className="font-buky text-2xl">Resultados anteriores</h2>
    {results.isLoading ? <Spinner label="Carregando" /> : results.isError ? <ErrorBox message="Não foi possível carregar os resultados." onRetry={() => void results.refetch()} /> : !results.data?.length ? <p className="text-sm text-[var(--buky-muted)]">Ainda não há resultados anteriores.</p> : results.data.map((r) => <section key={r.id} className="rounded-2xl border border-[var(--buky-line)] bg-[#111] p-4"><h3 className="font-semibold">{r.name} · {r.plan === "free" ? "Freemium" : "Premium"}</h3><p className="text-xs text-[var(--buky-muted)]">Encerrada em {date(r.close_day)}</p><Position title="Minha posição na cidade" value={r.my_city} /><Position title="Minha posição no Brasil" value={r.my_brasil} /><Top title="Cidade" items={r.top_city} /><Top title="Brasil" items={r.top_brasil} /></section>)}
  </div></main>;
}
