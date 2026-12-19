import CpfDialog from "@/components/CpfDialog";
import { useEffect, useMemo, useRef, useState } from "react";
import { Link, useNavigate, useSearchParams } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { App as CapApp } from "@capacitor/app";
import { Camera, Check, ChevronRight, Download, ExternalLink, Gift, Images, ShoppingBag, Wallet, X } from "lucide-react";
import { toast } from "sonner";
import { PHOTO_SALES_ENABLED, SHOW_FACE_SEARCH } from "@/config/features";
import { useAuth } from "@/contexts/AuthContext";
import { IS_NATIVE } from "@/lib/platform";
import { apiBuyPhotosWithBalance, apiGetOwnedPhotoIds, MAX_PHOTOS_PER_PURCHASE, PhotoPurchaseError, purchaseErrorMessage } from "@/lib/photoPurchaseApi";
import { pt } from "../i18n";
import { fmtDate, ScreenHeader, Sheet } from "../components/ui";
import EventCalendar from "../components/EventCalendar";
import { apiGetDownloadStatus } from "@/lib/libraryApi";
import { apiSyncPayments, brl } from "@/lib/walletApi";
import { courtesyState, downloadPhoto, FaceSearchError, getActiveFaceConsent, listFotoEvents, saveErrorMessage, saveFaceConsent, searchMyPhotos, type FotoEvent, type FotoMatch } from "../lib/fotos";
import { supabase } from "@/lib/supabase";
import { savePhoto } from "@/lib/savePhoto";
import { clearPendingPhotoPurchase, readPendingPhotoPurchase, writePendingPhotoPurchase, type PendingPhotoPurchase } from "@/lib/pendingPhotoPurchase";
import { pageSlice } from "../lib/listPage";

const DRIVE_URL = "https://drive.google.com/drive/folders/1fgjMr5gKO2aDpTvbeYVio_HtbF-IX4tI";

/**
 * Fotos (mockup 3): evento + selfie → grilla de tus fotos. Usa el reconocimiento facial que ya
 * tenía 3BUK. Al elegir una foto: en modo gratis (SQL 74) se descarga sin cobro y sin CPF; con el modo apagado
 * se compra con el saldo (solo en la web) o se usa la foto de cortesía. Las que ya son del atleta se descargan sin costo.
 */
