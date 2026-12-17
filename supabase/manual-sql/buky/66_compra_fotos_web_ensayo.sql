-- Ensayo del paso 66: aplica el SQL, lo prueba con datos ficticios y lo deshace TODO.
-- Resultado correcto: ERROR: DRYRUN66_OK_ROLLED_BACK 30 casos. Cualquier otro error indica el caso que falló (c1…c30).
-- Generado a partir de 66_compra_fotos_web.sql: si cambia ese archivo, hay que regenerar este.

-- 66 · Compra de fotos con Mercado Pago (web) y enlace de un solo uso desde la app nativa
-- 1. Nuevo producto de pago 'photo_purchase': una o varias fotos en un mismo pago. El precio sale de
--    app_settings.photo_price_cents en el momento de crear el pago y queda guardado por foto.
-- 2. Al aprobarse, el monto entra al saldo y en la misma transacción se descuenta cada foto entregada
--    (photo_downloads, charge = 'paid'), así el fotógrafo recibe su parte por el trigger del paso 62.
--    Si una foto ya no se puede entregar (despublicada o ya comprada), su valor queda en el saldo del atleta.
-- 3. Enlace de un solo uso (15 min): la app crea el enlace y el navegador paga sin iniciar sesión.
--    El enlace solo sirve para pagar esas fotos; no abre la cuenta. En la base se guarda solo su hash.
-- Crea 2 tablas, funciones y 1 tipo de aviso; reemplaza apply_premium_payment, revoke_premium_payment y
-- notify_payment_applied (CREATE OR REPLACE, conserva permisos). No toca datos existentes.
-- Ensayo sin cambios: 66_compra_fotos_web_ensayo.sql

BEGIN;

CREATE TABLE IF NOT EXISTS public.photo_payment_items (
  payment_id uuid NOT NULL REFERENCES public.payments(id) ON DELETE CASCADE,
  event_photo_id uuid NOT NULL,  -- sin FK: el registro de la venta se conserva aunque se borre la foto
  price_cents integer NOT NULL CHECK (price_cents > 0),
  delivered_at timestamptz,
  revoked_at timestamptz,
  PRIMARY KEY (payment_id, event_photo_id)
);
ALTER TABLE public.photo_payment_items ENABLE ROW LEVEL SECURITY;

CREATE TABLE IF NOT EXISTS public.photo_purchase_links (
  token_hash text PRIMARY KEY,
  user_id uuid NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  photo_ids uuid[] NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL,
  used_at timestamptz,
  payment_id uuid REFERENCES public.payments(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS photo_purchase_links_user_idx ON public.photo_purchase_links (user_id, created_at);
CREATE INDEX IF NOT EXISTS photo_purchase_links_payment_idx ON public.photo_purchase_links (payment_id);
ALTER TABLE public.photo_purchase_links ENABLE ROW LEVEL SECURITY;

-- Sin políticas: solo se accede por las funciones de abajo.
REVOKE ALL ON public.photo_payment_items, public.photo_purchase_links FROM PUBLIC, anon, authenticated;
GRANT ALL ON public.photo_payment_items, public.photo_purchase_links TO service_role;

INSERT INTO public.notification_types (kind, label, legacy, audience, description, implemented, push_enabled, email_enabled, in_app_enabled)
VALUES ('photo_purchased', 'Fotos compradas', false, 'athlete', 'Confirmação da compra de fotos.', true, true, false, true)
ON CONFLICT (kind) DO NOTHING;

-- Valida la selección con las mismas reglas de check_and_register_download y calcula el monto. Uso interno.
CREATE OR REPLACE FUNCTION public.photo_purchase_quote(p_user_id uuid, p_photo_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_ids uuid[];
  v_count integer;
  v_price integer := public.setting_int('photo_price_cents', 1000);
BEGIN
  SELECT array_agg(DISTINCT x) INTO v_ids FROM unnest(p_photo_ids) AS x WHERE x IS NOT NULL;
  v_count := coalesce(cardinality(v_ids), 0);
  IF p_user_id IS NULL THEN RETURN jsonb_build_object('ok', false, 'reason', 'not_authenticated'); END IF;
  IF v_count NOT BETWEEN 1 AND 20 THEN RETURN jsonb_build_object('ok', false, 'reason', 'invalid_selection'); END IF;
  IF v_price <= 0 THEN RETURN jsonb_build_object('ok', false, 'reason', 'not_for_sale'); END IF;
  IF (SELECT count(*) FROM public.event_photos WHERE id = ANY (v_ids) AND status = 'published') <> v_count THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'photo_not_available');
  END IF;
  IF (SELECT count(DISTINCT photo_id) FROM public.photo_face_matches WHERE user_id = p_user_id AND photo_id = ANY (v_ids)) <> v_count
     AND (public.setting_int('photo_require_face_match', 1) = 1
          OR NOT EXISTS (SELECT 1 FROM public.participations WHERE user_id = p_user_id AND status <> 'Não concluído')) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'not_recognized');
  END IF;
  IF EXISTS (SELECT 1 FROM public.photo_downloads WHERE user_id = p_user_id AND event_photo_id = ANY (v_ids)) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'already_owned');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.user_private WHERE user_id = p_user_id AND cpf IS NOT NULL) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'cpf_required');
  END IF;
  RETURN jsonb_build_object('ok', true, 'photo_ids', to_jsonb(v_ids), 'count', v_count,
                            'price_cents', v_price, 'amount_cents', v_price * v_count);
