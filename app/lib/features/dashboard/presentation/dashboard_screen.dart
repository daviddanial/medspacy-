import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/backend/providers.dart';
import '../../../core/config/branding.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/dual_date_text.dart';
import '../../../l10n/app_localizations.dart';
import '../domain/dashboard_summary.dart';
import 'widgets/dashboard_card.dart';
import '../../../core/widgets/friendly_error.dart';
import '../../../core/widgets/account_menu.dart';
import '../../../core/motion/motion.dart';
import '../../../core/widgets/action_buttons.dart';

final dashboardProvider = FutureProvider.autoDispose<DashboardSummary>((ref) => ref.watch(dashboardRepositoryProvider).load());

/// Fix 01 — one dashboard for every office role:
///  * operations section for everyone with dashboard.ops.read (dispatcher, accountant, admin);
///  * money cards (daily/monthly expenses, profit & loss, receivables) ONLY when the server sent
///    `finance` — i.e. the user has dashboard.finance.read (admin by default). Nothing is merely hidden.
///  * every number opens the list with the same filter, so the card and the list always agree.
class DashboardScreen extends ConsumerWidget {
  const DashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).languageCode;
    final async = ref.watch(dashboardProvider);
    void openJobs(Counter c, String title) => context.push(Uri(path: '/jobs', queryParameters: {...c.listQuery, 'title': title}).toString());

    return Scaffold(
      appBar: AppBar(
        title: Row(children: [Branding.placeholder.logo(size: 32), const SizedBox(width: 10), Flexible(child: Text(Branding.placeholder.companyName, overflow: TextOverflow.ellipsis))]),
        actions: [IconButton(tooltip: l.liveMap, icon: const Icon(Icons.map_outlined), onPressed: () => context.push('/gps')), const AccountMenuButton()], // Fix 09: Log out
      ),
      floatingActionButton: Pressable(child: FloatingActionButton.extended(onPressed: () => context.push('/appointments/new'), icon: const Icon(Icons.add), label: const Text('New booking'))),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(dashboardProvider.future),
        child: async.when(
          // Fix 17: the shape of the page while it loads, instead of a lone spinner
          loading: () => ListView(padding: const EdgeInsets.all(16), children: const [SkeletonCard(height: 48), SizedBox(height: 12), SkeletonCard(), SizedBox(height: 12), SkeletonCard(), SizedBox(height: 12), SkeletonCard()]),
          error: (e, _) => ListView(children: [FriendlyError(e, onRetry: () => ref.invalidate(dashboardProvider))]),
          data: (d) {
            final o = d.operations;
            final f = d.finance;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
              children: staggered([
                DualDateText(DateTime.now().toUtc(), locale: locale, showTime: false),
                const SizedBox(height: 12),
                // ---- Jobs right now (all office roles) ----
                Wrap(spacing: 8, runSpacing: 8, children: [
                  _CountChip(icon: Icons.local_shipping, label: 'In progress', counter: o.inProgress, onTap: () => openJobs(o.inProgress, 'In progress')),
                  _CountChip(
                    icon: Icons.pending_actions, label: 'Awaiting confirmation', counter: o.awaitingConfirmation,
                    highlight: o.awaitingConfirmation.count > 0,
                    suffix: o.oldestWaitingMinutes == null ? null : ' · oldest ${o.oldestWaitingMinutes} min',
                    onTap: () => context.push('/completions'),
                  ),
                  _CountChip(icon: Icons.schedule, label: 'Waiting to start', counter: o.waitingToStart, onTap: () => openJobs(o.waitingToStart, 'Waiting to start')),
                  if (o.lateToStart.count > 0) _CountChip(icon: Icons.alarm, label: 'Late to start', counter: o.lateToStart, highlight: true, onTap: () => openJobs(o.lateToStart, 'Late to start')),
                  _CountChip(icon: Icons.gps_fixed, label: 'Vehicles live', counter: Counter(o.vehiclesLive), onTap: () => context.push('/gps')),
                  if (o.inProgressWithoutGps > 0) _CountChip(icon: Icons.gps_off, label: 'Running without GPS', counter: Counter(o.inProgressWithoutGps), highlight: true,
                      // Fix 11: say WHY for each job (older server: the plain In progress list)
                      onTap: () => o.withoutGpsJobs.isEmpty ? openJobs(o.inProgress, 'In progress') : showGpsProblems(context, o.withoutGpsJobs)),
                  if (o.missingMapPins.count > 0) _CountChip(icon: Icons.location_off, label: 'Missing map pins', counter: o.missingMapPins, highlight: true, onTap: () => openJobs(o.missingMapPins, 'Missing map pins')),
                ]),
                const SizedBox(height: 12),
                DashboardCard(
                  title: l.upcomingBookings, icon: Icons.event_available, color: context.brand.cardBookings, headline: '${o.upcomingBookings}',
                  lines: [(l.scheduledToday, '${o.scheduledToday.count}'), if (o.next != null) (l.nextAppointment, '${o.next!.number} · ${o.next!.customer}')],
                  onTap: () => context.push('/bookings'),
                ),
                const SizedBox(height: 12),
                DashboardCard(
                  title: l.completedMoves, icon: Icons.task_alt, color: context.brand.cardCompleted, headline: '${o.completedThisMonth.count}',
                  lines: [(l.thisMonth, '${o.completedThisMonth.count}'), (l.today, '${o.completedToday.count}'), (l.yesterday, '${o.completedYesterday.count}')],
                  onTap: () => context.push('/completed'),
                ),
                // ---- Money: only when the server sent it ----
                if (f != null) ...[
                  const SizedBox(height: 12),
                  DashboardCard(title: l.dailyExpenses, icon: Icons.receipt_long, color: context.brand.cardDaily, headline: f.dailyExpenses.format(locale: locale), lines: [('To approve', '${f.expensesPendingApproval}')], onTap: () => context.push('/ledger?tab=expense&scope=daily')),
                  const SizedBox(height: 12),
                  DashboardCard(title: l.monthlyExpenses, icon: Icons.calendar_month, color: context.brand.cardMonthly, headline: f.monthlyExpenses.format(locale: locale), lines: [('Salaries', f.salaries.format(locale: locale))], onTap: () => context.push('/expenses/monthly')),
                  const SizedBox(height: 12),
                  DashboardCard(
                    title: l.profitLoss, icon: Icons.trending_up, color: context.brand.cardProfit, headline: f.netProfit.format(locale: locale),
                    headlineColor: f.isLoss ? context.brand.expense : context.brand.income,
                    lines: [(l.revenue, f.revenue.format(locale: locale)), (l.cashReceived, f.cashReceived.format(locale: locale)), ('Receivables', f.receivablesTotal.format(locale: locale))],
                    onTap: () => context.push('/reports/profit-loss'),
                  ),
                ],
              ]),
            );
          },
        ),
      ),
    );
  }
}

