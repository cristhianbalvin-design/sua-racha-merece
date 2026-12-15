import type { ReactNode } from "react";
import { fmtDate } from "../components/ui";

/** Partes de fecha en horario de Brasília para las tarjetas de eventos. */
export function dateParts(iso: string) {
  const clean = (text: string) => text.replace(".", "");
  const weekday = clean(fmtDate(iso, { weekday: "short" }));
  return {
    day: fmtDate(iso, { day: "2-digit" }),
    month: clean(fmtDate(iso, { month: "short" })).toUpperCase(),
    monthLong: fmtDate(iso, { month: "long", year: "numeric" }).toUpperCase(),
    weekday: weekday.charAt(0).toUpperCase() + weekday.slice(1),
    time: fmtDate(iso, { hour: "2-digit", minute: "2-digit", hourCycle: "h23" }),
    short: fmtDate(iso, { day: "2-digit", month: "2-digit" }),
  };
}

/** Bloque grande de día y mes. */
export function DateBlock({ iso, active = false, compact = false }: { iso: string; active?: boolean; compact?: boolean }) {
  const { day, month } = dateParts(iso);
  return (
    <div
      aria-hidden="true"
      className={`flex shrink-0 flex-col items-center justify-center rounded-2xl ${compact ? "w-[52px] py-1" : "w-[62px] py-2"} ${active ? "bg-[var(--buky-neon-soft)] text-[var(--buky-neon)]" : "bg-[var(--buky-surface-2)] text-white"}`}
    >
      <span className={`font-buky ${compact ? "text-[30px]" : "text-[34px]"}`}>{day}</span>
      <span className={`text-[11px] font-bold tracking-[0.12em] ${active ? "" : "text-[var(--buky-muted)]"}`}>{month}</span>
    </div>
  );
}

export type ChipTone = "neon" | "soft" | "muted" | "yellow" | "blue" | "red";
const chipTones: Record<ChipTone, string> = {
  neon: "bg-[var(--buky-neon)] text-black",
  soft: "bg-[var(--buky-neon-soft)] text-[var(--buky-neon)]",
  muted: "bg-[var(--buky-surface-2)] text-[var(--buky-muted)]",
  yellow: "bg-yellow-500/15 text-yellow-300",
  blue: "bg-blue-500/15 text-blue-300",
  red: "bg-red-500/15 text-red-300",
};

/** Etiqueta corta de estado. */
export function Chip({ tone, children }: { tone: ChipTone; children: ReactNode }) {
  return <span className={`shrink-0 rounded-[10px] px-2.5 py-1 text-[11px] font-bold ${chipTones[tone]}`}>{children}</span>;
}

/** Barra de vagas ocupadas. */
export function SpotsBar({ total, left }: { total: number; left: number }) {
  const filled = total > 0 ? Math.min(100, Math.max(0, ((total - left) / total) * 100)) : 0;
  return (
    <div className="h-1 rounded-full bg-[var(--buky-line)]" aria-hidden="true">
      <div className={`h-1 rounded-full ${left <= 0 ? "bg-[var(--buky-faint)]" : "bg-[var(--buky-neon)]"}`} style={{ width: `${filled}%` }} />
    </div>
  );
}

/** Pestañas tipo segmento (Próximos / Minhas inscrições). */
export function Segmented<T extends string>({ value, options, onChange, label }: { value: T; options: { value: T; label: string }[]; onChange: (v: T) => void; label: string }) {
  return (
    <div role="tablist" aria-label={label} className="flex gap-1.5 rounded-3xl border border-[var(--buky-line)] bg-[var(--buky-surface)] p-1">
      {options.map((o) => (
        <button
          key={o.value}
          type="button"
          role="tab"
          aria-selected={o.value === value}
          onClick={() => onChange(o.value)}
          className={`h-[38px] flex-1 rounded-full text-sm ${o.value === value ? "bg-[var(--buky-neon)] font-bold text-black" : "font-semibold text-[var(--buky-muted)]"}`}
        >
          {o.label}
        </button>
      ))}
    </div>
  );
}
