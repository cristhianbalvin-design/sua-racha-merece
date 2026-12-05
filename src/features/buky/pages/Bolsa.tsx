import { Link } from "react-router-dom";
import { ChevronRight, Gift } from "lucide-react";
import mascote from "../assets/buky-mascote.webp";
import { pt } from "../i18n";
import { ScreenHeader, Spinner, ErrorBox } from "../components/ui";
import ProgressGoals from "../components/ProgressGoals";
import { useCampaignCurrent, useSummary } from "../lib/hooks";

export default function Bolsa() {
  const { data: s, isLoading, isError, refetch } = useSummary();
  const campaigns = useCampaignCurrent();
  if (isLoading) return <Spinner label={pt.comum.carregando} />;
  if (isError || !s) return <ErrorBox message={pt.comum.erro} onRetry={() => refetch()} />;
  const today = new Intl.DateTimeFormat("en-CA", { timeZone: "America/Sao_Paulo", year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date());
  const active = campaigns.data?.campaigns.filter((c) => c.send_starts_on <= today && c.send_ends_on >= today) ?? [];
  const remaining = (end: string) => Math.max(0, Math.round((Date.parse(`${end}T00:00:00Z`) - Date.parse(`${today}T00:00:00Z`)) / 86400000));
  return (
    <div className="pb-4">
      <ScreenHeader title={pt.bolsa.titulo} />
    <div className="flex min-h-[155px] items-center justify-between gap-4 px-7"><div><p className="buky-label text-[var(--buky-neon)]">{pt.bolsa.saldo}</p><p className="font-buky-xcond text-[clamp(68px,22vw,90px)] leading-none">{campaigns.data?.balance ?? s.balance}</p><p className="text-[11px] font-bold tracking-[0.2em] text-[var(--buky-muted)]">BUKYS</p></div><img src={mascote} alt="Buky" className="h-[clamp(125px,36vw,150px)] w-auto" /></div>
    <div className="px-7"><Link className="buky-btn" to="/app/campanhas">Enviar Bukys</Link></div>
    <section className="mx-6 mt-6 rounded-[20px] border border-[var(--buky-neon)] bg-[rgba(57,255,20,0.06)] p-4"><div className="flex items-center gap-3"><Gift className="text-[var(--buky-neon)]" size={22} /><h2 className="font-semibold">Campanhas</h2><Link to="/app/campanhas" aria-label="Ver campanhas" className="ml-auto"><ChevronRight size={18} /></Link></div>
      {campaigns.isLoading ? <p className="mt-3 text-sm">Carregando...</p> : campaigns.isError ? <button type="button" onClick={() => campaigns.refetch()} className="mt-3 text-sm text-[var(--buky-neon)]">Não foi possível carregar. Tentar novamente</button> : active.length ? active.map((c) => <div key={c.id} className="mt-3 text-sm"><p className="font-semibold">{c.name}</p><p>{remaining(c.send_ends_on)} dias restantes de envio · {c.total_sent} Bukys enviados</p><p>Constância: {c.days_done}/{c.send_days} dias</p><Link className="mt-2 inline-block text-[var(--buky-neon)]" to={`/app/campanhas?campanha=${encodeURIComponent(c.id)}`}>Enviar Bukys →</Link></div>) : <p className="mt-3 text-sm">Nenhuma campanha com envios abertos agora.</p>}
    </section>
      <ul className="mt-4 px-6">
        <li className="buky-row">
          <Link to="/app/perfil" className="flex items-center justify-between py-4 text-[15px]">
            <span>{pt.bolsa.ultimoTreino}</span>
            {s.last_session ? (
              <span className="flex items-center gap-2">
                <span className={`font-buky text-[22px] ${s.last_session.status === "valid" ? "text-[var(--buky-neon)]" : "text-[var(--buky-faint)]"}`}>
                  +{s.last_session.bukys}
                </span>
                <span className="text-[var(--buky-muted)]">{s.last_session.route}</span>
                <ChevronRight size={16} className="text-[var(--buky-faint)]" />
              </span>
            ) : (
              <span className="text-[var(--buky-faint)]">{pt.bolsa.nenhum}</span>
            )}
          </Link>
        </li>
      </ul>

      <ProgressGoals className="mt-4 px-6" />

      <section className="mt-4 px-6">
        <h2 className="buky-label py-2 text-[var(--buky-muted)]">{pt.bolsa.movimentos}</h2>
        <ul>
          {[
            { v: s.found_total, sign: "+", label: pt.bolsa.encontrados, neon: true },
            { v: s.gift_total, sign: "+", label: pt.bolsa.presenteados, neon: true },
            { v: s.sent_total, sign: "−", label: pt.bolsa.enviados, neon: false },
          ].map((m) => (
            <li key={m.label} className="buky-row flex items-center gap-4 py-3.5 text-[15px]">
              <span className={`font-buky w-12 text-[22px] ${m.neon ? "text-[var(--buky-neon)]" : "text-[var(--buky-muted)]"}`}>
                {m.v > 0 ? `${m.sign}${m.v}` : "0"}
              </span>
              <span>{m.label}</span>
            </li>
          ))}
        </ul>
      </section>

    </div>
  );
}
