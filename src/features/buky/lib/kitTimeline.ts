export const KIT_STAGES = ["inicio", "encerramento", "avaliacao", "ganhador", "enviando"] as const;
export type KitStage = (typeof KIT_STAGES)[number];

export const KIT_STAGE_LABELS: Record<KitStage, string> = {
  inicio: "Início",
  encerramento: "Encerramento",
  avaliacao: "Em avaliação",
  ganhador: "Ganhador",
  enviando: "Enviando",
};

export const KIT_STAGE_ERRORS: Record<string, string> = {
  forbidden: "Você não tem permissão para alterar a etapa.",
  invalid_stage: "Etapa inválida.",
  campaign_not_found: "Campanha não encontrada.",
  authentication_required: "Entre na sua conta para consultar a campanha.",
};

export function isKitStage(value: unknown): value is KitStage {
  return typeof value === "string" && KIT_STAGES.some((stage) => stage === value);
}

// El índice corresponde a la posición de la etapa en KIT_STAGES, comenzando en cero.
export function kitStageState(stage: KitStage, index: number): "done" | "current" | "upcoming" {
  const currentIndex = KIT_STAGES.indexOf(stage);
  return index < currentIndex ? "done" : index === currentIndex ? "current" : "upcoming";
}
