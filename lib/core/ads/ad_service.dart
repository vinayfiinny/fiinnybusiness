// lib/core/ads/ad_service.dart
import 'dart:async';
// import 'dart:io' show Platform; // Removed for web compatibility
import 'package:flutter/foundation.dart'
    show
        SynchronousFuture,
        debugPrint,
        kIsWeb,
        defaultTargetPlatform,
        TargetPlatform;
import 'package:google_mobile_ads/google_mobile_ads.dart';
import '../../services/ad_config.dart';
import 'ad_ids.dart';

/// Default to false. Enable special diagnostics explicitly with
/// --dart-define=DIAG_BUILD=true (does not skip iOS init).
const bool kDiagBuild = bool.fromEnvironment('DIAG_BUILD', defaultValue: false);

String maskAdIdentifier(String value) {
  if (value.isEmpty) {
    return value;
  }
  if (value.length <= 10) {
    return value;
  }
  final prefix = value.substring(0, 8);
  final suffix = value.substring(value.length - 4);
  return '$prefix…$suffix';
}

class AdService {
  AdService._();
  static final AdService I = AdService._();
  static bool _ready = false;
  static bool get isReady => _ready;
  static void updateConsent({required bool authorized}) {
    AdConfig.authorized = authorized;
  }

  static AdRequest buildAdRequest() => AdConfig.adRequest();

  InterstitialAd? _inter;
  bool _loadingInterstitial = false;
  RewardedAd? _rewarded;
  bool _loadingRewarded = false;

  DateTime _lastInterShown = DateTime.fromMillisecondsSinceEpoch(0);
  int _actionsSinceInter = 0;

  bool _adsEnabled = false;
  Future<void>? _inFlightInit;

  bool get isEnabled => _adsEnabled;

  Future<void> init() {
    if (_adsEnabled) {
      return SynchronousFuture<void>(null);
    }
    final pending = _inFlightInit;
    if (pending != null) {
      return pending;
    }

    final future = _initializeInternal();
    _inFlightInit = future;
    return future.whenComplete(() {
      if (identical(_inFlightInit, future)) _inFlightInit = null;
    });
  }

