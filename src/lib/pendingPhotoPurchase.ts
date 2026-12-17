// La selección temporal nunca contiene URL originales y caduca después de dos horas.
// localStorage (no localStorage): en la app, el sistema puede cerrar la WebView mientras el atleta paga la recarga.
export type PendingPhotoPurchase = { photos: { id: string; preview_url: string | null }[]; amountCents: number; createdAt: number };
const KEY = "buky_pending_photo_purchase";
export function readPendingPhotoPurchase(): PendingPhotoPurchase | null {
  try {
    const raw = localStorage.getItem(KEY);
    if (!raw) return null;
    const p = JSON.parse(raw) as PendingPhotoPurchase;
    if (!Array.isArray(p.photos) || p.photos.length < 1 || p.photos.length > 20 || !p.photos.every(x => typeof x.id === "string" && (typeof x.preview_url === "string" || x.preview_url === null)) || !Number.isFinite(p.amountCents) || p.amountCents <= 0 || !Number.isFinite(p.createdAt) || p.createdAt > Date.now() || Date.now() - p.createdAt >= 7200000) throw new Error();
    return p;
  } catch { try { localStorage.removeItem(KEY); } catch { /* sin almacenamiento */ } return null; }
}
export function writePendingPhotoPurchase(p: PendingPhotoPurchase) { try { localStorage.setItem(KEY, JSON.stringify(p)); } catch { /* sin almacenamiento: la compra se rehace al volver */ } }
export function clearPendingPhotoPurchase() { try { localStorage.removeItem(KEY); } catch { /* sin almacenamiento */ } }
