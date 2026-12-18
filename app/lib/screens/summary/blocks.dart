// Renders view-spec blocks (lib/viewspec) against one period document. Layout only: every number
// shown is a field of the document (or of the 12 month documents for the trend).
import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../../store/money.dart';
import '../../ui/format.dart';
import '../../viewspec/view_spec.dart';
import '../../core/json_read.dart' show JsonRead;

/// Fixed categorical palette (Tableau-10 like): mid-luminance, readable on light and dark surfaces.
const categoryPalette = <Color>[
  Color(0xFF4E79A7),
  Color(0xFFF28E2B),
  Color(0xFF59A14F),
  Color(0xFFE15759),
  Color(0xFF76B7B2),
  Color(0xFFEDC948),
  Color(0xFFB07AA1),
  Color(0xFFFF9DA7),
  Color(0xFF9C755F),
  Color(0xFF8C8C8C),
];

class BlockData {
  BlockData({
    required this.doc,
    required this.months,
    required this.categoryLabels,
    required this.categoryOrder,
    required this.paymentLabels,
    this.onFixedItem,
    this.onBudget,
  });

  final Map<String, Object?> doc;

  /// The 12 month documents of the year (null where absent), only when the spec asked for them.
  final List<Map<String, Object?>?>? months;
  final Map<String, String> categoryLabels;
  final List<String> categoryOrder;
  final Map<String, String> paymentLabels;

  /// Opens the editor of a fixed-cost item (a row of fixed.items / foreign); null = rows are not tappable.
  final void Function(String id)? onFixedItem;

  /// Opens the budget sheet of a category row of the variable-cost table (its id and the budget shown); null =
  /// the budget is not editable here (not a month, no book).
  final void Function(String category, num? budget)? onBudget;

  String category(String id) => categoryLabels[id] ?? id;

  Color colorOf(String id) {
    var i = categoryOrder.indexOf(id);
    if (i < 0) i = id.hashCode.abs();
    return categoryPalette[i % categoryPalette.length];
  }
}

num? _num(Object? v) => v is num ? v : null;

Map<String, Map<String, Object?>> _objMap(Object? v) =>
    v is Map ? {for (final e in v.entries) if (e.value is Map) e.key as String: (e.value as Map).cast<String, Object?>()} : const {};

/// Label keys the spec may use in `title` / `label`; anything else is shown as written.
String specLabel(AppLocalizations l, String? key, String fallback) {
  switch (key) {
    case null:
      return fallback;
    case 'total':
      return l.summaryLabelTotal;
    case 'refunds':
      return l.summaryLabelRefunds;
    case 'pending':
      return l.summaryLabelPending;
    case 'rows':
      return l.summaryLabelRows;
    case 'shop':
      return l.summaryLabelShop;
    case 'amount':
      return l.summaryLabelAmount;
    case 'by_category':
      return l.summaryBlockCategory;
    case 'budget':
      return l.summaryLabelBudget;
    case 'budget_vs_actual':
      return l.summaryBlockBudget;
    case 'actual':
      return l.summaryLabelActual;
    case 'remaining':
      return l.summaryLabelRemaining;
    case 'category':
      return l.summaryLabelCategory;
    case 'item':
      return l.summaryLabelItem;
    case 'payment_method':
      return l.summaryLabelPaymentMethod;
    case 'subtotal':
      return l.summaryLabelSubtotal;
    case 'variable_budget':
      return l.summaryBlockVariable;
    case 'variable_total':
      return l.summaryLabelVariableTotal;
    case 'spending_total':
      return l.summaryBlockSpending;
    case 'fixed_costs':
      return l.summaryBlockFixed;
    case 'foreign_fixed':
      return l.summaryBlockForeign;
    case 'page_budget':
      return l.summaryPageBudget;
    case 'page_fixed':
      return l.summaryPageFixed;
    case 'page_payment':
      return l.summaryPagePayment;
    case 'page_charts':
      return l.summaryPageCharts;
    case 'by_payment_method':
      return l.summaryBlockPayment;
    case 'by_source':
      return l.summaryBlockSource;
    case 'trend':
      return l.summaryBlockTrend;
    case 'top_shops':
      return l.summaryBlockShops;
    default:
      return key;
  }
}

