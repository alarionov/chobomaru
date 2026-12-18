// Display names of the DEFAULT categories and payment methods, and the rule sentence, in the app's
// language. The single source for every screen that shows a category or payment name.
//
// The book keeps the canonical id and name (the core's default set is Japanese: 食費, 現金, ...); nothing in
// the book or in an export changes. On screen, in a language other than ja:
//   - a DEFAULT entry (its id is one of the default ids AND its stored name still equals the default
//     Japanese name) shows the app's translation (l10n `nameCategory` / `namePayment`);
//   - anything else (a category the user made, or a default the user renamed) shows the stored name exactly
//     as typed.
// In ja the stored name is shown as today.
//
// Rule sentences ([ruleSentence]) are built here from the rule's fields (conditions, target category,
// scope), in both languages; the core's Japanese `explanation` is never shown.
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/app_localizations.dart';
import '../store/book_store.dart' show defaultCategories, defaultPaymentMethods;
import 'format.dart' show yen;

/// The fixed-cost group of the core's default set (`default_category_set` / `add_fixed_categories`).
const defaultFixedCategories = <(String, String)>[
  ('fixed_costs', '固定費'),
  ('housing', '住居費'),
  ('utilities', '光熱費'),
  ('communication', '通信費'),
  ('insurance', '保険'),
  ('taxes_pension', '税金・年金'),
];

/// id -> canonical (default) name of every default category, variable and fixed.
final Map<String, String> canonicalCategoryNames = {
  for (final (id, name) in defaultCategories) id: name,
  for (final (id, name) in defaultFixedCategories) id: name,
};

/// id -> canonical (default) name of every default payment method.
final Map<String, String> canonicalPaymentNames = {for (final (id, _, name) in defaultPaymentMethods) id: name};

bool _translate(AppLocalizations? l) => l != null && !l.localeName.startsWith('ja');

/// True when [id]/[stored] is still a default category as the core set it up (not made or renamed by the user).
bool isDefaultCategory(String id, String stored) => canonicalCategoryNames[id] == stored;

/// True when [id]/[stored] is still a default payment method as set up.
bool isDefaultPayment(String id, String stored) => canonicalPaymentNames[id] == stored;

/// The name to show for category [id] whose stored name is [stored].
String categoryName(AppLocalizations? l, String id, String stored) =>
    _translate(l) && isDefaultCategory(id, stored) ? l!.nameCategory(id) : stored;

/// The name to show for payment method [id] whose stored name is [stored].
String paymentName(AppLocalizations? l, String id, String stored) =>
    _translate(l) && isDefaultPayment(id, stored) ? l!.namePayment(id) : stored;

/// [categoryName] in [context]'s language.
String displayCategory(BuildContext context, String id, String stored) => categoryName(AppLocalizations.of(context), id, stored);

/// [paymentName] in [context]'s language.
String displayPayment(BuildContext context, String id, String stored) => paymentName(AppLocalizations.of(context), id, stored);

/// (id, name) pairs with display names (ids unchanged).
List<(String, String)> displayCategories(AppLocalizations? l, Iterable<(String, String)> cats) =>
    [for (final (id, name) in cats) (id, categoryName(l, id, name))];

/// id -> display name, for a map of id -> stored name.
Map<String, String> displayCategoryMap(AppLocalizations? l, Map<String, String> m) =>
    {for (final e in m.entries) e.key: categoryName(l, e.key, e.value)};

/// id -> display name, for a map of id -> stored payment name.
Map<String, String> displayPaymentMap(AppLocalizations? l, Map<String, String> m) =>
    {for (final e in m.entries) e.key: paymentName(l, e.key, e.value)};

/// A rule as one sentence, from its fields: [conditions] is the rule record's `conditions`
/// (`item_word`, `item_type`, `shop`, `shop_type`, `tax_rate`, `amount: {min, max}`), [category] the target
/// category's display name, [from] the scope's start date (YYYY-MM-DD; null = from now on), [withPast]
/// when past purchases are re-filed too. Words the user or the receipt gave (item word, shop) are shown as
/// written.
String ruleSentence(AppLocalizations l, Map<String, Object?> conditions, String category, {String? from, bool withPast = false}) {
  final parts = <String>[];
  final word = conditions['item_word'], itemType = conditions['item_type'], shop = conditions['shop'], shopType = conditions['shop_type'];
  if (word is String && word.isNotEmpty) parts.add(l.ruleCondItemWord(word));
  if (itemType is String && itemType.isNotEmpty) parts.add(l.ruleCondItemType(l.nameItemType(itemType)));
  if (shop is String && shop.isNotEmpty) parts.add(l.ruleCondShop(shop));
  if (shopType is String && shopType.isNotEmpty) parts.add(l.ruleCondShopType(l.nameShopType(shopType)));
  final tax = conditions['tax_rate'];
  if (tax is num) parts.add(l.ruleCondTaxRate('${tax.toInt()}'));
  final amount = conditions['amount'];
  final min = amount is Map ? amount['min'] as num? : conditions['amount_min'] as num?;
  final max = amount is Map ? amount['max'] as num? : conditions['amount_max'] as num?;
  if (min != null && max != null) {
    parts.add(l.ruleCondAmountRange(yen(min), yen(max)));
  } else if (min != null) {
    parts.add(l.ruleCondAmountMin(yen(min)));
  } else if (max != null) {
    parts.add(l.ruleCondAmountMax(yen(max)));
  }
  final d = from == null ? null : DateTime.tryParse(from);
  var scope = d == null ? l.ruleScopeFromNow : l.ruleScopeFrom(DateFormat.yMMMd(l.localeName).format(d));
  if (withPast) scope = l.ruleScopeWithPast(scope);
  return l.ruleSentence(parts.join(l.ruleCondJoin), category, scope);
}

/// [ruleSentence] for a core rule record (`{conditions, action: {category}, scope: {from}?}`); [categoryLabel]
/// gives the display name of a category id.
String ruleRecordSentence(AppLocalizations l, Map<String, Object?> rule, String Function(String id) categoryLabel, {bool withPast = false}) {
  final c = rule['conditions'];
  final action = rule['action'];
  final cat = action is Map ? '${action['category'] ?? ''}' : '${rule['category'] ?? ''}';
  final scope = rule['scope'];
  return ruleSentence(l, c is Map ? c.cast<String, Object?>() : const {}, categoryLabel(cat),
      from: scope is Map ? scope['from'] as String? : null, withPast: withPast);
}
