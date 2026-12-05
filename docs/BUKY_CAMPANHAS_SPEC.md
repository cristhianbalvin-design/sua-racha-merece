# Buky · Campañas por mérito (reemplaza a los sorteos) — especificación de desarrollo

Versión 0.1 · 03/12/2026. Fuente: «Buky · Experiencia del usuario freemium y premium» (01/12/2026, decidida con Jesús de 3BUK) y los mockups «Buky premium · plataforma 3buk». Donde este documento y el documento del cliente difieran, manda este (recoge las decisiones posteriores de Cristhian). Se actualizará cuando el cliente responda el cuestionario «Buky preguntas para el cliente».

## 1. Qué cambia

- **Se eliminan los sorteos.** Nada se decide por azar. Los Bukys compiten por mérito: el usuario los **envía** a una **campaña** y el puntaje premia la **constancia** (correr muchos días), no la velocidad.
- Hay dos planes con las mismas funciones: **Freemium** (gratis) y **Premium** (compite solo contra Premium y accede a Patrocínio 3buk).
- **No se cambia lo gráfico de la app actual.** Los mockups son solo contexto del proceso. Navegación **opción A**: la barra queda igual (Início, Bolsa, Fotos, Patrocínio, Perfil). La pantalla «Sorteios» pasa a ser **Campanhas** (Atual | Resultados) y se abre desde la tarjeta de campaña de Bolsa. Ranking sigue como página, abierta desde la tarjeta de campaña y desde Início. En la web de escritorio el enlace «Sorteios» pasa a «Campanhas».
- App en **portugués de Brasil**. Los textos entre comillas del documento del cliente se usan tal cual.

## 2. Decisiones ya tomadas por Cristhian

1. Premium: el pago, la renovación y la activación son **manuales por correo** (contato@3buk.com). La app no cobra.
2. Si un Freemium pasa a Premium a mitad de campaña, **sus envíos pasan al ranking Premium**.
3. El plazo que tiene un ganador para responder antes de pasar el premio al suplente es **configurable en el admin**.
4. El canje de cupones **se sigue validando en el portal de proveedores** (código o QR).
5. No hay autorizaciones legales que gestionar para este modelo (decisión del cliente). No agregar textos legales nuevos más allá del reglamento de campaña.

## 3. Valores provisionales (todos configurables en `app_settings` y en AdminConfig)

Pendientes de respuesta del cliente. Programar con estos valores por defecto y que cambiarlos no requiera tocar código:

| Clave sugerida | Valor provisional |
|---|---|
| `campaign_reset_time` | 23:59 del último día del mes, hora de São Paulo. Lo juntado ese día también se zera |
| `campaign_city_prizes_mode` | `only_with_prizes`: solo se premian las ciudades con premios cargados en esa campaña |
| `campaign_city_min_participants` | 0 (sin mínimo) |
| `trainings_per_day_free` / `_premium` | 1 / 3 |
| `bukys_per_day_free` / `_premium` | los valores actuales de producción (hoy 12 / 21); 0 = sin tope |
| `free_training_counts_as_day` | true (el treino livre cuenta como día cumplido) |
| `winner_response_days` | 15 (el plazo de canje actual) |
| `sponsor3buk_video_max_seconds` | 60 |
| `sponsor3buk_video_max_mb` | 100 |
| Desempate | más días cumplidos; si siguen empatados, quien envió primero |

## 4. Reglas del negocio

**Calendario (hora de São Paulo, `America/Sao_Paulo`, `public.buky_tz()`).** Freemium y Premium comparten calendario y tienen ranking propio.
- Campaña 1: envíos del día 1 al 14; el día 15 es de cierre y premiación.
- Campaña 2: envíos del día 16 al penúltimo día del mes; el último día es de cierre.
- Correr y juntar Bukys nunca se detiene en el día de cierre; solo se cierran los envíos.
- Nov: 14/14 días de envío, dic: 14/15, feb 2027: 14/12.

**Saldo e histórico.**
- Saldo = Bukys juntados + de regalo − enviados − zerados (+ ajustes). Histórico = juntados + de regalo, nunca se borra (ya existe como `found_total + gift_total`).
- El último día del mes (hora configurable) el saldo vuelve a 0 con un movimiento `reset` («Zerados · fim de outubro»). El histórico no se toca.
- Lo que no se envía queda para la campaña siguiente del mismo mes.

**Envío.**
- Solo con la campaña abierta, según la **hora del servidor**; mínimo 1 Buky; sin superar el saldo.
- Freemium: **un solo envío por campaña**, sin deshacer. Premium: los que quiera.
- El envío entra a **dos rankings a la vez**: ciudad de registro del usuario al momento de enviar, y Brasil, ambos del plan del usuario al enviar (guardar `plan_at_send`). Si pasa a Premium en medio de la campaña, sus envíos se reasignan al ranking Premium de esa campaña.
- Idempotente (reusar `idempotency_key` del libro). El saldo se descuenta en `buky_ledger` con `kind = 'sent'`.

