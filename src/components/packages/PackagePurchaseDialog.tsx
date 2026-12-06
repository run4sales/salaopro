import {useEffect,useRef,useState} from 'react';
import {useQuery,useQueryClient} from '@tanstack/react-query';
import {toast} from 'sonner';
import {supabase} from '@/integrations/supabase/client';
import {Button} from '@/components/ui/button';
import {Input} from '@/components/ui/input';
import {Label} from '@/components/ui/label';
import {Select,SelectContent,SelectItem,SelectTrigger,SelectValue} from '@/components/ui/select';
import {Dialog,DialogContent,DialogHeader,DialogTitle,DialogDescription} from '@/components/ui/dialog';
import {ClientCombobox} from '@/components/ClientCombobox';
import {fetchAllPages} from '@/lib/fetchAllPages';
import {packageError,packageMoney,refreshPackages} from '@/lib/packages';
export function PackagePurchaseDialog({open,onOpenChange,establishmentId,packageId='',clientId=''}:{open:boolean;onOpenChange:(value:boolean)=>void;establishmentId:string;packageId?:string;clientId?:string}) {
 const qc=useQueryClient();const [selected,setSelected]=useState(packageId);const [client,setClient]=useState(clientId);const [professional,setProfessional]=useState('');const [amount,setAmount]=useState('');const [method,setMethod]=useState('Pix');const [busy,setBusy]=useState(false);const lock=useRef(false);const request=useRef(crypto.randomUUID());
 const packages=useQuery({queryKey:['package-purchase-catalog',establishmentId],enabled:open,queryFn:()=>fetchAllPages(async(from,to)=>{const {data,error}=await supabase.from('service_packages').select('id,name,price,validity_days,service_package_items(quantity,services(name))').eq('establishment_id',establishmentId).eq('status','active').order('name').order('id').range(from,to);if(error)throw error;return data??[];})});
 const professionals=useQuery({queryKey:['package-professionals',establishmentId],enabled:open,queryFn:async()=>{const {data,error}=await supabase.from('professionals').select('id,name').eq('establishment_id',establishmentId).eq('active',true).order('name');if(error)throw error;return data??[];}});
 useEffect(()=>{if(open){setSelected(packageId);setClient(clientId);setProfessional('');setAmount('');request.current=crypto.randomUUID();}},[open,packageId,clientId]);
 const row=packages.data?.find(pack=>pack.id===selected);const price=amount===''?Number(row?.price??0):Number(amount);
 async function purchase(){if(lock.current||!row||!client||!professional)return;lock.current=true;setBusy(true);try{const {error}=await supabase.rpc('purchase_service_package',{p_package:row.id,p_client:client,p_professional:professional,p_amount:price,p_method:method,p_request:request.current});if(error)throw error;await refreshPackages(qc);toast.success('Pacote vendido e saldo disponível para o cliente.');onOpenChange(false);}catch(error){toast.error(packageError(error));}finally{lock.current=false;setBusy(false);}}
 return <Dialog open={open} onOpenChange={value=>{if(!busy)onOpenChange(value);}}><DialogContent className="max-h-[90svh] max-w-lg overflow-y-auto"><DialogHeader><DialogTitle>Vender pacote</DialogTitle><DialogDescription>Compra avulsa de combo</DialogDescription></DialogHeader><div className="space-y-4">
  {packages.isError||professionals.isError?<p role="alert" className="text-destructive">Não foi possível carregar os pacotes ou profissionais.</p>:<>
   <div className="space-y-2"><Label>Pacote</Label><Select value={selected} disabled={busy} onValueChange={value=>{setSelected(value);setAmount('');}}><SelectTrigger><SelectValue placeholder="Selecionar pacote"/></SelectTrigger><SelectContent>{packages.data?.map(pack=><SelectItem key={pack.id} value={pack.id}>{pack.name}</SelectItem>)}</SelectContent></Select></div>
   {row&&<div className="border-y py-3 text-sm"><ul className="space-y-1">{row.service_package_items.map((item,index)=><li key={index}>{item.quantity}× {item.services?.name??'Item'}</li>)}</ul><p className="mt-2 text-muted-foreground">Validade: {row.validity_days} dias</p></div>}
   <div className="space-y-2"><Label>Cliente</Label><ClientCombobox establishmentId={establishmentId} value={client} onChange={value=>{if(!busy)setClient(value);}}/></div>
   <div className="space-y-2"><Label>Profissional responsável pela venda</Label><Select value={professional} disabled={busy} onValueChange={setProfessional}><SelectTrigger><SelectValue placeholder="Selecionar profissional"/></SelectTrigger><SelectContent>{professionals.data?.map(prof=><SelectItem key={prof.id} value={prof.id}>{prof.name}</SelectItem>)}</SelectContent></Select></div>
   <div className="space-y-2"><Label htmlFor="purchase-package-amount">Valor recebido (R$)</Label><Input id="purchase-package-amount" type="number" min="0" step="0.01" disabled={busy} value={amount===''?row?.price??'':amount} onChange={e=>setAmount(e.target.value)}/></div>
   <div className="space-y-2"><Label>Pagamento</Label><Select value={method} disabled={busy} onValueChange={setMethod}><SelectTrigger><SelectValue/></SelectTrigger><SelectContent>{['Pix','Dinheiro','Transferência','Débito','Crédito'].map(value=><SelectItem key={value} value={value}>{value}</SelectItem>)}</SelectContent></Select></div>
   <div className="flex justify-between border-t pt-3 font-semibold"><span>Total recebido</span><span>{packageMoney(price)}</span></div>
   <Button className="w-full" disabled={busy||!row||!client||!professional||!Number.isFinite(price)||price<0} onClick={()=>void purchase()}>{busy?'Registrando...':'Confirmar venda do pacote'}</Button>
  </>}
 </div></DialogContent></Dialog>;
}
