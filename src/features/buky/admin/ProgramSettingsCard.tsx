import { useEffect, useState } from "react";
import { toast } from "sonner";
import { brl } from "@/lib/walletApi";
import { btnPrimary, card, Field, inputCls } from "./ui";
import { centsFromBrl, errorCode, eventErrorMessage, useProgramSettings, useSaveProgramSettings } from "../events/eventsApi";

/**
 * SQL 73: ajustes del programa que antes solo cambiaban por SQL.
 * Ediciones del Patrocínio 3BUK por año (R11), fotos de cortesía por año (R10) y compra de
 * participaciones por 3BUK con tope mensual (R05).
 */
export default function ProgramSettingsCard({ only }: { only?: "events" | "program" }) {
  const query = useProgramSettings();
  const save = useSaveProgramSettings();
  const [editions, setEditions] = useState("");
  const [freeFreemium, setFreeFreemium] = useState("");
  const [freePremium, setFreePremium] = useState("");
  const [houseOn, setHouseOn] = useState(true);
  const [cap, setCap] = useState("");
  useEffect(() => {
    if (!query.data) return;
    setEditions(String(query.data.sponsor_editions_per_year));
    setFreeFreemium(String(query.data.free_photos_freemium));
    setFreePremium(String(query.data.free_photos_premium));
    setHouseOn(query.data.house_enabled);
    setCap((query.data.house_monthly_cap_cents / 100).toFixed(2).replace(".", ","));
  }, [query.data]);
  if (query.isLoading) return <div className={`${card} p-4 text-sm`}>Carregando configurações…</div>;
  if (!query.data) return <div className={`${card} p-4 text-sm`}>Não foi possível carregar as configurações. <button type="button" className="underline" onClick={() => void query.refetch()}>Tentar novamente</button></div>;
  const d = query.data;
  const submit = async () => {
    const capCents = centsFromBrl(cap || "0");
    if (capCents === null) { toast.error("Informe o limite mensal em reais, por exemplo 200,00."); return; }
    try {
      await save.mutateAsync({ sponsor_editions_per_year: Number(editions), free_photos_freemium: Number(freeFreemium), free_photos_premium: Number(freePremium), house_enabled: houseOn, house_monthly_cap_cents: capCents });
      toast.success("Configurações salvas.");
    } catch (error) { toast.error(eventErrorMessage(errorCode(error))); }
  };
  return <section className={`${card} space-y-3 p-4`}>
    <h2 className="font-bold">Configurações</h2>
    {only !== "events" && <div className="grid gap-3 sm:grid-cols-3">
      <Field label="Edições do Patrocínio 3BUK por ano"><input className={inputCls} inputMode="numeric" value={editions} onChange={(e) => setEditions(e.target.value)} /></Field>
      <Field label="Fotos de cortesia por ano · Freemium"><input className={inputCls} inputMode="numeric" value={freeFreemium} onChange={(e) => setFreeFreemium(e.target.value)} /></Field>
      <Field label="Fotos de cortesia por ano · Premium"><input className={inputCls} inputMode="numeric" value={freePremium} onChange={(e) => setFreePremium(e.target.value)} /></Field>
    </div>}
    {only !== "program" && <div className="space-y-2">
      <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={houseOn} onChange={(e) => setHouseOn(e.target.checked)} />3BUK pode comprar participações para eventos chegarem ao mínimo</label>
      <Field label="Limite mensal de gasto da 3BUK (R$, 0 = sem limite)"><input className={inputCls} inputMode="decimal" value={cap} onChange={(e) => setCap(e.target.value)} /></Field>
      <p className="text-sm text-muted-foreground">Este mês: {d.house_month_spots} participações · {brl(d.house_month_spent_cents)}{d.house_monthly_cap_cents > 0 ? ` de ${brl(d.house_monthly_cap_cents)}` : ""}. Use como último recurso, depois dos avisos de divulgação.</p>
    </div>}
    <button type="button" className={btnPrimary} disabled={save.isPending} onClick={() => void submit()}>Salvar configurações</button>
  </section>;
}
