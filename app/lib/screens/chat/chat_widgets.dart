// Pieces of the chat screen: bubbles, tool cards (readable label/value rows), the thinking bar and the
// developer strip.
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../../chat/chat_controller.dart';
import '../../chat/chat_tools.dart';
import '../../l10n/app_localizations.dart';
import '../../store/book_store.dart' show ruleStaysOf;
import '../../ui/display_names.dart';
import '../../ui/format.dart';
import '../../app/plain_error.dart';
import '../../ui/brand_progress.dart';

class ChatBubble extends StatelessWidget {
  const ChatBubble({super.key, required this.text, required this.mine, this.icon, this.trailing});
  final String text;
  final bool mine;
  final IconData? icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final bg = mine ? cs.primaryContainer : cs.surfaceContainerHigh;
    final fg = mine ? cs.onPrimaryContainer : cs.onSurface;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.82),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(mine ? 18 : 4),
              bottomRight: Radius.circular(mine ? 4 : 18),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (icon != null) ...[Icon(icon, size: 20, color: cs.primary), const SizedBox(width: 8)],
              Flexible(child: Text(text, style: TextStyle(color: fg, fontSize: 16, height: 1.4))),
              ?trailing,
            ],
          ),
        ),
      ),
    );
  }
}

/// The app's question after an invalid tool call, naming what is missing or wrong.
String chatDetailText(AppLocalizations l, List<ChatProblem> problems) => l.chatNeedDetail(problems
    .map((p) => switch (p) {
          ChatProblem.amount => l.chatProblemAmount,
          ChatProblem.category => l.chatProblemCategory,
          ChatProblem.date => l.chatProblemDate,
          ChatProblem.period => l.chatProblemPeriod,
          ChatProblem.month => l.chatProblemMonth,
          ChatProblem.year => l.chatProblemYear,
          ChatProblem.condition => l.chatProblemCondition,
          ChatProblem.ruleOp => l.chatProblemRuleOp,
          ChatProblem.payment => l.chatProblemPayment,
          ChatProblem.question => l.chatProblemOther,
        })
    .join(l.chatListSeparator));

/// The app's own status of a data-changing call, under the reply: what the model says is never the
/// only claim that something was saved.
class ChatStatusLine extends StatelessWidget {
  const ChatStatusLine({super.key, required this.tool});
  final ToolEntry tool;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final cs = Theme.of(context).colorScheme;
    final (text, icon, color) = switch (tool.state) {
      ToolState.done => (l.chatStatusSaved, Icons.check_circle, cs.primary),
      ToolState.declined => (l.chatStatusCancelled, Icons.block, cs.onSurfaceVariant),
      ToolState.failed => (l.chatStatusNotSaved, Icons.error_outline, cs.error),
      _ => (l.chatStatusPending, Icons.pending_outlined, cs.tertiary),
    };
    return Padding(
      key: const ValueKey('chat_status'),
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 6),
      child: Row(children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 6),
        Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color))),
      ]),
    );
  }
}

/// The "thinking" line under the last message: elapsed seconds and a Stop button.
class ThinkingBar extends StatelessWidget {
  const ThinkingBar({super.key, required this.seconds, required this.onStop});
  final int seconds;
  final VoidCallback onStop;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      child: Row(
        children: [
          const BrandProgress.short(size: 18),
          const SizedBox(width: 12),
          Expanded(
            child: Text(l.chatThinking(seconds),
                key: const ValueKey('chat_thinking'),
                style: amountStyle(context, base: Theme.of(context).textTheme.bodyMedium)),
          ),
          OutlinedButton.icon(
            key: const ValueKey('chat_stop'),
            onPressed: onStop,
            icon: const Icon(Icons.stop_rounded),
            label: Text(l.chatStop),
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
          ),
        ],
      ),
    );
  }
}

class _Row {
  const _Row(this.label, this.value, {this.amount = false});
  final String label;
  final String value;
  final bool amount;
}

/// A tool call as a card: what the model wants to do in plain words, its arguments as rows, and for
/// calls that change data the Confirm / Cancel buttons.
class ToolCard extends StatelessWidget {
  const ToolCard({super.key, required this.entry, required this.controller, required this.developer});
  final ToolEntry entry;
  final ChatController controller;
  final bool developer;

