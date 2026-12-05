\c - postgres
\i :sqldir/49_cupons_parceiros.sql
\i :sqldir/49_cupons_parceiros.sql

BEGIN;
INSERT INTO public.users(id, email, name, nickname, role, city_code) VALUES
 ('49000000-0000-0000-0000-000000000001', 'a1@t49', 'Ana Atleta',  'ana49',  'USUARIO', 1100015),
 ('49000000-0000-0000-0000-000000000002', 'a2@t49', 'Beto Atleta', 'beto49', 'USUARIO', 3304557),
 ('49000000-0000-0000-0000-000000000003', 'p1@t49', 'Pedro Loja',  'pedro49','USUARIO', 1100015),
 ('49000000-0000-0000-0000-000000000004', 'p2@t49', 'Paula Outra', 'paula49','USUARIO', 1100015),
 ('49000000-0000-0000-0000-000000000099', 'adm@t49','Admin',       'adm49',  'ADMIN',   1100015);
INSERT INTO public.buky_sponsors(id, name) VALUES ('49000000-0000-0000-0000-0000000000a1', 'Loja A'), ('49000000-0000-0000-0000-0000000000a2', 'Loja B');
INSERT INTO public.buky_sponsor_members(sponsor_id, user_id, role) VALUES ('49000000-0000-0000-0000-0000000000a1', '49000000-0000-0000-0000-000000000003', 'owner'),
  ('49000000-0000-0000-0000-0000000000a2', '49000000-0000-0000-0000-000000000004', 'owner');

CREATE FUNCTION pg_temp.as_user(p text) RETURNS void LANGUAGE sql AS $$ SELECT set_config('request.jwt.claim.sub', p, true) $$;

-- Catálogo cargado por el admin
DO $$ DECLARE id1 uuid; id2 uuid; id3 uuid; j jsonb; BEGIN
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000001');
  BEGIN PERFORM public.admin_buky_partner_coupon_save(NULL, '49000000-0000-0000-0000-0000000000a1', 'X cupom', NULL, NULL, NULL, 'digital', NULL, NULL, 1, NULL, NULL, NULL, NULL, true);
    RAISE EXCEPTION 'un atleta cargó un cupón'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000099');
  -- físico en Porto Velho (1100015): stock 1, límite mensual 2
  id1 := public.admin_buky_partner_coupon_save(NULL, '49000000-0000-0000-0000-0000000000a1', 'Cupom físico', 'desc', '20% off', NULL, 'physical', 1100015, 1, 2, NULL, NULL, NULL, NULL, true);
  -- digital sin stock máximo, límite 1
  id2 := public.admin_buky_partner_coupon_save(NULL, '49000000-0000-0000-0000-0000000000a2', 'Cupom digital', NULL, '10% off', NULL, 'digital', 3304557, NULL, 1, 1, NULL, NULL, NULL, true);
  IF (SELECT city_code FROM public.buky_partner_coupons WHERE id = id2) IS NOT NULL THEN RAISE EXCEPTION 'el digital no lleva ciudad'; END IF;
  -- físico sin ciudad inválido
  BEGIN PERFORM public.admin_buky_partner_coupon_save(NULL, '49000000-0000-0000-0000-0000000000a1', 'Sem cidade', NULL, NULL, NULL, 'physical', NULL, NULL, 1, NULL, NULL, NULL, NULL, true);
    RAISE EXCEPTION 'físico sin ciudad aceptado'; EXCEPTION WHEN check_violation THEN NULL; END;
  -- cupón de otra ciudad e inactivo
  id3 := public.admin_buky_partner_coupon_save(NULL, '49000000-0000-0000-0000-0000000000a1', 'Cupom Niteroi', NULL, NULL, NULL, 'physical', 3304557, NULL, 1, NULL, NULL, NULL, NULL, true);
  PERFORM public.admin_buky_partner_coupon_save(NULL, '49000000-0000-0000-0000-0000000000a1', 'Cupom pausado', NULL, NULL, NULL, 'digital', NULL, NULL, 1, NULL, NULL, NULL, NULL, false);
  IF jsonb_array_length(public.admin_buky_partner_coupons()) <> 4 THEN RAISE EXCEPTION 'lista admin'; END IF;
  PERFORM set_config('t49.c1', id1::text, false); PERFORM set_config('t49.c2', id2::text, false); PERFORM set_config('t49.c3', id3::text, false);
END $$;

