/**
 * Exports for Supplier Ledger → Reports (PDF / Excel / CSV).
 *
 * The rows are the report table's rows exactly as shown: same search, filters
 * and order, same figures (utils/supplierReport). Nothing here filters, sorts or
 * recalculates; the Total row is the on-screen total. Amounts are written in
 * full (₹1,234.50).
 *
 * Libraries load only when an export is run.
 */
import { fmtINR } from './gstCalculator';
import { PDF_SAFE, textAsImage } from './paymentsExport';
import { erpDateKey } from './dateRanges';
import { formatIsoDate } from './billFilters';
import { REPORT_STATUS_LABEL, type SupplierReportRow, type SupplierReportTotals } from './supplierReport';

export type SupplierReportExportFormat = 'pdf' | 'excel' | 'csv';

export interface SupplierReportExport {
    rows: SupplierReportRow[];
    totals: SupplierReportTotals;
    /** A period is selected: adds the Opening Balance column and names the balance "Closing". */
    withPeriod: boolean;
    /** e.g. "December 2026" or "All dates". */
    periodLabel: string;
    /** Active filters, worded for the PDF heading; '' when none. */
    filters: string;
}

type Kind = 'text' | 'count' | 'amount' | 'date';
interface Col {
    head: string;
    kind: Kind;
    value: (r: SupplierReportRow) => string | number | null;
    total?: (t: SupplierReportTotals) => string | number | null;
    /** PDF width weight (mm before scaling); omitted = not in the PDF. */
    pdf?: number;
    /** PDF heading, when it differs from `head`. */
    pdfHead?: string;
    /** PDF cell text, when it differs from the plain value. */
    pdfText?: (r: SupplierReportRow) => string;
    pdfTotal?: (t: SupplierReportTotals) => string;
    /** Excel column width (characters). */
    wch: number;
}

const orDash = (v: string) => v?.trim() || '—';
const rs = (n: number) => `Rs. ${fmtINR(n)}`;
const fileName = (ext: string) => `supplier-report-${erpDateKey()}.${ext}`;

function columns(withPeriod: boolean): Col[] {
    const balance = withPeriod ? 'Closing Balance' : 'Outstanding';
    return [
        { head: 'Supplier', kind: 'text', value: r => r.name, total: t => `Total (${t.suppliers + t.transporters} supplier${t.suppliers + t.transporters === 1 ? '' : 's'})`, pdf: 40, wch: 30 },
        { head: 'Type', kind: 'text', value: r => (r.isTransporter ? 'Transporter' : 'Supplier'), pdf: 18, wch: 12 },
        { head: 'Mobile', kind: 'text', value: r => orDash(r.phone), pdf: 24, wch: 16 },
        { head: 'Email', kind: 'text', value: r => orDash(r.email), wch: 24 },
        { head: 'GSTIN', kind: 'text', value: r => orDash(r.gstin), pdf: 29, wch: 18 },
        { head: 'POs', kind: 'count', value: r => r.poCount, total: t => t.poCount, wch: 7 },
        { head: 'Bills', kind: 'count', value: r => r.billCount, total: t => t.billCount, wch: 7,
          pdf: 15, pdfHead: 'POs / Bills', pdfText: r => `${r.poCount} / ${r.billCount}`, pdfTotal: t => `${t.poCount} / ${t.billCount}` },
        { head: 'Unpaid Bills', kind: 'count', value: r => r.unpaidBills, total: t => t.unpaidBills, pdf: 14, wch: 11 },
        { head: 'Payments', kind: 'count', value: r => r.paymentCount, total: t => t.paymentCount, wch: 10 },
        ...(withPeriod ? [{ head: 'Opening Balance', kind: 'amount' as const, value: (r: SupplierReportRow) => r.opening, total: (t: SupplierReportTotals) => t.opening, pdf: 24, wch: 16 }] : []),
        { head: 'Invoiced (POs + Bills)', kind: 'amount', value: r => r.invoiced, total: t => t.invoiced, pdf: 24, wch: 18 },
        { head: 'Paid', kind: 'amount', value: r => r.paid, total: t => t.paid, pdf: 23, wch: 15 },
        { head: 'Debit Notes', kind: 'amount', value: r => r.debitNotes, total: t => t.debitNotes, pdf: 21, wch: 14 },
        { head: balance, kind: 'amount', value: r => r.closing, total: t => t.closing, pdf: 24, wch: 16 },
        { head: 'Status', kind: 'text', value: r => REPORT_STATUS_LABEL[r.status], pdf: 16, wch: 13 },
        { head: 'Last Payment', kind: 'date', value: r => r.lastPaymentDate, pdf: 20, wch: 13 },
        { head: 'Open Reminders', kind: 'count', value: r => r.openReminders, wch: 9 },
        { head: 'Overdue Reminders', kind: 'count', value: r => r.overdueReminders, total: t => t.overdueReminders, wch: 10,
          pdf: 22, pdfText: r => (r.overdueReminders ? `${r.overdueReminders} · ${rs(r.overdueAmount)}` : '—'),
          pdfTotal: t => (t.overdueReminders ? `${t.overdueReminders} · ${rs(t.overdueAmount)}` : '—') },
        { head: 'Overdue Reminder Amount', kind: 'amount', value: r => r.overdueAmount, total: t => t.overdueAmount, wch: 15 },
        { head: 'Next Reminder', kind: 'date', value: r => r.nextReminderDate, wch: 13 },
    ];
}

