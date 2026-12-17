import { useCallback, useEffect, useState } from "react";
import { Link, useSearchParams } from "react-router-dom";
import { useInfiniteQuery, useQueryClient } from "@tanstack/react-query";
import { App as CapApp } from "@capacitor/app";
import { ChevronLeft, Download } from "lucide-react";
import { toast } from "sonner";
import CpfDialog from "@/components/CpfDialog";
import { apiGetMyDownloads, type LibraryItem } from "@/lib/libraryApi";
import { IS_NATIVE } from "@/lib/platform";
import { apiSyncPayments } from "@/lib/walletApi";
import { pt } from "../i18n";
import { ErrorBox, Spinner } from "../components/ui";
import { downloadPhoto, saveErrorMessage } from "../lib/fotos";

const PAGE = 24;
const NOTICE: Record<string, string> = {
  success: pt.fotos.pagamentoRecebido,
  pending: pt.fotos.pagamentoPendente,
  failure: pt.fotos.pagamentoFalhou,
};

/** Fotos compradas o de cortesía. Es también el regreso de Mercado Pago (?pagamento=success|pending|failure). */
export default function MinhasFotos() {
  const qc = useQueryClient();
  const [params, setParams] = useSearchParams();
  const [notice, setNotice] = useState<string | null>(null);
  const [saving, setSaving] = useState<string | null>(null);
  const [cpfItem, setCpfItem] = useState<LibraryItem | null>(null);
  const list = useInfiniteQuery({
    queryKey: ["my-photos"],
    queryFn: ({ pageParam }) => apiGetMyDownloads(pageParam, PAGE),
    initialPageParam: 0,
    getNextPageParam: (last, pages) => {
      const loaded = pages.reduce((n, p) => n + p.items.length, 0);
      return last.items.length > 0 && loaded < last.total ? loaded : undefined;
    },
  });
  const items = list.data?.pages.flatMap((p) => p.items) ?? [];

  /** Respaldo del webhook: pregunta por pagos pendientes y actualiza la lista. */
  const sync = useCallback(async () => {
    const r = await apiSyncPayments().catch(() => ({ applied: false }));
    if (r.applied) setNotice(pt.fotos.pagamentoConfirmado);
    for (const key of ["my-photos", "photo-owned", "photo-status", "wallet"]) void qc.invalidateQueries({ queryKey: [key] });
  }, [qc]);

  useEffect(() => {
    void sync();
    if (!IS_NATIVE) return;
    const listener = CapApp.addListener("resume", () => void sync());
    return () => { void listener.then((handle) => handle.remove()); };
  }, [sync]);

  const returned = params.get("pagamento");
  useEffect(() => {
    if (!returned) return;
    setNotice(NOTICE[returned] ?? null);
    setParams({}, { replace: true });
    if (returned === "failure") return;
    // Sin cancelar al limpiar la URL: la aprobación puede tardar unos segundos.
    for (const ms of [3000, 10_000, 25_000]) window.setTimeout(() => void sync(), ms);
  }, [returned, setParams, sync]);

  const baixar = async (item: LibraryItem) => {
    setSaving(item.eventPhotoId);
    try {
      const r = await downloadPhoto({ id: item.eventPhotoId, image_url: item.imageUrl });
      if (r.ok) toast.success(IS_NATIVE ? pt.fotos.baixada : pt.fotos.baixadaWeb);
      else if (r.cpfRequired) setCpfItem(item);
      else toast.error(r.message ?? pt.comum.erro, { duration: 8000 });
    } catch (e) {
      toast.error(saveErrorMessage(e), { duration: 8000 });
    } finally {
      setSaving(null);
    }
  };

  return (
    <div className="px-6 pb-6 pt-[calc(env(safe-area-inset-top,0px)+16px)]">
      {cpfItem && <CpfDialog onClose={() => setCpfItem(null)} onSaved={() => { const item = cpfItem; setCpfItem(null); void baixar(item); }} />}
      <Link to="/app/fotos" className="-ml-1 inline-flex items-center gap-1 py-2 text-sm text-[var(--buky-muted)]">
        <ChevronLeft size={18} /> {pt.fotos.titulo}
      </Link>
      <h1 className="font-buky mt-1 text-[clamp(30px,9vw,38px)] leading-none">{pt.fotos.minhas}</h1>
      <p className="mt-3 text-[15px] text-[var(--buky-muted)]">{pt.fotos.minhasSub}</p>
      {notice && <p role="status" className="mt-4 rounded-2xl border border-[var(--buky-neon)] bg-[#0f130e] p-4 text-[15px]">{notice}</p>}

      {list.isLoading ? <Spinner label={pt.comum.carregando} /> : list.isError ? <ErrorBox message={pt.comum.erro} onRetry={() => void list.refetch()} /> : items.length === 0 ? (
        <div className="py-10">
          <p className="text-[16px] font-semibold">{pt.fotos.minhasVazio}</p>
          <Link to="/app/fotos" className="buky-btn mt-5">{pt.fotos.buscarFotos}</Link>
        </div>
      ) : (
        <ul className="mt-5 grid grid-cols-2 gap-3">
          {items.map((item, i) => (
            <li key={item.eventPhotoId} className="overflow-hidden rounded-2xl border border-[var(--buky-line)] bg-[#111]">
              <img src={item.imageUrl} alt={`Foto ${i + 1}`} loading="lazy" className="aspect-[3/4] w-full object-cover" />
              <button
                type="button"
                className="flex min-h-12 w-full items-center justify-center gap-2 text-sm font-semibold text-[var(--buky-neon)] disabled:opacity-50"
                aria-label={`${pt.fotos.baixar} ${i + 1}`}
                disabled={saving !== null}
                onClick={() => void baixar(item)}
              >
                <Download size={16} /> {saving === item.eventPhotoId ? pt.fotos.baixando : pt.fotos.baixar}
              </button>
            </li>
          ))}
        </ul>
      )}
      {list.hasNextPage && (
        <button type="button" className="mt-4 rounded-full border border-[var(--buky-line)] px-4 py-2 text-sm" disabled={list.isFetchingNextPage} onClick={() => void list.fetchNextPage()}>
          {pt.fotos.verMais}
        </button>
      )}
    </div>
  );
}
