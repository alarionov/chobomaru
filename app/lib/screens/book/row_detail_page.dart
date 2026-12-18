// One Book entry, shown as the review screen's read-only record (design A, lib/ui/record/record_view.dart): the
// photo strip (the book's artifact drawn with the photo toggle when kept, photos/<file_sha256>, else the
// data-set copy; the photo alone without an artifact with lines), shop, date, total, category and payment chips,
// the items. Edit (the primary button; store op update_row, one undo step) and, under More, Delete (no Discard:
// that is an unsaved scan's). Pops RowDetailPage.deleted / .edited so the Book offers Undo.
// Tapping an item moves it to another category (core pass15 `set_item_category`, one undo step); the snackbar
// says the amount moving ("¥680: 食費 → 嗜好品") and offers Undo. Moving the whole entry stays Edit. No rule here.
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../app/receipt_photos.dart' show bookPhotoOf;
import '../../app/storage_full.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/format.dart';
import '../../ui/record/record_view.dart';
import '../../ui/receipt_view.dart';
import 'book_row.dart';
import 'duplicate_dialog.dart';
import 'ledger_source.dart';
import 'manual_entry_page.dart';
import 'receipt_image.dart';
import '../../core/json_read.dart' show JsonRead;
import '../../store/book_store.dart' show ItemEdit;

class RowDetailPage extends StatefulWidget {
  const RowDetailPage({super.key, required this.row, required this.source, required this.setup, required this.services, this.rows = const [], this.now});
  final BookRow row;
  final LedgerSource source;
  final BookSetup setup;
  final AppServices services;

  /// The month's rows (shop suggestions in the edit form).
  final List<BookRow> rows;
  final DateTime Function()? now;

  /// What the page pops with.
  static const deleted = 'deleted', edited = 'edited';

  @override
  State<RowDetailPage> createState() => _RowDetailPageState();
}

class _RowDetailPageState extends State<RowDetailPage> {
  // a receipt's artifact, and an import's (its items; no photo): the core names the row's artifact either way
  late Future<(Map<String, Object?>?, File?)> _receipt =
      const {'receipt', 'import'}.contains(widget.row.source) ? _loadReceipt() : Future.value((null, null));

  /// This row's category and amount after an item edit (the core's `rows` of the answer); null = as opened.
  String? _category;
  num? _amount;

  /// The row's artifact and its photo: the book's (`photos/<file_sha256>`), else the data-set copy.
  Future<(Map<String, Object?>?, File?)> _loadReceipt() async {
    final r = widget.row;
    // the core names the row's artifact (pass15 rows.artifact_id); the event id is the fallback of an older core
    final a = await widget.source.artifactOf(rowId: r.id, eventId: r.artifactId ?? r.eventId, date: r.date);
    final sha = a?.str('file_sha256') ?? r.fileSha256;
    final root = widget.services.root;
    final photo = bookPhotoOf(root, sha) ?? await findReceiptImage(root, r.eventId, fileSha256: sha);
    return (a, photo);
  }
  bool _busy = false;

  Future<void> _delete() async {
    final l = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    setState(() => _busy = true);
    try {
      await widget.source.deleteRow(widget.row.id);
      widget.services.bookChanged();
      nav.pop(RowDetailPage.deleted);
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      messenger.showSnackBar(SnackBar(content: Text(failText(l, e, l.bookActionFailed))));
    }
  }

  /// The receipt's items that can move: not removed, with an idx and an amount.
  static List<Map<String, Object?>> itemsOf(Map<String, Object?>? a) => [
        for (final i in (a?['items'] is List ? a!['items'] as List : const []))
          if (i is Map && i['removed'] == null && i['idx'] is num && i['amount'] is num) i.cast<String, Object?>()
      ];

  /// The artifact's `row_edit` adjustments (core pass15f: what an edit in the book, e.g. a CSV line imported
  /// with another amount, took off or added to this receipt), each `{idx, amount}`; shown under the items as
  /// "Changed in the book", so the items plus these lines are the entry's total.
  static List<Map<String, Object?>> rowEditsOf(Map<String, Object?>? a) => [
        for (final j in (a?['adjustments'] is List ? a!['adjustments'] as List : const []))
          if (j is Map && (j['kind'] == 'row_edit' || j['label'] == 'row_edit') && j['amount'] is num) j.cast<String, Object?>()
      ];

