import { useEffect, useRef } from "react";
import { useQueryClient } from "@tanstack/react-query";
import { useAuth } from "@/contexts/AuthContext";
import { clearPendingPhotoPurchase } from "@/lib/pendingPhotoPurchase";

/**
 * R01 (informe 2, 17/12): al cerrar sesión o entrar con otra cuenta se borran los datos en caché
 * de la cuenta anterior. Antes, «meus eventos» de la cuenta A seguía en memoria y la cuenta B veía
 * «Este é o seu evento» en un evento ajeno y no podía inscribirse.
 */
export function SessionCacheReset() {
  const { user, loading } = useAuth();
  const qc = useQueryClient();
  const last = useRef<string | null | undefined>(undefined);

  useEffect(() => {
    if (loading) return;
    const id = user?.id ?? null;
    if (last.current !== undefined && last.current !== id) {
      qc.clear();
      // Una compra de fotos pendiente pertenece a la cuenta anterior.
      if (last.current) clearPendingPhotoPurchase();
    }
    last.current = id;
  }, [user?.id, loading, qc]);

  return null;
}
