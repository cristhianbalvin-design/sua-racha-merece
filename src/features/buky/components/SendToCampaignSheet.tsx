import { useEffect, useRef, useState } from "react";
import { toast } from "sonner";
import { useAuth } from "@/contexts/AuthContext";
import { Sheet } from "./ui";
import { CycleStatus } from "./MonthlyRankingPanel";
import { cycleIsFrozen, getMonthCycle, useMonthCycle, useMonthlyRanking, useSendRanking, useSendStatus } from "../lib/monthlyRanking";
import { useSummary } from "../lib/hooks";
import { sendBreakdownText, sentToastText } from "../lib/sendBreakdown";

const errors: Record<string, string> = {
  authentication_required: "Entre na sua conta para enviar Bukys.",
  invalid_amount: "Informe uma quantidade válida de Bukys.",
  city_required: "Cadastre sua cidade no perfil antes de enviar.",
  insufficient_bukys: "Seu saldo de Bukys é insuficiente.",
  daily_send_limit: "Você atingiu o limite de 21 Bukys enviados hoje. Amanhã você pode enviar mais.",
  ranking_frozen: "O ranking está congelado. Tente novamente após a reabertura.",
  ranking_cycle_changed: "O ciclo mudou. Atualize os dados antes de enviar.",
  user_not_found: "Não foi possível encontrar seu perfil."
};