  /// Item [item] of receipt [a] to another category: the picker, then `set_item_category`, then the snackbar
  /// with the amount moving and Undo.
  Future<void> _moveItem(Map<String, Object?> a, Map<String, Object?> item) async {
    final l = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    final from = item.str('category') ?? '';
    final to = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.8),
          child: ListView(shrinkWrap: true, key: const Key('detail-item-picker'), children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(l.bookItemMoveTitle(item.str('name') ?? '', yen(item['amount'] as num)), style: Theme.of(ctx).textTheme.titleMedium),
            ),
            for (final c in widget.setup.categories)
              ListTile(
                key: Key('detail-item-to-${c.id}'),
                title: Text(c.label),
                trailing: c.id == from ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(ctx, c.id),
              ),
          ]),
        ),
      ),
    );
    if (to == null || to == from || !mounted) return;
    setState(() => _busy = true);
    ItemEdit e;
    try {
      e = await widget.source.setItemCategory(a.str('id') ?? widget.row.artifactId ?? widget.row.eventId, (item['idx'] as num).toInt(), to);
    } catch (err) {
      if (mounted) setState(() => _busy = false);
      messenger.showSnackBar(SnackBar(content: Text(failText(l, err, l.bookActionFailed))));
      return;
    }
    widget.services.bookChanged();
    if (!mounted) return;
    _applyRows(e);
    setState(() {
      _busy = false;
      _receipt = _loadReceipt();
    });
    final moved = [for (final m in e.moves) l.bookItemMoved(yen(m.amount), widget.setup.categoryLabel(m.from), widget.setup.categoryLabel(m.to))];
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      key: const Key('detail-item-moved'),
      duration: const Duration(seconds: 8),
      content: Text(moved.isEmpty ? l.bookItemUnchanged : moved.join('\n')),
      action: e.undo ? SnackBarAction(key: const Key('detail-item-undo'), label: l.bookUndo, onPressed: _undoItem) : null,
    ));
  }

  void _applyRows(ItemEdit e) {
    for (final r in e.rows) {
      if (r['row_id'] == widget.row.id) {
        _category = r.str('category') ?? _category;
        _amount = r['amount_jpy'] is num ? r['amount_jpy'] as num : _amount;
      }
    }
  }

  Future<void> _undoItem() async {
    final l = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await widget.source.undo();
    } catch (err) {
      messenger.showSnackBar(SnackBar(content: Text(failText(l, err, l.bookActionFailed))));
      return;
    }
    widget.services.bookChanged();
    if (!mounted) return;
    setState(() {
      _category = null;
      _amount = null;
      _receipt = _loadReceipt();
    });
    messenger.showSnackBar(SnackBar(key: const Key('detail-item-undone'), content: Text(l.bookItemMoveUndone)));
  }

  Future<void> _decide(bool keep) async {
    final ok = await decideDuplicate(context, widget.source, widget.row.eventId, keep, widget.services.bookChanged);
    if (ok && mounted) Navigator.of(context).pop();
  }

  Future<void> _edit() async {
    final l = AppLocalizations.of(context)!;
    if (!widget.row.editable) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          key: const Key('edit-unsupported'),
          title: Text(l.bookEditUnsupportedTitle),
          content: Text(widget.row.payment == 'mixed' ? l.bookEditUnsupportedMixed : l.bookEditUnsupportedForeign),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: Text(MaterialLocalizations.of(ctx).okButtonLabel))],
        ),
      );
      return;
    }
    final nav = Navigator.of(context);
    final saved = await nav.push<Object?>(MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => ManualEntryPage(
            source: widget.source, setup: widget.setup, services: widget.services, rows: widget.rows, now: widget.now, edit: widget.row)));
    if (saved == true && mounted) nav.pop(RowDetailPage.edited);
    if (saved == ManualEntryPage.deleted && mounted) nav.pop(RowDetailPage.deleted); // Delete on the edit page
  }

  /// "⋯ More": a saved record's Delete (no Discard here: that is for an unsaved scan), and Close.
  Future<void> _more() async {
    final l = AppLocalizations.of(context)!;
    final r = widget.row;
    await showRecordSheet<void>(context, key: const Key('detail-more-sheet'), children: (c) => [
          SheetRow(
            key: const Key('detail-delete'),
            label: l.bookDelete,
            icon: Icons.delete_outline,
            danger: true,
            onTap: _busy || r.held
                ? null
                : () {
                    Navigator.of(c).pop();
                    _delete();
                  },
          ),
        ]);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final t = Theme.of(context);
    final r = widget.row;
    final small = t.textTheme.bodySmall?.copyWith(color: t.colorScheme.onSurfaceVariant);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    Widget info(String label, String value) => RecordRow(title: label, note: value, muted: true, divider: false);
    return Scaffold(
      appBar: AppBar(title: Text(l.bookDetailTitle)),
      bottomNavigationBar: RecordBottomBar(
        onMore: _busy ? null : _more,
        primary: l.bookEdit,
        primaryKey: const Key('detail-edit'),
        onPrimary: _busy || r.held ? null : _edit,
        busy: _busy,
      ),
      // the same record as the review screen (lib/ui/record/record_view.dart): the photo strip on top, then the
      // record read-only; a line opens the edit form, an item moves to another category
      body: FutureBuilder<(Map<String, Object?>?, File?)>(
        future: _receipt,
        builder: (context, snap) {
          final done = snap.connectionState == ConnectionState.done;
          final (a, f) = snap.data ?? (null, null);
          final layout = ReceiptLayout.fromArtifact(a);
          final items = itemsOf(a);
          final hasLines = layout != null && layout.lines.isNotEmpty;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (hasLines)
              PhotoStrip(
                viewKey: const Key('detail-receipt'),
                layout: layout,
                marks: ReceiptMarks.fromArtifact(a!),
                photo: f,
                height: scale >= 1.6 ? 64 : (MediaQuery.sizeOf(context).height * 0.14 / (scale >= 1.2 ? 1.3 : 1)).clamp(64.0, 160.0),
              )
            else if (f != null)
              Container(
                color: t.colorScheme.surfaceContainerHigh,
                height: scale >= 1.6 ? 96 : 168,
                padding: const EdgeInsets.all(6),
                child: Image.file(f, key: const Key('detail-image'), fit: BoxFit.contain, errorBuilder: (_, _, _) => Text(l.bookNoReceiptImage)),
              ),
            Expanded(
              child: ListView(padding: const EdgeInsets.only(top: 12, bottom: 32), children: [
                RecordRow(
                  key: const Key('detail-line-shop'),
                  title: r.store.isEmpty ? '—' : r.store,
                  titleStyle: t.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                  divider: false,
                  onTap: _busy || r.held ? null : _edit,
                ),
                RecordRow(
                  key: const Key('detail-line-date'),
                  title: localDate(context, r.date),
                  muted: true,
                  divider: false,
                  onTap: _busy || r.held ? null : _edit,
                ),
                RecordRow(
                  key: const Key('detail-line-total'),
                  title: l.recordTotal,
                  amount: _amount != null && !r.foreign ? yen(_amount!) : r.amountText,
                  amountKey: const Key('detail-amount'),
                  amountStyle: amountStyle(context, base: t.textTheme.headlineMedium).copyWith(fontWeight: FontWeight.w700),
                  note: r.foreign && r.amountJpy != null ? yen(r.amountJpy) : null,
                  noteKey: const Key('detail-amount-jpy'),
                  muted: true,
                  divider: false,
                  onTap: _busy || r.held ? null : _edit,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: Wrap(spacing: 8, runSpacing: 8, children: [
                    RecordChip(
                      key: const Key('detail-category-chip'),
                      labelKey: const Key('detail-category'),
                      label: widget.setup.categoryLabel(_category ?? r.category),
                      onTap: _busy || r.held ? null : _edit,
                    ),
                    RecordChip(
                      key: const Key('detail-payment-chip'),
                      labelKey: const Key('detail-payment'),
                      label: paymentText(l, widget.setup.paymentLabel, r.payment),
                      onTap: _busy || r.held ? null : _edit,
                    ),
                  ]),
                ),
                // the items right under the chips, on a phone's first screen (tapping one moves it to another
                // category, set_item_category)
                if (items.isNotEmpty && !r.held) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(l.bookItemsTitle, style: t.textTheme.titleSmall),
                      Text(l.bookItemsHint, style: small),
                    ]),
                  ),
                  for (final i in items)
                    RecordRow(
                      key: Key('detail-item-${i['idx']}'),
                      title: i.str('name') ?? '',
                      note: widget.setup.categoryLabel(i.str('category') ?? ''),
                      noteKey: Key('detail-item-cat-${i['idx']}'),
                      amount: yen(i['amount'] as num),
                      onTap: _busy ? null : () => _moveItem(a!, i),
                    ),
                  for (final (k, j) in rowEditsOf(a).indexed)
                    RecordRow(
                      key: Key('detail-adjustment-$k'),
                      title: l.bookChangedInBook,
                      amount: yen(j['amount'] as num),
                    ),
                ],
                if (r.held)
                  Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 8), child: KeepDropButtons(onKeep: () => _decide(true), onDrop: () => _decide(false))),
                info(l.bookFieldStatus, r.held ? l.bookPossibleDuplicate : r.status == 'pending' ? l.bookStatusPending : l.bookStatusPosted),
                RecordRow(
                  title: l.bookFieldSource,
                  note: sourceLabel(l, r.source),
                  leading: Padding(padding: const EdgeInsets.only(right: 10), child: SourceIcon(r.source)),
                  muted: true,
                  divider: false,
                ),
                if (r.claim) info(l.bookFieldClaim, l.bookYes),
                if (r.note.isNotEmpty) info(l.bookFieldNote, r.note),
                if (done && !hasLines && f == null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    child: Text(l.bookNoReceiptImage, key: const Key('detail-no-image'), style: small),
                  ),
              ]),
            ),
          ]);
        },
      ),
    );
  }
}