**Constancia, multiplicador y puntaje.**
- **Día cumplido:** día en que el usuario juntó al menos 1 Buky **corriendo** dentro de los días de envío de la campaña. Cuenta 1 por día aunque entrene 3 veces. No cuentan pasadas simuladas o de prueba ni los Bukys de regalo.
- Constancia = días cumplidos ÷ días de envío de la campaña (la campaña en la que se envía).
- Multiplicador: 100 % → ×1,5; 70 % o más → ×1,3; 50 % o más → ×1,1; menos → ×1. Los días necesarios se redondean hacia arriba (15 días: 15/11/8; 14: 14/10/7; 13: 13/10/7; 12: 12/9/6).
- **Puntaje = Bukys enviados en la campaña × multiplicador.** Usar `numeric`, no redondear (88 × 1,1 = 96,8). Se revela al cierre; mientras la campaña está abierta cada usuario ve solo su propia constancia («9 de 14 dias») y el ranking muestra «× ?».
- Límites diarios por plan (ver §3): entrenamientos por día y, si está activo, tope de Bukys por día. Un entrenamiento sin Bukys no cuenta en el límite diario (decisión previa).

**Cierre y premios.**
- El día de cierre el sistema calcula constancia, multiplicador y puntaje de cada participante y reordena cada ranking por puntaje (admin con botón «Cerrar y calcular» y cron automático; idempotente; el resultado se escribe una sola vez).
- Se premian los **3 primeros de cada ciudad y los 3 de Brasil**, en el ranking Freemium y en el Premium (premios Premium aparte). Quien queda top 3 de los dos rankings recibe los dos premios.
- **Suplentes:** puestos 4, 5 y 6 de cada ranking. Si un ganador no responde en `winner_response_days`, el admin pasa el premio al siguiente suplente.
- El admin carga por puesto: nombre, descripción, tipo (físico o virtual) e imagen.
- Reusar el patrón de auditoría existente: guardar instantánea de los candidatos (jsonb) y su `sha256`. Sin azar.
- El ganador ve la ventana a pantalla completa («VOCÊ FICOU EM 3º EM NITERÓI!») con puntaje, constancia, premio y X, y recibe correo.

**Cupones de los parceiros (gratis, no cuestan Bukys).** Físicos por ciudad de registro, digitales en todo Brasil. Descarga («BAIXAR CUPOM») → código de letras generado por el servidor (ej. 3BUK-AO10-7KQ2) + QR, **48 horas** de vigencia (o menos si el cupón vence antes), no acumulativo (una copia activa por cupón y usuario), máximo por usuario al mes y stock. Al vencer puede bajar otro si no pasó el máximo mensual y queda stock. El canje se valida en el portal de proveedores.

**Patrocínio.**
- **Kit 3buk:** cualquier usuario con 100 Bukys en el histórico, mensual, a nivel Brasil. Envía una foto y su historia. 5 etapas con fecha: Início, Encerramento, Em avaliação, Ganhador, Enviando. Cantidad de ganadores definida por el admin.
- **Patrocínio 3buk:** solo Premium con 300 Bukys en el histórico y únicamente por invitación del admin (elegida desde el ranking Premium). 3 ediciones por año, 4 meses cada una. Envía un video y la respuesta a una pregunta que escribe el admin. Los Bukys no se gastan al postularse. Para Freemium aparece bloqueado; para Premium sin invitación, «Aguardando convite».
- Ya existe algo de Kit 3buk dentro de la app: **reutilizarlo** y adaptarlo antes de crear tablas nuevas.

## 5. Modelo de datos propuesto (Postgres; nombres orientativos)

Traducción del §14 del documento del cliente, que está escrito para Firestore/Cloud Functions; aquí todo es Postgres + funciones SQL + Edge Functions.

- `buky_campaigns`: id, code (`AAAA-MM-1|2`), plan (`free|premium`), name, send_starts_on, send_ends_on, close_day, status (`open|closing|closed`), is_test, closed_at. Único por (mes, mitad, plan).
- `buky_campaign_sends`: id, campaign_id, user_id, amount, city_code, plan_at_send, ledger_id, idempotency_key, created_at.
- `buky_campaign_entries`: PK (campaign_id, user_id): total_sent, sends_count, city_code, plan. Es la fila del ranking abierto.
- `buky_campaign_prizes`: campaign_id, scope (`city|brasil`), city_code, rank 1–3, title, description, kind, image_url.
- `buky_campaign_results`: campaign_id, user_id, scope, city_code, position, role (`titular|suplente`), days_done, send_days, constancy, multiplier, score, total_sent, prize_id, delivery_status, response_deadline, passed_from; más la instantánea y su sha256 por campaña.
- `buky_monthly_resets`: un registro por usuario y mes con lo zerado.
- `buky_coupon_downloads`: coupon_id, user_id, code, downloaded_at, expires_at. `buky_coupons` pierde la dependencia de `period_id` (catálogo con stock, máximo por usuario al mes, horas de vigencia del código, ciudad o Brasil).
- Programas de patrocinio, invitaciones y postulaciones (entrega propia).

