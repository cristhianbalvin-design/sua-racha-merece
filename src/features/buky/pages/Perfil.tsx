import { MyPlanBadge } from "@/components/PlanBadge";
import { PAYMENTS_ENABLED, SHOW_FACE_SEARCH } from "@/config/features";
import { useEffect, useState } from "react";
import { Link, useNavigate } from "react-router-dom";
import { CalendarDays, ChevronRight, Footprints, LogOut, Pencil, Route, SlidersHorizontal } from "lucide-react";
import { useQuery, useQueryClient } from "@tanstack/react-query";
import { apiGetMyWallet, brl } from "@/lib/walletApi";
import { useAuth } from "@/contexts/AuthContext";
import { supabase } from "@/lib/supabase";
import { toast } from "sonner";
import { useSponsors } from "@/lib/sponsorApi";
import { avisos, pt } from "../i18n";
import { fmtDate, fmtDuration, isToday, ProfileAvatar, Sheet, Spinner } from "../components/ui";
import RouteSketch from "../components/RouteSketch";
import ShareButton from "../share/ShareButton";
import type { SessionHistoryItem } from "../lib/api";
import { useBukyProfile, useCity, useMySessions, useSummary } from "../lib/hooks";
import { useShopEnabled } from "../components/loja/shared";
import { revokeFaceConsentAndHistory } from "../lib/fotos";
import { appendUniquePage } from "../lib/listPage";
import { useMyCreatorEvents } from "../events/eventsApi";

