/// Fix 12 — which SQLite the outbox uses: the phone's sqflite on Android/iOS, the browser's
/// (sqlite3.wasm, stored in IndexedDB) in the web app.
export 'db_factory_io.dart' if (dart.library.js_interop) 'db_factory_web.dart';
