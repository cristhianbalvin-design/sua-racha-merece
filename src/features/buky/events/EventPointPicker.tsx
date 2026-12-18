import { lazy, Suspense, useState } from "react";
import { MapPin } from "lucide-react";
// MapLibre se carga solo cuando hace falta el mapa.
const BukyMap = lazy(() => import("../components/BukyMap"));
import { googleMapsUrl } from "./eventsApi";

export type EventPoint = { lat: number; lon: number } | null;

/**
 * R07 (informe 2): el organizador marca en el mapa dónde va a estar (importante para fotógrafos).
 * Usa el mismo mapa libre de la app (MapLibre). El mapa se abre solo al pedirlo.
 */
export default function EventPointPicker({ value, onChange, fallback }: { value: EventPoint; onChange: (p: EventPoint) => void; fallback: { lat: number; lon: number } | null }) {
  const [open, setOpen] = useState(false);
  const center = value ?? fallback ?? { lat: -22.9035, lon: -43.1096 };
  return <div>
    <p className="text-[13px] font-semibold text-[var(--buky-muted)]">Ponto no mapa (opcional)</p>
    {value && <p className="mt-1 text-xs text-[var(--buky-faint)]">Marcado: {value.lat.toFixed(5)}, {value.lon.toFixed(5)} · <a className="text-[var(--buky-neon)] underline" href={googleMapsUrl(value.lat, value.lon)} target="_blank" rel="noreferrer">ver no Google Maps</a></p>}
    {!open ? <button type="button" onClick={() => setOpen(true)} className="mt-1.5 flex h-11 w-full items-center justify-center gap-2 rounded-full border border-[var(--buky-line)] text-sm font-semibold">
      <MapPin size={16} aria-hidden="true" /> {value ? "Mudar o ponto no mapa" : "Marcar no mapa"}
    </button> : <>
      <p className="mt-1 text-xs text-[var(--buky-faint)]">Toque no mapa onde você vai estar. Fotógrafos: marque o seu ponto para os atletas te acharem.</p>
      <div className="mt-2 h-64 overflow-hidden rounded-2xl border border-[var(--buky-line)]">
        <Suspense fallback={<div className="flex h-full items-center justify-center text-xs text-[var(--buky-muted)]">Carregando mapa…</div>}><BukyMap center={center} zoom={value ? 16 : 13} interactive points={value ? [{ id: "evento", lat: value.lat, lon: value.lon, state: "idle" }] : []} onMapClick={(p) => onChange({ lat: p.lat, lon: p.lon })} className="h-full w-full" /></Suspense>
      </div>
      <div className="mt-2 flex gap-2">
        <button type="button" onClick={() => setOpen(false)} className="h-10 flex-1 rounded-full border border-[var(--buky-line)] text-sm font-semibold">Pronto</button>
        {value && <button type="button" onClick={() => onChange(null)} className="h-10 px-4 text-sm font-semibold text-[var(--buky-muted)]">Remover ponto</button>}
      </div>
    </>}
  </div>;
}

/** Punto del evento en el detalle, con enlace a Google Maps. */
export function EventPointView({ lat, lon }: { lat: number; lon: number }) {
  return <div className="mt-4">
    <div className="h-44 overflow-hidden rounded-2xl border border-[var(--buky-line)]">
      <Suspense fallback={<div className="flex h-full items-center justify-center text-xs text-[var(--buky-muted)]">Carregando mapa…</div>}><BukyMap center={{ lat, lon }} zoom={16} points={[{ id: "evento", lat, lon, state: "idle" }]} className="h-full w-full" /></Suspense>
    </div>
    <a href={googleMapsUrl(lat, lon)} target="_blank" rel="noreferrer" className="mt-2 inline-flex items-center gap-1.5 text-sm font-semibold text-[var(--buky-neon)]"><MapPin size={16} aria-hidden="true" />Abrir no Google Maps</a>
  </div>;
}