  static Future<void> initLater() async {
    try {
      if (kIsWeb) {
        _ready = false;
        return;
      }

      final bannerId = AdIds.banner;
      final appId = AdIds.appId;
      final missingIds = bannerId.isEmpty ||
          appId.isEmpty ||
          bannerId.contains('xxxx') ||
          appId.contains('xxxx') ||
          bannerId.contains('zzzz') ||
          appId.contains('zzzz') ||
          bannerId.contains('fill') ||
          appId.contains('fill');

      assert(() {
        debugPrint(
          '[AdService] initLater -> appId=${maskAdIdentifier(appId)} '
          'banner=${maskAdIdentifier(bannerId)} inter=${maskAdIdentifier(AdIds.interstitial)} '
          'rewarded=${maskAdIdentifier(AdIds.rewarded)} '
          'forceTestAds=$forceTestAds '
          'hasReal=${AdIds.hasRealIdsForCurrentPlatform}',
        );
        return true;
      }());

      if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.iOS &&
          missingIds) {
        debugPrint('[AdService] iOS AdMob IDs missing – skipping init.');
        _ready = false;
        return;
      }

      await AdService.I.init();
      _ready = AdService.I.isEnabled;
    } catch (err, stackTrace) {
      _ready = false;
      debugPrint('[AdService] initLater failed: $err\n$stackTrace');
    }
  }

  Future<void> _initializeInternal() async {
    if (!_shouldEnableAds()) {
      _adsEnabled = false;
      _ready = false;
      return;
    }
    try {
      // --- Google UMP Consent Flow ---
      final consentManager = ConsentInformation.instance;
      final params = ConsentRequestParameters(
        consentDebugSettings: ConsentDebugSettings(
            debugGeography: DebugGeography.debugGeographyDisabled,
            testIdentifiers: []),
      );

      final completer = Completer<void>();

      Future<void> initializeMobileAds() async {
        try {
          final canRequest = await consentManager.canRequestAds();
          final status = await consentManager.getConsentStatus();

          debugPrint(
              '[AdService] UMP Status: $status, canRequestAds: $canRequest');

          if (canRequest) {
            final initStatus = await MobileAds.instance.initialize();
            assert(() {
              final entries = initStatus.adapterStatuses.entries.map((entry) {
                final state = entry.value.state.toString().split('.').last;
                return '${entry.key}:$state(${entry.value.description})';
              }).join(', ');
              debugPrint(
                  '[AdService] MobileAds initialised (adapters: $entries)');
              return true;
            }());

            // Optimization for Android 13+ / iOS 14+
            await MobileAds.instance.updateRequestConfiguration(
              RequestConfiguration(
                testDeviceIds: <String>[],
                // Ensure we don't accidentally restrict ads if consent was granted
                maxAdContentRating: MaxAdContentRating.pg,
              ),
            );

            _adsEnabled = true;
            _ready = true;
            preloadInterstitial();
            preloadRewarded();
          } else {
            debugPrint(
                '[AdService] UMP Consent state does not allow ad requests yet.');
            _adsEnabled = false;
            _ready = false;
          }
        } catch (err, stackTrace) {
          debugPrint(
              '[AdService] initializeMobileAds error: $err\n$stackTrace');
          _adsEnabled = false;
          _ready = false;
        } finally {
          if (!completer.isCompleted) completer.complete();
        }
      }

      consentManager.requestConsentInfoUpdate(
        params,
        () async {
          final status = await consentManager.getConsentStatus();
          if (status == ConsentStatus.required ||
              await consentManager.isConsentFormAvailable()) {
            ConsentForm.loadAndShowConsentFormIfRequired(
              (FormError? formError) async {
                if (formError != null) {
                  debugPrint(
                      '[AdService] UMP Consent Form error: ${formError.message}');
                }
                await initializeMobileAds();
              },
            );
          } else {
            // Already has consent or not required (e.g. outside EEA/UK)
            await initializeMobileAds();
          }
        },
        (FormError formError) async {
          debugPrint(
              '[AdService] UMP Consent update failed: ${formError.message}');
          // Attempt to initialize using cached consent if available
          await initializeMobileAds();
        },
      );

      await completer.future;
    } catch (err, stackTrace) {
      _adsEnabled = false;
      _ready = false;
      debugPrint(
          '[AdService] Google Mobile Ads init failed: $err\n$stackTrace');
    }
  }

  bool _shouldEnableAds() {
    if (kIsWeb) {
      return false;
    }
    if (!(defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS)) {
      return false;
    }

    // FORCE ENABLE for "original ads" request
    return true;
  }

  // ---------- Preload ----------
  Future<void> preloadInterstitial() async {
    if (!_adsEnabled || _loadingInterstitial || _inter != null) {
      return;
    }
    final unitId = AdIds.interstitial;
    if (unitId.isEmpty) return;
    _loadingInterstitial = true;
    try {
      await InterstitialAd.load(
        adUnitId: unitId,
        request: AdService.buildAdRequest(),
        adLoadCallback: InterstitialAdLoadCallback(
          onAdLoaded: (ad) {
            _loadingInterstitial = false;
            ad.fullScreenContentCallback = FullScreenContentCallback(
              onAdDismissedFullScreenContent: (ad) {
                ad.dispose();
                _loadingInterstitial = false;
                _inter = null;
                preloadInterstitial();
              },
              onAdFailedToShowFullScreenContent: (ad, err) {
                ad.dispose();
                _loadingInterstitial = false;
                _inter = null;
                preloadInterstitial();
              },
            );
            _inter = ad;
          },
          onAdFailedToLoad: (_) => _loadingInterstitial = false,
        ),
      );
    } catch (error) {
      _loadingInterstitial = false;
      debugPrint('[AdService] Interstitial load failed: $error');
    }
  }

  Future<void> preloadRewarded() async {
    if (!_adsEnabled || _loadingRewarded || _rewarded != null) {
      return;
    }
    final unitId = AdIds.rewarded;
    if (unitId.isEmpty) return;
    _loadingRewarded = true;
    try {
      await RewardedAd.load(
        adUnitId: unitId,
        request: AdService.buildAdRequest(),
        rewardedAdLoadCallback: RewardedAdLoadCallback(
          onAdLoaded: (ad) {
            _loadingRewarded = false;
            ad.fullScreenContentCallback = FullScreenContentCallback(
              onAdDismissedFullScreenContent: (ad) {
                ad.dispose();
                _loadingRewarded = false;
                _rewarded = null;
                preloadRewarded();
              },
              onAdFailedToShowFullScreenContent: (ad, err) {
                ad.dispose();
                _loadingRewarded = false;
                _rewarded = null;
                preloadRewarded();
              },
            );
            _rewarded = ad;
          },
          onAdFailedToLoad: (_) => _loadingRewarded = false,
        ),
      );
    } catch (error) {
      _loadingRewarded = false;
      debugPrint('[AdService] Rewarded load failed: $error');
    }
  }

  // ---------- Interstitial logic ----------
  Future<void> maybeShowInterstitial({
    int minActions = 6,
    Duration minGap = const Duration(minutes: 2),
  }) async {
    if (!_adsEnabled) {
      return;
    }
    _actionsSinceInter++;
    final now = DateTime.now();

    final allowed = _actionsSinceInter >= minActions &&
        now.difference(_lastInterShown) >= minGap &&
        _inter != null;

    if (!allowed) {
      return;
    }

    await _showLoadedInterstitial(_inter!);
  }

  /// Used by manual sync after the free daily allowance.
  Future<bool> showInterstitialForce() async {
    if (!_adsEnabled ||
        DateTime.now().difference(_lastInterShown) <
            const Duration(minutes: 2)) {
      return false;
    }
    final ad = _inter;
    if (ad == null) {
      preloadInterstitial();
      return false;
    }
    return _showLoadedInterstitial(ad);
  }

  Future<bool> _showLoadedInterstitial(InterstitialAd ad) async {
    _inter = null;
    _loadingInterstitial = true;
    try {
      await ad.show();
    } catch (error) {
      _loadingInterstitial = false;
      await ad.dispose();
      debugPrint('[AdService] Interstitial show failed: $error');
      return false;
    }
    _lastInterShown = DateTime.now();
    _actionsSinceInter = 0;
    return true;
  }

  // ---------- Rewarded logic ----------
  Future<bool> showRewarded(
      {required void Function(int, String) onReward}) async {
    if (!_adsEnabled) {
      return false;
    }
    final ad = _rewarded;
    if (ad == null) {
      preloadRewarded();
      return false;
    }
    _rewarded = null;
    _loadingRewarded = true;
    bool granted = false;
    try {
      await ad.show(onUserEarnedReward: (ad, rewardItem) {
        granted = true;
        onReward(rewardItem.amount.toInt(), rewardItem.type);
      });
    } catch (error) {
      _loadingRewarded = false;
      await ad.dispose();
      debugPrint('[AdService] Rewarded show failed: $error');
    }
    return granted;
  }
}
