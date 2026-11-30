# Biometria — revisão de lançamento

Rascunho técnico para revisão jurídica e das declarações das lojas. Não constitui avaliação de conformidade. Base 48ebb53; alterações ainda não aplicadas.

## Fluxo

Hoje o fotógrafo envia fotos de eventos: `upload-event-photo` usa o serviço Railway para gerar embeddings, grava o vetor em `event_photos` e publica URL do bucket. A busca autentica o usuário, envia selfie ao FastAPI no Railway (`/compare`, InsightFace), recebe vetor em memória e consulta `match_event_photos`. A selfie e seu vetor não são gravados pelo código da função; matches, similaridade e data são gravados em `photo_face_matches`. A política de leitura pública e URLs públicas deixam fotos acessíveis; a coluna embedding já estava protegida em produção (verificado em 30/11/2026: anon e authenticated só tinham SELECT por coluna, sem embedding; o SQL 47 mantém essa proteção). Confirmar retenção e logs do operador separadamente: o repositório não comprova o comportamento operacional do Railway.

A proposta registra consentimento versionado antes da escolha da selfie e exige consentimento vigente na Edge Function. Um controle configurável limita buscas e mantém registro por até 30 dias, com limpeza oportunista ao buscar. O resultado é gravado mediante nova verificação de consentimento; o usuário pode revogar e apagar o histórico, e o administrador pode remover embedding e matches de uma foto. O embedding da selfie continua sem persistência. A revogação direta de linha, solicitações simultâneas já em andamento e remoção de foto exigem testes de concorrência antes do lançamento. A exclusão da conta depende de `users` ser excluído após `auth.users`; verificar a cadeia real de FK em banco isolado. SQL 31 define FK de matches em cascata; SQL 47 define as novas FKs em cascata e não altera os triggers imutáveis nem a RPC 46.

## Pendências

- RIPD e análise de base legal, transparência e direitos das pessoas fotografadas, inclusive outras pessoas no quadro; verificar artigo 11 da LGPD com assessoria.
- Nomear encarregado e confirmar contato; o endereço exibido é placeholder.
- Contrato com Railway como operador, suboperadores, região, transferência internacional, segurança, logs e retenção; validar que selfie/vetor não são armazenados pelo serviço.
- Definir prazo e rotina de retenção de `photo_face_matches`, resposta a titulares e política de remoção. O limite de buscas não é uma política completa de retenção de resultados.
- Verificação de idade e mecanismo de autorização do responsável; texto sozinho não verifica idade.
- Migrar `event-photos` e `evidences` para privados (ver inventário), avaliar URLs antigas, rastreadores e permissões. Revisar consentimento, sincronização e corridas de revogação/remoção, e evitar que solicitações em trânsito voltem a expor resultados.
- Validar a cadeia de exclusão da conta, triggers de imutabilidade, CHECK de status, privilégios herdados e todas as versões de RPC em banco isolado.

## Respostas candidatas para lojas

Conferir questionários e definições atuais, SDKs, finalidades e práticas dos operadores com jurídico antes de enviar; são candidatas, não submissões prontas.

- Apple Privacy Label: considerar **Photos or Videos** para imagens enviadas, **Other User Content** quando aplicável e **Other Data** para dados biométricos/resultados se não houver categoria específica aplicável. Considerar vinculados à identidade/conta e finalidades de funcionalidade do app, com coleta e processamento por terceiro. A selfie não persistida ainda pode ser coletada/transmitida; conferir tratamento de dados processados apenas em memória segundo regras vigentes. Não afirmar ausência de rastreamento sem auditar SDKs.
- Google Data Safety: considerar **Photos and videos**, dados biométricos na categoria disponível no formulário vigente, e dados pessoais associados à conta. Avaliar coleta, compartilhamento com Railway como prestador, transmissão criptografada, exclusão solicitável e obrigatoriedade/opcionalidade por funcionalidade. Não marcar exclusão completa ou armazenamento efêmero sem validar todos os sistemas, logs e retenções. Declarar também outras categorias e SDKs fora deste fluxo.

## Checklist de validação

1. Em banco isolado, conferir FKs `users → auth.users` e cascatas de consentimentos, log e matches; criar conta com registros, excluir pela função e verificar que não sobram dados. Verificar contas bloqueadas, pedidos, sorteios e os três triggers imutáveis.
2. Confirmar `has_column_privilege` para anon/authenticated e todos os papéis herdados, SELECT explícito e ausência de vazamento via views/RPCs. Verificar lista de colunas após futuras migrações.
3. Exercitar RLS e permissões de funções como anon, outro usuário, dono, admin e service role; simular concorrência de limites, revogação direta e por RPC durante Railway, remoção de foto simultânea e exclusão da conta.
4. Validar o CHECK de `status` e o comportamento de republicação; testar consentimento, cancelamento, câmera/galeria em iOS/Android, falhas do Railway e 403/429. Inspecionar logs do operador e política de armazenamento.
5. Revisar e executar rollback em cópia descartável; não aplicar a produção nem publicar enquanto essas verificações estiverem pendentes.

## Estado em produção (30/11/2026)

- SQL 47 aplicado em produção (workflow de deploy, input `sql_biometria`) e verificado: 725 fotos mantêm o embedding, tabelas novas vazias, limites de 10 buscas por hora e 30 por dia, `match_event_photos` executável apenas por `postgres` e `service_role`.
- Ordem de implantação restante: web nova (Vercel) → Edge Function `match-face` → builds móveis novas. Não implantar `match-face` antes da web nova: sem o diálogo de consentimento a busca receberia 403 `consent_required`.
