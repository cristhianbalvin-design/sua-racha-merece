import { useMutation, useQuery, useQueryClient } from "@tanstack/react-query";
import { supabase } from "@/lib/supabase";

export type CouponKind = "physical" | "digital";
export type PartnerCoupon = {
  id: string; sponsor_id: string; sponsor_name: string; title: string;
  description: string; benefit: string; image_url: string; kind: CouponKind;
  city_code: number | null; stock: number | null; monthly_limit: number;
  code_hours: number | null; valid_from: string | null; valid_until: string | null;
  redeem_instructions: string; active: boolean; created_at: string;
  stock_left: number | null; downloads: number; redeemed: number;
};
export type CouponSave = Pick<PartnerCoupon, "sponsor_id" | "title" | "description" | "benefit" | "image_url" | "kind" | "city_code" | "stock" | "monthly_limit" | "code_hours" | "valid_from" | "valid_until" | "redeem_instructions" | "active"> & { id: string | null };

const key = ["admin-buky", "partner-coupons"] as const;
export async function listPartnerCoupons(): Promise<PartnerCoupon[]> {
  const { data, error } = await supabase.rpc("admin_buky_partner_coupons");
  if (error) throw error;
  return (data ?? []) as PartnerCoupon[];
}
export async function savePartnerCoupon(c: CouponSave): Promise<string> {
  const { data, error } = await supabase.rpc("admin_buky_partner_coupon_save", {
    p_id: c.id, p_sponsor_id: c.sponsor_id, p_title: c.title,
    p_description: c.description, p_benefit: c.benefit, p_image_url: c.image_url,
    p_kind: c.kind, p_city_code: c.kind === "physical" ? c.city_code : null,
    p_stock: c.stock, p_monthly_limit: c.monthly_limit, p_code_hours: c.code_hours,
    p_valid_from: c.valid_from, p_valid_until: c.valid_until,
    p_redeem_instructions: c.redeem_instructions, p_active: c.active,
  });
  if (error) throw error;
  return data as string;
}
export function usePartnerCoupons() {
  return useQuery({ queryKey: key, queryFn: listPartnerCoupons });
}
export function useSavePartnerCoupon() {
  const qc = useQueryClient();
  return useMutation({ mutationFn: savePartnerCoupon, onSuccess: () => qc.invalidateQueries({ queryKey: key }) });
}