/// [currency]: the row's own currency, for the `money` format (JPY or none = yen).
String _fmt(Object? v, String? format, {String? currency}) {
  if (v == null) return '—';
  if (format == 'text') return v.toString();
  if (v is num) {
    if (format == 'int') return v.round().toString();
    if (format == 'money' && currency != null && currency != 'JPY') return foreignAmount(v, currency);
    return yen(v);
  }
  return v.toString();
}

/// Share of [part] in [whole] in tenths of a percent, half-up, from integer yen (display only).
int shareTenths(num part, num whole) {
  final p = part.round(), w = whole.round();
  if (w <= 0) return 0;
  return (p * 2000 + w) ~/ (2 * w);
}

String percentText(int tenths) => '${tenths ~/ 10}.${tenths % 10}%';

/// Builds the widget for [b]; null = nothing to show (no data), so the screen skips it.
Widget? buildBlock(BuildContext context, ViewBlock b, BlockData d) {
  final l = AppLocalizations.of(context)!;
  if (!b.supported) return _Card(child: _Unsupported(l.summaryUnsupported(b.type)));
  switch (b.type) {
    case 'totals':
      return _totals(context, b, d, l);
    case 'donut':
      return _donut(context, b, d, l);
    case 'budget_bars':
      return _budgetBars(context, b, d, l);
    case 'bars':
      return _bars(context, b, d, l);
    case 'month_trend':
      return _trend(context, b, d, l);
    case 'table':
      return _table(context, b, d, l);
  }
  return _Card(child: _Unsupported(l.summaryUnsupported(b.type)));
}

class _Card extends StatelessWidget {
  const _Card({this.title, required this.child});
  final String? title;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      elevation: 0,
      color: t.colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16), side: BorderSide(color: t.colorScheme.outlineVariant)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (title != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(title!, style: t.textTheme.titleMedium)),
          child,
        ]),
      ),
    );
  }
}

class _Unsupported extends StatelessWidget {
  const _Unsupported(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Row(children: [
        Icon(Icons.extension_off_outlined, color: Theme.of(context).colorScheme.onSurfaceVariant),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium)),
      ]);
}

// ---- totals ---------------------------------------------------------------------------------

Widget? _totals(BuildContext context, ViewBlock b, BlockData d, AppLocalizations l) {
  final fields = b.maps('fields');
  if (fields.isEmpty) return null;
  final t = Theme.of(context);
  final tiles = <Widget>[];
  for (var i = 0; i < fields.length; i++) {
    final f = fields[i];
    final v = resolvePath(d.doc, '${f['path']}');
    final format = f['format'] as String? ?? 'yen';
    tiles.add(LayoutBuilder(builder: (context, c) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(specLabel(l, f['label'] as String?, '${f['path']}'),
            style: t.textTheme.labelMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
        const SizedBox(height: 2),
        _Amount(_fmt(v, format), base: i == 0 ? t.textTheme.headlineSmall : t.textTheme.titleLarge, flexible: false),
      ]);
    }));
  }
  // the yen figures count JPY rows only; amounts in other currencies are listed, never converted
  final other = otherCurrenciesText(d.doc);
  return _Card(
    title: b.title == null ? null : specLabel(l, b.title, ''),
    child: LayoutBuilder(builder: (context, c) {
      final w = (c.maxWidth - 16) / 2;
      final wrap = Wrap(spacing: 16, runSpacing: 12, children: [for (final tile in tiles) SizedBox(width: w, child: tile)]);
      if (other == null) return wrap;
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        wrap,
        const SizedBox(height: 8),
        Text(l.bookNotConverted(other), key: const Key('summary-other-currencies'), style: t.textTheme.bodyMedium),
      ]);
    }),
  );
}

// ---- donut ----------------------------------------------------------------------------------

/// The most slices the donut names; beyond it the smallest categories fold into one "Other" slice. One
/// palette colour per named slice ([categoryPalette] without its last, grey entry), grey for "Other", so no two
/// slices ever share a colour (App Store shot 05 had two yellows and two blues, 2026-12-13).
const kDonutMaxSlices = 9;

/// The colour of the "Other" slice.
Color get donutOtherColor => categoryPalette.last;

/// One slice of the category donut, in legend order. [id] null = "Other" ([members]: the categories in it).
class DonutSlice {
  const DonutSlice(this.id, this.value, this.color, this.members);
  final String? id;
  final num value;
  final Color color;
  final List<String> members;
  bool get isOther => id == null;
}

