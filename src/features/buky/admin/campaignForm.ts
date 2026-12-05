export type CampaignForm = { name: string; startsOn: string; endsOn: string; responseDays: string };
export function validateCampaignForm(form: CampaignForm): string | null {
  if ((form.name.trim().match(/\p{L}/gu) ?? []).length < 2) return "name_required";
  const start = Date.parse(`${form.startsOn}T00:00:00Z`);
  const end = Date.parse(`${form.endsOn}T00:00:00Z`);
  if (!Number.isFinite(start) || !Number.isFinite(end) || end < start || end - start > 62 * 86400000) return "invalid_period";
  if (form.responseDays && (!/^\d+$/.test(form.responseDays) || Number(form.responseDays) < 1 || !Number.isSafeInteger(Number(form.responseDays)))) return "invalid_response_days";
  return null;
}
