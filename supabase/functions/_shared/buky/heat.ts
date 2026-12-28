/** Grid in degrees: floor(longitude / 0.0003), floor(latitude / 0.0003).
 * A cell is approximately 33 m north-south; longitude width varies with latitude.
 * Only fixes accurate to 25 m or better are included. */
export const HEAT_CELL_DEGREES = 0.0003;
export const HEAT_MAX_ACCURACY_M = 25;
export type HeatFix = { lat: number; lon: number; acc: number };
export type HeatCell = { x: number; y: number; hits: number };
/** Metros que se omiten al inicio y al final de cada recorrido (suele ser la casa del atleta). */
export const HEAT_TRIM_M = 200;
function trimEnds(points: HeatFix[], trimM: number): HeatFix[] {
  if (trimM <= 0 || points.length === 0) return points;
  const first = points[0], last = points[points.length - 1];
  const far = (a: HeatFix, b: HeatFix) =>
    Math.hypot((a.lat - b.lat) * 111_000, (a.lon - b.lon) * 111_000 * Math.cos(a.lat * Math.PI / 180)) > trimM;
  return points.filter((p) => far(p, first) && far(p, last));
}
export function trackToHeatCells(points: HeatFix[], trimM = HEAT_TRIM_M): HeatCell[] {
  const cells = new Map<string, HeatCell>();
  const usable = points.filter((p) => Number.isFinite(p.lat) && Number.isFinite(p.lon) && p.acc <= HEAT_MAX_ACCURACY_M);
  for (const p of trimEnds(usable, trimM)) {
    if (
      !Number.isFinite(p.lat) || !Number.isFinite(p.lon) ||
      !Number.isFinite(p.acc) || p.acc < 0 || p.acc > HEAT_MAX_ACCURACY_M ||
      Math.abs(p.lat) > 90 || Math.abs(p.lon) > 180
    ) continue;
    const x = Math.floor(p.lon / HEAT_CELL_DEGREES),
      y = Math.floor(p.lat / HEAT_CELL_DEGREES);
    const key = `${x},${y}`;
    const cell = cells.get(key);
    if (cell) cell.hits++;
    else cells.set(key, { x, y, hits: 1 });
  }
  return [...cells.values()];
}
