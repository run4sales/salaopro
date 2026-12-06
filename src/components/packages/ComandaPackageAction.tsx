import {useRef,useState} from 'react';
import {useQuery,useQueryClient} from '@tanstack/react-query';
import {toast} from 'sonner';
import {useAuth} from '@/hooks/useAuth';
import {supabase} from '@/integrations/supabase/client';
import {Button} from '@/components/ui/button';
import {Select,SelectContent,SelectItem,SelectTrigger,SelectValue} from '@/components/ui/select';
import {fetchCustomerPackages,packageAvailable,packageError,refreshPackages} from '@/lib/packages';
export function ComandaPackageAction({establishmentId,clientId,item,onChanged}:{establishmentId:string;clientId:string;item:{id:string;service_id:string|null;professional_id:string|null;payment_source:string;benefit_consumption_id:string|null;qty:number};onChanged:()=>void}) {
 const {establishmentRole}=useAuth();const manager=establishmentRole==='owner'||establishmentRole==='admin';const qc=useQueryClient();const [selected,setSelected]=useState('');const [busy,setBusy]=useState(false);const lock=useRef(false);const request=useRef(crypto.randomUUID());
 const packs=useQuery({queryKey:['customer-packages',establishmentId,clientId],enabled:manager&&!!clientId,queryFn:()=>fetchCustomerPackages(establishmentId,clientId)});
 if(!manager)return null;
 const choices=(packs.data??[]).filter(pack=>pack.request_id&&packageAvailable(pack)).flatMap(pack=>pack.customer_package_credits.filter(credit=>credit.service_id===item.service_id&&credit.used<credit.contracted).map(credit=>({id:credit.id,label:`${pack.name_snapshot??pack.service_packages?.name} · ${credit.contracted-credit.used} disponíveis`})));
 async function apply(){if(lock.current)return;lock.current=true;setBusy(true);try{const {error}=item.benefit_consumption_id?await supabase.rpc('reverse_package_consumption',{p_consumption:item.benefit_consumption_id,p_reason:'Estorno na comanda'}):await supabase.rpc('redeem_package_credit',{p_credit:selected,p_professional:item.professional_id??'',p_request:request.current,p_item:item.id});if(error)throw error;await refreshPackages(qc);request.current=crypto.randomUUID();setSelected('');onChanged();}catch(error){toast.error(packageError(error));}finally{lock.current=false;setBusy(false);}}
 if(item.payment_source==='package')return <div className="flex items-center justify-between gap-2 text-sm"><span className="text-primary">Coberto pelo pacote</span><Button size="sm" variant="outline" disabled={busy} onClick={()=>void apply()}>Estornar consumo</Button></div>;
 if(packs.isError)return <p className="text-xs text-destructive">Não foi possível consultar pacotes.</p>;
 if(!choices.length||item.qty!==1)return null;
 return <div className="flex flex-col gap-2"><Select value={selected} disabled={busy} onValueChange={setSelected}><SelectTrigger><SelectValue placeholder="Selecionar pacote do cliente"/></SelectTrigger><SelectContent>{choices.map(choice=><SelectItem key={choice.id} value={choice.id}>{choice.label}</SelectItem>)}</SelectContent></Select><Button size="sm" variant="outline" disabled={busy||!selected||!item.professional_id} onClick={()=>void apply()}>{busy?'Registrando...':'Usar pacote'}</Button></div>;
}
