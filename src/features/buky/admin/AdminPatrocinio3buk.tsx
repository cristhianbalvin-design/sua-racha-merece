import { useState } from "react";
import { toast } from "sonner";
import { useConfirm } from "@/hooks/useConfirm";
import { patrocinio3buk as t } from "../i18n";
import { sponsorshipError, type ApplicationStatus } from "../lib/sponsorship3buk";
import { btnGhost, btnPrimary, card, Field, inputCls } from "./ui";
import { signedVideo, useApplications, useCandidates, useEditions, useQuestions, useSponsorshipAdminMutations, type Application, type Edition } from "./sponsorship3bukApi";
import ProgramSettingsCard from "./ProgramSettingsCard";

type Draft = Pick<Edition, "name" | "starts_on" | "ends_on" | "status"> & { id?: string };
const empty: Draft = { name: "", starts_on: "", ends_on: "", status: "closed" };

function ApplicationCard({ item, save, setReceived, busy }: { item: Application; save: (id: string, status: ApplicationStatus, note: string) => Promise<void>; setReceived: (id: string, received: boolean) => Promise<void>; busy: boolean }) {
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
    <p className="whitespace-pre-wrap text-sm">Pergunta: {item.question}</p>
    {video ? <video controls className="max-h-96 w-full" src={video} /> : <button type="button" className={btnGhost} disabled={loading} onClick={() => void openVideo()}>Ver vídeo</button>}
    <Field label="Estado"><select className={inputCls} value={value} onChange={(e) => setValue(e.target.value as ApplicationStatus)}>{Object.entries(t.status).map(([key, label]) => <option key={key} value={key}>{label}</option>)}</select></Field>
    <Field label="Nota da administração"><textarea className={inputCls} value={note} onChange={(e) => setNote(e.target.value)} /></Field>
    <button type="button" className={btnPrimary} disabled={busy} onClick={() => void save(item.id, value, note)}>Salvar avaliação</button>
    {item.status === "winner" && <button type="button" className={`${btnGhost} ml-2`} disabled={busy} onClick={() => void setReceived(item.id, !item.received_at)}>{item.received_at ? "Desmarcar entrega" : "Confirmar entrega"}</button>}
  </div>;
}

