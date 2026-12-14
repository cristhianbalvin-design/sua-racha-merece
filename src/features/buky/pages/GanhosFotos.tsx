import { brl } from "@/lib/walletApi";
import { Badge, card, dt } from "../admin/ui";
import { errorCode } from "../events/eventsApi";
import { payoutErrorMessage, useMyPhotoEarnings } from "../events/payoutsApi";

export default function GanhosFotos() {
  const earnings = useMyPhotoEarnings();
  if (earnings.isLoading) return <p>Carregando ganhos...</p>;
  if (earnings.isError) return <p className="text-destructive">{payoutErrorMessage(errorCode(earnings.error))} {errorCode(earnings.error) !== "not_photographer" && <button type="button" className="underline" onClick={() => void earnings.refetch()}>Tentar novamente</button>}</p>;
  if (!earnings.data) return null;
  return <main className="space-y-4"><h1 className="text-xl font-bold">Ganhos de fotos</h1>
    <section className={`${card} space-y-2 p-4`}><p>O 3buk repassa o percentual combinado com o 3buk do valor das fotos extras vendidas, por Pix.</p><p>Pendente: <strong>{brl(earnings.data.pending_cents)}</strong> · Pago: <strong>{brl(earnings.data.paid_cents)}</strong></p></section>
    <section className={`${card} space-y-3 p-4`}><h2 className="text-lg font-bold">Últimos ganhos</h2>
      {!earnings.data.items.length ? <p>Nenhum ganho encontrado.</p> : earnings.data.items.map((item, index) => <article key={`${item.event_photo_id}-${item.created_at}-${index}`} className="space-y-1 border-t border-border pt-3 text-sm">
        <div className="flex flex-wrap items-center gap-2"><span className="mr-auto">{dt(item.created_at)}</span><Badge tone={item.status === "paid" ? "green" : "yellow"}>{item.status === "paid" ? "Pago" : "Pendente"}</Badge></div>
        <p>Valor bruto: {brl(item.gross_cents)} · Sua parte: {brl(item.creator_cents)}</p>
      </article>)}
    </section>
  </main>;
}
