import { useEffect, useMemo, useState, type ReactNode } from "react";
import { NavLink } from "react-router-dom";
import type { City } from "../lib/api";
import { searchCatalog } from "../lib/citySearch";
import { useAllCities } from "../lib/hooks";

// Estilos del admin actual de 3BUK (tarjetas, campos y botones).
export const inputCls =
  "w-full bg-input text-foreground rounded-lg px-3 py-2.5 text-sm input-shadow focus:ring-2 focus:ring-ring outline-none disabled:opacity-60";
export const btnPrimary =
  "bg-primary text-primary-foreground text-xs font-bold px-4 py-2.5 rounded-xl btn-shadow inline-flex items-center gap-2 hover:opacity-90 disabled:opacity-50 disabled:pointer-events-none";
export const btnGhost =
  "bg-muted text-foreground text-xs font-bold px-4 py-2.5 rounded-xl inline-flex items-center gap-2 hover:bg-muted/80 disabled:opacity-50 disabled:pointer-events-none";
export const btnDanger =
  "bg-destructive/15 text-destructive text-xs font-bold px-4 py-2.5 rounded-xl inline-flex items-center gap-2 hover:bg-destructive/25 disabled:opacity-50";
export const card = "bg-card rounded-2xl card-shadow";

/** Pestañas de sub-sección (rutas hijas) con contador opcional. */
export function SubTabs({ tabs, label }: { tabs: { to: string; label: string; end?: boolean; count?: number }[]; label: string }) {
  return (
    <nav aria-label={label} className="mb-5 flex gap-1 overflow-x-auto border-b border-border">
      {tabs.map((t) => (
        <NavLink
          key={t.to}
          to={t.to}
          end={t.end}
          className={({ isActive }) =>
            `-mb-px flex items-center gap-2 whitespace-nowrap border-b-2 px-4 py-2.5 text-sm font-bold transition-colors ${isActive ? "border-primary text-primary" : "border-transparent text-muted-foreground hover:text-foreground"}`
          }
        >
          {t.label}
          {t.count !== undefined && t.count > 0 && <span className="rounded-full bg-yellow-500/20 px-2 py-0.5 text-[11px] text-yellow-400">{t.count}</span>}
        </NavLink>
      ))}
    </nav>
  );
}

/** Barra de filtros: título de la lista a la izquierda y controles a la derecha. */
export function FilterBar({ title, children }: { title?: ReactNode; children?: ReactNode }) {
  return (
    <div className="flex flex-wrap items-end gap-3">
      {title && <h2 className="mr-auto text-lg font-bold">{title}</h2>}
      {!title && <span className="mr-auto" />}
      {children}
    </div>
  );
}

/** Estados de lista: cargando, error con reintento y vacío. */
export function ListState({ loading, error, empty, loadingText = "Carregando…", errorText = "Não foi possível carregar os dados.", emptyText, onRetry }: {
  loading?: boolean; error?: boolean; empty?: boolean; loadingText?: string; errorText?: string; emptyText: string; onRetry?: () => void;
}) {
  if (loading) return <p className="text-sm text-muted-foreground">{loadingText}</p>;
  if (error) return <p className="text-sm text-destructive">{errorText} {onRetry && <button type="button" className="underline" onClick={onRetry}>Tentar novamente</button>}</p>;
  if (empty) return <div className={`${card} p-8 text-center text-sm text-muted-foreground`}>{emptyText}</div>;
  return null;
}

export function Field({ label, children, hint }: { label: string; children: ReactNode; hint?: string }) {
  return (
    <label className="block">
      <span className="mb-1 block text-xs font-bold text-muted-foreground">{label}</span>
      {children}
      {hint && <span className="mt-1 block text-[11px] text-muted-foreground">{hint}</span>}
    </label>
  );
}

export function Badge({ children, tone = "muted" }: { children: ReactNode; tone?: "muted" | "green" | "yellow" | "red" | "blue" }) {
  const tones = {
    muted: "bg-muted text-muted-foreground",
    green: "bg-primary/15 text-primary",
    yellow: "bg-yellow-500/15 text-yellow-400",
    red: "bg-destructive/15 text-destructive",
    blue: "bg-blue-500/15 text-blue-400",
  };
  return <span className={`inline-block rounded-full px-2 py-0.5 text-[11px] font-bold ${tones[tone]}`}>{children}</span>;
}

/** Selector de ciudad del catálogo IBGE (estilo admin). */
export function AdminCityPicker({ value, onChange, placeholder = "Buscar cidade…" }: { value: City | null; onChange: (c: City | null) => void; placeholder?: string }) {
  const { data: cities = [] } = useAllCities();
  const label = value ? `${value.name} · ${value.uf}` : "";
  const [text, setText] = useState(label);
  const [open, setOpen] = useState(false);
  useEffect(() => setText(label), [value?.code]); // eslint-disable-line react-hooks/exhaustive-deps
  const query = value && text === label ? "" : text;
  const opts = useMemo(() => searchCatalog(cities, query, null, 30), [cities, query]);
  return (
    <div className="relative">
      <input
        className={inputCls}
        value={text}
        placeholder={placeholder}
        onChange={(e) => {
          setText(e.target.value);
          setOpen(true);
          if (value) onChange(null);
        }}
        onFocus={(e) => {
          setOpen(true);
          e.currentTarget.select();
        }}
        onBlur={() => window.setTimeout(() => setOpen(false), 150)}
      />
      {open && opts.length > 0 && (
        <ul className="absolute z-30 mt-1 max-h-60 w-full overflow-auto rounded-lg border border-border bg-card py-1 shadow-xl">
          {opts.map((c) => (
            <li key={c.code}>
              <button
                type="button"
                className="flex w-full justify-between px-3 py-2 text-left text-sm hover:bg-muted"
                onMouseDown={(e) => {
                  e.preventDefault();
                  onChange(c);
                  setOpen(false);
                }}
              >
                <span>{c.name}</span>
                <span className="text-muted-foreground">{c.uf}</span>
              </button>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}

export const dt = (iso?: string | null) =>
  iso ? new Intl.DateTimeFormat("pt-BR", { dateStyle: "short", timeStyle: "short", timeZone: "America/Sao_Paulo" }).format(new Date(iso)) : "—";

/** ISO → valor de <input type="datetime-local"> en hora de Brasil. */
export function toLocalInput(iso: string): string {
  const d = new Date(iso);
  const parts = new Intl.DateTimeFormat("sv-SE", { timeZone: "America/Sao_Paulo", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit" }).format(d);
  return parts.replace(" ", "T");
}

/** <input type="datetime-local"> en hora de Brasil (UTC−3, sin horario de verano) → ISO. */
export function fromLocalInput(v: string): string {
  return new Date(`${v}:00-03:00`).toISOString();
}

export function downloadCsv(name: string, rows: (string | number | null | undefined)[][]) {
  const csv = rows.map((r) => r.map((v) => `"${String(v ?? "").replace(/"/g, '""')}"`).join(",")).join("\n");
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob(["﻿" + csv], { type: "text/csv;charset=utf-8" }));
  a.download = name;
  a.click();
  URL.revokeObjectURL(a.href);
}
