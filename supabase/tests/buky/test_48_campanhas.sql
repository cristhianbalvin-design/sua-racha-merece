-- Pruebas parciales del paso 48. Ejecutar después de 48_campanhas.sql.
BEGIN;
DO $$
DECLARE n integer; half_days integer; seventy_days integer;
BEGIN
 FOREACH n IN ARRAY ARRAY[12, 13, 14, 15] LOOP
  half_days := ceil(n::numeric * 0.5)::integer;
  seventy_days := ceil(n::numeric * 0.7)::integer;
  IF public.buky_campaign_multiplier(half_days - 1, n) <> 1 OR
     public.buky_campaign_multiplier(half_days, n) <> 1.1 OR
     public.buky_campaign_multiplier(seventy_days - 1, n) <> 1.1 OR
     public.buky_campaign_multiplier(seventy_days, n) <> 1.3 OR
     public.buky_campaign_multiplier(n - 1, n) <> 1.3 OR
     public.buky_campaign_multiplier(n, n) <> 1.5 THEN
   RAISE EXCEPTION 'umbrales incorrectos para % días', n;
  END IF;
 END LOOP;
 IF 88::numeric * public.buky_campaign_multiplier(7, 14) <> 96.8::numeric THEN
  RAISE EXCEPTION 'puntaje decimal incorrecto';
 END IF;
 BEGIN
  PERFORM public.buky_campaign_multiplier(1, 0);
  RAISE EXCEPTION 'debió rechazar cero días';
 EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
END;
$$;
ROLLBACK;