// ─── CSV ──────────────────────────────────────────────────────────────────────

// Same guard as the other list exports: typed text never runs as a formula.
const FORMULA_LIKE = /^[=@\t\r]|^[+-](?![\d\s.,;+-]*$)/;

const csvCell = (kind: Kind, v: string | number | null) => {
    if (v === null || v === undefined || v === '') return kind === 'text' ? '—' : '';
    if (kind === 'amount') return (v as number).toFixed(2);
    if (kind === 'date') return String(v); // YYYY-MM-DD sorts and imports cleanly
    return String(v);
};

export async function buildSupplierReportCsv(data: SupplierReportExport): Promise<string> {
    const { default: Papa } = await import('papaparse');
    const cols = columns(data.withPeriod);
    return Papa.unparse({
        fields: cols.map(c => c.head),
        data: [
            ...data.rows.map(r => cols.map(c => csvCell(c.kind, c.value(r)))),
            cols.map(c => (c.total ? csvCell(c.kind, c.total(data.totals)) : '')),
        ],
    }, { escapeFormulae: FORMULA_LIKE });
}

// ─── Excel ────────────────────────────────────────────────────────────────────

const INR_FORMAT = '"₹"#,##0.00';
const excelDate = (d: string | null) => {
    const m = d ? /^(\d{4})-(\d{2})-(\d{2})$/.exec(d) : null;
    if (!m) return '—';
    const serial = (Date.UTC(+m[1], +m[2] - 1, +m[3]) - Date.UTC(1899, 11, 30)) / 86400000;
    return { t: 'n', v: serial, z: 'dd mmm yyyy' };
};
const excelCell = (kind: Kind, v: string | number | null) => {
    if (kind === 'date') return excelDate(v as string | null);
    if (v === null || v === undefined || v === '') return '—';
    if (kind === 'amount') return { t: 'n', v, z: INR_FORMAT };
    if (kind === 'count') return { t: 'n', v };
    return v;
};

export async function buildSupplierReportWorkbook(data: SupplierReportExport) {
    const { utils } = await import('xlsx'); // named, so the shared bundle stays trimmed
    const cols = columns(data.withPeriod);
    const sheet = utils.aoa_to_sheet([
        cols.map(c => c.head),
        ...data.rows.map(r => cols.map(c => excelCell(c.kind, c.value(r)))),
        cols.map(c => (c.total ? excelCell(c.kind, c.total(data.totals)) : '')),
    ]);
    sheet['!cols'] = cols.map(c => ({ wch: c.wch }));
    const book = utils.book_new();
    utils.book_append_sheet(book, sheet, 'Supplier Report');
    return book;
}

// ─── PDF ──────────────────────────────────────────────────────────────────────

const PDF_FONT_PT = 8; // must match paymentsExport.textAsImage
const PDF_PADDING = 1.5;
const PDF_TABLE_WIDTH = 277; // A4 landscape between 10 mm margins

const pdfText = (c: Col, r: SupplierReportRow) => {
    if (c.pdfText) return c.pdfText(r);
    const v = c.value(r);
    if (v === null || v === undefined || v === '') return '—';
    if (c.kind === 'amount') return rs(v as number);
    if (c.kind === 'date') return formatIsoDate(v as string);
    return String(v);
};

const pdfTotalText = (c: Col, t: SupplierReportTotals) => {
    if (c.pdfTotal) return c.pdfTotal(t);
    if (!c.total) return '';
    const v = c.total(t);
    if (v === null || v === undefined) return '—';
    return c.kind === 'amount' ? rs(v as number) : String(v);
};

