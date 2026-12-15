import type { ReactNode } from "react";
import { useLocation } from "react-router-dom";
import { buildAdminNav, findAdminNavGroup, findAdminNavItem } from "./adminNavConfig";

type Props = {
  /** Si se omite, se toma del menú según la ruta actual. */
  title?: string;
  description?: ReactNode;
  /** Botones de acción alineados a la derecha. */
  actions?: ReactNode;
};

/** Encabezado común de las páginas del admin: grupo, título, descripción de una línea y acciones. */
export default function AdminPageHeader({ title, description, actions }: Props) {
  const { pathname } = useLocation();
  const groups = buildAdminNav();
  const item = findAdminNavItem(pathname, groups);
  const group = findAdminNavGroup(pathname, groups);
  const heading = title ?? item?.label ?? "Painel admin";
  const text = description ?? item?.description;
  return (
    <header className="mb-6 flex flex-wrap items-end justify-between gap-3 border-b border-border pb-4">
      <div className="min-w-0">
        {group && <p className="text-[11px] font-bold uppercase tracking-wider text-primary">{group.label}</p>}
        <h1 className="text-2xl font-bold text-foreground">{heading}</h1>
        {text && <p className="mt-1 text-sm text-muted-foreground">{text}</p>}
      </div>
      {actions && <div className="flex flex-wrap items-center gap-2">{actions}</div>}
    </header>
  );
}
