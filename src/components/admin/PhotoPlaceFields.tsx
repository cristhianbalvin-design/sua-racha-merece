import { useMemo } from "react";
import { useAllCities, useStates } from "@/features/buky/lib/hooks";
import { normalizeName } from "@/features/buky/lib/validation";

export interface PhotoRegion { id: string; name: string }

/**
 * B09 (informe 15/12): Estado y Cidade elegidos de listas oficiales (br_states / br_cities),
 * en lugar de un texto libre que solo sugería Niterói. Las fotos guardan `region_id` (tabla
 * regions, un registro por estado) y el nombre de la ciudad, como antes.
 */
export function regionForState(stateName: string, regions: PhotoRegion[]): PhotoRegion | undefined {
  const key = normalizeName(stateName);
  return regions.find((r) => normalizeName(r.name) === key);
}

export function PhotoPlaceFields({ regions, regionId, city, onChange, disabled, selectClass, required = true }: {
  regions: PhotoRegion[];
  regionId: string;
  city: string;
  onChange: (next: { regionId: string; city: string }) => void;
  disabled?: boolean;
  selectClass: string;
  required?: boolean;
}) {
  const states = useStates();
  const cities = useAllCities();
  // Solo los estados que tienen su región en la tabla regions (excluye registros de prueba).
  const options = useMemo(() => (states.data ?? [])
    .map((s) => ({ state: s, region: regionForState(s.name, regions) }))
    .filter((o): o is { state: typeof o.state; region: PhotoRegion } => Boolean(o.region))
    .sort((a, b) => a.state.name.localeCompare(b.state.name, "pt-BR")), [states.data, regions]);
  const current = options.find((o) => o.region.id === regionId);
  const cityList = useMemo(() => {
    if (!current) return [];
    return (cities.data ?? [])
      .filter((c) => c.state_code === current.state.code)
      .sort((a, b) => Number(b.is_capital) - Number(a.is_capital) || a.name.localeCompare(b.name, "pt-BR"));
  }, [cities.data, current]);
  // Una ciudad guardada con otra grafía (por ejemplo "Niteroi") sigue visible como opción.
  const cityKnown = !city || cityList.some((c) => c.name === city);
  const mark = required ? <span className="text-red-500"> *</span> : null;
  return (
    <>
      <div>
        <label htmlFor="photo-state" className="block text-sm font-medium text-foreground mb-2">Estado{mark}</label>
        <select id="photo-state" className={selectClass} value={regionId} disabled={disabled || states.isLoading}
          onChange={(e) => onChange({ regionId: e.target.value, city: "" })}>
          <option value="">{states.isLoading ? "Carregando…" : "Escolha o estado"}</option>
          {options.map((o) => <option key={o.region.id} value={o.region.id}>{o.state.name} ({o.state.uf})</option>)}
        </select>
        {states.isError && <p className="mt-1 text-xs text-destructive">Não foi possível carregar os estados.</p>}
      </div>
      <div>
        <label htmlFor="photo-city" className="block text-sm font-medium text-foreground mb-2">Cidade{mark}</label>
        <select id="photo-city" className={selectClass} value={city} disabled={disabled || !current || cities.isLoading}
          onChange={(e) => onChange({ regionId, city: e.target.value })}>
          <option value="">{!current ? "Escolha o estado primeiro" : cities.isLoading ? "Carregando…" : "Escolha a cidade"}</option>
          {!cityKnown && <option value={city}>{city}</option>}
          {cityList.map((c) => <option key={c.code} value={c.name}>{c.name}</option>)}
        </select>
        {cities.isError && <p className="mt-1 text-xs text-destructive">Não foi possível carregar as cidades.</p>}
      </div>
    </>
  );
}
