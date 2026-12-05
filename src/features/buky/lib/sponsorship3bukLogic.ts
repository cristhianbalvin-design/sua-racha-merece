import { patrocinio3buk } from "../i18n";

export const videoTypes: Record<string, string> = { "video/mp4": "mp4", "video/quicktime": "mov", "video/webm": "webm" };
export function validateVideo(file: Pick<File, "type" | "size">, seconds: number, maxMb: number, maxSeconds: number): string | null {
  if (!videoTypes[file.type] || file.size <= 0) return "invalid_video";
  if (file.size > maxMb * 1024 * 1024) return "video_too_large";
  if (!Number.isFinite(seconds) || seconds <= 0) return "invalid_video";
  if (seconds > maxSeconds) return "video_too_long";
  return null;
}
export function validateAnswer(answer: string): boolean {
  const length = Array.from(answer.trim()).length;
  return length >= 10 && length <= 2000;
}
export const sponsorshipErrors = patrocinio3buk.erros;
export function sponsorshipError(error: unknown): string {
  const message = typeof error === "string" ? error : (error as { message?: string })?.message ?? "";
  const key = Object.keys(sponsorshipErrors).find((k) => message.includes(k));
  return key ? sponsorshipErrors[key] : patrocinio3buk.erroGenerico;
}
export function readVideoDuration(file: File): Promise<number> {
  return new Promise((resolve, reject) => {
    const video = document.createElement("video");
    const url = URL.createObjectURL(file);
    const cleanup = () => { video.removeAttribute("src"); video.load(); URL.revokeObjectURL(url); };
    video.preload = "metadata";
    video.onloadedmetadata = () => { const duration = video.duration; cleanup(); resolve(duration); };
    video.onerror = () => { cleanup(); reject(new Error("invalid_video")); };
    video.src = url;
  });
}
