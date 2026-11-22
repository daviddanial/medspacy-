import 'dart:async';
import 'dart:convert';

import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

/// Durable, ordered queue of operations created offline (status changes, expenses, GPS batches).
/// Each row carries the operation id that the server uses for idempotency, so re-sending after a
/// crash or timeout can never create duplicates. Rows are deleted ONLY after the server answers
/// APPLIED or DUPLICATE; CONFLICT/REJECTED rows are kept and shown to the user — never silently dropped.
enum OutboxState { pending, conflict, rejected }

class OutboxOp {
  OutboxOp({required this.id, required this.type, required this.payload, this.jobId, this.sessionId, this.state = OutboxState.pending, this.attempts = 0, this.lastError, required this.createdAt});

  final String id; // == operationId == Idempotency-Key
  final String type; // JOB_STATUS | EXPENSE | GPS_BATCH
  final Map<String, dynamic> payload;
  final String? jobId;
  final String? sessionId;
  final OutboxState state;
  final int attempts;
  final String? lastError;
  final DateTime createdAt;

  Map<String, dynamic> toSyncJson() => {
        'type': type,
        'operationId': id,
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

  static Future<Outbox> open() async {
    final db = await openDatabase(
      p.join(await getDatabasesPath(), 'outbox.db'),
      version: 1,
      onCreate: (db, _) => db.execute('''
        CREATE TABLE outbox (
          id TEXT PRIMARY KEY, type TEXT NOT NULL, job_id TEXT, session_id TEXT,
          payload TEXT NOT NULL, state TEXT NOT NULL DEFAULT 'pending',
          attempts INTEGER NOT NULL DEFAULT 0, last_error TEXT, created_at TEXT NOT NULL
        )'''),
    );
    return Outbox._(db);
  }

  /// Emits the number of operations not yet confirmed by the server.
  Stream<int> get pendingCount => _changes.stream;

  Future<String> enqueue(String type, Map<String, dynamic> payload, {String? jobId, String? sessionId, String? operationId}) async {
    final id = operationId ?? _uuid.v4();
    await _db.insert('outbox', {
      'id': id, 'type': type, 'job_id': jobId, 'session_id': sessionId,
      'payload': jsonEncode(payload), 'created_at': DateTime.now().toUtc().toIso8601String(),
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    await _emit();
    return id;
  }

  Future<List<OutboxOp>> pending({int limit = 100}) async {
    final rows = await _db.query('outbox', where: "state = 'pending'", orderBy: 'created_at ASC', limit: limit);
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
      );
}