/** Perfil (mockup 5): datos, 4 indicadores e historial de entrenamientos. */
export default function Perfil() {
  const shop = useShopEnabled();
  const creator = useMyCreatorEvents();
  const queryClient = useQueryClient();
  const [faceOpen, setFaceOpen] = useState(false);
  const [faceSaving, setFaceSaving] = useState(false);
  const revogarFace = async () => {
    setFaceSaving(true);
    try {
      await revokeFaceConsentAndHistory();
      setFaceOpen(false);
      toast.success(pt.consentimentoFacial.sucesso);
    } catch {
      toast.error(pt.consentimentoFacial.erroRevogar);
    } finally {
      setFaceSaving(false);
    }
  };
  const [deleteOpen, setDeleteOpen] = useState(false);
  const [confirmation, setConfirmation] = useState("");
  const [deleting, setDeleting] = useState(false);
  const deleteAccount = async () => {
    setDeleting(true);
    try {
      const { error } = await supabase.functions.invoke("delete-account", { body: { confirm: "EXCLUIR" } });
      if (error) {
        let code = "";
        try { code = (await error.context?.json())?.error ?? ""; } catch { /* generic error */ }
        if (["blocked_admin", "blocked_sponsor_member", "blocked_open_order"].includes(code)) {
          const reason = code === "blocked_admin" ? "Contas administradoras" : code === "blocked_sponsor_member" ? "Contas de patrocinador" : "Contas com pedido em aberto";
          toast.error(`${reason} precisam de atendimento. Fale com contato@3buk.com.`);
        } else toast.error("Não foi possível excluir sua conta. Tente novamente ou fale com contato@3buk.com.");
        return;
      }
      try { await logout(); } catch { /* A conta já foi removida; limpar o estado local mesmo assim. */ }
      queryClient.clear();
      navigate("/", { replace: true });
      toast.success("Sua conta foi excluída.");
    } catch { toast.error("Não foi possível excluir sua conta. Tente novamente ou fale com contato@3buk.com."); }
    finally { setDeleting(false); }
  };
  const navigate = useNavigate();
  const { logout, user } = useAuth();
  const sponsors = useSponsors();
  const emailPref = useQuery({
    queryKey: ["email-pref", user?.id],
    enabled: !!user,
    queryFn: async () => {
      const { data, error } = await supabase
        .from("users")
        .select("email_notifications")
        .eq("id", user!.id)
        .single();
      if (error) throw error;
      return (data as { email_notifications?: boolean } | null)?.email_notifications ?? true;
    },
  });
  const [savingEmail, setSavingEmail] = useState(false);
  const setEmail = async (enabled: boolean) => {
    if (!user) return;
    setSavingEmail(true);
    const { error } = await supabase
      .from("users")
      .update({ email_notifications: enabled })
      .eq("id", user.id);
    if (error) toast.error("Não foi possível salvar a preferência.");
    else await emailPref.refetch();
    setSavingEmail(false);
  };
  const { data: p } = useBukyProfile();
  const { data: city } = useCity(p?.city_code);
  const { data: s } = useSummary();
  const [sessionMonth, setSessionMonth] = useState("");
  const [sessionOffset, setSessionOffset] = useState(0);
  const { data: sessionPage = [], isLoading, isFetching: loadingMore } = useMySessions(sessionMonth || null, sessionOffset);
  const [sessions, setSessions] = useState<SessionHistoryItem[]>([]);
  useEffect(() => { setSessions([]); setSessionOffset(0); }, [sessionMonth]);
  useEffect(() => {
    setSessions((previous) => appendUniquePage(previous, sessionPage, sessionOffset));
  }, [sessionPage, sessionOffset]);
  const [menu, setMenu] = useState(false);
  const { data: wallet } = useQuery({
    queryKey: ["wallet"],
    queryFn: apiGetMyWallet,
    staleTime: 30_000,
  });

  const nameParts = (p?.name ?? "").trim().split(/\s+/);
  const stats = [
    { label: pt.perfil.bukysNaBolsa, value: s?.balance ?? 0, neon: true },
    { label: pt.perfil.totalBukys, value: s?.found_total ?? 0 },
    { label: pt.perfil.enviados, value: s?.sent_total ?? 0 },
    { label: pt.perfil.patrocinios, value: p?.campaigns_participated ?? 0 },
    { label: pt.perfil.passagens, value: s?.passes_valid_total ?? 0 },
  ];

  return (
    <div className="px-6 pt-[calc(env(safe-area-inset-top,0px)+30px)]">
      <div className="flex items-center justify-between">
        <p className="buky-label text-[var(--buky-neon)]">{pt.perfil.rotulo}</p>
        <button
          type="button"
          aria-label="Configurações"
          onClick={() => setMenu(true)}
          className="p-1 text-white"
        >
          <SlidersHorizontal size={22} />
        </button>
      </div>

      <div className="mt-3"><MyPlanBadge /></div>
      {shop.data && <Link to="/app/loja" className="mt-4 block rounded-xl border border-[var(--buky-line)] p-4">Loja 3buk →</Link>}
      <Link to="/app/eventos" className="mt-4 block rounded-xl border border-[var(--buky-line)] p-4">Eventos →</Link>
      <div className="mt-5 flex items-center gap-4">
        <ProfileAvatar size={84} to={null} />
        <div className="min-w-0">
          <h1 className="font-buky break-words text-[clamp(26px,8.5vw,34px)] leading-[0.95]">
            {nameParts[0]}
            {nameParts.length > 1 && (
              <>
                <br />
                {nameParts.slice(1).join(" ")}
              </>
            )}
          </h1>
          <p className="mt-2 truncate text-sm text-[var(--buky-muted)]">
            {[p?.neighborhood, city?.name].filter(Boolean).join(", ")}
            {p?.instagram && (
              <span className="font-semibold text-[var(--buky-neon)]">
                {" "}
                · @{p.instagram}
              </span>
            )}
          </p>
        </div>
      </div>

      <Link to="/app/perfil/saldo" className="mt-5 flex items-center gap-3 rounded-[18px] bg-[var(--buky-neon)] p-4 text-[#050505]">
        <span className="min-w-0 flex-1">
          <span className="block text-sm font-bold">Saldo / Premium</span>
          <span className="block text-2xl font-bold">{brl(wallet?.balance_cents ?? 0)}</span>
          <span className="block text-sm font-medium">
            {wallet?.premium?.active && wallet.premium.until
              ? `Premium ativo até ${fmtDate(wallet.premium.until, { day: "2-digit", month: "2-digit", year: "numeric" })}`
              : PAYMENTS_ENABLED ? "Seja Premium" : "Freemium"}
          </span>
        </span>
        <ChevronRight size={22} className="shrink-0" />
      </Link>

      <dl className="mt-6 grid grid-cols-3 border-y border-[var(--buky-line)]">
        {stats.map((st, i) => (
          <div
            key={st.label}
            className={`py-3 ${i % 3 !== 2 ? "border-r border-[var(--buky-line)]" : ""} ${i % 3 ? "pl-3" : ""} ${i < 3 ? "border-b border-[var(--buky-line)]" : ""}`}
          >
            <dt className="text-[13px] text-[var(--buky-muted)]">{st.label}</dt>
            <dd
              className={`font-buky-xcond mt-1 text-[clamp(28px,8vw,36px)] leading-none ${st.neon ? "text-[var(--buky-neon)]" : ""}`}
            >
              {st.value}
            </dd>
          </div>
        ))}
      </dl>
      <p className="mt-4 text-[13px] leading-snug text-[var(--buky-muted)]">
        {pt.perfil.nota}
      </p>


      <div className="mt-5 rounded-[18px] border border-[var(--buky-line)] p-4">
        <label className="flex items-center justify-between gap-3">
          <span>{avisos.email}</span>
          <input
            type="checkbox"
            role="switch"
            checked={emailPref.data ?? false}
            disabled={emailPref.isLoading || !!emailPref.error || savingEmail}
            onChange={(e) => void setEmail(e.target.checked)}
          />
        </label>
        <p className="mt-2 text-xs text-[var(--buky-muted)]">
          {avisos.emailNota}
        </p>
        {emailPref.error && (
          <p className="text-sm">Não foi possível carregar a preferência.</p>
        )}
      </div>
      {sponsors.data && sponsors.data.length > 0 && (
        <Link className="mt-4 block text-[var(--buky-neon)]" to="/patrocinador">
          Painel do patrocinador →
        </Link>
      )}
      <section className="mt-7">
        <h2 className="buky-label text-[var(--buky-muted)]">
          {pt.perfil.historico}
        </h2>
        <label className="mt-3 block text-sm text-[var(--buky-muted)]">Mês do treino <input type="month" value={sessionMonth} onChange={(e) => setSessionMonth(e.target.value)} className="mt-1 block rounded-xl border border-[var(--buky-line)] bg-[#111] p-2 text-white" /></label>
        {isLoading ? (
          <Spinner />
        ) : sessions.length === 0 ? (
          <p className="py-6 text-sm text-[var(--buky-faint)]">
            {pt.perfil.semHistorico}
          </p>
        ) : (
          <ul className="mt-3 space-y-3">
            {sessions.map((x) => (
              <HistoryCard key={x.id} x={x} name={p?.name ?? ""} />
            ))}
          </ul>
        )}
        {sessionPage.length === 25 && <button type="button" disabled={loadingMore} onClick={() => setSessionOffset((n) => n + 25)} className="mt-4 rounded-full border border-[var(--buky-line)] px-4 py-2 text-sm">{loadingMore ? "Carregando…" : "Ver mais"}</button>}
      </section>

      <section className="mt-8 space-y-3 pb-8 text-sm">
        <h2 className="font-semibold">Ajuda e legal</h2>
        <div className="flex flex-wrap gap-4"><Link to="/privacidade">Privacidade</Link><Link to="/regulamento">Regulamento</Link><Link to="/termos-premium">Termos Premium</Link><a href="mailto:contato@3buk.com">Suporte</a></div>
        <button type="button" className="text-[var(--buky-danger)]" onClick={() => setDeleteOpen(true)}>Excluir minha conta</button>
      </section>
      {SHOW_FACE_SEARCH && (
        <>
          <section className="mt-6 space-y-3 border-t border-[var(--buky-line)] py-5 text-sm">
            <h2 className="font-semibold">{pt.consentimentoFacial.perfil}</h2>
            <p className="text-[var(--buky-muted)]">{pt.consentimentoFacial.fotosPublicadas}</p>
            <button type="button" className="text-[var(--buky-neon)]" onClick={() => setFaceOpen(true)}>{pt.consentimentoFacial.botaoRevogar}</button>
          </section>
          <Sheet open={faceOpen} onClose={() => { if (!faceSaving) setFaceOpen(false); }} label={pt.consentimentoFacial.perfil}>
            <h2 className="text-2xl font-bold">{pt.consentimentoFacial.perfil}</h2>
            <p className="mt-4">{pt.consentimentoFacial.confirmar}</p>
            <button type="button" className="buky-btn mt-5" disabled={faceSaving} onClick={() => void revogarFace()}>{pt.consentimentoFacial.botaoRevogar}</button>
            <button type="button" className="mt-2 w-full py-3 text-sm text-[var(--buky-muted)]" disabled={faceSaving} onClick={() => setFaceOpen(false)}>{pt.comum.cancelar}</button>
          </Sheet>
        </>
      )}
      <Sheet open={deleteOpen} onClose={() => { if (!deleting) { setDeleteOpen(false); setConfirmation(""); } }} label="Excluir minha conta">
        <h2 className="text-2xl font-bold">Excluir minha conta</h2>
        <p className="mt-4">Seus treinos, Bukys, associações às fotos e perfil serão apagados. Fotos de eventos e registros de pedidos e campanhas podem ser mantidos por obrigação legal ou prevenção a fraudes. O Premium ser? perdido sem reembolso automático. Esta ação ? irreversível.</p>
        <label className="mt-4 block">Digite EXCLUIR para confirmar<input className="mt-2 block w-full rounded border bg-transparent p-2" value={confirmation} onChange={e => setConfirmation(e.target.value)} /></label>
        <button type="button" className="mt-5 w-full rounded bg-red-700 p-3 text-white disabled:opacity-50" disabled={confirmation !== "EXCLUIR" || deleting} onClick={() => void deleteAccount()}>{deleting ? "Excluindo?" : "Excluir minha conta"}</button>
      </Sheet>
      <Sheet open={menu} onClose={() => setMenu(false)} label="Configurações">
        <ul className="text-[16px]">
          <li>
            <Link
              to="/app/completar"
              state={{ edit: true }}
              className="flex items-center gap-3 py-4"
            >
              <Pencil size={18} className="text-[var(--buky-neon)]" />{" "}
              {pt.perfil.editar}
            </Link>
          </li>
          <li className="buky-row">
            <Link to="/app/rotas/nova" className="flex items-center gap-3 py-4">
              <Route size={18} className="text-[var(--buky-neon)]" />{" "}
              {pt.rota.titulo}
            </Link>
          </li>
          {creator.isSuccess && (
            <li className="buky-row">
              <Link to="/app/eventos/meus" className="flex items-center gap-3 py-4">
                <CalendarDays size={18} className="text-[var(--buky-neon)]" />{" "}
                Meus eventos
              </Link>
            </li>
          )}
          <li className="buky-row">
            <button
              type="button"
              className="flex w-full items-center gap-3 py-4 text-left"
              onClick={async () => {
                await logout();
                navigate("/entrar", { replace: true });
              }}
            >
              <LogOut size={18} className="text-[var(--buky-danger)]" />{" "}
              {pt.perfil.sair}
            </button>
          </li>
        </ul>
      </Sheet>
    </div>
  );
}