-- Catálogo del atleta: físicos de su ciudad + digitales de Brasil, sin pausados
DO $$ DECLARE j jsonb; BEGIN
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000001');
  j := public.buky_coupon_catalog();
  IF jsonb_array_length(j) <> 2 OR NOT (j::text ~ 'Cupom físico') OR NOT (j::text ~ 'Cupom digital') OR j::text ~ 'Niteroi|pausado' THEN RAISE EXCEPTION 'catálogo Ana: %', j; END IF;
  IF jsonb_array_length(public.buky_coupon_catalog('digital')) <> 1 OR jsonb_array_length(public.buky_coupon_catalog('physical')) <> 1 THEN RAISE EXCEPTION 'filtro por tipo'; END IF;
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000002');
  j := public.buky_coupon_catalog('physical');
  IF jsonb_array_length(j) <> 1 OR NOT (j::text ~ 'Cupom Niteroi') THEN RAISE EXCEPTION 'catálogo Beto: %', j; END IF;
  BEGIN PERFORM public.buky_coupon_download(current_setting('t49.c1')::uuid); RAISE EXCEPTION 'descargó un cupón físico de otra ciudad';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'coupon_other_city' THEN RAISE; END IF; END;
END $$;

-- Descarga: código, idempotencia, límite mensual y stock
DO $$ DECLARE j jsonb; code1 text; c1 uuid := current_setting('t49.c1')::uuid; BEGIN
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000001');
  j := public.buky_coupon_download(c1);
  code1 := j->'download'->>'code';
  IF (j->>'duplicate')::boolean OR code1 !~ '^3BUK-[A-HJ-NP-Z2-9]{4}-[A-HJ-NP-Z2-9]{4}$' OR length(j->'download'->>'token') <> 48 THEN RAISE EXCEPTION 'descarga: %', j; END IF;
  IF abs(extract(epoch FROM (j->'download'->>'expires_at')::timestamptz - now()) - 48 * 3600) > 5 THEN RAISE EXCEPTION 'vigencia de 48 h'; END IF;
  -- Repetir con la copia vigente devuelve la misma (no acumulativo)
  j := public.buky_coupon_download(c1);
  IF NOT (j->>'duplicate')::boolean OR j->'download'->>'code' <> code1 OR (SELECT count(*) FROM public.buky_coupon_downloads WHERE coupon_id = c1) <> 1 THEN RAISE EXCEPTION 'no acumulativo: %', j; END IF;
  -- Con stock 1 y una copia vigente de Ana, el otro atleta no puede (stock agotado) — Beto es de otra ciudad, usa Pedro (misma ciudad)
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000003');
  BEGIN PERFORM public.buky_coupon_download(c1); RAISE EXCEPTION 'descargó con stock agotado';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'out_of_stock' THEN RAISE; END IF; END;
  -- Catálogo refleja la copia activa y que ya no se puede bajar otra
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000001');
  j := public.buky_coupon_catalog('physical');
  IF NOT (j->0->>'can_download')::boolean = false OR j->0->'active_download'->>'code' <> code1 OR (j->0->>'stock_left')::int <> 0 THEN RAISE EXCEPTION 'catálogo con copia activa: %', j; END IF;
  -- Vence la copia: devuelve el stock y se puede volver a bajar (límite 2 al mes)
  UPDATE public.buky_coupon_downloads SET downloaded_at = now() - interval '49 hours', expires_at = now() - interval '1 hour' WHERE coupon_id = c1;
  j := public.buky_coupon_download(c1);
  IF (j->>'duplicate')::boolean OR j->'download'->>'code' = code1 THEN RAISE EXCEPTION 'segunda descarga tras vencer: %', j; END IF;
  -- Ya usó 2 de 2 este mes
  UPDATE public.buky_coupon_downloads SET expires_at = now() - interval '1 minute', downloaded_at = now() - interval '2 days' WHERE coupon_id = c1 AND code = j->'download'->>'code';
  BEGIN PERFORM public.buky_coupon_download(c1); RAISE EXCEPTION 'superó el máximo mensual';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'monthly_limit_reached' THEN RAISE; END IF; END;
  -- Sin sesión
  PERFORM pg_temp.as_user('');
  BEGIN PERFORM public.buky_coupon_download(c1); RAISE EXCEPTION 'descargó sin sesión'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;

-- La vigencia nunca supera la del propio cupón (hasta el final del día valid_until)
DO $$ DECLARE c uuid; j jsonb; BEGIN
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000099');
  c := public.admin_buky_partner_coupon_save(NULL, '49000000-0000-0000-0000-0000000000a2', 'Vence hoje', NULL, NULL, NULL, 'digital', NULL, NULL, 1, 72,
        NULL, (now() AT TIME ZONE public.buky_tz())::date, NULL, true);
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000001');
  j := public.buky_coupon_download(c);
  IF (j->'download'->>'expires_at')::timestamptz > (((now() AT TIME ZONE public.buky_tz())::date + 1)::timestamp AT TIME ZONE public.buky_tz()) THEN RAISE EXCEPTION 'la copia vence después que el cupón'; END IF;
  -- Cupón ya vencido o futuro no se descarga
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000099');
  c := public.admin_buky_partner_coupon_save(NULL, '49000000-0000-0000-0000-0000000000a2', 'Vencido', NULL, NULL, NULL, 'digital', NULL, NULL, 1, NULL,
        NULL, (now() AT TIME ZONE public.buky_tz())::date - 1, NULL, true);
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000001');
  BEGIN PERFORM public.buky_coupon_download(c); RAISE EXCEPTION 'descargó un cupón vencido';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'coupon_unavailable' THEN RAISE; END IF; END;
