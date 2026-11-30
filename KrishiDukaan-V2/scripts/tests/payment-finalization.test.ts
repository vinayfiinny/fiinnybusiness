// Run against a local Firestore emulator with FIREBASE_PROJECT_ID=demo-captured-orders.
import assert from 'node:assert/strict';
import { getAdminDb } from '../../app/lib/firebase-admin';
import { createHmac } from 'node:crypto';
import { NextRequest } from 'next/server';

async function main() {
  assert.match(process.env.FIRESTORE_EMULATOR_HOST ?? '', /^127\.0\.0\.1:\d+$/);
  assert.equal(process.env.FIREBASE_PROJECT_ID, 'demo-captured-orders');

  process.env.RAZORPAY_KEY_ID = 'rzp_test_emulator';
  process.env.RAZORPAY_KEY_SECRET = 'unused-local-test-key';
  process.env.RAZORPAY_WEBHOOK_SECRET = 'local-webhook-fixture';
  const { finalizeManagedCart } = await import('../../app/lib/order-recovery');
  const { recordFailureFromRazorpay, markAttemptFailed } = await import('../../app/lib/payment-attempts');
  const { POST: captureWebhook } = await import('../../app/api/webhooks/razorpay/route');
  const db = getAdminDb();
  const orderId = `order_test${Date.now()}`;
  const buyer = 'test-buyer';
  const twoSellers = ['+910000000011', '+910000000022'];
  const payment = { razorpayOrderId: orderId, razorpayPaymentId: `pay_${orderId}`, amountPaise: 60000 };
  const delivery = { slab: 0, extra: 0, free: true, waived: 0 };
  const checkout = {
    kind: 'cart',
    userId: buyer,
    source: 'mobile',
    status: 'created',
    serverFinalization: true,
    amount: 600,
    customerName: 'Test buyer',
    customerPhone: '+910000000001',
    customerAddress: 'Test delivery address',
    deliveryAddress: { pincode: '411001' },
    items: twoSellers.map((sellerPhone, index) => ({
      productId: `item-${index}`,
      name: 'Test product',
      sellerId: `seller-${index}`,
      sellerPhone,
      qty: 1,
      unitPrice: 300,
      lineTotal: 300,
      variantUnit: '1L',
    })),
    sellerBreakdown: twoSellers.map((sellerKey) => ({
      sellerKey, subtotal: 300, gstTotal: 0, gstAdded: 0, deliveryCharge: 0, delivery, total: 300,
    })),
  };

  const attempt = db.collection('paymentAttempts');
  await attempt.doc(orderId).set(checkout);
  const reportFailure = () => recordFailureFromRazorpay(
    { id: 'pay_failed', order_id: orderId, amount: 123 },
    { id: orderId, notes: { durationMonths: 1 } },
    'razorpay_webhook',
  );
  await reportFailure();
  assert.equal((await attempt.doc(orderId).get()).get('userId'), buyer);
  await assert.rejects(finalizeManagedCart(payment, 'different-buyer'), /owner mismatch/);
  await assert.rejects(finalizeManagedCart({ ...payment, amountPaise: 59900 }), /amount does not match/);

  const webhook = (captured: typeof payment) => {
    const body = JSON.stringify({ event: 'payment.captured', payload: { payment: { entity: {
      id: captured.razorpayPaymentId,
      order_id: captured.razorpayOrderId,
      status: 'captured',
      amount: captured.amountPaise,
      currency: 'INR',
    } } } });
    const signature = createHmac('sha256', 'local-webhook-fixture').update(body).digest('hex');
    return captureWebhook(new NextRequest('http://127.0.0.1/api/webhooks/razorpay', {
      method: 'POST', body,
      headers: { 'x-razorpay-signature': signature, 'x-razorpay-event-id': `event_${captured.razorpayOrderId}` },
    }));
  };
  // The signed capture and authenticated checkout confirmation may arrive together.
  const [webhookResponse, appIds] = await Promise.all([
    webhook(payment),
    finalizeManagedCart(payment, buyer),
  ]);
  assert.equal(webhookResponse.status, 200);
  assert.deepEqual((await webhookResponse.json()).orderIds, appIds);
  assert.equal((await (await webhook(payment)).json()).duplicate, true);
  assert.equal(appIds?.length, 2);
  assert.deepEqual(await finalizeManagedCart(payment), appIds);
  const orders = await db.collection('orders').where('payment.razorpayOrderId', '==', orderId).get();
  assert.equal(orders.size, 2);
  assert.equal(new Set(orders.docs.map((row) => row.get('invoiceNumber'))).size, 2);
  assert.equal(orders.docs.reduce((sum, row) => sum + row.get('grandTotal'), 0), 600);
  for (const row of orders.docs) {
    assert.ok(twoSellers.includes(row.get('sellerPhone')));
    assert.equal(row.get('payment.status'), 'paid');
    assert.equal(row.get('deliveryAddress.pincode'), '411001');
  }
  await Promise.all([reportFailure(), markAttemptFailed(orderId, { code: 'TIMEOUT' })]);
  assert.equal((await attempt.doc(orderId).get()).get('status'), 'paid');

  const unattendedId = `${orderId}_unattended`;
  await attempt.doc(unattendedId).set(checkout);
  const unattended = { ...payment, razorpayOrderId: unattendedId, razorpayPaymentId: `pay_${unattendedId}` };
  const unattendedResult = await webhook(unattended);
  assert.equal(unattendedResult.status, 200);
  assert.equal((await unattendedResult.json()).orderIds.length, 2);

  const legacyId = `${orderId}_legacy`;
  await attempt.doc(legacyId).set({ ...checkout, serverFinalization: false });
  assert.equal(await finalizeManagedCart({ ...payment, razorpayOrderId: legacyId }), null);

  const refundedId = `${orderId}_refunded`;
  await attempt.doc(refundedId).set(checkout);
  const refundedPayment = { ...payment, razorpayOrderId: refundedId, razorpayPaymentId: `pay_${refundedId}` };
  await db.collection('razorpayPayments').doc(refundedPayment.razorpayPaymentId).set({ amountRefunded: 600 });
  assert.deepEqual(await finalizeManagedCart(refundedPayment), []);
  const refundedOrders = await db.collection('orders').where('payment.razorpayOrderId', '==', refundedId).get();
  assert.equal(refundedOrders.size, 0);

  console.log('Cart finalization passed: concurrent capture, replay, owner and amount validation, legacy and refunded payments.');
}

main().catch((error) => {
  console.error(error);
  process.exitCode = 1;
});
