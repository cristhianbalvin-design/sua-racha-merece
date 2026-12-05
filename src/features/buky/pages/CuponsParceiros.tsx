import { useEffect, useState } from "react";
import QRCode from "qrcode";
import { Link } from "react-router-dom";
import { toast } from "sonner";
import { pt } from "../i18n";
import { ErrorBox, ScreenHeader, Sheet, Spinner, fmtDate } from "../components/ui";
import { useDownloadPartnerCoupon, useMyPartnerCoupons, usePartnerCouponCatalog } from "../lib/hooks";
import type { MyPartnerCoupon, PartnerCoupon, PartnerCouponDownload, PartnerCouponKind } from "../lib/api";
import { couponCountdown, partnerCouponError } from "../lib/partnerCoupons";

const t = pt.cuponsParceiros;
type Selected = { download: PartnerCouponDownload; title: string; instructions: string | null; status: MyPartnerCoupon["status"] };

export default function CuponsParceiros() {
  const [kind, setKind] = useState<PartnerCouponKind>("physical");
  const [selected, setSelected] = useState<Selected | null>(null);
  const [qr, setQr] = useState("");
  const [qrFailed, setQrFailed] = useState(false);
  const [now, setNow] = useState(Date.now());
  const catalog = usePartnerCouponCatalog(kind);
  const history = useMyPartnerCoupons();
  const download = useDownloadPartnerCoupon();
  useEffect(() => {
    if (!selected) return;
    setNow(Date.now());
    const timer = window.setInterval(() => setNow(Date.now()), 1000);
    return () => window.clearInterval(timer);
  }, [selected]);
  useEffect(() => {
    let cancelled = false;
    setQr(""); setQrFailed(false);
    if (selected?.download.token) void QRCode.toDataURL(`https://www.3buk.com/patrocinador/validar/${encodeURIComponent(selected.download.token)}`, { width: 220, margin: 2 }).then((url) => { if (!cancelled) setQr(url); }).catch(() => { if (!cancelled) setQrFailed(true); });
    return () => { cancelled = true; };
  }, [selected?.download.token]);
  const current = selected && history.data?.find((item) => item.id === selected.download.id);
  const status = current?.status === "redeemed" ? "redeemed" : selected?.status === "redeemed" ? "redeemed" : selected && (selected.status === "expired" || current?.status === "expired" || Date.parse(selected.download.expires_at) <= now) ? "expired" : "active";
  const openCatalog = async (c: PartnerCoupon) => {
    if (c.active_download) { setSelected({ download: c.active_download, title: c.title, instructions: c.redeem_instructions, status: "active" }); return; }
    try {
      const result = await download.mutateAsync(c.id);
      setSelected({ download: result.download, title: c.title, instructions: c.redeem_instructions, status: "active" });
    } catch (error) { toast.error(partnerCouponError(error)); void catalog.refetch(); }
  };
  return <div className="pb-8">
    <ScreenHeader title={t.titulo} />
    <div className="px-6">
      <Link to="/app/patrocinio" className="text-sm text-[var(--buky-muted)]">← Patrocínio</Link>
      <p className="mt-3 text-[var(--buky-muted)]">{t.subtitulo}</p>
      <div className="mt-5 flex gap-2" role="tablist" aria-label={t.titulo}>
        {(["physical", "digital"] as const).map((k) => <button key={k} type="button" role="tab" aria-selected={kind === k} onClick={() => setKind(k)} className={`flex-1 rounded-full border px-4 py-3 ${kind === k ? "border-[var(--buky-neon)] text-[var(--buky-neon)]" : "border-[var(--buky-line)]"}`}>{k === "physical" ? t.fisicos : t.digitais}</button>)}
      </div>
      {catalog.isLoading ? <Spinner label={t.carregar} /> : catalog.isError ? <ErrorBox message={t.erroCarregar} onRetry={() => void catalog.refetch()} /> : !catalog.data?.length ? <p className="py-6 text-sm text-[var(--buky-muted)]">{t.vazio}</p> : <ul className="mt-3">
        {catalog.data.map((c) => {
          const remaining = Math.max(0, c.monthly_limit - c.used_this_month);
          const reason = !c.can_download && !c.active_download ? c.stock_left === 0 ? t.esgotado : remaining === 0 ? t.limiteAtingido : t.indisponivel : null;
          return <li key={c.id} className="buky-row py-4">
            <div className="flex items-center gap-3">{c.sponsor.logo_url && <img src={c.sponsor.logo_url} alt="" className="h-10 w-10 rounded-full object-cover" />}<span className="font-semibold">{c.sponsor.name}</span></div>
            {c.image_url && <img src={c.image_url} alt="" className="mt-3 max-h-40 w-full rounded-xl object-cover" />}
            <h2 className="mt-2 text-lg font-semibold">{c.title}</h2><p className="text-[var(--buky-neon)]">{c.benefit}</p>
            {c.description && <p className="text-sm text-[var(--buky-muted)]">{c.description}</p>}
            <p className="mt-2 text-sm text-[var(--buky-muted)]">{c.valid_until ? `${t.validade} ${fmtDate(c.valid_until, { dateStyle: "short" })}` : t.semValidade} · {t.limite(remaining)}{c.stock_left != null ? ` · ${t.estoque(c.stock_left)}` : ""}</p>
            {reason && <p className="mt-2 text-sm text-[var(--buky-muted)]">{reason}</p>}
            <button type="button" disabled={Boolean(reason) || download.isPending} onClick={() => void openCatalog(c)} className="buky-btn mt-3 disabled:opacity-50">{c.active_download ? t.ver : t.baixar}</button>
          </li>;
        })}</ul>}
      <h2 className="font-buky mt-8 text-2xl">{t.meus}</h2>
      {history.isLoading ? <Spinner label={t.carregar} /> : history.isError ? <ErrorBox message={t.erroCarregar} onRetry={() => void history.refetch()} /> : !history.data?.length ? <p className="py-4 text-sm text-[var(--buky-muted)]">{t.historicoVazio}</p> : <ul>{history.data.map((item) => <li key={item.id} className="buky-row py-3"><button type="button" className="w-full text-left" onClick={() => setSelected({ download: item, title: item.coupon.title, instructions: item.coupon.redeem_instructions, status: item.status })}><span className="block font-semibold">{item.coupon.title}</span><span className="text-sm text-[var(--buky-muted)]">{item.coupon.sponsor_name} · {item.status === "redeemed" ? t.resgatado : item.status === "expired" || Date.parse(item.expires_at) <= Date.now() ? t.vencido : t.vigente}</span></button></li>)}</ul>}
    </div>
    <Sheet open={Boolean(selected)} onClose={() => setSelected(null)} label={t.ver}>
      {selected && <div className="max-h-[70svh] overflow-auto text-center"><h2 className="text-xl font-semibold">{selected.title}</h2><p className="mt-2 text-[var(--buky-neon)]">{status === "active" ? t.vigente : status === "redeemed" ? t.resgatado : t.vencido}</p><p className="mt-3 break-all text-2xl font-bold">{selected.download.code}</p>{qr && <img src={qr} alt={t.qrAlt} className="mx-auto mt-4 h-[180px] w-[180px] rounded-xl" />}{qrFailed && <p className="mt-3 text-sm">{t.qrErro}</p>}{status === "active" && <p className="mt-3">{t.expira}: {couponCountdown(selected.download.expires_at, now)}</p>}<p className="mt-3 text-sm text-[var(--buky-muted)]">{t.validade} {fmtDate(selected.download.expires_at, { dateStyle: "short", timeStyle: "short" })}</p><p className="mt-4 font-semibold">{t.instrucoes}</p><p className="mt-1 text-sm">{selected.instructions || t.semInstrucoes}</p><button type="button" onClick={() => setSelected(null)} className="buky-btn mt-5">{t.fechar}</button></div>}
    </Sheet>
  </div>;
}
