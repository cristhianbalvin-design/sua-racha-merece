import { useEffect, useState } from "react";
import { Link } from "react-router-dom";
import { useMonthlyRanking, useRankingAnnouncements, cycleIsFrozen, type MonthCycle, type MonthlyScope, type MonthlyRankingItem } from "../lib/monthlyRanking";

const number = (value: number) => Number(value).toLocaleString("pt-BR", { maximumFractionDigits: 2 });
const monthName = (date: string) => new Date(`${date.slice(0, 10)}T12:00:00Z`).toLocaleDateString("pt-BR", { month: "long", year: "numeric", timeZone: "UTC" });

export function CycleStatus({ cycle }: { cycle: MonthCycle }) {
  const [now, setNow] = useState(Date.now);
  useEffect(() => {
    const timer = window.setInterval(() => setNow(Date.now()), 1000);
    return () => window.clearInterval(timer);
  }, []);
  if (cycleIsFrozen(cycle, now)) {
    const time = new Intl.DateTimeFormat("pt-BR", { timeZone: "America/Sao_Paulo", hour: "2-digit", minute: "2-digit" }).format(new Date(cycle.resumes_at));
    return <p className="mt-3 rounded-xl border border-[#866b2d] bg-[#2a220f] p-3 text-sm text-[#ffd27a]" role="status">Ranking congelado — será retomado às {time}</p>;
  }
  const seconds = Math.max(0, Math.floor((Date.parse(cycle.closes_at) - now) / 1000));
  const days = Math.floor(seconds / 86400);
  const hours = Math.floor(seconds % 86400 / 3600);
  const minutes = Math.floor(seconds % 3600 / 60);
  const remainingSeconds = seconds % 60;
  return <p className="mt-3 text-sm text-[var(--buky-muted)]">Encerra em {days}d {String(hours).padStart(2, "0")}h {String(minutes).padStart(2, "0")}min {String(remainingSeconds).padStart(2, "0")}s</p>;
}
function Prem({ premium }: { premium: boolean }) {
  return premium ? <span className="ml-2 rounded-full bg-[var(--buky-neon)] px-1.5 py-0.5 text-[10px] font-bold text-black">PREM</span> : null;
}
function Row({ item }: { item: MonthlyRankingItem }) {
  return <li className={`flex items-center gap-3 border-b border-[var(--buky-line)] px-2 py-3 ${item.me ? "rounded-xl bg-[rgba(57,255,20,0.1)] text-[var(--buky-neon)]" : ""}`}>
    <span className="w-8 shrink-0 font-bold">{item.pos}º</span>
    {item.avatar_url ? <img src={item.avatar_url} alt="" loading="lazy" className="h-9 w-9 shrink-0 rounded-full object-cover" /> : <span className="flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-[#222]">{item.initials?.slice(0, 1) || "?"}</span>}
    <span className="min-w-0 flex-1"><span className="block truncate">{item.initials || "Atleta"}{item.nickname && ` · @${item.nickname}`}{item.me && " · Você"}<Prem premium={item.premium} /></span>
      {item.city && <span className="block truncate text-xs text-[var(--buky-muted)]">{item.city}{item.uf && ` – ${item.uf}`}</span>}</span>
    <span className="shrink-0 text-right text-sm font-semibold">{number(item.score)} pts<span className="block text-xs font-normal text-[var(--buky-muted)]">{item.bukys} Bukys</span></span>
  </li>;
}
export default function MonthlyRankingPanel() {
  const [scope, setScope] = useState<MonthlyScope>("city");
  const [limit, setLimit] = useState(30);
  const ranking = useMonthlyRanking(scope, limit);
  const announcements = useRankingAnnouncements();
  const items = ranking.data?.items ?? [];
  const announced = (announcements.data ?? []).filter((item) => item.scope === scope);
  return <section aria-label="Ranking mensal">
    <div className="mt-4 flex gap-2" role="tablist" aria-label="Abrangência do ranking">{(["city", "brazil"] as const).map((value) => <button key={value} type="button" role="tab" aria-selected={scope === value} onClick={() => { setScope(value); setLimit(30); }} className={`rounded-full px-4 py-2 text-sm ${scope === value ? "bg-[var(--buky-neon)] text-black" : "border border-[var(--buky-line)]"}`}>{value === "city" ? "Cidade" : "Brasil"}</button>)}</div>
    {ranking.isLoading ? <p className="mt-4 text-sm">Carregando ranking...</p> : ranking.isError || !ranking.data ? <div className="mt-4 text-sm">Não foi possível carregar o ranking. <button type="button" className="text-[var(--buky-neon)]" onClick={() => void ranking.refetch()}>Tentar novamente</button></div> : <>
      {scope === "city" && ranking.data.city_name && <h2 className="mt-4 text-lg font-bold">Ranking de {ranking.data.city_name}{ranking.data.city_uf && ` – ${ranking.data.city_uf}`}</h2>}
      {scope === "brazil" && <h2 className="mt-4 text-lg font-bold">Ranking do Brasil</h2>}
      <p className="mt-1 text-sm text-[var(--buky-muted)]">Ranking de {monthName(ranking.data.cycle_start)}</p>
      <CycleStatus cycle={ranking.data} />
      <p className="mt-3 text-xs text-[var(--buky-muted)]">Pontos = Bukys enviados × multiplicador de constância no mês.</p>
      {items.length ? <ol className="mt-2">{items.map((item) => <Row key={`${item.pos}-${item.me}`} item={item} />)}</ol> : <p className="mt-4 text-sm text-[var(--buky-muted)]">Ainda não há participantes neste ranking.</p>}
      {limit < 50 && ranking.data.total > 30 && ranking.data.limit >= 30 && <button type="button" onClick={() => setLimit(50)} className="mt-4 rounded-full border border-[var(--buky-line)] px-4 py-2 text-sm">Ver mais</button>}
      {limit === 50 && ranking.data.limit < 50 && <p className="mt-3 text-xs text-[var(--buky-muted)]">O limite de exibição está definido em {ranking.data.limit} posições.</p>}
    </>}
    <section className="mt-6 border-t border-[var(--buky-line)] pt-4" aria-label="Top 3 anunciado">
      <h3 className="buky-label text-[var(--buky-neon)]">Top 3 anunciado · {scope === "city" ? "Cidade" : "Brasil"}</h3>
      {announcements.isLoading ? <p className="mt-2 text-sm">Carregando resultado...</p> : announcements.isError ? <p className="mt-2 text-sm">Não foi possível carregar o resultado. <button type="button" onClick={() => void announcements.refetch()} className="text-[var(--buky-neon)]">Tentar novamente</button></p> : announced.length ? <><p className="mt-2 text-xs text-[var(--buky-muted)]">Resultado de {monthName(announced[0].cycle_start)}</p><ol className="mt-2 space-y-2">{announced.map((a) => <li key={`${a.scope}-${a.pos}`} className={`text-sm ${a.me ? "text-[var(--buky-neon)]" : ""}`}><b>{a.pos}º</b> · {a.initials || "Atleta"}{a.nickname && ` · @${a.nickname}`}{a.me && " · Você"}<Prem premium={a.premium} /> · {number(a.score)} pontos</li>)}</ol></> : <p className="mt-2 text-sm text-[var(--buky-muted)]">Nenhum resultado anunciado para este âmbito.</p>}
    </section>
    <Link to="/app/bolsa" className="mt-5 inline-block text-sm font-semibold text-[var(--buky-neon)]">Enviar Bukys →</Link>
  </section>;
}
