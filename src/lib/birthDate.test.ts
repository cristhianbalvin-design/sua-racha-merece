import { describe, expect, it } from "vitest";
import { formatBirthDate, matchesBirthday } from "./birthDate";

describe("aniversários", () => {
  it("formata datas civis sem conversão de fuso", () => {
    expect(formatBirthDate("2000-02-29")).toBe("29/02/2000");
    expect(formatBirthDate("2001-02-29")).toBe("");
    expect(formatBirthDate("")).toBe("");
  });
  it("usa o dia e mês de São Paulo, inclusive na virada UTC", () => {
    const now = new Date("2026-01-01T01:00:00Z");
    expect(matchesBirthday("1990-12-31", "today", now)).toBe(true);
    expect(matchesBirthday("1990-01-01", "today", now)).toBe(false);
    expect(matchesBirthday("1990-12-01", "month", now)).toBe(true);
    expect(matchesBirthday("1990-01-01", "month", now)).toBe(false);
    expect(matchesBirthday("", "all", now)).toBe(true);
    expect(matchesBirthday("", "today", now)).toBe(false);
    expect(matchesBirthday("2000-02-29", "today", new Date("2024-02-29T15:00:00Z"))).toBe(true);
  });
});
