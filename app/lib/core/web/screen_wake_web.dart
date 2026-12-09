import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Web app: the browser stops sending GPS when the screen locks or the app is in the background.
const bool locationNeedsOpenScreen = true;

web.WakeLockSentinel? _lock;
bool _wanted = false;
bool _hooked = false;

/// Screen Wake Lock API (Safari 16.4+, home-screen app on iOS 18.4+, Chrome 84+). Silently does
/// nothing where it is not supported; the driver is told to keep the screen on.
Future<void> keepScreenOn(bool on) async {
  _wanted = on;
  _hook();
  try {
    if (on) {
      if (_lock == null || _lock!.released) _lock = await web.window.navigator.wakeLock.request('screen').toDart;
    } else {
      await _lock?.release().toDart;
      _lock = null;
    }
  } catch (_) {/* not supported / not allowed: ignore */}
}

/// The browser drops the lock when the page is hidden; take it again when the driver comes back.
void _hook() {
  if (_hooked) return;
  _hooked = true;
  web.document.addEventListener(
    'visibilitychange',
    ((web.Event _) {
      if (_wanted && web.document.visibilityState == 'visible') keepScreenOn(true);
    }).toJS,
  );
}
