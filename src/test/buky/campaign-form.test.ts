import { describe, expect, it } from "vitest";
import { validateCampaignForm } from "../../features/buky/admin/campaignForm";

describe("validação da campanha", () => {
  const valid = { name: "São Paulo", startsOn: "2026-01-01", endsOn: "2026-03-04", responseDays: "" };
  it("aceita o limite de 62 dias e prazo opcional", () => {
    expect(validateCampaignForm(valid)).toBeNull();
    expect(validateCampaignForm({ ...valid, responseDays: "3" })).toBeNull();
  });
  it("rejeita nome, período e prazo inválidos", () => {
    expect(validateCampaignForm({ ...valid, name: "A1" })).toBe("name_required");
    expect(validateCampaignForm({ ...valid, endsOn: "2026-03-05" })).toBe("invalid_period");
    expect(validateCampaignForm({ ...valid, endsOn: "2025-12-31" })).toBe("invalid_period");
    expect(validateCampaignForm({ ...valid, responseDays: "0" })).toBe("invalid_response_days");
  });
});