export default function Fotos() {
  const navigate = useNavigate();
  const [params] = useSearchParams();
  const [pending, setPending] = useState(readPendingPhotoPurchase);
  const { isAdmin } = useAuth();
  const { data: events = [], isLoading: loadingEvents } = useQuery({
    queryKey: ["buky", "foto-events"],
    queryFn: listFotoEvents,
    staleTime: 5 * 60_000,
    enabled: SHOW_FACE_SEARCH,
  });
  const [event, setEvent] = useState<FotoEvent | null>(null);
  const [photographerId, setPhotographerId] = useState<string | null>(null);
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
  const [cpfRetry, setCpfRetry] = useState<(() => void) | null>(null);
  const [courtesy, setCourtesy] = useState<FotoMatch | null>(null);
  const [selecting, setSelecting] = useState(false);
  const [selected, setSelected] = useState<string[]>([]);
  const [paying, setPaying] = useState(false);
  const [downloading, setDownloading] = useState(false);
  const [buy, setBuy] = useState<{ purchase: PendingPhotoPurchase; balanceCents: number } | null>(null);
  const { data: photoStatus, refetch: refetchStatus } = useQuery({ queryKey: ["photo-status"], queryFn: apiGetDownloadStatus, enabled: SHOW_FACE_SEARCH });
  const { data: owned, refetch: refetchOwned } = useQuery({ queryKey: ["photo-owned"], queryFn: apiGetOwnedPhotoIds, enabled: SHOW_FACE_SEARCH });
  const isOwned = (id: string) => owned?.has(id) ?? false;

  // Al volver del navegador (app) se verifica el pago y se actualizan las fotos que ya son del atleta.
  useEffect(() => {
    if (!IS_NATIVE || !SHOW_FACE_SEARCH) return;
    const listener = CapApp.addListener("resume", () => {
      void apiSyncPayments().catch(() => {}).then(() => { void refetchOwned(); void refetchStatus(); });
    });
    return () => { void listener.then((handle) => handle.remove()); };
  }, [refetchOwned, refetchStatus]);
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
        const result = await searchMyPhotos(selfie, event, photographerId);
        if (cancelled) return;
        setMatches(result);
        setSelecting(false);
        setSelected([]);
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
  }, [event, selfie, searchAttempt, photographerId]);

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
        toast.success(confirm ? pt.fotos.comprada : IS_NATIVE ? pt.fotos.baixada : pt.fotos.baixadaWeb);
        setBuy(null);
      } else if (r.purchase) {
        // Solo llega aquí si la cortesía se agotó entretanto o si falta saldo.
        if (confirm) setBuy({ purchase: { photos: [{ id: m.id, preview_url: m.preview_url ?? m.image_url }], amountCents: r.purchase.priceCents, createdAt: Date.now() }, balanceCents: r.purchase.balanceCents });
        else toast.error(pt.fotos.cortesiaIndisponivel);
      } else if (r.cpfRequired) {
        setCpfRetry(() => () => void baixar(m, confirm));
      } else toast.error(r.message, { duration: 8000 });
    } catch (e) {
      setBuy(null);
      toast.error(saveErrorMessage(e), { duration: 8000 });
    } finally {
      setDownloading(false);
      void refetchStatus();
      void refetchOwned();
    }
  };

  // La compra pendiente guarda solo vistas previas; el servidor vuelve a validar cada foto.
  const comprar = (ids: string[]) => {
    if (paying || !ids.length) return;
    const photos = ids.map(id => {
      const match = matches.find(m => m.id === id);
      return { id, preview_url: match?.preview_url ?? match?.image_url ?? null };
    });
    setBuy({ purchase: { photos, amountCents: (photoStatus?.priceCents ?? 0) * ids.length, createdAt: Date.now() }, balanceCents: photoStatus?.balanceCents ?? 0 });
  };
  const pagar = async (purchase: PendingPhotoPurchase) => {
    if (paying) return;
    if (Date.now() - purchase.createdAt >= 7200000) { clearPendingPhotoPurchase(); setPending(null); setBuy(null); toast.error(pt.fotos.compraExpirada); return; }
    setPaying(true);
    try {
      const result = await apiBuyPhotosWithBalance(purchase.photos.map(p => p.id));
      clearPendingPhotoPurchase(); setPending(null); setBuy(null); setOpen(null); setSelected([]);
      void refetchOwned(); void refetchStatus();
      let saveFailed = false;
      for (const photo of result.photos) {
        try { await savePhoto(photo.image_url, photo.id); } catch { saveFailed = true; }
      }
      if (saveFailed) toast.error(pt.fotos.compraSalvaErro);
      else toast.success(pt.fotos.comprada);
    } catch (e) {
      if (e instanceof PhotoPurchaseError && e.reason === "cpf_required") setCpfRetry(() => () => void pagar(purchase));
      else if (e instanceof PhotoPurchaseError && e.reason === "insufficient_balance") {
        const details = e as PhotoPurchaseError & { amountCents?: number; balanceCents?: number };
        setBuy({ purchase: { ...purchase, amountCents: details.amountCents ?? purchase.amountCents }, balanceCents: details.balanceCents ?? 0 });
      } else toast.error(purchaseErrorMessage(e), { duration: 8000 });
      if (e instanceof PhotoPurchaseError && e.reason === "already_owned") void refetchOwned();
    } finally { setPaying(false); }
  };

  const alternar = (id: string) => {
    if (!selected.includes(id) && selected.length >= MAX_PHOTOS_PER_PURCHASE) {
      toast(pt.fotos.maximo(MAX_PHOTOS_PER_PURCHASE));
      return;
    }
    setSelected((list) => (list.includes(id) ? list.filter((x) => x !== id) : [...list, id]));
  };
  const price = photoStatus?.priceCents ?? 0;
  const canBuy = PHOTO_SALES_ENABLED && price > 0;
  const freeMode = photoStatus?.freeMode === true;
  // Google Play y la App Store exigen su facturación para contenido digital comprado dentro de la app,
  // y no permiten llevar al usuario a otro medio de pago. Por eso la app nativa nunca vende fotos:
  // son gratis (freeMode) y la compra con saldo existe solo en la web si algún día se reactiva el cobro.
  const buyInApp = canBuy && !IS_NATIVE && !freeMode;
  const gift = photoStatus && !freeMode ? courtesyState(photoStatus) : null;

  if (!SHOW_FACE_SEARCH) {
    return (
      <div>
        <ScreenHeader title={pt.fotos.titulo} />
        <p className="px-6 pt-3 text-[16px] text-[var(--buky-muted)]">{pt.fotos.sub}</p>
        {params.get("compra") === "saldo" && <p className="px-6 pt-3">{pt.fotos.compraSaldoAviso}</p>}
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
      {cpfRetry && <CpfDialog onClose={() => setCpfRetry(null)} onSaved={() => { const retry = cpfRetry; setCpfRetry(null); retry(); }} />}
      <ScreenHeader title={pt.fotos.titulo} />
      <p className="px-6 pt-3 text-[16px] text-[var(--buky-muted)]">{pt.fotos.sub}</p>
      {params.get("compra") === "saldo" && <p className="px-6 pt-3">{pt.fotos.compraSaldoAviso}</p>}
      {pending && !IS_NATIVE && !freeMode && <div className="mx-6 mt-4 rounded-xl border border-[var(--buky-line)] p-4">
        <p className="font-semibold">{pt.fotos.compraPendente}</p>
        <div className="mt-2 flex flex-wrap gap-2">{pending.photos.map(p => p.preview_url && <img key={p.id} src={p.preview_url} alt="" className="h-16 w-16 object-cover" />)}</div>
        <button type="button" className="buky-btn mt-3" disabled={paying} onClick={() => void pagar(pending)}>{pt.fotos.pagarSaldo(brl(pending.amountCents))}</button>
        <button type="button" className="mt-2 w-full py-2 underline" onClick={() => { clearPendingPhotoPurchase(); setPending(null); }}>{pt.fotos.descartar}</button>
      </div>}
      <Link to="/app/fotos/minhas" className="mx-6 mt-4 inline-flex items-center gap-2 py-2 text-[15px] font-semibold text-[var(--buky-neon)]">
        <Images size={18} /> {pt.fotos.minhas}
      </Link>

      <div className="mx-6 mt-4 border-y border-[var(--buky-line)]">
        <button type="button" onClick={() => setPickEvent(true)} className="flex w-full items-center justify-between gap-4 py-4 text-left">
          <span className="text-[16px] font-medium">{pt.fotos.evento}</span>
          <span className="flex min-w-0 items-center gap-1 text-[15px] text-[var(--buky-muted)]">
            <span className="truncate">{event?.title ?? pt.fotos.escolherEvento}</span>
            <ChevronRight size={18} className="shrink-0" />
          </span>
        </button>
        {event && (event.photographers?.length ?? 0) > 0 && (
          <div className="border-t border-[var(--buky-line)] py-4">
            <p className="text-[16px] font-medium">{pt.fotos.fotografo}</p>
            <div className="mt-2 flex flex-wrap gap-2" role="radiogroup" aria-label={pt.fotos.fotografo}>
              {[{ id: null as string | null, name: pt.fotos.todosFotografos }, ...event.photographers].map((p) => (
                <button key={p.id ?? "todos"} type="button" role="radio" aria-checked={photographerId === p.id}
                  onClick={() => setPhotographerId(p.id)}
                  className={`rounded-full border px-3 py-1.5 text-[14px] ${photographerId === p.id ? "border-[var(--buky-neon)] bg-[rgba(57,255,20,0.12)] font-semibold text-[var(--buky-neon)]" : "border-[var(--buky-line)] text-[var(--buky-muted)]"}`}>
                  {p.name}
                </button>
              ))}
            </div>
          </div>
        )}
        <div className="border-t border-[var(--buky-line)] py-4">
          <div className="flex items-center gap-4">
            <span className="flex h-[52px] w-[52px] shrink-0 items-center justify-center overflow-hidden rounded-full bg-[var(--buky-neon)] text-[#050505]">
              {selfieUrl ? <img src={selfieUrl} alt="" className="h-full w-full object-cover" /> : <Camera size={22} />}
            </span>
            <span className="min-w-0 flex-1">
              <span className="block text-[17px] font-semibold">{selfie ? pt.fotos.trocarSelfie : pt.fotos.suaFotoRosto}</span>
              <span className="block text-[13px] text-[var(--buky-muted)]">{pt.fotos.selfieSub}</span>
            </span>
          </div>
          {/* B10: tomar selfie o elegir de la galería, con el mismo peso visual. */}
          <div className="mt-3 grid grid-cols-2 gap-2">
            <button type="button" onClick={() => camRef.current?.click()} className="flex items-center justify-center gap-2 rounded-xl border border-[var(--buky-neon)] py-3 text-[15px] font-semibold text-[var(--buky-neon)]">
              <Camera size={18} /> {pt.fotos.selfie}
            </button>
            <button type="button" onClick={() => galRef.current?.click()} className="flex items-center justify-center gap-2 rounded-xl border border-[var(--buky-neon)] py-3 text-[15px] font-semibold text-[var(--buky-neon)]">
              <Images size={18} /> {pt.fotos.galeria}
            </button>
          </div>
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

      {status === "done" && matches.length === 0 && (
        <div className="px-6 py-10 text-center">
          <p className="text-[16px] font-semibold">{pt.fotos.nenhuma}</p>
          <p className="mt-2 text-sm text-[var(--buky-muted)]">{pt.fotos.nenhumaDica}</p>
          {photographerId && <button type="button" className="mt-3 text-sm font-semibold text-[var(--buky-neon)]" onClick={() => setPhotographerId(null)}>{pt.fotos.buscarTodos}</button>}
        </div>
      )}

      {status === "done" && matches.length > 0 && (
        <>
          <div className="flex items-center justify-between px-6 pb-3 pt-6">
            <p className="buky-label text-[var(--buky-muted)]">{pt.fotos.suasFotos}</p>
            {buyInApp && matches.length > 1 ? (
              <button type="button" className="py-1 text-sm font-semibold text-[var(--buky-neon)]" onClick={() => { setSelecting((v) => !v); setSelected([]); }}>
                {selecting ? pt.fotos.cancelarSelecao : pt.fotos.selecionar}
              </button>
            ) : (
              <p className="text-sm font-semibold text-[var(--buky-neon)]">{pt.fotos.encontradas(matches.length)}</p>
            )}
          </div>
          {matches.some((m) => !isOwned(m.id)) && <p className="px-6 pb-3 text-[13px] text-[var(--buky-muted)]">{freeMode ? pt.fotos.amostraAvisoGratis : pt.fotos.amostraAviso}</p>}
          {selecting && <p className="px-6 pb-3 text-[13px] text-[var(--buky-muted)]">{pt.fotos.toqueParaEscolher}</p>}
          <div className="grid grid-cols-3 gap-[2px]">
            {pageSlice(matches, shown).map((m, i) => {
              const mine = isOwned(m.id);
              const picked = selected.includes(m.id);
              return (
                <button
                  key={m.id}
                  type="button"
                  aria-label={`Foto ${i + 1}${mine ? ` · ${pt.fotos.suaFoto}` : ""}`}
                  aria-pressed={selecting && !mine ? picked : undefined}
                  onClick={() => (selecting && !mine ? alternar(m.id) : setOpen(m))}
                  className="relative aspect-[3/4] overflow-hidden bg-[#1a1a1a]"
                >
                  {m.image_url ? <img src={m.image_url} alt="" loading="lazy" className={`h-full w-full object-cover ${selecting && mine ? "opacity-40" : ""}`} /> : <span className="flex h-full w-full items-center justify-center bg-[var(--buky-surface-2)] p-2 text-center text-[11px] text-[var(--buky-muted)]">{pt.fotos.previaPreparando}</span>}
                  {!mine && <span className="font-buky pointer-events-none absolute inset-0 flex items-center justify-center text-[15px] text-white/50">3BUK</span>}
                  {mine && <span className="absolute left-1.5 top-1.5 rounded-full bg-black/75 px-2 py-0.5 text-[11px] font-semibold text-[var(--buky-neon)]">{pt.fotos.sua}</span>}
                  {selecting && !mine && (
                    <span className={`absolute right-1.5 top-1.5 flex h-7 w-7 items-center justify-center rounded-full border-2 ${picked ? "border-[var(--buky-neon)] bg-[var(--buky-neon)] text-[#050505]" : "border-white bg-black/50"}`}>
                      {picked && <Check size={16} strokeWidth={3} />}
                    </span>
                  )}
                </button>
              );
            })}
          </div>
          {matches.length > shown && <button type="button" className="mx-6 mt-4 rounded-full border border-[var(--buky-line)] px-4 py-2 text-sm" onClick={() => setShown((n) => n + 25)}>{pt.fotos.verMais}</button>}
          {selecting && selected.length > 0 && (
            // Fija encima de la barra de pestañas; el espacio vacío evita que tape la última fila.
            <div className="h-20">
            <div className="fixed inset-x-0 bottom-[calc(env(safe-area-inset-bottom,0px)+100px)] z-30 mx-auto max-w-[480px] px-6 lg:bottom-6">
              <button type="button" className="buky-btn shadow-[0_10px_30px_rgba(0,0,0,0.8)]" disabled={paying} onClick={() => void comprar(selected)}>
                <ShoppingBag size={18} /> {paying ? pt.fotos.abrindoPagamento : pt.fotos.comprarVarias(selected.length, brl(price * selected.length))}
              </button>
            </div>
            </div>
          )}
        </>
      )}

      {open && (
        <div className="fixed inset-0 z-50 flex flex-col bg-black/95" role="dialog" aria-modal="true" aria-label={pt.fotos.suasFotos}>
          <div className="flex justify-end px-4 pt-[calc(env(safe-area-inset-top,0px)+12px)]">
            <button type="button" onClick={() => setOpen(null)} aria-label={pt.comum.voltar} className="p-2">
              <X size={26} />
            </button>
          </div>
          <div className="relative mx-auto flex min-h-0 w-full max-w-[480px] flex-1 items-center justify-center px-4">
            {open.image_url ? <img src={open.image_url} alt="" className="max-h-full max-w-full object-contain" /> : <p className="text-sm text-[var(--buky-muted)]">{pt.fotos.previaPreparando}</p>}
            <span className="font-buky pointer-events-none absolute inset-0 flex items-center justify-center text-[40px] text-white/35">3BUK</span>
          </div>
          <div className="mx-auto w-full max-w-[480px] space-y-3 px-6 pb-[calc(env(safe-area-inset-bottom,0px)+24px)] pt-4">
            {open.event_label && <p className="truncate text-center text-xs text-[var(--buky-muted)]">{open.event_label}</p>}
            {isOwned(open.id) ? (
              <>
                <p className="text-center text-sm font-semibold text-[var(--buky-neon)]">{pt.fotos.suaFoto}</p>
                <button type="button" className="buky-btn" disabled={downloading} onClick={() => void baixar(open)}>
                  <Download size={18} /> {downloading ? pt.fotos.baixando : pt.fotos.baixar}
                </button>
              </>
            ) : (
              <>
                {freeMode && (
                  <button type="button" className="buky-btn" disabled={downloading} onClick={() => void baixar(open)}>
                    <Download size={18} /> {downloading ? pt.fotos.baixando : pt.fotos.baixarGratis}
                  </button>
                )}
                {gift?.kind === "available" && (
                  <div>
                    <button type="button" className="buky-btn buky-btn-light" disabled={paying || downloading} onClick={() => setCourtesy(open)}>
                      <Gift size={18} /> {downloading ? pt.fotos.baixando : pt.fotos.cortesia}
                    </button>
                    <p className="mt-2 text-center text-xs text-[var(--buky-muted)]">{pt.fotos.cortesiaRestam(gift.remaining)}</p>
                  </div>
                )}
                {buyInApp && (
                  <div>
                    <button type="button" className="buky-btn" disabled={paying || downloading} onClick={() => void comprar([open.id])}>
                      <ShoppingBag size={18} /> {paying ? pt.fotos.abrindoPagamento : pt.fotos.comprarEsta(brl(price))}
                    </button>

                  </div>
                )}
                {gift?.kind === "progress" && (
                  <div className="rounded-2xl border border-[var(--buky-line)] bg-[#111] p-3.5">
                    <p className="flex items-center justify-between gap-3 text-sm font-semibold">
                      <span className="flex items-center gap-2"><Gift size={16} className="text-[var(--buky-neon)]" /> {pt.fotos.cortesiaTitulo}</span>
                      <span>{pt.fotos.cortesiaProgresso(gift.found, gift.min)}</span>
                    </p>
                    <div className="mt-2 h-2 overflow-hidden rounded-full bg-[#2a2a2a]" role="progressbar" aria-label={pt.fotos.cortesiaTitulo} aria-valuemin={0} aria-valuemax={gift.min} aria-valuenow={Math.min(gift.found, gift.min)}>
                      <div className="h-full rounded-full bg-[var(--buky-neon)]" style={{ width: `${gift.min > 0 ? Math.min(100, (gift.found / gift.min) * 100) : 0}%` }} />
                    </div>
                    <p className="mt-2 text-xs text-[var(--buky-muted)]">{pt.fotos.cortesiaFalta}</p>
                  </div>
                )}
                {gift?.kind === "used" && (
                  <p className="text-center text-[13px] text-[var(--buky-muted)]">
                    {pt.fotos.cortesiaUsada(fmtDate(gift.nextAt, { day: "2-digit", month: "2-digit", year: "numeric" }))}
                  </p>
                )}
                {isAdmin && !freeMode && (
                  <button type="button" className="w-full py-2 text-sm text-[var(--buky-muted)] underline" disabled={downloading} onClick={() => void baixar(open)}>
                    {pt.fotos.baixarAdmin}
                  </button>
                )}
              </>
            )}
            <button type="button" className="w-full py-2 text-sm font-semibold text-white underline" onClick={() => usarNoKit(open)}>
              {pt.fotos.usarNoKit}
            </button>
          </div>
        </div>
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

      <Sheet open={Boolean(courtesy)} onClose={() => setCourtesy(null)} label={pt.fotos.cortesiaConfirmar}>
        {courtesy && (
          <>
            <Gift size={30} className="text-[var(--buky-neon)]" />
            <h2 className="font-buky mt-3 text-[28px] leading-none">{pt.fotos.cortesiaConfirmar}</h2>
            <p className="mt-3 text-[15px] leading-snug text-[var(--buky-muted)]">{pt.fotos.cortesiaConfirmarTexto(photoStatus?.freeRemaining ?? 1)}</p>
            <button type="button" className="buky-btn mt-5" disabled={downloading} onClick={() => { const m = courtesy; setCourtesy(null); void baixar(m); }}>
              {pt.fotos.cortesiaSim}
            </button>
            <button type="button" className="mt-2 w-full py-3 text-sm text-[var(--buky-muted)]" onClick={() => setCourtesy(null)}>
              {pt.comum.cancelar}
            </button>
          </>
        )}
      </Sheet>

      <Sheet open={Boolean(buy)} onClose={() => setBuy(null)} label={pt.fotos.comprarTitulo}>
        {buy && <>
          <Wallet size={30} className="text-[var(--buky-neon)]" />
          <h2 className="font-buky mt-3 text-[28px]">{pt.fotos.comprarTitulo}</h2>
          {buy.balanceCents < buy.purchase.amountCents ? <>
            <p className="mt-3">{pt.fotos.faltaSaldo(brl(buy.purchase.amountCents - buy.balanceCents), brl(buy.balanceCents))}</p>
            <button type="button" className="buky-btn mt-5" onClick={() => { writePendingPhotoPurchase(buy.purchase); navigate(`/app/perfil/saldo?valor=${buy.purchase.amountCents - buy.balanceCents}&voltar=fotos`); }}>{pt.fotos.recarregar}</button>
          </> : <>
            <p className="mt-3">{pt.fotos.confirmarSaldo(brl(buy.purchase.amountCents), brl(buy.balanceCents))}</p>
            <button type="button" className="buky-btn mt-5" disabled={paying} onClick={() => void pagar(buy.purchase)}>{pt.fotos.pagarSaldo(brl(buy.purchase.amountCents))}</button>
          </>}
          <button type="button" className="mt-2 w-full py-3" onClick={() => setBuy(null)}>{pt.comum.cancelar}</button>
        </>}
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
                if (ev.key !== event?.key) setPhotographerId(null);
                setEvent(ev);
                setPickEvent(false);
              }}
            />
          </div>
        )}
      </Sheet>
    </div>
  );
}
