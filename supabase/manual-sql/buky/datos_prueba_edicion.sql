-- Datos de prueba [TESTE]: una edición abierta del Patrocínio 3buk y la invitación de una cuenta de prueba.
-- Idempotente. Para limpiar: DELETE FROM public.buky_sponsorship_editions WHERE name LIKE '[TESTE]%'; (borra invitaciones, grabaciones y asignaciones en cascada)
BEGIN;
INSERT INTO public.buky_sponsorship_editions (name, starts_on, ends_on, status)
SELECT '[TESTE] Patrocínio 3buk', DATE '2026-12-07', DATE '2026-12-31', 'open'
WHERE NOT EXISTS (SELECT 1 FROM public.buky_sponsorship_editions WHERE name = '[TESTE] Patrocínio 3buk');

INSERT INTO public.buky_sponsorship_invites (edition_id, user_id)
SELECT e.id, u.id
FROM public.buky_sponsorship_editions e, public.users u
WHERE e.name = '[TESTE] Patrocínio 3buk' AND lower(u.email) = 'correo4@gmail.com'
ON CONFLICT DO NOTHING;
COMMIT;
