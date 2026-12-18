// "Find duplicates" (Book menu), step 1: the same receipt saved more than once. Every save counts at once (the
// core's default since pass15); this is where duplicates are resolved. The groups come from the core
// ([DuplicatesSource], lib/screens/book/duplicates_source.dart); the page decides nothing about what a
// duplicate is.
//   - Exact copies: one bulk action, "Remove N extra copies (keep the earliest)…", behind a confirm sheet that
//     lists every copy it removes and the yen leaving the totals; the core's `duplicates_remove_exact` (one undo
//     step: one Undo restores them all).
//   - Same content: per group a matched-details table, the receipts drawn side by side (lib/ui/receipt_view.dart)
//     and Same receipt (confirm sheet with the yen leaving) / Separate purchases (remembered) / Later (hidden
//     until the page opens again).
// Owner rule: a large or hard-to-recover deletion is always its own explicit action with a confirm.
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/receipt_photos.dart' show bookPhotoOf;
import '../../app/storage_full.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/brand_progress.dart';
import '../../ui/format.dart';
import '../../ui/receipt_view.dart';
import 'duplicates_source.dart';
import '../../app/plain_error.dart';
import '../../core/json_read.dart' show JsonRead;

class FindDuplicatesPage extends StatefulWidget {
  const FindDuplicatesPage({super.key, required this.source, required this.services});
  final DuplicatesSource source;
  final AppServices services;

  @override
  State<FindDuplicatesPage> createState() => _FindDuplicatesPageState();
}

class _FindDuplicatesPageState extends State<FindDuplicatesPage> {
  DuplicatesReport? _report;
  Object? _error;
  bool _unavailable = false;
  bool _busy = false;

