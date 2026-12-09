import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/backend/providers.dart';
import '../../../core/money/money.dart';
import '../../../core/widgets/friendly_error.dart';
import '../domain/breakdown.dart';
import '../domain/period_report.dart';

final breakdownProvider = FutureProvider.autoDispose.family<Breakdown, (ReportQuery, String)>((ref, k) {
  ref.keepAlive();
  return ref.watch(breakdownRepositoryProvider).load(k.$1, locale: k.$2);
});

double _v(Money m) => double.parse(m.toApi()); // drawing only — sums always come from the server

/// Fix 08 — added UNDER the existing Reports cards (nothing above is removed):
///   1. Share by category — pie (donut) + legend with amount and %
///   2. Category breakdown — every category with its subcategories; tap one → its dated entries
///   3. Subcategory trend — one line per subcategory of the chosen category over the chart periods
/// Follows the Income / Expense switch and the Day / Week / Month / Year period of the screen.
class BreakdownSection extends ConsumerWidget {
  const BreakdownSection({super.key, required this.query});
  final ReportQuery query;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final locale = Localizations.localeOf(context).languageCode;
    final b = ref.watch(breakdownProvider((query, locale)));
    return b.when(
      loading: () => const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
      error: (e, _) => FriendlyError(e, compact: true, onRetry: () => ref.invalidate(breakdownProvider((query, locale)))),
      data: (d) => d.categories.isEmpty
          ? const SizedBox.shrink()
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _PieCard(data: d, kind: query.kind),
              const SizedBox(height: 12),
              _BreakdownListCard(data: d, query: query),
              const SizedBox(height: 12),
              _TrendCard(data: d),
            ]),
    );
  }
}

/// "1,500.00 ETB · 6%" — never wraps; shrinks a little when the system text is very large.
class _Amount extends StatelessWidget {
  const _Amount(this.amount, this.share, {this.style});
  final Money amount;
  final double share;
  final TextStyle? style;
  @override
  Widget build(BuildContext context) => Flexible(
        flex: 5,
        child: Align(
          alignment: Alignment.centerRight,
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text.rich(TextSpan(children: [
              TextSpan(text: amount.format(), style: style),
              TextSpan(text: '  ${share.toStringAsFixed(0)}%', style: Theme.of(context).textTheme.bodySmall),
            ])),
          ),
        ),
      );
}

class _Swatch extends StatelessWidget {
  const _Swatch(this.color, {this.size = 12});
  final Color color;
  final double size;
  @override
  Widget build(BuildContext context) => Container(width: size, height: size, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3)));
}

// ----------------------------------------------------------------------------- 1. pie
class _PieCard extends StatelessWidget {
  const _PieCard({required this.data, required this.kind});
  final Breakdown data;
  final ReportKind kind;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final slices = data.categories.where((c) => _v(c.total) > 0).toList();
    return Card(
      key: const Key('pie-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Share by category', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 12),
          Center(
            child: SizedBox.square(
              dimension: 200,
              child: Semantics(
                label: 'Pie chart. ${[for (final c in slices) '${c.label} ${c.share}%'].join(', ')}',
                excludeSemantics: true,
                child: CustomPaint(
                  painter: _DonutPainter([for (final c in slices) (_v(c.total), slotColor(c.slot))], Theme.of(context).cardTheme.color ?? Colors.white),
                  child: Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('Total', style: t.bodySmall),
                      FittedBox(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 40), child: Text(data.total.format(), style: t.titleMedium?.copyWith(fontWeight: FontWeight.w800)))),
                    ]),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          for (final c in data.categories)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                _Swatch(slotColor(c.slot)),
                const SizedBox(width: 8),
                Expanded(flex: 5, child: Text(c.label, style: t.bodyMedium)),
                const SizedBox(width: 8),
                _Amount(c.total, c.share, style: t.bodyMedium),
              ]),
            ),
        ]),
      ),
    );
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter(this.slices, this.surface);
  final List<(double, Color)> slices;
  final Color surface;

  @override
  void paint(Canvas canvas, Size size) {
    final total = slices.fold<double>(0, (a, s) => a + s.$1);
    if (total <= 0) return;
    final rect = Offset.zero & size;
    final stroke = size.width * 0.18;
    final arc = rect.deflate(stroke / 2);
    var start = -math.pi / 2;
    for (final s in slices) {
      final sweep = s.$1 / total * 2 * math.pi;
      canvas.drawArc(arc, start, sweep, false, Paint()..style = PaintingStyle.stroke..strokeWidth = stroke..color = s.$2);
      start += sweep;
    }
    if (slices.length > 1) {
      // 2 px surface gaps between slices
      start = -math.pi / 2;
      final gap = Paint()..color = surface..strokeWidth = 2;
      final c = rect.center, r1 = size.width / 2 - stroke, r2 = size.width / 2;
      for (final s in slices) {
        canvas.drawLine(c + Offset(math.cos(start) * r1, math.sin(start) * r1), c + Offset(math.cos(start) * r2, math.sin(start) * r2), gap);
        start += s.$1 / total * 2 * math.pi;
      }
    }
  }

  @override
  bool shouldRepaint(_DonutPainter old) => old.slices != slices;
}

