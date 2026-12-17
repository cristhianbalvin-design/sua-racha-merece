import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { CONSENT_VERSION } from "../../../../supabase/functions/_shared/biometric-consent";

const mocks = vi.hoisted(() => ({
  getSession: vi.fn(), from: vi.fn(), rpc: vi.fn(),
}));
vi.mock("@/lib/supabase", () => ({ supabase: { auth: { getSession: mocks.getSession }, from: mocks.from, rpc: mocks.rpc } }));
vi.mock("@/lib/libraryApi", () => ({ apiRegisterDownload: vi.fn() }));
import { FaceSearchError, getActiveFaceConsent, revokeFaceConsentAndHistory, saveFaceConsent, searchMyPhotos } from "./fotos";

const event = { key: "k", regionId: "r", sportId: "s", date: "2026-01-01", city: null, title: "Evento", subtitle: "", cityVariants: [] as string[], photographers: [] as { id: string; name: string }[] };
const selfie = new File(["foto"], "selfie.jpg", { type: "image/jpeg" });

describe("búsqueda y consentimiento facial", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    mocks.getSession.mockResolvedValue({ data: { session: { access_token: "token" } } });
  });
  afterEach(() => vi.unstubAllGlobals());

  it.each([[403, "consent_required"], [429, "rate_limited"]] as const)("mapea respuesta %s", async (status, code) => {
    vi.stubGlobal("fetch", vi.fn().mockResolvedValue(new Response(JSON.stringify({ error: code, retry_after: 125 }), { status })));
    const error = await searchMyPhotos(selfie, event).catch((e: unknown) => e);
    expect(error).toBeInstanceOf(FaceSearchError);
    expect(error).toMatchObject({ code, retryAfterSeconds: 125 });
  });
  it("devuelve las coincidencias", async () => {
    const matches = [{ id: "1", image_url: "url", similarity: 0.9 }];
    vi.stubGlobal("fetch", vi.fn().mockResolvedValue(new Response(JSON.stringify({ matches }), { status: 200 })));
    await expect(searchMyPhotos(selfie, event)).resolves.toEqual(matches);
  });
  it("envía el fotógrafo elegido y la ciudad solo si tiene una grafía", async () => {
    const fetchMock = vi.fn().mockResolvedValue(new Response(JSON.stringify({ matches: [] }), { status: 200 }));
    vi.stubGlobal("fetch", fetchMock);
    await searchMyPhotos(selfie, { ...event, cityVariants: ["Niterói"] }, "p1");
    let body = fetchMock.mock.calls[0][1].body as FormData;
    expect(body.get("filter_photographer_id")).toBe("p1");
    expect(body.get("filter_city")).toBe("Niterói");
    await searchMyPhotos(selfie, { ...event, cityVariants: ["Niteroi", "Niterói"] });
    body = fetchMock.mock.calls[1][1].body as FormData;
    expect(body.get("filter_photographer_id")).toBeNull();
    expect(body.get("filter_city")).toBeNull();
  });
  it("consulta la versión activa y propaga errores", async () => {
    const limit = vi.fn().mockResolvedValue({ data: [{ id: "1" }], error: null });
    const is = vi.fn().mockReturnValue({ limit });
    const eq = vi.fn().mockReturnThis();
    const select = vi.fn().mockReturnValue({ eq, is });
    mocks.from.mockReturnValue({ select });
    await expect(getActiveFaceConsent("u")).resolves.toBe(true);
    expect(mocks.from).toHaveBeenCalledWith("biometric_consents");
    expect(eq).toHaveBeenCalledWith("user_id", "u");
    expect(eq).toHaveBeenCalledWith("consent_version", CONSENT_VERSION);
    expect(is).toHaveBeenCalledWith("revoked_at", null);
    limit.mockResolvedValueOnce({ data: [], error: null }).mockResolvedValueOnce({ error: new Error("falló") });
    await expect(getActiveFaceConsent("u")).resolves.toBe(false);
    await expect(getActiveFaceConsent("u")).rejects.toThrow("falló");
  });
  it("guarda el consentimiento e ignora solamente duplicados únicos", async () => {
    const insert = vi.fn().mockResolvedValueOnce({ error: null }).mockResolvedValueOnce({ error: { code: "23505" } }).mockResolvedValueOnce({ error: { code: "otro" } });
    mocks.from.mockReturnValue({ insert });
    await saveFaceConsent("u");
    expect(insert).toHaveBeenCalledWith({ user_id: "u", consent_version: CONSENT_VERSION, user_agent: navigator.userAgent });
    await expect(saveFaceConsent("u")).resolves.toBeUndefined();
    await expect(saveFaceConsent("u")).rejects.toEqual({ code: "otro" });
  });
  it("revoca el consentimiento y propaga errores de la RPC", async () => {
    mocks.rpc.mockResolvedValueOnce({ error: null }).mockResolvedValueOnce({ error: new Error("falló") });
    await expect(revokeFaceConsentAndHistory()).resolves.toBeUndefined();
    expect(mocks.rpc).toHaveBeenCalledWith("delete_my_face_history");
    await expect(revokeFaceConsentAndHistory()).rejects.toThrow("falló");
  });
});
