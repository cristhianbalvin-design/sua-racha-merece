import { Globe, MapPin } from "lucide-react";
import { pt } from "../i18n";
import { useBukyProfile, useCity, usePartners } from "../lib/hooks";
import type { PartnerItem } from "../lib/partners";

const t = pt.parceiros;

function Group({ kind, title, sub, items, empty }: { kind: "physical" | "digital"; title: string; sub: string; items: PartnerItem[]; empty: string }) {
  const Icon = kind === "physical" ? MapPin : Globe;
  return (
    <section aria-label={title} className="mt-5 first:mt-0">
      <div className="flex items-baseline justify-between gap-3">
        <h3 className="flex items-center gap-2 text-[15px] font-semibold text-white">
          <Icon size={16} className="text-[var(--buky-neon)]" /> {title}
        </h3>
        <span className="truncate text-xs text-[var(--buky-muted)]">{sub}</span>
      </div>
      {items.length === 0 ? (
        <p className="py-3 text-[13px] text-[var(--buky-muted)]">{empty}</p>
      ) : (
        <ul className="mt-1">
          {items.map((p) => (
            <li key={p.id} className="buky-row flex items-center gap-3 py-2.5">
              {p.logoUrl ? (
                <img src={p.logoUrl} alt="" loading="lazy" className="h-9 w-9 shrink-0 rounded-full bg-[#1a1a1a] object-cover" />
              ) : (
                <span aria-hidden className="flex h-9 w-9 shrink-0 items-center justify-center rounded-full bg-[#1f1f1f] font-semibold">{p.name.charAt(0)}</span>
              )}
              <span className="min-w-0 flex-1">
                <span className="block truncate text-[15px] font-semibold text-white">{p.name}</span>
                {p.benefit && <span className="block truncate text-[13px] text-[var(--buky-neon)]">{p.benefit}</span>}
              </span>
              <span className="shrink-0 rounded-full border border-[var(--buky-line)] px-2.5 py-1 text-[11px] font-semibold text-[var(--buky-muted)]">
                {kind === "physical" ? t.tagFisico : t.tagDigital}
              </span>
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

/** Parceiros al iniciar una ruta: físicos de la ciudad de registro y digitales de todo Brasil. */
export default function PartnersSection() {
  const { data, isLoading, isError, hasCity } = usePartners();
  const { data: profile } = useBukyProfile();
  const { data: city } = useCity(profile?.city_code);
  if (isLoading) return <p className="py-3 text-sm text-[var(--buky-muted)]" role="status">{pt.comum.carregando}</p>;
  if (isError) return <p className="py-3 text-sm text-[var(--buky-muted)]">{t.erro}</p>;
  if (!data) return null;
  return (
    <div>
      <Group kind="physical" title={t.fisicos} sub={t.fisicosSub(city?.name ?? "")} items={data.physical} empty={hasCity ? t.semFisicos : t.semCidade} />
      <Group kind="digital" title={t.digitais} sub={t.digitaisSub} items={data.digital} empty={t.semDigitais} />
    </div>
  );
}