END $function$;

-- Crea el pago pendiente con sus fotos. Solo la Edge Function create-photo-checkout (service_role).
CREATE OR REPLACE FUNCTION public.photo_checkout_begin(p_user_id uuid, p_photo_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_quote jsonb := public.photo_purchase_quote(p_user_id, p_photo_ids);
  v_payment uuid;
BEGIN
  IF NOT (v_quote ->> 'ok')::boolean THEN RETURN v_quote; END IF;
  INSERT INTO public.payments (user_id, provider, product, amount_cents, currency, status)
  VALUES (p_user_id, 'mercadopago', 'photo_purchase', (v_quote ->> 'amount_cents')::integer, 'BRL', 'pending')
  RETURNING id INTO v_payment;
  INSERT INTO public.photo_payment_items (payment_id, event_photo_id, price_cents)
  SELECT v_payment, x::uuid, (v_quote ->> 'price_cents')::integer
  FROM jsonb_array_elements_text(v_quote -> 'photo_ids') AS x;
  RETURN v_quote || jsonb_build_object('payment_id', v_payment, 'user_id', p_user_id);
END $function$;

CREATE OR REPLACE FUNCTION public.photo_link_hash(p_token text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  SELECT encode(sha256(convert_to(coalesce(p_token, ''), 'UTF8')), 'hex')
$function$;

-- La app (con sesión) pide el enlace. Un enlace nuevo anula los anteriores sin usar.
CREATE OR REPLACE FUNCTION public.photo_link_create(p_photo_ids uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_uid uuid := auth.uid();
  v_quote jsonb := public.photo_purchase_quote(auth.uid(), p_photo_ids);
  v_token text;
  v_expires timestamptz := now() + interval '15 minutes';
BEGIN
  IF NOT (v_quote ->> 'ok')::boolean THEN RETURN v_quote; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(v_uid::text, 66));
  IF (SELECT count(*) FROM public.photo_purchase_links WHERE user_id = v_uid AND created_at > now() - interval '1 hour') >= 30 THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'too_many_links');
  END IF;
  UPDATE public.photo_purchase_links SET expires_at = now()
  WHERE user_id = v_uid AND used_at IS NULL AND expires_at > now();
  v_token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  INSERT INTO public.photo_purchase_links (token_hash, user_id, photo_ids, expires_at)
  SELECT public.photo_link_hash(v_token), v_uid, array_agg(x::uuid), v_expires
  FROM jsonb_array_elements_text(v_quote -> 'photo_ids') AS x;
  RETURN jsonb_build_object('ok', true, 'token', v_token, 'expires_at', v_expires, 'count', v_quote -> 'count',
                            'price_cents', v_quote -> 'price_cents', 'amount_cents', v_quote -> 'amount_cents');
END $function$;

-- Página pública /comprar-fotos: muestra las fotos y el total. Verla no gasta el enlace ni revela al usuario.
CREATE OR REPLACE FUNCTION public.photo_link_view(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_link public.photo_purchase_links%ROWTYPE;
  v_quote jsonb;
BEGIN
  SELECT * INTO v_link FROM public.photo_purchase_links WHERE token_hash = public.photo_link_hash(p_token);
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'reason', 'link_invalid'); END IF;
  IF v_link.used_at IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'reason', 'link_used'); END IF;
  IF v_link.expires_at <= now() THEN RETURN jsonb_build_object('ok', false, 'reason', 'link_expired'); END IF;
  v_quote := public.photo_purchase_quote(v_link.user_id, v_link.photo_ids);
  IF NOT (v_quote ->> 'ok')::boolean THEN RETURN v_quote; END IF;
  RETURN jsonb_build_object('ok', true, 'expires_at', v_link.expires_at, 'count', v_quote -> 'count',
    'price_cents', v_quote -> 'price_cents', 'amount_cents', v_quote -> 'amount_cents',
    'photos', (SELECT jsonb_agg(jsonb_build_object('id', p.id, 'image_url', p.image_url) ORDER BY p.id)
               FROM public.event_photos p WHERE p.id = ANY (v_link.photo_ids)));
END $function$;

