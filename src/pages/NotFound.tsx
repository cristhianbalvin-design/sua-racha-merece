import { useEffect } from "react";
import { Link, useLocation } from "react-router-dom";
import { appDeepLink } from "@/config/appLinks";
import { IS_NATIVE } from "@/lib/platform";

const primary = "mt-8 flex min-h-14 w-full max-w-sm items-center justify-center rounded-full bg-[#39ff14] px-6 text-lg font-black italic uppercase text-black";
const secondary = "mt-3 flex min-h-14 w-full max-w-sm items-center justify-center rounded-full border border-[#333] px-6 text-lg font-black italic uppercase text-white";

/** Página inexistente: siempre ofrece una salida (nunca un 404 sin botones). */
const NotFound = ({ native = IS_NATIVE }: { native?: boolean }) => {
  const location = useLocation();

  useEffect(() => {
    console.error("404 Error: User attempted to access non-existent route:", location.pathname);
  }, [location.pathname]);

  return (
    <main className="flex min-h-[100svh] flex-col items-center justify-center bg-black px-6 text-center text-white">
      <p className="text-sm font-bold uppercase tracking-[0.14em] text-[#39ff14]">3buk</p>
      <h1 className="mt-3 text-3xl font-black italic uppercase">Página não encontrada</h1>
      <p className="mt-3 max-w-sm text-[15px] text-[#b3b3b3]">
        Este endereço não existe ou mudou. Se você acabou de pagar, seu pagamento não se perde: confira no app.
      </p>
      {native
        ? <Link to="/app" replace className={primary}>Voltar ao app</Link>
        : <a href={appDeepLink("/app")} className={primary}>Voltar ao app</a>}
      {/* En la web es una carga completa para no seguir con una versión vieja. */}
      {native
        ? <Link to="/app/perfil" replace className={secondary}>Ir ao perfil</Link>
        : <a href="/" className={secondary}>Ir ao início</a>}
    </main>
  );
};

export default NotFound;
