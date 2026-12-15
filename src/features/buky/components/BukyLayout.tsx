import { MyPlanBadge } from "@/components/PlanBadge";
import { useEffect } from "react";
import { consumeAuthRedirect } from "@/lib/authRedirect";
import Logo from "@/components/Logo";
import { ProfileMenu } from "@/components/landing/ProfileMenu";
import { IS_NATIVE } from "@/lib/platform";
import { Link, Navigate, NavLink, Outlet, useLocation, useNavigate } from "react-router-dom";
import { CalendarDays, Camera, House, ShoppingBag, Star } from "lucide-react";
import "../theme.css";
import { pt } from "../i18n";
import { isProfileComplete, useBukyProfile } from "../lib/hooks";
import { useTraining } from "../training/useTraining";

const TABS = [
  { to: "/app", label: pt.tabs.inicio, icon: House, end: true },
  { to: "/app/bolsa", label: pt.tabs.bolsa, icon: ShoppingBag },
  { to: "/app/eventos", label: "Eventos", icon: CalendarDays },
  { to: "/app/fotos", label: pt.tabs.fotos, icon: Camera },
  { to: "/app/patrocinio", label: pt.tabs.patrocinio, icon: Star },
];

/** Barra flotante de 5 pestañas del mockup. */
export function TabBar() {
  return (
    <nav
      aria-label="Navegação principal"
      className="fixed inset-x-0 z-40 lg:hidden mx-auto flex h-[62px] max-w-[318px] items-center justify-around rounded-[31px] border border-[var(--buky-line)] bg-[#141414]/95 backdrop-blur"
      style={{ bottom: "calc(env(safe-area-inset-bottom, 0px) + 26px)" }}
    >
      {TABS.map(({ to, label, icon: Icon, end }) => (
        <NavLink
          key={to}
          to={to}
          end={end}
          aria-label={label}
          className={({ isActive }) =>
            `relative flex h-full w-14 flex-col items-center justify-center ${isActive ? "text-[var(--buky-neon)]" : "text-[#a3a3a3]"}`
          }
        >
          {({ isActive }) => (
            <>
              <Icon size={22} strokeWidth={1.8} />
              {isActive && <span className="absolute bottom-[10px] h-1 w-1 rounded-full bg-[var(--buky-neon)]" />}
            </>
          )}
        </NavLink>
      ))}
    </nav>
  );
}

/**
 * Contenedor de la app del atleta: tema oscuro, ancho de teléfono centrado en pantallas
 * grandes y barra de pestañas. Si falta la ciudad, manda a completar el perfil.
 */
export default function BukyLayout() {
  const location = useLocation();
  const navigate = useNavigate();
  useEffect(() => {
    const redirect = consumeAuthRedirect();
    if (redirect && redirect !== location.pathname + location.search) navigate(redirect, { replace: true });
  }, [navigate, location.pathname, location.search]);
  const { data: profile, isLoading } = useBukyProfile();
  const training = useTraining();

  if (
    !isLoading &&
    profile &&
    !isProfileComplete(profile) &&
    location.pathname !== "/app/completar"
  ) {
    return (
      <Navigate
        to="/app/completar"
        replace
        state={{ from: location.pathname }}
      />
    );
  }
  if (!isLoading && profile && isProfileComplete(profile) && location.pathname === "/app/completar" && !location.state?.edit) {
    return <Navigate to="/app" replace />;
  }
  // Con un entrenamiento en curso, Início muestra la pantalla del entrenamiento.
  if (IS_NATIVE && training.status === "running" && location.pathname === "/app") {
    return <Navigate to="/app/treino" replace />;
  }

  const hideTabs =
    location.pathname.startsWith("/app/completar") ||
    location.pathname.startsWith("/app/rotas/nova") ||
    /^\/app\/patrocinio\/.+/.test(location.pathname);

  return (
    <div className="buky">
      <header className="hidden items-center gap-8 border-b border-[#333] px-8 py-4 lg:flex">
        <Link to="/"><Logo variant="dark" /></Link>
        <nav aria-label="Navegação principal" className="flex flex-1 items-center justify-center gap-6">
          {[
            ["/app", "Início"], ["/app/bolsa", "Bolsa"], ["/app/fotos", "Fotos"], ["/app/eventos", "Eventos"],
            ["/app/patrocinio", "Patrocínio"], ["/app/cupons-parceiros", "Parceiros"], ["/app/ranking", "Ranking"], ["/app/avisos", "Avisos"],
          ].map(([to, label]) => <NavLink key={to} to={to} end={to === "/app"}>{label}</NavLink>)}
        </nav>
        <MyPlanBadge />
        <ProfileMenu />
      </header>
      <div className="relative mx-auto min-h-svh w-full max-w-[480px] overflow-x-hidden lg:max-w-[860px]">
        <Outlet />
        {!hideTabs && <div className="h-[110px]" aria-hidden />}
      </div>
      {!hideTabs && <TabBar />}
    </div>
  );
}