export default function AdminPatrocinio3buk() {
  const editions = useEditions();
  const questions = useQuestions();
  const [confirm, dialog] = useConfirm();
  const [questionDraft, setQuestionDraft] = useState<{ id?: string; question: string; active: boolean }>({ question: "", active: true });
  const [selected, setSelected] = useState<string | null>(null);
  const [offset, setOffset] = useState(0);
  const [draft, setDraft] = useState<Draft | null>(null);
  const candidates = useCandidates(selected, offset);
  const applications = useApplications(selected);
  const mutations = useSponsorshipAdminMutations();
  const saveEdition = async (e: Draft) => {
    if (!e.name.trim() || !e.starts_on || !e.ends_on || e.ends_on < e.starts_on) { toast.error("Preencha os campos e confira as datas."); return; }
    try { await mutations.save.mutateAsync({ ...e, name: e.name.trim() }); setDraft(null); toast.success("Edição salva."); } catch (err) { toast.error(sponsorshipError(err)); }
  };
  const changeInvite = async (userId: string, invited: boolean) => {
    if (!selected) return;
    try { await mutations.invite.mutateAsync({ editionId: selected, userId, invited }); toast.success(invited ? "Convite enviado." : "Convite removido."); } catch (err) { toast.error(sponsorshipError(err)); }
  };
  const saveApplication = async (id: string, status: ApplicationStatus, note: string) => {
    try { await mutations.setStatus.mutateAsync({ id, status, note }); toast.success("Avaliação salva."); } catch (err) { toast.error(sponsorshipError(err)); }
  };
  const setReceived = async (id: string, received: boolean) => {
    if (!await confirm({ title: received ? "Confirmar entrega" : "Desmarcar entrega", description: "O carrossel mostra apenas entregas confirmadas com autorização do atleta.", confirmLabel: "Confirmar" })) return;
    try { await mutations.setReceived.mutateAsync({ id, received }); toast.success("Entrega atualizada."); } catch (err) { toast.error(sponsorshipError(err)); }
  };
  return <div className="space-y-4">
    <ProgramSettingsCard only="program" />
    {dialog}
    <div className="flex items-center justify-end"><button type="button" className={btnPrimary} onClick={() => setDraft({ ...empty })}>Nova edição</button></div>
    {draft && <div className={`${card} grid gap-3 p-4 md:grid-cols-2`}>
      <Field label="Nome"><input className={inputCls} value={draft.name} onChange={(e) => setDraft({ ...draft, name: e.target.value })} /></Field>
      <Field label="Estado"><select className={inputCls} value={draft.status} onChange={(e) => setDraft({ ...draft, status: e.target.value as Draft["status"] })}><option value="closed">Fechada</option><option value="open">Aberta</option></select></Field>
      <Field label="Início"><input type="date" className={inputCls} value={draft.starts_on} onChange={(e) => setDraft({ ...draft, starts_on: e.target.value })} /></Field>
      <Field label="Fim"><input type="date" className={inputCls} value={draft.ends_on} onChange={(e) => setDraft({ ...draft, ends_on: e.target.value })} /></Field>
      <div className="flex gap-2"><button type="button" className={btnPrimary} disabled={mutations.save.isPending} onClick={() => void saveEdition(draft)}>Salvar</button><button type="button" className={btnGhost} onClick={() => setDraft(null)}>Cancelar</button></div>
    </div>}
    <section className={`${card} space-y-3 p-4`}><h3 className="font-bold">Perguntas do vídeo</h3>
      {questions.isError && <p>Não foi possível carregar as perguntas.</p>}
      {questions.isSuccess && !questions.data.some((q) => q.active) && <p>Sem perguntas ativas, nenhum atleta consegue gravar.</p>}
      <p className="text-sm text-muted-foreground">Ao excluir, as perguntas já sorteadas continuam nas postulações.</p>
      {questions.data?.map((q) => <div key={q.id} className="flex flex-wrap items-center justify-between gap-2 border-t border-border pt-2"><span>{q.question} · {q.active ? "Ativa" : "Inativa"}</span><div className="flex gap-2"><button type="button" className={btnGhost} onClick={() => setQuestionDraft({ id: q.id, question: q.question, active: q.active })}>Editar</button><button type="button" className={btnGhost} disabled={mutations.saveQuestion.isPending} onClick={() => void mutations.saveQuestion.mutateAsync({ id: q.id, question: q.question, active: !q.active }).catch((err) => toast.error(sponsorshipError(err)))}>{q.active ? "Desativar" : "Ativar"}</button><button type="button" className={btnGhost} disabled={mutations.deleteQuestion.isPending} onClick={() => void (async () => { if (!await confirm({ title: "Excluir pergunta", description: "As perguntas já sorteadas continuam nas postulações. Deseja excluir?", confirmLabel: "Excluir", destructive: true })) return; try { await mutations.deleteQuestion.mutateAsync(q.id); if (questionDraft.id === q.id) setQuestionDraft({ question: "", active: true }); } catch (err) { toast.error(sponsorshipError(err)); } })()}>Excluir</button></div></div>)}
      <Field label={questionDraft.id ? "Editar pergunta" : "Nova pergunta"}><textarea className={inputCls} maxLength={500} value={questionDraft.question} onChange={(e) => setQuestionDraft({ ...questionDraft, question: e.target.value })} /></Field>
      <button type="button" className={btnPrimary} disabled={mutations.saveQuestion.isPending} onClick={() => void (async () => { const question = questionDraft.question.trim(); if (Array.from(question).length < 5 || Array.from(question).length > 500) { toast.error(sponsorshipError("invalid_question")); return; } try { await mutations.saveQuestion.mutateAsync({ ...questionDraft, question }); setQuestionDraft({ question: "", active: true }); toast.success("Pergunta salva."); } catch (err) { toast.error(sponsorshipError(err)); } })()}>{questionDraft.id ? "Salvar pergunta" : "Adicionar pergunta"}</button>{questionDraft.id && <button type="button" className={btnGhost} onClick={() => setQuestionDraft({ question: "", active: true })}>Cancelar edição</button>}
    </section>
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
      {applications.data?.map((a) => <ApplicationCard key={a.id} item={a} save={saveApplication} setReceived={setReceived} busy={mutations.setStatus.isPending || mutations.setReceived.isPending} />)}
    </>}
  </div>;
}
