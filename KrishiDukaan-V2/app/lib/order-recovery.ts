import { createHash } from 'node:crypto';
import { getAdminDb } from './firebase-admin';
import { resolveSellerAccount } from './route-server';
import { markAttemptPaid, type AttemptItem } from './payment-attempts';
import { parseVariantWeightKg } from '../utils/weight';
import { ensureOrderInvoice } from './order-invoice';
import { computeLinePricing } from '../utils/gst';
import type { SellerPricing } from './cart-pricing';

/** Creates seller orders from the server-priced checkout after capture. */
export type RecoveryOutcome =
  | { action: 'already_exists'; orderIds: string[] }
  | { action: 'recovered'; orderIds: string[]; addressMissing: boolean }
  | { action: 'skipped'; reason: string }
  | { action: 'refunded' };

const PHONE_RE = /^\+?[0-9]{10,13}$/;

/** Orders already linked to this Razorpay checkout. */
export async function findOrdersForRazorpayOrder(razorpayOrderId: string): Promise<string[]> {
  const db = getAdminDb();
  const snap = await db
    .collection('orders')
    .where('payment.razorpayOrderId', '==', razorpayOrderId)
    .get();
  return snap.docs.map((d) => d.id);
}

type CapturedPayment = {
  razorpayOrderId: string;
  razorpayPaymentId: string;
  amountPaise: number;
};

/** Older clients still write orders themselves. Only a checkout that explicitly
 * delegated order creation can use this path from the webhook or status API. */
export async function finalizeManagedCart(payment: CapturedPayment, ownerUid?: string): Promise<string[] | null> {
  const attempt = await getAdminDb().collection('paymentAttempts').doc(payment.razorpayOrderId).get();
  if (attempt.get('kind') !== 'cart' || attempt.get('serverFinalization') !== true) return null;
  if (ownerUid && attempt.get('userId') !== ownerUid) throw new Error('Checkout owner mismatch');
  const amountPaise = Math.round(Number(attempt.get('amount')) * 100);
  if (!payment.razorpayPaymentId || !Number.isSafeInteger(payment.amountPaise) ||
      payment.amountPaise <= 0 || amountPaise !== payment.amountPaise) {
    throw new Error('Captured amount does not match the saved checkout');
  }
  const outcome = await recoverOrderFromCapturedPayment(payment);
  if (outcome.action === 'skipped') throw new Error(outcome.reason);
  if (outcome.action === 'refunded') return [];
  return outcome.orderIds;
}

