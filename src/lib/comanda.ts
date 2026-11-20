import { supabase } from "@/integrations/supabase/client";

/** The server locks the appointment and creates its header, items and status atomically. */
export async function ensureComandaForAppointment(opts: {
  establishment_id: string;
  appointment_id: string;
  client_id: string;
  service_id: string;
  professional_id?: string | null;
}): Promise<string> {
  const { data, error } = await supabase.rpc("ensure_appointment_comanda", {
    p_establishment: opts.establishment_id,
    p_appointment: opts.appointment_id,
  });
  if (error) throw error;
  if (!data) throw new Error("Não foi possível abrir a comanda. Tente novamente.");
  return data;
}

export async function recalcComandaTotals(comandaId: string) {
  const { data: items } = await supabase
    .from("comanda_items")
    .select("total")
    .eq("comanda_id", comandaId);
  const subtotal = (items ?? []).reduce((s: number, i: any) => s + Number(i.total ?? 0), 0);
  const { data: head } = await supabase
    .from("comandas")
    .select("discount")
    .eq("id", comandaId)
    .maybeSingle();
  const discount = Number(head?.discount ?? 0);
  const total = Math.max(0, subtotal - discount);
  await supabase.from("comandas").update({ subtotal, total }).eq("id", comandaId);
  return { subtotal, total };
}
