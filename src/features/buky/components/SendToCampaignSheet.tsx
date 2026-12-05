import { useEffect, useRef, useState } from "react";
import { toast } from "sonner";
import { Sheet } from "./ui";
import { useSendToCampaign } from "../lib/hooks";
import type { Campaign, CampaignPlan } from "../lib/api";

const errors: Record<string, string> = {
  authentication_required: "Entre na sua conta para enviar Bukys.", invalid_amount: "Informe uma quantidade válida de Bukys.",
  idempotency_key_required: "Não foi possível identificar o envio. Tente novamente.", city_required: "Cadastre sua cidade no perfil antes de enviar.",
  campaign_not_found: "Campanha não encontrada.", idempotency_key_reused: "Este envio não pode ser alterado. Tente novamente.",
  wrong_plan: "Esta campanha não corresponde ao seu plano.", campaign_closed: "Esta campanha já foi encerrada.",
  campaign_not_open: "Os envios desta campanha não estão abertos.", free_single_send: "No Freemium, é permitido só um envio por campanha.",
  insufficient_bukys: "Seu saldo de Bukys é insuficiente.", forbidden: "Você não tem permissão para este envio."
};
export default function SendToCampaignSheet({ campaign, balance, plan, resetOn, onClose }: { campaign: Campaign | null; balance: number; plan: CampaignPlan; resetOn: string | null; onClose: () => void }) {
  const send = useSendToCampaign();
  const [amount, setAmount] = useState(1);
  const [confirmed, setConfirmed] = useState(false);
  const [uncertain, setUncertain] = useState(false);
  const attempt = useRef<{ campaignId: string; amount: number; key: string } | null>(null);
  useEffect(() => {
    if (!campaign) return;
    // Un resultado incierto conserva la clave incluso al recargar la página.
    try { attempt.current = JSON.parse(sessionStorage.getItem("buky-campaign-attempt") ?? "null"); } catch { attempt.current = null; }
    if (attempt.current?.campaignId === campaign.id) { setAmount(attempt.current.amount); setUncertain(true); }
    else { setAmount(Math.max(1, balance)); setUncertain(false); }
    setConfirmed(false);
  }, [campaign?.id, balance]);
  if (!campaign) return null;
  const locked = attempt.current?.campaignId === campaign.id;
  const otherPending = !!attempt.current && !locked;
  const change = (n: number) => setAmount(Math.max(1, Math.min(balance, Math.round(n))));
  const submit = async () => {
    if (otherPending || !Number.isInteger(amount) || amount < 1 || (!locked && amount > balance)) return;
    attempt.current ??= { campaignId: campaign.id, amount, key: crypto.randomUUID() };
    sessionStorage.setItem("buky-campaign-attempt", JSON.stringify(attempt.current));
    try {
      await send.mutateAsync({ campaignId: attempt.current.campaignId, amount: attempt.current.amount, idempotencyKey: attempt.current.key });
      attempt.current = null; sessionStorage.removeItem("buky-campaign-attempt"); setUncertain(false); onClose(); toast.success("Bukys enviados para a campanha!");
    } catch (e) {
      const message = e instanceof Error ? e.message : String((e as { message?: string })?.message ?? "");
      const code = Object.keys(errors).find((key) => message.includes(key));
      if (code) { attempt.current = null; sessionStorage.removeItem("buky-campaign-attempt"); setUncertain(false); toast.error(errors[code]); }
      else { setUncertain(true); toast.error("Não foi possível confirmar o envio. Tente novamente com a mesma quantidade."); }
    }
  };
  return <Sheet open onClose={() => { if (!send.isPending) onClose(); }} label={campaign.name}>
    <div className="max-h-[75svh] overflow-auto">
      <p className="buky-label text-[var(--buky-neon)]">{campaign.name}</p><h2 className="font-buky mt-1 text-[32px]">Quantos Bukys enviar?</h2>
      <p className="text-sm text-[var(--buky-muted)]">Saldo disponível: {balance} Bukys</p>
      <div className="mt-4 flex items-center justify-between gap-3">
        <button type="button" aria-label="Diminuir" className="h-12 w-12 rounded-full border border-[var(--buky-line)]" disabled={locked || amount <= 1} onClick={() => change(amount - 1)}>−</button>
        <input aria-label="Quantidade de Bukys" type="number" min={1} max={balance} value={amount} disabled={locked} onChange={(e) => setAmount(Number(e.target.value))} className="w-32 bg-transparent text-center font-buky text-5xl text-[var(--buky-neon)]" />
        <button type="button" aria-label="Aumentar" className="h-12 w-12 rounded-full border border-[var(--buky-line)]" disabled={locked || amount >= balance} onClick={() => change(amount + 1)}>+</button>
      </div>
      <div className="mt-3 flex gap-2">{[["Metade", Math.ceil(balance / 2)], ["Tudo", balance]].map(([label, value]) => <button key={label} type="button" disabled={locked || balance < 1} className="flex-1 rounded-full border border-[var(--buky-line)] p-2" onClick={() => change(Number(value))}>{label}</button>)}</div>
      {plan === "free" && <label className="mt-4 flex gap-2 text-sm"><input type="checkbox" checked={confirmed} disabled={locked} onChange={(e) => setConfirmed(e.target.checked)} /> No Freemium, só um envio por campanha. Confirmo que não poderei desfazer este envio.</label>}
      <p className="mt-3 text-sm text-[var(--buky-muted)]">{resetOn ? `O saldo será zerado ao fim da campanha, em ${formatCampaignDate(resetOn)}; seu histórico não diminui.` : "O saldo é zerado ao fim de cada campanha; seu histórico não diminui."}</p>
      {otherPending && <p className="mt-2 text-sm text-[#ffd27a]">Há um envio pendente em outra campanha. Volte a ela para confirmar o envio.</p>}
      {uncertain && <p className="mt-2 text-sm text-[#ffd27a]">Confirme o envio pendente antes de alterar a quantidade.</p>}
    </div>
    <button type="button" className="buky-btn mt-4" disabled={send.isPending || otherPending || (!confirmed && plan === "free" && !locked) || amount < 1 || (!locked && amount > balance) || !Number.isInteger(amount)} onClick={submit}>{send.isPending ? "Enviando..." : `Enviar ${amount} Bukys`}</button>
    <button type="button" className="mt-2 w-full py-3 text-sm text-[var(--buky-muted)]" disabled={send.isPending} onClick={onClose}>Fechar</button>
  </Sheet>;
}
export function formatCampaignDate(date: string) { return date ? new Date(`${date.slice(0, 10)}T12:00:00Z`).toLocaleDateString("pt-BR", { timeZone: "UTC" }) : "—"; }
