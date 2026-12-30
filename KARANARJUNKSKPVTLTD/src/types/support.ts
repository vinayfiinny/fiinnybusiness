// Support Tickets — raised by authenticated business users from the ERP Help
// Center and handled by the platform Super Admin (/super-admin#support). Single
// root-level Firestore collection, deliberately kept separate from payments,
// messages, finance and audit-log data. Identity fields (tenantId, business,
// user) are captured automatically at creation and are never user-editable.

import type { TicketClient } from '../utils/appInstalls';

// Root-level Firestore collection holding every support ticket.
export const SUPPORT_TICKETS_COLLECTION = 'supportTickets';

// Ticket lifecycle. New tickets always start as `open`; only the Super Admin
// advances the status.
export type TicketStatus = 'open' | 'in_progress' | 'resolved' | 'closed';

// Business-user selectable priority.
export type TicketPriority = 'low' | 'medium' | 'high' | 'urgent';

export interface SupportTicket {
    id: string;
    // ── User-supplied content ──
    subject: string;
    category: string;
    description: string;
    priority: TicketPriority;
    // Optional attachment (reuses the tenant-scoped Firebase Storage bucket).
    attachmentUrl?: string;
    attachmentName?: string;
    // ── Auto-captured identity (immutable by the user; enforced in rules) ──
    tenantId: string;
    businessName: string;
    userId: string;      // Firebase Auth uid — the ticket owner (rules scope reads by it)
    userName: string;
    userEmail: string;   // '' for accounts that sign in with a phone number
    // Creator's role id (users/{uid}.role) at the time of raising, verified by
    // firestore.rules on create. Absent on tickets raised before it was captured.
    userRole?: string;
    // App build and phone (or browser) it was raised on. Absent on older tickets.
    client?: TicketClient;
    // ── Admin-managed fields (written only by the Super Admin) ──
    status: TicketStatus;
    adminResponse?: string;
    // Firestore server timestamps — typed `unknown` per the project convention
    // (see JobOpening in types/careers.ts). Read via toDate().
    createdAt?: unknown;
    updatedAt?: unknown;
}

// Limits of the create form. firestore.rules allows a little more, and the
// mobile app uses the same numbers (features/support/support_models.dart).
export const TICKET_SUBJECT_MAX = 150;
export const TICKET_DESCRIPTION_MAX = 3000;

/** What is wrong with a ticket as typed, or null when it can be sent. */
export function ticketProblem(subject: string, description: string): 'subject' | 'description' | null {
    const s = subject.trim();
    const d = description.trim();
    if ((s.match(/\p{L}/gu)?.length ?? 0) < 3 || s.length > TICKET_SUBJECT_MAX) return 'subject';
    if (d.length < 10 || !/\p{L}/u.test(d) || d.length > TICKET_DESCRIPTION_MAX) return 'description';
    return null;
}

// Categories offered in the create-ticket form.
export const TICKET_CATEGORIES = [
    'Billing & Subscription',
    'Technical Issue / Bug',
    'Feature Request',
    'Account & Access',
    'Data & Reports',
    'Field Sales',
    'Other',
] as const;

export const TICKET_PRIORITY_OPTIONS: { value: TicketPriority; label: string }[] = [
    { value: 'low',    label: 'Low' },
    { value: 'medium', label: 'Medium' },
    { value: 'high',   label: 'High' },
    { value: 'urgent', label: 'Urgent' },
];

// Display labels for the built-in role ids (see BuiltInRole in AuthContext).
// 'admin' is the business owner/manufacturer account; 'master' is the legacy
// master-tenant role. Tenant custom roles ('role_<ts>') resolve via that
// tenant's settings/customRoles doc instead.
export const BUILT_IN_ROLE_LABELS: Record<string, string> = {
    admin: 'Admin',
    master: 'Admin',
    analyst: 'Analyst',
    sales: 'Sales',
    retailer: 'Retailer',
    shopkeeper: 'Shopkeeper',
    manufacturer: 'Manufacturer',
    customer: 'Customer',
};

export const TICKET_STATUS_OPTIONS: { value: TicketStatus; label: string }[] = [
    { value: 'open',        label: 'Open' },
    { value: 'in_progress', label: 'In Progress' },
    { value: 'resolved',    label: 'Resolved' },
    { value: 'closed',      label: 'Closed' },
];
