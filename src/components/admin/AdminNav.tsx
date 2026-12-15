import { useState } from "react";
import { Link, useLocation } from "react-router-dom";
import { ChevronDown } from "lucide-react";
import { buildAdminNav, findAdminNavItem } from "./adminNavConfig";
import { useAdminBadges } from "./useAdminBadges";

const STORAGE_KEY = "admin-nav-collapsed";

function readCollapsed(): string[] {
  try {
    const raw = typeof window !== "undefined" ? window.localStorage.getItem(STORAGE_KEY) : null;
    const parsed: unknown = raw ? JSON.parse(raw) : [];
    return Array.isArray(parsed) ? parsed.filter((v): v is string => typeof v === "string") : [];
  } catch {
    return [];
  }
}

/** Menú agrupado del admin (barra lateral en escritorio y cajón en móvil). */
export default function AdminNav() {
  const { pathname } = useLocation();
  const groups = buildAdminNav();
  const active = findAdminNavItem(pathname, groups);
  const badges = useAdminBadges();
  const [collapsed, setCollapsed] = useState<string[]>(readCollapsed);

  const toggle = (id: string) => {
    setCollapsed((prev) => {
      const next = prev.includes(id) ? prev.filter((g) => g !== id) : [...prev, id];
      try { window.localStorage.setItem(STORAGE_KEY, JSON.stringify(next)); } catch { /* sin almacenamiento */ }
      return next;
    });
  };

  return (
    <nav aria-label="Menu do admin" className="space-y-3">
      {groups.map((group) => {
        const hasActive = group.items.some((i) => i === active);
        // El grupo de la página actual siempre queda abierto.
        const open = hasActive || !collapsed.includes(group.id);
        const pendingInGroup = group.items.reduce((sum, i) => sum + (i.badge ? badges[i.badge] ?? 0 : 0), 0);
        return (
          <div key={group.id}>
            <button
              type="button"
              onClick={() => toggle(group.id)}
              aria-expanded={open}
              className="flex w-full items-center justify-between rounded-md px-3 py-1 text-[11px] font-bold uppercase tracking-wider text-muted-foreground hover:text-foreground"
            >
              <span className="flex items-center gap-2">
                {group.label}
                {!open && pendingInGroup > 0 && <span className="h-2 w-2 rounded-full bg-yellow-400" aria-label="Há pendências" />}
              </span>
              <ChevronDown size={14} className={`transition-transform ${open ? "" : "-rotate-90"}`} />
            </button>
            {open && (
              <ul className="mt-1 space-y-0.5">
                {group.items.map((item) => {
                  const isActive = item === active;
                  const count = item.badge ? badges[item.badge] : undefined;
                  const Icon = item.icon;
                  return (
                    <li key={item.to}>
                      <Link
                        to={item.to}
                        aria-current={isActive ? "page" : undefined}
                        className={`flex items-center gap-3 rounded-lg px-3 py-2 text-sm transition-colors ${
                          isActive
                            ? "bg-primary/15 font-bold text-primary"
                            : "text-muted-foreground hover:bg-muted hover:text-foreground"
                        }`}
                      >
                        <Icon size={16} className="flex-shrink-0" />
                        <span className="min-w-0 flex-1 truncate">{item.label}</span>
                        {count !== undefined && count > 0 && (
                          <span className="rounded-full bg-yellow-500/20 px-2 py-0.5 text-[11px] font-bold text-yellow-400" aria-label={`${count} pendentes`}>
                            {count > 99 ? "99+" : count}
                          </span>
                        )}
                      </Link>
                    </li>
                  );
                })}
              </ul>
            )}
          </div>
        );
      })}
    </nav>
  );
}
