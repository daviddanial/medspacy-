/// Fix 12 — keep the phone screen on while a job's location is shared from the WEB app.
/// A web page cannot send GPS while the iPhone is locked, so the driver keeps the app open;
/// this stops the screen from locking by itself. No effect in the Android/iOS app (it shares in the background).
export 'screen_wake_io.dart' if (dart.library.js_interop) 'screen_wake_web.dart';
