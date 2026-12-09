import '../../../core/money/money.dart';
import 'job_status.dart';

/// Domain entity — independent of REST DTOs and Firestore documents.
class Place {
  const Place({required this.address, this.lat, this.lng, this.floor, this.hasElevator = false});
  final String address;
  final double? lat;
  final double? lng;
  final int? floor;
  final bool hasElevator;
}

class CrewMember {
  const CrewMember({required this.employeeId, required this.name, required this.role, this.phone});
  final String employeeId;
  final String name;
  final String role; // SUPERVISOR | DRIVER | PACKER | LABORER | HELPER
  final String? phone;
}

class MovingJob {
  const MovingJob({
    required this.id,
    required this.number,
    required this.customerName,
    required this.customerPhone,
    required this.scheduledStart,
    required this.pickup,
    required this.destination,
    required this.status,
    required this.crew,
    this.vehicleId,
    this.vehicleLabel,
    this.agreedPrice,
    this.outstanding,
    this.completedAt,
    this.version = 1,
    this.myAssignmentStatus,
  });

  final String id;
  final String number; // JOB-000123
  final String customerName;
  final String customerPhone;
  final DateTime scheduledStart; // canonical UTC instant
  final Place pickup;
  final Place destination;
  final JobStatus status;
  final List<CrewMember> crew;
  final String? vehicleId;
  final String? vehicleLabel;
  final Money? agreedPrice; // null for roles without price permission (server omits it)
  final Money? outstanding;
  final DateTime? completedAt;
  final int version;
  /// null when the signed-in user has no assignment; ASSIGNED until they accept.
  final String? myAssignmentStatus;

  String get title => '$number — $customerName';

  MovingJob copyWith({JobStatus? status}) => MovingJob(
        id: id, number: number, customerName: customerName, customerPhone: customerPhone,
        scheduledStart: scheduledStart, pickup: pickup, destination: destination,
        status: status ?? this.status, crew: crew, vehicleId: vehicleId, vehicleLabel: vehicleLabel,
        agreedPrice: agreedPrice, outstanding: outstanding, completedAt: completedAt, version: version,
        myAssignmentStatus: myAssignmentStatus,
      );
}

class CompletedGroup {
  const CompletedGroup({required this.date, required this.jobs});
  final DateTime date; // Addis-local calendar date
  final List<MovingJob> jobs;
}
