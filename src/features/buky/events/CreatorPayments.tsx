import { useState, type FormEvent } from "react";
import { toast } from "sonner";
import { brl } from "@/lib/walletApi";
import { Badge, btnPrimary, card, dt, Field, inputCls } from "../admin/ui";
import { errorCode } from "./eventsApi";
import { bpsToPercent, payoutErrorMessage, useCreatorMe, useMyPayouts, useUpdateCreatorPayment, type CreatorPayment } from "./payoutsApi";

function PaymentForm({ creator }: { creator: CreatorPayment }) {
  const [name, setName] = useState(creator.display_name);
  const [pix, setPix] = useState(creator.pix_key ?? "");
  const update = useUpdateCreatorPayment();
  const save = async (event: FormEvent) => {
    event.preventDefault();
    try { await update.mutateAsync({ displayName: name.trim(), pixKey: pix.trim() }); toast.success("Dados de pagamento atualizados."); }
    catch (error) { toast.error(payoutErrorMessage(errorCode(error))); }
  };
  return <form className={`${card} space-y-3 p-4`} onSubmit={(event) => void save(event)}>
    <h2 className="text-lg font-bold">Dados de pagamento</h2>
    <p className="text-sm">O 3buk paga por Pix até 7 dias após o evento.</p>
    <Field label="Nome público"><input className={inputCls} value={name} onChange={(event) => setName(event.target.value)} /></Field>
    <Field label="Chave Pix"><input className={inputCls} value={pix} onChange={(event) => setPix(event.target.value)} /></Field>
    <button type="submit" className={btnPrimary} disabled={update.isPending}>Salvar</button>
  </form>;
}
function PaymentsList() {
  const payouts = useMyPayouts();
  return <section className={`${card} space-y-3 p-4`}><h2 className="text-lg font-bold">Meus pagamentos</h2>
    {payouts.isLoading ? <p>Carregando pagamentos...</p> : payouts.isError ? <p className="text-destructive">{payoutErrorMessage(errorCode(payouts.error))} <button type="button" className="underline" onClick={() => void payouts.refetch()}>Tentar novamente</button></p> : !payouts.data?.length ? <p>Nenhum pagamento encontrado.</p> : payouts.data.map((payout) => <article key={payout.event_id} className="space-y-1 border-t border-border pt-3 text-sm">
      <div className="flex flex-wrap items-center gap-2"><h3 className="mr-auto font-bold">{payout.event_title}</h3><Badge tone={payout.status === "paid" ? "green" : "yellow"}>{payout.status === "paid" ? "Pago" : "Pendente"}</Badge></div>
      <p>Bruto: {brl(payout.gross_cents)} · Sua parte: {brl(payout.creator_cents)} ({bpsToPercent(payout.creator_share_bps)})</p>
      <p>Previsão: {dt(payout.due_at)}</p>{payout.paid_at && <p>Pago em: {dt(payout.paid_at)}</p>}
    </article>)}
  </section>;
}
export default function CreatorPayments() {
  const creator = useCreatorMe();
  if (!creator.data || creator.isError) return null;
  return <div className="space-y-4"><PaymentForm key={creator.data.kind} creator={creator.data} /><PaymentsList /></div>;
}
