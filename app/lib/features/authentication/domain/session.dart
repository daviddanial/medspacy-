/// Role drives the shell: ADMIN/ACCOUNTANT/DISPATCHER get the dashboard, field roles get the
/// simplified driver/crew home. Permissions mirror the server list (server still enforces).
enum AppRole { admin, supervisor, driver, packer, accountant, dispatcher }

class UserSession {
  const UserSession({required this.userId, required this.fullName, required this.role, required this.permissions, this.employeeId, this.locale = 'am', this.calendar = 'ethiopian', this.mustChangePassword = false});

  final String userId;
  final String? employeeId;
  final String fullName;
  final AppRole role;
  final Set<String> permissions;
  final String locale;
  final String calendar;
  final bool mustChangePassword;

  bool can(String permission) => permissions.contains(permission);
  bool get isFieldRole => role == AppRole.driver || role == AppRole.packer || role == AppRole.supervisor;
}

abstract interface class AuthRepository {
  Future<UserSession> login(String username, String password);
  Future<UserSession?> restore();
  Future<void> logout();
}
