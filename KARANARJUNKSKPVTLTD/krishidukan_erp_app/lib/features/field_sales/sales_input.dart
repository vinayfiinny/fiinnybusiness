import 'package:flutter/services.dart';

/// What a salesperson may type into a phone or amount box. The web has the same
/// rules (src/utils/salesInput.ts); keep the two in step.

/// Most a rep can claim in one expense; firestore.rules has the same limit.
const maxExpense = 1000000.0;

/// One visit's order or collection: ₹1 crore. Above that is a typing slip.
const maxVisitAmount = 10000000.0;

/// One rep's target for a month: ₹100 crore.
const maxTarget = 1000000000.0;

const phoneProblem =
    'Enter a 10-digit mobile number that starts with 6, 7, 8 or 9.';
const shopNameProblem =
    "Enter the shop's name, with at least 2 characters and a letter.";

/// Digits of an Indian mobile as they are typed or pasted: at most 10, with a
/// leading 0, 91 or +91 removed once the whole number is there. Eleven digits
/// that start with 91 stay as typed (and invalid), so the last digit of a number
/// typed with its country code is never silently dropped.
String mobileDigits(String raw) {
  final digits = raw
      .replaceAll(RegExp(r'\D'), '')
      .replaceFirst(RegExp(r'^(?:0091|91|0)(?=\d{10}$)'), '');
  if (digits.length <= 10 || (digits.startsWith('91') && digits.length == 11)) {
    return digits;
  }
  return digits.substring(0, 10);
}

/// Blank is fine (a phone is optional); anything else must be a real mobile.
bool isMobileOk(String v) {
  final s = v.trim();
  return s.isEmpty ||
      (RegExp(r'^[6-9]\d{9}$').hasMatch(s) &&
          !RegExp(r'^(\d)\1{9}$').hasMatch(s));
}

/// An amount box's next text: digits with up to two decimals. ₹, commas and
/// spaces in a pasted amount are dropped; letters, a minus sign or a second dot
/// leave the box as it was.
String amountText(String raw, String previous) {
  final v = raw.replaceAll(RegExp(r'[₹,\s]'), '');
  return RegExp(r'^\d{0,10}(\.\d{0,2})?$').hasMatch(v) ? v : previous;
}

bool isAmountOk(String s, double max) {
  if (s.trim().isEmpty) return true;
  final n = double.tryParse(s.trim());
  return n != null && n >= 0 && n <= max;
}

/// A shop needs a real name: two characters or more, with a letter in it.
bool isShopNameOk(String v) =>
    v.trim().length >= 2 && RegExp(r'\p{L}', unicode: true).hasMatch(v);

/// Applies [change] to every edit, keeping the cursor by the digit it was at.
class _Rewrite extends TextInputFormatter {
  _Rewrite(this.change);
  final String Function(String raw, String previous) change;

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final text = change(newValue.text, oldValue.text);
    if (text == newValue.text) return newValue;
    if (text == oldValue.text) return oldValue;
    return TextEditingValue(
        text: text, selection: TextSelection.collapsed(offset: text.length));
  }
}

final mobileInput = <TextInputFormatter>[
  _Rewrite((raw, _) => mobileDigits(raw)),
];
final rupeeInput = <TextInputFormatter>[_Rewrite(amountText)];

/// A person's name, without digits.
final personInput = <TextInputFormatter>[
  FilteringTextInputFormatter.deny(RegExp(r'\p{Nd}', unicode: true)),
];
