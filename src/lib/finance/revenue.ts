import { supabase } from "@/integrations/supabase/client";
import { loadClientNames } from "../clientLookup";
import { fetchReceivables, fetchReceipts } from "../receivables";
import {
  asNumber,
  buildCommissionEntries,
  round2,
  type CommissionEntry,
  type PeriodRange,
  type SaleLike,
  type SaleProfessionalLike,
} from "./revenueRules";

export * from "./revenueRules";

export async function fetchClientNames(establishmentId: string, clientIds: (string | null | undefined)[]) {
  return loadClientNames(clientIds, async (ids) => {
    const { data, error } = await supabase.from("clients").select("id, name")
      .eq("establishment_id", establishmentId).in("id", ids);
    if (error) throw error;
    return data ?? [];
  });
}

const SALE_COLUMNS =
  "id, client_id, service_id, professional_id, appointment_id, amount, gross_amount, net_amount, paid_now, credit_used, fee_amount, payment_method, installments, notes, sale_date, deferred_amount, receivable_id, commission_base_amount";

export type FinanceSale = SaleLike & {
  receivable_id?: string | null;
  service_id: string | null;
  professional_id: string | null;
  appointment_id: string | null;
  payment_method: string | null;
  installments: number | null;
  notes: string | null;
  sale_date: string;
};

/**
 * Fonte única das vendas realizadas do período.
 * Filtros oficiais: tenant + `deleted_at IS NULL` + intervalo semiaberto de datas.
 */
export async function fetchRealizedSales(
  establishmentId: string,
  range: PeriodRange,
  includeReceipts = true,
): Promise<FinanceSale[]> {
  const rows: FinanceSale[] = [];
  for (let offset = 0; ; offset += 1000) {
    const { data, error } = await supabase
      .from("sales")
      .select(SALE_COLUMNS)
      .eq("establishment_id", establishmentId)
      .is("deleted_at", null)
      .gte("sale_date", range.startISO)
      .lt("sale_date", range.endExclusiveISO)
      .order("sale_date", { ascending: false })
      .order("id", { ascending: false })
      .range(offset, offset + 999);
    if (error) throw error;
    rows.push(...((data ?? []) as unknown as FinanceSale[]));
    if (!data || data.length < 1000) break;
  }
  if (!includeReceipts) return rows;
  const [accounts, payments] = await Promise.all([fetchReceivables(establishmentId), fetchReceipts(establishmentId)]);
  const accountMap = new Map(accounts.map(a => [a.id, a]));
  for (const payment of payments) {
    const date = `${payment.payment_date}T00:00:00-03:00`;
    if (new Date(date) < new Date(range.startISO) || new Date(date) >= new Date(range.endExclusiveISO)) continue;
    const account = accountMap.get(payment.receivable_id);
    if (!account) continue;
    rows.push({ id: payment.id, receipt_id: payment.id, amount: payment.amount, gross_amount: payment.amount, net_amount: payment.amount, paid_now: payment.amount, credit_used: 0, fee_amount: 0, deferred_amount: 0, client_id: account.client_id, service_id: account.service_id, professional_id: account.professional_id, appointment_id: null, payment_method: payment.payment_method, installments: null, notes: account.description, sale_date: date });
  }
  return rows.sort((a,b) => b.sale_date.localeCompare(a.sale_date));
}

async function fetchSaleProfessionals(saleIds: string[]): Promise<SaleProfessionalLike[]> {
  if (saleIds.length === 0) return [];
  const chunkSize = 200;
  const rows: SaleProfessionalLike[] = [];
  for (let index = 0; index < saleIds.length; index += chunkSize) {
    const { data, error } = await supabase
      .from("sale_professionals")
      .select("sale_id, professional_id, role, commission_percentage, commission_amount")
      .in("sale_id", saleIds.slice(index, index + chunkSize));
    if (error) throw error;
    rows.push(...((data ?? []) as SaleProfessionalLike[]));
  }
  return rows;
}

export type CommissionReportRow = CommissionEntry & {
  professional: string;
  client: string;
  service: string;
  serviceId: string;
  kind: string;
  paymentMethod: string;
  saleStatus: string;
  paymentStatus: string;
  notes: string;
};

export type CommissionReport = {
  rows: CommissionReportRow[];
  professionals: { id: string; name: string }[];
  services: { id: string; name: string }[];
  sales: FinanceSale[];
};

