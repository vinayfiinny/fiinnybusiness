import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krishidukan_erp/core/brand.dart';
import 'package:krishidukan_erp/core/install_info.dart';
import 'package:krishidukan_erp/features/auth/auth_repository.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('the iPhone app is counted apart from the Android app', () {
    if (appFlavor == 'agrimass') return; // that brand has no iPhone app
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(Brand.appId, 'erp-ios');
    // firestore.rules (validAppInstall) accepts only names of this shape.
    expect(Brand.appId, matches(RegExp(r'^erp-[a-z]{1,20}$')));
    expect(releaseKey(Brand.appId, '2.1.4', 101),
        'erp-ios|0002.0001.0004|0000000101');
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(Brand.appId, 'erp-karanarjun');
  });

  test('Google sign-in is offered on Android only', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(googleSignInOffered, isTrue);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(googleSignInOffered, isFalse);
  });

  testWidgets('the iPhone version details are read from the phone',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    const channel = MethodChannel('app_install');
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (_) async => {
              'installId': '0f8fad5b-d9cb-469f-a165-70867728950e',
              'version': '2.1.4',
              'build': 101,
              'device': 'iPhone15,2',
              'os': 'iOS 26.1',
            });
    final info = await InstallInfo.read();
    debugDefaultTargetPlatformOverride = null;
    expect(info?.label, '2.1.4 (101)');
    expect(info?.device, 'iPhone15,2');
  });
}