  String _pay(AppLocalizations l, Object? id) => switch (id) {
        'cash' || null => l.chatPayCash,
        'card' => l.chatPayCard,
        'qr' => l.chatPayQr,
        'emoney' => l.chatPayEmoney,
        _ => '$id',
      };

  /// A category's display name (display_names.dart).
  String _cat(BuildContext context, String? id) => displayCategory(context, id ?? '', controller.categoryLabel(id));

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final a = entry.call.args;
    final data = entry.data;
    late final String title;
    late final IconData icon;
    final rows = <_Row>[];
    Widget? extra;
    switch (entry.call.name) {
      case 'get_period_summary':
        title = l.chatToolPeriod;
        icon = Icons.query_stats;
        final spec = (data?['spec'] as Map?)?.cast<String, Object?>();
        if (spec != null) {
          final to = spec['as_of'] != null && '${spec['as_of']}'.compareTo('${spec['end']}') < 0 ? spec['as_of'] : spec['end'];
          rows.add(_Row(l.chatFieldPeriod, l.chatPeriodRange(localDate(context, '${spec['start']}'), localDate(context, '$to'))));
          final doc = (data?['doc'] as Map?) ?? const {};
          final cat = a['category'] as String?;
          if (cat != null) {
            // the model asked about one category: its total, as the tool result gives it
            final c = (doc['by_category'] as Map?)?[cat];
            rows
              ..add(_Row(l.chatFieldCategory, _cat(context, cat)))
              ..add(_Row(l.chatFieldTotal, yen(((c is Map ? c['actual'] : null) as num?) ?? 0), amount: true));
          } else {
            rows.add(_Row(l.chatFieldTotal, yen(doc['total'] as num?), amount: true));
          }
        }
      case appStatusTool:
        title = l.chatToolAppStatus;
        icon = Icons.document_scanner_outlined;
        final scan = data?['scanning'];
        if (scan is Map) {
          rows
            ..add(_Row(l.chatFieldProcessing, '${scan['processing'] ?? 0}'))
            ..add(_Row(l.chatFieldWaitingReview, '${scan['waiting_review'] ?? 0}'))
            ..add(_Row(l.chatFieldSavedToday, '${scan['saved_today'] ?? 0}'));
        }
      case 'add_manual_entry':
        title = l.chatToolManual;
        icon = Icons.edit_note;
        rows
          ..add(_Row(l.chatFieldDate, localDate(context, a['date'] as String?)))
          ..add(_Row(l.chatFieldAmount, yen(a['amount'] as num?), amount: true))
          ..add(_Row(l.chatFieldCategory, _cat(context, a['category'] as String?)));
        if ('${a['store'] ?? ''}'.isNotEmpty) rows.add(_Row(l.chatFieldStore, '${a['store']}'));
        rows.add(_Row(l.chatFieldPayment, _pay(l, a['payment_method'])));
        if ('${a['note'] ?? ''}'.isNotEmpty) rows.add(_Row(l.chatFieldNote, '${a['note']}'));
        if (entry.state == ToolState.done && data?['duplicate_of'] != null) {
          extra = data?['counted_at_once'] == true
              ? Text(l.chatPossibleDuplicateCounted)
              : Text(l.chatPossibleDuplicate, style: TextStyle(color: cs.error));
        }
      case 'propose_category_rule':
        final remove = a['op'] == 'remove';
        title = remove ? l.chatToolRuleRemove : l.chatToolRuleAdd;
        icon = Icons.rule;
        // the rule in the app's words, from the proposal's record (never the core's Japanese explanation)
        final rule = data?['rule'];
        if (rule is Map) {
          final needsLabel = (data?['needs_category'] as Map?)?['label'];
          rows.add(_Row(l.chatFieldRule, ruleRecordSentence(l, rule.cast<String, Object?>(), (id) {
            final known = controller.categories.any((c) => c.$1 == id);
            return known || needsLabel == null ? _cat(context, id) : '$needsLabel';
          }, withPast: entry.applyToPast)));
        }
        final why = '${a['explanation'] ?? ''}';
        if (why.isNotEmpty) rows.add(_Row(l.chatFieldWhy, why));
        final needs = data?['needs_category'];
        if (needs is Map) rows.add(_Row(l.chatFieldNewCategory, '${needs['label'] ?? needs['id']}'));
        final wc = (data?['would_change'] as List?) ?? const [];
        // after Confirm: what the rule left as it was, per origin (core pass15b `skipped`)
        final applied = data?['applied'] is Map ? data!['applied'] as Map : const {};
        final left = ruleLeftTexts(l, leftByOriginOf(applied['past_purchases_left_by_origin']),
            total: (applied['past_purchases_left_as_filed'] as num?)?.toInt() ?? 0);
        if (left.isNotEmpty) rows.add(_Row(l.chatFieldPast, left.join('\n')));
        if (!remove && data != null && entry.state != ToolState.failed) {
          // pass15c: would_change is exactly what will change; would_skip says what stays as it is
          // (once applied, the result's own sentences say what was left)
          final stays = applied.isEmpty ? ruleStaysTexts(l, ruleStaysOf(data)) : const <String>[];
          extra = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (wc.isEmpty)
              Text(l.chatPastNone, style: theme.textTheme.bodySmall)
            else
              SwitchListTile(
                key: const ValueKey('chat_apply_past'),
                contentPadding: EdgeInsets.zero,
                title: Text(l.chatPastApply(wc.length)),
                subtitle: Text(l.chatPastApplyHint),
                value: entry.applyToPast,
                onChanged: entry.state == ToolState.awaiting ? (v) => controller.setApplyToPast(entry, v) : null,
              ),
            for (final t in stays) Text(t, key: ValueKey('chat_past_stays_$t'), style: theme.textTheme.bodySmall),
          ]);
        }
      default:
        title = l.chatToolOther(entry.call.name);
        icon = Icons.build_outlined;
        for (final MapEntry(:key, :value) in a.entries) {
          rows.add(_Row(key, '$value'));
        }
    }

    final status = switch (entry.state) {
      ToolState.running => null,
      ToolState.awaiting => Text(l.chatConfirmHint, style: theme.textTheme.bodySmall),
      ToolState.applying => Text(l.chatStateApplying, style: theme.textTheme.bodySmall),
      ToolState.done || ToolState.declined when entry.needsConfirmation => null, // the status line says it
      ToolState.done => Row(children: [
          Icon(Icons.check_circle, size: 18, color: cs.primary),
          const SizedBox(width: 6),
          Text(entry.needsConfirmation ? l.chatStateDone : l.chatStateLookedUp),
        ]),
      ToolState.declined => Text(l.chatStateDeclined, style: theme.textTheme.bodySmall),
      ToolState.failed => Text(l.chatStateFailed(plainReason(l, entry.error)), style: TextStyle(color: cs.error)),
    };

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      color: cs.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: entry.state == ToolState.awaiting ? cs.primary : cs.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Icon(icon, color: cs.primary),
              const SizedBox(width: 10),
              Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
            ]),
            const SizedBox(height: 8),
            for (final r in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                        width: 96,
                        child: Text(r.label, style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant))),
                    Expanded(
                      child: Text(r.value,
                          textAlign: r.amount ? TextAlign.right : TextAlign.start,
                          style: r.amount
                              ? amountStyle(context, base: theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600))
                              : theme.textTheme.bodyLarge),
                    ),
                  ],
                ),
              ),
            if (extra != null) ...[const SizedBox(height: 6), extra],
            if (status != null) ...[const SizedBox(height: 8), status],
            if (entry.state == ToolState.awaiting) ...[
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    key: const ValueKey('chat_cancel'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(96, 48)),
                    onPressed: () => controller.decline(entry),
                    child: Text(l.chatCancel),
                  ),
                  const SizedBox(width: 12),
                  FilledButton(
                    key: const ValueKey('chat_confirm'),
                    style: FilledButton.styleFrom(minimumSize: const Size(96, 48)),
                    onPressed: () => controller.confirm(entry),
                    child: Text(l.chatConfirm),
                  ),
                ],
              ),
            ],
            if (developer)
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(l.chatRawJson, style: theme.textTheme.bodySmall),
                children: [
                  SelectableText(
                    const JsonEncoder.withIndent(' ')
                        .convert({'name': entry.call.name, 'arguments': entry.call.args, 'result': ?entry.data}),
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}