class _CountChip extends StatelessWidget {
  const _CountChip({required this.icon, required this.label, required this.counter, required this.onTap, this.highlight = false, this.suffix});
  final IconData icon;
  final String label;
  final Counter counter;
  final VoidCallback onTap;
  final bool highlight;
  final String? suffix;

  @override
  Widget build(BuildContext context) => ActionChip(
        key: Key('chip:$label'),
        avatar: Icon(icon, size: 18, color: highlight ? Colors.orange.shade800 : null),
        backgroundColor: highlight ? Colors.orange.shade50 : null,
        label: Text('${counter.count} $label${suffix ?? ''}'),
        onPressed: onTap,
      );
}

/// Fix 11 — "Running without GPS": each job, its driver and truck, and the reason in plain words.
Future<void> showGpsProblems(BuildContext context, List<GpsProblem> jobs) => showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (c) {
        final t = Theme.of(c).textTheme;
        return SafeArea(
          child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 0, 16, 16), children: [
            Text('Running without GPS (${jobs.length})', style: t.titleLarge),
            const SizedBox(height: 4),
            Text('These jobs have started, but the office map has no fresh truck position.', style: t.bodySmall),
            for (final j in jobs)
              ListTile(
                key: Key('gps-problem-${j.number}'),
                contentPadding: EdgeInsets.zero,
                leading: Icon(j.reason == 'NO_TRUCK' ? Icons.local_shipping_outlined : Icons.gps_off, color: Theme.of(c).colorScheme.error),
                title: Text('${j.number} · ${j.customer}'),
                subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text([j.driver ?? 'No driver', j.vehicle ?? 'No truck'].join(' · '), style: t.bodySmall),
                  const SizedBox(height: 2),
                  Text(j.explanation),
                ]),
              ),
          ]),
        );
      },
    );
