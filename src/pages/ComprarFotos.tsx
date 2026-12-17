import { useEffect, useState } from "react";
import { useLocation } from "react-router-dom";
import { appDeepLink } from "@/config/appLinks";
import { apiCreatePhotoCheckout, apiViewPhotoLink, purchaseErrorMessage, type PhotoLink } from "@/lib/photoPurchaseApi";
import { brl } from "@/lib/walletApi";

const primary = "flex min-h-14 w-full items-center justify-center rounded-full bg-[#39ff14] px-6 text-lg font-black italic uppercase text-black disabled:opacity-50";

/**
 * Pago de fotos abierto desde la app (/comprar-fotos#t=…). Pública, sin iniciar sesión: el enlace de un solo
 * uso solo permite pagar esas fotos. Al pagar vuelve a /pagamento-concluido, que reabre la app.
 */
export default function ComprarFotos() {
  const { hash } = useLocation();
  const token = new URLSearchParams(hash.slice(1)).get("t") ?? "";
  const [link, setLink] = useState<PhotoLink | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [paying, setPaying] = useState(false);

  useEffect(() => {
    let cancelled = false;
    setLink(null);
    setError(null);
    apiViewPhotoLink(token)
      .then((l) => { if (!cancelled) setLink(l); })
      .catch((e) => { if (!cancelled) setError(purchaseErrorMessage(e)); });
    return () => { cancelled = true; };
  }, [token]);

  // Si vuelve atrás desde Mercado Pago, Safari restaura la página tal como estaba: el enlace ya se usó.
  useEffect(() => {
    const onShow = (e: PageTransitionEvent) => { if (e.persisted) window.location.reload(); };
    window.addEventListener("pageshow", onShow);
    return () => window.removeEventListener("pageshow", onShow);
  }, []);

  const pay = async () => {
    if (paying) return;
    setPaying(true);
    try {
      window.location.assign(await apiCreatePhotoCheckout({ token }));
    } catch (e) {
      setError(purchaseErrorMessage(e));
      setPaying(false);
    }
  };

  const n = link?.photos.length ?? 0;
  return (
    <main className="mx-auto flex min-h-[100svh] max-w-md flex-col bg-black px-6 py-8 text-white">
      <p className="text-sm font-bold uppercase tracking-[0.14em] text-[#39ff14]">3buk</p>
      <h1 className="mt-3 text-3xl font-black italic uppercase">{n === 1 ? "Comprar foto" : "Comprar fotos"}</h1>
      {error ? (
        <div role="alert">
          <p className="mt-4 text-[17px]">{error}</p>
          <p className="mt-2 text-[15px] text-[#b3b3b3]">Volte ao app e toque em Comprar de novo para gerar outro link.</p>
          <a href={appDeepLink("/app/fotos")} className={`${primary} mt-8`}>Voltar ao app</a>
        </div>
      ) : !link ? (
        <p role="status" className="mt-6 text-[#b3b3b3]">Carregando…</p>
      ) : (
        <>
          <ul className={`mt-6 grid gap-2 ${n === 1 ? "grid-cols-1" : "grid-cols-3"}`}>
            {link.photos.map((p, i) => (
              <li key={p.id} className="relative aspect-[3/4] overflow-hidden rounded-xl bg-[#1a1a1a]">
                {p.imageUrl ? <img src={p.imageUrl} alt={`Foto ${i + 1}`} className={`h-full w-full ${n === 1 ? "object-contain" : "object-cover"}`} /> : <span className="flex h-full w-full items-center justify-center p-2 text-center text-xs text-[var(--buky-muted)]">Prévia em preparação</span>}
                <span aria-hidden className="pointer-events-none absolute inset-0 flex items-center justify-center text-2xl font-black italic text-white/50">3BUK</span>
              </li>
            ))}
          </ul>
          <div className="mt-6 flex items-baseline justify-between">
            <span className="text-[#b3b3b3]">{n} × {brl(link.priceCents)}</span>
            <span className="text-2xl font-black">{brl(link.amountCents)}</span>
          </div>
          <button type="button" className={`${primary} mt-6`} disabled={paying} onClick={() => void pay()}>
            {paying ? "Abrindo…" : "Pagar com Mercado Pago"}
          </button>
          <p className="mt-3 text-center text-sm text-[#b3b3b3]">Pix ou cartão. Depois do pagamento, baixe as fotos no app.</p>
        </>
      )}
    </main>
  );
}
