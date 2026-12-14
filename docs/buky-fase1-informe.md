# Fase 1 — informe de revisión

Este documento describe el contenido del parche de `wt-buky-fase1` frente a `wt-buky-fase1-base`. No se ha aplicado SQL, hecho push/merge ni desplegado. La base se ha usado solo para comparar.

## Archivos por bloque

- **Bloque 1, límites y navegación inicial:** `src/config/features.ts`, `src/features/buky/routes.tsx`, `training/controller.ts`, `training/rules.ts`, `src/test/payments-flag.test.ts` y `supabase/manual-sql/buky/52_fase1_limites.sql`.
- **Bloque 2, ranking mensual:** `53_ranking_mensual.sql`; `lib/monthlyRanking.ts`; `components/MonthlyRankingPanel.tsx`, `SendToCampaignSheet.tsx`, `HomeExtras.tsx`; `pages/Ranking.tsx`, `Bolsa.tsx`, `Inicio.tsx`, `Campanhas.tsx`; y `supabase/functions/send-notifications/logic.ts` y `logic_test.ts`.
- **Bloque 3, administración:** `54_admin_ranking.sql`; `admin/AdminRanking.tsx`, `rankingApi.ts`, `AdminBuky.tsx` y `AdminCampanhas.tsx`; enlace del correo del Kit en `send-notifications`.
- **Bloques 4 y 5, Kit, Patrocínio y carrusel:** `55_kit_patrocinio_flujo.sql`, `56_carrusel_ganadores.sql`; `pages/Patrocinio.tsx`, `Patrocinio3buk.tsx`, `Campanha.tsx`; `lib/sponsorship3buk.ts`; `components/HomeExtras.tsx`; `admin/AdminPatrocinio3buk.tsx`, `sponsorship3bukApi.ts`; `src/pages/admin/AdminWinners.tsx` y `i18n.ts`.
- **Bloque 6 y revisión:** `components/BukyLayout.tsx`, `pages/Patrocinio.tsx`, revisión y correcciones de `53`, `54` y `55`, este informe y el parche `buky-fase1.patch`.

## Orden SQL y efectos

Primero deben existir los pasos anteriores, especialmente 15–51, el esquema de `public` y Storage, y las funciones de notificación. Ejecutar después, en orden:

1. **52_fase1_limites.sql:** fija los límites de lanzamiento y elimina el mínimo de historial del Patrocínio Premium.
2. **53_ranking_mensual.sql:** crea el ciclo mensual, movimientos, puntuación, instantáneas, anuncios y avisos; reemplaza el cuerpo del tick existente y deja de reiniciar saldos.
3. **54_admin_ranking.sql:** añade tabla y acciones administrativas del ranking, cupones, Premium manual e invitaciones.
4. **55_kit_patrocinio_flujo.sql:** hace depender Kit de invitación mensual y 100 Bukys encontrados; Patrocínio de Premium e invitación; limita el dato declarado del vídeo a 60 s; restringe la vía heredada de participaciones y exige que exista el objeto subido.
5. **56_carrusel_ganadores.sql:** crea, si falta, `participations.prize_delivered` antes del trigger y la función del carrusel; añade consentimiento opcional revocable y comprobantes de entrega; publica solo receptores autorizados, sin vídeo.

`52` actualiza sus valores deliberadamente en cada ejecución; los ajustes añadidos en `53` usan `ON CONFLICT DO NOTHING`. No se ha comprobado una segunda ejecución sobre una base real. No reaplicar pasos anteriores sobre 53–56 sin revisar qué funciones y permisos sobrescriben.

## Supuestos y decisiones pendientes

Los identificadores **P8, P9, P11, P12, P14, P15 y P16** no tienen una definición o correspondencia recuperable en los archivos y mensajes disponibles. No se les asigna un significado inventado: cada uno queda pendiente de contrastar con la lista original de decisiones.

