import { Link } from "react-router-dom";
import MonthlyRankingPanel from "../components/MonthlyRankingPanel";

export default function Ranking() {
  return <main className="px-6 pb-8 pt-[calc(env(safe-area-inset-top,0px)+24px)]">
    <Link to="/app" className="text-sm text-[var(--buky-neon)]">← Início</Link>
    <h1 className="font-buky mt-4 text-4xl">Ranking mensal</h1>
    <MonthlyRankingPanel />
    <Link to="/app/campanhas?aba=resultados" className="mt-5 inline-block text-sm text-[var(--buky-muted)]">Ver histórico anterior →</Link>
  </main>;
}