/// The donut's slices from (category, amount) [entries]: largest first (ties in [categoryOrder]); with more than
/// [maxSlices] categories, the first `maxSlices - 1` by name and the rest (and the book's own `other`
/// category) as one "Other" slice, last. Each named slice keeps its usual colour (by its place in
/// [categoryOrder]) unless a larger slice already has it; then it takes the first colour still free.
List<DonutSlice> donutSlices(List<(String, num)> entries, List<String> categoryOrder, {int maxSlices = kDonutMaxSlices}) {
  int rank(String id) {
    final i = categoryOrder.indexOf(id);
    return i < 0 ? categoryOrder.length : i;
  }

  final sorted = [for (final e in entries) if (e.$2 > 0) e]..sort((a, b) {
      final c = b.$2.compareTo(a.$2);
      if (c != 0) return c;
      final r = rank(a.$1).compareTo(rank(b.$1));
      return r != 0 ? r : a.$1.compareTo(b.$1);
    });
  final named = <(String, num)>[];
  final rest = <(String, num)>[];
  if (sorted.length <= maxSlices) {
    named.addAll(sorted);
  } else {
    for (final e in sorted) {
      // the book's own "other" category joins the Other slice: one "Other" in the legend
      if (named.length < maxSlices - 1 && e.$1 != 'other') {
        named.add(e);
      } else {
        rest.add(e);
      }
    }
  }
  final colours = categoryPalette.sublist(0, categoryPalette.length - 1);
  final used = <int>{};
  final out = <DonutSlice>[];
  for (final e in named) {
    final i = categoryOrder.indexOf(e.$1);
    var c = (i < 0 ? e.$1.hashCode.abs() : i) % colours.length;
    if (used.contains(c)) c = [for (var k = 0; k < colours.length; k++) k].firstWhere((k) => !used.contains(k));
    used.add(c);
    out.add(DonutSlice(e.$1, e.$2, colours[c], [e.$1]));
  }
  if (rest.isNotEmpty) {
    out.add(DonutSlice(null, rest.fold<num>(0, (a, e) => a + e.$2), donutOtherColor, [for (final e in rest) e.$1]));
  }
  return out;
}