/**
 * Comissões do período, derivadas exatamente das mesmas vendas usadas nos
 * relatórios de faturamento (mesma fonte, mesmos filtros, mesmo período).
 */
export async function fetchCommissionReport(
  establishmentId: string,
  range: PeriodRange,
): Promise<CommissionReport> {
  const sales = await fetchRealizedSales(establishmentId, range, false);
  const saleIds = sales.map((sale) => sale.id);
  const clientIds = Array.from(new Set(sales.map((s) => s.client_id).filter(Boolean))) as string[];

  const [links, professionalsRes, servicesRes, clientsRes] = await Promise.all([
    fetchSaleProfessionals(saleIds),
    supabase.from("professionals").select("id, name").eq("establishment_id", establishmentId),
    supabase.from("services").select("id, name, kind").eq("establishment_id", establishmentId),
    fetchClientNames(establishmentId, clientIds),
  ]);
  if (professionalsRes.error) throw professionalsRes.error;
  if (servicesRes.error) throw servicesRes.error;

  const professionals = new Map(
    ((professionalsRes.data ?? []) as { id: string; name: string | null }[]).map((p) => [p.id, p.name ?? "—"]),
  );
  const services = new Map(
    ((servicesRes.data ?? []) as { id: string; name: string | null; kind: string | null }[]).map((s) => [
      s.id,
      { name: s.name ?? "—", kind: s.kind ?? "service" },
    ]),
  );
  const clients = new Map(
    clientsRes.map((c) => [c.id, c.name ?? "Cliente não informado"]),
  );
  const saleById = new Map(sales.map((sale) => [sale.id, sale]));

  const rows: CommissionReportRow[] = buildCommissionEntries(sales, links).map((entry) => {
    const sale = saleById.get(entry.saleId) as FinanceSale;
    const service = sale.service_id ? services.get(sale.service_id) : undefined;
    const cashReceived = sale.paid_now ?? null;
    return {
      ...entry,
      professional: professionals.get(entry.professionalId) ?? "—",
      client: sale.client_id ? clients.get(sale.client_id) ?? "Cliente não informado" : "Cliente não informado",
      service: service?.name ?? "—",
      serviceId: sale.service_id ?? "",
      kind: service?.kind === "product" ? "Produto" : "Serviço",
      paymentMethod: sale.payment_method ?? "—",
      saleStatus: "Finalizada",
      paymentStatus: sale.payment_method === "Pacote" ? "Consumo de pacote" : cashReceived !== null && Number(cashReceived) === 0 ? "Pago com crédito" : "Recebido",
      notes: sale.notes ?? "—",
    };
  });

  return {
    rows,
    professionals: Array.from(professionals.entries()).map(([id, name]) => ({ id, name })),
    services: Array.from(services.entries()).map(([id, value]) => ({ id, name: value.name })),
    sales,
  };
}

export type FinanceExpense = {
  id: string;
  description: string | null;
  amount: number | null;
  category: string | null;
  expense_date: string | null;
  due_date: string | null;
  status: string | null;
  notes: string | null;
};

function toLocalYmd(date: Date): string {
  const year = date.getFullYear();
  const month = String(date.getMonth() + 1).padStart(2, "0");
  const day = String(date.getDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
}

/**
 * Fonte única das despesas do período.
 * Filtros oficiais: tenant + `deleted_at IS NULL` + DATA DE VENCIMENTO
 * (`due_date`, a data financeira do lançamento) dentro do período — nunca a
 * data de criação. Isso mantém despesas recorrentes no mês correto.
 */
export async function fetchPeriodExpenses(
  establishmentId: string,
  start: Date,
  end: Date,
): Promise<FinanceExpense[]> {
  const { data, error } = await supabase
    .from("expenses")
    .select("id, description, amount, category, expense_date, due_date, status, notes")
    .eq("establishment_id", establishmentId)
    .is("deleted_at", null)
    .gte("due_date", toLocalYmd(start))
    .lte("due_date", toLocalYmd(end))
    .order("due_date", { ascending: false });
  if (error) throw error;
  return (data ?? []) as unknown as FinanceExpense[];
}

export function sumExpenses(expenses: FinanceExpense[]): number {
  return round2(expenses.reduce((total, expense) => total + asNumber(expense.amount), 0));
}
