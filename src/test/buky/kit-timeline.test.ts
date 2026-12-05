import { describe, expect, it } from "vitest";
import { KIT_STAGES, KIT_STAGE_LABELS, KIT_STAGE_ERRORS, isKitStage, kitStageState } from "@/features/buky/lib/kitTimeline";

describe("linha do tempo do Kit 3buk", () => {
  it("mantém as cinco etapas e seus nomes em ordem", () => {
    expect(KIT_STAGES).toEqual(["inicio", "encerramento", "avaliacao", "ganhador", "enviando"]);
    expect(KIT_STAGES.map(stage => KIT_STAGE_LABELS[stage])).toEqual(["Início", "Encerramento", "Em avaliação", "Ganhador", "Enviando"]);
  });

  it("identifica etapas passadas, atual e futuras em cada posição", () => {
    KIT_STAGES.forEach((stage, current) => {
      KIT_STAGES.forEach((_, index) => {
        expect(kitStageState(stage, index)).toBe(index < current ? "done" : index === current ? "current" : "upcoming");
      });
    });
  });

  it("valida etapas e traduz os erros previstos", () => {
    expect(isKitStage("avaliacao")).toBe(true);
    expect(isKitStage("outra")).toBe(false);
    expect(isKitStage(null)).toBe(false);
    for (const code of ["forbidden", "invalid_stage", "campaign_not_found", "authentication_required"]) {
      expect(KIT_STAGE_ERRORS[code]).toBeTruthy();
    }
  });
});
