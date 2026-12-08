import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { describe, expect, it } from 'vitest';
import { getDefaultInvoiceDesign } from '../config/invoiceFieldRegistry';
import { renderInvoiceHtml } from './renderInvoice';
import type { renderMobileInvoice } from './renderMobileInvoice';

const bundle = readFileSync(new URL('../../krishidukan_erp_app/assets/invoice/renderer.js', import.meta.url), 'utf8');
const context = {} as { ErpInvoice: { renderMobileInvoice: typeof renderMobileInvoice } };
runInNewContext(bundle, context);

const order = {
    invoiceType: 'B2B_GST',
    orderNumber: 'B2B-0007',
    lineItems: [{ itemDescription: 'Fertilizer', batchNo: 'A-10', discountPct: 12, grossAmount: 1234.56 }],
    netAmount: 1234.56,
};

describe('mobile published B2B invoices', () => {
    it('uses the same published A4 HTML as the web for different businesses', () => {
        const first = getDefaultInvoiceDesign('b2b_a4');
        first.version = 1;
        const second = getDefaultInvoiceDesign('b2b_a4');
        second.version = 2;
        second.logo = { ...second.logo!, source: 'custom', customUrl: 'https://example.org/tenant2.png' };
        second.typography = { baseFontPx: 11, fontFamily: 'Arial, sans-serif' };
        second.columns = [
            { fieldKey: 'itemDescription', label: 'Product', show: true, order: 2, align: 'left' },
            { fieldKey: 'batchNo', label: 'Batch', show: false, order: 3, align: 'center' },
            { fieldKey: 'discountPct', label: 'Trade Discount %', show: true, order: 1, align: 'right' },
        ];
        const businesses = [
            [{ businessName: 'KrishiDukan', logoUrl: 'https://example.org/tenant1.png' }, first],
            [{ businessName: 'Agrimass' }, second],
        ] as const;

        for (const [branding, design] of businesses) {
            const html = context.ErpInvoice.renderMobileInvoice(order, branding, design);
            expect(html).toBe(renderInvoiceHtml(order, branding, design));
            expect(html).toContain('size: A4 portrait');
            expect(html).toContain(branding.businessName);
        }
        const agrimass = context.ErpInvoice.renderMobileInvoice(order, businesses[1][0], second);
        expect(agrimass).toContain('tenant2.png');
        expect(agrimass.indexOf('Trade Discount %')).toBeLessThan(agrimass.indexOf('>Product<'));
        expect(agrimass).toContain('>12<');
        expect(agrimass).not.toContain('A-10');
    });

    it('reflows a saved A5 design to A4 with the same customized fields', () => {
        const design = getDefaultInvoiceDesign('b2b_a5');
        design.version = 1;
        design.gst.showAmountInWords = false;
        const html = context.ErpInvoice.renderMobileInvoice(order, null, design);

        expect(html).toBe(renderInvoiceHtml(order, null, { ...design, paper: 'A4' }));
        expect(html).toContain('size: A4 landscape');
        expect(html).toContain('Fertilizer');
        expect(html).not.toContain('RS. ');
    });
});
