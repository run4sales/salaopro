export interface PackageItemDraft { service_id: string; quantity: number }
export interface PackageDraft {
  name: string;
  description: string;
  price: number;
  validity_days: number;
  status: 'active' | 'inactive';
  items: PackageItemDraft[];
}
export function packageValidationError(draft: PackageDraft): string | null {
  if (!draft.name.trim() || draft.name.trim().length > 120) return 'Informe um nome de até 120 caracteres.';
  if (!Number.isFinite(draft.price) || draft.price < 0) return 'Informe um preço válido.';
  if (!Number.isInteger(draft.validity_days) || draft.validity_days < 1) return 'Informe a validade em dias inteiros.';
  if (!draft.items.length || draft.items.length > 100) return 'Adicione de 1 a 100 itens.';
  if (draft.items.some(item => !item.service_id || !Number.isInteger(item.quantity) || item.quantity < 1 || item.quantity > 999)) return 'Informe quantidades inteiras entre 1 e 999.';
  if (new Set(draft.items.map(item => item.service_id)).size !== draft.items.length) return 'Cada item deve aparecer uma única vez.';
  return null;
}
export function packageRetailTotal(items: PackageItemDraft[], catalog: { id: string; price: number }[]) {
  return items.reduce((total, item) => total + Number(catalog.find(service => service.id === item.service_id)?.price ?? 0) * item.quantity, 0);
}