// Number and date formatting shared by all screens. Amounts: integer yen, "¥" + thousands separators,
// minus sign for refunds; show them right-aligned with tabular figures (use [amountStyle]).
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';

String yen(num? v) {
  if (v == null) return '—';
  final neg = v < 0;
  final s = v.abs().round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return '${neg ? '−' : ''}¥$b';
}

/// Tabular (fixed-width) digits so columns of amounts line up.
TextStyle amountStyle(BuildContext context, {TextStyle? base}) =>
    (base ?? DefaultTextStyle.of(context).style).copyWith(fontFeatures: const [FontFeature.tabularFigures()]);

/// An ISO date (YYYY-MM-DD) as the user's locale shows it: ja → 2026年5月28日, en → May 28, 2026.
String localDate(BuildContext context, String? iso) {
  if (iso == null || iso.length < 10) return iso ?? '—';
  final d = DateTime.tryParse(iso.substring(0, 10));
  if (d == null) return iso;
  return DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag()).format(d);
}

/// What a rule's apply-to-past left as it was, one plain sentence per origin (core pass15b `skipped` per origin:
/// user, import, migrated; receipts split across categories as `split_purchases` (core pass15e, [ruleStaysOf]);
/// anything else is
/// "other"). [byOrigin] empty and [total] > 0 (an older answer): the
/// user sentence for the total.
List<String> ruleLeftTexts(AppLocalizations l, Map<String, int> byOrigin, {int total = 0}) {
  if (byOrigin.isEmpty) return total > 0 ? [l.ruleLeftAsFiled(total)] : const [];
  final other = byOrigin.entries.where((e) => !const {'user', 'import', 'migrated', 'split_purchases'}.contains(e.key)).fold(0, (a, e) => a + e.value);
  return [
    if ((byOrigin['user'] ?? 0) > 0) l.ruleLeftAsFiled(byOrigin['user']!),
    if ((byOrigin['import'] ?? 0) > 0) l.ruleLeftImported(byOrigin['import']!),
    if ((byOrigin['migrated'] ?? 0) > 0) l.ruleLeftMigrated(byOrigin['migrated']!),
    if ((byOrigin['split_purchases'] ?? 0) > 0) l.ruleLeftSplit(byOrigin['split_purchases']!),
    if (other > 0) l.ruleLeftOther(other),
  ];
}

/// What a rule preview will leave as it is, one plain sentence per kind (read by [ruleStaysOf]): entries (book rows,
/// as would_skip counts them) the user filed, imported ones, ones from before the book update, receipts split across
/// categories (`split_purchases`, the
/// purchases, never the rows of `would_skip.split_receipts`). Keys the app does not know are not listed (they are not in would_change either).
List<String> ruleStaysTexts(AppLocalizations l, Map<String, int> wouldSkip) => [
      if ((wouldSkip['user'] ?? 0) > 0) l.ruleStaysUser(wouldSkip['user']!),
      if ((wouldSkip['import'] ?? 0) > 0) l.ruleStaysImported(wouldSkip['import']!),
      if ((wouldSkip['migrated'] ?? 0) > 0) l.ruleStaysMigrated(wouldSkip['migrated']!),
      if ((wouldSkip['split_purchases'] ?? 0) > 0) l.ruleStaysSplit(wouldSkip['split_purchases']!),
    ];

/// The per-origin map of a tool / rule result (`past_purchases_left_by_origin`), read tolerantly.
Map<String, int> leftByOriginOf(Object? v) =>
    {if (v is Map) for (final e in v.entries) if (e.value is num && (e.value as num) > 0) '${e.key}': (e.value as num).toInt()};
