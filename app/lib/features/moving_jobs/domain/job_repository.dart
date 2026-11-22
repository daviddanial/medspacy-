import 'job_status.dart';
import 'moving_job.dart';

/// Backend-agnostic contract. Implemented by RestJobRepository today, FirebaseJobRepository later.
abstract interface class JobRepository {
  Future<List<MovingJob>> myJobs();
  Future<List<MovingJob>> list(Map<String, String> filters);
  Future<MovingJob> byId(String id);
  Future<List<CompletedGroup>> completed({DateTime? from, DateTime? to, String? query});

  /// Offline-safe: queued locally with an operation id, applied optimistically, synced later.
  Future<MovingJob> updateStatus(MovingJob job, JobStatus to, {double? lat, double? lng, String? note});
}
