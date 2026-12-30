import { describe, expect, it } from "vitest";
import { countEligiblePasses } from "./controller";
import { DEFAULT_TRAINING_RULES } from "./rules";

const start = Date.parse("2026-12-29T12:00:00Z");
const pass = (pointId: string, minutes: number) => ({ pointId, label: pointId, at: start + minutes * 60_000 });

describe("contagem ao vivo", () => {
  it("respeita passagens de treinos anteriores e intervalo por ponto", () => {
    const history = { a: { n: 1, last_at: new Date(start).toISOString() }, b: { n: 2, last_at: new Date(start).toISOString() } };
    expect(countEligiblePasses([pass("a", 2), pass("b", 4), pass("a", 3), pass("a", 7)], DEFAULT_TRAINING_RULES, history)).toEqual([pass("a", 3)]);
  });
  it("considera o limite diario e as sessoes esgotadas", () => {
    const rules = { ...DEFAULT_TRAINING_RULES, bukys_today: 20 };
    expect(countEligiblePasses([pass("a", 0), pass("", 1)], rules)).toHaveLength(1);
    expect(countEligiblePasses([pass("a", 0)], rules, {}, true)).toEqual([]);
  });
});