Los datos de sorteos existentes (14 períodos, 11 envíos, 28 resultados, todos de prueba) **no se borran**: quedan archivados y de solo lectura. Los saldos actuales se conservan. No hacer `DROP` de tablas de sorteo en estas entregas.

## 6. Convenciones del repo (obligatorias)

- SQL idempotente en `supabase/manual-sql/buky/NN_nombre.sql` (el siguiente es **48**), con pruebas en `supabase/tests/buky/test_NN_*.sql`. Se aplica con el workflow `buky-supabase-deploy.yml` (nueva casilla por paso), nunca a mano en producción.
- Funciones `SECURITY DEFINER` con `SET search_path TO ''`, RLS activada en toda tabla nueva y acceso del atleta solo por RPC.
- Frontend en `src/features/buky/` (React + TypeScript + Vite + TanStack Query), textos en `src/features/buky/i18n.ts`, pruebas con Vitest. No cambiar el diseño visual existente.
- Codex no tiene Postgres ni Deno en este PC: el SQL se prueba en el harness Linux de Claude antes de aplicarlo. Entregar el SQL y sus pruebas en la rama; no declararlo probado.
- Rama `feat/buky-campanhas` y un PR por entrega. **No hacer merge, no aplicar SQL en producción, no desplegar Edge Functions y no compilar APK/AAB/iOS sin confirmación explícita de Cristhian.** Sin secretos en el chat ni en el repo.

## 7. Entregas

| # | Contenido |
|---|---|
| G1 | SQL 48: tablas, calendario automático (`pg_cron`), reseteo mensual, `buky_campaign_send`, constancia y puntaje, cierre con instantánea, límites por plan, claves de `app_settings`, RLS, pruebas |
| G2 | App del atleta: Bolsa con envío (hoja con stepper, «Metade»/«Tudo», confirmación Freemium), tarjeta de campaña con constancia, Campanhas (Atual \| Resultados), Ranking Cidade \| Nacional, «Prêmio ganho», invitación «Participar», etiqueta Freemium/Premium |
| G3 | Admin Campañas: calendario, «Cerrar y calcular», premios por puesto, suplentes, publicar resultados y correo; usuarios con plan, saldo, histórico, enviados y zerados |
| G4 | Cupones de parceiros: catálogo, descarga con código de 48 h, QR, pantalla «Físicos \| Digitais» |
| G5 | Patrocínio: Kit 3buk y Patrocínio 3buk (invitaciones, video, evaluación) |
| G6 | Retirar el lenguaje de sorteo: textos, tipos de aviso, correos, web 3buk.com (Regulamento, `/app/sorteios` → `/app/campanhas`), reglamento de campaña |

Orden: G1 primero. G2 y G3 pueden ir en paralelo cuando G1 esté probado.

---

## Decisiones finales del cliente (05/12/2026) — prevalecen sobre lo anterior

1. **Reinicio del saldo:** al terminar cada campaña (no a fin de mes). Un reinicio por usuario y campaña (`buky_campaign_resets`), movimiento `adjust` con `ref_type = 'campaign_reset'`; el histórico no baja. Los Bukys ganados después quedan para la campaña siguiente.
2. **Campañas:** duración normal de 15 días (calendario automático por defecto, `campaign_auto_generate`). El admin define campañas con fechas y duración propias (`admin_buky_campaign_define/update/cancel`), con plazo de respuesta del ganador por campaña (`response_days`; vacío = ajuste `winner_response_days`). Una definida reemplaza las automáticas aún no abiertas y sin participantes que se crucen.
3. **Premios por ciudad:** los carga el admin; las ciudades sin premios tienen ranking local y nacional pero no premios locales (`campaign_city_prizes_mode = only_with_prizes`). Físicos o digitales.
4. **Límites diarios:** Freemium 1 entrenamiento y 12 Bukys/día; Premium 3 entrenamientos y 21 Bukys/día. El treino livre cuenta como día cumplido.
5. **Video del Patrocínio 3buk:** máx. 60 s, grabado en el momento con la cámara de la app (sin galería); pregunta aleatoria de un banco administrable (`buky_sponsorship_questions`), la misma durante la edición; hasta 3 grabaciones (contadas por el servidor), se revisan en el celular y se envía un solo video definitivo; solo el admin lo ve (el atleta no puede leer el bucket). Sin límite de MB: la app comprime (~1,5 Mbps, 720p); el bucket tiene solo un tope técnico (`sponsor3buk_video_max_mb` = 50).
6. **Premios Premium:** el admin los define por campaña y posición, distintos de los Freemium (una campaña por plan).
7. **Desempate:** más días cumplidos; luego, quien envió primero.
8. **Premium:** suscripción anual R$ 50, 12 meses desde el pago; pago y activación manuales por correo (contato@3buk.com).
9. Se mantienen: Freemium→Premium mueve los envíos; plazo del ganador configurable; canje de cupones validado en el portal de proveedores.
