import { Media } from "@capacitor-community/media";
import { Capacitor } from "@capacitor/core";
import { IS_NATIVE } from "@/lib/platform";

/** Álbum de Android donde quedan las fotos. En iPhone van directo a Fotos (Recentes). */
const ANDROID_ALBUM = "3buk";

export type SavePhotoErrorCode = "denied" | "download" | "save";

export class SavePhotoError extends Error {
  constructor(public code: SavePhotoErrorCode) {
    super(code);
    this.name = "SavePhotoError";
  }
}

const errorCode = (e: unknown) => (e as { code?: unknown } | null)?.code;

/** Carpeta del álbum en Android. No necesita permisos: es la carpeta de medios propia de la app. */
async function androidAlbum(): Promise<string> {
  const { path } = await Media.getAlbumsPath();
  // Rechaza si el álbum ya existe; si de verdad no se pudo crear, savePhoto falla y se avisa.
  await Media.createAlbum({ name: ANDROID_ALBUM }).catch(() => {});
  return `${path}/${ANDROID_ALBUM}`;
}

async function saveNative(url: string, name: string): Promise<void> {
  const android = Capacitor.getPlatform() === "android";
  try {
    // El plugin baja la foto, pide el permiso (iPhone: solo "añadir fotos") y resuelve cuando ya quedó en la galería.
    await Media.savePhoto(android ? { path: url, albumIdentifier: await androidAlbum(), fileName: name } : { path: url });
  } catch (e) {
    const code = errorCode(e);
    throw new SavePhotoError(code === "accessDenied" ? "denied" : code === "downloadError" ? "download" : "save");
  }
}

async function saveWeb(url: string, name: string): Promise<void> {
  const res = await fetch(url).catch(() => null);
  if (!res?.ok) throw new SavePhotoError("download");
  const blobUrl = URL.createObjectURL(await res.blob());
  const a = document.createElement("a");
  a.href = blobUrl;
  a.download = `${name}.jpg`;
  document.body.appendChild(a);
  a.click();
  a.remove();
  // Safari empieza la descarga un poco después del clic.
  window.setTimeout(() => URL.revokeObjectURL(blobUrl), 60_000);
}

/** Guarda la foto: en la app, en la galería del teléfono; en la web, descarga normal. Solo resuelve si se guardó. */
export function savePhoto(url: string, photoId: string, native = IS_NATIVE): Promise<void> {
  const name = `3buk_${photoId}`;
  return native ? saveNative(url, name) : saveWeb(url, name);
}
