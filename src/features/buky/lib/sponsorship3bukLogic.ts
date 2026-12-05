import { patrocinio3buk } from "../i18n";

export function chooseRecordingMime(isSupported: (mime: string) => boolean): string | null {
  return ["video/mp4", "video/webm;codecs=vp9,opus", "video/webm"].find(isSupported) ?? null;
}
export function validateRecordingDuration(seconds: number, maxSeconds: number): string | null {
  if (!Number.isFinite(seconds) || seconds < 1) return "invalid_video";
  return seconds > maxSeconds ? "video_too_long" : null;
}
export function formatRecordingTime(seconds: number): string {
  const value = Math.max(0, Math.ceil(seconds));
  return `${Math.floor(value / 60)}:${String(value % 60).padStart(2, "0")}`;
}
export const sponsorshipErrors = patrocinio3buk.erros;
export function sponsorshipError(error: unknown): string {
  const message = typeof error === "string" ? error : (error as { message?: string })?.message ?? "";
  const key = Object.keys(sponsorshipErrors).find((k) => message.includes(k));
  return key ? sponsorshipErrors[key] : patrocinio3buk.erroGenerico;
}
