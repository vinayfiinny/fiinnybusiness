import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/tenant_path.dart';
import '../auth/auth_repository.dart';
import 'invoice_design.dart';
import 'invoice_html.dart';

final invoiceOrderProvider =
    StreamProvider.autoDispose.family<Map<String, dynamic>?, String>((ref, id) {
  final tenantId = ref.watch(
    appUserProvider.select((user) => user.valueOrNull?.tenantId),
  );
  if (tenantId == null) return Stream.value(null);
  return tenantCollection(ref.watch(firestoreProvider), tenantId, 'salesOrders')
      .doc(id)
      .snapshots()
      .map((snapshot) => snapshot.data());
});

final invoiceBrandingProvider =
    StreamProvider.autoDispose<Map<String, dynamic>?>((ref) {
  final tenantId = ref.watch(
    appUserProvider.select((user) => user.valueOrNull?.tenantId),
  );
  if (tenantId == null) return Stream.value(null);
  return tenantCollection(ref.watch(firestoreProvider), tenantId, 'settings')
      .doc('invoice')
      .snapshots(includeMetadataChanges: true)
      .where((snapshot) => snapshot.exists || !snapshot.metadata.isFromCache)
      .map((snapshot) => snapshot.data());
});

final _invoiceDesignProvider = StreamProvider.autoDispose
    .family<Map<String, dynamic>?, InvoiceDesignRef>((ref, design) {
  final tenantId = ref.watch(
    appUserProvider.select((user) => user.valueOrNull?.tenantId),
  );
  if (tenantId == null) return Stream.value(null);
  final designs = tenantCollection(
      ref.watch(firestoreProvider), tenantId, 'invoiceDesigns');
  return invoiceDesignVersion(designs, design)
      .snapshots(includeMetadataChanges: true)
      .where((snapshot) => snapshot.exists || !snapshot.metadata.isFromCache)
      .map((snapshot) => snapshot.data());
});

typedef InvoiceDocument = ({
  Map<String, dynamic> order,
  String html,
  bool designed,
  bool landscape,
});

final invoiceDocumentProvider = Provider.autoDispose
    .family<AsyncValue<InvoiceDocument?>, String>((ref, id) {
  return _whenReady(ref.watch(invoiceOrderProvider(id)), (order) {
    if (order == null) return const AsyncData(null);
    final reference = savedInvoiceDesign(order);
    final design = reference == null
        ? const AsyncData<Map<String, dynamic>?>(null)
        : ref.watch(_invoiceDesignProvider(reference));
    final branding = ref.watch(invoiceBrandingProvider);
    return _whenReady(branding, (branding) {
      return _whenReady(design, (design) {
        if (design != null) {
          return ref.watch(_designedInvoiceProvider(
            (order: order, branding: branding, design: design),
          ));
        }
        return AsyncData((
          order: order,
          html: buildPortalInvoiceHtml(order, branding),
          designed: false,
          landscape: false,
        ));
      });
    });
  });
});

AsyncValue<R> _whenReady<T, R>(
    AsyncValue<T> state, AsyncValue<R> Function(T) data) {
  return state.when(
    skipLoadingOnRefresh: false,
    data: data,
    error: AsyncError.new,
    loading: AsyncLoading.new,
  );
}

typedef _DesignedInvoiceInput = ({
  Map<String, dynamic> order,
  Map<String, dynamic>? branding,
  Map<String, dynamic> design,
});

final _designedInvoiceProvider = FutureProvider.autoDispose
    .family<InvoiceDocument, _DesignedInvoiceInput>((ref, input) async {
  final renderer = await ref.watch(_invoiceRendererProvider.future);
  final html = await renderer.render(input.order, input.branding, input.design);
  return (
    order: input.order,
    html: html,
    designed: true,
    landscape: input.design['orientation'] == 'landscape',
  );
});

void retryInvoiceDocument(WidgetRef ref, String id) {
  final order = ref.read(invoiceOrderProvider(id)).valueOrNull;
  final design = order == null ? null : savedInvoiceDesign(order);
  if (design != null) {
    ref.invalidate(_invoiceDesignProvider(design));
    ref.invalidate(_designedInvoiceProvider);
    ref.invalidate(_invoiceRendererProvider);
  }
  ref.invalidate(invoiceOrderProvider(id));
  ref.invalidate(invoiceBrandingProvider);
  ref.invalidate(invoiceDocumentProvider(id));
}

final _invoiceRendererProvider = FutureProvider.autoDispose(
  (ref) => _InvoiceRenderer.load().timeout(const Duration(seconds: 15)),
);

/// Runs the shared web renderer on a blank page. The separate preview and PDF
/// conversion receive the resulting HTML and never need the renderer script.
class _InvoiceRenderer {
  const _InvoiceRenderer(this._controller);
  final WebViewController _controller;

  static Future<_InvoiceRenderer> load() async {
    final script = await rootBundle.loadString('assets/invoice/renderer.js');
    final loaded = Completer<void>();
    final controller = WebViewController();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setNavigationDelegate(NavigationDelegate(
      onNavigationRequest: (request) =>
          request.url.startsWith('about:') || request.url.startsWith('data:')
              ? NavigationDecision.navigate
              : NavigationDecision.prevent,
      onPageFinished: (_) {
        if (!loaded.isCompleted) loaded.complete();
      },
      onWebResourceError: (error) {
        if (error.isForMainFrame == true && !loaded.isCompleted) {
          loaded.completeError(
              StateError('Could not load the invoice renderer.'));
        }
      },
    ));
    await Future.wait<void>([
      loaded.future,
      controller
          .loadHtmlString('<!doctype html><title>Invoice renderer</title>'),
    ], eagerError: true);
    await controller.runJavaScript('$script\nvoid 0;');
    return _InvoiceRenderer(controller);
  }

  Future<String> render(
    Map<String, dynamic> order,
    Map<String, dynamic>? branding,
    Map<String, dynamic> design,
  ) async {
    // The rendering contract uses plain Firestore fields. SDK objects (such as
    // audit timestamps) can be left out of the JavaScript representation.
    final inputs =
        jsonEncode([order, branding, design], toEncodable: (_) => null);
    final value = await _controller
        .runJavaScriptReturningResult(
          'ErpInvoice.renderMobileInvoice(...JSON.parse(${jsonEncode(inputs)}))',
        )
        .timeout(const Duration(seconds: 10));
    // Android returns JSON-encoded strings. WKWebView returns the string itself.
    final html =
        value is String && value.startsWith('"') ? jsonDecode(value) : value;
    if (html is! String || !html.startsWith('<!DOCTYPE html>')) {
      throw StateError('The invoice renderer did not return HTML.');
    }
    return html;
  }
}
