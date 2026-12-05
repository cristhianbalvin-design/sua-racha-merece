import { Check } from "lucide-react";
import { pt } from "../i18n";
import { KIT_STAGES, KIT_STAGE_LABELS, kitStageState, type KitStage } from "../lib/kitTimeline";

export function KitTimeline({ stage }: { stage: KitStage }) {
  return (
    <section className="mb-6" aria-label={pt.kitTimeline.titulo}>
      <p className="buky-label text-[var(--buky-muted)]">{pt.kitTimeline.titulo}</p>
      <ol className="mt-3 flex gap-2 overflow-x-auto">
        {KIT_STAGES.map((item, index) => {
          const state = kitStageState(stage, index);
          return (
            <li key={item} aria-current={state === "current" ? "step" : undefined} className={`min-w-0 flex-1 text-center ${state === "current" ? "text-[var(--buky-neon)]" : state === "done" ? "text-white" : "text-[var(--buky-muted)] opacity-60"}`}>
              <span aria-hidden="true" className={`mx-auto flex h-7 w-7 items-center justify-center rounded-full border text-xs font-bold ${state === "current" || state === "done" ? "border-[var(--buky-neon)]" : "border-[#3a3a3a]"}`}>
                {state === "done" ? <Check size={16} /> : index + 1}
              </span>
              <span className="mt-1 block text-xs">{KIT_STAGE_LABELS[item]}</span>
              <span className="sr-only">{pt.kitTimeline.estados[state]}</span>
            </li>
          );
        })}
      </ol>
    </section>
  );
}