- El límite de 21 se aplica tanto a recolección como a la suma diaria enviada al ranking; esto último debe confirmarse. Los días de constancia usan pasadas premiadas de sesiones válidas y el total de días del mes.
- Cierre y reapertura usan `buky_tz()`; el recordatorio usa Brasília. Si se habilitan envíos congelados por configuración, el servidor los atribuye al mes siguiente, pero la pantalla actual sigue bloqueando envíos congelados.
- La firma de envío solicitada no tiene clave de idempotencia. Una respuesta perdida requiere consultar saldo y ranking antes de un nuevo intento.
- Los cupones no acumulan una copia vigente **del mismo cupón** por usuario, como en 49. La asignación respeta stock, ciudad y límite mensual.
- Activar Premium manual utiliza el paso 38: registra un pago manual aprobado y acredita el bono de cartera configurado. La desactivación de este panel solo afecta una concesión propia no prorrogada; no retira el bono.
- Kit usa una invitación mensual y una participación por ciclo. Patrocínio admite como máximo una edición por trimestre calendario; las fechas las programa el administrador. Los vídeos son privados y se envía una sola grabación elegida.
- Kit se considera entregado para el carrusel solo tras confirmación administrativa; Patrocínio requiere estado ganador y entrega confirmada. Los históricos sin vínculo, confirmación o consentimiento explícito no se muestran. Se usa la foto de perfil, no los archivos de evidencia.
- El catálogo comunicado para producción no incluye `participations.prize_delivered`: 56 la crea con valor inicial `false`. La pantalla administrativa lee y actualiza esa columna después de 56. El guard de 55 no la incluye entre los campos editables por el atleta. No se migran automáticamente las posibles marcas antiguas guardadas en JSON de `photo_url`; deben revisarse antes de confirmar entregas históricas.
- Se retiró el permiso de inserción genérica directa en `participations` para atletas y se limitaron sus actualizaciones a evidencias de Kit vinculadas. Esto puede interrumpir pantallas heredadas de otras campañas que antes usaban esa vía; deben migrarse o retirarse antes de aplicar.
- PostgreSQL/Storage no inspeccionan aquí la duración real del archivo: se verifica que el objeto exista y que la duración **declarada** no supere 60 s. Una validación confiable requiere procesamiento servidor del archivo y debe impedir la publicación hasta aprobarla.
- Las nuevas claves foráneas deben revisarse junto a la exclusión de cuenta del paso 46: el borrado y la conservación de auditoría con los nuevos registros no se han validado.

## Pruebas

- Typecheck `npx tsc --noEmit -p tsconfig.app.json`: correcto.
- Build `npm run build`: correcto; Vite informa chunks grandes y datos de Browserslist antiguos.
- ESLint de todos los archivos TypeScript tocados: sin errores; una advertencia existente de `react-refresh/only-export-components` en `routes.tsx`.
- `libpg-query` 18.3.0: parseo SQL de 52–56, cuerpos SQL y funciones PL/pgSQL y bloque `DO` correctos, repetido tras agregar `prize_delivered`. Se corrigió un `CASE` en 53 detectado por el parser. La comprobación estática confirma que la columna se crea antes de usarse y no está en la lista editable por el atleta. El parseo no valida nombres, tipos, permisos ni comportamiento real del esquema desplegado.
- Se contrastaron las referencias de 52–56 con las columnas de producción facilitadas y con los SQL anteriores. Las tablas creadas por 53–56 están ordenadas antes de su uso. El catálogo facilitado es parcial y no acredita las funciones auxiliares, restricciones únicas, objetos `storage`/`cron` ni las columnas omitidas con puntos suspensivos; deben comprobarse en una base aislada antes de aplicar. No se ejecutaron consultas sobre la base de producción en esta revisión.
- Vitest de Inicio y lógica de Patrocínio con `--pool=threads`: no arrancó por `spawn EPERM` de esbuild en este entorno.
- Sin ejecución en PostgreSQL, prueba de RLS, test de concurrencia, correo real, navegador integrado ni despliegue. El parser no sustituye estas pruebas.
- La eliminación de los temporales del parser fue rechazada por la política del entorno. Se movieron a `_to_delete`, carpeta excluida del parche.
- `git apply --check` del parche sobre una copia de la base: correcto. La copia de verificación queda en `_to_delete` y no se incluye en el parche.

## Checklist antes de aplicar

- [ ] Confirmar P8, P9, P11, P12, P14, P15 y P16 y los supuestos de límites, ciclo, cupones y Premium.
- [ ] En una base aislada con copia representativa, verificar columnas, tipos, funciones, roles, políticas y prerrequisitos 15–51; aplicar 52–56 en orden dos veces.
- [ ] Comprobar el comportamiento de la nueva columna `prize_delivered`, que los atletas no puedan editarla y que un administrador registre o desmarque la entrega; revisar las marcas históricas en JSON antes de cualquier migración de datos.
- [ ] Probar con cuentas atleta, otro atleta, administrador y servicio: inserción genérica denegada, inicio Kit sin/con invitación y 99/100 encontrados, actualización propia de evidencia y bloqueo de cambios de estado/entrega ajenos.
- [ ] Probar envío, saldo, empates, cambio de plan/ciudad, mes corto y bisiesto, concurrencia, recordatorio y cierre/reapertura con cron de 5 minutos y zona horaria configurada.
- [ ] Probar cupón activo/vencido, duplicados y stock; revisar efectos económicos y revocación de Premium manual; confirmar invitaciones y preferencias de correo.
- [ ] Probar duración real con un servicio servidor, intentos simultáneos, bucket privado y acceso exclusivo del admin al vídeo.
- [ ] Probar consentimiento inicial, retirada posterior, Kit y Patrocínio sin/con entrega confirmada; verificar que el carrusel nunca devuelve vídeo ni datos no consentidos.
- [ ] Revisar rutas genéricas heredadas afectadas y exclusión de cuenta con todos los registros y claves foráneas nuevos.
- [ ] Ejecutar Vitest en un entorno sin el bloqueo de esbuild y validar visualmente en móvil y escritorio antes de autorizar aplicación o despliegue.

