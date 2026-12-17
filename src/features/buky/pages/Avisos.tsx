import { useState } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { Link, useNavigate } from "react-router-dom";
import { Bell, CalendarDays, Check, ChevronLeft, Gift, Star, Wallet, type LucideIcon } from "lucide-react";
import { toast } from "sonner";
import { useAuth } from "@/contexts/AuthContext";
import { supabase } from "@/lib/supabase";
import { useAvisos, type Aviso } from "../lib/avisosApi";
import { avisos } from "../i18n";
import { fmtDate } from "../components/ui";

/** Ícono por tipo de aviso. */
function avisoIcon(type: string): LucideIcon {
  if (type === "event_creator_approved") return Check;
  if (type.startsWith("event_")) return CalendarDays;
  if (type.startsWith("premium_") || type.startsWith("wallet_")) return Wallet;
  if (type.startsWith("buky_raffle_") || type.startsWith("buky_prize_") || type === "buky_gift") return Gift;
  if (type.startsWith("buky_")) return Star;
  return Bell;
}
/** Destino al tocar un aviso (o null si no abre nada). */
export function avisoDestination(type: string): string | null {
  // event_org_*: avisos al organizador (SQL 67).
  if (type.startsWith("event_org_") || ["event_creator_approved", "event_approved", "event_rejected", "event_payout_paid"].includes(type)) return "/app/eventos/meus";
  // SQL 73: faltan pocas plazas en un evento de tu ciudad; aviso de evento bajo el mínimo para el admin.
  if (type === "event_new_in_city" || type === "event_almost_min") return "/app/eventos";
  if (type === "event_admin_below_min") return "/admin/buky/eventos";
  // buky_gift: regalo de Bukys del administrador (SQL 68).
  if (type === "buky_gift") return "/app/bolsa";
  if (type.startsWith("event_")) return "/app/eventos?aba=inscricoes";
  if (["buky_raffle_won", "buky_raffle_substitute", "buky_prize_redeemed"].includes(type)) return "/app/campanhas?aba=resultados";
  return null;
}
function dayLabel(iso: string) {
  const key = fmtDate(iso, { dateStyle: "short" });
  const today = fmtDate(new Date().toISOString(), { dateStyle: "short" });
  const yesterday = fmtDate(new Date(Date.now() - 86400000).toISOString(), { dateStyle: "short" });
  return key === today ? "Hoje" : key === yesterday ? "Ontem" : fmtDate(iso, { day: "2-digit", month: "long" });
}

export default function Avisos() {
  const { user } = useAuth();
  const [limit, setLimit] = useState(50);
  const query = useAvisos(limit);
  const qc = useQueryClient();
  const navigate = useNavigate();
  async function mark(id?: string) {
    if (!user) return false;
    let req = supabase.from("notifications").update({ read: true }).eq("user_id", user.id);
    req = id ? req.eq("id", id) : req.eq("read", false);
    const { error } = await req;
    if (error) { toast.error("Não foi possível marcar como lido."); return false; }
    await qc.invalidateQueries({ queryKey: ["buky-avisos", user.id] });
    return true;
  }
  const open = async (n: Aviso) => {
    if (!n.read) await mark(n.id);
    const to = avisoDestination(n.type);
    if (to) navigate(to);
  };
  const groups = (query.data ?? []).reduce<{ label: string; items: Aviso[] }[]>((acc, n) => {
    const label = dayLabel(n.created_at);
    const last = acc[acc.length - 1];
    if (last?.label === label) last.items.push(n); else acc.push({ label, items: [n] });
    return acc;
  }, []);
  const unread = query.data?.some((n) => !n.read);
  return (
    <main className="px-5 pb-8 pt-[calc(env(safe-area-inset-top,0px)+28px)]">
      <button type="button" onClick={() => navigate(-1)} className="inline-flex items-center gap-1 text-sm text-[var(--buky-muted)]"><ChevronLeft size={18} />Voltar</button>
      <div className="mt-3 flex items-end justify-between gap-3">
        <h1 className="font-buky text-[38px]">{avisos.titulo}</h1>
        {unread && <button type="button" onClick={() => void mark()} className="pb-1 text-[13px] font-semibold text-[var(--buky-neon)]">Marcar como lidos</button>}
      </div>
      {query.isLoading ? <p className="mt-6 text-sm text-[var(--buky-muted)]">Carregando…</p>
        : query.error ? <p className="mt-6 text-sm">{avisos.erro}</p>
        : !query.data?.length ? <div className="mt-16 flex flex-col items-center gap-3 text-center text-sm text-[var(--buky-muted)]"><Bell size={28} className="text-[var(--buky-neon)]" />{avisos.vazios}</div>
        : <div className="mt-2">
          {groups.map((g) => (
            <section key={g.label}>
              <h2 className="buky-label mb-1 mt-6 text-[var(--buky-muted)]">{g.label}</h2>
              <ul>{g.items.map((n) => {
                const Icon = avisoIcon(n.type);
                return <li key={n.id} className="border-b border-[var(--buky-line)]">
                  <button type="button" className="flex w-full gap-3 py-3.5 text-left" onClick={() => void open(n)}>
                    <span className={`flex h-10 w-10 shrink-0 items-center justify-center rounded-full ${n.read ? "bg-[var(--buky-surface-2)] text-[var(--buky-muted)]" : "bg-[var(--buky-neon-soft)] text-[var(--buky-neon)]"}`}><Icon size={18} aria-hidden="true" /></span>
                    <span className="min-w-0 flex-1">
                      <span className="flex justify-between gap-2"><b className={`text-[15px] ${n.read ? "font-semibold text-[#d4d4d4]" : ""}`}>{n.title}</b>
                        <time className="shrink-0 text-xs text-[var(--buky-muted)]">{fmtDate(n.created_at, { hour: "2-digit", minute: "2-digit", hourCycle: "h23" })}</time></span>
                      <span className="mt-0.5 block text-[13px] text-[var(--buky-muted)]">{n.message}</span>
                    </span>
                    {!n.read && <span aria-label="Não lido" className="mt-1.5 h-2 w-2 shrink-0 rounded-full bg-[var(--buky-neon)]" />}
                  </button>
                </li>;
              })}</ul>
            </section>
          ))}
          {query.data.length === limit && <button type="button" className="my-5 w-full text-sm font-semibold text-[var(--buky-muted)] underline" onClick={() => setLimit(limit + 50)}>Ver anteriores</button>}
        </div>}
      <p className="mt-8 text-center text-xs text-[var(--buky-faint)]"><Link to="/app/perfil" className="underline">Preferências de avisos</Link> no seu perfil.</p>
    </main>
  );
}