export async function buildSupplierReportPdf(data: SupplierReportExport) {
    const [{ default: jsPDF }, { default: autoTable }] = await Promise.all([
        import('jspdf'), import('jspdf-autotable'),
    ]);
    const cols = columns(data.withPeriod).filter(c => c.pdf);
    const weight = cols.reduce((s, c) => s + c.pdf!, 0);
    const widths = cols.map(c => (c.pdf! * PDF_TABLE_WIDTH) / weight);
    const right = cols.map(c => c.kind === 'amount' || c.kind === 'count');
    const t = data.totals;
    const doc = new jsPDF({ orientation: 'landscape', unit: 'mm', format: 'a4', compress: true });

    doc.setFontSize(14);
    doc.text('Supplier Report', 10, 13);
    doc.setFontSize(9);
    const n = t.suppliers + t.transporters;
    doc.text(
        `${data.periodLabel} · ${n} supplier${n === 1 ? '' : 's'}${data.withPeriod ? ` · Opening ${rs(t.opening)}` : ''} · Invoiced ${rs(t.invoiced)} · Paid ${rs(t.paid)} · Debit notes ${rs(t.debitNotes)} · ${data.withPeriod ? 'Closing' : 'Outstanding'} ${rs(t.closing)} · Generated ${formatIsoDate(erpDateKey())}`,
        10, 19, { maxWidth: PDF_TABLE_WIDTH },
    );
    let startY = 24;
    if (data.filters) {
        const line = `Filters: ${data.filters}`;
        if (PDF_SAFE.test(line)) {
            const lines: string[] = doc.splitTextToSize(line, PDF_TABLE_WIDTH);
            doc.text(lines, 10, 24);
            startY = 24 + 4 * lines.length;
        } else {
            const image = textAsImage(line, PDF_TABLE_WIDTH); // Marathi / Hindi search or supplier name
            doc.addImage(image.data, 'PNG', 10, 21.5, image.width, image.height);
            startY = 21.5 + image.height + 2;
        }
    }

    const images = new Map<string, ReturnType<typeof textAsImage>>();
    autoTable(doc, {
        head: [cols.map(c => c.pdfHead ?? c.head)],
        body: data.rows.map(r => cols.map(c => pdfText(c, r))),
        foot: [cols.map(c => pdfTotalText(c, t))],
        showFoot: 'lastPage',
        startY,
        margin: { top: 10, right: 10, bottom: 12, left: 10 },
        showHead: 'everyPage',
        rowPageBreak: 'avoid',
        styles: { fontSize: PDF_FONT_PT, cellPadding: PDF_PADDING, overflow: 'linebreak', valign: 'top' },
        headStyles: { fillColor: [5, 150, 105], textColor: 255, fontSize: 7.5 },
        footStyles: { fillColor: [236, 253, 245], textColor: [6, 78, 59], fontStyle: 'bold' },
        columnStyles: Object.fromEntries(widths.map((cellWidth, i) => [
            i, { cellWidth, halign: right[i] ? 'right' as const : 'left' as const },
        ])),
        didParseCell: d => {
            // columnStyles don't reach the heading/footer rows; keep figures right-aligned there too.
            if (d.section !== 'body' && right[d.column.index]) d.cell.styles.halign = 'right';
            const text = d.cell.text.join('\n');
            if (d.section !== 'body' || PDF_SAFE.test(text)) return;
            // Marathi / Hindi names: drawn by the browser so they don't come out garbled.
            const image = textAsImage(String(d.cell.raw ?? ''), widths[d.column.index] - 2 * PDF_PADDING);
            images.set(`${d.row.index}:${d.column.index}`, image);
            d.cell.text = [''];
            d.cell.styles.minCellHeight = image.height + 2 * PDF_PADDING;
        },
        didDrawCell: d => {
            const image = d.section === 'body' ? images.get(`${d.row.index}:${d.column.index}`) : undefined;
            if (image) doc.addImage(image.data, 'PNG', d.cell.x + PDF_PADDING, d.cell.y + PDF_PADDING, image.width, image.height);
        },
    });

    const pages = doc.getNumberOfPages();
    for (let p = 1; p <= pages; p++) {
        doc.setPage(p);
        doc.setFontSize(8);
        doc.text(`Page ${p} of ${pages}`, 287, 204, { align: 'right' });
    }
    return doc;
}

// ─── Download ─────────────────────────────────────────────────────────────────

function downloadBlob(blob: Blob, name: string) {
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = name;
    a.click();
    setTimeout(() => URL.revokeObjectURL(url), 1000);
}

export async function downloadSupplierReport(format: SupplierReportExportFormat, data: SupplierReportExport) {
    if (format === 'pdf') {
        (await buildSupplierReportPdf(data)).save(fileName('pdf'));
    } else if (format === 'excel') {
        const { writeFile } = await import('xlsx');
        writeFile(await buildSupplierReportWorkbook(data), fileName('xlsx'));
    } else {
        // The BOM makes Excel read the file as UTF-8 (Marathi/Hindi text, "—").
        downloadBlob(new Blob(['﻿' + await buildSupplierReportCsv(data)], { type: 'text/csv;charset=utf-8;' }), fileName('csv'));
    }
}
