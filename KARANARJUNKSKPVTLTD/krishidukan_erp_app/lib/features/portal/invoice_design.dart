import 'package:cloud_firestore/cloud_firestore.dart';

typedef InvoiceDesignRef = ({String id, int version});

const a4InvoiceDesignId = 'b2b_a4';
const _a5InvoiceDesignId = 'b2b_a5';

int? _designVersion(Object? value) =>
    value is num && value.isFinite && value > 0 && value % 1 == 0
        ? value.toInt()
        : null;

InvoiceDesignRef? savedInvoiceDesign(Map<String, dynamic> order) {
  if (order['invoiceType'] != 'B2B_GST') return null;
  final reference = order['invoiceDesign'];
  if (reference is! Map) return null;
  final id = reference['id'];
  final version = _designVersion(reference['version']);
  if (version == null ||
      (id != a4InvoiceDesignId && id != _a5InvoiceDesignId)) {
    return null;
  }
  return (id: id as String, version: version);
}

DocumentReference<Map<String, dynamic>> invoiceDesignVersion(
  CollectionReference<Map<String, dynamic>> designs,
  InvoiceDesignRef reference,
) =>
    designs
        .doc(reference.id)
        .collection('versions')
        .doc('${reference.version}');

/// The working document retains the current published version while an admin
/// edits a draft. Only a published snapshot can be stamped on a new invoice.
Future<InvoiceDesignRef?> readPublishedA4Design(
  Transaction tx,
  CollectionReference<Map<String, dynamic>> designs,
) async {
  final working = await tx.get(designs.doc(a4InvoiceDesignId));
  final version = _designVersion(working.data()?['version']);
  if (version == null) return null;
  final reference = (id: a4InvoiceDesignId, version: version);
  final snapshot = await tx.get(invoiceDesignVersion(designs, reference));
  return snapshot.exists ? reference : null;
}
