import { CONSENT_VERSION } from "../../../../supabase/functions/_shared/biometric-consent";
import { supabase } from "@/lib/supabase";
import { apiRegisterDownload, type DownloadPermission, type DownloadStatus } from "@/lib/libraryApi";
import { savePhoto, SavePhotoError } from "@/lib/savePhoto";
import { pt } from "../i18n";

/**
 * Fotos del atleta (mockup 3): mismo motor de 3BUK (reconocimiento facial `match-face` y
 * descarga con `check_and_register_download`), presentado como "un evento + una selfie".
 */

export interface FilterRow {
  region_id?: string | null;
  region_name?: string | null;
  sport_id?: string | null;
  sport_name?: string | null;
  event_date?: string | null;
  city_name?: string | null;
  photographer_id?: string | null;
  photographer_name?: string | null;
}

export interface FotoPhotographer { id: string; name: string }

export interface FotoEvent {
  key: string;
  regionId: string;
  sportId: string;
  date: string; // yyyy-mm-dd
  city: string | null;
  title: string; // "Corrida de rua · Niterói"
  subtitle: string; // "19/10/2026 · Río de Janeiro"
  /** Grafías de la ciudad agrupadas en este evento (por ejemplo "Niteroi" y "Niterói"). */
  cityVariants: string[];
  /** B10: fotógrafos visibles con fotos publicadas en este evento. */
  photographers: FotoPhotographer[];
}

export interface FotoMatch {
  id: string;
  /** Vista previa con marca de agua, o el original si la foto ya es del atleta (SQL 70). Puede faltar mientras se genera. */
  image_url: string | null;
  preview_url?: string | null;
  owned?: boolean;
  similarity: number;
  event_label?: string;
  photographer_name?: string | null;
}

const fmtDay = (d: string) => {
  const [y, m, day] = d.split("-");
  return `${day}/${m}/${y}`;
};

/** Clave de ciudad sin acentos ni mayúsculas: "Niteroi" y "Niterói" son el mismo evento. */
const cityKey = (c: string | null) => (c ?? "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").trim().toLowerCase();

const hasAccent = (c: string) => c.normalize("NFD") !== c;

/** Un evento = deporte + región + fecha + ciudad. Los más recientes primero. */
export function buildEvents(rows: FilterRow[]): FotoEvent[] {
  const out = new Map<string, FotoEvent>();
  for (const r of rows) {
    if (!r.region_id || !r.sport_id || !r.event_date) continue;
    const city = r.city_name?.trim() || null;
    const key = [r.region_id, r.sport_id, r.event_date, cityKey(city)].join("|");
    let ev = out.get(key);
    if (!ev) {
      ev = {
        key,
        regionId: r.region_id,
        sportId: r.sport_id,
        date: r.event_date,
        city,
        title: [r.sport_name, city].filter(Boolean).join(" · "),
        subtitle: [fmtDay(r.event_date), r.region_name].filter(Boolean).join(" · "),
        cityVariants: [],
        photographers: [],
      };
      out.set(key, ev);
    } else if (city && ev.city && city !== ev.city && hasAccent(city) && !hasAccent(ev.city)) {
      // Se muestra la grafía con acento ("Niterói") cuando hay varias.
      ev.city = city;
      ev.title = [r.sport_name, city].filter(Boolean).join(" · ");
    }
    if (city && !ev.cityVariants.includes(city)) ev.cityVariants.push(city);
    if (r.photographer_id && r.photographer_name && !ev.photographers.some((p) => p.id === r.photographer_id)) {
      ev.photographers.push({ id: r.photographer_id, name: r.photographer_name });
    }
  }
  for (const ev of out.values()) ev.photographers.sort((a, b) => a.name.localeCompare(b.name, "pt-BR"));
  return [...out.values()].sort((a, b) => b.date.localeCompare(a.date) || a.title.localeCompare(b.title));
}

/**
 * B10: la selfie se envía derecha y en un tamaño razonable. Las fotos del iPhone llegan con la
 * orientación en EXIF (y a veces en HEIC); al redibujarlas en un canvas se corrige el giro, que
 * hacía fallar la primera búsqueda. Si el navegador no puede, se envía el archivo original.
 */
export async function prepareSelfie(file: File, maxSide = 1600): Promise<File> {
  try {
    if (typeof createImageBitmap !== "function" || typeof document === "undefined") return file;
    const bmp = await createImageBitmap(file, { imageOrientation: "from-image" });
    const scale = Math.min(1, maxSide / Math.max(bmp.width, bmp.height));
    const w = Math.round(bmp.width * scale), h = Math.round(bmp.height * scale);
    const canvas = document.createElement("canvas");
    canvas.width = w; canvas.height = h;
    const ctx = canvas.getContext("2d");
    if (!ctx) return file;
    ctx.drawImage(bmp, 0, 0, w, h);
    bmp.close?.();
    const blob = await new Promise<Blob | null>((resolve) => canvas.toBlob(resolve, "image/jpeg", 0.9));
    return blob ? new File([blob], "selfie.jpg", { type: "image/jpeg" }) : file;
  } catch {
    return file;
  }
}

export async function listFotoEvents(): Promise<FotoEvent[]> {
  const { data, error } = await supabase.rpc("get_search_filters");
  if (error) throw error;
  return buildEvents((data ?? []) as FilterRow[]);
}

export class FaceSearchError extends Error {
  constructor(
    public code: "consent_required" | "rate_limited" | "generic",
    message: string,
    public retryAfterSeconds?: number,
  ) {
    super(message);
    this.name = "FaceSearchError";
  }
}

