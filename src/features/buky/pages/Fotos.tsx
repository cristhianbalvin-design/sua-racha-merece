import CpfDialog from "@/components/CpfDialog";
import { useEffect, useMemo, useRef, useState } from "react";
import { useNavigate } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { Camera, Check, ChevronRight, Download, ExternalLink, Wallet, X } from "lucide-react";
import { toast } from "sonner";
import { PAYMENTS_ENABLED, PAYMENT_MANAGEMENT_MESSAGE, SHOW_FACE_SEARCH } from "@/config/features";
import { pt } from "../i18n";
import { ScreenHeader, Sheet } from "../components/ui";
import EventCalendar from "../components/EventCalendar";
import { apiGetDownloadStatus } from "@/lib/libraryApi";
import { brl } from "@/lib/walletApi";
import { downloadPhoto, FaceSearchError, getActiveFaceConsent, listFotoEvents, saveFaceConsent, searchMyPhotos, type FotoEvent, type FotoMatch } from "../lib/fotos";
import { supabase } from "@/lib/supabase";
import { pageSlice } from "../lib/listPage";

const DRIVE_URL = "https://drive.google.com/drive/folders/1fgjMr5gKO2aDpTvbeYVio_HtbF-IX4tI";

/**
 * Fotos (mockup 3): evento + selfie → grilla de tus fotos. Usa el reconocimiento facial que ya
 * tenía 3BUK. Todo gratis por ahora: en vez de "Comprar" se descarga con el cupo gratis actual.
 */
