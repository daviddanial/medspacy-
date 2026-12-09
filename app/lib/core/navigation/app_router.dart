import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/authentication/domain/session.dart';
import '../../features/authentication/presentation/login_screen.dart';
import '../../features/accounts/presentation/accounts_screen.dart';
import '../../features/completed_works/presentation/completed_works_screen.dart';
import '../../features/completion/presentation/confirm_completion_screen.dart';
import '../../features/moving_jobs/presentation/jobs_list_screen.dart';
import '../../features/ledger/domain/ledger.dart';
import '../../features/booking_calendar/presentation/fleet_calendar_screen.dart';
import '../../features/reports/domain/period_report.dart';
import '../../features/reports/presentation/reports_screen.dart';
import '../../features/reports/presentation/profit_loss_screen.dart';
import '../../features/appointments/presentation/new_booking_screen.dart';
import '../../features/appointments/presentation/edit_booking_screen.dart';
import '../../features/ledger/presentation/ledger_screen.dart';
import '../../features/ledger/presentation/new_expense_screen.dart';
import '../../features/ledger/presentation/new_income_screen.dart';
import '../../features/dashboard/presentation/dashboard_screen.dart';
import '../../features/driver_home/presentation/driver_home_screen.dart';
import '../../features/gps_tracking/presentation/live_map_screen.dart';
import '../backend/providers.dart';

/// Role-aware routing. UI guards are convenience only — the API enforces every permission.
final routerProvider = Provider<GoRouter>((ref) {
  final refresh = ValueNotifier<UserSession?>(null);
  ref.listen<UserSession?>(sessionProvider, (_, next) => refresh.value = next, fireImmediately: true);

  bool allowed(UserSession s, String path) {
    if (path.startsWith('/admin') || path.startsWith('/jobs')) return s.can('dashboard.ops.read');
    if (path.startsWith('/completions')) return s.can('jobs.complete.approve');
    if (path.startsWith('/accounts')) return s.can('users.manage');
    if (path.startsWith('/appointments/')) return s.can('appointments.write'); // new + Fix 14 /:id/edit
    if (path.startsWith('/bookings')) return s.can('appointments.read.all') || s.can('jobs.read.all');
    // Money screens: admin (dashboard.finance.read) or explicitly granted finance users only.
    // Fix 07: recording income/expenses — the form shows only what the user may record (server decides).
    if (path.startsWith('/ledger/new')) return s.can('payments.record') || s.can('expenses.record.any') || s.can('expenses.record.job') || s.can('salaries.write');
    if (path.startsWith('/reports') || path.startsWith('/expenses') || path.startsWith('/ledger')) return s.can('dashboard.finance.read') || s.can('finance.reports.read');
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
      GoRoute(path: '/my-jobs', builder: (_, __) => const DriverHomeScreen()),
      GoRoute(path: '/completed', builder: (_, __) => const CompletedWorksScreen()),
      GoRoute(path: '/gps', builder: (_, __) => const LiveMapScreen()),
      GoRoute(path: '/jobs', builder: (_, st) => JobsListScreen(filters: Map.of(st.uri.queryParameters)..remove('title'), title: st.uri.queryParameters['title'] ?? 'Jobs')),
      GoRoute(path: '/completions', builder: (_, __) => const CompletionQueueScreen()),
      // Fix 03: heat-map booking calendar (vehicle × morning/afternoon).
      GoRoute(path: '/bookings', builder: (_, __) => const FleetCalendarScreen()),
      // Fix 04: reports with Day / Week / Month / Year filter (money guard above covers /reports).
      GoRoute(
        path: '/reports',
        // Month/Year follow the user's calendar preference (Ethiopian by default).
        builder: (_, __) => ReportsScreen(calendar: ref.read(sessionProvider)?.calendar == 'gregorian' ? ReportCalendar.gregorian : ReportCalendar.ethiopian),
      ),
      // Fix 05: the detailed P&L (dashboard card) with Day / Week / Month / Year on top.
      GoRoute(
        path: '/reports/profit-loss',
        builder: (_, __) => ProfitLossScreen(calendar: ref.read(sessionProvider)?.calendar == 'gregorian' ? ReportCalendar.gregorian : ReportCalendar.ethiopian),
      ),
      // Fix 05: full-screen New booking (replaces the dialog). ?date=&vehicleId=&parts= from the calendar.
      GoRoute(path: '/appointments/new', builder: (_, st) => NewBookingScreen.fromQuery(st.uri.queryParameters)),
      // Fix 14: open a booking → edit (day, truck, price, name, phone, places) or delete it
      GoRoute(path: '/appointments/:id/edit', builder: (_, st) => EditBookingScreen(appointmentId: st.pathParameters['id']!)),
      // Kept from v1.5: account management for admins.
      GoRoute(path: '/accounts', builder: (_, __) => const AccountsScreen()),
      // Fix 02: /ledger?tab=income|expense — the tab decides the floating button, never the reverse.
      GoRoute(path: '/ledger', builder: (_, st) => LedgerScreen(initialKind: ledgerKindFromQuery(st.uri.queryParameters['tab']), initialScope: expenseScopeFromQuery(st.uri.queryParameters['scope']))),
      // Fix 07: the ledger's + buttons (v1.6 showed "Not found: /ledger/new?kind=…")
      GoRoute(
        path: '/ledger/new',
        builder: (_, st) => st.uri.queryParameters['kind'] == 'income'
            ? const NewIncomeScreen()
            : NewExpenseScreen(initialMode: st.uri.queryParameters['scope'] == 'monthly' ? ExpenseMode.monthly : ExpenseMode.daily),
      ),
      // Fix 07: dashboard "Daily expenses" / "Monthly expenses" cards (v1.6: "Not found: /expenses/monthly")
      GoRoute(path: '/expenses/daily', builder: (_, __) => const LedgerScreen(initialKind: LedgerKind.expense, initialScope: ExpenseScope.daily)),
      GoRoute(path: '/expenses/monthly', builder: (_, __) => const LedgerScreen(initialKind: LedgerKind.expense, initialScope: ExpenseScope.monthly)),
      // Remaining screens follow the same pattern: /appointments, /appointments/calendar, /customers,
      // /jobs/:id, /expenses/daily, /expenses/monthly, /expenses/approvals, /salaries, /vehicles,
      // /employees, /reports/receivables, /reports/*, /notifications, /settings.
    ],
    errorBuilder: (_, state) => Scaffold(body: Center(child: Text('Not found: ${state.uri}'))),
  );
});
