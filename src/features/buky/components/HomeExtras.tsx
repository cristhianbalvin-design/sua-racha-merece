import { Link } from "react-router-dom";
import { Trophy } from "lucide-react";
import { pt } from "../i18n";
import { useSponsorshipWinners } from "../lib/hooks";
import MonthlyRankingPanel from "./MonthlyRankingPanel";
import type { SponsorWinner } from "../lib/api";

const I = pt.inicio;

export default function HomeExtras() {
  const { data: winners = [] } = useSponsorshipWinners();

  return (
    <div className="space-y-7 pt-2">
      {winners.length > 0 && (
        <details className="px-6" aria-label={I.ganhadores}>
          <summary className="buky-label cursor-pointer text-[var(--buky-neon)]">{I.ganhadores}</summary>
          <section aria-label={I.ganhadores}>
            <p className="mt-2 text-[12px] text-[var(--buky-muted)]">{I.ganhadoresSub}</p>
            <ul className="mt-3 flex snap-x snap-mandatory gap-3 overflow-x-auto pb-1 [scrollbar-width:none]">
              {winners.map((w, i) => (
                <WinnerCard key={`${w.name}-${i}`} w={w} />
              ))}
            </ul>
          </section>
        </details>
      )}

      <section className="mx-6 rounded-2xl border border-[var(--buky-line)] bg-[#111] p-4">
        <h2 className="buky-label text-[var(--buky-neon)]">Ranking mensal</h2>
        <MonthlyRankingPanel />
        <Link to="/app/ranking" className="mt-3 inline-block text-sm font-semibold text-[var(--buky-neon)]">{pt.ranking.verCompleto}</Link>
      </section>
    </div>
  );
}

function WinnerCard({ w }: { w: SponsorWinner }) {
  return (
    <li className="w-[80%] max-w-[340px] shrink-0 snap-start overflow-hidden rounded-[20px] border border-[var(--buky-line)] bg-[#111]">
      <div className="relative aspect-[4/3] overflow-hidden bg-[#1a1a1a]">
        {w.avatar_url ? (
          <>
            <img src={w.avatar_url} alt="" aria-hidden="true" className="absolute inset-0 h-full w-full scale-110 object-cover opacity-40 blur-lg" />
            <img src={w.avatar_url} alt="" loading="lazy" className="relative h-full w-full object-contain" />
          </>
        ) : (
          <span className="flex h-full items-center justify-center text-[var(--buky-neon)]">
            <Trophy size={40} />
          </span>
        )}
        <span className="absolute left-3 top-3 flex items-center gap-1 rounded-full bg-[var(--buky-neon)] px-2 py-0.5 text-[11px] font-bold text-[#050505]">
          <Trophy size={12} /> {w.campaign}
        </span>
      </div>
      <div className="p-3">
        <p className="truncate text-[16px] font-semibold">{w.name}</p>
        {w.city && <p className="truncate text-[12px] text-[#cfcfcf]">{w.city}</p>}
      </div>
    </li>
  );
}
