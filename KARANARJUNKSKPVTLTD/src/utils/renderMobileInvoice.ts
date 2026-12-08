import type { InvoiceDesign } from '../types/invoiceDesign';
import type { InvoiceTemplateBranding } from '../types/invoiceTemplate';
import { renderInvoiceHtml } from './renderInvoice';

/** Mobile prints on A4, including when a saved web invoice references an A5 design. */
export function renderMobileInvoice(
    order: Parameters<typeof renderInvoiceHtml>[0],
    branding: Partial<InvoiceTemplateBranding> | null,
    design: InvoiceDesign,
): string {
    return renderInvoiceHtml(order, branding, { ...design, paper: 'A4' });
}
