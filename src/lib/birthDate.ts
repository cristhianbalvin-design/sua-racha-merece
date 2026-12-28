export type BirthdayFilter = "all" | "today" | "month";

function parts(value: string | null | undefined): { year: number; month: number; day: number } | null {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(value ?? "");
  if (!match) return null;
  const [, y, m, d] = match;
  const year = Number(y), month = Number(m), day = Number(d);
  const leap = year % 4 === 0 && (year % 100 !== 0 || year % 400 === 0);
  const days = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31];
  return year > 0 && month >= 1 && month <= 12 && day >= 1 && day <= days[month - 1] ? { year, month, day } : null;
}

export function formatBirthDate(value: string | null | undefined): string {
  const date = parts(value);
  return date ? `${String(date.day).padStart(2, "0")}/${String(date.month).padStart(2, "0")}/${date.year}` : "";
}

export function matchesBirthday(value: string | null | undefined, filter: BirthdayFilter, now = new Date()): boolean {
  if (filter === "all") return true;
  const date = parts(value);
  if (!date) return false;
  const today = new Intl.DateTimeFormat("en-US", { timeZone: "America/Sao_Paulo", month: "numeric", day: "numeric" }).formatToParts(now);
  const month = Number(today.find(p => p.type === "month")?.value);
  const day = Number(today.find(p => p.type === "day")?.value);
  return date.month === month && (filter === "month" || date.day === day);
}