Widget? _donut(BuildContext context, ViewBlock b, BlockData d, AppLocalizations l) {
  final scheme = Theme.of(context).colorScheme;
  final valueKey = b.str('value') ?? 'actual';
  final cats = _objMap(resolvePath(d.doc, b.str('path') ?? ''));
  final groupsDoc = _objMap(resolvePath(d.doc, b.str('outer') ?? ''));
  final entries = [
    for (final e in cats.entries)
      if ((_num(e.value[valueKey]) ?? 0) > 0) (e.key, _num(e.value[valueKey])!)
  ];
  if (entries.isEmpty) return null;
  final amountOf = {for (final e in entries) e.$1: e.$2};

  // Inner ring and legend: largest first, the same order in both.
  final slices = donutSlices(entries, d.categoryOrder);

  // Groups (outer ring and the legend's "Groups"), largest first; a category belongs to its first group.
  final groups = [
    for (final g in groupsDoc.entries)
      if ((_num(g.value[valueKey]) ?? 0) > 0) (g.key, _num(g.value[valueKey])!, (g.value['members'] as List?)?.map((m) => '$m').toList() ?? const <String>[])
  ]..sort((a, b) => b.$2.compareTo(a.$2));
  final groupColor = <String, Color>{};
  final groupOf = <String, String>{};
  for (final (i, g) in groups.indexed) {
    groupColor[g.$1] = i.isEven ? scheme.secondary : scheme.tertiary;
    for (final m in g.$3) {
      groupOf.putIfAbsent(m, () => g.$1);
    }
  }
  // Outer ring: an arc over each inner slice (or part of "Other") whose category is in a group, so the
  // arcs line up with the slices they cover; runs of one group are drawn as one arc.
  const clear = Color(0x00000000);
  final outerRuns = <(Color, num)>[];
  for (final s in slices) {
    for (final m in s.members) {
      final c = groupColor[groupOf[m]] ?? clear;
      final v = amountOf[m] ?? 0;
      if (outerRuns.isNotEmpty && outerRuns.last.$1 == c) {
        outerRuns.last = (c, outerRuns.last.$2 + v);
      } else {
        outerRuns.add((c, v));
      }
    }
  }
  final hasOuter = groups.isNotEmpty && outerRuns.any((r) => r.$1 != clear);

  final inner = PieChart(
    PieChartData(
      startDegreeOffset: -90,
      sectionsSpace: 1,
      centerSpaceRadius: 40,
      pieTouchData: PieTouchData(enabled: false),
      sections: [for (final s in slices) PieChartSectionData(value: s.value.toDouble(), color: s.color, radius: 34, showTitle: false)],
    ),
    duration: Duration.zero,
  );
  final outer = !hasOuter
      ? null
      : PieChart(
          PieChartData(
            startDegreeOffset: -90,
            sectionsSpace: 1,
            centerSpaceRadius: 78,
            pieTouchData: PieTouchData(enabled: false),
            sections: [for (final r in outerRuns) PieChartSectionData(value: r.$2.toDouble(), color: r.$1, radius: 18, showTitle: false)],
          ),
          duration: Duration.zero,
        );

  final t = Theme.of(context);
  final whole = entries.fold<num>(0, (a, e) => a + e.$2);
  Widget legendRow(Key key, Color c, String label, num v) => ConstrainedBox(
        key: key,
        constraints: const BoxConstraints(minHeight: 32),
        child: Row(children: [
          Container(width: 12, height: 12, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 10),
          Expanded(child: Text(label, maxLines: 2, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 8),
          _amountText(context, yen(v)),
          SizedBox(
            width: 56,
            child: Text(percentText(shareTenths(v, whole)), textAlign: TextAlign.right, style: amountStyle(context, base: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSurfaceVariant))),
          ),
        ]),
      );

  return _Card(
    title: specLabel(l, b.title, l.summaryBlockCategory),
    child: Column(children: [
      Center(
        child: SizedBox(
          width: 200,
          height: 200,
          child: Stack(children: [if (outer != null) Positioned.fill(child: outer), Positioned.fill(child: inner)]),
        ),
      ),
      const SizedBox(height: 12),
      for (final s in slices)
        legendRow(ValueKey('donut-legend-${s.id ?? '*other'}'), s.color, s.isOther ? l.summaryDonutOther : d.category(s.id!), s.value),
      if (groups.isNotEmpty) ...[
        const Divider(height: 24),
        Align(alignment: Alignment.centerLeft, child: Text(l.summaryLabelGroups, style: t.textTheme.labelMedium)),
        for (final g in groups) legendRow(ValueKey('donut-group-${g.$1}'), groupColor[g.$1]!, d.category(g.$1), g.$2),
      ],
    ]),
  );
}

// ---- bars -----------------------------------------------------------------------------------

/// An amount (tabular figures, from the text's own DefaultTextStyle) that shrinks instead of overflowing.
class _Amount extends StatelessWidget {
  const _Amount(this.text, {this.base, this.flexible = true});
  final String text;
  final TextStyle? base;
  final bool flexible;

  @override
  Widget build(BuildContext context) {
    final w = FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: Text(text, style: amountStyle(context, base: base)));
    return flexible ? Flexible(child: w) : w;
  }
}

/// An amount beside an Expanded label: right-aligned at its natural width (the label gives way).
Widget _amountText(BuildContext context, String text, {TextStyle? base}) => _Amount(text, base: base, flexible: false);

class _HBar extends StatelessWidget {
  const _HBar({required this.fraction, required this.color, this.mark});
  final double fraction;
  final Color color;

  /// Position (0..1) of a tick, e.g. the budget when the bar runs past it.
  final double? mark;

  @override
  Widget build(BuildContext context) {
    final track = Theme.of(context).colorScheme.surfaceContainerHighest;
    return LayoutBuilder(builder: (context, c) {
      final w = c.maxWidth;
      return SizedBox(
        height: 12,
        child: Stack(children: [
          Container(decoration: BoxDecoration(color: track, borderRadius: BorderRadius.circular(6))),
          Container(
            width: w * fraction.clamp(0.0, 1.0),
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
          ),
          if (mark != null)
            Positioned(
              left: w * mark!.clamp(0.0, 1.0) - 1,
              top: 0,
              bottom: 0,
              child: Container(width: 2, color: Theme.of(context).colorScheme.onSurface),
            ),
        ]),
      );
    });
  }
}

