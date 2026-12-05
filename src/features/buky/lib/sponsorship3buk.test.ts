import { describe, expect, it } from "vitest";
import { sponsorshipError, validateAnswer, validateVideo } from "./sponsorship3bukLogic";

describe("Patrocínio 3buk", () => {
  it("valida tipo, tamanho e duração do vídeo", () => {
    const video = { type: "video/mp4", size: 10 * 1024 * 1024 };
    expect(validateVideo(video, 60, 10, 60)).toBeNull();
    expect(validateVideo({ ...video, type: "image/png" }, 10, 10, 60)).toBe("invalid_video");
    expect(validateVideo({ ...video, size: video.size + 1 }, 10, 10, 60)).toBe("video_too_large");
    expect(validateVideo(video, 60.1, 10, 60)).toBe("video_too_long");
    expect(validateVideo(video, NaN, 10, 60)).toBe("invalid_video");
    expect(validateVideo({ type: "video/quicktime", size: 1 }, 1, 10, 60)).toBeNull();
    expect(validateVideo({ type: "video/webm", size: 1 }, 1, 10, 60)).toBeNull();
  });
  it("valida a resposta sem contar espaços nas extremidades", () => {
    expect(validateAnswer("  123456789  ")).toBe(false);
    expect(validateAnswer("  1234567890  ")).toBe(true);
    expect(validateAnswer("a".repeat(2000))).toBe(true);
    expect(validateAnswer("a".repeat(2001))).toBe(false);
  });
  it("traduz erros conhecidos e usa mensagem genérica para os demais", () => {
    expect(sponsorshipError({ message: "RPC: not_invited" })).toContain("convite");
    expect(sponsorshipError("edition_limit_reached")).toContain("três edições");
    expect(sponsorshipError("desconhecido")).toBe("Não foi possível concluir. Tente novamente.");
  });
});
