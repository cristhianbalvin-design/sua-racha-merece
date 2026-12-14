import { NavLink, Navigate, Route, Routes } from "react-router-dom";
import { useQuery } from "@tanstack/react-query";
import { getKpis } from "./adminApi";
import { card } from "./ui";
import AdminLive from "./AdminLive";
import AdminHeat from "./AdminHeat";
import AdminRotas from "./AdminRotas";
import AdminCampanhas from "./AdminCampanhas";
import AdminPatrocinadores from "./AdminPatrocinadores";
import AdminTreinos from "./AdminTreinos";
import AdminAvisos from "./AdminAvisos";
import AdminConfig from "./AdminConfig";
import AdminLoja from "./AdminLoja";
import AdminCuponsParceiros from "./AdminCuponsParceiros";
import AdminPatrocinio3buk from "./AdminPatrocinio3buk";
import AdminRanking from "./AdminRanking";
import AdminEventos from "./AdminEventos";
import AdminPagos from "./AdminPagos";

const TABS = [
  { to: "ao-vivo", label: "Ao vivo" },
  { to: "mapa-calor", label: "Mapa de calor" },
  { to: "rotas", label: "Rotas" },
  { to: "ranking", label: "Ranking" },
  { to: "eventos", label: "Eventos" },
  { to: "pagos-eventos", label: "Pagos de eventos" },
  { to: "campanhas", label: "Campanhas" },
  { to: "patrocinadores", label: "Patrocinadores" },
  { to: "patrocinio-3buk", label: "Patrocínio 3buk" },
  { to: "cupons-parceiros", label: "Cupons parceiros" },
  { to: "treinos", label: "Treinos e atletas" },
  { to: "avisos", label: "Avisos" },
  { to: "loja", label: "Loja" },
  { to: "config", label: "Configurações" },
];

function Kpis() {
  const { data: k } = useQuery({ queryKey: ["admin-buky", "kpis"], queryFn: getKpis, staleTime: 60_000 });
  const items = [
    { label: "Atletas (7 dias)", value: k?.athletes7d },
    { label: "Treinos (7 dias)", value: k?.sessions7d, sub: k ? `${k.invalid7d} não validados` : "" },
    { label: "Bukys encontrados", value: k?.bukysFound },
    { label: "Enviados a sorteios", value: k?.bukysSent },
    { label: "Presentes", value: k?.bukysGift },
    { label: "Rotas ativas", value: k ? k.officialRoutes + k.athleteRoutes : undefined, sub: k ? `${k.officialRoutes} oficiais · ${k.athleteRoutes} de atletas` : "" },
  ];
  return (
    <div className="mb-6 grid grid-cols-2 gap-3 md:grid-cols-3 lg:grid-cols-6">
      {items.map((i) => (
        <div key={i.label} className={`${card} p-4`}>
          <p className="text-[11px] font-bold uppercase tracking-wide text-muted-foreground">{i.label}</p>
          <p className="mt-1 text-2xl font-bold italic text-foreground">{i.value ?? "—"}</p>
          {i.sub && <p className="text-[11px] text-muted-foreground">{i.sub}</p>}
        </div>
      ))}
    </div>
  );
}

/** Sección Buky del admin de 3BUK: /admin/buky/* */
export default function AdminBuky() {
  return (
    <div className="mx-auto max-w-6xl">
      <h1 className="mb-4 text-2xl font-bold italic text-foreground">BUKY</h1>
      <Kpis />
      <nav className="mb-6 flex gap-2 overflow-x-auto pb-1">
        {TABS.map((t) => (
          <NavLink
            key={t.to}
            to={t.to}
            className={({ isActive }) =>
              `whitespace-nowrap rounded-full px-4 py-2 text-xs font-bold ${isActive ? "bg-primary text-primary-foreground" : "bg-muted text-muted-foreground hover:text-foreground"}`
            }
          >
            {t.label.toUpperCase()}
          </NavLink>
        ))}
      </nav>
      <Routes>
        <Route index element={<Navigate to="rotas" replace />} />
        <Route path="ao-vivo" element={<AdminLive />} />
        <Route path="mapa-calor" element={<AdminHeat />} />
        <Route path="rotas" element={<AdminRotas />} />
        <Route path="ranking" element={<AdminRanking />} />
        <Route path="eventos" element={<AdminEventos />} />
        <Route path="pagos-eventos" element={<AdminPagos />} />
        <Route path="campanhas" element={<AdminCampanhas />} />
        <Route path="patrocinadores" element={<AdminPatrocinadores />} />
        <Route path="patrocinio-3buk" element={<AdminPatrocinio3buk />} />
        <Route path="cupons-parceiros" element={<AdminCuponsParceiros />} />
        <Route path="treinos" element={<AdminTreinos />} />
        <Route path="avisos" element={<AdminAvisos />} />
        <Route path="loja" element={<AdminLoja />} />
        <Route path="config" element={<AdminConfig />} />
      </Routes>
    </div>
  );
}
