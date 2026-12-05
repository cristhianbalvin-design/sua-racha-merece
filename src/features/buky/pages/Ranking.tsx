import { useState } from "react";
import { Link, useSearchParams } from "react-router-dom";
import { useCampaignCurrent, useCampaignRanking } from "../lib/hooks";
import { ErrorBox, Spinner } from "../components/ui";
import type { CampaignScope } from "../lib/api";

export default function Ranking() {
  const [params] = useSearchParams(); const [chosen, setChosen] = useState(params.get("campanha") ?? "");
  const [scope, setScope] = useState<CampaignScope>("city"); const [offset, setOffset] = useState(0);
  const current = useCampaignCurrent(); const id = chosen || current.data?.campaigns[0]?.id;
  const ranking = useCampaignRanking(id, scope, 25, offset); const data = ranking.data;
  const fmt = (n: number) => Number(n).toLocaleString("pt-BR", { maximumFractionDigits: 2 });
  return <main className="px-6 pb-8 pt-[calc(env(safe-area-inset-top,0px)+24px)]"><Link to="/app/campanhas" className="text-sm text-[var(--buky-neon)]">← Campanhas</Link><h1 className="font-buky mt-4 text-4xl">Ranking</h1>
    {current.isLoading ? <Spinner label="Carregando" /> : current.isError ? <ErrorBox message="Não foi possível carregar as campanhas." onRetry={() => current.refetch()} /> : <><p className="mt-2 text-sm">{current.data?.plan === "free" ? "Freemium" : "Premium"}</p>
    {current.data?.campaigns.length ? <label className="mt-4 block text-sm">Campanha<select value={id ?? ""} onChange={(e) => { setChosen(e.target.value); setOffset(0); }} className="mt-1 block w-full rounded-xl border border-[var(--buky-line)] bg-[#111] p-3">{current.data.campaigns.map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}</select></label> : <p className="mt-4">Nenhuma campanha disponível.</p>}
    <div className="mt-4 flex gap-2" role="tablist" aria-label="Âmbito do ranking">{(["city", "brasil"] as const).map((s) => <button key={s} role="tab" aria-selected={scope === s} onClick={() => { setScope(s); setOffset(0); }} className={`rounded-full px-4 py-2 text-sm ${scope === s ? "bg-[var(--buky-neon)] text-black" : "border border-[var(--buky-line)]"}`}>{s === "city" ? "Cidade" : "Brasil"}</button>)}</div>
    {id && (ranking.isLoading ? <Spinner label="Carregando" /> : ranking.isError ? <ErrorBox message="Não foi possível carregar o ranking." onRetry={() => ranking.refetch()} /> : data && <><p className="mt-4 text-sm text-[var(--buky-muted)]">{data.final ? "Resultado final · pontuação" : "Em andamento · Bukys enviados. A pontuação será revelada no encerramento."}</p>
    {data.items.length ? <ol className="mt-4 divide-y divide-[var(--buky-line)]">{data.items.map((r, i) => <li key={`${r.pos}-${i}`} className={`flex items-center gap-3 py-3 ${r.me ? "text-[var(--buky-neon)]" : ""}`}><span className="w-8 font-bold">{r.pos}º</span><span className="min-w-0 flex-1 truncate">{r.initials}{r.nickname && ` · @${r.nickname}`}{r.me && " · Você"}</span><b>{data.final && r.score != null ? `${fmt(r.score)} pontos` : `${r.bukys} Bukys`}</b></li>)}</ol> : <p className="mt-4">Ainda não há participantes.</p>}
    {data.me && <p className="mt-3 rounded-xl bg-[#111] p-3">Sua posição: {data.me.pos}º · {data.me.bukys} Bukys · Constância: {data.me.days_done}/{data.me.send_days} dias{data.final && data.me.score != null && ` · ${fmt(data.me.score)} pontos · ×${fmt(data.me.multiplier ?? 1)}`}</p>}
    <div className="mt-4 flex gap-3">{offset > 0 && <button className="rounded-full border px-4 py-2" onClick={() => setOffset(Math.max(0, offset - 25))}>Anterior</button>}{offset + data.items.length < data.total && <button className="rounded-full border px-4 py-2" onClick={() => setOffset(offset + 25)}>Próxima</button>}</div></>)}
    </>}</main>;
}