  /// "Later": hidden until the page opens again.
  final _later = <String>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    DuplicatesReport? r;
    Object? error;
    var unavailable = false;
    try {
      r = await widget.source.find();
    } on DuplicatesUnavailable {
      unavailable = true;
    } catch (e) {
      logRaw('find duplicates', e);
      error = e;
    }
    if (!mounted) return;
    setState(() {
      _report = r;
      _error = error;
      _unavailable = unavailable;
    });
  }

  /// The confirm sheet of a removal: what stays ([keeps]), every entry removed, and the yen leaving the totals.
  Future<bool> _confirm({required String title, required String keeps, required List<DupEntry> removed, required int leaving}) async {
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) {
        final l = AppLocalizations.of(c)!;
        final t = Theme.of(c);
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.8),
            child: Padding(
              key: const Key('dup-sheet'),
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(title, style: t.textTheme.titleLarge),
                const SizedBox(height: 4),
                Text(keeps, style: t.textTheme.bodyMedium),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(shrinkWrap: true, children: [
                    for (final e in removed)
                      Padding(
                        key: Key('dup-sheet-row-${e.rowId}'),
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Row(children: [
                          Expanded(child: Text('${localDate(c, e.date)} · ${e.shop.isEmpty ? '—' : e.shop}', maxLines: 2, overflow: TextOverflow.ellipsis)),
                          const SizedBox(width: 8),
                          Text(yen(e.amount), style: amountStyle(c)),
                        ]),
                      ),
                  ]),
                ),
                const Divider(),
                Text(l.dupLeaving(yen(leaving)),
                    key: const Key('dup-sheet-leaving'), textAlign: TextAlign.end, style: amountStyle(c, base: t.textTheme.titleMedium)),
                const SizedBox(height: 16),
                Row(children: [
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('dup-sheet-cancel'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
                      onPressed: () => Navigator.pop(c, false),
                      child: Text(MaterialLocalizations.of(c).cancelButtonLabel),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      key: const Key('dup-sheet-confirm'),
                      style: FilledButton.styleFrom(minimumSize: const Size(0, 52), backgroundColor: t.colorScheme.error, foregroundColor: t.colorScheme.onError),
                      onPressed: () => Navigator.pop(c, true),
                      child: Text(l.dupRemoveN(removed.length)),
                    ),
                  ),
                ]),
              ]),
            ),
          ),
        );
      },
    );
    return ok == true;
  }

  /// Runs one removal of the core ([run]: one undo step), then "Removed N" ([n]: the copies the sheet listed) with
  /// Undo when the core made an undo step for it.
  Future<void> _remove(int n, Future<DupRemoval> Function() run) async {
    final l = AppLocalizations.of(context)!;
    final m = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final r = await run();
      widget.services.bookChanged();
      m.clearSnackBars();
      m.showSnackBar(SnackBar(
        key: const Key('dup-removed-snack'),
        content: Text(l.dupRemoved(n)),
        action: !r.undo
            ? null
            : SnackBarAction(
                label: l.bookUndo,
                onPressed: () async {
                  try {
                    await widget.source.undo();
                    widget.services.bookChanged();
                    m.showSnackBar(SnackBar(content: Text(l.bookUndone)));
                  } catch (e) {
                    m.showSnackBar(SnackBar(content: Text(failText(l, e, l.bookUndoFailed))));
                  }
                  await _load();
                },
              ),
      ));
    } catch (e) {
      logRaw('remove duplicates', e);
      m.showSnackBar(SnackBar(content: Text(failText(l, e, l.bookActionFailed))));
    }
    await _load();
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _removeExact(DuplicatesReport r) async {
    final l = AppLocalizations.of(context)!;
    final copies = r.extraCopies;
    if (!await _confirm(title: l.dupExactSheetTitle, keeps: l.dupKeepsEarliest, removed: copies, leaving: r.exactAmountLeaving)) return;
    await _remove(copies.length, widget.source.removeExact);
  }

  Future<void> _sameReceipt(ContentGroup g) async {
    final l = AppLocalizations.of(context)!;
    final keep = g.entries.first;
    final keeps = l.dupKeeps('${localDate(context, keep.date)} · ${keep.shop} · ${yen(keep.amount)}');
    final removed = g.entries.skip(1).toList();
    if (!await _confirm(title: l.dupSameSheetTitle, keeps: keeps, removed: removed, leaving: g.amountLeaving)) return;
    await _remove(removed.length, () => widget.source.removeSame(g.key));
  }

  Future<void> _separate(ContentGroup g) async {
    final l = AppLocalizations.of(context)!;
    final m = ScaffoldMessenger.of(context);
    try {
      await widget.source.markSeparate(g.key);
      m.showSnackBar(SnackBar(content: Text(l.dupSeparateDone)));
    } catch (e) {
      m.showSnackBar(SnackBar(content: Text(failText(l, e, l.bookActionFailed))));
    }
    await _load();
  }

  void _laterOf(ContentGroup g) {
    setState(() => _later.add(g.key));
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(AppLocalizations.of(context)!.dupLaterDone)));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l.dupTitle)),
      body: SafeArea(child: _body(l)),
    );
  }

  Widget _body(AppLocalizations l) {
    final t = Theme.of(context);
    Widget note(String text, {Key? key}) => Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(text, key: key, textAlign: TextAlign.center)));
    if (_unavailable) return note(l.dupUnavailable, key: const Key('dup-unavailable'));
    if (_error != null) return note(l.dupLoadFailed(plainReason(l, _error)));
    final r = _report;
    if (r == null) return const Center(child: BrandProgress.short(size: 32));
    final content = [for (final g in r.sameContent) if (!_later.contains(g.key)) g];
    if (r.exact.isEmpty && content.isEmpty) return note(l.dupNone, key: const Key('dup-none'));
    Widget header(String title, String hint) => Padding(
          padding: const EdgeInsets.only(top: 16, bottom: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title, style: t.textTheme.titleMedium),
            Text(hint, style: t.textTheme.bodySmall),
          ]),
        );
    final copies = r.extraCopies.length;
    // built lazily (a big book can have hundreds of groups): one builder per list entry
    final entries = <Widget Function()>[
      if (r.exact.isNotEmpty) ...[
        () => header(l.dupExactTitle, l.dupExactHint),
        for (final g in r.exact)
          // a Row, not a ListTile: with the largest text the amount would take the whole tile width
          () => Padding(
                key: Key('dup-exact-${g.key}'),
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  const Padding(padding: EdgeInsets.only(top: 2), child: Icon(Icons.content_copy_outlined)),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(g.keep.shop.isEmpty ? '—' : g.keep.shop, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.textTheme.bodyLarge),
                      Text('${localDate(context, g.keep.date)} · ${l.dupSavedTimes(g.remove.length + 1)}', style: t.textTheme.bodyMedium),
                      Text(yen(g.keep.amount), style: amountStyle(context)),
                    ]),
                  ),
                ]),
              ),
        () => const SizedBox(height: 8),
        () => FilledButton.tonalIcon(
              key: const Key('dup-exact-remove'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
              onPressed: _busy ? null : () => _removeExact(r),
              icon: const Icon(Icons.delete_sweep_outlined),
              label: Text(l.dupRemoveExtra(copies)),
            ),
      ],
      if (content.isNotEmpty) ...[
        () => header(l.dupContentTitle, l.dupContentHint),
        for (final g in content)
          () => _ContentCard(
                key: Key('dup-group-${g.key}'),
                group: g,
                source: widget.source,
                root: widget.services.root,
                busy: _busy,
                onSame: () => _sameReceipt(g),
                onSeparate: () => _separate(g),
                onLater: () => _laterOf(g),
              ),
      ],
    ];
    return ListView.builder(
      key: const Key('dup-list'),
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      itemCount: entries.length,
      itemBuilder: (_, i) => entries[i](),
    );
  }
}

