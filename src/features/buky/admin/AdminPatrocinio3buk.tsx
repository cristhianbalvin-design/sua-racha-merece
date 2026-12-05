import { useState } from "react";
import { toast } from "sonner";
import { patrocinio3buk as t } from "../i18n";
import { sponsorshipError, type ApplicationStatus } from "../lib/sponsorship3buk";
import { btnGhost, btnPrimary, card, Field, inputCls } from "./ui";
import { signedVideo, useApplications, useCandidates, useEditions, useSponsorshipAdminMutations, type Application, type Edition } from "./sponsorship3bukApi";

type Draft = Pick<Edition, "name" | "starts_on" | "ends_on" | "question" | "status"> & { id?: string };
const empty: Draft = { name: "", starts_on: "", ends_on: "", question: "", status: "closed" };

function ApplicationCard({ item, save, busy }: { item: Application; save: (id: string, status: ApplicationStatus, note: string) => Promise<void>; busy: boolean }) {
  const [note, setNote] = useState(item.admin_note ?? "");
  const [value, setValue] = useState<ApplicationStatus>(item.status);
  const [video, setVideo] = useState("");
  const [loading, setLoading] = useState(false);
  const openVideo = async () => {
    setLoading(true);
    try { setVideo(await signedVideo(item.video_path)); } catch (e) { toast.error(sponsorshipError(e)); } finally { setLoading(false); }
  };
  return <div className={`${card} space-y-3 p-4`}>
    <p className="font-bold">{item.name} {item.nickname && `· ${item.nickname}`}</p>
    <p className="text-sm text-muted-foreground">{[item.email, item.phone, `${item.history_total} Bukys`, `${item.video_seconds} s`, new Date(item.created_at).toLocaleString("pt-BR")].filter(Boolean).join(" · ")}</p>
    <p className="whitespace-pre-wrap text-sm">{item.answer}</p>
    {video ? <video controls className="max-h-96 w-full" src={video} /> : <button type="button" className={btnGhost} disabled={loading} onClick={() => void openVideo()}>Ver vídeo</button>}
    <Field label="Estado"><select className={inputCls} value={value} onChange={(e) => setValue(e.target.value as ApplicationStatus)}>{Object.entries(t.status).map(([key, label]) => <option key={key} value={key}>{label}</option>)}</select></Field>
    <Field label="Nota da administração"><textarea className={inputCls} value={note} onChange={(e) => setNote(e.target.value)} /></Field>
    <button type="button" className={btnPrimary} disabled={busy} onClick={() => void save(item.id, value, note)}>Salvar avaliação</button>
  </div>;
}

