import { useEffect } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { App as CapApp } from "@capacitor/app";
import { toast } from "sonner";
import { useAuth } from "@/contexts/AuthContext";
import { supabase } from "@/lib/supabase";
import { IS_NATIVE } from "@/lib/platform";

/** Intervalo mínimo entre dos recargas completas, para no repetir consultas en ráfaga. */
const MIN_GAP_MS = 4000;

/**
 * B13 (informe 15/12): las pantallas se refrescan solas.
 * - Al volver a la app (resume en la app nativa o pestaña visible en la web) se recargan los datos visibles.
 * - Cada aviso nuevo del usuario llega por Realtime (tabla notifications, SQL 68) y recarga los datos,
 *   así el "Kit 3buk concluido" o un cambio en Patrocínio aparecen sin tocar "Atualizar".
 */
export function LiveRefresh() {
  const { user } = useAuth();
  const qc = useQueryClient();

  useEffect(() => {
    if (!user?.id) return;
    let last = 0;
    const refresh = () => {
      const now = Date.now();
      if (now - last < MIN_GAP_MS) return;
      last = now;
      // Solo se vuelven a pedir las consultas montadas; las demás quedan marcadas como viejas.
      void qc.invalidateQueries();
    };

    const onVisible = () => { if (document.visibilityState === "visible") refresh(); };
    document.addEventListener("visibilitychange", onVisible);
    const resume = IS_NATIVE ? CapApp.addListener("resume", refresh) : null;

    const channel = supabase
      .channel(`avisos-${user.id}`)
      .on(
        "postgres_changes",
        { event: "INSERT", schema: "public", table: "notifications", filter: `user_id=eq.${user.id}` },
        (payload) => {
          last = 0;
          refresh();
          // En la app nativa el push ya se muestra con sonido; en la web se avisa dentro de la pantalla.
          const n = payload.new as { title?: string; message?: string };
          if (!IS_NATIVE && n?.title) toast(n.title, { description: n.message ?? undefined });
        },
      )
      .subscribe();

    return () => {
      document.removeEventListener("visibilitychange", onVisible);
      if (resume) void resume.then((h) => h.remove());
      void supabase.removeChannel(channel);
    };
  }, [user?.id, qc]);

  return null;
}