class _ContentCard extends StatelessWidget {
  const _ContentCard(
      {super.key, required this.group, required this.source, required this.root, required this.busy, required this.onSame, required this.onSeparate, required this.onLater});
  final ContentGroup group;
  final DuplicatesSource source;
  final Directory? root;
  final bool busy;
  final VoidCallback onSame, onSeparate, onLater;

  static const _shown = {'shop', 'date', 'total', 'items', 'photo'};

  String _value(BuildContext context, AppLocalizations l, String field, Object? v) => switch (field) {
        _ when v == null => '—',
        'total' when v is num => yen(v),
        'date' => localDate(context, '$v'),
        // the core's items are {name, amount}
        'items' when v is List => v.isEmpty ? '—' : [for (final i in v) i is Map ? '${i['name'] ?? ''}' : '$i'].join(', '),
        'photo' when v is String => v.length > 8 ? '#${v.substring(0, 8)}' : v,
        _ => '$v',
      };

  String _label(AppLocalizations l, String field) => switch (field) {
        'shop' => l.bookColShop,
        'date' => l.bookColDate,
        'total' => l.bookTotal,
        'items' => l.dupFieldItems,
        'photo' => l.dupFieldPhoto,
        _ => field,
      };

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final t = Theme.of(context);
    final k = group.key;
    final n = group.entries.length;
    TableRow row(List<Widget> cells, {Decoration? deco}) => TableRow(decoration: deco, children: [
          for (final c in cells) Padding(padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4), child: c),
        ]);
    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          // the matched-details table: field by field, which match
          Table(
            key: Key('dup-table-$k'),
            columnWidths: const {0: IntrinsicColumnWidth()},
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            children: [
              row([
                const SizedBox.shrink(),
                for (var i = 0; i < n; i++) Text(l.dupReceiptN(i + 1), style: t.textTheme.labelLarge),
                Text(l.dupMatch, style: t.textTheme.labelLarge),
              ], deco: BoxDecoration(border: Border(bottom: BorderSide(color: t.dividerColor)))),
              // step 1 shows these five; the core's extra time / receipt_no are not shown (pass15: ignorable)
              for (final f in group.fields.where((f) => _shown.contains(f.field)))
                row([
                  Text(_label(l, f.field), style: t.textTheme.labelLarge?.copyWith(color: t.colorScheme.onSurfaceVariant)),
                  for (var i = 0; i < n; i++)
                    Text(_value(context, l, f.field, i < f.values.length ? f.values[i] : null),
                        maxLines: 3, overflow: TextOverflow.ellipsis, style: f.field == 'total' ? amountStyle(context) : null),
                  Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(f.same ? Icons.check_circle_outline : Icons.highlight_off, size: 18, color: f.same ? t.colorScheme.primary : t.colorScheme.error),
                    const SizedBox(width: 4),
                    Flexible(child: Text(f.same ? l.dupSame : l.dupDiffers, key: Key('dup-match-$k-${f.field}'))),
                  ]),
                ]),
            ],
          ),
          const SizedBox(height: 12),
          _ReceiptsSideBySide(key: Key('dup-receipts-$k'), entries: group.entries, source: source, root: root),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            FilledButton.tonal(
                key: Key('dup-same-$k'), style: FilledButton.styleFrom(minimumSize: const Size(0, 48)), onPressed: busy ? null : onSame, child: Text(l.dupActionSame)),
            OutlinedButton(
                key: Key('dup-separate-$k'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: busy ? null : onSeparate,
                child: Text(l.dupActionSeparate)),
            TextButton(key: Key('dup-later-$k'), style: TextButton.styleFrom(minimumSize: const Size(0, 48)), onPressed: busy ? null : onLater, child: Text(l.dupActionLater)),
          ]),
          const SizedBox(height: 4),
          // what "Same receipt" takes out of the totals, said before the sheet asks
          Text(l.dupSameLeaves(yen(group.amountLeaving)), key: Key('dup-same-leaving-$k'), style: t.textTheme.bodySmall),
        ]),
      ),
    );
  }
}