export async function recoverOrderFromCapturedPayment(params: CapturedPayment): Promise<RecoveryOutcome> {
  const { razorpayOrderId, razorpayPaymentId, amountPaise } = params;
  const db = getAdminDb();
  const attemptRef = db.collection('paymentAttempts').doc(razorpayOrderId);
  const attemptSnap = await attemptRef.get();
  const managed = attemptSnap.get('serverFinalization') === true;

  if (managed) {
    const existing = attemptSnap.get('finalizedOrderIds') as string[] | undefined;
    if (existing?.length) return { action: 'already_exists', orderIds: existing };
  } else {
    await markAttemptPaid(razorpayOrderId, razorpayPaymentId);
    const existing = await findOrdersForRazorpayOrder(razorpayOrderId);
    if (existing.length) return { action: 'already_exists', orderIds: existing };
  }
  if (!attemptSnap.exists) {
    // Not an order this app created through create-cart-order (a
    // subscription, or something older) — nothing to rebuild from.
    return { action: 'skipped', reason: 'no paymentAttempts record' };
  }
  const attempt = attemptSnap.data() as Record<string, unknown>;

  if (attempt.kind !== 'cart') {
    return { action: 'skipped', reason: `attempt kind is ${String(attempt.kind)}, not cart` };
  }

  const items = (Array.isArray(attempt.items) ? attempt.items : []) as AttemptItem[];
  if (items.length === 0) {
    return { action: 'skipped', reason: 'attempt has no line items' };
  }

  const customerId = String(attempt.userId ?? '');
  const customerName = String(attempt.customerName ?? attempt.userName ?? '').trim();
  const customerPhone = String(attempt.customerPhone ?? attempt.userPhone ?? '').trim();
  const customerAddress = attempt.customerAddress ?? null;
  const addressMissing = !customerAddress;
  const deliveryBySeller = (attempt.deliveryBySeller ?? {}) as Record<string, number>;
  const totalDelivery = Number(attempt.deliveryCharge ?? 0);
  // New clients: the server's own per-seller pricing (items, GST, delivery
  // breakdown), stored by create-cart-order. When present the order is rebuilt
  // from it verbatim, so it carries the GST and delivery detail an invoice
  // needs and its total is exactly what was charged. Legacy attempts have none
  // and fall through to the older subtotal + delivery path.
  const breakdownBySeller = new Map<string, SellerPricing>();
  for (const sp of (Array.isArray(attempt.sellerBreakdown) ? attempt.sellerBreakdown : []) as SellerPricing[]) {
    if (sp && typeof sp.sellerKey === 'string') breakdownBySeller.set(sp.sellerKey, sp);
  }
  const customerDeliveryState = String(attempt.customerDeliveryState ?? '').trim();

  // Group by seller the same way checkout does: phone first, id as fallback.
  const bySeller = new Map<string, AttemptItem[]>();
  for (const it of items) {
    const key = String(it.sellerKey || it.sellerPhone || it.sellerId || '').trim();
    if (!key) {
      if (managed) return { action: 'skipped', reason: 'checkout item has no seller' };
      continue;
    }
    if (!bySeller.has(key)) bySeller.set(key, []);
    bySeller.get(key)!.push(it);
  }
  if (bySeller.size === 0) {
    return { action: 'skipped', reason: 'no item carries a seller key' };
  }

  // Delivery allocation: use the per-seller split if the client sent one;
  // otherwise give the whole charge to a single seller, or split it across
  // sellers in proportion to their subtotals.
  const subtotals = new Map<string, number>();
  let grandSubtotal = 0;
  for (const [key, its] of Array.from(bySeller.entries())) {
    const s = its.reduce((acc, i) => acc + Number(i.lineTotal ?? i.unitPrice * i.qty), 0);
    subtotals.set(key, s);
    grandSubtotal += s;
  }
  const deliveryFor = (key: string): number => {
    if (Object.keys(deliveryBySeller).length > 0) return Number(deliveryBySeller[key] ?? 0);
    if (bySeller.size === 1) return totalDelivery;
    return grandSubtotal > 0
      ? Math.round(((subtotals.get(key) ?? 0) / grandSubtotal) * totalDelivery * 100) / 100
      : 0;
  };

  const now = new Date();
  const nowIso = now.toISOString();
  const orders: Array<{ ref: FirebaseFirestore.DocumentReference; data: Record<string, unknown> }> = [];
  let index = 0;

  for (const [sellerKey, sellerItems] of Array.from(bySeller.entries())) {
    index += 1;
    const orderId = `rcv_${razorpayOrderId}_${index}`;
    const ref = db.collection('orders').doc(orderId);
    const seller = await resolveSellerAccount(sellerKey);
    const sellerType = seller?.collection === 'manufacturers' ? 'manufacturer' : 'retailer';
    const sellerName =
      seller?.shopName || String(sellerItems[0]?.sellerName ?? '').trim() || sellerKey;

    const bd = breakdownBySeller.get(sellerKey);
    const subtotal = bd ? bd.subtotal : subtotals.get(sellerKey) ?? 0;
    const deliveryCharge = bd ? bd.deliveryCharge : deliveryFor(sellerKey);
    const gstAdded = bd ? bd.gstAdded : 0;
    const total = bd?.total ?? Math.round((subtotal + gstAdded + deliveryCharge) * 100) / 100;
    if (managed && (!bd || !Number.isFinite(total))) {
      return { action: 'skipped', reason: 'checkout has no saved seller total' };
    }
    const savings = Number(sellerItems.reduce((sum, item) =>
      sum + (item.originalPrice ? (item.originalPrice - item.unitPrice) * item.qty : 0), 0).toFixed(2));

    orders.push({
      ref,
      data: {
          customerId,
          customerName,
          customerPhone,
          // Both shapes are valid on an order (types/order.ts). When the attempt
          // predates address capture this is an explicit marker rather than a
          // blank, so the seller/admin knows to reach out before dispatching.
          customerAddress: customerAddress ?? 'ADDRESS PENDING — contact customer',
          ...(attempt.deliveryAddress ? { deliveryAddress: attempt.deliveryAddress } : {}),
          sellerId: sellerItems[0]?.sellerId || sellerKey,
          sellerPhone: PHONE_RE.test(sellerKey) ? sellerKey : '',
          sellerName,
          sellerType,
          items: sellerItems.map((i) => {
            const pricing = computeLinePricing({
              unitPrice: i.unitPrice,
              qty: i.qty,
              gstApplicable: i.gstApplicable,
              gstRate: i.gstRate,
              gstIncluded: i.gstIncluded,
            });
            return {
              productId: i.productId,
              catalogId: i.productId,
              ...(i.image ? { image: i.image } : {}),
              ...(i.originalPrice ? { originalPrice: i.originalPrice, discountPct: i.discountPct ?? 0 } : {}),
              name: i.name,
              price: i.unitPrice,
              qty: i.qty,
              quantity: i.qty,
              lineTotal: Number(i.lineTotal ?? i.unitPrice * i.qty),
              ...(i.variantUnit ? { variantUnit: i.variantUnit, variantLabel: i.variantUnit } : {}),
              ...(pricing.applicable
                ? {
                    gstApplicable: true,
                    gstRate: i.gstRate,
                    gstAmount: pricing.gstPerUnit,
                    gstIncluded: pricing.included,
                  }
                : {}),
            };
          }),
          subtotal,
          ...(savings > 0 ? { mrpSubtotal: Number((subtotal + savings).toFixed(2)), totalSavings: savings } : {}),
          totalWeightKg: Number(sellerItems.reduce((sum, item) =>
            sum + item.qty * parseVariantWeightKg(item.variantUnit), 0).toFixed(3)),
          ...(bd && bd.gstTotal > 0 ? { totalGst: bd.gstTotal } : {}),
          ...(gstAdded > 0 ? { totalGstAdded: gstAdded } : {}),
          deliveryCharge,
          ...(bd?.delivery ? { deliveryBreakdown: bd.delivery } : {}),
          ...(customerDeliveryState ? { customerDeliveryState } : {}),
          grandTotal: total,
          total,
          invoiceNumber: `INV-${createHash('sha256').update(orderId).digest('hex').slice(0, 12).toUpperCase()}`,
        deliveryMode: 'delivery',
          status: 'placed',
          statusHistory: [{ status: 'placed', at: nowIso }],
          payment: {
            razorpayOrderId,
            razorpayPaymentId,
            status: 'paid',
            amount: bySeller.size === 1 ? Math.round(amountPaise) / 100 : total,
            paidAt: nowIso,
          },
          // Auditable: this order did not come through the normal client path.
          ...(!managed ? { recovered: {
            by: 'razorpay_webhook',
            at: nowIso,
            addressMissing,
            attemptSource: String(attempt.source ?? 'unknown'),
          } } : {}),
          createdAt: now,
          updatedAt: now,
      },
    });
  }

  if (managed && (addressMissing || !customerId ||
      orders.reduce((sum, order) => sum + Math.round(Number(order.data.grandTotal) * 100), 0) !== amountPaise)) {
    return { action: 'skipped', reason: 'checkout details do not reconcile with capture' };
  }

  const orderIds = orders.map(({ ref }) => ref.id);
  const writeResult = await db.runTransaction(async (tx) => {
    if (managed) {
      const payment = await tx.get(db.collection('razorpayPayments').doc(razorpayPaymentId));
      if (Number(payment.get('amountRefunded') ?? 0) > 0 || payment.get('status') === 'refunded') {
        return 'refunded';
      }
    }
    const existing = await tx.getAll(...orders.map(({ ref }) => ref));
    let wroteOrder = false;
    for (const [index, order] of orders.entries()) {
      if (existing[index].exists) continue;
      tx.create(order.ref, order.data);
      wroteOrder = true;
    }
    if (managed && wroteOrder) {
      tx.update(attemptRef, {
        finalizedOrderIds: orderIds,
        status: 'paid',
        razorpayPaymentId,
        paidAt: now,
        updatedAt: now,
        error: null,
      });
    }
    return wroteOrder ? 'created' : 'already_exists';
  });
  if (writeResult === 'refunded') return { action: 'refunded' };
  if (writeResult === 'already_exists') return { action: 'already_exists', orderIds };
  if (managed) return { action: 'recovered', orderIds, addressMissing };

  // The invoice the customer's WhatsApp link points at. Best effort — it never
  // fails a recovery; the invoice sweep catches anything missed here.
  for (const id of orderIds) {
    await ensureOrderInvoice(id).catch((e) =>
      console.error('[order-recovery] invoice failed', id, e),
    );
  }
  return { action: 'recovered', orderIds, addressMissing };
}