Widget? _budgetBars(BuildContext context, ViewBlock b, BlockData d, AppLocalizations l) {
  final cats = _objMap(resolvePath(d.doc, b.str('path') ?? ''));
  final rows = [for (final e in cats.entries) if (_num(e.value['budget']) != null) e];
  if (rows.isEmpty) return null;
  final t = Theme.of(context);
  final err = t.colorScheme.error;
  return _Card(
    title: specLabel(l, b.title, l.summaryBlockBudget),
    child: Column(children: [
      for (final e in rows)
        Builder(builder: (context) {
          final actual = _num(e.value['actual']) ?? 0;
          final budget = _num(e.value['budget'])!;
          final over = e.value['over'] == true;
          final top = math.max(actual, budget);
          final remaining = _num(e.value['remaining']);
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(d.category(e.key), maxLines: 1, overflow: TextOverflow.ellipsis)),
                _amountText(context, '${yen(actual)} / ${yen(budget)}',
                    base: t.textTheme.bodyMedium?.copyWith(color: over ? err : null)),
              ]),
              const SizedBox(height: 4),
              _HBar(
                fraction: top <= 0 ? 0 : (actual / top).toDouble(),
                color: over ? err : d.colorOf(e.key),
                mark: over && top > 0 ? (budget / top).toDouble() : null,
              ),
              if (over && remaining != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    Icon(Icons.warning_amber_rounded, size: 16, color: err),
                    const SizedBox(width: 4),
                    _amountText(context, l.summaryOverBy(yen(-remaining)), base: t.textTheme.labelMedium?.copyWith(color: err)),
                  ]),
                ),
            ]),
          );
        }),
    ]),
  );
}

Widget? _bars(BuildContext context, ViewBlock b, BlockData d, AppLocalizations l) {
  final raw = resolvePath(d.doc, b.str('path') ?? '');
  if (raw is! Map) return null;
  final rows = [for (final e in raw.entries) if (e.value is num) ('${e.key}', e.value as num)];
  if (rows.isEmpty || rows.every((r) => r.$2 == 0)) return null;
  final maxV = rows.map((r) => r.$2.abs()).reduce(math.max);
  final mode = b.str('labels') ?? 'none';
  String label(String id) {
    switch (mode) {
      case 'category':
        return d.category(id);
      case 'payment_method':
        return d.paymentLabels[id] ?? id;
      case 'source':
        return switch (id) {
          'receipt' => l.summarySourceReceipt,
          'manual' => l.summarySourceManual,
          'import' => l.summarySourceImport,
          'fixed' => l.summarySourceFixed,
          _ => id,
        };
    }
    return id;
  }

  final scheme = Theme.of(context).colorScheme;
  return _Card(
    title: specLabel(l, b.title, ''),
    child: Column(children: [
      for (final r in rows)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(label(r.$1), maxLines: 1, overflow: TextOverflow.ellipsis)),
              _amountText(context, yen(r.$2)),
            ]),
            const SizedBox(height: 4),
            _HBar(fraction: maxV == 0 ? 0 : (r.$2.abs() / maxV).toDouble(), color: scheme.primary),
          ]),
        ),
    ]),
  );
}

// ---- month trend ----------------------------------------------------------------------------

Widget? _trend(BuildContext context, ViewBlock b, BlockData d, AppLocalizations l) {
  final months = d.months;
  if (months == null) return null;
  final path = b.str('path') ?? 'total';
  final values = [for (final m in months) _num(resolvePath(m, path))?.toDouble() ?? 0.0];
  if (values.every((v) => v == 0)) return null;
  final t = Theme.of(context);
  return _Card(
    title: specLabel(l, b.title, l.summaryBlockTrend),
    child: SizedBox(
      height: 190,
      child: BarChart(
        BarChartData(
          barTouchData: BarTouchData(enabled: false),
          gridData: const FlGridData(show: false),
          borderData: FlBorderData(show: false),
          alignment: BarChartAlignment.spaceAround,
          titlesData: FlTitlesData(
            leftTitles: const AxisTitles(),
            rightTitles: const AxisTitles(),
            topTitles: const AxisTitles(),
            bottomTitles: AxisTitles(
              sideTitles: SideTitles(
                showTitles: true,
                reservedSize: 24,
                getTitlesWidget: (v, meta) => SideTitleWidget(
                  meta: meta,
                  child: Text(l.summaryMonthN(v.toInt() + 1), style: t.textTheme.labelSmall),
                ),
              ),
            ),
          ),
          barGroups: [
            for (var i = 0; i < values.length; i++)
              BarChartGroupData(x: i, barRods: [
                BarChartRodData(
                  toY: values[i],
                  width: 14,
                  color: t.colorScheme.primary,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                )
              ]),
          ],
        ),
        duration: Duration.zero,
      ),
    ),
  );
}

