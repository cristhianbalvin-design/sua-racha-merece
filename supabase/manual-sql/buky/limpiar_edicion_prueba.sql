-- Borra la edición [TESTE] del Patrocínio 3buk; invitaciones, asignaciones y participaciones caen en cascada.
DELETE FROM public.buky_sponsorship_editions WHERE name LIKE '[TESTE]%';