export default function SendToCampaignSheet({ open, balance, onClose }: { open: boolean; balance: number; onClose: () => void }) {
  const { user } = useAuth();
  const cycle = useMonthCycle();
  const ranking = useMonthlyRanking("city", 30);
  const send = useSendRanking();
  const summary = useSummary();
  const status = useSendStatus(open);
  // Lo que se puede enviar ahora: el saldo, sin pasar de lo que queda del tope diario.
  const remaining = status.data?.remaining ?? 0;
  const max = Math.min(balance, remaining);
  const found = summary.data?.found_total ?? 0;
  const gift = summary.data?.gift_total ?? 0;
  const submitting = useRef(false);
  const [amount, setAmount] = useState(1);
  const [checking, setChecking] = useState(false);
  const [uncertain, setUncertain] = useState(false);
  const [now, setNow] = useState(Date.now);
  const storageKey = `buky-ranking-uncertain:${user?.id ?? ""}`;
  useEffect(() => {
    if (!open) return;
    setNow(Date.now());
    const timer = window.setInterval(() => setNow(Date.now()), 1000);
    return () => window.clearInterval(timer);
  }, [open]);
  useEffect(() => {
    if (!open) return;
    setAmount(Math.max(1, max));
    try { setUncertain(sessionStorage.getItem(storageKey) === "1"); } catch { setUncertain(false); }
  }, [open, storageKey, max]);
  if (!open) return null;
  const frozen = ranking.data?.state === "frozen" || (cycle.data ? cycleIsFrozen(cycle.data, now) : true);
  const busy = checking || send.isPending;
  const change = (n: number) => setAmount(Math.max(1, Math.min(max, Math.round(n))));
  const submit = async () => {
    if (submitting.current || busy || uncertain || !Number.isInteger(amount) || amount < 1 || amount > max) return;
    submitting.current = true;
    setChecking(true);
    let current;
    try { current = await getMonthCycle(); } catch { toast.error("Não foi possível verificar o ciclo. Tente novamente."); setChecking(false); submitting.current = false; return; }
    if (cycleIsFrozen(current, Date.now())) { toast.error("O ranking está congelado."); void cycle.refetch(); setChecking(false); submitting.current = false; return; }
    // A RPC não recebe chave de idempotência. Ao perder a resposta, não repetir automaticamente.
    try { sessionStorage.setItem(storageKey, "1"); } catch { /* Mantém o bloqueio nesta tela se a resposta for incerta. */ }
    setUncertain(true);
    setChecking(false);
    try {
      await send.mutateAsync(amount);
      try { sessionStorage.removeItem(storageKey); } catch { /* Sem armazenamento disponível. */ }
      setUncertain(false);
      onClose();
      toast.success(sentToastText(amount, found, gift), { duration: 7000 });
    } catch (error) {
      const message = String((error as { message?: string })?.message ?? "");
      const code = Object.keys(errors).find((key) => message.includes(key));
      if (code) {
        try { sessionStorage.removeItem(storageKey); } catch { /* Sem armazenamento disponível. */ }
        setUncertain(false);
        toast.error(errors[code]);
        void cycle.refetch();
        void status.refetch();
      } else {
        toast.error("Não foi possível confirmar o envio. Confira seu saldo e o ranking antes de tentar novamente.");
      }
    } finally {
      submitting.current = false;
    }
  };
  return <Sheet open onClose={() => { if (!busy) onClose(); }} label="Enviar para o ranking mensal">
    <div className="max-h-[75svh] overflow-auto">
      <p className="buky-label text-[var(--buky-neon)]">Ranking mensal</p>
      <h2 className="font-buky mt-1 text-[32px]">Quantos Bukys enviar?</h2>
      <p className="text-sm text-[var(--buky-muted)]">Saldo disponível: {balance} Bukys. Você pode enviar até {status.data?.daily_limit ?? 21} Bukys por dia, em quantos envios quiser.</p>
      {status.data && <p className="mt-2 text-sm font-semibold" role="status">{status.data.remaining > 0 ? `Hoje você já enviou ${status.data.sent_today}. Ainda pode enviar ${status.data.remaining}.` : `Você já enviou ${status.data.sent_today} Bukys hoje, o limite do dia. Amanhã você pode enviar mais.`}</p>}
      {status.isError && <p className="mt-2 text-sm">Não foi possível verificar o limite de hoje. <button type="button" className="text-[var(--buky-neon)]" onClick={() => void status.refetch()}>Tentar novamente</button></p>}
      {frozen ? <p className="mt-3 rounded-xl border border-[#866b2d] bg-[#2a220f] p-3 text-sm text-[#ffd27a]" role="status">O ranking está congelado. Volta às 00:01.</p> : cycle.data && <CycleStatus cycle={cycle.data} />}
      {cycle.isError && <p className="mt-3 text-sm">Não foi possível verificar o ciclo. <button type="button" className="text-[var(--buky-neon)]" onClick={() => void cycle.refetch()}>Tentar novamente</button></p>}
      {balance < 1 && <p className="mt-3 text-sm text-[#ffd27a]">Você não tem Bukys disponíveis para enviar.</p>}
      <div className="mt-4 flex items-center justify-between gap-3">
        <button type="button" aria-label="Diminuir" className="h-12 w-12 rounded-full border border-[var(--buky-line)]" disabled={busy || uncertain || amount <= 1} onClick={() => change(amount - 1)}>−</button>
        <input aria-label="Quantidade de Bukys" type="number" min={1} max={max} value={amount} disabled={busy || uncertain || max < 1} onChange={(e) => setAmount(Number(e.target.value))} className="w-32 bg-transparent text-center font-buky text-5xl text-[var(--buky-neon)]" />
        <button type="button" aria-label="Aumentar" className="h-12 w-12 rounded-full border border-[var(--buky-line)]" disabled={busy || uncertain || amount >= max} onClick={() => change(amount + 1)}>+</button>
      </div>
      <div className="mt-3 flex gap-2">{[["Metade", Math.ceil(max / 2)], [max < balance ? `Até ${max}` : "Tudo", max]].map(([label, value]) => <button key={label} type="button" disabled={busy || uncertain || max < 1} className="flex-1 rounded-full border border-[var(--buky-line)] p-2" onClick={() => change(Number(value))}>{label}</button>)}</div>
      <p className="mt-3 text-sm text-[var(--buky-muted)]">O saldo não enviado permanece na sua bolsa para o próximo mês.</p>
      {summary.data && gift > 0 && <p className="mt-3 rounded-xl border border-[var(--buky-line)] p-3 text-sm" role="note">{sendBreakdownText(found, gift)}</p>}
      {uncertain && <div className="mt-3 rounded-xl border border-[#866b2d] p-3 text-sm text-[#ffd27a]"><p>Não foi possível confirmar o último envio. Confira seu saldo e sua posição antes de enviar novamente; uma nova tentativa pode criar outro envio.</p><button type="button" className="mt-2 font-semibold underline" onClick={() => { try { sessionStorage.removeItem(storageKey); } catch { /* Sem armazenamento disponível. */ } setUncertain(false); }}>Já conferi meu saldo e ranking</button></div>}
    </div>
    <button type="button" className="buky-btn mt-4" disabled={busy || uncertain || frozen || cycle.isError || status.isLoading || status.isError || max < 1 || amount < 1 || amount > max || !Number.isInteger(amount)} onClick={() => void submit()}>{busy ? "Enviando..." : `Enviar ${amount} Bukys`}</button>
    <button type="button" className="mt-2 w-full py-3 text-sm text-[var(--buky-muted)]" disabled={busy} onClick={onClose}>Fechar</button>
  </Sheet>;
}
