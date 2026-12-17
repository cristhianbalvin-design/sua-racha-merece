import { toast } from "sonner";
import { Sheet } from "../components/ui";
import { errorCode, eventErrorMessage, useCreatorEventActions, type CreatorEvent } from "./eventsApi";

/** Hoja «Cancelar evento?» compartida por Meus eventos y el detalle del evento propio. */
export default function CancelEventSheet({ event, onClose, onCancelled }: { event: Pick<CreatorEvent, "id" | "status"> | null; onClose: () => void; onCancelled?: () => void }) {
  const { cancel } = useCreatorEventActions();
  const confirm = async () => {
    if (!event) return;
    try {
      await cancel.mutateAsync(event.id);
      toast.success("Evento cancelado.");
      onClose();
      onCancelled?.();
    } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  return <Sheet open={!!event} onClose={onClose} label="Cancelar evento">
    <h2 className="font-buky text-[28px]">Cancelar evento?</h2>
    <p className="mt-3 text-sm text-[var(--buky-muted)]">{event?.status === "published" ? "Todos os inscritos serão avisados e recebem de volta no saldo o valor pago." : "O evento não será publicado."}</p>
    <button type="button" className="buky-btn mt-5" disabled={cancel.isPending} onClick={() => void confirm()}>Cancelar evento</button>
    <button type="button" className="mt-2 h-11 w-full text-sm font-semibold text-[var(--buky-muted)]" onClick={onClose}>Voltar</button>
  </Sheet>;
}