export default function AdminPatrocinio3buk() {
  const editions = useEditions();
  const [selected, setSelected] = useState<string | null>(null);
  const [offset, setOffset] = useState(0);
  const [draft, setDraft] = useState<Draft | null>(null);
  const candidates = useCandidates(selected, offset);
  const applications = useApplications(selected);
  const mutations = useSponsorshipAdminMutations();
  const saveEdition = async (e: Draft) => {
    if (!e.name.trim() || !e.question.trim() || !e.starts_on || !e.ends_on || e.ends_on < e.starts_on) { toast.error("Preencha os campos e confira as datas."); return; }
    try { await mutations.save.mutateAsync({ ...e, name: e.name.trim(), question: e.question.trim() }); setDraft(null); toast.success("Edição salva."); } catch (err) { toast.error(sponsorshipError(err)); }
  };
  const changeInvite = async (userId: string, invited: boolean) => {
    if (!selected) return;
    try { await mutations.invite.mutateAsync({ editionId: selected, userId, invited }); toast.success(invited ? "Convite enviado." : "Convite removido."); } catch (err) { toast.error(sponsorshipError(err)); }
  };
  const saveApplication = async (id: string, status: ApplicationStatus, note: string) => {
    try { await mutations.setStatus.mutateAsync({ id, status, note }); toast.success("Avaliação salva."); } catch (err) { toast.error(sponsorshipError(err)); }
  };
  return <div className="space-y-4">
    <div className="flex items-center justify-between"><h2 className="text-xl font-bold">Patrocínio 3buk</h2><button type="button" className={btnPrimary} onClick={() => setDraft({ ...empty })}>Nova edição</button></div>
    {draft && <div className={`${card} grid gap-3 p-4 md:grid-cols-2`}>
      <Field label="Nome"><input className={inputCls} value={draft.name} onChange={(e) => setDraft({ ...draft, name: e.target.value })} /></Field>
      <Field label="Estado"><select className={inputCls} value={draft.status} onChange={(e) => setDraft({ ...draft, status: e.target.value as Draft["status"] })}><option value="closed">Fechada</option><option value="open">Aberta</option></select></Field>
      <Field label="Início"><input type="date" className={inputCls} value={draft.starts_on} onChange={(e) => setDraft({ ...draft, starts_on: e.target.value })} /></Field>
      <Field label="Fim"><input type="date" className={inputCls} value={draft.ends_on} onChange={(e) => setDraft({ ...draft, ends_on: e.target.value })} /></Field>
      <div className="md:col-span-2"><Field label="Pergunta"><textarea className={inputCls} value={draft.question} onChange={(e) => setDraft({ ...draft, question: e.target.value })} /></Field></div>
      <div className="flex gap-2"><button type="button" className={btnPrimary} disabled={mutations.save.isPending} onClick={() => void saveEdition(draft)}>Salvar</button><button type="button" className={btnGhost} onClick={() => setDraft(null)}>Cancelar</button></div>
    </div>}
    {editions.isLoading && <p>Carregando…</p>}{editions.isError && <p>Não foi possível carregar as edições. <button type="button" onClick={() => editions.refetch()}>Tentar novamente</button></p>}
    {editions.data?.map((e) => <div key={e.id} className={`${card} flex flex-wrap items-center justify-between gap-3 p-4`}>
      <div><p className="font-bold">{e.name} · {e.status === "open" ? "Aberta" : "Fechada"}</p><p className="text-sm text-muted-foreground">{e.starts_on} — {e.ends_on} · {e.invites} convites · {e.applications} participações</p></div>
      <div className="flex flex-wrap gap-2"><button type="button" className={btnGhost} onClick={() => { setSelected(e.id); setOffset(0); }}>Selecionar</button><button type="button" className={btnGhost} onClick={() => setDraft(e)}>Editar</button><button type="button" className={btnGhost} disabled={mutations.save.isPending} onClick={() => void saveEdition({ ...e, status: e.status === "open" ? "closed" : "open" })}>{e.status === "open" ? "Fechar" : "Abrir"}</button></div>
    </div>)}
    {selected && <>
      <h3 className="text-lg font-bold">Candidatos · {editions.data?.find((e) => e.id === selected)?.name}</h3>
      {candidates.isLoading && <p>Carregando…</p>}{candidates.isError && <p>Não foi possível carregar os candidatos. <button type="button" onClick={() => candidates.refetch()}>Tentar novamente</button></p>}
      {candidates.data?.length === 0 && <p>Nenhum candidato nesta página.</p>}
      {candidates.data?.map((c) => <div key={c.user_id} className={`${card} flex flex-wrap items-center justify-between gap-3 p-4`}><div><p className="font-bold">#{c.pos} · {c.name} {c.nickname && `· ${c.nickname}`}</p><p className="text-sm text-muted-foreground">{[c.email, c.phone, c.city_code, `${c.history_total} Bukys`, c.applied ? "Participação enviada" : null].filter(Boolean).join(" · ")}</p></div><button type="button" className={btnGhost} disabled={mutations.invite.isPending || (c.invited && c.applied)} onClick={() => void changeInvite(c.user_id, !c.invited)}>{c.invited ? "Remover convite" : "Convidar"}</button></div>)}
      <div className="flex gap-2"><button type="button" className={btnGhost} disabled={offset === 0} onClick={() => setOffset(Math.max(0, offset - 50))}>Anterior</button><button type="button" className={btnGhost} disabled={!candidates.data || candidates.data.length < 50} onClick={() => setOffset(offset + 50)}>Próxima</button></div>
      <h3 className="text-lg font-bold">Participações</h3>
      {applications.isLoading && <p>Carregando…</p>}{applications.isError && <p>Não foi possível carregar as participações. <button type="button" onClick={() => applications.refetch()}>Tentar novamente</button></p>}
      {applications.data?.length === 0 && <p>Nenhuma participação enviada.</p>}
      {applications.data?.map((a) => <ApplicationCard key={a.id} item={a} save={saveApplication} busy={mutations.setStatus.isPending} />)}
    </>}
  </div>;
}