END $$;

-- Portal del proveedor: validar por código o por QR, y canjear una sola vez
DO $$ DECLARE c2 uuid := current_setting('t49.c2')::uuid; j jsonb; d jsonb; BEGIN
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000001');
  d := public.buky_coupon_download(c2)->'download';
  -- Otro proveedor (Loja A) no ve el cupón de Loja B
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000003');
  IF public.buky_partner_coupon_lookup(d->>'code')->>'status' <> 'not_found' THEN RAISE EXCEPTION 'un proveedor ajeno vio el cupón'; END IF;
  BEGIN PERFORM public.buky_partner_coupon_redeem((d->>'id')::uuid, 'code'); RAISE EXCEPTION 'un proveedor ajeno canjeó';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'not_member' THEN RAISE; END IF; END;
  -- El dueño (Loja B) valida por código, en minúsculas y con espacios, y por URL del QR
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000004');
  j := public.buky_partner_coupon_lookup('  ' || lower(d->>'code') || ' ');
  IF j->>'status' <> 'valid' OR j->>'athlete_short_name' IS NULL OR (j->>'download_id')::uuid <> (d->>'id')::uuid OR j::text ~ 'a1@t49' THEN RAISE EXCEPTION 'lookup por código: %', j; END IF;
  j := public.buky_partner_coupon_lookup('https://www.3buk.com/patrocinador/validar/' || (d->>'token'));
  IF j->>'status' <> 'valid' THEN RAISE EXCEPTION 'lookup por QR: %', j; END IF;
  IF public.buky_partner_coupon_lookup('3BUK-ZZZZ-ZZZZ')->>'status' <> 'not_found' THEN RAISE EXCEPTION 'código inexistente'; END IF;
  PERFORM public.buky_partner_coupon_redeem((d->>'id')::uuid, 'qr');
  IF public.buky_partner_coupon_lookup(d->>'code')->>'status' <> 'redeemed' THEN RAISE EXCEPTION 'debe figurar canjeado'; END IF;
  BEGIN PERFORM public.buky_partner_coupon_redeem((d->>'id')::uuid, 'code'); RAISE EXCEPTION 'canje doble';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'already_redeemed' THEN RAISE; END IF; END;
  -- Un canjeado sigue ocupando stock y cuenta en el máximo mensual
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000001');
  BEGIN PERFORM public.buky_coupon_download(c2); RAISE EXCEPTION 'volvió a bajar un cupón canjeado con límite 1';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'monthly_limit_reached' THEN RAISE; END IF; END;
  IF (SELECT (e->>'status') FROM jsonb_array_elements(public.buky_my_coupon_downloads()) e WHERE e->'coupon'->>'id' = c2::text) <> 'redeemed' THEN RAISE EXCEPTION 'mis cupones'; END IF;
END $$;

-- Canje vencido
DO $$ DECLARE c1 uuid := current_setting('t49.c1')::uuid; d jsonb; BEGIN
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000099');
  UPDATE public.buky_partner_coupons SET stock = NULL, monthly_limit = 5 WHERE id = c1;
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000003');
  d := public.buky_coupon_download(c1)->'download';
  UPDATE public.buky_coupon_downloads SET downloaded_at = now() - interval '3 hours', expires_at = now() - interval '1 hour' WHERE id = (d->>'id')::uuid;
  IF public.buky_partner_coupon_lookup(d->>'code')->>'status' <> 'expired' THEN RAISE EXCEPTION 'debe figurar vencido'; END IF;
  BEGIN PERFORM public.buky_partner_coupon_redeem((d->>'id')::uuid, 'code'); RAISE EXCEPTION 'canjeó un código vencido';
  EXCEPTION WHEN SQLSTATE 'P0001' THEN IF SQLERRM <> 'expired' THEN RAISE; END IF; END;
END $$;

-- Permisos y RLS
DO $$ BEGIN
  IF has_function_privilege('anon', 'public.buky_coupon_download(uuid)', 'EXECUTE') OR has_function_privilege('anon', 'public.buky_coupon_catalog(text)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.buky_partner_coupon_redeem(uuid,text)', 'EXECUTE') OR has_function_privilege('anon', 'public.admin_buky_partner_coupons()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.buky_coupon_new_code()', 'EXECUTE')
     OR has_table_privilege('authenticated', 'public.buky_coupon_downloads', 'SELECT') OR has_table_privilege('authenticated', 'public.buky_partner_coupons', 'SELECT') THEN
    RAISE EXCEPTION 'permisos demasiado abiertos'; END IF;
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.buky_coupon_downloads'::regclass) OR NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.buky_partner_coupons'::regclass) THEN RAISE EXCEPTION 'RLS'; END IF;
  PERFORM pg_temp.as_user('49000000-0000-0000-0000-000000000001');
  BEGIN PERFORM public.admin_buky_partner_coupons(); RAISE EXCEPTION 'un atleta listó el catálogo admin'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
ROLLBACK;
