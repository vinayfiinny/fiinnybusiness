import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';

import 'field_sales_models.dart';

/// Why there is no location, in words the rep can act on.
enum LocationIssue {
  serviceOff('GPS is off. Turn on location and try again.'),
  denied('Location permission is needed. Allow it and try again.'),
  deniedForever(
      'Location permission is blocked. Allow it in the app settings and try again.'),
  approximate(
      'Only approximate location is allowed. Turn on "Use precise location" in the app settings.'),
  weak(
      'The GPS signal is too weak. Move outdoors or near a window and try again.'),
  mocked('A fake location app is active. Turn it off and try again.'),
  unavailable(
      'Could not get your location. Move outdoors or near a window and try again.');

  const LocationIssue(this.message);
  final String message;

  /// The user can put it right on a settings page.
  bool get inSettings =>
      this == serviceOff || this == deniedForever || this == approximate;
}

/// A fix, or the reason there is none: exactly one of the two is set.
class LocationResult {
  const LocationResult.found(GeoFix this.fix) : issue = null;
  const LocationResult.failed(LocationIssue this.issue) : fix = null;
  final GeoFix? fix;
  final LocationIssue? issue;
}

/// The phone's GPS. Behind a provider so tests can stand in for it.
class LocationService {
  const LocationService();

  /// A fix this close is used at once; otherwise keep listening for a better one.
  static const _goodAccuracyM = 30;

  /// Asks for permission when needed, then returns the best fresh fix within
  /// [timeout]. Never a cached or default position.
  Future<LocationResult> acquire(
      {Duration timeout = const Duration(seconds: 15)}) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return const LocationResult.failed(LocationIssue.serviceOff);
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever) {
        return const LocationResult.failed(LocationIssue.deniedForever);
      }
      if (permission == LocationPermission.denied) {
        return const LocationResult.failed(LocationIssue.denied);
      }
      if (await Geolocator.getLocationAccuracy() ==
          LocationAccuracyStatus.reduced) {
        return const LocationResult.failed(LocationIssue.approximate);
      }
      return await _best(timeout);
    } catch (_) {
      return const LocationResult.failed(LocationIssue.unavailable);
    }
  }

  /// One-off readings, not the position stream: the plugin shares one stream, so
  /// while [track] runs a second listener gets nothing until the rep moves.
  Future<LocationResult> _best(Duration timeout) async {
    GeoFix? best;
    var mocked = false;
    final started = DateTime.now();
    final since = started.subtract(const Duration(minutes: 1));
    for (var i = 0; i < 5; i++) {
      final left = timeout - DateTime.now().difference(started);
      if (left <= Duration.zero) break;
      final Position p;
      try {
        p = await Geolocator.getCurrentPosition(
            locationSettings: LocationSettings(
                accuracy: LocationAccuracy.high, timeLimit: left));
      } on TimeoutException {
        break;
      }
      if (p.isMocked) {
        mocked = true;
      } else if (p.timestamp.isAfter(since)) {
        final fix = _fix(p);
        if (best == null || fix.accuracy! < best.accuracy!) best = fix;
        if (fix.accuracy! <= _goodAccuracyM) break;
      }
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    if (best == null) {
      return LocationResult.failed(
          mocked ? LocationIssue.mocked : LocationIssue.unavailable);
    }
    return best.accuracy! <= maxFixAccuracyM
        ? LocationResult.found(best)
        : const LocationResult.failed(LocationIssue.weak);
  }

  /// Route points while the day is open: at least 100 m and 1 minute apart.
  /// On Android a foreground service, with its notification, keeps them coming
  /// while the phone is locked or another app is open. It is started from this
  /// screen, so "while using the app" permission is enough. iPhones do the same
  /// and show the blue location mark. Closing the app stops it; opening Field
  /// Sales again resumes it.
  Stream<GeoFix> track() {
    // Plain operators, not async*: cancelling must stop the GPS at once.
    DateTime? last;
    return Geolocator.getPositionStream(
            locationSettings: defaultTargetPlatform == TargetPlatform.android
                ? AndroidSettings(
                    accuracy: LocationAccuracy.high,
                    distanceFilter: 100,
                    intervalDuration: const Duration(minutes: 1),
                    foregroundNotificationConfig:
                        const ForegroundNotificationConfig(
                      notificationTitle: 'Your day is in progress',
                      notificationText:
                          'Recording your route. It stops when you end your day.',
                      enableWakeLock: true,
                      setOngoing: true,
                    ))
                : defaultTargetPlatform == TargetPlatform.iOS
                    ? AppleSettings(
                        accuracy: LocationAccuracy.high,
                        distanceFilter: 100,
                        pauseLocationUpdatesAutomatically: false,
                        allowBackgroundLocationUpdates: true,
                        showBackgroundLocationIndicator: true)
                    : const LocationSettings(
                        accuracy: LocationAccuracy.high, distanceFilter: 100))
        .where((p) {
      if (p.isMocked || _fix(p).accuracy! > maxTrackAccuracyM) return false;
      final now = DateTime.now();
      if (last != null && now.difference(last!) < const Duration(minutes: 1)) {
        return false;
      }
      last = now;
      return true;
    }).map(_fix);
  }

  /// The settings page that fixes [issue].
  Future<void> openSettings(LocationIssue issue) async {
    if (issue == LocationIssue.serviceOff) {
      await Geolocator.openLocationSettings();
    } else {
      await Geolocator.openAppSettings();
    }
  }

  GeoFix _fix(Position p) => GeoFix(p.latitude, p.longitude,
      p.accuracy.isFinite && p.accuracy >= 0 ? p.accuracy.round() : 9999);
}

final locationServiceProvider =
    Provider<LocationService>((ref) => const LocationService());