// ---- table ----------------------------------------------------------------------------------

/// One table row: its cells' source (a map entry or a list row) and whether it is a total row.
typedef _Row = ({Map<String, Object?> data, String? key, String? total, String? currency});

Widget? _table(BuildContext context, ViewBlock b, BlockData d, AppLocalizations l) {
  final path = b.str('path') ?? '';
  final raw = resolvePath(d.doc, path);
  final cols = b.maps('columns');
  if (cols.isEmpty) return null;
  final group = b.props['group'] is Map ? (b.props['group'] as Map).cast<String, Object?>() : null;
  final info = periodPaths[path];
  final tappable = d.onFixedItem != null && (path == 'fixed.items' || path == 'foreign');
  final budgets = d.onBudget != null && path == 'variable_by_category';
  if (group != null && info?.groupRows != null) {
    if (raw is! List) return null;
    final tables = <Widget>[];
    for (final g in raw) {
      if (g is! Map) continue;
      final gm = g.cast<String, Object?>();
      final rows = _listRows(gm[info!.groupRows], b, cols, currency: gm.str('currency'));
      if (rows.isEmpty) continue;
      final total = _totalRow(group['total'], gm, l, currency: gm.str('currency'));
      final title = group['title'] is String ? gm[group['title']]?.toString() : null;
      tables.add(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (tables.isNotEmpty) const SizedBox(height: 16),
        if (title != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(title, style: Theme.of(context).textTheme.titleSmall),
          ),
        _grid(context, b, d, l, cols, [...rows, ?total], tappable),
      ]));
    }
    if (tables.isEmpty) return null;
    return _Card(
      title: specLabel(l, b.title, l.summaryBlockForeign),
      child: Column(key: ValueKey('table-${b.id ?? path}'), crossAxisAlignment: CrossAxisAlignment.stretch, children: tables),
    );
  }
  final List<_Row> rows;
  if (raw is Map) {
    rows = [
      for (final e in raw.entries)
        (data: e.value is Map ? (e.value as Map).cast<String, Object?>() : {'value': e.value}, key: '${e.key}', total: null, currency: null)
    ].where((r) => _hasNumbers(r.data, cols)).toList();
  } else {
    rows = _listRows(raw, b, cols);
  }
  if (rows.isEmpty) return null;
  final total = _totalRow(b.props['total'], d.doc, l);
  return _Card(
    title: specLabel(l, b.title, l.summaryBlockShops),
    child: KeyedSubtree(key: ValueKey('table-${b.id ?? path}'), child: _grid(context, b, d, l, cols, [...rows, ?total], tappable, budgets: budgets)),
  );
}

bool _isText(Map<String, Object?> c) => c['format'] == 'text';

/// A row with only nulls and zeros in its number columns has nothing to show.
bool _hasNumbers(Map<String, Object?> data, List<Map<String, Object?>> cols) {
  final numeric = [for (final c in cols) if (!_isText(c)) c];
  if (numeric.isEmpty) return true;
  return numeric.any((c) {
    final v = data['${c['path']}'];
    return v is num && v != 0;
  });
}

List<_Row> _listRows(Object? raw, ViewBlock b, List<Map<String, Object?>> cols, {String? currency}) {
  if (raw is! List) return const [];
  final where = b.props['where'] is Map ? (b.props['where'] as Map).cast<String, Object?>() : const <String, Object?>{};
  return [
    for (final r in raw)
      if (r is Map && where.entries.every((w) => r[w.key] == w.value))
        (data: r.cast<String, Object?>(), key: null, total: null, currency: r.str('currency') ?? currency)
  ];
}

/// The total row of a table: `{label, cells: {column path: path}}` read from [source] (the document, or
/// the group). null when the block has none.
_Row? _totalRow(Object? spec, Map<String, Object?> source, AppLocalizations l, {String? currency}) {
  if (spec is! Map || spec['cells'] is! Map) return null;
  return (
    data: {for (final e in (spec['cells'] as Map).entries) '${e.key}': resolvePath(source, '${e.value}')},
    key: null,
    total: specLabel(l, spec['label'] as String?, l.summaryLabelTotal),
    currency: currency,
  );
}

