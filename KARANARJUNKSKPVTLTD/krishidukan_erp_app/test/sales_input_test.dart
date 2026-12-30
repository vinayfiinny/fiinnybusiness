import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishidukan_erp/features/analytics/analytics_repository.dart';
import 'package:krishidukan_erp/features/analytics/models.dart';
import 'package:krishidukan_erp/features/auth/auth_repository.dart';
import 'package:krishidukan_erp/features/field_sales/field_sales_models.dart';
import 'package:krishidukan_erp/features/field_sales/field_sales_repository.dart';
import 'package:krishidukan_erp/features/field_sales/sales_input.dart';

/// Same cases as the web's salesInput.test.ts and salesAchieved.test.ts.

class _Repo implements FieldSalesRepository {
  _Repo(this.paymentsOf);
  final Stream<Map<String, List<MonthPayment>>?> Function(List<String>)
      paymentsOf;
  final asked = <List<String>>[];
  @override
  Stream<Map<String, String>> retailerDistricts() => Stream.value(
      const {'r1': 'Goa', 'r2': ' pune ', 'r3': 'Nashik', 'counter': ''});
  @override
  Stream<Map<String, List<MonthPayment>>?> payments(List<String> ids) {
    asked.add(ids);
    return paymentsOf(ids);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

AppUser _user(String role) => AppUser(
    uid: 'u',
    email: 'u@example.com',
    name: 'U',
    role: role,
    tenantId: 't',
    businessName: 'T',
    assignedRetailers: const ['r1'],
    assignedDistricts: const ['Pune']);

Future<AsyncValue<Map<String, SalesAchieved>>> _achieved(
    _Repo repo, String role) async {
  final c = ProviderContainer(overrides: [
    appUserProvider.overrideWith((ref) => Stream.value(_user(role))),
    fieldSalesRepositoryProvider.overrideWithValue(repo),
    fsRepsProvider.overrideWith((ref) async => const [
          Rep('u', 'U',
              assignedRetailers: ['r1'], assignedDistricts: ['Pune']),
          Rep('v', 'V', assignedDistricts: ['Nashik']),
        ]),
    billsProvider.overrideWith((ref) => Stream.value(const <Bill>[])),
  ]);
  addTearDown(c.dispose);
  final sub = c.listen(fsAchievedProvider('2026-12'), (_, __) {});
  await c.read(appUserProvider.future);
  for (var i = 0; i < 10; i++) {
    await Future<void>.delayed(Duration.zero);
  }
  return sub.read();
}

void main() {
  test('phone box keeps ten digits and drops the country code', () {
    const cases = {
      '98765 43210': '9876543210',
      '+91 98765-43210': '9876543210',
      '09876543210': '9876543210',
      '919876543210': '9876543210',
      '00919876543210': '9876543210',
      '98765432109': '9876543210',
      'abc': '',
      '98a76': '9876',
      '9198765432': '9198765432',
      '91987654321': '91987654321',
    };
    cases.forEach((raw, want) => expect(mobileDigits(raw), want, reason: raw));
    var box = '';
    for (final c in '919876543210'.split('')) {
      box = mobileDigits(box + c);
    }
    expect(box, '9876543210');
  });

  test('a phone is blank or a real 10-digit mobile', () {
    for (final ok in ['', ' ', '9876543210', '6000000001']) {
      expect(isMobileOk(ok), isTrue, reason: ok);
    }
    for (final bad in [
      '987654321', '98765432101', '5876543210', '0123456789', '9999999999', //
      '98765abcde'
    ]) {
      expect(isMobileOk(bad), isFalse, reason: bad);
    }
  });

  test('amount box takes rupees and paise only', () {
    const cases = {
      '1,50,000': '150000',
      '₹ 2,500.50': '2500.50',
      '12.': '12.',
      '': '',
      '-500': 'was',
      '5e3': 'was',
      '12.345': 'was',
      '1.2.3': 'was',
      '12abc': 'was',
      '12345678901': 'was',
    };
    cases.forEach(
        (raw, want) => expect(amountText(raw, 'was'), want, reason: raw));
    expect(isAmountOk('', 10), isTrue);
    expect(isAmountOk('10', 10), isTrue);
    expect(isAmountOk('10.01', 10), isFalse);
    expect(isAmountOk('.', 10), isFalse);
    expect(isAmountOk('1000001', maxExpense), isFalse);
  });

  test('a rejected edit leaves the box and cursor alone', () {
    const old = TextEditingValue(
        text: '500', selection: TextSelection.collapsed(offset: 1));
    final got = rupeeInput.single.formatEditUpdate(
        old,
        const TextEditingValue(
            text: '5-00', selection: TextSelection.collapsed(offset: 2)));
    expect(got, old);
  });

  test('shop names need a letter', () {
    expect(['Om Agro', 'श्री कृषी', '3M'].every(isShopNameOk), isTrue);
    expect(['', ' a ', '123', '--'].any(isShopNameOk), isFalse);
  });

  test('a payment without a date counts on the day it was entered', () {
    Timestamp at(String iso) => Timestamp.fromDate(DateTime.parse(iso));
    expect(
        monthPayment({
          'amount': 100,
          'paymentDate': '2026-12-01',
          'createdAt': at('2026-11-30T10:00:00Z')
        }),
        ('2026-12', 100.0));
    // 1 Dec 00:30 in India is still 30 Nov in UTC.
    expect(
        monthPayment({'amount': '50', 'createdAt': at('2026-11-30T19:00:00Z')}),
        ('2026-12', 50.0));
    expect(monthPayment({'amount': 9, 'paymentDate': 'soon'}).$1, '');
    expect(
        paidByRetailer(const {
          'a': [('2026-12', 1000.1), ('2026-12', 500.2), ('2026-11', 9999)]
        }, '2026-12'),
        {'a': 1500.3});
  });

  test('rep and admin get the same payment achieved', () async {
    Stream<Map<String, List<MonthPayment>>?> rows(List<String> ids) =>
        Stream.value({
          for (final id in ids) id: const [('2026-12', 100.0), ('2026-11', 7.0)]
        });
    final asRep = _Repo(rows), asAdmin = _Repo(rows);
    final rep = await _achieved(asRep, 'sales');
    final admin = await _achieved(asAdmin, 'admin');
    expect(rep.value!['u']!.payment, 200);
    expect(admin.value!['u']!.payment, 200);
    expect(admin.value!['v']!.payment, 100);
    expect(rep.value!.keys, ['u']);
    // A rep asks only for their own customers' payments.
    expect(asRep.asked, [
      ['r1', 'r2']
    ]);
    expect(asAdmin.asked, [
      ['r1', 'r2', 'r3']
    ]);
  });

  test('payments a rep may not read are unknown, not zero', () async {
    final got = await _achieved(_Repo((_) => Stream.value(null)), 'sales');
    expect(got.value!['u']!.payment, isNull);
    expect(got.value!['u']!.invoice, 0);
  });

  test('a failed read is an error, not zero', () async {
    final got =
        await _achieved(_Repo((_) => Stream.error(StateError('x'))), 'sales');
    expect(got.hasError, isTrue);
  });
}
