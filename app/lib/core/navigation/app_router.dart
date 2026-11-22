import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/authentication/domain/session.dart';
import '../../features/authentication/presentation/login_screen.dart';
import '../../features/accounts/presentation/accounts_screen.dart';
import '../../features/appointments/presentation/appointments_screen.dart';
import '../../features/completed_works/presentation/completed_works_screen.dart';
import '../../features/completion/presentation/confirm_completion_screen.dart';
import '../../features/moving_jobs/presentation/jobs_list_screen.dart';
import '../../features/ledger/presentation/ledger_screen.dart';
import '../../features/reports/presentation/reports_screen.dart';
import '../../features/dashboard/presentation/dashboard_screen.dart';
import '../../features/driver_home/presentation/driver_home_screen.dart';
import '../../features/gps_tracking/presentation/live_map_screen.dart';
import '../backend/providers.dart';

/// Role-aware routing. UI guards are convenience only — the API enforces every permission.
final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<UserSession?>(null);
  ref.listen<UserSession?>(sessionProvider, (_, next) => refresh.value = next, fireImmediately: true);

  bool allowed(UserSession s, String path) {
    if (path.startsWith('/accounts')) return s.can('users.manage');
    if (path.startsWith('/appointments')) return s.can('appointments.read.all');
    if (path.startsWith('/admin')) return s.can('dashboard.ops.read');
    if (path.startsWith('/completed') || path.startsWith('/jobs') || path.startsWith('/completions')) return s.can('dashboard.ops.read') || s.can('jobs.complete.approve');
    if (path.startsWith('/ledger')) return s.can('finance.reports.read') || s.can('expenses.read.all') || s.can('payments.read');
    if (path.startsWith('/reports') || path.startsWith('/expenses/monthly')) {
      return s.can('dashboard.finance.read') || s.can('finance.reports.read');
    }
    if (path.startsWith('/gps')) return s.can('gps.live.read');
    return true;
  }

  return GoRouter(
    initialLocation: '/login',
    refreshListenable: refresh,
    redirect: (context, state) {
      final s = ref.read(sessionProvider);
      final loc = state.matchedLocation;
      if (s == null) return loc == '/login' ? null : '/login';
      final home = s.isFieldRole ? '/my-jobs' : '/admin';
      if (loc == '/login') return home;
      if (!allowed(s, loc)) return home;
      return null;
    },
    routes: [
      GoRoute(path: '/login', builder: (_, __) => const LoginScreen()),
      GoRoute(path: '/admin', builder: (_, __) => const DashboardScreen()),
      GoRoute(path: '/ledger', builder: (_, st) => LedgerScreen(initialTab: st.uri.queryParameters['tab'] == 'expense' ? 1 : 0)),
      GoRoute(path: '/reports', builder: (_, __) => const ReportsScreen()),
      GoRoute(path: '/accounts', builder: (_, __) => const AccountsScreen()),
      GoRoute(path: '/appointments', builder: (_, __) => const AppointmentsScreen()),
      GoRoute(path: '/my-jobs', builder: (_, __) => const DriverHomeScreen()),
      GoRoute(path: '/completed', builder: (_, __) => const CompletedWorksScreen()),
      GoRoute(path: '/completions', builder: (_, __) => const CompletionQueueScreen()),
      GoRoute(path: '/jobs', builder: (_, st) => JobsListScreen(filters: Map.of(st.uri.queryParameters)..remove('title'), title: st.uri.queryParameters['title'] ?? 'Jobs')),
      GoRoute(path: '/gps', builder: (_, __) => const LiveMapScreen()),
      // Remaining screens follow the same pattern: /appointments, /appointments/calendar, /customers,
      // /jobs/:id, /expenses/daily, /expenses/monthly, /expenses/approvals, /salaries, /vehicles,
      // /employees, /reports/profit-loss, /reports/receivables, /reports/*, /notifications, /settings.
    ],
    errorBuilder: (_, state) => Scaffold(body: Center(child: Text('Not found: ${state.uri}'))),
  );
});
