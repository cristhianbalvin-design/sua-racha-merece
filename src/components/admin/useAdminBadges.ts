import { useQuery } from "@tanstack/react-query";
import { SHOW_FACE_SEARCH } from "@/config/features";
import { apiCountPendingPhotos } from "@/lib/moderationApi";
import { useAdminCreatorRequests, useAdminEvents } from "@/features/buky/events/eventsApi";
import { useAdminPayouts } from "@/features/buky/events/payoutsApi";
import type { AdminBadgeKey } from "./adminNavConfig";

/**
 * Contadores pendientes del menú. Reutiliza las mismas consultas (y claves de caché)
 * que ya usan las páginas, así que no agrega llamadas nuevas al backend.
 * Si una consulta falla, el contador simplemente no aparece.
 */
export function useAdminBadges(): Partial<Record<AdminBadgeKey, number>> {
  const events = useAdminEvents("pending");
  const requests = useAdminCreatorRequests("pending");
  const payouts = useAdminPayouts("pending");
  const photos = useQuery({
    queryKey: ["admin", "pending-photos-count"],
    queryFn: apiCountPendingPhotos,
    enabled: SHOW_FACE_SEARCH,
    staleTime: 60_000,
    retry: false,
  });
  return {
    pendingEvents: events.data?.length,
    pendingCreatorRequests: requests.data?.length,
    pendingPayouts: payouts.data?.length,
    pendingPhotos: SHOW_FACE_SEARCH ? photos.data : undefined,
  };
}