Widget _grid(BuildContext context, ViewBlock b, BlockData d, AppLocalizations l, List<Map<String, Object?>> cols,
    List<_Row> rows, bool tappable, {bool budgets = false}) {
  final t = Theme.of(context);
  final err = t.colorScheme.error;
  final labels = b.str('labels') ?? 'none';
  String keyLabel(String k) => switch (labels) {
        'category' => d.category(k),
        'payment_method' => d.paymentLabels[k] ?? k,
        _ => k,
      };
  final widths = <int, TableColumnWidth>{
    for (var i = 0; i < cols.length; i++) i: _isText(cols[i]) ? const FlexColumnWidth(1.35) : const FlexColumnWidth(1),
  };
  Widget cell(Widget w, Map<String, Object?> c, {VoidCallback? onTap}) {
    Widget inner = Padding(
      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      child: Align(alignment: _isText(c) ? Alignment.centerLeft : Alignment.centerRight, child: w),
    );
    // a budget row is a tap target of at least 48 pt
    if (budgets && onTap != null) inner = ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: inner);
    return onTap == null ? inner : TableRowInkWell(onTap: onTap, child: inner);
  }

  final header = TableRow(children: [
    for (final c in cols)
      cell(
          Text(specLabel(l, c['label'] as String?, '${c['path']}'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: _isText(c) ? TextAlign.left : TextAlign.right,
              style: t.textTheme.labelMedium?.copyWith(color: t.colorScheme.onSurfaceVariant)),
          c)
  ]);
  final labelCol = cols.indexWhere(_isText);
  final body = <TableRow>[];
  for (final r in rows) {
    final isTotal = r.total != null;
    final bold = isTotal ? t.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700) : t.textTheme.bodyMedium;
    final id = r.data['id'];
    final key = r.key;
    final onTap = budgets
        ? (!isTotal && key != null ? () => d.onBudget!(key, _num(r.data['budget'])) : null)
        : (tappable && !isTotal && id is String ? () => d.onFixedItem!(id) : null);
    body.add(TableRow(
      decoration: isTotal ? BoxDecoration(border: Border(top: BorderSide(color: t.colorScheme.outline, width: 1))) : null,
      children: [
        for (final (i, c) in cols.indexed)
          Builder(builder: (context) {
            final p = '${c['path']}';
            if (_isText(c)) {
              final text = isTotal
                  ? (i == labelCol ? r.total! : '')
                  : (p == 'key' ? keyLabel(r.key ?? '') : _fmt(r.data[p], 'text'));
              final label = Text(text, maxLines: 2, overflow: TextOverflow.ellipsis, style: bold);
              if (budgets && onTap != null && i == labelCol) {
                // a budget row opens its budget: a quiet chevron says the row is tappable
                return cell(
                    Row(mainAxisSize: MainAxisSize.min, children: [
                      Flexible(child: label),
                      Icon(Icons.chevron_right, key: ValueKey('budget-row-cue-${r.key}'), size: 14, color: t.colorScheme.onSurfaceVariant),
                    ]),
                    c,
                    onTap: onTap);
              }
              return cell(label, c, onTap: onTap);
            }
            if (budgets && !isTotal && p == 'budget' && r.data[p] == null) {
              // an empty budget cell says what a tap does
              return cell(
                  Text(l.budgetSet,
                      key: ValueKey('budget-set-${r.key}'),
                      maxLines: 2,
                      textAlign: TextAlign.right,
                      style: bold?.copyWith(color: t.colorScheme.primary)),
                  c,
                  onTap: onTap);
            }
            final alert = c['alert'] is String && r.data[c['alert']] == true;
            final style = alert ? bold?.copyWith(color: err, fontWeight: FontWeight.w700) : bold;
            return cell(
              KeyedSubtree(
                key: alert ? const ValueKey('over') : null,
                child: _Amount(_fmt(r.data[p], c['format'] as String?, currency: r.currency), base: style, flexible: false),
              ),
              c,
              onTap: onTap,
            );
          }),
      ],
    ));
  }
  return Table(
    columnWidths: widths,
    defaultVerticalAlignment: TableCellVerticalAlignment.middle,
    border: TableBorder(horizontalInside: BorderSide(color: t.colorScheme.outlineVariant, width: 0.5)),
    children: [header, ...body],
  );
}
