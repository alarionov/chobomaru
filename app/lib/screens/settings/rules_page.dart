// Settings > Categories > Rules: the "always file X as Y" rules the user made (the review screen's
// "Always file アップルパイ as 嗜好品?" dialog, chat rules, imported rules), each in plain words
// ("アップルパイ → 嗜好品") with its kind (item or shop). Deleting one is an explicit action behind a visible
// button and a confirm. The sentence is built by the app from the rule's fields in the app's language
// (display_names.dart ruleSentence; the core's Japanese explanation is never shown); it is the core's rule `remove` event (core docs/store-and-periods.md "Categories,
// rules and the classifier": the rule turns inactive, rows already filed keep their category; one undo
// step). The list is the core's `rules` op (user rules with `active`/`removed`); only active ones show.
import 'package:material_ui/material_ui.dart';

import '../../chat/chat_book.dart';
import '../../chat/chat_controller.dart' show applyRuleProposal;
import '../../l10n/app_localizations.dart';
import '../../ui/brand_progress.dart';
import '../../ui/display_names.dart';

/// Item-level conditions (category-rules contract §4); a rule with none of them is a shop rule.
const _itemKinds = ['item_word', 'item_type', 'tax_rate'];

/// One active user rule, read from the core's rule record.
class UserRule {
  UserRule._(this.id, this.isItem, this.subject, this.category, this.conditions, [this.from]);

  /// null when the record is not a usable active rule (no id, removed, or no condition).
  static UserRule? fromRecord(Object? r) {
    if (r is! Map) return null;
    final id = r['rule_id'];
    if (id is! String || id.isEmpty) return null;
    final active = r['active'];
    if (active != null && active != true) return null;
    final c = r['conditions'];
    if (c is! Map || c.isEmpty) return null;
    final conditions = c.cast<String, Object?>();
    final isItem = _itemKinds.any(conditions.containsKey);
    final subject = isItem
        ? conditions['item_word'] ?? conditions['item_type'] ?? '${conditions['tax_rate']}%'
        : conditions['shop'] ?? conditions['shop_type'];
    final action = r['action'];
    final cat = action is Map ? action['category'] : null;
    final scope = r['scope'];
    final from = scope is Map ? scope['from'] : null;
    return UserRule._(id, isItem, subject == null ? '' : '$subject', cat is String ? cat : '', conditions, from is String ? from : null);
  }

  final String id;
  final bool isItem;

  /// The word, type or shop the rule names first.
  final String subject;

  /// The target category id.
  final String category;
  final Map<String, Object?> conditions;

  /// The rule's scope start (YYYY-MM-DD), or null (from when it was made).
  final String? from;

  /// The shop an item rule is limited to, if any.
  String? get onlyAt => isItem ? (conditions['shop'] ?? conditions['shop_type']) as String? : null;
}

class RulesPage extends StatefulWidget {
  const RulesPage({super.key, required this.book, this.clock = DateTime.now});
  final ChatBook book;
  final DateTime Function() clock;
  @override
  State<RulesPage> createState() => _RulesPageState();
}

class _RulesPageState extends State<RulesPage> {
  List<UserRule>? rules;
  Map<String, String> labels = const {};
  bool failed = false;
  bool working = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await widget.book.op({'op': 'rules'});
      final cats = await widget.book.categories();
      final list = [for (final x in (r['rules'] as List?) ?? const []) ?UserRule.fromRecord(x)];
      if (!mounted) return;
      setState(() {
        rules = list;
        labels = {for (final (id, label) in cats) id: label};
        failed = false;
      });
    } catch (e) {
      debugPrint('POC rules: $e');
      if (mounted) setState(() => failed = true);
    }
  }

  /// The rule as one sentence in the app's language, with the category's display name.
  String _line(UserRule r) {
    final l = AppLocalizations.of(context)!;
    return ruleSentence(l, r.conditions, categoryName(l, r.category, labels[r.category] ?? r.category), from: r.from);
  }

  String _kind(AppLocalizations l, UserRule r) {
    final at = r.onlyAt;
    final kind = r.isItem ? l.rulesKindItem : l.rulesKindShop;
    return at == null ? kind : '$kind · ${l.rulesOnlyAt(at)}';
  }

  Future<void> _delete(UserRule r) async {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        key: const ValueKey('rule_delete_dialog'),
        title: Text(l.rulesDeleteTitle),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_line(r), key: const ValueKey('rule_delete_line'), style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(l.rulesDeleteBody),
          ]),
        ),
        actions: [
          TextButton(key: const ValueKey('rule_delete_cancel'), onPressed: () => Navigator.of(c).pop(false), child: Text(l.shellCancel)),
          FilledButton(
            key: const ValueKey('rule_delete_confirm'),
            style: FilledButton.styleFrom(backgroundColor: theme.colorScheme.error, foregroundColor: theme.colorScheme.onError),
            onPressed: () => Navigator.of(c).pop(true),
            child: Text(l.rulesDeleteConfirm),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => working = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      await applyRuleProposal(widget.book, {'op': 'remove', 'rule_ids': [r.id]}, widget.clock());
      messenger.showSnackBar(SnackBar(content: Text(l.rulesDeleted)));
    } catch (e) {
      debugPrint('POC rule remove: $e');
      messenger.showSnackBar(SnackBar(content: Text(l.rulesDeleteFailed)));
    } finally {
      if (mounted) setState(() => working = false);
      await _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final list = rules;
    Widget body;
    if (failed) {
      body = Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(l.rulesLoadFailed, key: const ValueKey('rules_failed'))));
    } else if (list == null) {
      body = const Center(child: BrandProgress.short(size: 32));
    } else if (list.isEmpty) {
      body = ListView(padding: const EdgeInsets.all(24), children: [
        Icon(Icons.rule, size: 48, color: theme.colorScheme.outline),
        const SizedBox(height: 12),
        Text(l.rulesEmpty, key: const ValueKey('rules_empty'), textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
        const SizedBox(height: 8),
        Text(l.rulesEmptyHint, textAlign: TextAlign.center),
      ]);
    } else {
      body = ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 8), child: Text(l.rulesIntro, style: theme.textTheme.bodyMedium)),
        if (working) const LinearProgressIndicator(),
        for (final r in list)
          ListTile(
            key: ValueKey('rule_${r.id}'),
            leading: Icon(r.isItem ? Icons.shopping_basket_outlined : Icons.storefront_outlined),
            title: Text(_line(r)),
            subtitle: Text(_kind(l, r)),
            trailing: IconButton(
              key: ValueKey('rule_delete_${r.id}'),
              icon: Icon(Icons.delete_outline, color: theme.colorScheme.error),
              tooltip: l.rulesDelete,
              onPressed: working ? null : () => _delete(r),
            ),
          ),
      ]);
    }
    return Scaffold(appBar: AppBar(title: Text(l.rulesTitle)), body: body);
  }
}
