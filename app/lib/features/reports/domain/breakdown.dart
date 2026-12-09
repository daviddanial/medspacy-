import 'package:flutter/material.dart';

import '../../../core/money/money.dart';
import 'period_report.dart';

/// Fix 08 — category → subcategory breakdown under the Reports screen.
/// EXPENSE: Crew & labour › Labor, Packers… · Fuel › … · Salaries › Salary · Driver …
/// INCOME:  Local move › Advance, Full payment … (service type › payment type)
class BreakdownSub {
  const BreakdownSub({required this.code, required this.label, required this.slot, required this.total, required this.share, required this.count, required this.series});
  final String code, label;
  final int slot;
  final Money total;
  final double share;
  final int count;
  final List<Money> series; // one value per bar
}

class BreakdownCategory {
  const BreakdownCategory({required this.code, required this.label, required this.slot, required this.total, required this.share, required this.count, required this.series, required this.subs});
  final String code, label;
  final int slot; // fixed per category — colour follows the category, never its rank
  final Money total;
  final double share;
  final int count;
  final List<Money> series;
  final List<BreakdownSub> subs;
}

class Breakdown {
  const Breakdown({required this.total, required this.bars, required this.categories});
  final Money total;
  final List<({String key, String short, String label, bool selected})> bars;
  final List<BreakdownCategory> categories;

  factory Breakdown.fromJson(Map<String, dynamic> j, {String locale = 'en'}) {
    String loc(Object? v) => v is Map ? (v[locale] ?? v['en']) as String : '$v';
    List<Money> ser(Object? s) => [for (final x in (s as List)) Money.parse(x as String)];
    return Breakdown(
      total: Money.parse(j['total'] as String),
      bars: [for (final b in (j['bars'] as List).cast<Map<String, dynamic>>()) (key: b['key'] as String, short: loc(b['short']), label: loc(b['label']), selected: b['selected'] as bool)],
      categories: [
        for (final c in (j['categories'] as List).cast<Map<String, dynamic>>())
          BreakdownCategory(
            code: c['code'] as String, label: c['label'] as String, slot: c['slot'] as int, total: Money.parse(c['total'] as String),
            share: (c['share'] as num).toDouble(), count: c['count'] as int, series: ser(c['series']),
            subs: [
              for (final s in (c['subcategories'] as List).cast<Map<String, dynamic>>())
                BreakdownSub(code: s['code'] as String, label: s['label'] as String, slot: s['slot'] as int, total: Money.parse(s['total'] as String),
                    share: (s['share'] as num).toDouble(), count: s['count'] as int, series: ser(s['series'])),
            ],
          ),
      ],
    );
  }
}

class BreakdownEntry {
  const BreakdownEntry({required this.date, required this.title, required this.reference, required this.amount, this.note});
  final DateTime date;
  final String title, reference;
  final Money amount;
  final String? note;
}

/// Validated categorical palette (8 slots, fixed order; CVD-separated; checked against white cards).
/// Slot 1 is the brand-family blue, slot 2 the Bet accent orange. A 9th category never gets a new
/// hue — the server folds extras into "Donations & other".
const chartPalette = <Color>[
  Color(0xFF2A78D6), Color(0xFFEB5529), Color(0xFF1BAF7A), Color(0xFFEDA100),
  Color(0xFFE87BA4), Color(0xFF008300), Color(0xFF6250D6), Color(0xFFE34948),
];
Color slotColor(int slot) => chartPalette[slot % chartPalette.length];

abstract interface class BreakdownRepository {
  Future<Breakdown> load(ReportQuery q, {String locale = 'en'});
  Future<List<BreakdownEntry>> entries(ReportQuery q, {required String category, required String subcategory});
}
