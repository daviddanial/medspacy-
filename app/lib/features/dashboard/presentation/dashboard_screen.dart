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
        actions: [
          IconButton(tooltip: l.liveMap, icon: const Icon(Icons.map_outlined), onPressed: () => context.push('/gps')),
          PopupMenuButton<String>(
            tooltip: 'Account menu',
            onSelected: (v) async {
              if (v == 'ledger') {
                context.push('/ledger');
              } else if (v == 'reports') {
                context.push('/reports');
              } else if (v == 'accounts') {
                context.push('/accounts');
              } else if (v == 'logout') {
                await ref.read(authRepositoryProvider).logout();
                ref.read(sessionProvider.notifier).state = null;
              }
            },
            itemBuilder: (_) => [
              if (ref.watch(sessionProvider)?.can('finance.reports.read') ?? false)
                const PopupMenuItem(value: 'reports', child: ListTile(leading: Icon(Icons.bar_chart), title: Text('Reports'))),
              if (ref.watch(sessionProvider)?.can('finance.reports.read') ?? false)
                const PopupMenuItem(value: 'ledger', child: ListTile(leading: Icon(Icons.menu_book), title: Text('Ledger'))),
              if (ref.watch(sessionProvider)?.can('users.manage') ?? false)
                const PopupMenuItem(value: 'accounts', child: ListTile(leading: Icon(Icons.manage_accounts), title: Text('Accounts'))),
              const PopupMenuItem(value: 'logout', child: ListTile(leading: Icon(Icons.logout), title: Text('Sign out'))),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(onPressed: () => context.push('/appointments'), icon: const Icon(Icons.add), label: const Text('New booking')),
      body: RefreshIndicator(
        onRefresh: () => ref.refresh(dashboardProvider.future),
        child: async.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => ListView(children: [Padding(padding: const EdgeInsets.all(24), child: Text('$e'))]),
          data: (d) {
            final o = d.operations;
            final f = d.finance;
            return ListView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
              children: [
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
                  if (o.inProgressWithoutGps > 0) _CountChip(icon: Icons.gps_off, label: 'Running without GPS', counter: Counter(o.inProgressWithoutGps), highlight: true, onTap: () => openJobs(o.inProgress, 'In progress')),
                  if (o.missingMapPins.count > 0) _CountChip(icon: Icons.location_off, label: 'Missing map pins', counter: o.missingMapPins, highlight: true, onTap: () => openJobs(o.missingMapPins, 'Missing map pins')),
                ]),
                const SizedBox(height: 12),
                DashboardCard(
                  title: l.upcomingBookings, icon: Icons.event_available, color: AppColors.cardBookings, headline: '${o.upcomingBookings}',
                  lines: [(l.scheduledToday, '${o.scheduledToday.count}'), if (o.next != null) (l.nextAppointment, '${o.next!.number} · ${o.next!.customer}')],
                  onTap: () => context.push('/appointments'),
                ),
                const SizedBox(height: 12),
                DashboardCard(
                  title: l.completedMoves, icon: Icons.task_alt, color: AppColors.cardCompleted, headline: '${o.completedThisMonth.count}',
                  lines: [(l.thisMonth, '${o.completedThisMonth.count}'), (l.today, '${o.completedToday.count}'), (l.yesterday, '${o.completedYesterday.count}')],
                  onTap: () => context.push('/completed'),
                ),
                // ---- Money: only when the server sent it ----
                if (f != null) ...[
                  const SizedBox(height: 12),
                  DashboardCard(title: l.dailyExpenses, icon: Icons.receipt_long, color: AppColors.cardDaily, headline: f.dailyExpenses.format(locale: locale), lines: [('To approve', '${f.expensesPendingApproval}')], onTap: () => context.push('/ledger?tab=expense')),
                  const SizedBox(height: 12),
                  DashboardCard(title: l.monthlyExpenses, icon: Icons.calendar_month, color: AppColors.cardMonthly, headline: f.monthlyExpenses.format(locale: locale), lines: [('Salaries', f.salaries.format(locale: locale))], onTap: () => context.push('/ledger?tab=expense')),
                  const SizedBox(height: 12),
                  DashboardCard(
                    title: l.profitLoss, icon: Icons.trending_up, color: AppColors.cardProfit, headline: f.netProfit.format(locale: locale),
                    headlineColor: f.isLoss ? AppColors.completedToday : AppColors.completedEarlier,
                    lines: [(l.revenue, f.revenue.format(locale: locale)), (l.cashReceived, f.cashReceived.format(locale: locale)), ('Receivables', f.receivablesTotal.format(locale: locale))],
                    onTap: () => context.push('/reports'),
                  ),
                ],
              ],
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
