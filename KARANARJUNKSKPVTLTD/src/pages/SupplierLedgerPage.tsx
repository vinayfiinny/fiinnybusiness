import { useState, useEffect, useMemo, useRef } from 'react';
import { useNavigate } from 'react-router-dom';
import {
  Building2, Plus, Loader2,
  IndianRupee, Package, Truck, ChevronRight, ChevronDown, Link2, Search, X, Bell, FileText,
  BarChart3, Download, AlertTriangle, FileSpreadsheet, FileType, Info, Layers,
} from 'lucide-react';
import { useHashTab } from '../hooks/useHashTab';
import { getDocs } from 'firebase/firestore';
import { db } from '../firebase';
import { useAuth } from '../contexts/AuthContext';
import { useFeaturePermissions } from '../hooks/useFeaturePermissions';
import { getTenantCollection } from '../utils/tenantPath';
import SupplierFormModal from '../components/SupplierFormModal';
import BillExportFilters, { FilterLabel, Seg, type PartyOption } from '../components/BillExportFilters';
import {
  type BillFilterState, defaultBillFilters, hasActiveBillFilters, inPeriod, matchesGst, matchesParty,
  partyKey, normalizeGstin, gstinStatus, formatIsoDate, periodLabel, periodSlug,
} from '../utils/billFilters';
import { purchaseFigures, purchaseBillIso } from '../utils/billFigures';
import { allocateSupplierPayments, type BillPaidInfo } from '../utils/supplierBillPayments';
import type { SupplierDebitNote } from '../utils/supplierDebitNote';
import type { PaymentFilter } from '../components/BillExportFilters';
import { exportBillsZip } from '../utils/caExport';
import { fetchInvoiceBranding } from '../services/invoiceTemplateService';
import { logAudit } from '../utils/auditLog';
import {
  buildSupplierReport, matchesReportSearch, totalSupplierReport, REPORT_STATUS_LABEL,
  type SupplierReportRow,
} from '../utils/supplierReport';
import { downloadSupplierReport, type SupplierReportExportFormat } from '../utils/supplierReportExport';
import type { SupplierPO, SupplierPayment } from '../utils/supplierAnalytics';

type LedgerPO = SupplierPO & { id: string; deleted?: boolean };
type LedgerPayment = SupplierPayment & {
  id: string; deleted?: boolean; paymentDate?: string;
  linkedInvoiceId?: string | null; linkedInvoiceType?: 'po' | 'invoice' | null;
};
type ReportTypeFilter = 'all' | 'suppliers' | 'transporters';
type ReportOverdueFilter = 'all' | 'overdue' | 'none';
type ReportSortCol = 'name' | 'bills' | 'invoiced' | 'paid' | 'debitNotes' | 'closing' | 'lastPayment' | 'overdue';

const REPORT_EXPORT_OPTIONS: { format: SupplierReportExportFormat; label: string; Icon: typeof FileText }[] = [
  { format: 'pdf', label: 'PDF', Icon: FileText },
  { format: 'excel', label: 'Excel (.xlsx)', Icon: FileSpreadsheet },
  { format: 'csv', label: 'CSV', Icon: FileType },
];

