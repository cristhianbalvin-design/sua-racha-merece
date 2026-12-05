-- Datos de PRUEBA de campañas: preguntas del Patrocínio 3buk y premios [TESTE]. Re-ejecutable (no duplica).
-- Premios: Brasil (puestos 1–3) en todas las campañas aún no publicadas y de Niterói; el resto de ciudades queda sin
-- premios locales a propósito (ranking local sin premio). Se borran con: DELETE ... WHERE title LIKE '[TESTE]%'.
BEGIN;
INSERT INTO public.buky_sponsorship_questions (question, active)
SELECT v.q, true FROM (VALUES
 ('[TESTE] Conte em 60 segundos por que você corre e o que o Buky mudou na sua rotina.'),
 ('[TESTE] Qual foi seu maior desafio nos treinos e como você o superou?'),
 ('[TESTE] Como você incentivaria um amigo a começar a treinar com o Buky?'),
 ('[TESTE] O que o esporte representa na sua vida e qual é sua próxima meta?'),
 ('[TESTE] Por que a sua marca de esporte favorita deveria patrocinar você?'),
 ('[TESTE] Descreva seu treino ideal e o lugar onde você mais gosta de treinar.')) v(q)
WHERE NOT EXISTS (SELECT 1 FROM public.buky_sponsorship_questions s WHERE s.question = v.q);

INSERT INTO public.buky_campaign_prizes (campaign_id, scope, city_code, rank, title, description, kind)
SELECT c.id, 'brasil', NULL, r.rank,
  CASE WHEN c.plan = 'premium' THEN (ARRAY['[TESTE] Kit Premium Brasil: tênis de corrida', '[TESTE] Relógio esportivo GPS', '[TESTE] Mochila de hidratação'])[r.rank]
       ELSE (ARRAY['[TESTE] Kit Brasil: camiseta e boné 3buk', '[TESTE] Squeeze 3buk', '[TESTE] Cupom de R$ 50 em loja parceira'])[r.rank] END,
  'Prêmio de teste do ranking nacional.', CASE WHEN r.rank = 3 THEN 'virtual' ELSE 'physical' END
FROM public.buky_campaigns c CROSS JOIN (VALUES (1), (2), (3)) r(rank)
WHERE c.published_at IS NULL AND c.status <> 'closed'
ON CONFLICT DO NOTHING;

INSERT INTO public.buky_campaign_prizes (campaign_id, scope, city_code, rank, title, description, kind)
SELECT c.id, 'city', 3303302, r.rank,
  CASE WHEN c.plan = 'premium' THEN (ARRAY['[TESTE] Niterói Premium: kit de corrida', '[TESTE] Niterói Premium: garrafa térmica', '[TESTE] Niterói Premium: vale-lanche'])[r.rank]
       ELSE (ARRAY['[TESTE] Niterói: camiseta 3buk', '[TESTE] Niterói: viseira 3buk', '[TESTE] Niterói: cupom de açaí'])[r.rank] END,
  'Prêmio de teste do ranking de Niterói.', CASE WHEN r.rank = 3 THEN 'virtual' ELSE 'physical' END
FROM public.buky_campaigns c CROSS JOIN (VALUES (1), (2), (3)) r(rank)
WHERE c.published_at IS NULL AND c.status <> 'closed'
ON CONFLICT DO NOTHING;
COMMIT;
