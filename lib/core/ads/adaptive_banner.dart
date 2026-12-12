// lib/core/ads/adaptive_banner.dart
import 'package:flutter/material.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'ad_service.dart';

class AdaptiveBanner extends StatefulWidget {
  final String adUnitId;
  final EdgeInsets padding;
  final bool inline; // use inline adaptive if true
  final int? inlineMaxHeight;
  final String? userId;
  final void Function(bool isLoaded)? onLoadChanged;

  const AdaptiveBanner({
    super.key,
    required this.adUnitId,
    this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    this.inline = false,
    this.inlineMaxHeight,
    this.userId,
    this.onLoadChanged,
  });

  @override
  State<AdaptiveBanner> createState() => _AdaptiveBannerState();
}

class _AdaptiveBannerState extends State<AdaptiveBanner>
    with AutomaticKeepAliveClientMixin {
  BannerAd? _ad;
  bool _loaded = false;
  int? _width;
  int _generation = 0;

  @override
  bool get wantKeepAlive => true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final width = MediaQuery.sizeOf(context).width.truncate();
    if (_width == width) return;
    _width = width;
    _load();
  }

  @override
  void didUpdateWidget(covariant AdaptiveBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.adUnitId != widget.adUnitId ||
        oldWidget.inline != widget.inline ||
        oldWidget.inlineMaxHeight != widget.inlineMaxHeight) {
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    // Dispose previous ad
    _ad?.dispose();
    _ad = null;
    if (mounted) {
      setState(() => _loaded = false);
    } else {
      _loaded = false;
    }
    widget.onLoadChanged?.call(false);

    if (!AdService.I.isEnabled) {
      try {
        await AdService.initLater();
      } catch (err, stack) {
        _reportAdFailure('initialize ads', err, stack);
      }

      if (!mounted || generation != _generation) {
        return;
      }
      if (!AdService.I.isEnabled) {
        return;
      }
    }

    final width = _width!;
    AdSize? size;
    try {
      if (widget.inline) {
        final maxH = (widget.inlineMaxHeight ?? 120).clamp(32, 300);
        size = AdSize.getInlineAdaptiveBannerAdSize(width, maxH);
      } else {
        size = await AdSize.getCurrentOrientationAnchoredAdaptiveBannerAdSize(
            width);
      }
    } catch (err) {
      debugPrint('[AdaptiveBanner] Failed to get ad size: $err');
      return;
    }

    if (!mounted || generation != _generation || size == null) {
      return;
    }

    BannerAd? banner;
    var bannerDisposed = false;
    try {
      banner = BannerAd(
        adUnitId: widget.adUnitId,
        size: size,
        request: AdService.buildAdRequest(),
        listener: BannerAdListener(
          onAdLoaded: (ad) {
            if (!mounted || generation != _generation) {
              ad.dispose();
              bannerDisposed = true;
              return;
            }
            setState(() {
              _ad = ad as BannerAd;
              _loaded = true;
            });
            widget.onLoadChanged?.call(true);
          },
          onAdFailedToLoad: (ad, error) {
            ad.dispose();
            bannerDisposed = true;
            if (!mounted || generation != _generation) return;
            setState(() {
              _loaded = false;
              _ad = null;
            });
            widget.onLoadChanged?.call(false);
            debugPrint('[AdaptiveBanner] Banner failed to load: $error');
          },
        ),
      );
      await banner.load();
    } catch (err) {
      debugPrint('[AdaptiveBanner] Exception loading banner: $err');
      banner?.dispose();
      bannerDisposed = true;
    }

    if (!mounted && banner != null && !bannerDisposed) {
      banner.dispose();
      bannerDisposed = true;
    }
  }

  void _reportAdFailure(String context, Object error, StackTrace stackTrace) {
    widget.onLoadChanged?.call(false);
    debugPrint('[AdaptiveBanner] Failed to $context: $error\n$stackTrace');
  }

  @override
  void dispose() {
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context); // Required for AutomaticKeepAliveClientMixin
    if (!AdService.isReady) return const SizedBox.shrink();

    // Bypass remote flags check
    return _buildBanner();
  }

  Widget _buildBanner() {
    if (!AdService.I.isEnabled || !_loaded || _ad == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: widget.padding,
      child: SizedBox(
        width: _ad!.size.width.toDouble(),
        height: _ad!.size.height.toDouble(),
        child: AdWidget(ad: _ad!),
      ),
    );
  }
}
