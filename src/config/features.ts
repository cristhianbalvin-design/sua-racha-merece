/**
 * Global feature flags derived from environment variables.
 * Enables clean conditional rendering across the application.
 */

export const SHOW_FACE_SEARCH = import.meta.env.VITE_SHOW_FACE_SEARCH === 'true';

/** App del atleta con Buky (diseño nuevo). Apagada: /app existe pero la entrada sigue siendo la web actual. */
import { IS_NATIVE } from '../lib/platform';

/** En la app nativa siempre se entra a /app. */
/** Lanzamiento gratuito. Punto de extensión: Eventos podrá habilitar solo recargas cuando exista. */
export const PAID_FEATURES_ENABLED = false;
export const EVENT_WALLET_TOPUPS_ENABLED = true;
export const PAYMENTS_ENABLED = PAID_FEATURES_ENABLED && !IS_NATIVE;
/** Recarga de saldo para eventos (servicio presencial): también en la app nativa, directo a Mercado Pago. */
export const TOPUPS_ENABLED = PAYMENTS_ENABLED || EVENT_WALLET_TOPUPS_ENABLED;
/**
 * Venta de fotos con Mercado Pago. Independiente de PAID_FEATURES_ENABLED: Premium y tienda siguen apagados.
 * En la web se paga directo; en la app nativa «Comprar» abre 3buk.com en el navegador (nunca se paga dentro).
 */
export const PHOTO_SALES_ENABLED = true;
export const PAYMENT_MANAGEMENT_MESSAGE = 'Os recursos pagos estão indisponíveis durante o lançamento gratuito.';

export const SHOW_BUKY_APP = IS_NATIVE || import.meta.env.VITE_SHOW_BUKY_APP === 'true';
