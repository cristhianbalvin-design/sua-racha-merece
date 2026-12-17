import { afterEach, describe, expect, it, vi } from "vitest";

afterEach(() => {
  vi.doUnmock("@/lib/platform");
  vi.resetModules();
});

describe("PAYMENTS_ENABLED", () => {
  it.each([[false, false], [true, false]])("native=%s => payments=%s", async (native, expected) => {
    vi.resetModules();
    vi.doMock("@/lib/platform", () => ({ IS_NATIVE: native }));
    const { PAYMENTS_ENABLED } = await import("@/config/features");
    expect(PAYMENTS_ENABLED).toBe(expected);
  });

  it("la venta de fotos está activa sin encender Premium ni la tienda", async () => {
    vi.resetModules();
    const { PAYMENTS_ENABLED, PHOTO_SALES_ENABLED } = await import("@/config/features");
    expect([PHOTO_SALES_ENABLED, PAYMENTS_ENABLED]).toEqual([true, false]);
  });
});
