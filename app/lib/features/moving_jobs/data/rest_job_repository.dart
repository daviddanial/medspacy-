import 'package:dio/dio.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/money/money.dart';
import '../../../core/offline/outbox.dart';
import '../domain/job_repository.dart';
import '../domain/job_status.dart';
import '../domain/moving_job.dart';

/// REST/PostgreSQL implementation. DTO -> entity mapping is confined to this file.
class RestJobRepository implements JobRepository {
  RestJobRepository(this._dio, this._outbox);
  final Dio _dio;
  final Outbox _outbox;

  @override
  Future<List<MovingJob>> myJobs() async {
    try {
      final r = await _dio.get<Map<String, dynamic>>('/jobs', queryParameters: {'pageSize': 50});
      return (r.data!['items'] as List).cast<Map<String, dynamic>>().map(_toEntity).toList();
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<List<MovingJob>> list(Map<String, String> filters) async {
    try {
      final r = await _dio.get<Map<String, dynamic>>('/jobs', queryParameters: {...filters, 'pageSize': 100});
      return (r.data!['items'] as List).cast<Map<String, dynamic>>().map(_toEntity).toList();
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<MovingJob> byId(String id) async {
    try {
      final r = await _dio.get<Map<String, dynamic>>('/jobs/$id');
      return _toEntity(r.data!);
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<List<CompletedGroup>> completed({DateTime? from, DateTime? to, String? query}) async {
    try {
      final r = await _dio.get<Map<String, dynamic>>('/jobs/completed', queryParameters: {
        if (from != null) 'from': from.toUtc().toIso8601String(),
        if (to != null) 'to': to.toUtc().toIso8601String(),
        if (query != null && query.isNotEmpty) 'q': query,
      });
      return (r.data!['groups'] as List).cast<Map<String, dynamic>>().map((g) => CompletedGroup(
            date: DateTime.parse(g['date'] as String),
            jobs: (g['items'] as List).cast<Map<String, dynamic>>().map(_toEntity).toList(),
          )).toList();
    } catch (e) {
      throw mapDioError(e);
    }
  }

  @override
  Future<MovingJob> updateStatus(MovingJob job, JobStatus to, {double? lat, double? lng, String? note}) async {
    // Always go through the outbox: identical code path online and offline.
    await _outbox.enqueue('JOB_STATUS', {
      'toStatus': to.toApi(),
      'occurredAt': DateTime.now().toUtc().toIso8601String(),
      if (lat != null) 'latitude': lat,
      if (lng != null) 'longitude': lng,
      if (note != null) 'note': note,
    }, jobId: job.id);
    return job.copyWith(status: to == JobStatus.completed ? JobStatus.pendingApproval : to);
  }

  static Place _place(Map<String, dynamic>? m) => Place(
        address: (m?['addressText'] as String?) ?? '',
        lat: double.tryParse('${m?['latitude']}'),
        lng: double.tryParse('${m?['longitude']}'),
        floor: m?['floor'] as int?,
        hasElevator: (m?['hasElevator'] as bool?) ?? false,
      );

  static MovingJob _toEntity(Map<String, dynamic> j) {
    final customer = (j['customer'] as Map?)?.cast<String, dynamic>() ?? const {};
    final assignments = ((j['assignments'] as List?) ?? const []).cast<Map<String, dynamic>>();
    final vehicle = (j['vehicle'] as Map?)?.cast<String, dynamic>();
    return MovingJob(
      id: j['id'] as String,
      number: j['number'] as String,
      customerName: (customer['fullName'] as String?) ?? '',
      customerPhone: (customer['primaryPhone'] as String?) ?? '',
      scheduledStart: DateTime.parse(j['scheduledStart'] as String),
      pickup: _place((j['pickup'] as Map?)?.cast<String, dynamic>()),
      destination: _place((j['destination'] as Map?)?.cast<String, dynamic>()),
      status: JobStatus.fromApi(j['status'] as String),
      crew: assignments.map((a) {
        final e = (a['employee'] as Map).cast<String, dynamic>();
        return CrewMember(employeeId: e['id'] as String? ?? '', name: e['fullName'] as String? ?? '', role: a['role'] as String, phone: e['phone'] as String?);
      }).toList(),
      vehicleLabel: vehicle == null ? null : '${vehicle['registrationNumber']} · ${vehicle['name']}',
      agreedPrice: j['agreedPrice'] == null ? null : Money.parse('${j['agreedPrice']}'),
      outstanding: j['outstanding'] == null ? null : Money.parse('${j['outstanding']}'),
      completedAt: j['completedAt'] == null ? null : DateTime.parse(j['completedAt'] as String),
      version: (j['version'] as int?) ?? 1,
      myAssignmentStatus: j['myAssignmentStatus'] as String?,
    );
  }
}