-- Gasta el enlace y crea el pago. Solo la Edge Function (service_role).
CREATE OR REPLACE FUNCTION public.photo_checkout_begin_link(p_token text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_link public.photo_purchase_links%ROWTYPE;
  v_result jsonb;
BEGIN
  SELECT * INTO v_link FROM public.photo_purchase_links WHERE token_hash = public.photo_link_hash(p_token) FOR UPDATE;
  IF NOT FOUND THEN RETURN jsonb_build_object('ok', false, 'reason', 'link_invalid'); END IF;
  IF v_link.used_at IS NOT NULL THEN RETURN jsonb_build_object('ok', false, 'reason', 'link_used'); END IF;
  IF v_link.expires_at <= now() THEN RETURN jsonb_build_object('ok', false, 'reason', 'link_expired'); END IF;
  v_result := public.photo_checkout_begin(v_link.user_id, v_link.photo_ids);
  IF (v_result ->> 'ok')::boolean THEN
    UPDATE public.photo_purchase_links SET used_at = now(), payment_id = (v_result ->> 'payment_id')::uuid
    WHERE token_hash = v_link.token_hash;
  END IF;
  RETURN v_result;
END $function$;

-- Mercado Pago no respondió: se cancela el pago pendiente y el enlace vuelve a servir. Solo service_role.
CREATE OR REPLACE FUNCTION public.photo_checkout_abort(p_payment_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  UPDATE public.payments SET status = 'cancelled'
  WHERE id = p_payment_id AND product = 'photo_purchase' AND status = 'pending' AND preference_id IS NULL;
  IF FOUND THEN
    UPDATE public.photo_purchase_links SET used_at = NULL, payment_id = NULL WHERE payment_id = p_payment_id;
  END IF;
END $function$;

-- Entrega las fotos de un pago aprobado. La llama apply_premium_payment, que ya bloqueó la fila del pago.
CREATE OR REPLACE FUNCTION public.photo_purchase_apply(p_payment_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_payment public.payments%ROWTYPE;
  v_item record;
  v_cpf text;
  v_count integer := 0;
  v_left integer;
BEGIN
  SELECT * INTO v_payment FROM public.payments WHERE id = p_payment_id FOR UPDATE;
  IF NOT FOUND OR v_payment.product <> 'photo_purchase' OR v_payment.status <> 'approved'
     OR v_payment.premium_applied_at IS NOT NULL THEN
    RAISE EXCEPTION 'payment_not_applicable' USING ERRCODE = 'P0001';
  END IF;
  -- Mismo bloqueo que check_and_register_download: no se entrega dos veces la misma foto.
  PERFORM pg_advisory_xact_lock(hashtextextended(v_payment.user_id::text, 12));
  SELECT cpf INTO v_cpf FROM public.user_private WHERE user_id = v_payment.user_id;
  v_left := v_payment.amount_cents;
  PERFORM public.apply_wallet_movement(v_payment.user_id, v_payment.amount_cents, 'topup', 'payment', v_payment.id::text,
                                       'photo_topup:' || v_payment.id::text, 'Pagamento de fotos');
  FOR v_item IN SELECT i.event_photo_id, i.price_cents FROM public.photo_payment_items i
                WHERE i.payment_id = v_payment.id ORDER BY i.event_photo_id LOOP
    CONTINUE WHEN v_item.price_cents > v_left
      OR NOT EXISTS (SELECT 1 FROM public.event_photos p WHERE p.id = v_item.event_photo_id AND p.status = 'published')
      OR EXISTS (SELECT 1 FROM public.photo_downloads d WHERE d.user_id = v_payment.user_id AND d.event_photo_id = v_item.event_photo_id);
    PERFORM public.apply_wallet_movement(v_payment.user_id, -v_item.price_cents, 'photo_purchase', 'event_photo', v_item.event_photo_id::text,
                                         'photo_payment:' || v_payment.id::text || ':' || v_item.event_photo_id::text, NULL);
    INSERT INTO public.photo_downloads (user_id, event_photo_id, charge, amount_cents, cpf)
    VALUES (v_payment.user_id, v_item.event_photo_id, 'paid', v_item.price_cents, v_cpf);
    UPDATE public.photo_payment_items SET delivered_at = now()
    WHERE payment_id = v_payment.id AND event_photo_id = v_item.event_photo_id;
    v_left := v_left - v_item.price_cents;
    v_count := v_count + 1;
  END LOOP;
  UPDATE public.payments SET premium_applied_at = now() WHERE id = v_payment.id;
  RETURN jsonb_build_object('applied', true, 'product', 'photo_purchase', 'photos', v_count, 'left_in_wallet_cents', v_left);
END $function$;

-- Reembolso o contracargo: retira las fotos de ese pago y lo que haya quedado en el saldo.
-- Si el fotógrafo ya cobró una foto, esa venta se conserva (no se le descuenta lo pagado).
CREATE OR REPLACE FUNCTION public.photo_purchase_revoke(p_payment_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_payment public.payments%ROWTYPE;
  v_item record;
  v_download bigint;
  v_left bigint;
  v_balance bigint;
  v_take bigint;
  v_count integer := 0;
BEGIN
  SELECT * INTO v_payment FROM public.payments WHERE id = p_payment_id FOR UPDATE;
  IF NOT FOUND OR v_payment.product <> 'photo_purchase' OR v_payment.status NOT IN ('refunded', 'charged_back') THEN
    RAISE EXCEPTION 'payment_not_reverted' USING ERRCODE = 'P0001';
  END IF;
  IF v_payment.user_id IS NULL THEN RETURN jsonb_build_object('revoked', false, 'reason', 'not_applicable'); END IF;
  IF v_payment.premium_applied_at IS NULL THEN RETURN jsonb_build_object('revoked', false, 'reason', 'not_applied'); END IF;
  IF v_payment.premium_revoked_at IS NOT NULL THEN RETURN jsonb_build_object('revoked', false, 'reason', 'already_revoked'); END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(v_payment.user_id::text, 12));
  SELECT v_payment.amount_cents - coalesce(sum(price_cents), 0) INTO v_left
  FROM public.photo_payment_items WHERE payment_id = v_payment.id AND delivered_at IS NOT NULL;
  FOR v_item IN SELECT event_photo_id FROM public.photo_payment_items WHERE payment_id = v_payment.id AND delivered_at IS NOT NULL LOOP
    SELECT id INTO v_download FROM public.photo_downloads
    WHERE user_id = v_payment.user_id AND event_photo_id = v_item.event_photo_id AND charge = 'paid' FOR UPDATE;
    CONTINUE WHEN NOT FOUND OR EXISTS (SELECT 1 FROM public.buky_photo_earnings WHERE download_id = v_download AND status = 'paid');
    DELETE FROM public.buky_photo_earnings WHERE download_id = v_download;
    DELETE FROM public.photo_downloads WHERE id = v_download;
    UPDATE public.photo_payment_items SET revoked_at = now()
    WHERE payment_id = v_payment.id AND event_photo_id = v_item.event_photo_id;
    v_count := v_count + 1;
  END LOOP;
  SELECT coalesce(balance_cents, 0) INTO v_balance FROM public.wallet_balances WHERE user_id = v_payment.user_id;
  v_take := LEAST(v_left, coalesce(v_balance, 0));
  IF v_take > 0 THEN
    PERFORM public.apply_wallet_movement(v_payment.user_id, -v_take, 'payment_reverted', 'payment', v_payment.id::text,
                                         'reverted:' || v_payment.id::text, 'Pagamento estornado');
  END IF;
  UPDATE public.payments SET premium_revoked_at = now() WHERE id = v_payment.id;
  RETURN jsonb_build_object('revoked', true, 'product', 'photo_purchase', 'photos', v_count, 'wallet_removed_cents', GREATEST(v_take, 0));
END $function$;

-- Igual a producción más la rama photo_purchase.
CREATE OR REPLACE FUNCTION public.apply_premium_payment(p_payment_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_payment public.payments%ROWTYPE;
  v_current_until timestamptz;
  v_was_active boolean;
  v_new_until timestamptz;
  v_grant integer;
  v_order public.shop_orders%ROWTYPE;
  v_item record;
  v_shop_ok boolean;
BEGIN
  SELECT * INTO v_payment FROM public.payments WHERE id = p_payment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'payment_not_found' USING ERRCODE = 'P0002';
  END IF;
  IF v_payment.status <> 'approved' THEN
    RAISE EXCEPTION 'payment_not_approved' USING ERRCODE = 'P0001';
  END IF;
  IF v_payment.user_id IS NULL THEN
    RAISE EXCEPTION 'payment_without_user' USING ERRCODE = 'P0001';
  END IF;
  IF v_payment.premium_applied_at IS NOT NULL THEN
    RETURN jsonb_build_object('applied', false, 'reason', 'already_applied');
  END IF;

  -- 66: compra de fotos
  IF v_payment.product = 'photo_purchase' THEN
    RETURN public.photo_purchase_apply(v_payment.id);
  END IF;
  IF v_payment.product = 'shop_freight' THEN
    SELECT * INTO v_order FROM public.shop_orders WHERE freight_payment_id = v_payment.id AND user_id = v_payment.user_id FOR UPDATE;
    IF FOUND AND v_order.status = 'freight_pending' AND v_order.freight_cents = v_payment.amount_cents THEN
      UPDATE public.shop_orders SET status = 'preparing', freight_paid_at = now(), freight_payment_method = 'mercadopago' WHERE id = v_order.id;
    ELSE
      PERFORM public.apply_wallet_movement(v_payment.user_id, v_payment.amount_cents, 'shop_refund', 'payment', v_payment.id::text, 'freight_late:' || v_payment.id::text);
      INSERT INTO public.notifications(user_id, type, title, message) VALUES (v_payment.user_id, 'shop_order_refunded', 'Frete devolvido', 'O valor do frete foi devolvido ao seu saldo.');
    END IF;
    UPDATE public.payments SET premium_applied_at = now() WHERE id = v_payment.id;
    RETURN jsonb_build_object('applied', true, 'product', 'shop_freight');
  END IF;
  IF v_payment.product = 'shop_order' THEN
    SELECT * INTO v_order FROM public.shop_orders
    WHERE payment_id = v_payment.id AND user_id = v_payment.user_id FOR UPDATE;

    IF FOUND AND v_order.total_cents = v_payment.amount_cents AND v_order.status = 'pending_payment' THEN
      -- Caso normal (aunque la reserva haya vencido hace instantes: el stock sigue descontado).
      UPDATE public.shop_orders SET status = CASE WHEN v_order.shipping_service = 'A combinar' THEN 'awaiting_freight' ELSE 'paid' END, paid_at = now(), payment_method = 'mercadopago' WHERE id = v_order.id;
      v_shop_ok := true;
    ELSIF FOUND AND v_order.total_cents = v_payment.amount_cents AND v_order.status = 'cancelled' AND v_order.paid_at IS NULL THEN
      -- Pago tardío: la reserva venció y el stock se liberó. Se intenta reservar de nuevo todo el pedido;
      -- si falta alguna unidad, no se vende y el monto pagado vuelve al saldo del atleta.
      BEGIN
        FOR v_item IN SELECT variant_id, qty FROM public.shop_order_items WHERE order_id = v_order.id ORDER BY variant_id LOOP
          UPDATE public.shop_variants SET stock = stock - v_item.qty WHERE id = v_item.variant_id AND stock >= v_item.qty;
          IF NOT FOUND THEN RAISE EXCEPTION 'late_payment_no_stock'; END IF;
        END LOOP;
        UPDATE public.shop_orders SET status = CASE WHEN v_order.shipping_service = 'A combinar' THEN 'awaiting_freight' ELSE 'paid' END, paid_at = now(), payment_method = 'mercadopago' WHERE id = v_order.id;
        v_shop_ok := true;
      EXCEPTION WHEN raise_exception THEN
        IF SQLERRM <> 'late_payment_no_stock' THEN RAISE; END IF;
        v_shop_ok := false;  -- el bloque deshace las reservas parciales
      END;
    ELSIF FOUND AND v_order.paid_at IS NOT NULL THEN
      UPDATE public.payments SET premium_applied_at = now() WHERE id = v_payment.id;
      RETURN jsonb_build_object('applied', false, 'reason', 'already_paid');
    ELSE
      v_shop_ok := false;  -- pedido inexistente o monto distinto: no se entrega nada, se devuelve al saldo
    END IF;

    UPDATE public.payments SET premium_applied_at = now() WHERE id = v_payment.id;
    IF v_shop_ok THEN
      IF v_order.shipping_service = 'A combinar' THEN
        PERFORM public.buky_notify_admins('shop_freight_waiting', 'Novo pedido aguardando frete', v_order.id::text);
      END IF;
      INSERT INTO public.notifications (user_id, type, title, message)
      VALUES (v_payment.user_id, 'shop_order_paid', 'Pagamento confirmado', 'Seu pedido foi pago.');
      RETURN jsonb_build_object('applied', true, 'product', 'shop_order');
    END IF;
    PERFORM public.apply_wallet_movement(v_payment.user_id, v_payment.amount_cents, 'shop_refund', 'payment',
                                         v_payment.id::text, 'shop_late:' || v_payment.id::text,
                                         'Pagamento recebido depois do fim da reserva; valor devolvido ao saldo');
    INSERT INTO public.notifications (user_id, type, title, message)
    VALUES (v_payment.user_id, 'shop_order_refunded', 'Pedido não confirmado',
            'Seu pagamento chegou depois do fim da reserva e o produto esgotou. O valor foi devolvido ao seu saldo 3buk.');
    RETURN jsonb_build_object('applied', true, 'product', 'shop_order', 'refunded_to_wallet', v_payment.amount_cents);
  END IF;
  IF v_payment.product = 'wallet_topup' THEN
    -- Recarga: el monto pagado entra al saldo
    PERFORM public.apply_wallet_movement(v_payment.user_id, v_payment.amount_cents, 'topup', 'payment',
                                         v_payment.id::text, 'topup:' || v_payment.id::text, NULL);
    UPDATE public.payments SET premium_applied_at = now() WHERE id = v_payment.id;
    RETURN jsonb_build_object('applied', true, 'product', 'wallet_topup', 'wallet_cents', v_payment.amount_cents);
  END IF;

  IF v_payment.product <> 'premium_annual' THEN
    RAISE EXCEPTION 'unsupported_product' USING ERRCODE = 'P0001';
  END IF;

  SELECT premium_until INTO v_current_until FROM public.users WHERE id = v_payment.user_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'user_not_found' USING ERRCODE = 'P0002';
  END IF;
  v_was_active := v_current_until IS NOT NULL AND v_current_until > now();
  v_new_until := GREATEST(COALESCE(v_current_until, now()), now()) + interval '1 year';
  UPDATE public.users
  SET plan = 'Premium',
      premium_since = CASE WHEN v_was_active THEN COALESCE(premium_since, now()) ELSE now() END,
      premium_until = v_new_until
  WHERE id = v_payment.user_id;

  -- R$50 de saldo por cada pago del Premium (idempotente por pago)
  v_grant := public.setting_int('wallet_premium_grant_cents', 5000);
  IF v_grant > 0 THEN
    PERFORM public.apply_wallet_movement(v_payment.user_id, v_grant, 'premium_bonus', 'payment',
                                         v_payment.id::text, 'premium:' || v_payment.id::text, NULL);
  END IF;
  UPDATE public.payments SET premium_applied_at = now() WHERE id = v_payment.id;
  RETURN jsonb_build_object('applied', true, 'product', 'premium_annual', 'premium_until', v_new_until,
                            'wallet_cents', GREATEST(v_grant, 0));
END;
$function$;

CREATE OR REPLACE FUNCTION public.revoke_premium_payment(p_payment_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_payment public.payments%ROWTYPE;
  v_until timestamptz;
  v_new_until timestamptz;
  v_granted bigint;
  v_balance bigint;
  v_take bigint := 0;
BEGIN
  SELECT * INTO v_payment FROM public.payments WHERE id = p_payment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'payment_not_found' USING ERRCODE = 'P0002';
  END IF;
  IF v_payment.status NOT IN ('refunded', 'charged_back') THEN
    RAISE EXCEPTION 'payment_not_reverted' USING ERRCODE = 'P0001';
  END IF;
  -- 66: compra de fotos
  IF v_payment.product = 'photo_purchase' THEN
    RETURN public.photo_purchase_revoke(v_payment.id);
  END IF;
  IF v_payment.product = 'shop_freight' THEN
    IF v_payment.premium_revoked_at IS NOT NULL THEN RETURN jsonb_build_object('revoked', false); END IF;
    UPDATE public.shop_orders SET status = 'freight_pending', freight_paid_at = NULL, freight_payment_id = NULL, freight_payment_method = NULL
      WHERE freight_payment_id = v_payment.id AND status = 'preparing';
    UPDATE public.payments SET premium_revoked_at = now() WHERE id = v_payment.id;
    RETURN jsonb_build_object('revoked', true);
  END IF;
  IF v_payment.product = 'shop_order' THEN
    IF v_payment.premium_revoked_at IS NOT NULL THEN RETURN jsonb_build_object('revoked',false,'reason','already_revoked'); END IF;
    PERFORM 1 FROM public.shop_orders WHERE payment_id=v_payment.id FOR UPDATE;
    IF FOUND THEN
      PERFORM public.shop_restore_stock(id) FROM public.shop_orders WHERE payment_id=v_payment.id AND status <> 'cancelled';
      UPDATE public.shop_orders SET status='cancelled' WHERE payment_id=v_payment.id AND status <> 'cancelled';
    END IF;
    UPDATE public.payments SET premium_revoked_at=now() WHERE id=v_payment.id;
    RETURN jsonb_build_object('revoked',true);
  END IF;
  IF v_payment.product NOT IN ('premium_annual', 'wallet_topup') OR v_payment.user_id IS NULL THEN
    RETURN jsonb_build_object('revoked', false, 'reason', 'not_applicable');
  END IF;
  IF v_payment.premium_applied_at IS NULL THEN
    RETURN jsonb_build_object('revoked', false, 'reason', 'not_applied');
  END IF;
  IF v_payment.premium_revoked_at IS NOT NULL THEN
    RETURN jsonb_build_object('revoked', false, 'reason', 'already_revoked');
  END IF;

  IF v_payment.product = 'premium_annual' THEN
    SELECT premium_until INTO v_until FROM public.users WHERE id = v_payment.user_id FOR UPDATE;
    IF v_until IS NOT NULL THEN
      v_new_until := v_until - interval '1 year';
      UPDATE public.users
      SET premium_until = v_new_until,
          plan = CASE WHEN v_new_until > now() THEN 'Premium' ELSE 'Freemium' END
      WHERE id = v_payment.user_id;
    END IF;
  END IF;

  -- Se retira del saldo lo que ese pago acreditó y todavía no se usó
  SELECT delta_cents INTO v_granted FROM public.wallet_ledger
  WHERE user_id = v_payment.user_id
    AND idempotency_key = CASE v_payment.product WHEN 'wallet_topup' THEN 'topup:' ELSE 'premium:' END || v_payment.id::text;
  IF v_granted IS NOT NULL AND v_granted > 0 THEN
    SELECT coalesce(balance_cents, 0) INTO v_balance FROM public.wallet_balances WHERE user_id = v_payment.user_id;
    v_take := LEAST(v_granted, coalesce(v_balance, 0));
    IF v_take > 0 THEN
      PERFORM public.apply_wallet_movement(v_payment.user_id, -v_take, 'payment_reverted', 'payment', v_payment.id::text,
                                           'reverted:' || v_payment.id::text, 'Pagamento estornado');
    END IF;
  END IF;

  UPDATE public.payments SET premium_revoked_at = now() WHERE id = v_payment.id;
  RETURN jsonb_build_object('revoked', true, 'premium_until', v_new_until, 'wallet_removed_cents', v_take);
END;
$function$;

CREATE OR REPLACE FUNCTION public.notify_payment_applied()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_until timestamptz; v_delivered integer; v_total integer;
BEGIN
 IF OLD.premium_applied_at IS NULL AND NEW.premium_applied_at IS NOT NULL AND NEW.status='approved' THEN
   IF NEW.product='premium_annual' THEN
     SELECT premium_until INTO v_until FROM public.users WHERE id=NEW.user_id;
     PERFORM public.notify_event(NEW.user_id,'premium_activated',NEW.id::text,'Você agora é Premium!',
       format('Seu plano Premium está ativo até %s. Aproveite fotos, saldo e prêmios.',to_char(v_until AT TIME ZONE 'America/Sao_Paulo','DD/MM/YYYY')));
   ELSIF NEW.product='wallet_topup' THEN
     PERFORM public.notify_event(NEW.user_id,'wallet_credited',NEW.id::text,'Saldo creditado','Sua recarga foi aprovada e o saldo está disponível.');
   ELSIF NEW.product='photo_purchase' THEN
     SELECT count(delivered_at), count(*) INTO v_delivered, v_total FROM public.photo_payment_items WHERE payment_id=NEW.id;
     PERFORM public.notify_event(NEW.user_id,'photo_purchased',NEW.id::text,
       CASE WHEN v_delivered=0 THEN 'Pagamento recebido' ELSE 'Suas fotos estão liberadas' END,
       CASE WHEN v_delivered=v_total THEN 'Pagamento confirmado. Baixe em Fotos > Minhas fotos.'
            WHEN v_delivered=0 THEN 'As fotos não estavam mais disponíveis. O valor ficou no seu saldo 3buk.'
            ELSE 'Baixe em Fotos > Minhas fotos. O valor das fotos indisponíveis ficou no seu saldo 3buk.' END);
   END IF;
 END IF;
 RETURN NEW;
END $function$;

REVOKE ALL ON FUNCTION public.photo_purchase_quote(uuid, uuid[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.photo_checkout_begin(uuid, uuid[]) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.photo_checkout_begin_link(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.photo_checkout_abort(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.photo_purchase_apply(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.photo_purchase_revoke(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.photo_link_hash(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.photo_link_create(uuid[]) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.photo_link_view(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.photo_checkout_begin(uuid, uuid[]), public.photo_checkout_begin_link(text),
  public.photo_checkout_abort(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.photo_link_create(uuid[]) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.photo_link_view(text) TO anon, authenticated, service_role;


-- ===== Ensayo: usuario, fotos y pagos ficticios; todo se deshace al final =====
DO $ensayo$
DECLARE
  u uuid := gen_random_uuid(); u2 uuid := gen_random_uuid(); ph uuid[] := ARRAY[gen_random_uuid(), gen_random_uuid(), gen_random_uuid()];
  v_price integer := public.setting_int('photo_price_cents', 1000);
  fot uuid; r jsonb; v jsonb; tok text; pay uuid; n integer; casos integer := 0;
BEGIN
  INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES (u, u || '@ensayo66.invalid', '{"accepted_terms": true}'), (u2, u2 || '@ensayo66.invalid', '{"accepted_terms": true}');
  INSERT INTO public.users (id, email, name) VALUES (u, u || '@ensayo66.invalid', 'Ensaio 66'), (u2, u2 || '@ensayo66.invalid', 'Ensaio 66 B')
  ON CONFLICT (id) DO NOTHING;
  SELECT id INTO fot FROM public.photographers LIMIT 1;  -- para comprobar la parte del fotógrafo
  INSERT INTO public.event_photos (id, image_url, status, photographer_id) SELECT x, 'https://ensayo66.invalid/' || x || '.jpg', 'published', fot FROM unnest(ph) x;
  PERFORM set_config('request.jwt.claim.sub', u::text, true), set_config('request.jwt.claims', json_build_object('sub', u, 'role', 'authenticated')::text, true);

  -- 1. Reglas: no reconocida, sin CPF, selección vacía
  r := public.photo_link_create(ph[1:2]); ASSERT r ->> 'reason' = 'not_recognized', 'c1 ' || r::text;
  INSERT INTO public.photo_face_matches (user_id, photo_id, similarity) SELECT u, x, 0.9 FROM unnest(ph) x;
  r := public.photo_link_create(ph[1:2]); ASSERT r ->> 'reason' = 'cpf_required', 'c2 ' || r::text;
  INSERT INTO public.user_private (user_id, cpf) VALUES (u, '52998224725');
  r := public.photo_link_create('{}'); ASSERT r ->> 'reason' = 'invalid_selection', 'c3 ' || r::text;
  casos := casos + 3;

  -- 2. Enlace: se ve sin gastarlo, sirve una sola vez y el nuevo anula al anterior
  r := public.photo_link_create(ph[1:1]); tok := r ->> 'token';
  r := public.photo_link_create(ph[1:2]); ASSERT (r ->> 'ok')::boolean AND (r ->> 'amount_cents')::integer = 2 * v_price, 'c4 ' || r::text;
  ASSERT public.photo_link_view(tok) ->> 'reason' = 'link_expired', 'c5';
  tok := r ->> 'token';
  v := public.photo_link_view(tok); ASSERT jsonb_array_length(v -> 'photos') = 2 AND NOT v ? 'user_id', 'c6 ' || v::text;
  ASSERT public.photo_link_view('x') ->> 'reason' = 'link_invalid', 'c7';
  ASSERT NOT EXISTS (SELECT 1 FROM public.photo_purchase_links WHERE token_hash = tok), 'c8';
  r := public.photo_checkout_begin_link(tok); pay := (r ->> 'payment_id')::uuid; ASSERT pay IS NOT NULL, 'c9 ' || r::text;
  ASSERT public.photo_checkout_begin_link(tok) ->> 'reason' = 'link_used', 'c10';
  casos := casos + 7;

  -- 3. Si Mercado Pago falla, el enlace vuelve a servir
  PERFORM public.photo_checkout_abort(pay);
  ASSERT (SELECT status FROM public.payments WHERE id = pay) = 'cancelled', 'c11';
  r := public.photo_checkout_begin_link(tok); pay := (r ->> 'payment_id')::uuid; ASSERT pay IS NOT NULL, 'c12 ' || r::text;
  casos := casos + 2;

  -- 4. Pago aprobado: entrega las 2 fotos, saldo en 0 y no duplica
  UPDATE public.payments SET status = 'approved' WHERE id = pay;
  r := public.apply_premium_payment(pay); ASSERT (r ->> 'photos')::integer = 2, 'c13 ' || r::text;
  ASSERT public.apply_premium_payment(pay) ->> 'reason' = 'already_applied', 'c14';
  SELECT count(*) INTO n FROM public.photo_downloads WHERE user_id = u AND charge = 'paid' AND amount_cents = v_price; ASSERT n = 2, 'c15';
  ASSERT (SELECT balance_cents FROM public.wallet_balances WHERE user_id = u) = 0, 'c16';
  r := public.check_and_register_download(ph[1], false); ASSERT (r ->> 'allowed')::boolean AND r ->> 'charged' = 'none', 'c17 ' || r::text;
  r := public.photo_link_create(ph[1:1]); ASSERT r ->> 'reason' = 'already_owned', 'c18 ' || r::text;
  SELECT count(*) INTO n FROM public.notifications WHERE user_id = u AND type = 'photo_purchased'; ASSERT n = 1, 'c19 avisos ' || n;
  IF fot IS NOT NULL THEN
    SELECT count(*) INTO n FROM public.buky_photo_earnings e JOIN public.photo_downloads d ON d.id = e.download_id
    WHERE d.user_id = u AND e.gross_cents = v_price AND e.status = 'pending'; ASSERT n = 2, 'c19b parte del fotógrafo ' || n;
  END IF;
  casos := casos + 7;

  -- 5. Foto despublicada antes de aprobarse: no se entrega y el valor queda en el saldo
  r := public.photo_checkout_begin(u, ph[3:3]); ASSERT (r ->> 'ok')::boolean, 'c20 ' || r::text;
  UPDATE public.event_photos SET status = 'rejected' WHERE id = ph[3];
  UPDATE public.payments SET status = 'approved' WHERE id = (r ->> 'payment_id')::uuid;
  v := public.apply_premium_payment((r ->> 'payment_id')::uuid);
  ASSERT (v ->> 'photos')::integer = 0 AND (v ->> 'left_in_wallet_cents')::integer = v_price, 'c21 ' || v::text;
  UPDATE public.payments SET status = 'refunded' WHERE id = (r ->> 'payment_id')::uuid;
  v := public.revoke_premium_payment((r ->> 'payment_id')::uuid);
  ASSERT (v ->> 'wallet_removed_cents')::integer = v_price, 'c22 ' || v::text;
  casos := casos + 3;

  -- 6. Reembolso: se retiran las fotos y se pueden volver a comprar
  UPDATE public.payments SET status = 'refunded' WHERE id = pay;
  v := public.revoke_premium_payment(pay); ASSERT (v ->> 'photos')::integer = 2, 'c23 ' || v::text;
  ASSERT public.revoke_premium_payment(pay) ->> 'reason' = 'already_revoked', 'c24';
  ASSERT NOT EXISTS (SELECT 1 FROM public.photo_downloads WHERE user_id = u), 'c25';
  r := public.photo_checkout_begin(u, ph[1:1]);
  UPDATE public.payments SET status = 'approved' WHERE id = (r ->> 'payment_id')::uuid;
  v := public.apply_premium_payment((r ->> 'payment_id')::uuid); ASSERT (v ->> 'photos')::integer = 1, 'c26 ' || v::text;
  IF fot IS NOT NULL THEN  -- venta ya cobrada por el fotógrafo: el reembolso la conserva
    UPDATE public.buky_photo_earnings e SET status = 'paid', paid_at = now() FROM public.photo_downloads d WHERE d.id = e.download_id AND d.user_id = u;
    UPDATE public.payments SET status = 'refunded' WHERE id = (r ->> 'payment_id')::uuid;
    v := public.revoke_premium_payment((r ->> 'payment_id')::uuid); ASSERT (v ->> 'photos')::integer = 0, 'c26b ' || v::text;
  END IF;
  casos := casos + 4;

  -- 7. Otra cuenta no puede comprar fotos en las que no aparece; la recarga de saldo sigue igual
  ASSERT public.photo_checkout_begin(u2, ph[1:1]) ->> 'reason' = 'not_recognized', 'c27';
  INSERT INTO public.payments (user_id, provider, product, amount_cents, currency, status)
  VALUES (u2, 'mercadopago', 'wallet_topup', 2000, 'BRL', 'approved') RETURNING id INTO pay;
  v := public.apply_premium_payment(pay); ASSERT (v ->> 'wallet_cents')::integer = 2000, 'c28 ' || v::text;
  UPDATE public.payments SET status = 'refunded' WHERE id = pay;
  v := public.revoke_premium_payment(pay); ASSERT (v ->> 'wallet_removed_cents')::integer = 2000, 'c29 ' || v::text;
  casos := casos + 3;

  -- 8. Permisos
  ASSERT NOT has_function_privilege('authenticated', 'public.photo_checkout_begin(uuid, uuid[])', 'EXECUTE')
     AND NOT has_function_privilege('anon', 'public.photo_checkout_begin_link(text)', 'EXECUTE')
     AND NOT has_function_privilege('authenticated', 'public.photo_purchase_apply(uuid)', 'EXECUTE')
     AND NOT has_function_privilege('authenticated', 'public.apply_premium_payment(uuid)', 'EXECUTE')
     AND NOT has_function_privilege('anon', 'public.photo_link_create(uuid[])', 'EXECUTE')
     AND has_function_privilege('anon', 'public.photo_link_view(text)', 'EXECUTE')
     AND NOT has_table_privilege('authenticated', 'public.photo_purchase_links', 'SELECT')
     AND NOT has_table_privilege('anon', 'public.photo_payment_items', 'SELECT'), 'c30 permisos';
  casos := casos + 1;

  RAISE EXCEPTION 'DRYRUN66_OK_ROLLED_BACK % casos', casos;
END $ensayo$;

ROLLBACK;
