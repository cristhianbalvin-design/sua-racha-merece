# Inventário dos buckets de biometria e evidências

Inventário estático do commit 48ebb53. As URLs persistidas no banco e sistemas externos não são visíveis nesta cópia; é preciso inventariar os dados reais e consumidores externos antes da migração. Nenhum bucket foi alterado.

## event-photos

- `supabase/functions/upload-event-photo/index.ts`: upload, `getPublicUrl`, gravação de `event_photos.image_url` e remoção em erro.
- `supabase/migrations/20260731001941_update_match_event_photos.sql`, `20260731015000_add_match_event_photos_filters.sql` e `20260815000000_add_city_filter_rpc.sql`: RPC de comparação retorna `image_url`. `supabase/functions/match-face/index.ts` retorna os resultados enriquecidos.
- `src/components/FaceSearchSection.tsx`: mostra, baixa por `fetch` e passa a URL para campanhas; `src/components/PhotoCampaignModal.tsx` baixa a imagem e cria evidência.
- `src/lib/photographerApi.ts`, `src/pages/photographer/PhotographerDashboard.tsx`, `PhotographerPhotos.tsx` e `src/components/photographer/PhotoCard.tsx`: leitura e exibição para fotógrafo. `src/lib/moderationApi.ts` e `src/pages/admin/AdminPhotoModeration.tsx`: listagem e visualização administrativa.
- `supabase/manual-sql/fase1/07_descargas_biblioteca.sql` e `10_aplicar_paso7_y_paso9.sql`: biblioteca retorna URL; `src/lib/libraryApi.ts` e consumidores da biblioteca usam o valor. `supabase/manual-sql/buky/31_limites_ranking_fotos.sql` e `src/features/buky/lib/fotos.ts`, `src/features/buky/pages/Fotos.tsx`: resultados reconhecidos, apresentação, download e envio a campanha.
- `src/lib/upload/edgeUpload.ts` e telas de fotógrafo recebem o `image_url` do upload. `supabase/manual-sql/fase1/11_endurecimiento_prelanzamiento.sql` e `fase2/README.md` documentam acesso público e suas limitações.

## evidences

- `src/lib/mockApi.ts` (`apiUploadEvidence`) faz upload e `getPublicUrl`; `src/pages/SubmitEvidence.tsx` e `src/lib/participationEvidence.ts` enviam fotos e captura do Instagram. `mockApi.ts` salva e recupera URLs no `participations.photo_url`, inclusive JSON `media` e `igScreenshot`, e produz dados de ganhadores.
- `src/pages/UserParticipations.tsx`, `src/pages/UserProfile.tsx`, `src/components/UserProfileBanner.tsx`, `src/pages/admin/AdminQualification.tsx`, `src/pages/admin/AdminWinners.tsx`, `src/components/WinnerCard.tsx` e `src/components/landing/Winners.tsx` exibem essas mídias. Verificar também telas que consomem participações e URLs históricas em formatos legados.
- `supabase/functions/delete-account/index.ts` remove objetos do bucket por prefixo do usuário. A política de upload está em `supabase/manual-sql/fase1/11_endurecimiento_prelanzamiento.sql`.

## OG, notificações e URLs indiretas

`middleware.ts` produz OG a partir de `campaigns.image_url` e `image_url_mobile`, sem referência literal aos dois buckets. Como URLs são dados livres, verificar no banco se campanhas apontam para eles; crawlers sociais não podem usar URLs privadas expiradas sem uma estratégia pública autorizada. As notificações não têm referência literal aos buckets no código pesquisado; verificar payloads, templates e dados históricos, inclusive URLs em campos livres e serviços externos. Uma busca textual não prova ausência de referências em dados ou destinatários.

## Estimativa e migração

Estimativa preliminar: 2–4 semanas de engenharia e QA, dependente de políticas, dados legados e estratégia OG; não inclui revisão jurídica. Definir autorização por objeto (dono, fotógrafo, admin, foto reconhecida/comprada e exceções públicas), guardar caminhos em vez de URLs, emitir URLs assinadas de curta duração no servidor, renová-las para visualização e downloads e migrar campos JSON legados. Adaptar RPCs, upload, UI, telas de administração, campanhas, downloads, exclusão e testes. Planejar cache, revogação, compartilhamento OG e invalidação de URLs públicas antigas; testar mídia histórica, dispositivos móveis e vazamento por logs/notificações. Tornar privado somente após migração e teste em ambiente isolado.
