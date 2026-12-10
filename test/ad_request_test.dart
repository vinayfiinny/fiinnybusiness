import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
// Use the plugin's wire codecs so these tests exercise its real Dart API.
// ignore: implementation_imports
import 'package:google_mobile_ads/src/ad_instance_manager.dart';
// ignore: implementation_imports
import 'package:google_mobile_ads/src/ump/user_messaging_codec.dart';
import 'package:lifemap/core/ads/ad_ids.dart';
import 'package:lifemap/core/ads/ad_service.dart';

import 'package:lifemap/core/ads/adaptive_banner.dart';
import 'package:lifemap/core/ads/native_inline_ad.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('requests stay bounded during rapid syncs and after no fill',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final ump = MethodChannel('plugins.flutter.io/google_mobile_ads/ump',
        StandardMethodCodec(UserMessagingCodec()));
    final ads = instanceManager.channel;
    var requests = 0;
    final inlineRequests = <int>[];
    messenger.setMockMethodCallHandler(ump, (call) async {
      switch (call.method) {
        case 'ConsentInformation#getConsentStatus':
          return 3;
        case 'ConsentInformation#canRequestAds':
          return true;
        case 'ConsentInformation#isConsentFormAvailable':
          return false;
      }
      return null;
    });
    messenger.setMockMethodCallHandler(ads, (call) async {
      if (call.method == 'MobileAds#initialize') {
        return InitializationStatus({});
      }
      if (call.method == 'loadBannerAd' || call.method == 'loadNativeAd') {
        inlineRequests.add(call.arguments['adId'] as int);
      }
      if (call.method == 'loadInterstitialAd') requests++;
      return null;
    });
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(ads, null);
      messenger.setMockMethodCallHandler(ump, null);
    });
    await AdService.I.init();
    for (var i = 0; i < 10; i++) {
      expect(await AdService.I.showInterstitialForce(), isFalse);
    }
    expect(requests, 1);
    await tester.pumpWidget(MediaQuery(
      data: const MediaQueryData(size: Size(400, 800)),
      child: Column(children: [
        AdaptiveBanner(adUnitId: AdIds.banner, inline: true),
        NativeInlineAd(adUnitId: AdIds.native),
      ]),
    ));
    await tester.pump();
    expect(inlineRequests, hasLength(2));
    for (final id in inlineRequests.toList()) {
      final failure = MethodCall('onAdEvent', {
        'adId': id,
        'eventName': 'onAdFailedToLoad',
        // ignore: invalid_use_of_protected_member
        'loadAdError': LoadAdError(3, 'test', 'no fill', null),
      });
      await messenger.handlePlatformMessage(
          ads.name, ads.codec.encodeMethodCall(failure), (_) {});
    }
    await tester.pump(const Duration(minutes: 2));
    expect(inlineRequests, hasLength(2));
    debugDefaultTargetPlatformOverride = null;
  });

  test('both mobile platforms select Google sample units during QA', () {
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
      debugDefaultTargetPlatformOverride = platform;
      for (final unit in [
        AdIds.banner,
        AdIds.native,
        AdIds.interstitial,
        AdIds.rewarded
      ]) {
        expect(unit, startsWith('ca-app-pub-3940256099942544/'));
      }
    }
  });
}
