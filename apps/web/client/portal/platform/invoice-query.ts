/**
 * Requête de la liste des factures (R01-T05, #457). Pure et sans import : le relais et ses tests la relisent sans charger React.
 * Les bornes sont des jours civils inclus (`AAAA-MM-JJ`) ; une borne vide ne filtre pas, « ALL » non plus. La période suit le premier jour facturé.
 */
export type InvoiceQuery = {
  status: string; kind: string; sendStatus: string; settlement: string; overdue: boolean;
  clientId: string; periodFrom: string; periodTo: string; dueFrom: string; dueTo: string;
};

export const INVOICE_PAGE_SIZE = 25;
const day = /^\d{4}-\d{2}-\d{2}$/;

export function invoicesPath(filter: InvoiceQuery, offset = 0) {
  const query = new URLSearchParams({ limit: String(INVOICE_PAGE_SIZE) });
  if (offset > 0) query.set('offset', String(offset));
  for (const name of ['clientId', 'status', 'kind', 'sendStatus', 'settlement'] as const) if (filter[name] !== 'ALL') query.set(name, filter[name]);
  if (filter.overdue) query.set('overdue', 'true');
  // Une date incomplète n'est jamais envoyée : le relais la refuserait, et la liste resterait celle d'avant.
  const range = [['from', filter.periodFrom], ['to', filter.periodTo], ['dueFrom', filter.dueFrom], ['dueTo', filter.dueTo]] as const;
  for (const [name, value] of range) if (day.test(value)) query.set(name, value);
  return `platform/invoices?${query}`;
}
