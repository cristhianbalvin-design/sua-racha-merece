import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const m = vi.hoisted(() => ({ savePhoto: vi.fn(), createAlbum: vi.fn(), getAlbumsPath: vi.fn(), platform: "ios" }));
vi.mock("@capacitor-community/media", () => ({ Media: { savePhoto: m.savePhoto, createAlbum: m.createAlbum, getAlbumsPath: m.getAlbumsPath } }));
vi.mock("@capacitor/core", () => ({ Capacitor: { getPlatform: () => m.platform, isNativePlatform: () => true } }));
import { savePhoto } from "./savePhoto";

beforeEach(() => {
  vi.clearAllMocks();
  m.platform = "ios";
  m.savePhoto.mockResolvedValue({ identifier: "x" });
  m.createAlbum.mockResolvedValue(undefined);
  m.getAlbumsPath.mockResolvedValue({ path: "/media/com.tresbuk.app" });
});
afterEach(() => vi.unstubAllGlobals());

describe("guardar la foto en el teléfono", () => {
  it("iPhone: va a Fotos sin álbum, para pedir solo el permiso de añadir", async () => {
    await savePhoto("https://x/1.jpg", "1", true);
    expect(m.savePhoto).toHaveBeenCalledWith({ path: "https://x/1.jpg" });
    expect(m.createAlbum).not.toHaveBeenCalled();
  });
  it("Android: guarda en el álbum 3buk aunque ya exista", async () => {
    m.platform = "android";
    m.createAlbum.mockRejectedValue(new Error("Album already exists"));
    await savePhoto("https://x/1.jpg", "1", true);
    expect(m.savePhoto).toHaveBeenCalledWith({ path: "https://x/1.jpg", albumIdentifier: "/media/com.tresbuk.app/3buk", fileName: "3buk_1" });
  });
  it.each([["accessDenied", "denied"], ["downloadError", "download"], ["filesystemError", "save"], [undefined, "save"]])("error %s → %s", async (code, expected) => {
    m.savePhoto.mockRejectedValue(Object.assign(new Error("x"), { code }));
    await expect(savePhoto("https://x/1.jpg", "1", true)).rejects.toMatchObject({ code: expected });
  });
  it("web: si la descarga falla no se da por guardada", async () => {
    vi.stubGlobal("fetch", vi.fn().mockResolvedValue(new Response(null, { status: 404 })));
    await expect(savePhoto("https://x/1.jpg", "1", false)).rejects.toMatchObject({ code: "download" });
    expect(m.savePhoto).not.toHaveBeenCalled();
  });
});
