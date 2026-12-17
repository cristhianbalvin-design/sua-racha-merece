import { beforeEach, describe, expect, it, vi } from "vitest";

const m = vi.hoisted(() => ({ invoke: vi.fn(), rpc: vi.fn() }));
vi.mock("@/lib/supabase", () => ({ supabase: { functions: { invoke: m.invoke }, rpc: m.rpc } }));
import { apiCreatePhotoCheckout, apiCreatePhotoLink, apiViewPhotoLink, purchaseErrorMessage } from "./photoPurchaseApi";

beforeEach(() => vi.clearAllMocks());

describe("compra de fotos", () => {
  it("web: envía las fotos y devuelve la URL de pago", async () => {
    m.invoke.mockResolvedValue({ data: { checkout_url: "https://mp/1" }, error: null });
    expect(await apiCreatePhotoCheckout({ photoIds: ["a", "b"] })).toBe("https://mp/1");
    expect(m.invoke).toHaveBeenCalledWith("create-photo-checkout", { body: { photo_ids: ["a", "b"] } });
  });
  it("traduce el motivo que devuelve el servidor", async () => {
    m.invoke.mockResolvedValue({ data: null, error: { context: new Response(JSON.stringify({ error: "link_used" }), { status: 409 }) } });
    const e = await apiCreatePhotoCheckout({ token: "t" }).catch((x) => x);
    expect(e).toMatchObject({ reason: "link_used" });
    expect(purchaseErrorMessage(e)).toBe("Este link já foi usado.");
  });
  it("rechaza una URL que no es https", async () => {
    m.invoke.mockResolvedValue({ data: { checkout_url: "javascript:alert(1)" }, error: null });
    await expect(apiCreatePhotoCheckout({ token: "t" })).rejects.toMatchObject({ reason: "generic" });
  });
  it("app: el código del enlace va después de #", async () => {
    m.rpc.mockResolvedValue({ data: { ok: true, token: "abc" }, error: null });
    expect(await apiCreatePhotoLink(["a"])).toBe("https://www.3buk.com/comprar-fotos#t=abc");
    expect(m.rpc).toHaveBeenCalledWith("photo_link_create", { p_photo_ids: ["a"] });
  });
  it("enlace vencido", async () => {
    m.rpc.mockResolvedValue({ data: { ok: false, reason: "link_expired" }, error: null });
    await expect(apiViewPhotoLink("t")).rejects.toMatchObject({ reason: "link_expired" });
  });
});
