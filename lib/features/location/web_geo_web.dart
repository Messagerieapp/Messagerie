import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Position donnée par le navigateur (il demande l'autorisation lui-même).
Future<(double, double)?> webPosition() {
  final done = Completer<(double, double)?>();
  try {
    web.window.navigator.geolocation.getCurrentPosition(
      ((web.GeolocationPosition p) {
        if (!done.isCompleted) done.complete((p.coords.latitude, p.coords.longitude));
      }).toJS,
      ((web.GeolocationPositionError e) {
        if (!done.isCompleted) done.complete(null);
      }).toJS,
      web.PositionOptions(enableHighAccuracy: true, timeout: 15000, maximumAge: 60000),
    );
  } catch (_) {
    if (!done.isCompleted) done.complete(null);
  }
  return done.future.timeout(const Duration(seconds: 20), onTimeout: () => null);
}
