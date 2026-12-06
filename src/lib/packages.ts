import { supabase } from '@/integrations/supabase/client';
import { fetchAllPages } from '@/lib/fetchAllPages';
import type { QueryClient } from '@tanstack/react-query';
export const packageMoney = (value: unknown) => Number(value ?? 0).toLocaleString('pt-BR', {style:'currency',currency:'BRL'});
export const packageDate = (value: string) => new Date(value).toLocaleString('pt-BR');
export async function fetchCustomerPackages(establishmentId: string, clientId: string) {
 return fetchAllPages(async (from,to) => {
  const {data,error}=await supabase.from('customer_packages').select('id,name_snapshot,amount_paid,purchased_at,starts_at,expires_at,status,request_id,service_packages(name),customer_package_credits(id,service_id,contracted,used,name_snapshot,kind_snapshot,unit_price_snapshot,services(name,kind,price))').eq('establishment_id',establishmentId).eq('client_id',clientId).order('purchased_at',{ascending:false}).order('id').range(from,to);
  if(error) throw error; return data ?? [];
 });
}
export type PurchasedPackage = Awaited<ReturnType<typeof fetchCustomerPackages>>[number];
export type PackageCredit = PurchasedPackage['customer_package_credits'][number];
export function packageAvailable(pack: {status:string;starts_at:string;expires_at:string},now=new Date()) {
 return pack.status==='active' && new Date(pack.starts_at)<=now && now<new Date(pack.expires_at);
}
export async function refreshPackages(qc:QueryClient) { await qc.invalidateQueries(); }
export function packageError(error:unknown) {return error instanceof Error ? error.message : (error as {message?:string})?.message ?? 'Não foi possível concluir a operação.';}
