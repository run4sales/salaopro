import { useEffect, useRef, useState } from 'react';
import { Navigate } from 'react-router-dom';
import { useQuery, useQueryClient } from '@tanstack/react-query';
import { Package, Plus, Pencil, Search, Trash2, Archive, RotateCcw } from 'lucide-react';
import { toast } from 'sonner';
import { useAuth } from '@/hooks/useAuth';
import { supabase } from '@/integrations/supabase/client';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Textarea } from '@/components/ui/textarea';
import { Badge } from '@/components/ui/badge';
import { Dialog, DialogContent, DialogHeader, DialogTitle, DialogDescription } from '@/components/ui/dialog';
import { Tabs, TabsList, TabsTrigger } from '@/components/ui/tabs';
import { fetchAllPages } from '@/lib/fetchAllPages';
import { packageValidationError, packageRetailTotal, type PackageDraft } from '@/lib/packageCatalog';
import { PackagePurchaseDialog } from '@/components/packages/PackagePurchaseDialog';
import { CustomerPackages } from '@/components/packages/CustomerPackages';
import { ClientCombobox } from '@/components/ClientCombobox';

type CatalogItem = { id: string; name: string; price: number; kind: string; active: boolean | null };
type PackageRow = { id: string; name: string; description: string | null; price: number; validity_days: number; status: string; service_package_items: { service_id: string; quantity: number }[] };
const emptyDraft = (): PackageDraft => ({ name: '', description: '', price: 0, validity_days: 90, status: 'active', items: [] });
const money = (value: number) => value.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

