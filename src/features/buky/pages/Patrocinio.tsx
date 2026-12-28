import { useQuery } from "@tanstack/react-query";
import { useState } from "react";
import { useLocation, useNavigate } from "react-router-dom";
import { ArrowUpRight, ChevronRight, Lock } from "lucide-react";
import { toast } from "sonner";
import { apiGetAvailableCampaigns } from "@/lib/mockApi";
import { supabase } from "@/lib/supabase";
import mascote from "../assets/buky-mascote.webp";
import { pt } from "../i18n";
import { HeaderActions, Sheet } from "../components/ui";
import { patrocinio3buk as texto3buk } from "../i18n";
import { brasiliaMonthLeft, faltamDias, useKitStatus, useSponsorshipStatus } from "../lib/sponsorship3buk";

/**
 * Kit 3buk abierto con el mínimo configurado de Bukys encontrados; Patrocínio 3buk por invitación.
 * Si llega desde Fotos con una foto, la pasa a la campaña elegida.
 */
export default function Patrocinio() {
  const navigate = useNavigate();
  const { state } = useLocation();
  const [choose, setChoose] = useState(false);
  const { data: campaigns = [] } = useQuery({
    queryKey: ["buky", "campaigns-open"],
    queryFn: apiGetAvailableCampaigns,
    staleTime: 60_000,
  });
  const open = campaigns.filter((c) => !c.isHidden);
  const kit = useKitStatus();
  const kitMonth = brasiliaMonthLeft();
  const premium = useSponsorshipStatus();
  const consents = useQuery({ queryKey: ["buky", "carousel-consents"], queryFn: async () => {
    const { data, error } = await supabase.rpc("buky_my_carousel_consents");
    if (error) throw error;
    return data as { id: string; kind: "kit" | "patrocinio"; label: string }[];
  } });
  const revokeConsent = async (entry: { id: string; kind: "kit" | "patrocinio" }) => {
    const { error } = entry.kind === "kit"
      ? await supabase.rpc("buky_kit_set_carousel_consent", { p_participation_id: entry.id, p_consent: false })
      : await supabase.rpc("buky_sponsorship_set_carousel_consent", { p_application_id: entry.id, p_consent: false });
    if (error) { toast.error("Não foi possível retirar a autorização."); return; }
    toast.success("Autorização retirada.");
    void consents.refetch();
    void premium.refetch();
  };
  const kitMin = kit.data?.minimum ?? "…";
  const falta = kit.data ? Math.max(0, kit.data.minimum - kit.data.found_total) : 0;

  const participar = () => {
    if (!kit.data || falta > 0 || !kit.data.invited) return;
    if (kit.data.campaign_id) { navigate(`/app/patrocinio/${kit.data.campaign_id}`, { state }); return; }
    if (open.length === 0) {
      toast(pt.patrocinio.semCampanha);
      return;
    }
    if (open.length === 1) navigate(`/app/patrocinio/${open[0].id}`, { state });
    else setChoose(true);
  };

  return (
    <div className="px-6 pt-[calc(env(safe-area-inset-top,0px)+30px)]">
      <div className="flex items-center justify-between">
        <p className="buky-label text-[var(--buky-neon)]">{pt.patrocinio.rotulo}</p>
        <HeaderActions />
      </div>

      <div className="relative mx-auto mt-1 flex h-[clamp(140px,40vw,170px)] w-[clamp(140px,40vw,170px)] items-end justify-center">
        <div className="absolute bottom-0 h-[76%] w-[76%] rounded-full bg-[var(--buky-neon)]" />
        <img src={mascote} alt="Buky" className="relative h-full w-auto" />
      </div>

      <h1 className="font-buky mt-4 text-center text-[clamp(24px,7.6vw,30px)] leading-[1.05]">
        {pt.patrocinio.t1}
        <br />
        <span className="text-[var(--buky-neon)]">{pt.patrocinio.t2}</span>
      </h1>

      <div className="mt-6 grid grid-cols-2 gap-3">
        <div className="flex min-h-[170px] flex-col rounded-[22px] border border-[var(--buky-neon)] p-4">
          <p className="buky-label text-[11px] text-[var(--buky-neon)]">{pt.patrocinio.gratis}</p>
          <p className="mt-3 text-[15px] leading-snug">Kit mensal para quem tem {kitMin} Bukys encontrados. Envie uma foto e sua história.</p>
          <div className="mt-auto">
            <p className="text-xs text-[var(--buky-faint)]">Com {kitMin} Bukys</p>
            <p className="font-buky mt-1 text-[28px] text-[var(--buky-neon)]">{pt.patrocinio.kit}</p>
            <p className="mt-1 text-xs text-[var(--buky-muted)]">Kit de {kitMonth.month} · {faltamDias(kitMonth.daysLeft)}</p>
          </div>
        </div>
        <div className="flex min-h-[170px] flex-col rounded-[22px] border border-dashed border-[#3a3a3a] p-4">
          <p className="buky-label flex items-center justify-between text-[11px] text-[var(--buky-muted)]">
            Por convite {premium.data?.state === "locked_free" && <Lock size={13} />}
          </p>
          <p className="mt-3 text-[15px] leading-snug text-[var(--buky-muted)]">
            {premium.isLoading ? pt.comum.carregando : premium.isError || !premium.data ? pt.comum.erro : premium.data.state === "locked_history" ? texto3buk.locked_history(Math.max(0, premium.data.min_history - premium.data.history_total)) : texto3buk[premium.data.state]}
          </p>
          <p className="mt-2 text-xs text-[var(--buky-muted)]">Participação por edição, sem mínimo de Bukys.</p>
          <div className="mt-auto">
            <p className="font-buky mt-1 text-[24px]">{texto3buk.titulo}</p>
            {premium.data?.edition && <p className="text-xs text-[var(--buky-muted)]">{premium.data.edition.name} · {faltamDias(premium.data.edition.days_left)}</p>}
            {premium.data?.state === "applied" && premium.data.application && <p className="text-xs">{texto3buk.status[premium.data.application.status]}</p>}
            {(premium.data?.state === "invited" || premium.data?.state === "applied") && <button type="button" className="mt-2 text-sm font-bold text-[var(--buky-neon)]" onClick={() => navigate("/app/patrocinio-3buk")}>{premium.data.state === "invited" ? texto3buk.participar : texto3buk.detalhes} →</button>}
            {premium.isError && <button type="button" className="mt-2 text-sm text-[var(--buky-neon)]" onClick={() => premium.refetch()}>{pt.comum.tentarDeNovo}</button>}
          </div>
        </div>
      </div>

      {kit.isLoading ? <p className="mt-6">Carregando...</p> : kit.isError || !kit.data ? <p className="mt-6">Não foi possível verificar sua participação. <button type="button" className="text-[var(--buky-neon)]" onClick={() => void kit.refetch()}>Tentar novamente</button></p> : falta > 0 ? (
        <div className="mt-6 rounded-[20px] border border-[var(--buky-line)] bg-[#111] p-4">
          <p className="flex items-center gap-2 text-[15px] font-semibold">
            <Lock size={15} className="text-[var(--buky-muted)]" /> {pt.patrocinio.bloqueado(kit.data.minimum)}
          </p>
          <div className="mt-3 h-2 overflow-hidden rounded-full bg-[#1c1c1c]" role="progressbar" aria-valuemin={0} aria-valuemax={kit.data.minimum} aria-valuenow={Math.min(kit.data.found_total, kit.data.minimum)}>
            <div className="h-full rounded-full bg-[var(--buky-neon)]" style={{ width: `${Math.min(100, (kit.data.found_total / kit.data.minimum) * 100)}%` }} />
          </div>
          <p className="mt-2 text-[13px] leading-snug text-[var(--buky-muted)]">Faltam {falta} Bukys encontrados. Bukys recebidos de presente não contam.</p>
        </div>
      ) : !kit.data.invited ? (
        <p className="mt-6 text-sm text-[var(--buky-muted)]">Você já atingiu {kitMin} Bukys encontrados. Aguarde o convite para o Kit deste mês.</p>
      ) : (
        <button type="button" className="buky-btn mt-6" onClick={participar}>
          {kit.data.participation_id ? "Continuar participação do Kit" : "Participar do Kit 3buk"} <ArrowUpRight size={18} />
        </button>
      )}

      <button type="button" className="buky-btn mt-4" onClick={() => navigate("/app/cupons-parceiros")}>Parceiros <ArrowUpRight size={18} /></button>

      <section className="mt-6 pb-6 text-sm"><h2 className="font-semibold">Autorizações para “Já ganharam”</h2>
        {consents.isLoading ? <p>Carregando...</p> : consents.isError ? <p>Não foi possível carregar as autorizações. <button type="button" onClick={() => void consents.refetch()}>Tentar novamente</button></p> : !consents.data?.length ? <p className="text-[var(--buky-muted)]">Nenhuma autorização ativa.</p> : consents.data.map((entry) => <div className="mt-2 flex items-center justify-between gap-3" key={`${entry.kind}-${entry.id}`}><span>{entry.label}</span><button type="button" className="text-[var(--buky-neon)]" onClick={() => void revokeConsent(entry)}>Retirar autorização</button></div>)}
      </section>

      <Sheet open={choose} onClose={() => setChoose(false)} label={pt.patrocinio.escolha}>
        <p className="buky-label mb-3 text-[var(--buky-muted)]">{pt.patrocinio.escolha}</p>
        <ul className="-mx-2 max-h-[55svh] overflow-auto">
          {open.map((c) => (
            <li key={c.id}>
              <button
                type="button"
                onClick={() => navigate(`/app/patrocinio/${c.id}`, { state })}
                className="flex w-full items-center justify-between gap-3 rounded-xl px-2 py-3 text-left hover:bg-[#161616]"
              >
                <span className="min-w-0">
                  <span className="block truncate text-[16px] font-semibold">{c.name}</span>
                  <span className="block text-[13px] text-[var(--buky-muted)]">{[c.sport, c.city, c.prize].filter(Boolean).join(" · ")}</span>
                </span>
                <ChevronRight size={18} className="shrink-0 text-[var(--buky-muted)]" />
              </button>
            </li>
          ))}
        </ul>
      </Sheet>
    </div>
  );
}
