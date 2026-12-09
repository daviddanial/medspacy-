/// Mirror of backend job-state-machine.ts — used for offline UI validation only.
/// The server remains authoritative.
enum JobStatus {
  booked, confirmed, assigned, teamEnRoute, arrivedAtPickup, packing, loading, inTransit,
  arrivedAtDestination, unloading, pendingApproval, completed, cancelled;

  static JobStatus fromApi(String s) => switch (s) {
        'BOOKED' => booked,
        'CONFIRMED' => confirmed,
        'ASSIGNED' => assigned,
        'TEAM_EN_ROUTE' => teamEnRoute,
        'ARRIVED_AT_PICKUP' => arrivedAtPickup,
        'PACKING' => packing,
        'LOADING' => loading,
        'IN_TRANSIT' => inTransit,
        'ARRIVED_AT_DESTINATION' => arrivedAtDestination,
        'UNLOADING' => unloading,
        'PENDING_APPROVAL' => pendingApproval,
        'COMPLETED' => completed,
        'CANCELLED' => cancelled,
        _ => throw ArgumentError('Unknown job status $s'),
      };

  String toApi() => switch (this) {
        teamEnRoute => 'TEAM_EN_ROUTE',
        arrivedAtPickup => 'ARRIVED_AT_PICKUP',
        inTransit => 'IN_TRANSIT',
        arrivedAtDestination => 'ARRIVED_AT_DESTINATION',
        pendingApproval => 'PENDING_APPROVAL',
        _ => name.toUpperCase(),
      };

  /// Next step a FIELD user (driver/supervisor) can trigger from the driver home screen.
  JobStatus? get nextFieldStep => switch (this) {
        confirmed => teamEnRoute, // Fix 09: an assigned driver may start a confirmed job (no truck chosen yet)
        assigned => teamEnRoute,
        teamEnRoute => arrivedAtPickup,
        arrivedAtPickup => packing,
        packing => loading,
        loading => inTransit,
        inTransit => arrivedAtDestination,
        arrivedAtDestination => unloading,
        unloading => completed, // server turns this into pendingApproval when approval is required
        _ => null,
      };

  bool get isActiveFieldWork => index >= teamEnRoute.index && index <= unloading.index;
  bool get isClosed => this == completed || this == cancelled;

  String labelEn() => switch (this) {
        booked => 'Booked',
        confirmed => 'Confirmed',
        assigned => 'Assigned',
        teamEnRoute => 'Team en route',
        arrivedAtPickup => 'Arrived at pickup',
        packing => 'Packing',
        loading => 'Loading',
        inTransit => 'In transit',
        arrivedAtDestination => 'Arrived at destination',
        unloading => 'Unloading',
        pendingApproval => 'Awaiting approval',
        completed => 'Completed',
        cancelled => 'Cancelled',
      };
}