export async function getActiveFaceConsent(userId: string): Promise<boolean> {
  const { data, error } = await supabase.from("biometric_consents").select("id")
    .eq("user_id", userId).eq("consent_version", CONSENT_VERSION).is("revoked_at", null).limit(1);
  if (error) throw error;
  return (data?.length ?? 0) > 0;
}

export async function saveFaceConsent(userId: string): Promise<void> {
  const { error } = await supabase.from("biometric_consents").insert({
    user_id: userId, consent_version: CONSENT_VERSION, user_agent: navigator.userAgent,
  });
  if (error && error.code !== "23505") throw error;
}

export async function revokeFaceConsentAndHistory(): Promise<void> {
  const { error } = await supabase.rpc("delete_my_face_history");
  if (error) throw error;
}

export async function searchMyPhotos(selfie: File, ev: FotoEvent, photographerId?: string | null): Promise<FotoMatch[]> {
  const { data: s } = await supabase.auth.getSession();
  const token = s.session?.access_token;
  if (!token) throw new Error("Faça login para buscar suas fotos.");
  const form = new FormData();
  form.append("file", await prepareSelfie(selfie));
  form.append("filter_region_id", ev.regionId);
  form.append("filter_sport_id", ev.sportId);
  form.append("filter_event_date", ev.date);
  // Con varias grafías de la ciudad se busca en todo el evento (estado + deporte + fecha).
  if (ev.cityVariants?.length === 1) form.append("filter_city", ev.cityVariants[0]);
  if (photographerId) form.append("filter_photographer_id", photographerId);
  const res = await fetch(`${import.meta.env.VITE_SUPABASE_URL}/functions/v1/match-face`, {
    method: "POST",
    headers: { Authorization: `Bearer ${token}` },
    body: form,
  });
  const json = await res.json().catch(() => ({}));
  if (!res.ok) {
    const code = res.status === 403 && json.error === "consent_required" ? "consent_required"
      : res.status === 429 && json.error === "rate_limited" ? "rate_limited" : "generic";
    const retry = Number(json.retry_after ?? res.headers.get("Retry-After"));
    throw new FaceSearchError(code, json.message || json.error || "Erro ao buscar fotos.",
      Number.isFinite(retry) && retry > 0 ? retry : undefined);
  }
  return (json.matches ?? []) as FotoMatch[];
}

/**
 * ok: guardada · cpfRequired: falta el CPF · purchase: no quedan fotos de cortesía y hay que comprarla
 * (con confirm = true se paga del saldo) · message: otro bloqueo.
 */
export interface DownloadResult {
  ok: boolean;
  cpfRequired?: boolean;
  purchase?: { priceCents: number; balanceCents: number; insufficient: boolean };
  message?: string;
}

export function blockedMessage(p: DownloadPermission): string | null {
  switch (p.reason) {
    case "not_recognized":
      return "Esta foto não foi reconhecida como sua. Faça uma nova busca facial.";
    case "photo_not_available":
      return "Esta foto não está mais disponível.";
    case "not_authenticated":
      return "Faça login para baixar a foto.";
    default:
      return null;
  }
}

/** Mensaje para un fallo al guardar. La foto ya quedó registrada: repetir la descarga no cuesta nada. */
export function saveErrorMessage(e: unknown): string {
  if (!(e instanceof SavePhotoError)) return pt.comum.erro;
  return { denied: pt.fotos.erroPermissao, download: pt.fotos.erroDownload, save: pt.fotos.erroSalvar }[e.code];
}

/**
 * Registra la descarga y guarda la foto. Usa la cortesía si queda; si no, devuelve `purchase`.
 * Devuelve ok solo cuando la foto ya se guardó; si el guardado falla, lanza SavePhotoError.
 */
export async function downloadPhoto(m: Pick<FotoMatch, "id" | "image_url" | "preview_url">, confirm = false): Promise<DownloadResult> {
  const perm = await apiRegisterDownload(m.id, confirm);
  if (!perm.allowed) {
    if (perm.reason === "purchase_required" || perm.reason === "insufficient_balance") {
      return {
        ok: false,
        purchase: {
          priceCents: perm.priceCents || perm.status?.priceCents || 1000,
          balanceCents: perm.status?.balanceCents ?? 0,
          insufficient: perm.reason === "insufficient_balance" || (perm.status?.balanceCents ?? 0) < (perm.priceCents || 1000),
        },
      };
    }
    if (perm.reason === "cpf_required") return { ok: false, cpfRequired: true };
    if (perm.reason === "daily_limit") return { ok: false, message: pt.fotos.limiteDiario(perm.status?.dailyLimit ?? 0) };
    return { ok: false, message: blockedMessage(perm) ?? "Não foi possível liberar o download." };
  }
  // La URL original llega con el permiso de descarga; la de la búsqueda es solo la vista previa.
  const url = perm.imageUrl ?? (m.preview_url ? null : m.image_url);
  if (!url) return { ok: false, message: "Não foi possível obter a foto original. Tente novamente." };
  await savePhoto(url, m.id);
  return { ok: true };
}

export type CourtesyState =
  | { kind: "available"; remaining: number }
  | { kind: "progress"; found: number; min: number }
  | { kind: "used"; nextAt: string | null };

/** Foto de cortesía: solo cuentan los Bukys encontrados (found_total del servidor no incluye los de regalo). */
export function courtesyState(s: DownloadStatus): CourtesyState {
  if (!s.freeEligible) return { kind: "progress", found: s.foundTotal, min: s.foundMin };
  if (s.freeRemaining > 0) return { kind: "available", remaining: s.freeRemaining };
  return { kind: "used", nextAt: s.nextFreeAt };
}
