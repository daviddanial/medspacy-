import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import 'db_factory.dart';

/// Durable, ordered queue of operations created offline (status changes, expenses, GPS batches).
/// Each row carries the operation id that the server uses for idempotency, so re-sending after a
/// crash or timeout can never create duplicates. Rows are deleted ONLY after the server answers
/// APPLIED or DUPLICATE; CONFLICT/REJECTED rows are kept and shown to the user — never silently dropped.
///
/// Fix 11 — every row remembers WHO saved it (`user_id`, `user_name`). It is sent only while that
/// user is logged in (one phone may be used by a driver and then by the admin: the driver's job steps
/// and expenses must never be applied as the admin). Truck positions (`via_token`) are sent with the
/// GPS session's own token, whoever is logged in, or nobody.
enum OutboxState { pending, conflict, rejected }

class OutboxOp {
  OutboxOp({required this.id, required this.type, required this.payload, this.jobId, this.sessionId, this.state = OutboxState.pending, this.attempts = 0, this.lastError, required this.createdAt, this.userId, this.userName, this.viaToken = false});

  final String id; // == operationId == Idempotency-Key
  final String type; // JOB_STATUS | EXPENSE | GPS_BATCH
  final Map<String, dynamic> payload;
  final String? jobId;
  final String? sessionId;
  final OutboxState state;
  final int attempts;
  final String? lastError;
  final DateTime createdAt;
  final String? userId; // Fix 11: who saved it (null = saved by an app older than v1.12)
  final String? userName;
  final bool viaToken; // Fix 11: a GPS batch sent with the session's upload token

  Map<String, dynamic> toSyncJson() => {
        'type': type,
        'operationId': id,
        if (userId != null) 'userId': userId,
        if (jobId != null) 'jobId': jobId,
        if (sessionId != null) 'sessionId': sessionId,
        'payload': payload,
      };
}

class Outbox {
  Outbox._(this._db);
  final Database _db;
  final _changes = StreamController<int>.broadcast();
  static const _uuid = Uuid();

  /// Fix 11: the logged-in user (set by the app whenever the session changes; null = logged out).
  ({String id, String name})? owner;

  /// [factory] / [path]: tests use an in-memory database (sqflite_common_ffi).
  static Future<Outbox> open({DatabaseFactory? factory, String? path}) async {
    final f = factory ?? platformDatabaseFactory(); // Fix 12: browser SQLite in the web app
    final db = await f.openDatabase(
      path ?? (kIsWeb ? 'outbox.db' : p.join(await getDatabasesPath(), 'outbox.db')),
      options: OpenDatabaseOptions(
      version: 2,
      onCreate: (db, _) => db.execute('''
        CREATE TABLE outbox (
          id TEXT PRIMARY KEY, type TEXT NOT NULL, job_id TEXT, session_id TEXT,
          payload TEXT NOT NULL, state TEXT NOT NULL DEFAULT 'pending',
          attempts INTEGER NOT NULL DEFAULT 0, last_error TEXT, created_at TEXT NOT NULL,
          user_id TEXT, user_name TEXT, via_token INTEGER NOT NULL DEFAULT 0
        )'''),
      onUpgrade: (db, from, _) async {
        if (from < 2) {
          // Fix 11: rows saved before the update keep user_id NULL and are sent by the next login, as before.
          await db.execute('ALTER TABLE outbox ADD COLUMN user_id TEXT');
          await db.execute('ALTER TABLE outbox ADD COLUMN user_name TEXT');
          await db.execute('ALTER TABLE outbox ADD COLUMN via_token INTEGER NOT NULL DEFAULT 0');
        }
      },
    ));
    return Outbox._(db);
  }

  /// Emits the number of operations not yet confirmed by the server.
  Stream<int> get pendingCount => _changes.stream;

  Future<String> enqueue(String type, Map<String, dynamic> payload, {String? jobId, String? sessionId, String? operationId, bool viaToken = false}) async {
    final id = operationId ?? _uuid.v4();
    await _db.insert('outbox', {
      'id': id, 'type': type, 'job_id': jobId, 'session_id': sessionId,
      'user_id': owner?.id, 'user_name': owner?.name, 'via_token': viaToken ? 1 : 0,
      'payload': jsonEncode(payload), 'created_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    await _emit();
    return id;
  }

  /// Everything still waiting (for the "Waiting to sync" sheet), whoever saved it.
  Future<List<OutboxOp>> pending({int limit = 100}) async {
    final rows = await _db.query('outbox', where: "state = 'pending'", orderBy: 'created_at ASC', limit: limit);
    return rows.map(_fromRow).toList();
  }

  /// Fix 11: what [userId] may send with his login: his own items + items saved before v1.12.
  Future<List<OutboxOp>> pendingFor(String userId, {int limit = 50}) async {
    final rows = await _db.query('outbox', where: "state = 'pending' AND via_token = 0 AND (user_id IS NULL OR user_id = ?)", whereArgs: [userId], orderBy: 'created_at ASC', limit: limit);
    return rows.map(_fromRow).toList();
  }

  /// Fix 11: truck positions sent with the GPS session's token (no login needed).
  Future<List<OutboxOp>> pendingGps({int limit = 50}) async {
    final rows = await _db.query('outbox', where: "state = 'pending' AND via_token = 1", orderBy: 'created_at ASC', limit: limit);
    return rows.map(_fromRow).toList();
  }

  Future<List<OutboxOp>> needsAttention() async =>
      (await _db.query('outbox', where: "state != 'pending'", orderBy: 'created_at ASC')).map(_fromRow).toList();

  Future<void> markDone(String id) async {
    await _db.delete('outbox', where: 'id = ?', whereArgs: [id]);
    await _emit();
  }

  Future<void> markFailed(String id, OutboxState state, String error) async {
    await _db.rawUpdate('UPDATE outbox SET state = ?, attempts = attempts + 1, last_error = ? WHERE id = ?', [state.name, error, id]);
    await _emit();
  }

  Future<void> retry(String id) async {
    await _db.update('outbox', {'state': 'pending'}, where: 'id = ?', whereArgs: [id]);
    await _emit();
  }

  Future<void> _emit() async {
    final n = Sqflite.firstIntValue(await _db.rawQuery("SELECT COUNT(*) FROM outbox")) ?? 0;
    _changes.add(n);
  }

  OutboxOp _fromRow(Map<String, Object?> r) => OutboxOp(
        id: r['id']! as String,
        type: r['type']! as String,
        jobId: r['job_id'] as String?,
        sessionId: r['session_id'] as String?,
        payload: jsonDecode(r['payload']! as String) as Map<String, dynamic>,
        state: OutboxState.values.byName(r['state']! as String),
        attempts: r['attempts']! as int,
        lastError: r['last_error'] as String?,
        createdAt: DateTime.parse(r['created_at']! as String),
        userId: r['user_id'] as String?,
        userName: r['user_name'] as String?,
        viaToken: (r['via_token'] as int? ?? 0) == 1,
      );
}