// ----------------------------------------------------------------------------- 2. list
class _BreakdownListCard extends ConsumerWidget {
  const _BreakdownListCard({required this.data, required this.query});
  final Breakdown data;
  final ReportQuery query;

  Future<void> _entries(BuildContext context, WidgetRef ref, BreakdownCategory c, BreakdownSub s) => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (ctx) => DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          builder: (ctx, scroll) => FutureBuilder<List<BreakdownEntry>>(
            future: ref.read(breakdownRepositoryProvider).entries(query, category: c.code, subcategory: s.code),
            builder: (ctx, snap) {
              final t = Theme.of(ctx).textTheme;
              return ListView(controller: scroll, padding: const EdgeInsets.fromLTRB(16, 0, 16, 24), children: [
                Text('${c.label} › ${s.label}', style: t.titleMedium),
                Text('${s.total.format()} · ${s.count} ${s.count == 1 ? 'entry' : 'entries'}', style: t.bodySmall),
                const Divider(),
                if (snap.hasError) FriendlyError(snap.error!, compact: true),
                if (!snap.hasData && !snap.hasError) const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator())),
                for (final e in snap.data ?? const <BreakdownEntry>[])
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(e.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: Text([ '${e.date.day}/${e.date.month}/${e.date.year}', if (e.reference.isNotEmpty) e.reference, if (e.note != null && e.note!.isNotEmpty) e.note! ].join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
                    trailing: Text(e.amount.format(), style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                  ),
              ]);
            },
          ),
        ),
      );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    return Card(
      key: const Key('breakdown-card'),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Category breakdown', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          Text('Tap a line to see its dated entries', style: t.bodySmall),
          const SizedBox(height: 8),
          for (final c in data.categories) ...[
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 2),
              child: Row(children: [
                _Swatch(slotColor(c.slot), size: 10),
                const SizedBox(width: 8),
                Expanded(flex: 5, child: Text(c.label, style: t.bodyLarge?.copyWith(fontWeight: FontWeight.w700))),
                const SizedBox(width: 8),
                _Amount(c.total, c.share, style: t.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
              ]),
            ),
            for (final s in c.subs)
              InkWell(
                key: Key('sub-${c.code}-${s.code}'),
                onTap: () => _entries(context, ref, c, s),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 6, 0, 6),
                  child: Row(children: [
                    const Icon(Icons.subdirectory_arrow_right, size: 14, color: Colors.black45), // the font has no └ glyph
                    const SizedBox(width: 4),
                    Expanded(flex: 5, child: Text(s.label, style: t.bodyMedium?.copyWith(color: Colors.black87))),
                    const SizedBox(width: 8),
                    _Amount(s.total, s.share, style: t.bodyMedium),
                  ]),
                ),
              ),
          ],
        ]),
      ),
    );
  }
}

// ----------------------------------------------------------------------------- 3. lines
class _TrendCard extends StatefulWidget {
  const _TrendCard({required this.data});
  final Breakdown data;
  @override
  State<_TrendCard> createState() => _TrendCardState();
}