export default function Fotos() {
  const navigate = useNavigate();
  const { data: events = [], isLoading: loadingEvents } = useQuery({
    queryKey: ["buky", "foto-events"],
    queryFn: listFotoEvents,
    staleTime: 5 * 60_000,
    enabled: SHOW_FACE_SEARCH,
  });
  const [event, setEvent] = useState<FotoEvent | null>(null);
  const [selfie, setSelfie] = useState<File | null>(null);
  const [pickEvent, setPickEvent] = useState(false);
  const [status, setStatus] = useState<"idle" | "loading" | "done" | "error">("idle");
  const [stage, setStage] = useState(0);
  const [consentOpen, setConsentOpen] = useState(false);
  const [consentChecked, setConsentChecked] = useState(false);
  const [consentSaving, setConsentSaving] = useState(false);
  const [searchAttempt, setSearchAttempt] = useState(0);
  const [matches, setMatches] = useState<FotoMatch[]>([]);
  const [shown, setShown] = useState(25);
  const [open, setOpen] = useState<FotoMatch | null>(null);
  const [cpfPhoto, setCpfPhoto] = useState<FotoMatch | null>(null);
  const [downloading, setDownloading] = useState(false);
  const [buy, setBuy] = useState<{ m: FotoMatch; priceCents: number; balanceCents: number; insufficient: boolean } | null>(null);
  const { data: photoStatus, refetch: refetchStatus } = useQuery({ queryKey: ["photo-status"], queryFn: apiGetDownloadStatus, enabled: SHOW_FACE_SEARCH });
  const camRef = useRef<HTMLInputElement>(null);
  const galRef = useRef<HTMLInputElement>(null);

  const selfieUrl = useMemo(() => (selfie ? URL.createObjectURL(selfie) : null), [selfie]);
  useEffect(() => () => void (selfieUrl && URL.revokeObjectURL(selfieUrl)), [selfieUrl]);

  // Comprueba el consentimiento vigente antes de cada búsqueda.
  useEffect(() => {
    if (!SHOW_FACE_SEARCH || !event || !selfie) return;
    let cancelled = false;
    setStatus("loading");
    setShown(25);
    setStage(0);
    const timers = [3000, 8000].map((ms, i) => window.setTimeout(() => setStage(i + 1), ms));
    void (async () => {
      try {
        const { data: { user }, error } = await supabase.auth.getUser();
        if (error) throw error;
        if (!user) throw new Error("Faça login para buscar suas fotos.");
        const consent = await getActiveFaceConsent(user.id);
        if (cancelled) return;
        if (!consent) {
          setStatus("idle");
          setConsentChecked(false);
          setConsentOpen(true);
          return;
        }
        const result = await searchMyPhotos(selfie, event);
        if (cancelled) return;
        setMatches(result);
        setStatus("done");
      } catch (e: unknown) {
        if (cancelled) return;
        if (e instanceof FaceSearchError && e.code === "consent_required") {
          setStatus("idle");
          setConsentChecked(false);
          setConsentOpen(true);
        } else if (e instanceof FaceSearchError && e.code === "rate_limited") {
          setStatus("idle");
          toast.error(e.retryAfterSeconds ? pt.consentimentoFacial.limite(Math.ceil(e.retryAfterSeconds / 60)) : pt.consentimentoFacial.limiteSemPrazo);
        } else {
          setStatus("error");
          toast.error(e instanceof Error ? e.message : pt.comum.erro);
        }
      } finally {
        timers.forEach(clearTimeout);
      }
    })();
    return () => { cancelled = true; timers.forEach(clearTimeout); };
  }, [event, selfie, searchAttempt]);

  const cancelarConsentimento = () => {
    if (consentSaving) return;
    setConsentOpen(false);
    setSelfie(null);
  };

  const aceitarConsentimento = async () => {
    setConsentSaving(true);
    try {
      const { data: { user }, error } = await supabase.auth.getUser();
      if (error) throw error;
      if (!user) throw new Error("Faça login para continuar.");
      await saveFaceConsent(user.id);
      setConsentOpen(false);
      setSearchAttempt((n) => n + 1);
    } catch {
      toast.error(pt.consentimentoFacial.erroSalvar);
    } finally {
      setConsentSaving(false);
    }
  };

  const onFile = (e: React.ChangeEvent<HTMLInputElement>) => {
    const f = e.target.files?.[0];
    e.target.value = "";
    if (f) setSelfie(f);
  };

  const usarNoKit = (m: FotoMatch) => navigate("/app/patrocinio", { state: { photo: { id: m.id, imageUrl: m.image_url } } });

  const baixar = async (m: FotoMatch, confirm = false) => {
    setDownloading(true);
    try {
      const r = await downloadPhoto(m, confirm);
      if (r.ok) {
        toast.success(confirm ? pt.fotos.comprada : pt.fotos.baixada);
        setBuy(null);
        void refetchStatus();
      } else if (r.purchase) {
        if (PAYMENTS_ENABLED) setBuy({ m, ...r.purchase });
        else toast(PAYMENT_MANAGEMENT_MESSAGE);
      } else if (r.cpfRequired) {
        setCpfPhoto(m);
      } else toast.error(r.message, { duration: 8000 });
    } catch {
      toast.error(pt.comum.erro);
    } finally {
      setDownloading(false);
    }
  };

  if (!SHOW_FACE_SEARCH) {
    return (
      <div>
        <ScreenHeader title={pt.fotos.titulo} />
        <p className="px-6 pt-3 text-[16px] text-[var(--buky-muted)]">{pt.fotos.sub}</p>
        <div className="px-6">
          <a href={DRIVE_URL} target="_blank" rel="noreferrer" className="buky-btn mt-6">
            {pt.fotos.verFotos} <ExternalLink size={18} />
          </a>
        </div>
      </div>
    );
  }

  return (
    <div className="pb-6">
      {cpfPhoto && <CpfDialog onClose={() => setCpfPhoto(null)} onSaved={() => { const photo = cpfPhoto; setCpfPhoto(null); void baixar(photo); }} />}
      <ScreenHeader title={pt.fotos.titulo} />
      <p className="px-6 pt-3 text-[16px] text-[var(--buky-muted)]">{pt.fotos.sub}</p>

      <div className="mx-6 mt-6 border-y border-[var(--buky-line)]">
        <button type="button" onClick={() => setPickEvent(true)} className="flex w-full items-center justify-between gap-4 py-4 text-left">
          <span className="text-[16px] font-medium">{pt.fotos.evento}</span>
          <span className="flex min-w-0 items-center gap-1 text-[15px] text-[var(--buky-muted)]">
            <span className="truncate">{event?.title ?? pt.fotos.escolherEvento}</span>
            <ChevronRight size={18} className="shrink-0" />
          </span>
        </button>
        <div className="border-t border-[var(--buky-line)]">
          <button type="button" onClick={() => camRef.current?.click()} className="flex w-full items-center gap-4 py-4 text-left">
            <span className="flex h-[52px] w-[52px] shrink-0 items-center justify-center overflow-hidden rounded-full bg-[var(--buky-neon)] text-[#050505]">
              {selfieUrl ? <img src={selfieUrl} alt="" className="h-full w-full object-cover" /> : <Camera size={22} />}
            </span>
            <span className="min-w-0 flex-1">
              <span className="block text-[17px] font-semibold">{selfie ? pt.fotos.trocarSelfie : pt.fotos.selfie}</span>
              <span className="block text-[13px] text-[var(--buky-muted)]">{pt.fotos.selfieSub}</span>
            </span>
            <ChevronRight size={18} className="shrink-0 text-[var(--buky-muted)]" />
          </button>
          <button type="button" onClick={() => galRef.current?.click()} className="-mt-2 pb-3 pl-[68px] text-[13px] font-semibold text-[var(--buky-neon)]">
            {pt.fotos.galeria}
          </button>
        </div>
        <input ref={camRef} type="file" accept="image/*" capture="user" className="hidden" onChange={onFile} />
        <input ref={galRef} type="file" accept="image/*" className="hidden" onChange={onFile} />
      </div>

      {status === "loading" && (
        <div className="flex flex-col items-center gap-3 px-6 py-14 text-center text-[var(--buky-muted)]" role="status">
          <span className="h-8 w-8 animate-spin rounded-full border-2 border-[var(--buky-neon)] border-t-transparent" />
          <span className="text-sm">{pt.fotos.buscando[stage]}</span>
        </div>
      )}

      {photoStatus && (
        <p className="px-6 pt-4 text-[13px] text-[var(--buky-muted)]">
          {pt.fotos.gratis(photoStatus.freeRemaining, photoStatus.freeTotal)} ·{" "}
          <button type="button" onClick={() => navigate("/app/perfil/saldo")} className="font-semibold text-[var(--buky-neon)]">
            {pt.saldo.perfilCard(brl(photoStatus.balanceCents))}
          </button>
        </p>
      )}

      {status === "done" && matches.length === 0 && (
        <div className="px-6 py-10 text-center">
          <p className="text-[16px] font-semibold">{pt.fotos.nenhuma}</p>
          <p className="mt-2 text-sm text-[var(--buky-muted)]">{pt.fotos.nenhumaDica}</p>
        </div>
      )}

      {status === "done" && matches.length > 0 && (
        <>
          <div className="flex items-center justify-between px-6 pb-3 pt-6">
            <p className="buky-label text-[var(--buky-muted)]">{pt.fotos.suasFotos}</p>
            <p className="text-sm font-semibold text-[var(--buky-neon)]">{pt.fotos.encontradas(matches.length)}</p>
          </div>
          <div className="grid grid-cols-3 gap-[2px]">
            {pageSlice(matches, shown).map((m) => (
              <button key={m.id} type="button" onClick={() => setOpen(m)} className="relative aspect-[3/4] overflow-hidden bg-[#1a1a1a]">
                <img src={m.image_url} alt="" loading="lazy" className="h-full w-full object-cover" />
                <span className="font-buky pointer-events-none absolute inset-0 flex items-center justify-center text-[15px] text-white/50">3BUK</span>
              </button>
            ))}
          </div>
          {matches.length > shown && <button type="button" className="mx-6 mt-4 rounded-full border border-[var(--buky-line)] px-4 py-2 text-sm" onClick={() => setShown((n) => n + 25)}>Ver mais</button>}
        </>
      )}

      <Sheet open={consentOpen} onClose={cancelarConsentimento} label={pt.consentimentoFacial.titulo}>
        <h2 className="font-buky text-[28px] leading-none">{pt.consentimentoFacial.titulo}</h2>
        <div className="mt-4 space-y-3 text-sm text-[var(--buky-muted)]">
          <p>{pt.consentimentoFacial.explicacao}</p>
          <p>{pt.consentimentoFacial.processamento}</p>
          <p>{pt.consentimentoFacial.revogacao}</p>
          <p>{pt.consentimentoFacial.restricoes}</p>
          <label className="flex items-start gap-2 text-white">
            <input type="checkbox" checked={consentChecked} onChange={(e) => setConsentChecked(e.target.checked)} />
            <span>{pt.consentimentoFacial.aceite}</span>
          </label>
        </div>
        <button type="button" className="buky-btn mt-5" disabled={!consentChecked || consentSaving} onClick={() => void aceitarConsentimento()}>{pt.consentimentoFacial.continuar}</button>
        <button type="button" className="mt-2 w-full py-3 text-sm text-[var(--buky-muted)]" disabled={consentSaving} onClick={cancelarConsentimento}>{pt.consentimentoFacial.cancelar}</button>
      </Sheet>

      <Sheet open={Boolean(buy)} onClose={() => setBuy(null)} label={pt.fotos.comprarTitulo}>
        {buy && (
          <>
            <Wallet size={30} className="text-[var(--buky-neon)]" />
            <h2 className="font-buky mt-3 text-[28px] leading-none">{pt.fotos.comprarTitulo}</h2>
            <p className="mt-3 text-[15px] leading-snug text-[var(--buky-muted)]">
              {buy.insufficient
                ? pt.fotos.semSaldoTexto(brl(buy.priceCents), brl(buy.balanceCents))
                : pt.fotos.comprarTexto(brl(buy.priceCents), brl(buy.balanceCents))}
            </p>
            {buy.insufficient ? (
              <button type="button" className="buky-btn mt-5" onClick={() => navigate("/app/perfil/saldo")}>
                {pt.fotos.recarregar}
              </button>
            ) : (
              <button type="button" className="buky-btn mt-5" disabled={downloading} onClick={() => void baixar(buy.m, true)}>
                {downloading ? pt.fotos.baixando : pt.fotos.comprar(brl(buy.priceCents))}
              </button>
            )}
            <button type="button" className="mt-2 w-full py-3 text-sm text-[var(--buky-muted)]" onClick={() => setBuy(null)}>
              {pt.comum.cancelar}
            </button>
          </>
        )}
      </Sheet>

      <Sheet open={pickEvent} onClose={() => setPickEvent(false)} label={pt.fotos.escolherEvento}>
        <p className="buky-label mb-3 text-[var(--buky-muted)]">{pt.fotos.escolherEvento}</p>
        {loadingEvents ? (
          <p className="py-6 text-sm text-[var(--buky-faint)]">{pt.comum.carregando}</p>
        ) : events.length === 0 ? (
          <p className="py-6 text-sm text-[var(--buky-faint)]">{pt.fotos.semEventos}</p>
        ) : (
          <div className="max-h-[70svh] overflow-auto">
            <EventCalendar
              events={events}
              selectedKey={event?.key}
              onPick={(ev) => {
                setEvent(ev);
                setPickEvent(false);
              }}
            />
          </div>
        )}
      </Sheet>

      {open && (
        <div className="fixed inset-0 z-50 flex flex-col bg-black/95" role="dialog" aria-modal="true" aria-label={pt.fotos.suasFotos}>
          <div className="flex justify-end px-4 pt-[calc(env(safe-area-inset-top,0px)+12px)]">
            <button type="button" onClick={() => setOpen(null)} aria-label={pt.comum.voltar} className="p-2">
              <X size={26} />
            </button>
          </div>
          <div className="relative mx-auto flex min-h-0 w-full max-w-[480px] flex-1 items-center justify-center px-4">
            <img src={open.image_url} alt="" className="max-h-full max-w-full object-contain" />
            <span className="font-buky pointer-events-none absolute inset-0 flex items-center justify-center text-[40px] text-white/35">3BUK</span>
          </div>
          <div className="mx-auto w-full max-w-[480px] space-y-3 px-6 pb-[calc(env(safe-area-inset-bottom,0px)+24px)] pt-4">
            {open.event_label && <p className="truncate text-center text-xs text-[var(--buky-muted)]">{open.event_label}</p>}
            <button type="button" className="buky-btn buky-btn-light" disabled={downloading} onClick={() => void baixar(open)}>
              <Download size={18} /> {downloading ? pt.fotos.baixando : pt.fotos.baixar}
            </button>
            <button type="button" className="buky-btn buky-btn-ghost" onClick={() => usarNoKit(open)}>
              {pt.fotos.usarNoKit}
            </button>
          </div>
        </div>
      )}
    </div>
  );
}