/// The group's receipts drawn side by side from their artifacts (lines and boxes), each with the photo toggle
/// when its photo is kept (`photos/<file_sha256>`).
class _ReceiptsSideBySide extends StatefulWidget {
  const _ReceiptsSideBySide({super.key, required this.entries, required this.source, required this.root});
  final List<DupEntry> entries;
  final DuplicatesSource source;
  final Directory? root;

  @override
  State<_ReceiptsSideBySide> createState() => _ReceiptsSideBySideState();
}

class _ReceiptsSideBySideState extends State<_ReceiptsSideBySide> {
  late final Future<List<(Map<String, Object?>?, File?)>> _artifacts = Future.wait([
    for (final e in widget.entries)
      widget.source.artifactOf(e).then((a) => (a, bookPhotoOf(widget.root, a?.str('file_sha256')))).catchError((_) => (null, null)),
  ]);

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return FutureBuilder<List<(Map<String, Object?>?, File?)>>(
      future: _artifacts,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) return const SizedBox(height: 48);
        final list = snap.data ?? const [];
        return LayoutBuilder(builder: (context, c) {
          const gap = 8.0;
          final n = math.max(1, list.length);
          final w = n <= 2 ? (c.maxWidth - gap * (n - 1)) / n : 200.0;
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (final (i, (a, photo)) in list.indexed) ...[
                if (i > 0) const SizedBox(width: gap),
                SizedBox(
                  width: w,
                  child: Builder(builder: (context) {
                    final e = widget.entries[i];
                    final layout = ReceiptLayout.fromArtifact(a);
                    if (layout == null || layout.lines.isEmpty) {
                      return Text(l.bookNoReceiptImage, key: Key('dup-no-receipt-${e.rowId}'));
                    }
                    return ReceiptView(key: Key('dup-receipt-${e.rowId}'), layout: layout, marks: ReceiptMarks.fromArtifact(a!), photo: photo, height: 280);
                  }),
                ),
              ],
            ]),
          );
        });
      },
    );
  }
}