class _TrendCardState extends State<_TrendCard> {
  String? _cat;
  int? _hover;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final cats = widget.data.categories;
    final c = cats.firstWhere((x) => x.code == _cat, orElse: () => cats.first);
    final subs = c.subs.take(chartPalette.length).toList();
    final bars = widget.data.bars;
    final idx = _hover ?? bars.indexWhere((b) => b.selected);
    return Card(
      key: const Key('trend-card'),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('Subcategory trend', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: [
              for (final x in cats)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(key: Key('trend-${x.code}'), avatar: _Swatch(slotColor(x.slot), size: 10), label: Text(x.label), selected: x.code == c.code,
                      onSelected: (_) => setState(() { _cat = x.code; _hover = null; })),
                ),
            ]),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(builder: (context, box) {
            void hit(Offset p) {
              if (bars.isEmpty) return;
              final i = ((p.dx / box.maxWidth) * (bars.length - 1)).round().clamp(0, bars.length - 1);
              setState(() => _hover = i);
            }
            return GestureDetector(
              onTapDown: (d) => hit(d.localPosition),
              onHorizontalDragUpdate: (d) => hit(d.localPosition),
              child: SizedBox(
                height: 160,
                width: box.maxWidth,
                child: CustomPaint(painter: _LinesPainter([for (final s in subs) ([for (final v in s.series) _v(v)], slotColor(s.slot))], idx, Theme.of(context).dividerColor)),
              ),
            );
          }),
          const SizedBox(height: 4),
          Row(children: [
            for (var i = 0; i < bars.length; i++)
              Expanded(child: FittedBox(fit: BoxFit.scaleDown, child: Text(bars[i].short, style: t.labelSmall?.copyWith(fontWeight: i == idx ? FontWeight.w800 : FontWeight.w400)))),
          ]),
          const SizedBox(height: 8),
          if (idx >= 0 && idx < bars.length) Text(bars[idx].label, key: const Key('trend-period'), style: t.bodySmall?.copyWith(fontWeight: FontWeight.w700)),
          for (final s in subs)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(children: [
                Container(width: 14, height: 3, color: slotColor(s.slot)),
                const SizedBox(width: 8),
                Expanded(child: Text(s.label, style: t.bodySmall)),
                Text(idx >= 0 && idx < s.series.length ? s.series[idx].format() : '—', style: t.bodySmall?.copyWith(fontWeight: FontWeight.w600)),
              ]),
            ),
        ]),
      ),
    );
  }
}

class _LinesPainter extends CustomPainter {
  _LinesPainter(this.lines, this.highlight, this.grid);
  final List<(List<double>, Color)> lines;
  final int highlight;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final n = lines.isEmpty ? 0 : lines.first.$1.length;
    if (n == 0) return;
    final maxV = lines.expand((l) => l.$1).fold<double>(0, math.max);
    final top = maxV <= 0 ? 1.0 : maxV * 1.1;
    final g = Paint()..color = grid..strokeWidth = 1;
    for (var k = 0; k <= 3; k++) {
      final y = size.height * k / 3;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), g);
    }
    double x(int i) => n == 1 ? size.width / 2 : size.width * i / (n - 1);
    double y(double v) => size.height - v / top * size.height;
    if (highlight >= 0 && highlight < n) canvas.drawLine(Offset(x(highlight), 0), Offset(x(highlight), size.height), Paint()..color = grid.withValues(alpha: 1)..strokeWidth = 1.5);
    for (final (vals, color) in lines) {
      final path = Path()..moveTo(x(0), y(vals[0]));
      for (var i = 1; i < n; i++) {
        path.lineTo(x(i), y(vals[i]));
      }
      canvas.drawPath(path, Paint()..style = PaintingStyle.stroke..strokeWidth = 2..color = color..strokeJoin = StrokeJoin.round);
      if (highlight >= 0 && highlight < n) {
        final p = Offset(x(highlight), y(vals[highlight]));
        canvas.drawCircle(p, 6, Paint()..color = Colors.white); // 2 px surface ring
        canvas.drawCircle(p, 4.5, Paint()..color = color);
      }
    }
  }

  @override
  bool shouldRepaint(_LinesPainter old) => true;
}
