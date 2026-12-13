import { useEffect, useRef, useState } from "react";
import { useNavigate } from "react-router-dom";
import { useAuth } from "@/contexts/AuthContext";
import { supabase } from "@/lib/supabase";
import { pt, patrocinio3buk as t } from "../i18n";
import { sponsorshipError, useSponsorshipApply, useSponsorshipRecordAttempt, useSponsorshipStart, useSponsorshipStatus } from "../lib/sponsorship3buk";
import { chooseRecordingMime, formatRecordingTime, validateRecordingDuration } from "../lib/sponsorship3bukLogic";

type Take = { id: number; blob: Blob; url: string; seconds: number };
export default function Patrocinio3buk() {
  const navigate = useNavigate();
  const { user } = useAuth();
  const status = useSponsorshipStatus();
  const start = useSponsorshipStart();
  const attempt = useSponsorshipRecordAttempt();
  const apply = useSponsorshipApply();
  const [question, setQuestion] = useState<string | null>(null);
  const [left, setLeft] = useState(0);
  const [facing, setFacing] = useState<"user" | "environment">("user");
  const [takes, setTakes] = useState<Take[]>([]);
  const [selected, setSelected] = useState<number | null>(null);
  const [uploaded, setUploaded] = useState<{ path: string; editionId: string; userId: string; takeId: number; seconds: number } | null>(null);
  const [phase, setPhase] = useState<"idle" | "opening" | "recording" | "uploading" | "applying">("idle");
  const [remaining, setRemaining] = useState(0);
  const [error, setError] = useState("");
  const [consent, setConsent] = useState(false);
  const stream = useRef<MediaStream | null>(null);
  const recorder = useRef<MediaRecorder | null>(null);
  const preview = useRef<HTMLVideoElement | null>(null);
  const timer = useRef<ReturnType<typeof setInterval> | null>(null);
  const deadline = useRef<ReturnType<typeof setTimeout> | null>(null);
  const urls = useRef<string[]>([]);
  const mounted = useRef(true);
  const data = status.data;
  const max = Math.min(data?.video_max_seconds ?? 60, 60);
  const stopTracks = () => { stream.current?.getTracks().forEach((track) => track.stop()); stream.current = null; };
  useEffect(() => { const objectUrls = urls.current; mounted.current = true; return () => { mounted.current = false; if (timer.current) clearInterval(timer.current); if (deadline.current) clearTimeout(deadline.current); if (recorder.current?.state === "recording") recorder.current.stop(); stopTracks(); objectUrls.forEach(URL.revokeObjectURL); }; }, []);
  useEffect(() => { if (phase === "recording" && preview.current) preview.current.srcObject = stream.current; }, [phase]);
  const open = async () => {
    if (!data?.edition) return;
    setError(""); setPhase("opening");
    try { const result = await start.mutateAsync(data.edition.id); setQuestion(result.question); setLeft(result.attempts_left); }
    catch (e) { setError(sponsorshipError(e)); }
    finally { setPhase("idle"); }
  };
  const record = async () => {
    if (!data?.edition || left <= 0 || phase !== "idle") return;
    setError("");
    if (typeof MediaRecorder === "undefined" || !navigator.mediaDevices?.getUserMedia) { setError("Este navegador não oferece gravação de vídeo pela câmera."); return; }
    const mime = chooseRecordingMime((type) => MediaRecorder.isTypeSupported(type));
    if (!mime) { setError("Este navegador não oferece um formato de gravação compatível."); return; }
    setPhase("opening");
    try {
      const media = await navigator.mediaDevices.getUserMedia({ video: { facingMode: facing, width: { ideal: 1280 }, height: { ideal: 720 } }, audio: true });
      if (!mounted.current) { media.getTracks().forEach((track) => track.stop()); return; }
      stream.current = media;
      const rec = new MediaRecorder(media, { mimeType: mime, videoBitsPerSecond: 1500000, audioBitsPerSecond: 96000 });
      const chunks: Blob[] = [];
      let failed = false;
      rec.ondataavailable = (event) => { if (event.data.size) chunks.push(event.data); };
      rec.onerror = () => { failed = true; if (mounted.current) setError("Não foi possível concluir a gravação. Tente novamente."); };
      let began = 0;
      rec.onstop = () => {
        if (timer.current) clearInterval(timer.current);
        if (deadline.current) clearTimeout(deadline.current);
        stopTracks(); recorder.current = null;
        if (!mounted.current) return;
        const elapsed = Math.min(max, (Date.now() - began) / 1000);
        const seconds = Math.ceil(elapsed);
        const blob = new Blob(chunks, { type: rec.mimeType || mime });
        const problem = validateRecordingDuration(elapsed, max);
        if (!failed) {
          if (problem || !blob.size) setError(sponsorshipError(problem ?? "invalid_video"));
          else { const url = URL.createObjectURL(blob); urls.current.push(url); setTakes((old) => [...old, { id: Date.now(), blob, url, seconds }]); }
        }
        setPhase("idle");
      };
      const result = await attempt.mutateAsync(data.edition.id);
      if (!mounted.current) { stopTracks(); return; }
      setLeft(result.attempts_left);
      recorder.current = rec; began = Date.now(); rec.start(); setRemaining(max); setPhase("recording");
      timer.current = setInterval(() => setRemaining(Math.max(0, max - (Date.now() - began) / 1000)), 200);
      deadline.current = setTimeout(() => { if (rec.state === "recording") rec.stop(); }, max * 1000);
    } catch (e) {
      stopTracks();
      const name = (e as { name?: string })?.name;
      setError(name === "NotAllowedError" || name === "SecurityError" ? "Permita o acesso à câmera e ao microfone para gravar." : sponsorshipError(e)); setPhase("idle");
    }
  };
  const submit = async () => {
    const take = takes.find((item) => item.id === selected);
    if (!data?.edition || !user || !take || phase !== "idle") return;
    setError("");
    try {
      let saved = uploaded?.takeId === take.id && uploaded.editionId === data.edition.id && uploaded.userId === user.id ? uploaded : null;
      if (!saved) {
        setPhase("uploading");
        const contentType = take.blob.type.startsWith("video/mp4") ? "video/mp4" : "video/webm";
        const path = `${user.id}/${data.edition.id}-${Date.now()}.${contentType === "video/mp4" ? "mp4" : "webm"}`;
        const { error: uploadError } = await supabase.storage.from("buky-sponsor-videos").upload(path, take.blob, { contentType, upsert: false });
        if (uploadError) throw uploadError;
        saved = { path, editionId: data.edition.id, userId: user.id, takeId: take.id, seconds: take.seconds }; setUploaded(saved);
      }
      setPhase("applying"); await apply.mutateAsync({ editionId: saved.editionId, path: saved.path, seconds: saved.seconds, consent });
    } catch (e) { setError(sponsorshipError(e)); } finally { setPhase("idle"); }
  };
  const changeConsent = async (value: boolean) => {
    if (!data?.application) return;
    const { error: updateError } = await supabase.rpc("buky_sponsorship_set_carousel_consent", { p_application_id: data.application.id, p_consent: value });
    if (updateError) { setError("Não foi possível atualizar a autorização. Tente novamente."); return; }
    await status.refetch();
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
      {data.state === "applied" && data.application && <label className="mt-4 flex items-start gap-2 text-sm"><input type="checkbox" checked={data.application.carousel_consent} onChange={(e) => void changeConsent(e.target.checked)} /><span>Autorizo a exibição do meu apelido, cidade e foto de perfil em “Já ganharam” se eu receber o Patrocínio. O vídeo nunca é publicado.</span></label>}
      {data.state === "applied" && error && <p role="alert" className="mt-2 text-sm text-red-400">{error}</p>}
      {data.state !== "invited" && data.state !== "applied" && <p className="mt-4">{data.state === "locked_history" ? t.locked_history(Math.max(0, data.min_history - data.history_total)) : t[data.state]}</p>}
      {data.state === "invited" && data.edition && <div className="mt-4 space-y-4">
        <p className="text-sm">O vídeo é visto somente pela equipe 3buk. Duração máxima: {data.video_max_seconds} segundos. Grave agora com a câmera do app; não é possível enviar vídeos da galeria.</p>
        {!question ? <button type="button" className="buky-btn" disabled={busy} onClick={() => void open()}>Gravar meu vídeo</button> : <>
          <p className="font-bold">{question}</p><p>Você tem {left} gravações restantes.</p>
          {phase === "recording" ? <><video ref={preview} autoPlay muted playsInline className="w-full rounded-xl" /><p>Tempo restante: {formatRecordingTime(remaining)}</p><button type="button" className="buky-btn" onClick={() => recorder.current?.stop()}>Parar</button></> : <div className="flex flex-wrap gap-2"><button type="button" className="buky-btn" disabled={busy || left <= 0} onClick={() => void record()}>{takes.length ? "Gravar outra vez" : "Gravar"}</button><button type="button" disabled={busy} onClick={() => setFacing(facing === "user" ? "environment" : "user")}>Alternar câmera ({facing === "user" ? "frontal" : "traseira"})</button></div>}
          {takes.map((take, index) => <div key={take.id} className="space-y-2"><p>Gravação {index + 1}</p><video src={take.url} controls playsInline className="w-full rounded-xl" /><button type="button" disabled={busy} onClick={() => setSelected(take.id)}>{selected === take.id ? "Vídeo escolhido" : "Escolher este vídeo"}</button></div>)}
          {uploaded && <p className="text-sm">{t.videoSalvo}</p>}
          {(phase === "uploading" || phase === "applying") && <div><p>{phase === "uploading" ? t.enviandoVideo : t.enviandoResposta}</p><progress className="w-full" aria-label="Enviando participação" /></div>}
          <label className="flex items-start gap-2 text-sm"><input type="checkbox" checked={consent} onChange={(e) => setConsent(e.target.checked)} /> <span>Autorizo, opcionalmente, a exibição do meu apelido, cidade e foto de perfil em “Já ganharam”, caso eu receba o Patrocínio. Meu vídeo não será publicado. Posso retirar a autorização.</span></label>
          <button type="button" className="buky-btn disabled:opacity-50" disabled={busy || selected === null || !user} onClick={() => void submit()}>Enviar vídeo definitivo</button>
        </>}
        {error && <p role="alert" className="text-sm text-red-400">{error}</p>}
      </div>}
    </div>}
  </div>;
}