export default function Packages() {
  const { profile, establishmentRole, loading } = useAuth();
  const manager = establishmentRole === 'owner' || establishmentRole === 'admin';
  const qc = useQueryClient();
  const [filter, setFilter] = useState('active');
  const [search, setSearch] = useState('');
  const [open, setOpen] = useState(false);
  const [id, setId] = useState<string | null>(null);
  const [draft, setDraft] = useState<PackageDraft>(emptyDraft);
  const [itemSearch, setItemSearch] = useState('');
  const [busy, setBusy] = useState(false);
  const [view, setView] = useState('catalog');
  const [clientId, setClientId] = useState('');
  const [purchase, setPurchase] = useState<string | null>(null);
  const lock = useRef(false);
  useEffect(() => { document.title = 'Pacotes e combos | SalãoPro'; }, []);
  const catalog = useQuery({
    queryKey: ['package-catalog-items', profile?.id], enabled: manager && !!profile?.id,
    queryFn: () => fetchAllPages<CatalogItem>(async (from, to) => {
      if (!profile) return [];
      const { data, error } = await supabase.from('services').select('id,name,price,kind,active').eq('establishment_id', profile.id).order('id').range(from, to);
      if (error) throw error;
      return data ?? [];
    }),
  });
  const packages = useQuery({
    queryKey: ['service-packages', profile?.id], enabled: manager && !!profile?.id,
    queryFn: () => fetchAllPages<PackageRow>(async (from, to) => {
      if (!profile) return [];
      const { data, error } = await supabase.from('service_packages').select('id,name,description,price,validity_days,status,service_package_items(service_id,quantity)').eq('establishment_id', profile.id).order('created_at', { ascending: false }).order('id').range(from,to);
      if (error) throw error;
      return data ?? [];
    }),
  });
  const edit = (row?: PackageRow) => {
    setId(row?.id ?? null);
    setDraft(row ? { name: row.name, description: row.description ?? '', price: Number(row.price), validity_days: row.validity_days, status: row.status === 'inactive' ? 'inactive' : 'active', items: row.service_package_items.map(item => ({ ...item })) } : emptyDraft());
    setItemSearch(''); setOpen(true);
  };
  const persist = async (value: PackageDraft, packageId: string | null) => {
    if (!profile || lock.current) return;
    const invalid = packageValidationError(value);
    if (invalid) { toast.error(invalid); return; }
    lock.current = true; setBusy(true);
    try {
      const { error } = await supabase.rpc('save_service_package', { p_establishment: profile.id, p_name: value.name, p_description: value.description, p_price: value.price, p_validity_days: value.validity_days, p_items: value.items.map(item => ({ service_id: item.service_id, quantity: item.quantity })), p_package: packageId ?? undefined, p_status: value.status });
      if (error) throw error;
      await qc.invalidateQueries({ queryKey: ['service-packages', profile.id] });
      toast.success('Pacote salvo.'); setOpen(false);
    } catch (error) { toast.error(error instanceof Error ? error.message : (error as { message?: string }).message ?? 'Não foi possível salvar o pacote.'); }
    finally { lock.current = false; setBusy(false); }
  };
  if (loading) return <p className="p-6 text-muted-foreground">Carregando...</p>;
  if (!manager) return <Navigate to="/agenda" replace />;
  const allItems = catalog.data ?? [];
  const rows = (packages.data ?? []).filter(row => row.status === filter && `${row.name} ${row.description ?? ''}`.toLocaleLowerCase('pt-BR').includes(search.toLocaleLowerCase('pt-BR')));
  const retail = packageRetailTotal(draft.items, allItems);
  const matches = itemSearch.trim() ? allItems.filter(item => item.active && !draft.items.some(selected => selected.service_id === item.id) && item.name.toLocaleLowerCase('pt-BR').includes(itemSearch.toLocaleLowerCase('pt-BR'))).slice(0, 12) : [];
  return <main className="mx-auto max-w-6xl space-y-6 p-4 md:p-8">
    <header className="flex flex-wrap items-center justify-between gap-4"><h1 className="flex items-center gap-3 text-2xl font-bold"><Package className="h-6 w-6 text-primary" />Pacotes e combos</h1><Button onClick={() => edit()}><Plus className="mr-2 h-4 w-4" />Novo pacote</Button></header>
    <Tabs value={view} onValueChange={setView}><TabsList><TabsTrigger value="catalog">Catálogo</TabsTrigger><TabsTrigger value="clients">Pacotes de clientes</TabsTrigger></TabsList></Tabs>
    {view==='clients' ? <div className="space-y-5"><ClientCombobox establishmentId={profile?.id ?? ''} value={clientId} onChange={setClientId}/>{clientId&&<CustomerPackages key={clientId} establishmentId={profile?.id ?? ''} clientId={clientId}/>}</div> : <>
    <div className="flex flex-wrap items-center justify-between gap-3"><Tabs value={filter} onValueChange={setFilter}><TabsList><TabsTrigger value="active">Ativos</TabsTrigger><TabsTrigger value="inactive">Inativos</TabsTrigger></TabsList></Tabs><div className="relative w-full sm:w-72"><Search className="absolute left-3 top-3 h-4 w-4 text-muted-foreground" /><Input aria-label="Buscar pacotes" placeholder="Buscar pacotes" className="pl-9" value={search} onChange={e => setSearch(e.target.value)} /></div></div>
    {packages.isError || catalog.isError ? <div role="alert" className="space-y-3 text-destructive"><p>Não foi possível carregar os pacotes.</p><Button variant="outline" onClick={() => { void packages.refetch(); void catalog.refetch(); }}>Tentar novamente</Button></div> : packages.isLoading ? <p className="text-muted-foreground">Carregando pacotes...</p> : rows.length === 0 ? <div className="border-y py-12 text-center text-muted-foreground"><Package className="mx-auto mb-3 h-8 w-8" /><p>Nenhum pacote {filter === 'active' ? 'ativo' : 'inativo'} encontrado.</p></div> : <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-3">{rows.map(row => <article key={row.id} className="flex min-w-0 flex-col gap-4 rounded-lg border bg-card p-5 text-card-foreground">
      <div className="flex items-start justify-between gap-2"><h2 className="break-words text-lg font-semibold">{row.name}</h2><Badge variant="secondary" className="shrink-0">{row.validity_days} dias</Badge></div>
      {row.description && <p className="break-words text-sm text-muted-foreground">{row.description}</p>}
      <ul className="space-y-2 text-sm">{row.service_package_items.map(item => { const service = allItems.find(s => s.id === item.service_id); return <li key={item.service_id} className="flex justify-between gap-2"><span className="min-w-0 break-words">{service?.name ?? 'Item indisponível'}{service?.kind === 'product' && <span className="ml-1 text-muted-foreground">· produto</span>}</span><strong className="shrink-0">{item.quantity}×</strong></li>; })}</ul>
      <footer className="mt-auto flex items-center justify-between gap-2 border-t pt-4"><strong className="text-xl">{money(Number(row.price))}</strong><div className="flex gap-1">{row.status==='active'&&<Button size="sm" variant="outline" onClick={()=>setPurchase(row.id)}>Vender</Button>}<Button variant="ghost" size="icon" aria-label={`Editar ${row.name}`} title="Editar pacote" onClick={() => edit(row)}><Pencil className="h-4 w-4" /></Button><Button variant="ghost" size="icon" disabled={busy} aria-label={`${row.status === 'active' ? 'Inativar' : 'Reativar'} ${row.name}`} title={row.status === 'active' ? 'Inativar pacote' : 'Reativar pacote'} onClick={() => void persist({ name: row.name, description: row.description ?? '', price: Number(row.price), validity_days: row.validity_days, items: row.service_package_items, status: row.status === 'active' ? 'inactive' : 'active' }, row.id)}>{row.status === 'active' ? <Archive className="h-4 w-4" /> : <RotateCcw className="h-4 w-4" />}</Button></div></footer>
    </article>)}</div>}
    </>}
    {profile&&<PackagePurchaseDialog open={purchase!==null} onOpenChange={value=>{if(!value)setPurchase(null);}} establishmentId={profile.id} packageId={purchase??''}/>}
    <Dialog open={open} onOpenChange={value => { if (!busy) setOpen(value); }}><DialogContent className="max-h-[90svh] max-w-2xl overflow-y-auto"><DialogHeader><DialogTitle>{id ? 'Editar pacote' : 'Novo pacote'}</DialogTitle><DialogDescription>Serviços e produtos do combo</DialogDescription></DialogHeader>
      <form className="space-y-4" onSubmit={e => { e.preventDefault(); void persist(draft, id); }}>
        <div className="space-y-2"><Label htmlFor="package-name">Nome</Label><Input id="package-name" required maxLength={120} value={draft.name} onChange={e => setDraft({ ...draft, name: e.target.value })} /></div>
        <div className="space-y-2"><Label htmlFor="package-description">Descrição</Label><Textarea id="package-description" value={draft.description} onChange={e => setDraft({ ...draft, description: e.target.value })} /></div>
        <div className="grid grid-cols-2 gap-3"><div className="space-y-2"><Label htmlFor="package-price">Preço do pacote (R$)</Label><Input id="package-price" type="number" min="0" step="0.01" required value={draft.price} onChange={e => setDraft({ ...draft, price: Number(e.target.value) })} /></div><div className="space-y-2"><Label htmlFor="package-validity">Validade (dias)</Label><Input id="package-validity" type="number" min="1" step="1" required value={draft.validity_days} onChange={e => setDraft({ ...draft, validity_days: Number(e.target.value) })} /></div></div>
        <div className="space-y-2"><Label htmlFor="package-item-search">Adicionar serviço ou produto</Label><Input id="package-item-search" placeholder="Buscar pelo nome" value={itemSearch} onChange={e => setItemSearch(e.target.value)} />{matches.map(item => <Button type="button" key={item.id} variant="outline" className="h-auto w-full justify-between gap-2 whitespace-normal py-2 text-left" onClick={() => { setDraft({ ...draft, items: [...draft.items, { service_id: item.id, quantity: 1 }] }); setItemSearch(''); }}><span>{item.name} · {item.kind === 'product' ? 'Produto' : 'Serviço'}</span><Plus className="h-4 w-4 shrink-0" /></Button>)}{itemSearch && matches.length === 0 && <p className="text-sm text-muted-foreground">Nenhum item disponível encontrado.</p>}</div>
        <div className="divide-y">{draft.items.map(item => { const service = allItems.find(s => s.id === item.service_id); return <div key={item.service_id} className="flex items-center gap-3 py-3"><span className="min-w-0 flex-1 break-words text-sm">{service?.name ?? 'Item indisponível'}<span className="block text-xs text-muted-foreground">{money(Number(service?.price ?? 0))} avulso</span></span><Input className="w-20 shrink-0" aria-label={`Quantidade de ${service?.name ?? 'item'}`} type="number" min="1" max="999" step="1" value={item.quantity} onChange={e => setDraft({ ...draft, items: draft.items.map(selected => selected.service_id === item.service_id ? { ...selected, quantity: Number(e.target.value) } : selected) })} /><Button type="button" size="icon" variant="ghost" aria-label={`Remover ${service?.name ?? 'item'}`} onClick={() => setDraft({ ...draft, items: draft.items.filter(selected => selected.service_id !== item.service_id) })}><Trash2 className="h-4 w-4 text-destructive" /></Button></div>; })}</div>
        <div className="flex flex-wrap justify-between gap-2 border-y py-3 text-sm"><span>Avulso: {money(retail)}</span><strong>Pacote: {money(draft.price)}</strong>{retail > draft.price && <span className="text-primary">Economia: {money(retail - draft.price)}</span>}</div>
        <div className="flex justify-end gap-2"><Button type="button" variant="outline" disabled={busy} onClick={() => setOpen(false)}>Cancelar</Button><Button type="submit" disabled={busy || catalog.isLoading || catalog.isError}>{busy ? 'Salvando...' : 'Salvar pacote'}</Button></div>
      </form>
    </DialogContent></Dialog>
  </main>;
}