/** Amounts in full, to the paisa (₹3,194.50), as in the exports. */
const fmtInrFull = (n: number) => `${n < 0 ? '−' : ''}₹${Math.abs(n || 0).toLocaleString('en-IN', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;

interface InvoiceHit {
  invoiceId: string;
  supplierId: string;
  supplierName: string;
  invoiceNumber: string;
  invoiceDate: string;
  matchedProducts: string[];
}

interface UpcomingReminder {
  id: string;
  supplierId: string;
  supplierName: string;
  commitmentDate?: string;
  reminderDate: string;
  amount: number;
  title: string;
  status: 'open' | 'completed';
}

interface Supplier {
  id: string;
  name: string;
  gstin?: string;
  address?: string;
  email?: string;
  phone?: string;
  supplierType?: string;
  outstandingBalance: number;
  totalInvoiced?: number;
  totalPaid?: number;
}

type SupplierTab = 'suppliers' | 'payments' | 'reminders' | 'reports';
const VALID_SUPPLIER_TABS: readonly SupplierTab[] = ['suppliers', 'payments', 'reminders', 'reports'];

const SUPPLIER_MODULE_TABS: { id: SupplierTab; label: string; icon: React.ReactNode }[] = [
  { id: 'suppliers', label: 'Suppliers',         icon: <Building2 size={16} /> },
  { id: 'payments',  label: 'Invoices',           icon: <FileText size={16} /> },
  { id: 'reminders', label: 'Payment Reminders',  icon: <Bell size={16} /> },
  { id: 'reports',   label: 'Reports',            icon: <BarChart3 size={16} /> },
];

// Feature-permission id per sub-tab (Super Admin → Feature Permissions).
const TAB_PERM: Record<SupplierTab, string> = {
  suppliers: 'supplierLedger.suppliers.view',
  payments:  'supplierLedger.payments.view',
  reminders: 'supplierLedger.reminders.view',
  reports:   'supplierLedger.reports.view',
};

type PartyFilter = 'all' | 'suppliers' | 'transporters';
type SortCol = 'name' | 'invoiced' | 'paid' | 'outstanding' | 'nextPayment';

// Temporarily hidden. The /careoff-sync page and its sync logic are unchanged;
// set to true to show the button again.
const SHOW_CARE_OFF_SYNC_BUTTON = false;

const fmtInr = (n: number) => `₹${(n || 0).toLocaleString('en-IN')}`;
const fmtDate = (d: string) => {
  const [y, m, day] = d.split('-').map(Number);
  return new Date(y, m - 1, day).toLocaleDateString('en-IN', { day: '2-digit', month: 'short', year: 'numeric' });
};

export default function SupplierLedgerPage() {
  const { tenantId, currentUser, userName, userRole } = useAuth();
  const navigate = useNavigate();
  const can = useFeaturePermissions();

  const [activeTab, setActiveTab] = useHashTab<SupplierTab>(
    VALID_SUPPLIER_TABS, 'suppliers', 'fiinny-tab-supplier-ledger',
    tab => can(TAB_PERM[tab]),
  );

  // Only show tabs the role is permitted to view.
  const visibleTabs = SUPPLIER_MODULE_TABS.filter(tab => can(TAB_PERM[tab.id]));
  const activeAllowed = visibleTabs.some(t => t.id === activeTab);

  useEffect(() => {
    if (!activeAllowed && visibleTabs.length > 0) setActiveTab(visibleTabs[0].id);
  }, [activeAllowed, visibleTabs, setActiveTab]);
  const [suppliers, setSuppliers] = useState<Supplier[]>([]);
  const [loading, setLoading] = useState(true);
  const [showAddSupplier, setShowAddSupplier] = useState(false);
  const [search, setSearch] = useState('');
  const [partyFilter, setPartyFilter] = useState<PartyFilter>('all');
  const [upcomingReminders, setUpcomingReminders] = useState<UpcomingReminder[]>([]);
  const [remindersExpanded, setRemindersExpanded] = useState(false);
  const [sortBy, setSortBy] = useState<SortCol>('outstanding');
  const [sortDir, setSortDir] = useState<'asc' | 'desc'>('desc');

  const loadSuppliers = async () => {
    if (!tenantId) return;
    setLoading(true);
    try {
      const snap = await getDocs(getTenantCollection(db, tenantId, 'suppliers'));
      const list: Supplier[] = snap.docs.map(d => ({ id: d.id, outstandingBalance: 0, ...d.data() } as Supplier));
      setSuppliers(list);
    } catch (e) { console.error(e); }
    setLoading(false);
  };

  const loadUpcomingReminders = async () => {
    if (!tenantId) return;
    try {
      const snap = await getDocs(getTenantCollection(db, tenantId, 'supplierPaymentReminders'));
      const todayStr = new Date().toISOString().slice(0, 10);
      const list = snap.docs
        .map(d => ({ id: d.id, ...d.data() } as UpcomingReminder))
        .filter(r => r.status !== 'completed')
        .sort((a, b) => a.reminderDate.localeCompare(b.reminderDate));
      const overdue = list.filter(r => r.reminderDate < todayStr);
      const upcoming = list.filter(r => r.reminderDate >= todayStr);
      setUpcomingReminders([...overdue, ...upcoming]);
    } catch (e) { console.error(e); }
  };

  // All supplier invoices loaded once for product/invoice-number search
  const [allInvoices, setAllInvoices] = useState<any[]>([]);
  const loadAllInvoices = async () => {
    if (!tenantId) return;
    try {
      const snap = await getDocs(getTenantCollection(db, tenantId, 'supplierInvoices'));
      setAllInvoices(snap.docs.map(d => ({ id: d.id, ...d.data() })));
    } catch (e) { console.error('Invoice search load error:', e); }
  };

  useEffect(() => { loadSuppliers(); loadUpcomingReminders(); loadAllInvoices(); }, [tenantId]);

  // ── Purchase bills: CA export filters (month / date / range, supplier, GSTIN) ──
  const [billFilters, setBillFilters] = useState<BillFilterState>(defaultBillFilters);
  const [exportProgress, setExportProgress] = useState<{ done: number; total: number } | null>(null);
  const [billPayFilter, setBillPayFilter] = useState<PaymentFilter>('all');

  // POs, supplier payments and debit notes — read when the Invoices or Reports tab
  // opens (both need them), and again each time one of them is reopened.
  // debitNotes is null when they could not be read.
  const needsLedgerDocs = activeTab === 'payments' || activeTab === 'reports';
  const [ledgerDocs, setLedgerDocs] = useState<{ purchaseOrders: LedgerPO[]; payments: LedgerPayment[]; debitNotes: SupplierDebitNote[] | null } | null>(null);
  const [ledgerDocsFailed, setLedgerDocsFailed] = useState(false);
  useEffect(() => {
    if (!tenantId || !needsLedgerDocs) return;
    let cancelled = false;
    setLedgerDocsFailed(false);
    Promise.all([
      getDocs(getTenantCollection(db, tenantId, 'purchaseOrders')),
      getDocs(getTenantCollection(db, tenantId, 'supplierPayments')),
      // A debit note settles the bill it is against, like a payment linked to it.
      // Never fatal: without them the paid status is worked out as before.
      getDocs(getTenantCollection(db, tenantId, 'supplierDebitNotes')).catch(() => null),
    ]).then(([poSnap, pmSnap, dnSnap]) => {
      if (cancelled) return;
      setLedgerDocs({
        purchaseOrders: poSnap.docs.map(d => ({ id: d.id, ...d.data() } as LedgerPO)),
        payments: pmSnap.docs.map(d => ({ id: d.id, ...d.data() } as LedgerPayment)),
        debitNotes: dnSnap ? dnSnap.docs.map(d => ({ id: d.id, ...d.data() } as SupplierDebitNote)) : null,
      });
    }).catch(e => {
      console.error('Supplier ledger records load failed', e);
      if (!cancelled) setLedgerDocsFailed(true);
    });
    return () => { cancelled = true; };
  }, [tenantId, needsLedgerDocs]);

  // Paid status per bill: supplier payments settle linked bills first, then oldest dues
  // (POs + bills) first — the same totals the supplier ledger's outstanding uses.
  const billPaid = useMemo<Map<string, BillPaidInfo> | null>(() => {
    if (!ledgerDocs || suppliers.length === 0) return null;
    const debitNotes = (ledgerDocs.debitNotes ?? []).map(n => ({ id: n.id, supplierId: n.supplierId, supplierName: n.supplierName, amount: n.totalAmount ?? 0, deleted: n.deleted, linkedInvoiceId: n.purchaseInvoiceId ?? null, linkedInvoiceType: 'invoice' as const }));
    return allocateSupplierPayments({
      suppliers,
      purchaseOrders: ledgerDocs.purchaseOrders,
      payments: [...ledgerDocs.payments, ...debitNotes],
      invoices: allInvoices,
    });
  }, [ledgerDocs, suppliers, allInvoices]);
  const isBillPaid = (inv: { id: string }) => !!billPaid?.get(inv.id)?.fullyPaid;

  const supplierGstin = useMemo(() => {
    const m = new Map<string, string>();
    suppliers.forEach(s => { const g = normalizeGstin(s.gstin); if (g) m.set(s.id, g); });
    return m;
  }, [suppliers]);

  /** GSTIN typed on the bill, else the one on the supplier's profile. */
  const billGstin = (inv: { supplierGstin?: string; supplierId?: string }): { gstin: string; fromProfile: boolean } => {
    const own = normalizeGstin(inv.supplierGstin);
    const prof = inv.supplierId ? supplierGstin.get(inv.supplierId) : undefined;
    // A typo on the bill shouldn't hide a correct GSTIN we hold on the supplier profile.
    if (own && (gstinStatus(own) === 'valid' || !prof || gstinStatus(prof) !== 'valid')) return { gstin: own, fromProfile: false };
    return prof ? { gstin: prof, fromProfile: true } : { gstin: '', fromProfile: false };
  };

  const liveBills = useMemo(() => allInvoices.filter(inv => !inv.deleted), [allInvoices]);

  const billPartyOptions = useMemo<PartyOption[]>(() => {
    const m = new Map<string, PartyOption>();
    liveBills.forEach(inv => {
      const k = partyKey(inv.supplierName || 'Unknown');
      const cur = m.get(k);
      if (cur) cur.count++; else m.set(k, { key: k, label: String(inv.supplierName || 'Unknown').trim(), count: 1 });
    });
    return [...m.values()].sort((a, b) => a.label.localeCompare(b.label));
  }, [liveBills]);

  const billsInScope = useMemo(() => liveBills.filter(inv =>
    inPeriod(purchaseBillIso(inv), billFilters) && matchesParty(inv.supplierName || 'Unknown', billFilters),
  ), [liveBills, billFilters]);

  const billGstCounts = useMemo(() => {
    const withG = billsInScope.filter(inv => gstinStatus(billGstin(inv).gstin) === 'valid').length;
    return { with: withG, without: billsInScope.length - withG };
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [billsInScope, supplierGstin]);

  const billPaymentCounts = useMemo(() => {
    const base = billsInScope.filter(inv => matchesGst(billGstin(inv).gstin, billFilters.gst));
    const paid = base.filter(isBillPaid).length;
    return { paid, pending: base.length - paid };
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [billsInScope, billFilters.gst, supplierGstin, billPaid]);

  const filteredBills = useMemo(() => billsInScope
    .filter(inv => matchesGst(billGstin(inv).gstin, billFilters.gst))
    .filter(inv => billPayFilter === 'all' || (billPayFilter === 'paid' ? isBillPaid(inv) : !isBillPaid(inv)))
    .sort((a, b) => (purchaseBillIso(b) ?? '').localeCompare(purchaseBillIso(a) ?? '')),
  // eslint-disable-next-line react-hooks/exhaustive-deps
  [billsInScope, billFilters.gst, supplierGstin, billPayFilter, billPaid]);

  const billTotals = useMemo(() => filteredBills.reduce((t, inv) => {
    const f = purchaseFigures(inv);
    t.taxable += f.taxable; t.tax += f.totalTax; t.total += f.total;
    return t;
  }, { taxable: 0, tax: 0, total: 0 }), [filteredBills]);

  const exportPurchasePdfs = async () => {
    if (!tenantId || exportProgress) return;
    const bills = [...filteredBills]
      .map(inv => ({ ...inv, supplierGstin: billGstin(inv).gstin }))
      .sort((a, b) => (purchaseBillIso(a) ?? '').localeCompare(purchaseBillIso(b) ?? ''));
    if (bills.length === 0) { alert('No purchase bills to export with the current filters.'); return; }
    if (bills.length > 300 && !confirm(`Export ${bills.length} purchase bills as PDFs? This can take a minute.`)) return;
    setExportProgress({ done: 0, total: bills.length });
    try {
      const branding = await fetchInvoiceBranding(tenantId);
      const res = await exportBillsZip({
        kind: 'purchase', bills, branding,
        periodLabel: periodLabel(billFilters), periodSlug: periodSlug(billFilters),
        onProgress: (done, total) => setExportProgress({ done, total }),
      });
      logAudit({ db, tenantId, userId: currentUser?.uid || '', userName: userName || currentUser?.email || 'Unknown', userRole: userRole || 'unknown', module: 'Supplier Ledger', action: 'Export', entityName: `${res.count} purchase bill(s)`, description: `Exported ${res.count} purchase bill PDFs (ZIP) · ${periodLabel(billFilters)}${billFilters.gst === 'with' ? ' · with GSTIN only' : ''}` });
      if (res.failed.length) alert(`Downloaded ${res.fileName}\n\nCould not create PDF for: ${res.failed.join(', ')}`);
    } catch (e) {
      console.error('Purchase bill export failed', e);
      alert('Export failed. Please try again.');
    } finally {
      setExportProgress(null);
    }
  };

  const handleCreated = (openId?: string) => {
    setShowAddSupplier(false);
    if (openId) navigate(`/supplier-ledger/${openId}`);
    else loadSuppliers();
  };

  // Group active reminders by supplierId (upcomingReminders already date-sorted)
  const remindersBySupplierId = useMemo(() => {
    const map = new Map<string, UpcomingReminder[]>();
    for (const r of upcomingReminders) {
      const arr = map.get(r.supplierId) ?? [];
      arr.push(r);
      map.set(r.supplierId, arr);
    }
    return map;
  }, [upcomingReminders]);

  const totalOutstanding = suppliers.reduce((s, sup) => s + (sup.outstandingBalance || 0), 0);
  const totalInvoiced = suppliers.reduce((s, sup) => s + (sup.totalInvoiced || 0), 0);

  const q = search.trim().toLowerCase();
  const partyFiltered = partyFilter === 'all'
    ? suppliers
    : suppliers.filter(sup => (sup.supplierType === 'Transporter') === (partyFilter === 'transporters'));
  const filtered = q
    ? partyFiltered.filter(sup =>
        (sup.name || '').toLowerCase().includes(q) ||
        (sup.phone || '').toLowerCase().includes(q) ||
        (sup.email || '').toLowerCase().includes(q) ||
        (sup.address || '').toLowerCase().includes(q))
    : partyFiltered;

  const handleSort = (col: SortCol) => {
    if (sortBy === col) {
      setSortDir(d => d === 'asc' ? 'desc' : 'asc');
    } else {
      setSortBy(col);
      setSortDir(col === 'name' ? 'asc' : 'desc');
    }
  };

  const sortedSuppliers = useMemo(() => {
    const arr = [...filtered];
    const todayStr = new Date().toISOString().slice(0, 10);
    arr.sort((a, b) => {
      let diff = 0;
      switch (sortBy) {
        case 'name':
          diff = (a.name || '').localeCompare(b.name || '');
          break;
        case 'invoiced':
          diff = (a.totalInvoiced ?? 0) - (b.totalInvoiced ?? 0);
          break;
        case 'paid':
          diff = (a.totalPaid ?? 0) - (b.totalPaid ?? 0);
          break;
        case 'outstanding':
          diff = a.outstandingBalance - b.outstandingBalance;
          break;
        case 'nextPayment': {
          const aDate = remindersBySupplierId.get(a.id)?.[0]?.reminderDate ?? '9999-12-31';
          const bDate = remindersBySupplierId.get(b.id)?.[0]?.reminderDate ?? '9999-12-31';
          diff = aDate.localeCompare(bDate);
          break;
        }
      }
      return sortDir === 'asc' ? diff : -diff;
    });
    return arr;
  }, [filtered, sortBy, sortDir, remindersBySupplierId]);

  // Product / invoice-number hits — only computed when the query doesn't already
  // match a supplier name/phone/email (avoids duplicate results).
  const productHits = useMemo<InvoiceHit[]>(() => {
    if (q.length < 2) return [];
    // If any supplier name/phone/email matches, show normal supplier results only.
    const supplierMatch = suppliers.some(s =>
      (s.name || '').toLowerCase().includes(q) ||
      (s.phone || '').toLowerCase().includes(q) ||
      (s.email || '').toLowerCase().includes(q),
    );
    if (supplierMatch) return [];

    const hits: InvoiceHit[] = [];
    for (const inv of allInvoices) {
      const invNum = (inv.supplierInvoiceNumber || inv.internalPurchaseId || '').toLowerCase();
      const lines: any[] = inv.lines || [];
      const matchedProducts = lines
        .filter((l: any) =>
          (l.productName || '').toLowerCase().includes(q) ||
          (l.batchNumber || '').toLowerCase().includes(q),
        )
        .map((l: any) => l.productName);

      if (invNum.includes(q) || matchedProducts.length > 0) {
        hits.push({
          invoiceId: inv.id,
          supplierId: inv.supplierId || '',
          supplierName: inv.supplierName || '—',
          invoiceNumber: inv.supplierInvoiceNumber || inv.internalPurchaseId || inv.id.slice(0, 8).toUpperCase(),
          invoiceDate: inv.invoiceDate || '',
          matchedProducts: [...new Set(matchedProducts)],
        });
      }
    }
    // Sort by date descending
    hits.sort((a, b) => b.invoiceDate.localeCompare(a.invoiceDate));

    // Group by supplier: keep all hits but deduplicate products per supplier for the summary
    return hits;
  }, [q, allInvoices, suppliers]);

  // Group product hits by supplier for the summary display
  const productHitsBySupplier = useMemo(() => {
    const map = new Map<string, { supplierName: string; supplierId: string; invoices: InvoiceHit[] }>();
    for (const h of productHits) {
      const key = h.supplierId || h.supplierName;
      if (!map.has(key)) map.set(key, { supplierName: h.supplierName, supplierId: h.supplierId, invoices: [] });
      map.get(key)!.invoices.push(h);
    }
    return [...map.values()];
  }, [productHits]);

  const sortIndicator = (col: SortCol) =>
    sortBy === col ? (sortDir === 'asc' ? ' ↑' : ' ↓') : '';

  const thStyle = (col: SortCol, align: 'left' | 'right' | 'center' = 'right'): React.CSSProperties => ({
    padding: '0.6rem 0.75rem',
    fontWeight: 700,
    fontSize: '0.71rem',
    color: sortBy === col ? 'var(--primary-light)' : 'var(--text-tertiary)',
    textTransform: 'uppercase' as const,
    letterSpacing: '0.05em',
    whiteSpace: 'nowrap' as const,
    cursor: 'pointer',
    textAlign: align,
    userSelect: 'none' as const,
    background: 'var(--surface-raised)',
    borderBottom: '2px solid var(--surface-border)',
  });

  const todayStr = new Date().toISOString().slice(0, 10);

  // ── Reports tab ──
  // One row per supplier from the records themselves (utils/supplierReport), with
  // the supplier detail page's formulas — so a row always agrees with that page.
  const [reportSearch, setReportSearch] = useState('');
  const [reportFilters, setReportFilters] = useState<BillFilterState>(defaultBillFilters);
  const [reportPay, setReportPay] = useState<PaymentFilter>('all');
  const [reportType, setReportType] = useState<ReportTypeFilter>('all');
  const [reportOverdue, setReportOverdue] = useState<ReportOverdueFilter>('all');
  const [reportSort, setReportSort] = useState<{ col: ReportSortCol; dir: 'asc' | 'desc' }>({ col: 'closing', dir: 'desc' });
  const [reportMenuOpen, setReportMenuOpen] = useState(false);
  const [reportExporting, setReportExporting] = useState(false);
  const reportExportingRef = useRef(false); // blocks a second click before React re-renders
  const reportMenuRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!reportMenuOpen) return;
    const onPointerDown = (e: MouseEvent) => { if (!reportMenuRef.current?.contains(e.target as Node)) setReportMenuOpen(false); };
    const onKeyDown = (e: KeyboardEvent) => { if (e.key === 'Escape') setReportMenuOpen(false); };
    document.addEventListener('mousedown', onPointerDown);
    document.addEventListener('keydown', onKeyDown);
    return () => {
      document.removeEventListener('mousedown', onPointerDown);
      document.removeEventListener('keydown', onKeyDown);
    };
  }, [reportMenuOpen]);

  const report = useMemo(() => {
    if (activeTab !== 'reports' || !ledgerDocs) return null;
    return buildSupplierReport({
      suppliers,
      purchaseOrders: ledgerDocs.purchaseOrders,
      invoices: allInvoices,
      payments: ledgerDocs.payments,
      debitNotes: ledgerDocs.debitNotes,
      reminders: upcomingReminders,
      billPaid,
      period: reportFilters,
      today: todayStr,
    });
  }, [activeTab, ledgerDocs, suppliers, allInvoices, upcomingReminders, billPaid, reportFilters, todayStr]);

  const reportWithPeriod = reportFilters.periodMode !== 'all' && periodLabel(reportFilters) !== 'All dates';

  /** Every report filter; `skip` leaves one out so its own chip counts stay meaningful. */
  const reportPasses = (r: SupplierReportRow, skip?: 'gst' | 'pay' | 'overdue') =>
    r.hasActivity
    && matchesParty(r.name, reportFilters)
    && (reportType === 'all' || r.isTransporter === (reportType === 'transporters'))
    && matchesReportSearch(r, reportSearch)
    && (skip === 'gst' || matchesGst(r.gstin, reportFilters.gst))
    && (skip === 'pay' || reportPay === 'all' || (reportPay === 'pending' ? r.status === 'due' : r.status !== 'due'))
    && (skip === 'overdue' || reportOverdue === 'all' || (reportOverdue === 'overdue' ? r.overdueReminders > 0 : r.overdueReminders === 0));

  const reportRows = useMemo(() => {
    if (!report) return [];
    const val = (r: SupplierReportRow): number | string => {
      switch (reportSort.col) {
        case 'name': return r.name.toLowerCase();
        case 'bills': return r.poCount + r.billCount;
        case 'invoiced': return r.invoiced;
        case 'paid': return r.paid;
        case 'debitNotes': return r.debitNotes;
        case 'closing': return r.closing;
        case 'lastPayment': return r.lastPaymentDate ?? '';
        case 'overdue': return r.overdueAmount * 1000 + r.overdueReminders;
      }
    };
    return report.rows.filter(r => reportPasses(r)).sort((a, b) => {
      const va = val(a), vb = val(b);
      const diff = typeof va === 'string' ? va.localeCompare(vb as string) : va - (vb as number);
      return (reportSort.dir === 'asc' ? diff : -diff) || a.name.localeCompare(b.name);
    });
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [report, reportFilters, reportType, reportSearch, reportPay, reportOverdue, reportSort]);

  const reportTotals = useMemo(() => totalSupplierReport(reportRows), [reportRows]);

  const reportCounts = useMemo(() => {
    const rows = report?.rows ?? [];
    const gstBase = rows.filter(r => reportPasses(r, 'gst'));
    const payBase = rows.filter(r => reportPasses(r, 'pay'));
    const odBase = rows.filter(r => reportPasses(r, 'overdue'));
    const withG = gstBase.filter(r => matchesGst(r.gstin, 'with')).length;
    const due = payBase.filter(r => r.status === 'due').length;
    const od = odBase.filter(r => r.overdueReminders > 0).length;
    return {
      gst: { with: withG, without: gstBase.length - withG },
      pay: { paid: payBase.length - due, pending: due },
      overdue: { overdue: od, none: odBase.length - od },
    };
  // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [report, reportFilters, reportType, reportSearch, reportPay, reportOverdue]);

  /** Rows in scope before search/filters narrow them, for "x of y". */
  const reportScopeCount = report ? report.rows.filter(r => r.hasActivity).length : 0;

  const reportPartyOptions = useMemo<PartyOption[]>(() => {
    const m = new Map<string, PartyOption>();
    (report?.rows ?? []).forEach(r => {
      const k = partyKey(r.name);
      const cur = m.get(k);
      if (cur) cur.count += r.poCount + r.billCount;
      else m.set(k, { key: k, label: r.name.trim(), count: r.poCount + r.billCount });
    });
    return [...m.values()].sort((a, b) => a.label.localeCompare(b.label));
  }, [report]);

  const reportFiltersActive = hasActiveBillFilters(reportFilters) || reportPay !== 'all' || reportType !== 'all'
    || reportOverdue !== 'all' || !!reportSearch.trim();

  const clearReportFilters = () => {
    setReportFilters(f => ({ ...defaultBillFilters(), month: f.month }));
    setReportPay('all');
    setReportType('all');
    setReportOverdue('all');
    setReportSearch('');
  };

  const reportSortBy = (col: ReportSortCol) => setReportSort(s =>
    s.col === col ? { col, dir: s.dir === 'asc' ? 'desc' : 'asc' } : { col, dir: col === 'name' ? 'asc' : 'desc' });

  /** Active filters, worded for the PDF heading (describes state only). */
  const reportFilterSummary = () => [
    reportWithPeriod ? `Period: ${periodLabel(reportFilters)}` : '',
    reportFilters.parties.length ? `Supplier: ${reportPartyOptions.filter(p => reportFilters.parties.includes(p.key)).map(p => p.label).join(', ')}` : '',
    reportType !== 'all' ? `Type: ${reportType === 'transporters' ? 'Transporters' : 'Suppliers'}` : '',
    reportFilters.gst === 'with' ? 'With GSTIN' : reportFilters.gst === 'without' ? 'No GSTIN' : '',
    reportPay === 'paid' ? 'Payment: Fully paid' : reportPay === 'pending' ? 'Payment: Not fully paid' : '',
    reportOverdue === 'overdue' ? 'Overdue reminders only' : reportOverdue === 'none' ? 'No overdue reminders' : '',
    reportSearch.trim() ? `Search: "${reportSearch.trim()}"` : '',
  ].filter(Boolean).join(' · ');

  const exportReport = async (format: SupplierReportExportFormat) => {
    setReportMenuOpen(false);
    if (reportExportingRef.current) return;
    if (reportRows.length === 0) { alert('No suppliers to export with the current search and filters.'); return; }
    reportExportingRef.current = true;
    setReportExporting(true);
    const filters = reportFilterSummary();
    try {
      await new Promise(resolve => setTimeout(resolve, 0)); // let the spinner paint
      await downloadSupplierReport(format, {
        rows: reportRows, totals: reportTotals, withPeriod: reportWithPeriod,
        periodLabel: periodLabel(reportFilters), filters,
      });
      logAudit({ db, tenantId: tenantId!, userId: currentUser?.uid || '', userName: userName || currentUser?.email || 'Unknown', userRole: userRole || 'unknown', module: 'Supplier Ledger', action: 'Export', entityName: `${reportRows.length} supplier(s)`, description: `Exported the supplier report (${format.toUpperCase()}) · ${reportRows.length} row(s) · ${periodLabel(reportFilters)}${filters ? ` · ${filters}` : ''}` });
    } catch (e) {
      console.error('Supplier report export failed', e);
      alert('Export failed. Please try again.');
    } finally {
      reportExportingRef.current = false;
      setReportExporting(false);
    }
  };

  const reportTh = (col: ReportSortCol | null, label: string, align: 'left' | 'right' = 'right'): React.ReactNode => (
    <th
      onClick={col ? () => reportSortBy(col) : undefined}
      aria-sort={col && reportSort.col === col ? (reportSort.dir === 'asc' ? 'ascending' : 'descending') : undefined}
      style={{
        padding: '0.6rem 0.75rem', fontWeight: 700, fontSize: '0.71rem', textTransform: 'uppercase', letterSpacing: '0.05em',
        whiteSpace: 'nowrap', textAlign: align, userSelect: 'none', cursor: col ? 'pointer' : 'default',
        color: col && reportSort.col === col ? 'var(--primary-light)' : 'var(--text-tertiary)',
        background: 'var(--surface-raised)', borderBottom: '2px solid var(--surface-border)',
        ...(align === 'left' ? { paddingLeft: '1rem' } : {}),
      }}>
      {label}{col && reportSort.col === col ? (reportSort.dir === 'asc' ? ' ↑' : ' ↓') : ''}
    </th>
  );

  return (
    // Full width like Worklist / Reports: the shell's .main-content--full gives the side padding.
    <div className="animate-fade-in" style={{ width: '100%', minWidth: 0 }}>

      {/* Header */}
      <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between', marginBottom: '1.25rem', flexWrap: 'wrap', gap: '1rem' }}>
        <div>
          <h1 style={{ fontSize: '1.6rem', fontWeight: 700, margin: 0, display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
            <Truck size={24} className="primary-gradient-text" /> Supplier Ledger
          </h1>
          <p style={{ color: 'var(--text-tertiary)', fontSize: '0.875rem', marginTop: '0.25rem' }}>
            Track what you owe to each supplier
          </p>
        </div>
        <div style={{ display: 'flex', gap: '0.75rem', flexWrap: 'wrap' }}>
          {SHOW_CARE_OFF_SYNC_BUTTON && (
            <button className="btn btn-secondary" onClick={() => navigate('/careoff-sync')} style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
              <Link2 size={16} /> Sync Care-Off → AR
            </button>
          )}
          <button className="btn btn-primary" onClick={() => setShowAddSupplier(true)} style={{ display: 'flex', alignItems: 'center', gap: '0.5rem' }}>
            <Plus size={16} /> Add Supplier
          </button>
        </div>
      </div>

      {/* Summary cards — always visible */}

      {/* Summary cards */}
      <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(180px, 1fr))', gap: '1rem', marginBottom: '1.25rem' }}>
        {[
          { label: 'Total Suppliers', value: suppliers.length, icon: <Building2 size={18} />, color: 'var(--primary-light)' },
          { label: 'Total Outstanding', value: fmtInr(totalOutstanding), icon: <IndianRupee size={18} />, color: '#ff4d4f' },
          { label: 'Total Invoiced', value: fmtInr(totalInvoiced), icon: <Package size={18} />, color: '#ff9800' },
        ].map(c => (
          <div key={c.label} className="glass-panel" style={{ padding: '1.2rem', borderRadius: '12px' }}>
            <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem', color: c.color, marginBottom: '0.5rem' }}>
              {c.icon}
              <span style={{ fontSize: '0.78rem', fontWeight: 600, textTransform: 'uppercase', letterSpacing: '0.05em' }}>{c.label}</span>
            </div>
            <div style={{ fontSize: '1.5rem', fontWeight: 700, color: c.color }}>{c.value}</div>
          </div>
        ))}
      </div>

      {/* Module Tab Bar */}
      <div style={{
        display: 'flex', gap: '0.25rem',
        borderBottom: '2px solid var(--surface-border)',
        overflowX: 'auto', scrollbarWidth: 'none',
        marginBottom: '1.5rem',
        paddingBottom: 0,
      }}>
        {visibleTabs.map(tab => {
          const isActive = activeTab === tab.id;
          return (
            <button
              key={tab.id}
              onClick={() => setActiveTab(tab.id)}
              style={{
                display: 'flex', alignItems: 'center', gap: '0.5rem',
                padding: '0.65rem 1.25rem',
                background: 'transparent', border: 'none',
                borderBottom: isActive ? '2px solid var(--primary-light)' : '2px solid transparent',
                marginBottom: '-2px',
                color: isActive ? 'var(--primary-light)' : 'var(--text-tertiary)',
                fontWeight: isActive ? 700 : 400,
                fontSize: '0.9rem', cursor: 'pointer', fontFamily: 'inherit',
                whiteSpace: 'nowrap',
                transition: 'color 0.15s ease, border-color 0.15s ease',
                flexShrink: 0,
              }}
              onMouseEnter={e => { if (!isActive) (e.currentTarget as HTMLButtonElement).style.color = 'var(--text-primary)'; }}
              onMouseLeave={e => { if (!isActive) (e.currentTarget as HTMLButtonElement).style.color = 'var(--text-tertiary)'; }}
            >
              <span style={{ opacity: isActive ? 1 : 0.6, display: 'flex' }}>{tab.icon}</span>
              {tab.label}
            </button>
          );
        })}
      </div>

      {/* ── Suppliers Tab ── */}
      {activeAllowed && activeTab === 'suppliers' && <>

      {/* Upcoming Payment Reminders dashboard card */}
      {upcomingReminders.length > 0 && (
        <div className="glass-panel" style={{ borderRadius: '12px', padding: '0.85rem 1.25rem', marginBottom: '1rem' }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem', marginBottom: remindersExpanded || upcomingReminders.length <= 3 ? '0.65rem' : 0, flexWrap: 'wrap' }}>
            <Bell size={15} style={{ color: '#f59e0b', flexShrink: 0 }} />
            <span style={{ fontWeight: 700, fontSize: '0.88rem', color: 'var(--text-primary)' }}>Upcoming Payment Reminders</span>
            <span style={{ fontSize: '0.74rem', color: 'var(--text-tertiary)' }}>({upcomingReminders.length} pending)</span>
            {upcomingReminders.length > 3 && (
              <button
                onClick={() => setRemindersExpanded(e => !e)}
                style={{ marginLeft: 'auto', background: 'none', border: 'none', cursor: 'pointer', color: 'var(--primary-light)', display: 'flex', alignItems: 'center', gap: '0.25rem', fontSize: '0.78rem', fontWeight: 600 }}
              >
                {remindersExpanded ? <><ChevronDown size={13} /> Collapse</> : <><ChevronRight size={13} /> Show all</>}
              </button>
            )}
          </div>
          {(remindersExpanded || upcomingReminders.length > 0) && (
            <div style={{ display: 'flex', flexDirection: 'column', gap: '0.35rem' }}>
              {(remindersExpanded ? upcomingReminders : upcomingReminders.slice(0, 3)).map(r => {
                const isOverdue = r.reminderDate < todayStr;
                const sc = isOverdue ? '#ef4444' : '#3b82f6';
                return (
                  <button
                    key={r.id}
                    onClick={() => navigate(`/supplier-ledger/${r.supplierId}?tab=reminders&reminderId=${r.id}`)}
                    style={{
                      display: 'flex', alignItems: 'center', gap: '1rem', padding: '0.5rem 0.85rem',
                      borderRadius: '8px', background: 'var(--surface-raised)', border: 'none',
                      cursor: 'pointer', textAlign: 'left', borderLeft: `3px solid ${sc}`,
                      transition: 'background 0.15s',
                    }}
                    onMouseEnter={e => (e.currentTarget.style.background = 'var(--surface-border)')}
                    onMouseLeave={e => (e.currentTarget.style.background = 'var(--surface-raised)')}
                  >
                    <div style={{ flex: 1, minWidth: 0 }}>
                      <div style={{ fontWeight: 600, fontSize: '0.82rem', color: 'var(--text-primary)', display: 'flex', alignItems: 'center', gap: '0.4rem' }}>
                        {r.supplierName}
                        {isOverdue && <span style={{ fontSize: '0.65rem', padding: '0.1rem 0.35rem', borderRadius: '999px', background: '#ef444422', color: '#ef4444', fontWeight: 700 }}>OVERDUE</span>}
                      </div>
                      <div style={{ fontSize: '0.72rem', color: 'var(--text-tertiary)', marginTop: '0.05rem' }}>{r.title}</div>
                    </div>
                    <div style={{ textAlign: 'right', flexShrink: 0 }}>
                      <div style={{ fontSize: '0.68rem', color: '#f59e0b', fontWeight: 600, marginBottom: '0.05rem' }}>
                        Remind: {fmtDate(r.reminderDate)}
                      </div>
                      {r.commitmentDate && r.commitmentDate !== r.reminderDate && (
                        <div style={{ fontSize: '0.68rem', color: '#10b981', fontWeight: 600, marginBottom: '0.05rem' }}>
                          Pay by: {fmtDate(r.commitmentDate)}
                        </div>
                      )}
                      {r.amount > 0 && <div style={{ fontWeight: 700, fontSize: '0.85rem', color: 'var(--text-primary)' }}>{fmtInr(r.amount)}</div>}
                    </div>
                    <ChevronRight size={13} style={{ color: 'var(--text-tertiary)', flexShrink: 0 }} />
                  </button>
                );
              })}
            </div>
          )}
        </div>
      )}

      {/* Controls row: party filter + search + count */}
      <div style={{ display: 'flex', alignItems: 'center', gap: '0.65rem', marginBottom: '0.75rem', flexWrap: 'wrap' }}>
        <div style={{ display: 'flex', gap: '0.3rem' }}>
          {([
            { key: 'all', label: 'All' },
            { key: 'suppliers', label: 'Suppliers' },
            { key: 'transporters', label: 'Transporters' },
          ] as const).map(f => (
            <button
              key={f.key}
              onClick={() => setPartyFilter(f.key)}
              className={partyFilter === f.key ? 'btn btn-primary' : 'btn btn-secondary'}
              style={{ padding: '0.3rem 0.85rem', fontSize: '0.78rem' }}
            >
              {f.label}
            </button>
          ))}
        </div>

        <div style={{ position: 'relative', flex: '1 1 240px', maxWidth: '380px' }}>
          <Search size={14} style={{ position: 'absolute', left: '0.7rem', top: '50%', transform: 'translateY(-50%)', color: 'var(--text-tertiary)', pointerEvents: 'none' }} />
          <input
            className="input-field"
            placeholder="Search by name, phone, email, product, invoice no, batch…"
            value={search}
            onChange={e => setSearch(e.target.value)}
            style={{ paddingLeft: '2.1rem', paddingRight: search ? '2rem' : undefined, margin: 0, height: '36px', fontSize: '0.85rem' }}
          />
          {search && (
            <button onClick={() => setSearch('')}
              style={{ position: 'absolute', right: '0.5rem', top: '50%', transform: 'translateY(-50%)', background: 'none', border: 'none', cursor: 'pointer', color: 'var(--text-tertiary)', display: 'flex' }}>
              <X size={14} />
            </button>
          )}
        </div>

        <span style={{ marginLeft: 'auto', fontSize: '0.78rem', color: 'var(--text-tertiary)', whiteSpace: 'nowrap' }}>
          {sortedSuppliers.length}{q ? ` of ${suppliers.length}` : ''} supplier{sortedSuppliers.length !== 1 ? 's' : ''}
        </span>
      </div>

      {/* Product / invoice-number search results */}
      {productHits.length > 0 && (
        <div className="glass-panel" style={{ borderRadius: '12px', padding: '1rem 1.25rem', marginBottom: '1rem', border: '1px solid hsla(220,70%,55%,0.25)' }}>
          <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem', marginBottom: '0.75rem' }}>
            <Package size={15} color="#4f8ef7" />
            <span style={{ fontWeight: 700, fontSize: '0.9rem', color: 'var(--text-primary)' }}>
              Product Search Results
            </span>
            <span style={{ fontSize: '0.72rem', color: 'var(--text-tertiary)' }}>
              — "{search}" found in {productHits.length} invoice{productHits.length !== 1 ? 's' : ''} across {productHitsBySupplier.length} supplier{productHitsBySupplier.length !== 1 ? 's' : ''}
            </span>
          </div>
          <div style={{ display: 'flex', flexDirection: 'column', gap: '0.6rem' }}>
            {productHitsBySupplier.map(group => (
              <div key={group.supplierId || group.supplierName} style={{ background: 'var(--surface-raised)', borderRadius: '8px', overflow: 'hidden', border: '1px solid var(--surface-border)' }}>
                {/* Supplier header row */}
                <button
                  onClick={() => group.supplierId && navigate(`/supplier-ledger/${group.supplierId}`)}
                  style={{ width: '100%', display: 'flex', alignItems: 'center', gap: '0.5rem', padding: '0.55rem 0.85rem', background: 'none', border: 'none', cursor: group.supplierId ? 'pointer' : 'default', textAlign: 'left' }}
                >
                  <Building2 size={13} color="var(--primary-light)" />
                  <span style={{ fontWeight: 700, fontSize: '0.85rem', color: 'var(--text-primary)' }}>{group.supplierName}</span>
                  <span style={{ fontSize: '0.72rem', color: 'var(--text-tertiary)' }}>{group.invoices.length} invoice{group.invoices.length !== 1 ? 's' : ''}</span>
                  {group.supplierId && <ChevronRight size={13} style={{ marginLeft: 'auto', color: 'var(--text-tertiary)' }} />}
                </button>
                {/* Individual invoice rows */}
                <div style={{ borderTop: '1px solid var(--surface-border)' }}>
                  {group.invoices.map(hit => (
                    <button
                      key={hit.invoiceId}
                      onClick={() => navigate(hit.supplierId ? `/supplier-ledger/${hit.supplierId}?tab=invoices` : `/supplier-invoice?id=${hit.invoiceId}`)}
                      style={{ width: '100%', display: 'flex', alignItems: 'center', gap: '0.75rem', padding: '0.45rem 0.85rem 0.45rem 1.75rem', background: 'none', border: 'none', borderTop: '1px solid var(--surface-border)', cursor: 'pointer', textAlign: 'left', transition: 'background 0.12s' }}
                      onMouseEnter={e => (e.currentTarget.style.background = 'hsla(220,70%,55%,0.06)')}
                      onMouseLeave={e => (e.currentTarget.style.background = 'transparent')}
                    >
                      <FileText size={12} color="#4f8ef7" style={{ flexShrink: 0 }} />
                      <span style={{ fontWeight: 600, fontSize: '0.8rem', color: '#4f8ef7', whiteSpace: 'nowrap' }}>
                        {hit.invoiceNumber}
                      </span>
                      {hit.invoiceDate && (
                        <span style={{ fontSize: '0.75rem', color: 'var(--text-tertiary)', whiteSpace: 'nowrap' }}>
                          {fmtDate(hit.invoiceDate)}
                        </span>
                      )}
                      {hit.matchedProducts.length > 0 && (
                        <span style={{ fontSize: '0.75rem', color: 'var(--text-secondary)', overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>
                          · {hit.matchedProducts.join(', ')}
                        </span>
                      )}
                      <ChevronRight size={12} style={{ marginLeft: 'auto', color: 'var(--text-tertiary)', flexShrink: 0 }} />
                    </button>
                  ))}
                </div>
              </div>
            ))}
          </div>
        </div>
      )}

      {/* Table */}
      {loading ? (
        <div style={{ textAlign: 'center', padding: '3rem', color: 'var(--text-tertiary)' }}>
          <Loader2 size={24} className="animate-spin" style={{ marginBottom: '0.5rem' }} />
          <div>Loading suppliers…</div>
        </div>
      ) : sortedSuppliers.length === 0 ? (
        <div className="glass-panel" style={{ padding: '3rem', textAlign: 'center', color: 'var(--text-tertiary)', borderRadius: '12px' }}>
          <Building2 size={40} style={{ margin: '0 auto 0.75rem', opacity: 0.25 }} />
          {suppliers.length === 0 ? (
            <>
              <div style={{ fontWeight: 600, marginBottom: '0.25rem' }}>No suppliers yet</div>
              <div style={{ fontSize: '0.82rem' }}>Add your first supplier to get started.</div>
            </>
          ) : (
            <>
              <div style={{ fontWeight: 600, marginBottom: '0.25rem' }}>No suppliers match "{search}"</div>
              <div style={{ fontSize: '0.82rem' }}>Try a different name, phone, email, product or invoice number.</div>
            </>
          )}
        </div>
      ) : (
        <div className="glass-panel" style={{ borderRadius: '12px', overflow: 'hidden' }}>
          <div style={{ overflowX: 'auto' }}>
            <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '0.85rem' }}>
              <thead>
                <tr>
                  <th style={{ ...thStyle('name', 'left'), paddingLeft: '1rem' }} onClick={() => handleSort('name')}>
                    Company{sortIndicator('name')}
                  </th>
                  <th style={thStyle('invoiced')} onClick={() => handleSort('invoiced')}>
                    Total Invoiced{sortIndicator('invoiced')}
                  </th>
                  <th style={thStyle('paid')} onClick={() => handleSort('paid')}>
                    Total Paid{sortIndicator('paid')}
                  </th>
                  <th style={thStyle('outstanding')} onClick={() => handleSort('outstanding')}>
                    Outstanding{sortIndicator('outstanding')}
                  </th>
                  <th style={thStyle('nextPayment')} onClick={() => handleSort('nextPayment')}>
                    Next Payment{sortIndicator('nextPayment')}
                  </th>
                  <th style={{ ...thStyle('name', 'left'), cursor: 'default', color: 'var(--text-tertiary)' }}>
                    Reminders
                  </th>
                </tr>
              </thead>
              <tbody>
                {sortedSuppliers.map((sup, i) => {
                  const reminders = remindersBySupplierId.get(sup.id) ?? [];
                  const nextReminder = reminders[0];
                  const isOverdue = nextReminder && nextReminder.reminderDate < todayStr;
                  const dateColor = isOverdue ? '#ef4444' : '#3b82f6';
                  const rowBg = i % 2 === 0 ? 'transparent' : 'var(--surface-raised)';

                  return (
                    <tr
                      key={sup.id}
                      onClick={() => navigate(`/supplier-ledger/${sup.id}`)}
                      style={{ borderTop: '1px solid var(--surface-border)', background: rowBg, transition: 'background 0.1s', cursor: 'pointer' }}
                      onMouseEnter={e => (e.currentTarget.style.background = 'hsla(152,60%,40%,0.06)')}
                      onMouseLeave={e => (e.currentTarget.style.background = rowBg)}
                    >
                      {/* Company */}
                      <td style={{ padding: '0.6rem 0.75rem 0.6rem 1rem' }}>
                        <button
                          onClick={() => navigate(`/supplier-ledger/${sup.id}`)}
                          style={{ background: 'none', border: 'none', cursor: 'pointer', textAlign: 'left', padding: 0, display: 'flex', alignItems: 'center', gap: '0.45rem' }}
                        >
                          <Building2 size={14} style={{ color: 'var(--primary-light)', flexShrink: 0 }} />
                          <span style={{ fontWeight: 600, color: 'var(--text-primary)' }}>{sup.name}</span>
                          {sup.supplierType === 'Transporter' && (
                            <span style={{ fontSize: '0.63rem', padding: '0.1rem 0.35rem', borderRadius: '999px', background: 'hsla(220,70%,55%,0.12)', color: '#4f8ef7', fontWeight: 700, flexShrink: 0 }}>
                              TRANSPORT
                            </span>
                          )}
                        </button>
                      </td>

                      {/* Total Invoiced */}
                      <td style={{ padding: '0.6rem 0.75rem', textAlign: 'right', color: 'var(--text-secondary)', fontWeight: 500 }}>
                        {fmtInr(sup.totalInvoiced ?? 0)}
                      </td>

                      {/* Total Paid */}
                      <td style={{ padding: '0.6rem 0.75rem', textAlign: 'right', color: '#10b981', fontWeight: 600 }}>
                        {fmtInr(sup.totalPaid ?? 0)}
                      </td>

                      {/* Outstanding */}
                      <td style={{ padding: '0.6rem 0.75rem', textAlign: 'right' }}>
                        <span style={{ fontWeight: 700, color: sup.outstandingBalance > 0 ? '#ff4d4f' : '#10b981' }}>
                          {fmtInr(sup.outstandingBalance)}
                        </span>
                      </td>

                      {/* Next Payment Date */}
                      <td style={{ padding: '0.6rem 0.75rem', textAlign: 'right', whiteSpace: 'nowrap' }}>
                        {nextReminder ? (
                          <span style={{ color: dateColor, fontSize: '0.82rem', fontWeight: 600 }}>
                            {fmtDate(nextReminder.reminderDate)}
                            {isOverdue && (
                              <span style={{ marginLeft: '0.35rem', fontSize: '0.63rem', padding: '0.05rem 0.3rem', borderRadius: '999px', background: '#ef444422', color: '#ef4444', fontWeight: 700 }}>
                                overdue
                              </span>
                            )}
                          </span>
                        ) : (
                          <span style={{ color: 'var(--text-tertiary)' }}>—</span>
                        )}
                      </td>

                      {/* Payment Reminder */}
                      <td style={{ padding: '0.6rem 0.75rem' }}>
                        {reminders.length > 0 ? (
                          <button
                            onClick={() => navigate(`/supplier-ledger/${sup.id}?tab=reminders`)}
                            style={{
                              background: 'hsla(220,70%,55%,0.1)', border: '1px solid hsla(220,70%,55%,0.25)',
                              borderRadius: '999px', cursor: 'pointer', padding: '0.2rem 0.6rem',
                              display: 'inline-flex', alignItems: 'center', gap: '0.3rem',
                              color: '#4f8ef7', fontWeight: 600, fontSize: '0.76rem',
                            }}
                          >
                            <Bell size={11} />
                            {reminders.length} Upcoming
                          </button>
                        ) : (
                          <span style={{ color: 'var(--text-tertiary)', fontSize: '0.78rem' }}>No Active</span>
                        )}
                      </td>

                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        </div>
      )}

      </> /* end Suppliers tab */}

      {/* ── Payments Tab (supplier invoices list) ── */}
      {activeAllowed && activeTab === 'payments' && (
        <div>
          <div style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center', marginBottom: '1rem', flexWrap: 'wrap', gap: '0.75rem' }}>
            <h2 style={{ fontSize: '1.1rem', fontWeight: 700, margin: 0 }}>Supplier Invoices</h2>
            <div style={{ display: 'flex', gap: '0.5rem', flexWrap: 'wrap' }}>
              <button className="btn btn-secondary" onClick={exportPurchasePdfs} disabled={!!exportProgress || filteredBills.length === 0}
                title="Download every bill shown below as PDFs in one ZIP, with a purchase register"
                style={{ display: 'flex', alignItems: 'center', gap: '0.5rem', fontSize: '0.85rem', opacity: filteredBills.length === 0 ? 0.5 : 1 }}>
                {exportProgress
                  ? <><Loader2 size={15} className="animate-spin" /> Creating PDFs {exportProgress.done}/{exportProgress.total}</>
                  : <><Download size={15} /> Export PDFs (ZIP)</>}
              </button>
              <button className="btn btn-primary" onClick={() => navigate('/supplier-invoice')} style={{ display: 'flex', alignItems: 'center', gap: '0.5rem', fontSize: '0.85rem' }}>
                <Plus size={15} /> Record Invoice
              </button>
            </div>
          </div>
          {liveBills.length > 0 && (
            <div className="glass-panel" style={{ padding: '1rem 1.25rem', marginBottom: '1rem', borderRadius: '12px' }}>
              <BillExportFilters value={billFilters} onChange={setBillFilters} partyOptions={billPartyOptions} partyNoun="Supplier" gstCounts={billGstCounts}
                payment={billPayFilter} onPaymentChange={setBillPayFilter} paymentCounts={billPaid ? billPaymentCounts : undefined} />
              <div style={{ marginTop: '0.75rem', display: 'flex', gap: '1.25rem', flexWrap: 'wrap', fontSize: '0.8rem', color: 'var(--text-secondary)' }}>
                <span><strong style={{ color: 'var(--text-primary)' }}>{filteredBills.length}</strong> bill{filteredBills.length !== 1 ? 's' : ''} · {periodLabel(billFilters)}</span>
                <span>Taxable <strong style={{ color: 'var(--text-primary)' }}>{fmtInr(Math.round(billTotals.taxable))}</strong></span>
                <span>GST <strong style={{ color: 'var(--text-primary)' }}>{fmtInr(Math.round(billTotals.tax))}</strong></span>
                <span>Total <strong style={{ color: 'var(--text-primary)' }}>{fmtInr(Math.round(billTotals.total))}</strong></span>
              </div>
            </div>
          )}
          {filteredBills.length === 0 ? (
            <div className="glass-panel" style={{ padding: '3rem', textAlign: 'center', color: 'var(--text-tertiary)', borderRadius: '12px' }}>
              <FileText size={36} style={{ margin: '0 auto 0.75rem', opacity: 0.25 }} />
              <div style={{ fontWeight: 600, marginBottom: '0.25rem' }}>{liveBills.length === 0 ? 'No invoices recorded yet' : 'No bills match these filters'}</div>
              <div style={{ fontSize: '0.82rem' }}>{liveBills.length === 0 ? 'Record a supplier invoice to get started.' : hasActiveBillFilters(billFilters) ? 'Try a different month or clear the filters.' : ''}</div>
            </div>
          ) : (
            <div className="glass-panel" style={{ borderRadius: '12px', overflow: 'hidden' }}>
              <div style={{ overflowX: 'auto' }}>
                <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '0.85rem' }}>
                  <thead>
                    <tr>
                      {['Invoice #', 'Supplier', 'GSTIN', 'Date', 'Amount', 'Payment', ''].map(h => (
                        <th key={h} style={{ padding: '0.6rem 0.75rem', fontWeight: 700, fontSize: '0.71rem', color: 'var(--text-tertiary)', textTransform: 'uppercase', letterSpacing: '0.05em', textAlign: h === 'Amount' ? 'right' : 'left', background: 'var(--surface-raised)', borderBottom: '2px solid var(--surface-border)', whiteSpace: 'nowrap' }}>
                          {h}
                        </th>
                      ))}
                    </tr>
                  </thead>
                  <tbody>
                    {filteredBills.map((inv, i) => {
                      const rowBg = i % 2 === 0 ? 'transparent' : 'var(--surface-raised)';
                      const invNum = inv.supplierInvoiceNumber || inv.internalPurchaseId || inv.id.slice(0, 8).toUpperCase();
                      const totalAmt = inv.lines?.reduce((s: number, l: any) => s + (Number(l.finalAmount) || Number(l.amount) || 0), 0) || inv.grandTotal || 0;
                      return (
                        <tr key={inv.id} style={{ borderTop: '1px solid var(--surface-border)', background: rowBg, cursor: 'pointer', transition: 'background 0.1s' }}
                          onClick={() => navigate(inv.supplierId ? `/supplier-ledger/${inv.supplierId}?tab=invoices` : `/supplier-invoice?id=${inv.id}`)}
                          onMouseEnter={e => (e.currentTarget.style.background = 'hsla(152,60%,40%,0.06)')}
                          onMouseLeave={e => (e.currentTarget.style.background = rowBg)}>
                          <td style={{ padding: '0.6rem 0.75rem', fontWeight: 600, color: 'var(--primary-light)' }}>{invNum}</td>
                          <td style={{ padding: '0.6rem 0.75rem', color: 'var(--text-primary)' }}>{inv.supplierName || '—'}</td>
                          <td style={{ padding: '0.6rem 0.75rem', fontSize: '0.78rem', fontFamily: 'ui-monospace, SFMono-Regular, Menlo, monospace', whiteSpace: 'nowrap' }}>
                            {(() => {
                              const g = billGstin(inv);
                              if (!g.gstin) return <span style={{ color: 'var(--text-tertiary)' }}>—</span>;
                              const ok = gstinStatus(g.gstin) === 'valid';
                              return (
                                <span title={!ok ? 'GSTIN format looks wrong — fix it on the bill or supplier profile' : g.fromProfile ? 'Not on this bill — taken from the supplier profile' : undefined}
                                  style={{ display: 'inline-flex', alignItems: 'center', gap: '0.25rem', color: ok ? 'var(--text-primary)' : '#ef4444' }}>
                                  {!ok && <AlertTriangle size={12} />}{g.gstin}
                                  {g.fromProfile && <span style={{ fontSize: '0.62rem', fontWeight: 700, color: 'var(--text-tertiary)' }}>PROFILE</span>}
                                </span>
                              );
                            })()}
                          </td>
                          <td style={{ padding: '0.6rem 0.75rem', color: 'var(--text-secondary)', whiteSpace: 'nowrap' }}>{formatIsoDate(purchaseBillIso(inv))}</td>
                          <td style={{ padding: '0.6rem 0.75rem', textAlign: 'right', fontWeight: 600 }}>{fmtInr(totalAmt)}</td>
                          <td style={{ padding: '0.6rem 0.75rem', whiteSpace: 'nowrap' }}>
                            {(() => {
                              const pi = billPaid?.get(inv.id);
                              if (!pi) return <span style={{ color: 'var(--text-tertiary)' }}>{billPaid ? '—' : '…'}</span>;
                              return pi.fullyPaid
                                ? <span style={{ fontSize: '0.72rem', fontWeight: 700, padding: '0.15rem 0.55rem', borderRadius: '99px', background: 'rgba(16,185,129,0.12)', color: '#10b981' }}>Paid</span>
                                : <span title={`Paid ${fmtInr(pi.paid)} of ${fmtInr(pi.amount)} (supplier payments applied to oldest dues first)`}
                                    style={{ fontSize: '0.72rem', fontWeight: 700, padding: '0.15rem 0.55rem', borderRadius: '99px', background: 'rgba(239,68,68,0.10)', color: '#ef4444' }}>Due {fmtInr(Math.round(pi.due))}</span>;
                            })()}
                          </td>
                          <td style={{ padding: '0.6rem 0.75rem' }}><ChevronRight size={14} style={{ color: 'var(--text-tertiary)' }} /></td>
                        </tr>
                      );
                    })}
                  </tbody>
                </table>
              </div>
            </div>
          )}
        </div>
      )}

      {/* ── Reminders Tab ── */}
      {activeAllowed && activeTab === 'reminders' && (
        <div>
          <h2 style={{ fontSize: '1.1rem', fontWeight: 700, margin: '0 0 1rem' }}>Payment Reminders</h2>
          {upcomingReminders.length === 0 ? (
            <div className="glass-panel" style={{ padding: '3rem', textAlign: 'center', color: 'var(--text-tertiary)', borderRadius: '12px' }}>
              <Bell size={36} style={{ margin: '0 auto 0.75rem', opacity: 0.25 }} />
              <div style={{ fontWeight: 600, marginBottom: '0.25rem' }}>No active reminders</div>
              <div style={{ fontSize: '0.82rem' }}>Open a supplier's detail page to set a payment reminder.</div>
            </div>
          ) : (
            <div style={{ display: 'flex', flexDirection: 'column', gap: '0.5rem' }}>
              {upcomingReminders.map(r => {
                const isOverdue = r.reminderDate < todayStr;
                const sc = isOverdue ? '#ef4444' : '#3b82f6';
                return (
                  <button
                    key={r.id}
                    onClick={() => navigate(`/supplier-ledger/${r.supplierId}?tab=reminders&reminderId=${r.id}`)}
                    style={{
                      display: 'flex', alignItems: 'center', gap: '1rem', padding: '0.75rem 1rem',
                      borderRadius: '10px', background: 'var(--surface-raised)', border: '1px solid var(--surface-border)',
                      cursor: 'pointer', textAlign: 'left', borderLeft: `4px solid ${sc}`,
                      transition: 'background 0.15s',
                    }}
                    onMouseEnter={e => (e.currentTarget.style.background = 'var(--surface-border)')}
                    onMouseLeave={e => (e.currentTarget.style.background = 'var(--surface-raised)')}
                  >
                    <div style={{ flex: 1, minWidth: 0 }}>
                      <div style={{ fontWeight: 700, fontSize: '0.9rem', color: 'var(--text-primary)', display: 'flex', alignItems: 'center', gap: '0.4rem' }}>
                        {r.supplierName}
                        {isOverdue && <span style={{ fontSize: '0.65rem', padding: '0.1rem 0.4rem', borderRadius: '999px', background: '#ef444422', color: '#ef4444', fontWeight: 700 }}>OVERDUE</span>}
                      </div>
                      <div style={{ fontSize: '0.78rem', color: 'var(--text-tertiary)', marginTop: '0.15rem' }}>{r.title}</div>
                    </div>
                    <div style={{ textAlign: 'right', flexShrink: 0 }}>
                      <div style={{ fontSize: '0.72rem', color: '#f59e0b', fontWeight: 600, marginBottom: '0.1rem' }}>Remind: {fmtDate(r.reminderDate)}</div>
                      {r.commitmentDate && r.commitmentDate !== r.reminderDate && (
                        <div style={{ fontSize: '0.72rem', color: '#10b981', fontWeight: 600, marginBottom: '0.1rem' }}>Pay by: {fmtDate(r.commitmentDate)}</div>
                      )}
                      {r.amount > 0 && <div style={{ fontWeight: 700, fontSize: '0.9rem', color: 'var(--text-primary)' }}>{fmtInr(r.amount)}</div>}
                    </div>
                    <ChevronRight size={14} style={{ color: 'var(--text-tertiary)', flexShrink: 0 }} />
                  </button>
                );
              })}
            </div>
          )}
        </div>
      )}

      {/* ── Reports Tab ── */}
      {activeAllowed && activeTab === 'reports' && (
        <div>
          <h2 style={{ fontSize: '1.1rem', fontWeight: 700, margin: '0 0 1rem' }}>Supplier Reports</h2>

          {/* Summary cards — follow the search and filters below */}
          <div style={{ display: 'grid', gridTemplateColumns: 'repeat(auto-fit, minmax(200px, 1fr))', gap: '1rem', marginBottom: '1rem' }}>
            {[
              { label: 'Total Suppliers', value: reportTotals.suppliers, color: 'var(--primary-light)', icon: <Building2 size={18} />, hint: 'Suppliers in the report (transporters counted separately)' },
              { label: 'Transporters', value: reportTotals.transporters, color: '#8b5cf6', icon: <Truck size={18} />, hint: 'Transporters in the report' },
              { label: 'Overdue Reminders', value: reportTotals.overdueReminders, color: '#ef4444', icon: <Bell size={18} />, hint: 'Open payment reminders whose reminder date has passed' },
              { label: 'Total Invoices', value: reportTotals.billCount, color: '#f59e0b', icon: <FileText size={18} />, hint: reportWithPeriod ? 'Supplier bills dated in the period' : 'Supplier bills on record (deleted ones left out)' },
            ].map(c => (
              <div key={c.label} className="glass-panel" title={c.hint} style={{ padding: '1.2rem', borderRadius: '12px' }}>
                <div style={{ display: 'flex', alignItems: 'center', gap: '0.5rem', color: c.color, marginBottom: '0.5rem' }}>
                  {c.icon}
                  <span style={{ fontSize: '0.78rem', fontWeight: 600, textTransform: 'uppercase', letterSpacing: '0.05em' }}>{c.label}</span>
                </div>
                <div style={{ fontSize: '1.75rem', fontWeight: 700, color: c.color }}>{report ? c.value : '…'}</div>
              </div>
            ))}
          </div>

          {/* Search + filters + export */}
          <div className="glass-panel sr-toolbar" style={{ padding: '1rem 1.25rem', marginBottom: '1rem', borderRadius: '12px', display: 'flex', gap: '0.75rem 1rem', flexWrap: 'wrap', alignItems: 'center' }}>
            <div style={{ flex: '1 1 260px', position: 'relative', minWidth: 0 }}>
              <Search size={16} style={{ position: 'absolute', left: '0.85rem', top: '50%', transform: 'translateY(-50%)', color: 'var(--text-tertiary)', pointerEvents: 'none' }} />
              <input type="text" className="input-field" value={reportSearch} onChange={e => setReportSearch(e.target.value)}
                placeholder="Search supplier name, mobile, email, GSTIN or address…" aria-label="Search suppliers"
                style={{ paddingLeft: '2.2rem', paddingRight: '2.2rem', margin: 0, height: '38px' }} />
              {reportSearch && (
                <button type="button" className="sr-search-clear" onClick={() => setReportSearch('')} title="Clear search" aria-label="Clear search">
                  <X size={15} />
                </button>
              )}
            </div>
            {reportFiltersActive && (
              <button type="button" className="sr-reset" onClick={clearReportFilters} style={{ marginLeft: 0 }} title="Clear search and every filter">
                <X size={14} /> Clear all
              </button>
            )}
            <span aria-live="polite" style={{ color: 'var(--text-tertiary)', fontSize: '0.82rem', marginLeft: 'auto', whiteSpace: 'nowrap' }}>
              {!report ? 'Loading…' : reportRows.length !== reportScopeCount
                ? `${reportRows.length} of ${reportScopeCount} suppliers`
                : `${reportRows.length} supplier${reportRows.length === 1 ? '' : 's'}`}
            </span>
            <div ref={reportMenuRef} className="sr-export-anchor">
              <button type="button" className="sr-export-btn sr-export-btn--outline" style={{ height: '36px' }}
                onClick={() => setReportMenuOpen(open => !open)}
                disabled={reportExporting || !report || reportRows.length === 0}
                title={!report ? 'Loading the report…' : reportRows.length === 0 ? 'No suppliers to export with the current search and filters' : 'Download the report shown, in this order, as PDF, Excel or CSV'}
                aria-haspopup="menu" aria-expanded={reportMenuOpen}>
                {reportExporting
                  ? <><Loader2 size={15} className="animate-spin" /> Exporting…</>
                  : <><Download size={15} /> Export <span className="sr-export-sep" aria-hidden="true" /> <ChevronDown size={15} className="sr-export-chevron" /></>}
              </button>
              {reportMenuOpen && reportRows.length > 0 && (
                <div role="menu" className="sr-export-menu">
                  <div className="sr-export-menu-head">{reportRows.length} supplier{reportRows.length === 1 ? '' : 's'}</div>
                  {REPORT_EXPORT_OPTIONS.map(({ format, label, Icon }) => (
                    <button key={format} type="button" role="menuitem" className="sr-export-option" onClick={() => exportReport(format)}>
                      <span className="sr-export-option-icon" data-format={format}><Icon size={16} /></span>
                      <span className="sr-export-option-label">{label}</span>
                    </button>
                  ))}
                </div>
              )}
            </div>
            <div style={{ flexBasis: '100%', borderTop: '1px solid var(--surface-border)', paddingTop: '0.85rem' }}>
              <BillExportFilters value={reportFilters} onChange={setReportFilters} partyOptions={reportPartyOptions} partyNoun="Supplier"
                gstCounts={report ? reportCounts.gst : undefined}
                payment={reportPay} onPaymentChange={setReportPay} paymentCounts={report ? reportCounts.pay : undefined}>
                <FilterLabel inline><Layers size={13} /> Type</FilterLabel>
                <Seg options={[['all', 'All'], ['suppliers', 'Suppliers'], ['transporters', 'Transporters']]} value={reportType} onPick={setReportType} />
                <FilterLabel inline><Bell size={13} /> Reminders</FilterLabel>
                <Seg
                  options={[['all', 'All'], ['overdue', report ? `Overdue (${reportCounts.overdue.overdue})` : 'Overdue'], ['none', report ? `None overdue (${reportCounts.overdue.none})` : 'None overdue']]}
                  value={reportOverdue} onPick={setReportOverdue} />
              </BillExportFilters>
              {report && (
                <div style={{ marginTop: '0.75rem', display: 'flex', gap: '0.4rem 1.25rem', flexWrap: 'wrap', fontSize: '0.8rem', color: 'var(--text-secondary)' }}>
                  <span><strong style={{ color: 'var(--text-primary)' }}>{reportRows.length}</strong> supplier{reportRows.length === 1 ? '' : 's'} · {periodLabel(reportFilters)}</span>
                  {reportWithPeriod && <span>Opening <strong style={{ color: 'var(--text-primary)' }}>{fmtInrFull(reportTotals.opening)}</strong></span>}
                  <span>Invoiced <strong style={{ color: 'var(--text-primary)' }}>{fmtInrFull(reportTotals.invoiced)}</strong></span>
                  <span>Paid <strong style={{ color: '#10b981' }}>{fmtInrFull(reportTotals.paid)}</strong></span>
                  {reportTotals.debitNotes !== 0 && <span>Debit notes <strong style={{ color: '#3b82f6' }}>{fmtInrFull(reportTotals.debitNotes)}</strong></span>}
                  <span>{reportWithPeriod ? 'Closing' : 'Outstanding'} <strong style={{ color: reportTotals.closing > 0.5 ? '#ff4d4f' : 'var(--text-primary)' }}>{fmtInrFull(reportTotals.closing)}</strong></span>
                  {reportTotals.overdueReminders > 0 && <span>Overdue reminders <strong style={{ color: '#ef4444' }}>{reportTotals.overdueReminders} · {fmtInrFull(reportTotals.overdueAmount)}</strong></span>}
                </div>
              )}
            </div>
          </div>

          {/* Notes that affect how the figures reconcile */}
          {report && (() => {
            const u = report.unlinked;
            const unlinkedTotal = u.purchaseOrders + u.invoices + u.payments + u.debitNotes;
            const differs = report.rows.filter(r => r.savedTotalDiffers).length;
            const notes = [
              ledgerDocs?.debitNotes === null ? 'Debit notes could not be read, so balances here are shown without them.' : '',
              reportWithPeriod ? 'Showing suppliers with a PO, bill, payment or debit note dated in the period. Opening is the balance before the period; Closing = Opening + Invoiced − Paid − Debit notes.' : '',
              unlinkedTotal > 0 ? `${unlinkedTotal} record${unlinkedTotal === 1 ? ' is' : 's are'} not linked to any supplier on file and ${unlinkedTotal === 1 ? 'is' : 'are'} not counted (${[u.purchaseOrders && `${u.purchaseOrders} PO`, u.invoices && `${u.invoices} bill`, u.payments && `${u.payments} payment`, u.debitNotes && `${u.debitNotes} debit note`].filter(Boolean).join(', ')}).` : '',
              differs > 0 ? `${differs} supplier${differs === 1 ? '’s' : 's’'} saved total on the Suppliers tab differs from ${differs === 1 ? 'its' : 'their'} records (marked •). This report, like the supplier page, uses the records.` : '',
            ].filter(Boolean);
            return notes.length > 0 && (
              <div style={{ display: 'flex', gap: '0.5rem', alignItems: 'flex-start', padding: '0.6rem 0.9rem', marginBottom: '1rem', borderRadius: '10px', background: 'hsla(220,70%,55%,0.08)', border: '1px solid hsla(220,70%,55%,0.2)', fontSize: '0.78rem', color: 'var(--text-secondary)' }}>
                <Info size={14} style={{ color: '#4f8ef7', flexShrink: 0, marginTop: '0.1rem' }} />
                <div style={{ display: 'flex', flexDirection: 'column', gap: '0.2rem' }}>{notes.map(n => <span key={n}>{n}</span>)}</div>
              </div>
            );
          })()}

          {/* Supplier-wise report */}
          {ledgerDocsFailed && !report ? (
            <div className="glass-panel" style={{ padding: '2.5rem', textAlign: 'center', color: '#ef4444', borderRadius: '12px' }}>
              <AlertTriangle size={32} style={{ margin: '0 auto 0.75rem' }} />
              <div style={{ fontWeight: 600, marginBottom: '0.25rem' }}>Could not load the supplier records</div>
              <div style={{ fontSize: '0.82rem', color: 'var(--text-tertiary)' }}>Check your connection and open the Reports tab again.</div>
            </div>
          ) : !report || loading ? (
            <div style={{ textAlign: 'center', padding: '3rem', color: 'var(--text-tertiary)' }}>
              <Loader2 size={24} className="animate-spin" style={{ marginBottom: '0.5rem' }} />
              <div>Building supplier report…</div>
            </div>
          ) : reportRows.length === 0 ? (
            <div className="glass-panel" style={{ padding: '3rem', textAlign: 'center', color: 'var(--text-tertiary)', borderRadius: '12px' }}>
              <BarChart3 size={36} style={{ margin: '0 auto 0.75rem', opacity: 0.25 }} />
              <div style={{ fontWeight: 600, marginBottom: '0.25rem' }}>{suppliers.length === 0 ? 'No suppliers yet' : 'No suppliers match the current search and filters'}</div>
              <div style={{ fontSize: '0.82rem' }}>{suppliers.length === 0 ? 'Add a supplier to see the report.' : reportFiltersActive ? 'Try a different period or clear the filters.' : ''}</div>
            </div>
          ) : (
            <div className="glass-panel" style={{ borderRadius: '12px', overflow: 'hidden' }}>
              <div style={{ overflowX: 'auto' }}>
                <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: '0.85rem' }}>
                  <thead>
                    <tr>
                      {reportTh('name', 'Supplier', 'left')}
                      {reportTh('bills', 'POs / Bills')}
                      {reportTh(null, 'Unpaid Bills')}
                      {reportTh(null, 'Payments')}
                      {reportWithPeriod && reportTh(null, 'Opening')}
                      {reportTh('invoiced', 'Invoiced')}
                      {reportTh('paid', 'Paid')}
                      {reportTh('debitNotes', 'Debit Notes')}
                      {reportTh('closing', reportWithPeriod ? 'Closing' : 'Outstanding')}
                      {reportTh(null, 'Status', 'left')}
                      {reportTh('lastPayment', 'Last Payment')}
                      {reportTh('overdue', 'Reminders', 'left')}
                    </tr>
                  </thead>
                  <tbody>
                    {reportRows.map((r, i) => {
                      const rowBg = i % 2 === 0 ? 'transparent' : 'var(--surface-raised)';
                      const statusColor = r.status === 'due' ? '#ef4444' : r.status === 'advance' ? '#3b82f6' : '#10b981';
                      const td: React.CSSProperties = { padding: '0.6rem 0.75rem', textAlign: 'right', whiteSpace: 'nowrap' };
                      return (
                        <tr key={r.id} onClick={() => navigate(`/supplier-ledger/${r.id}`)}
                          style={{ borderTop: '1px solid var(--surface-border)', background: rowBg, cursor: 'pointer', transition: 'background 0.1s' }}
                          onMouseEnter={e => (e.currentTarget.style.background = 'hsla(152,60%,40%,0.06)')}
                          onMouseLeave={e => (e.currentTarget.style.background = rowBg)}>
                          <td style={{ padding: '0.6rem 0.75rem 0.6rem 1rem', minWidth: '200px' }}>
                            <div style={{ display: 'flex', alignItems: 'center', gap: '0.4rem', fontWeight: 600, color: 'var(--text-primary)' }}>
                              <span style={{ overflowWrap: 'anywhere' }}>{r.name}</span>
                              {r.isTransporter && <span style={{ fontSize: '0.63rem', padding: '0.1rem 0.35rem', borderRadius: '999px', background: 'hsla(263,70%,60%,0.14)', color: '#8b5cf6', fontWeight: 700, flexShrink: 0 }}>TRANSPORT</span>}
                              {r.savedTotalDiffers && <span title="Saved total on the Suppliers tab differs from the records" style={{ color: '#f59e0b', fontWeight: 800 }}>•</span>}
                            </div>
                            <div style={{ fontSize: '0.72rem', color: 'var(--text-tertiary)', marginTop: '0.1rem' }}>
                              {[r.phone, r.gstin].filter(Boolean).join(' · ') || r.email || '—'}
                            </div>
                          </td>
                          <td style={{ ...td, color: 'var(--text-secondary)' }} title={`${r.poCount} purchase order(s), ${r.billCount} supplier bill(s)`}>{r.poCount} / {r.billCount}</td>
                          <td style={{ ...td, color: r.unpaidBills ? '#f59e0b' : 'var(--text-tertiary)', fontWeight: r.unpaidBills ? 700 : 400 }}
                            title="Bills not yet fully paid (payments settle linked bills first, then the oldest dues — as on the Invoices tab)">
                            {r.unpaidBills === null ? '…' : r.billCount ? `${r.unpaidBills} of ${r.billCount}` : '—'}
                          </td>
                          <td style={{ ...td, color: 'var(--text-secondary)' }}>{r.paymentCount}</td>
                          {reportWithPeriod && <td style={{ ...td, color: 'var(--text-secondary)' }}>{fmtInrFull(r.opening)}</td>}
                          <td style={{ ...td, color: 'var(--text-secondary)', fontWeight: 500 }}>{fmtInrFull(r.invoiced)}</td>
                          <td style={{ ...td, color: '#10b981', fontWeight: 600 }}>{fmtInrFull(r.paid)}</td>
                          <td style={{ ...td, color: r.debitNotes ? '#3b82f6' : 'var(--text-tertiary)' }}>{fmtInrFull(r.debitNotes)}</td>
                          <td style={{ ...td, fontWeight: 700, color: r.closing > 0.5 ? '#ff4d4f' : r.closing < -0.5 ? '#3b82f6' : '#10b981' }}>{fmtInrFull(r.closing)}</td>
                          <td style={{ ...td, textAlign: 'left' }}>
                            <span style={{ fontSize: '0.72rem', fontWeight: 700, padding: '0.15rem 0.55rem', borderRadius: '99px', background: `${statusColor}1a`, color: statusColor }}>
                              {REPORT_STATUS_LABEL[r.status]}
                            </span>
                          </td>
                          <td style={{ ...td, color: 'var(--text-secondary)' }}>{formatIsoDate(r.lastPaymentDate)}</td>
                          <td style={{ ...td, textAlign: 'left' }}>
                            {r.overdueReminders > 0 ? (
                              <span style={{ fontSize: '0.72rem', fontWeight: 700, padding: '0.15rem 0.55rem', borderRadius: '99px', background: '#ef444422', color: '#ef4444' }}
                                title={`${r.overdueReminders} overdue of ${r.openReminders} open reminder(s)`}>
                                {r.overdueReminders} overdue{r.overdueAmount ? ` · ${fmtInrFull(r.overdueAmount)}` : ''}
                              </span>
                            ) : r.nextReminderDate ? (
                              <span style={{ fontSize: '0.78rem', color: '#3b82f6', fontWeight: 600 }}>Next {formatIsoDate(r.nextReminderDate)}</span>
                            ) : (
                              <span style={{ fontSize: '0.78rem', color: 'var(--text-tertiary)' }}>None open</span>
                            )}
                          </td>
                        </tr>
                      );
                    })}
                  </tbody>
                  <tfoot>
                    <tr style={{ borderTop: '2px solid var(--surface-border)', background: 'var(--surface-raised)', fontWeight: 700 }}>
                      <td style={{ padding: '0.65rem 0.75rem 0.65rem 1rem', color: 'var(--text-primary)' }}>Total · {reportRows.length} supplier{reportRows.length === 1 ? '' : 's'}</td>
                      <td style={{ padding: '0.65rem 0.75rem', textAlign: 'right', whiteSpace: 'nowrap' }}>{reportTotals.poCount} / {reportTotals.billCount}</td>
                      <td style={{ padding: '0.65rem 0.75rem', textAlign: 'right', whiteSpace: 'nowrap' }}>{reportTotals.unpaidBills ?? '…'}</td>
                      <td style={{ padding: '0.65rem 0.75rem', textAlign: 'right' }}>{reportTotals.paymentCount}</td>
                      {reportWithPeriod && <td style={{ padding: '0.65rem 0.75rem', textAlign: 'right', whiteSpace: 'nowrap' }}>{fmtInrFull(reportTotals.opening)}</td>}
                      <td style={{ padding: '0.65rem 0.75rem', textAlign: 'right', whiteSpace: 'nowrap' }}>{fmtInrFull(reportTotals.invoiced)}</td>
                      <td style={{ padding: '0.65rem 0.75rem', textAlign: 'right', whiteSpace: 'nowrap', color: '#10b981' }}>{fmtInrFull(reportTotals.paid)}</td>
                      <td style={{ padding: '0.65rem 0.75rem', textAlign: 'right', whiteSpace: 'nowrap', color: '#3b82f6' }}>{fmtInrFull(reportTotals.debitNotes)}</td>
                      <td style={{ padding: '0.65rem 0.75rem', textAlign: 'right', whiteSpace: 'nowrap', color: reportTotals.closing > 0.5 ? '#ff4d4f' : 'var(--text-primary)' }}>{fmtInrFull(reportTotals.closing)}</td>
                      <td colSpan={3} style={{ padding: '0.65rem 0.75rem', color: reportTotals.overdueReminders ? '#ef4444' : 'var(--text-tertiary)', fontSize: '0.8rem', whiteSpace: 'nowrap' }}>
                        {reportTotals.overdueReminders ? `${reportTotals.overdueReminders} overdue reminder${reportTotals.overdueReminders === 1 ? '' : 's'} · ${fmtInrFull(reportTotals.overdueAmount)}` : ''}
                      </td>
                    </tr>
                  </tfoot>
                </table>
              </div>
            </div>
          )}
        </div>
      )}

      {/* Add Supplier Modal */}
      {showAddSupplier && (
        <SupplierFormModal
          mode="create"
          onClose={() => setShowAddSupplier(false)}
          onCreated={handleCreated}
        />
      )}
    </div>
  );
}
