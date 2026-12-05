import { useState } from "react";
import { useQuery } from "@tanstack/react-query";
import { Plus, Save } from "lucide-react";
import { toast } from "sonner";
import { listSponsors } from "./adminApi";
import { useAllCities } from "../lib/hooks";
import { AdminCityPicker, Badge, btnGhost, btnPrimary, card, Field, inputCls } from "./ui";
import { usePartnerCoupons, useSavePartnerCoupon, type PartnerCoupon } from "./partnerCouponsApi";
import { couponDraft, couponError, couponInput, emptyCoupon, validateCoupon, type CouponDraft } from "./partnerCouponForm";

const dateLabel = (date: string | null) => date ? date.slice(0, 10).split("-").reverse().join("/") : "—";

export default function AdminCuponsParceiros() {
  const coupons = usePartnerCoupons();
  const save = useSavePartnerCoupon();
  const sponsors = useQuery({ queryKey: ["admin-buky", "sponsors"], queryFn: listSponsors });
  const cities = useAllCities();
  const [draft, setDraft] = useState<CouponDraft | null>(null);
  const [kind, setKind] = useState("all");
  const [status, setStatus] = useState("all");
  const filtered = (coupons.data ?? []).filter((c) => (kind === "all" || c.kind === kind) && (status === "all" || c.active === (status === "active")));
  const city = cities.data?.find((c) => c.code === draft?.city_code) ?? null;

  const submit = async () => {
    if (!draft) return;
    const error = validateCoupon(draft);
    if (error) return toast.error(error);
    try {
      await save.mutateAsync(couponInput(draft));
      toast.success("Cupom salvo.");
      setDraft(null);
    } catch (e) { toast.error(couponError(e)); }
  };
  const toggle = async (coupon: PartnerCoupon) => {
    try {
      await save.mutateAsync({ ...coupon, active: !coupon.active });
      toast.success(coupon.active ? "Cupom pausado." : "Cupom ativado.");
      setDraft((current) => current?.id === coupon.id ? { ...current, active: !coupon.active } : current);
    } catch (e) { toast.error(couponError(e)); }
  };

  return <div>
    <div className="mb-4 flex justify-end"><button type="button" className={btnPrimary} onClick={() => setDraft(emptyCoupon())}><Plus size={14} /> NOVO CUPOM</button></div>
    {draft && <div className={`${card} mb-4 grid gap-3 p-4 md:grid-cols-4`}>
      <h2 className="font-bold md:col-span-4">{draft.id ? "Editar cupom" : "Novo cupom"}</h2>
      <Field label="Parceiro"><select className={inputCls} value={draft.sponsor_id} onChange={(e) => setDraft({ ...draft, sponsor_id: e.target.value })}>
        <option value="">Selecione</option>
        {sponsors.data?.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
      </select></Field>
      <Field label="Título"><input className={inputCls} value={draft.title} onChange={(e) => setDraft({ ...draft, title: e.target.value })} /></Field>
      <Field label="Tipo"><select className={inputCls} value={draft.kind} onChange={(e) => setDraft({ ...draft, kind: e.target.value as CouponDraft["kind"] })}><option value="physical">Físico</option><option value="digital">Digital</option></select></Field>
      {draft.kind === "physical" && <div><span className="mb-1 block text-xs font-bold text-muted-foreground">Cidade</span><AdminCityPicker value={city} onChange={(c) => setDraft({ ...draft, city_code: c?.code ?? null })} />{draft.city_code && !city && <p className="text-xs text-muted-foreground">Cidade: {draft.city_code}{cities.isLoading ? " ? carregando?" : ""}</p>}{cities.isError && <p className="text-xs text-destructive">Não foi possível carregar as cidades.</p>}</div>}
      <Field label="Descri??o"><textarea className={inputCls} value={draft.description} onChange={(e) => setDraft({ ...draft, description: e.target.value })} /></Field>
      <Field label="Benefício"><input className={inputCls} value={draft.benefit} onChange={(e) => setDraft({ ...draft, benefit: e.target.value })} /></Field>
      <Field label="URL da imagem"><input className={inputCls} value={draft.image_url} onChange={(e) => setDraft({ ...draft, image_url: e.target.value })} /></Field>
      <Field label="Instru??es de resgate"><textarea className={inputCls} value={draft.redeem_instructions} onChange={(e) => setDraft({ ...draft, redeem_instructions: e.target.value })} /></Field>
      <Field label="Estoque" hint="Em branco: ilimitado"><input className={inputCls} type="number" min="0" step="1" value={draft.stock} onChange={(e) => setDraft({ ...draft, stock: e.target.value })} /></Field>
      <Field label="Limite mensal" hint="De 1 a 31"><input className={inputCls} type="number" min="1" max="31" step="1" value={draft.monthly_limit} onChange={(e) => setDraft({ ...draft, monthly_limit: e.target.value })} /></Field>
      <Field label="Validade do código (horas)" hint="De 1 a 720; em branco: valor global"><input className={inputCls} type="number" min="1" max="720" step="1" value={draft.code_hours} onChange={(e) => setDraft({ ...draft, code_hours: e.target.value })} /></Field>
      <Field label="Válido a partir de"><input className={inputCls} type="date" value={draft.valid_from} onChange={(e) => setDraft({ ...draft, valid_from: e.target.value })} /></Field>
      <Field label="Válido até"><input className={inputCls} type="date" value={draft.valid_until} onChange={(e) => setDraft({ ...draft, valid_until: e.target.value })} /></Field>
      <label className="flex items-center gap-2 text-sm md:col-span-4"><input type="checkbox" checked={draft.active} onChange={(e) => setDraft({ ...draft, active: e.target.checked })} /> Ativo</label>
      {sponsors.isError && <p className="text-sm text-destructive md:col-span-4">Não foi possível carregar os parceiros.</p>}
      {sponsors.isLoading && <p className="text-sm text-muted-foreground md:col-span-4">Carregando parceiros…</p>}
      <div className="flex gap-2 md:col-span-4"><button type="button" className={btnPrimary} disabled={save.isPending} onClick={() => void submit()}><Save size={14} /> SALVAR</button><button type="button" className={btnGhost} disabled={save.isPending} onClick={() => setDraft(null)}>CANCELAR</button></div>
    </div>}
    <div className="mb-4 flex flex-wrap gap-2">
      <label className="text-sm">Tipo<select aria-label="Filtrar por tipo" className={inputCls} value={kind} onChange={(e) => setKind(e.target.value)}><option value="all">Todos</option><option value="physical">Físico</option><option value="digital">Digital</option></select></label>
      <label className="text-sm">Estado<select aria-label="Filtrar por estado" className={inputCls} value={status} onChange={(e) => setStatus(e.target.value)}><option value="all">Todos</option><option value="active">Ativos</option><option value="paused">Pausados</option></select></label>
    </div>
    <div className={`${card} overflow-hidden`}>
      {coupons.isLoading ? <p className="py-8 text-center text-sm text-muted-foreground">Carregando…</p> : coupons.isError ? <p className="py-8 text-center text-sm text-destructive">{couponError(coupons.error)}</p> : filtered.length === 0 ? <p className="py-8 text-center text-sm text-muted-foreground">{coupons.data?.length ? "Nenhum cupom encontrado para estes filtros." : "Nenhum cupom cadastrado."}</p> : <div className="divide-y divide-border">{filtered.map((c) => <div key={c.id} className="flex flex-wrap items-center gap-3 px-4 py-3 text-sm">
        <div className="min-w-0 flex-1"><p className="font-bold">{c.sponsor_name} · {c.title}</p><p className="text-[11px] text-muted-foreground">{c.kind === "physical" ? "Físico" : "Digital"} · Cidade: {c.city_code == null ? "—" : cities.data?.find((city) => city.code === c.city_code)?.name ?? String(c.city_code)} · Estoque restante/total: {c.stock == null ? "Ilimitado" : `${c.stock_left ?? "—"} / ${c.stock}`} · Limite mensal: {c.monthly_limit}</p><p className="text-[11px] text-muted-foreground">Vigência: {dateLabel(c.valid_from)} até {dateLabel(c.valid_until)} · Downloads: {c.downloads} · Resgatados: {c.redeemed}</p></div>
        <Badge tone={c.active ? "green" : "muted"}>{c.active ? "ativo" : "pausado"}</Badge><button type="button" className={btnGhost} disabled={save.isPending} onClick={() => void toggle(c)}>{c.active ? "PAUSAR" : "ATIVAR"}</button><button type="button" className={btnGhost} onClick={() => setDraft(couponDraft(c))}>EDITAR</button>
      </div>)}</div>}
    </div>
  </div>;
}
