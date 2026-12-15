import { useState, type FormEvent } from "react";
import { Navigate, Route, Routes } from "react-router-dom";
import { toast } from "sonner";
import { brl } from "@/lib/walletApi";
import { Badge, btnGhost, btnPrimary, card, dt, Field, inputCls, SubTabs } from "./ui";
import { centsFromBrl, errorCode } from "../events/eventsApi";
import { bpsToPercent, payoutErrorMessage, percentToBps, useAdminPayouts, useAdminPhotoEarnings, useEventSettings, useMarkPayoutPaid, useMarkPhotoEarningsPaid, useSetEventSettings, type AdminPayout, type AdminPhotoEarning, type EventSettings, type PayoutStatus } from "../events/payoutsApi";

function SettingsForm({ settings }: { settings: EventSettings }) {
  const [eventSplit, setEventSplit] = useState(bpsToPercent(settings.event_split_creator_bps).replace("%", ""));
  const [photoSplit, setPhotoSplit] = useState(bpsToPercent(settings.event_photo_split_creator_bps).replace("%", ""));
  const [days, setDays] = useState(String(settings.event_payout_days));
  const [price, setPrice] = useState((settings.photo_price_cents / 100).toLocaleString("pt-BR", { minimumFractionDigits: 2, maximumFractionDigits: 2 }));
  const saveSettings = useSetEventSettings();
  const save = async (event: FormEvent) => {
    event.preventDefault();
    const eventBps = percentToBps(eventSplit);
    const photoBps = percentToBps(photoSplit);
    const cents = centsFromBrl(price);
    const parsedDays = Number(days);
    if (eventBps === null || photoBps === null) { toast.error(payoutErrorMessage("invalid_split")); return; }
    if (!/^\d+$/.test(days.trim()) || !Number.isSafeInteger(parsedDays)) { toast.error(payoutErrorMessage("invalid_days")); return; }
    if (cents === null) { toast.error(payoutErrorMessage("invalid_price")); return; }
    try { await saveSettings.mutateAsync({ eventSplitBps: eventBps, photoSplitBps: photoBps, payoutDays: parsedDays, photoPriceCents: cents }); toast.success("Ajustes salvos."); }
    catch (error) { toast.error(payoutErrorMessage(errorCode(error))); }
  };
  return <form className="space-y-3" onSubmit={(event) => void save(event)}>
    <p className="text-sm text-muted-foreground">Mudar o repasse afeta só eventos aprovados daqui para frente.</p>
    <Field label="Repasse de eventos (%)"><input className={inputCls} inputMode="decimal" value={eventSplit} onChange={(event) => setEventSplit(event.target.value)} /></Field>
    <Field label="Repasse de fotos extras (%)"><input className={inputCls} inputMode="decimal" value={photoSplit} onChange={(event) => setPhotoSplit(event.target.value)} /></Field>
    <Field label="Dias para pagar ao organizador"><input className={inputCls} inputMode="numeric" value={days} onChange={(event) => setDays(event.target.value)} /></Field>
    <Field label="Preço da foto (R$)"><input className={inputCls} inputMode="decimal" value={price} onChange={(event) => setPrice(event.target.value)} /></Field>
    <button type="submit" className={btnPrimary} disabled={saveSettings.isPending}>Salvar ajustes</button>
  </form>;
}
function SettingsSection() {
  const settings = useEventSettings();
  return <section className={`${card} space-y-3 p-4`}><h2 className="text-lg font-bold">Ajustes de eventos</h2>
    {settings.isLoading ? <p>Carregando ajustes...</p> : settings.isError ? <p className="text-destructive">{payoutErrorMessage(errorCode(settings.error))} <button type="button" className="underline" onClick={() => void settings.refetch()}>Tentar novamente</button></p> : settings.data && <SettingsForm settings={settings.data} />}
  </section>;
}
function CopyPix({ pix }: { pix: string | null }) {
  const copy = async () => {
    if (!pix) return;
    try { await navigator.clipboard.writeText(pix); toast.success("Chave Pix copiada."); }
    catch { toast.error("Não foi possível copiar a chave Pix."); }
  };
  return <p>Pix: {pix || "Sem chave Pix cadastrada"} {pix && <button type="button" className={btnGhost} onClick={() => void copy()}>Copiar</button>}</p>;
}
function PayoutCard({ payout }: { payout: AdminPayout }) {
  const [reference, setReference] = useState("");
  const [confirming, setConfirming] = useState(false);
  const markPaid = useMarkPayoutPaid();
  const pay = async () => {
    if (!window.confirm("Confirmar que este pagamento ao organizador foi realizado por Pix?")) return;
    try { await markPaid.mutateAsync({ payout: payout.id, pixReference: reference.trim() || null }); toast.success("Pagamento marcado como pago."); setConfirming(false); }
    catch (error) { toast.error(payoutErrorMessage(errorCode(error))); }
  };
  return <article className="space-y-2 border-t border-border pt-3 text-sm">
    <div className="flex flex-wrap items-center gap-2"><h3 className="mr-auto font-bold">{payout.event_title}</h3><Badge tone={payout.status === "paid" ? "green" : "yellow"}>{payout.status === "paid" ? "Pago" : "Pendente"}</Badge>{payout.overdue && <Badge tone="red">Atrasado</Badge>}{payout.close_is_test && <Badge tone="yellow">Teste</Badge>}</div>
    <p>{payout.creator_name} · {payout.creator_kind === "photographer" ? "Fotógrafo" : "Líder"}</p>
    {payout.close_is_test && <p className="text-destructive">Encerramento de teste: confira antes de pagar.</p>}
    <CopyPix pix={payout.pix_key} />
    <p>Bruto: {brl(payout.gross_cents)} · Repasse: {brl(payout.creator_cents)} ({bpsToPercent(payout.creator_share_bps)}) · Plataforma: {brl(payout.platform_cents)}</p>
    <p>Previsão: {dt(payout.due_at)}{payout.paid_at && <> · Pago em: {dt(payout.paid_at)}</>}</p>
    {payout.pix_reference && <p>Referência Pix: {payout.pix_reference}</p>}
    {payout.status === "pending" && (confirming ? <div className="space-y-2"><Field label="Referência Pix opcional"><input className={inputCls} value={reference} onChange={(event) => setReference(event.target.value)} /></Field><div className="flex gap-2"><button type="button" className={btnPrimary} disabled={markPaid.isPending} onClick={() => void pay()}>Confirmar pagamento</button><button type="button" className={btnGhost} onClick={() => setConfirming(false)}>Cancelar</button></div></div> : <button type="button" className={btnPrimary} onClick={() => setConfirming(true)}>Marcar como pago</button>)}
  </article>;
}
function PayoutsSection() {
  const [status, setStatus] = useState<PayoutStatus | "">("pending");
  const payouts = useAdminPayouts(status || null);
  return <section className={`${card} space-y-3 p-4`}><div className="flex flex-wrap items-end gap-3"><h2 className="mr-auto text-lg font-bold">Pagamentos a organizadores</h2><label className="text-sm">Estado<select className={inputCls} value={status} onChange={(event) => setStatus(event.target.value as PayoutStatus | "")}><option value="pending">Pendentes</option><option value="paid">Pagos</option><option value="">Todos</option></select></label></div>
    {payouts.isLoading ? <p>Carregando pagamentos...</p> : payouts.isError ? <p className="text-destructive">{payoutErrorMessage(errorCode(payouts.error))} <button type="button" className="underline" onClick={() => void payouts.refetch()}>Tentar novamente</button></p> : !payouts.data?.length ? <p>Nenhum pagamento encontrado.</p> : payouts.data.map((payout) => <PayoutCard key={payout.id} payout={payout} />)}
  </section>;
}
function PhotoEarningCard({ earning }: { earning: AdminPhotoEarning }) {
  const [reference, setReference] = useState("");
  const [confirming, setConfirming] = useState(false);
  const markPaid = useMarkPhotoEarningsPaid();
  const pay = async () => {
    if (!window.confirm("Confirmar que os ganhos pendentes deste fotógrafo foram pagos por Pix?")) return;
    try { const result = await markPaid.mutateAsync({ photographer: earning.photographer_id, pixReference: reference.trim() || null }); toast.success(`${result.count} ganho(s) marcado(s) como pago(s): ${brl(result.cents)}.`); setConfirming(false); }
    catch (error) { toast.error(payoutErrorMessage(errorCode(error))); }
  };
  return <article className="space-y-2 border-t border-border pt-3 text-sm"><h3 className="font-bold">{earning.name}</h3>
    {earning.email && <p>{earning.email}</p>}<CopyPix pix={earning.pix_key} />
    <p>Pendente: {brl(earning.pending_cents)} ({earning.pending_count}) · Pago: {brl(earning.paid_cents)}</p>
    {earning.last_earning_at && <p>Último ganho: {dt(earning.last_earning_at)}</p>}
    {earning.pending_count > 0 && (confirming ? <div className="space-y-2"><Field label="Referência Pix opcional"><input className={inputCls} value={reference} onChange={(event) => setReference(event.target.value)} /></Field><div className="flex gap-2"><button type="button" className={btnPrimary} disabled={markPaid.isPending} onClick={() => void pay()}>Confirmar pagamento</button><button type="button" className={btnGhost} onClick={() => setConfirming(false)}>Cancelar</button></div></div> : <button type="button" className={btnPrimary} onClick={() => setConfirming(true)}>Marcar como pago</button>)}
  </article>;
}
function PhotoEarningsSection() {
  const earnings = useAdminPhotoEarnings();
  return <section className={`${card} space-y-3 p-4`}><h2 className="text-lg font-bold">Ganhos de fotos</h2>
    {earnings.isLoading ? <p>Carregando ganhos...</p> : earnings.isError ? <p className="text-destructive">{payoutErrorMessage(errorCode(earnings.error))} <button type="button" className="underline" onClick={() => void earnings.refetch()}>Tentar novamente</button></p> : !earnings.data?.length ? <p>Nenhum ganho encontrado.</p> : earnings.data.map((earning) => <PhotoEarningCard key={earning.photographer_id} earning={earning} />)}
  </section>;
}
/** Pagamentos de eventos: /admin/buky/pagamentos-eventos (repasses), /fotos (ganhos) e /ajustes. */
export default function AdminPagos() {
  const pending = useAdminPayouts("pending");
  return <div>
    <SubTabs label="Pagamentos de eventos" tabs={[
      { to: "/admin/buky/pagamentos-eventos", label: "Repasses a organizadores", end: true, count: pending.data?.length },
      { to: "/admin/buky/pagamentos-eventos/fotos", label: "Ganhos de fotos" },
      { to: "/admin/buky/pagamentos-eventos/ajustes", label: "Ajustes de eventos" },
    ]} />
    <Routes>
      <Route index element={<PayoutsSection />} />
      <Route path="fotos" element={<PhotoEarningsSection />} />
      <Route path="ajustes" element={<SettingsSection />} />
      <Route path="*" element={<Navigate to="/admin/buky/pagamentos-eventos" replace />} />
    </Routes>
  </div>;
}
