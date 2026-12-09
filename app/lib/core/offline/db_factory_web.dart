import 'package:sqflite/sqflite.dart' show DatabaseFactory;
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

/// Web app (iPhone Safari, any browser): SQLite compiled to WebAssembly (`web/sqlite3.wasm`), saved
/// in the browser's IndexedDB. Runs in the page itself (no SharedWorker: more reliable on iPhone).
DatabaseFactory platformDatabaseFactory() => databaseFactoryFfiWebNoWebWorker;