const km = (m: number | null) => (m == null ? "–" : (m / 1000).toLocaleString("pt-BR", { minimumFractionDigits: 2, maximumFractionDigits: 2 }));
function pace(v: number | null) {
  if (!v || v <= 0) return "–";
  const s = Math.round(3600 / v);
  return `${Math.floor(s / 60)}:${String(s % 60).padStart(2, "0")}`;
}

/**
 * Tarjeta del historial con el formato de Strava (observación 5 del 7/11): quién, cuándo y dónde,
 * tipo de actividad, distancia, ritmo, tiempo y Bukys, y el croquis del recorrido. Abre el detalle.
 */
function HistoryCard({ x, name }: { x: SessionHistoryItem; name: string }) {
  const valid = x.status === "valid";
  const when = `${isToday(x.started_at) ? pt.perfil.hoje : fmtDate(x.started_at, { day: "2-digit", month: "long", year: "numeric" })} ${pt.perfil.as} ${fmtDate(x.started_at, { hour: "2-digit", minute: "2-digit" })}`;
  const place = x.start_city ?? x.city_name;
  return (
    <li>
      <Link to={`/app/perfil/treino/${x.id}`} className="block rounded-[20px] border border-[var(--buky-line)] bg-[#111] p-4 active:bg-[#151515]">
        <div className="flex items-center gap-3">
          <ProfileAvatar size={40} to={null} />
          <div className="min-w-0">
            <p className="truncate text-[15px] font-semibold">{name || pt.perfil.voce}</p>
            <p className="truncate text-[12px] text-[var(--buky-muted)]">
              {when}
              {place ? ` · ${place}` : ""}
            </p>
          </div>
        </div>
        <p className="mt-3 flex items-center gap-2 text-[18px] font-semibold">
          <Footprints size={18} className="text-[var(--buky-neon)]" /> {x.route_name || pt.perfil.corrida}
        </p>
        {!valid && <p className="mt-1 text-[12px] text-[#ffb020]">{pt.perfil.invalido}</p>}
        <dl className="mt-3 grid grid-cols-[1.1fr_1fr_1fr_0.8fr] gap-2">
          {[
            { k: pt.perfil.distancia, v: km(x.distance_m), u: "km" },
            { k: pt.perfil.ritmo, v: pace(x.avg_speed_kmh), u: "/km" },
            { k: pt.perfil.tempo, v: x.duration_s == null ? "–" : fmtDuration(x.duration_s) },
            { k: "Bukys", v: `+${x.bukys_awarded}`, neon: valid },
          ].map((m) => (
            <div key={m.k} className="min-w-0">
              <dt className="truncate text-[10.5px] text-[var(--buky-muted)]">{m.k}</dt>
              <dd className={`truncate text-[16px] font-semibold tabular-nums ${m.neon ? "text-[var(--buky-neon)]" : ""}`}>
                {m.v}
                {m.u && m.v !== "–" && <span className="ml-0.5 text-[11px] font-normal text-[var(--buky-muted)]">{m.u}</span>}
              </dd>
            </div>
          ))}
        </dl>
        <RouteSketch shape={x.shape} className="mt-3" />
      </Link>
      <ShareButton data={{ date: x.started_at, city: place ?? "", bukys: x.bukys_awarded, shape: x.shape, distance: x.distance_m, duration: x.duration_s, speed: x.avg_speed_kmh }} />
    </li>
  );
}
