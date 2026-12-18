// The line editor of design A: one line of the record (shop, date, total, an item, the category, the
// registration number) on its own pushed full-screen page. On top the photo crop of that line
// (record_view.dart ReceiptCrop), then the reason sentence, then the suggested answers as the PRIMARY controls
// (large choice cards that say what they mean), then the manual field (it starts with the current value; amounts
// in lib/ui/amount_field.dart AmountFit). Previous / Next move between the flagged lines; Done goes back.
// Nothing is saved here: the fields are the review screen's own controllers, and only Save writes.
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import 'record_view.dart';

class LineEditorPage extends StatelessWidget {
  const LineEditorPage({
    super.key,
    required this.title,
    this.crop,
    this.reasons = const [],
    this.choices = const [],
    this.fields = const [],
    this.onPrevious,
    this.onNext,
    required this.onDone,
  });
  final String title;
  final Widget? crop;
  final List<String> reasons;

  /// The suggested answers ([ChoiceCard]s), above the manual field.
  final List<Widget> choices;

  /// The manual field(s) and the line's other controls.
  final List<Widget> fields;
  final VoidCallback? onPrevious, onNext;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final s = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      key: const ValueKey('line_editor'),
      // back (the AppBar's arrow) is the same as Done: nothing is lost, nothing is saved until Save
      appBar: AppBar(title: Text(title, key: const ValueKey('editor_title'))),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            // between the flagged lines: a row above Done, only when there is more than one
            if (onPrevious != null || onNext != null) ...[
              Row(children: [
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('editor_previous'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, kEditorTap)),
                    onPressed: onPrevious,
                    child: Text('‹ ${l.recordPrevious}', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    key: const ValueKey('editor_next'),
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, kEditorTap)),
                    onPressed: onNext,
                    child: Text('${l.recordNext} ›', maxLines: 1, overflow: TextOverflow.ellipsis),
                  ),
                ),
              ]),
              const SizedBox(height: 8),
            ],
            FilledButton(
              key: const ValueKey('editor_done'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
              onPressed: onDone,
              child: Text(l.keyboardDone),
            ),
          ]),
        ),
      ),
      body: ListView(
        key: const ValueKey('editor_list'),
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          ?crop,
          for (final r in reasons)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Icon(Icons.help, size: 20, color: s.tertiary),
                const SizedBox(width: 8),
                Expanded(child: Text(r, key: ValueKey('editor_reason_$r'), style: t.bodyMedium?.copyWith(color: s.tertiary))),
              ]),
            ),
          if (choices.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                for (final (i, c) in choices.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 10), child: c),
              ]),
            ),
          Padding(
            key: const ValueKey('editor_fields'),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: fields),
          ),
        ],
      ),
    );
  }
}

/// Spacing between an editor's fields.
const kEditorGap = SizedBox(height: 12);

/// The tap height for an editor's small controls.
const kEditorTap = kRecordTap;
