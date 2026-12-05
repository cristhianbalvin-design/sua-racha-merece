import { describe, expect, it } from "vitest";
import { chooseRecordingMime, formatRecordingTime, sponsorshipError, validateRecordingDuration } from "../../features/buky/lib/sponsorship3bukLogic";
describe("gravação de patrocínio", () => {
  it("escolhe o formato disponível por ordem de preferência", () => {
    expect(chooseRecordingMime(() => true)).toBe("video/mp4");
    expect(chooseRecordingMime((s) => s.startsWith("video/webm"))).toBe("video/webm;codecs=vp9,opus");
    expect(chooseRecordingMime(() => false)).toBeNull();
  });
  it("valida duração e formata a contagem", () => {
    expect(validateRecordingDuration(1, 60)).toBeNull();
    expect(validateRecordingDuration(60, 60)).toBeNull();
    expect(validateRecordingDuration(0, 60)).toBe("invalid_video");
    expect(validateRecordingDuration(61, 60)).toBe("video_too_long");
    expect(formatRecordingTime(60)).toBe("1:00");
    expect(formatRecordingTime(9)).toBe("0:09");
  });
  it("traduz erros", () => {
    expect(sponsorshipError("not_invited")).toContain("convite");
    expect(sponsorshipError("attempts_exhausted")).toContain("três gravações");
    expect(sponsorshipError("desconhecido")).toBe("Não foi possível concluir. Tente novamente.");
  });
});