## Paso 57 (ajustes de la segunda ronda del cliente, 12/12/2026)

SQL `57_ajustes_ronda2.sql`, aplicado en producción y verificado. Todo es configurable en `app_settings`:

- `sponsor3buk_editions_per_year` (por defecto 4): el período de una edición es 12 / n meses, alineado al año; una edición por período. Error nuevo `edition_not_in_period` (sustituye a `edition_not_quarterly`).
- `sponsor3buk_requires_premium` (por defecto `false`): mientras Premium esté bloqueado, el admin puede invitar al Patrocínio a cualquier usuario. Con `true` vuelve la exigencia de Premium.
- `admin_coupon_days` (por defecto 15): vigencia del cupón asignado por el admin (con tope en `valid_until` del cupón). No afecta a la vitrina pública ni al QR de 59 minutos.
- `ranking_reset_saldo_al_cerrar` (por defecto `true`): al cerrar el mes se reinicia el saldo sin enviar con un movimiento `adjust` (`ref_type = ranking_reset`, tabla `buky_ranking_resets`). Se reinicia `least(saldo actual, saldo al cierre)`, así que los Bukys ganados entre las 12:00 y las 24:00 pasan al mes siguiente. No toca `found_total` ni `gift_total`. Límite heredado: `apply_buky_movement` rechaza movimientos de más de 100.000.

Frontend: textos de `trimestral` a `por edición`, mapeo del error nuevo y candado de Patrocínio según el estado devuelto por el RPC.

## Paso 58: modo de prueba del ranking (admin)

SQL `supabase/manual-sql/buky/58_modo_prueba.sql`, aplicado en producción el 14/12/2026.

- Ajuste `ranking_modo_prueba` (apagado por defecto). Columnas nuevas `is_test` y `closed_by` en `buky_ranking_cycles`.
- RPC de admin: `buky_admin_set_test_mode`, `buky_admin_test_mode_status`, `buky_admin_ranking_close_now(p_notify, p_reset)` y `buky_admin_ranking_undo_test`. Comprueban `is_admin()` y que el modo esté activo. Las funciones internas (`close_core`, `undo_test_core`, `test_top3`) no son ejecutables desde la app.
- Cierre de prueba: congela el ranking, define el top 3 por ciudad y nacional, anuncia (opcional notificar) y reinicia saldos (opcional) con movimientos `adjust`.
- Deshacer: restaura saldos con movimientos compensatorios (`ranking_reset_undo`), borra resultados, anuncios y claves de notificación, y conserva los envíos.
- Cierre real con una prueba pendiente: la deshace sola y cierra de verdad.
- Panel "Modo de prueba" en `AdminRanking.tsx`, con confirmaciones.
- Ensayo con rollback en producción: permisos, cierre, ranking congelado, deshacer dos veces y cierre real con prueba pendiente, todo correcto. Sin probar: notificaciones reales al top 3 y la pantalla del panel.

## Paso 59 y 60: eventos (Fase 2, parte 1 y 2)

- `59_eventos_base.sql` (aplicado 14/12): tablas de organizadores, eventos, participantes y pagos con RLS solo de lectura; motivos `event_reserve` y `event_refund` en la billetera; ajustes de reparto (70/30 eventos, 80/20 fotos extra, pago a 7 dias).
- `60_eventos_creador_admin.sql` (aplicado 14/12): RPC del organizador (guardar, enviar, cancelar, ver sus eventos), aprobacion o rechazo del admin y listado publico de eventos publicados.
- Interfaz: pestana Eventos en el admin de Buky, `/app/eventos` y `/app/eventos/meus`. Sin enlace en el menu hasta la parte 3 (inscripcion, reserva y cobro).

## Paso 61 y 62: inscripcion, cierre, pagos y fotos de eventos (Fase 2, partes 3 a 5)

- `61_eventos_inscripcion_cierre.sql` (aplicado 14/12): inscripcion con reserva en saldo, cancelacion con devolucion, cierre atomico (cobra y crea el pago al organizador, o devuelve todo si no llega al minimo), cierre de prueba del admin, cierre automatico cada 5 minutos, mis inscripciones y notificaciones.
- `62_eventos_pagos_fotos.sql` (aplicado 14/12): ajustes de reparto y precio de foto editables, Pix del organizador, pagos a organizadores, ganancias por fotos extra con disparador sobre `photo_downloads` (80 % por defecto).
- Interfaz: reservar y cancelar, Minhas inscricoes, cierre de prueba, pestana Pagos de eventos y `/app/eventos/fotos`. Sin enlace en el menu del atleta hasta habilitar la recarga de saldo para eventos.
