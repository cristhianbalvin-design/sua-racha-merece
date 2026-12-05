import { useRef, useState } from "react";
import { useNavigate } from "react-router-dom";
import { useAuth } from "@/contexts/AuthContext";
import { supabase } from "@/lib/supabase";
import { pt, patrocinio3buk as t } from "../i18n";
import { readVideoDuration, sponsorshipError, useSponsorshipApply, useSponsorshipStatus, validateAnswer, validateVideo, videoTypes } from "../lib/sponsorship3buk";

export default function Patrocinio3buk() {
  const navigate = useNavigate();
  const { user } = useAuth();
  const status = useSponsorshipStatus();
  const apply = useSponsorshipApply();
  const [file, setFile] = useState<File | null>(null);
  const [seconds, setSeconds] = useState(0);
  const [answer, setAnswer] = useState("");
  const [uploaded, setUploaded] = useState<{ path: string; editionId: string; userId: string; seconds: number } | null>(null);
  const [phase, setPhase] = useState<"idle" | "validating" | "uploading" | "applying">("idle");
  const [error, setError] = useState("");
  const selection = useRef(0);
  const data = status.data;
  const choose = async (next: File | null) => {
    const current = ++selection.current;
    setFile(null); setSeconds(0); setUploaded(null); setError("");
    if (!next || !data) { setPhase("idle"); return; }
    setPhase("validating");
    try {
      const duration = await readVideoDuration(next);
      if (current !== selection.current) return;
      const problem = validateVideo(next, duration, data.video_max_mb, data.video_max_seconds);
      if (problem) throw new Error(problem);
      setFile(next); setSeconds(Math.ceil(duration));
    } catch (e) { if (current === selection.current) setError(sponsorshipError(e)); }
    finally { if (current === selection.current) setPhase("idle"); }
  };
  const submit = async () => {
    if (!data?.edition || !user || !file || !validateAnswer(answer) || phase !== "idle") return;
    setError("");
    try {
      let saved = uploaded?.editionId === data.edition.id && uploaded.userId === user.id ? uploaded : null;
      if (!saved) {
        setPhase("uploading");
        const path = `${user.id}/${data.edition.id}-${Date.now()}.${videoTypes[file.type]}`;
        const { error: uploadError } = await supabase.storage.from("buky-sponsor-videos").upload(path, file, { contentType: file.type, upsert: false });
        if (uploadError) throw uploadError;
        saved = { path, editionId: data.edition.id, userId: user.id, seconds };
        setUploaded(saved);
      }
      setPhase("applying");
      await apply.mutateAsync({ editionId: saved.editionId, path: saved.path, seconds: saved.seconds, answer: answer.trim() });
    } catch (e) { setError(sponsorshipError(e)); }
    finally { setPhase("idle"); }
  };
  const busy = phase !== "idle";
  return <div className="px-6 pt-[calc(env(safe-area-inset-top,0px)+30px)] pb-8">
    <button type="button" onClick={() => navigate("/app/patrocinio")} className="text-sm text-[var(--buky-muted)]">← {pt.comum.voltar}</button>
    <h1 className="font-buky mt-5 text-3xl">{t.titulo}</h1>
    {status.isLoading && <p className="mt-4">{pt.comum.carregando}</p>}
    {status.isError && <div className="mt-4"><p>{pt.comum.erro}</p><button type="button" onClick={() => status.refetch()}>{pt.comum.tentarDeNovo}</button></div>}
    {data && <div className="mt-5 rounded-[22px] border border-[var(--buky-line)] bg-[#111] p-4">
      {data.edition && <><h2 className="font-buky text-xl">{data.edition.name}</h2><p className="mt-1 text-sm text-[var(--buky-muted)]">{t.dias(Math.max(0, data.edition.days_left))}</p></>}
      {data.state === "applied" && <p className="mt-4">{t.applied} · {data.application ? t.status[data.application.status] : ""}</p>}
      {data.state !== "invited" && data.state !== "applied" && <p className="mt-4">{data.state === "locked_history" ? t.locked_history(Math.max(0, data.min_history - data.history_total)) : t[data.state]}</p>}
      {data.state === "invited" && data.edition && <div className="mt-4 space-y-4">
        <p>{data.edition.question}</p>
        <label className="block text-sm">{t.video}<input className="mt-2 block w-full text-sm" type="file" accept="video/mp4,video/quicktime,video/webm" disabled={busy} onChange={(e) => void choose(e.target.files?.[0] ?? null)} /></label>
        <p className="text-xs text-[var(--buky-muted)]">{t.limites(data.video_max_mb, data.video_max_seconds)}</p>
        {uploaded && <p className="text-sm">{t.videoSalvo}</p>}
        <label className="block text-sm">{t.resposta}<textarea className="mt-2 w-full rounded-xl border border-[var(--buky-line)] bg-[#161616] p-3" rows={5} maxLength={2000} value={answer} disabled={busy} onChange={(e) => setAnswer(e.target.value)} /></label>
        <p className="text-xs text-[var(--buky-muted)]">{Array.from(answer.trim()).length} / 2.000 · {t.minimoResposta}</p>
        <p className="text-sm text-[var(--buky-muted)]">{t.semGasto}</p>
        {error && <p role="alert" className="text-sm text-red-400">{error}</p>}
        {(phase === "uploading" || phase === "applying") && <div><p className="text-sm">{phase === "uploading" ? t.enviandoVideo : t.enviandoResposta}</p><progress className="mt-2 w-full" aria-label={phase === "uploading" ? t.enviandoVideo : t.enviandoResposta} /></div>}
        <button type="button" className="buky-btn disabled:opacity-50" disabled={busy || !file || !validateAnswer(answer) || !user} onClick={() => void submit()}>{t.enviar}</button>
      </div>}
    </div>}
  </div>;
}
