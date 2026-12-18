// The receipt record, design A "Read first, tap to edit" (design/review-redesign/A.html, owner's pick
// 2026-12-13): the shared pieces of the review screen (lib/ui/correction_page.dart) and the Book entry detail
// (lib/screens/book/row_detail_page.dart). A read-only record: the photo strip on top (the kept photo by
// default, the drawn receipt, labelled, when no photo is kept; Photo / Read text / Whole receipt under the strip,
// never on the paper), then the banner, the "Checked" block, shop, date, the big total, category and payment
// chips, and the items as plain rows with right-aligned tabular amounts. A flagged line is blue with "?"; a
// line the core could not confirm carries a quiet marker. Every line is a tap target of at least 48 pt and opens
// its editor (lib/ui/record/line_editor.dart). Save (or Edit) is always visible at the bottom, next to a
// labelled "⋯ More" that opens a sheet ([showRecordSheet], always with Close).
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../format.dart';
import '../receipt_view.dart';
import '../brand_progress.dart';

/// Tap targets: at least this tall (owner rule g: 44 pt; Material's 48).
const kRecordTap = 48.0;

/// One fact of the "Checked" block: a sentence from the core's answer and whether it holds.
class CheckedFact {
  const CheckedFact(this.sentence, {required this.ok, this.key});
  final String sentence;
  final bool ok;
  final String? key;
}

/// The banner on top of the record: green "Looks right", blue "Please check …" with a button that opens the
/// first flagged line, or the info note when the user fills the receipt in.
enum BannerKind { ok, check, fill }

class RecordBanner extends StatelessWidget {
  const RecordBanner({super.key, required this.kind, required this.title, this.body, this.action, this.onAction, this.onTap, this.open});
  final BannerKind kind;
  final String title;
  final String? body;

  /// "Check ヨーグルト 4P" (the arrow is added).
  final String? action;
  final VoidCallback? onAction;

  /// The green banner: expands the "Checked" list ([open]: shown open).
  final VoidCallback? onTap;
  final bool? open;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final (bg, fg, icon) = switch (kind) {
      BannerKind.ok => (s.primaryContainer, s.onPrimaryContainer, Icons.check_circle),
      BannerKind.check => (s.tertiaryContainer, s.onTertiaryContainer, Icons.help),
      BannerKind.fill => (s.secondaryContainer, s.onSecondaryContainer, Icons.edit_note),
    };
    final t = Theme.of(context).textTheme;
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, color: fg, size: 22)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, key: const ValueKey('decision_text'), style: t.titleMedium?.copyWith(color: fg, fontWeight: FontWeight.w600)),
              if (body != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text(body!, key: const ValueKey('decision_body'), style: t.bodyMedium?.copyWith(color: fg))),
            ]),
          ),
          if (open != null) Icon(open! ? Icons.expand_less : Icons.expand_more, color: fg),
        ]),
        if (action != null)
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 32),
            child: FilledButton.tonal(
              key: const ValueKey('banner_action'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, kRecordTap), backgroundColor: s.surface, foregroundColor: s.tertiary),
              onPressed: onAction,
              child: Text('$action  ›', maxLines: 2, overflow: TextOverflow.ellipsis),
            ),
          ),
      ]),
    );
    return Material(
      key: const ValueKey('decision'),
      color: bg,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: onTap == null ? content : InkWell(key: const ValueKey('decision_toggle'), onTap: onTap, child: content),
    );
  }
}

/// The "Checked" block under a blue banner: the core's facts a person checks, at most five short lines. Collapsed
/// by default to ONE line ("5 other checks passed ✓", the real count) so the chips and the items stay on the
/// first screen; a tap lists them (a tick when it holds, "?" in the same plain words when it does not).
class CheckedBlock extends StatelessWidget {
  const CheckedBlock({super.key, required this.facts, required this.open, required this.onToggle, this.others = true});
  final List<CheckedFact> facts;
  final bool open;

  /// Under a blue banner: "N other checks passed" (besides the thing to check); else plainly "Checked".
  final bool others;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final s = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final passed = facts.where((f) => f.ok).length;
    return Column(key: const ValueKey('checked'), crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InkWell(
        key: const ValueKey('checked_toggle'),
        onTap: onToggle,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: kRecordTap),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(children: [
              Expanded(
                child: Text(others && passed > 0 ? l.recordCheckedOthers(passed) : l.recordChecked,
                    key: const ValueKey('checked_text'), style: t.titleSmall?.copyWith(color: s.onSurfaceVariant)),
              ),
              Icon(open ? Icons.expand_less : Icons.expand_more, color: s.onSurfaceVariant),
            ]),
          ),
        ),
      ),
      if (open)
        for (final (i, f) in facts.indexed)
          Padding(
            key: ValueKey('checked_fact_$i'),
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Icon(f.ok ? Icons.check : Icons.help_outline, size: 18, color: f.ok ? s.primary : s.tertiary),
              const SizedBox(width: 8),
              Expanded(child: Text(f.sentence, style: t.bodyMedium?.copyWith(color: f.ok ? s.onSurfaceVariant : s.tertiary))),
            ]),
          ),
    ]);
  }
}

/// A line of the record: optional leading flag ("?", blue) or quiet marker, the text (and a small note), the
/// amount right-aligned in tabular figures, and the chevron. The whole row is one tap target.
class RecordRow extends StatelessWidget {
  const RecordRow({
    super.key,
    required this.title,
    this.note,
    this.amount,
    this.flagged = false,
    this.quiet,
    this.onTap,
    this.titleStyle,
    this.amountStyle,
    this.muted = false,
    this.leading,
    this.divider = true,
    this.amountKey,
    this.noteKey,
  });
  final String title;
  final String? note;
  final String? amount;
  final bool flagged;

  /// A quiet marker's tooltip (a line the core could not confirm); null: none.
  final String? quiet;
  final VoidCallback? onTap;
  final TextStyle? titleStyle, amountStyle;
  final bool muted;
  final Widget? leading;
  final bool divider;

  /// Keys on the amount and note texts (tests and journeys read them).
  final Key? amountKey, noteKey;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final color = flagged ? s.tertiary : (muted ? s.onSurfaceVariant : null);
    final base = (titleStyle ?? t.bodyLarge)?.copyWith(color: color, fontWeight: flagged ? FontWeight.w600 : null);
    return Material(
      color: flagged ? s.tertiaryContainer.withValues(alpha: 0.55) : Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: kRecordTap),
          decoration: divider ? BoxDecoration(border: Border(bottom: BorderSide(color: s.outlineVariant.withValues(alpha: 0.5), width: 0.5))) : null,
          padding: const EdgeInsets.fromLTRB(16, 8, 6, 8),
          child: Row(children: [
            if (flagged) ...[Icon(Icons.help, size: 22, color: s.tertiary), const SizedBox(width: 10)],
            ?leading,
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(title, style: base),
                if (note != null) Text(note!, key: noteKey, style: t.bodySmall?.copyWith(color: flagged ? s.tertiary : s.onSurfaceVariant)),
              ]),
            ),
            if (quiet != null)
              Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Tooltip(message: quiet!, child: Icon(Icons.radio_button_unchecked, size: 12, color: s.outline, semanticLabel: quiet)),
              ),
            if (amount != null)
              Padding(
                padding: const EdgeInsets.only(left: 10),
                // an amount is never cut: at most 60 % of the row, shrunk to fit beyond that
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: math.max(120, MediaQuery.sizeOf(context).width * 0.6)),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Text(amount!, key: amountKey, style: (amountStyle ?? amountStyleOf(context, t.bodyLarge)).copyWith(color: color)),
                  ),
                ),
              ),
            if (onTap != null)
              Icon(Icons.chevron_right, color: s.outline)
            // no chevron: its room kept, so the amounts stay in one column
            else if (amount != null)
              const SizedBox(width: 24),
          ]),
        ),
      ),
    );
  }
}

TextStyle amountStyleOf(BuildContext context, TextStyle? base) => amountStyle(context, base: base);

/// A chip of the record (category, payment): at least [kRecordTap] tall, a dropdown mark.
class RecordChip extends StatelessWidget {
  const RecordChip({super.key, required this.label, this.onTap, this.dot, this.labelKey});
  final String label;
  final Key? labelKey;
  final VoidCallback? onTap;
  final Color? dot;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: kRecordTap),
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(minimumSize: const Size(kRecordTap, kRecordTap), padding: const EdgeInsets.symmetric(horizontal: 12)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          if (dot != null) ...[Container(width: 10, height: 10, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)), const SizedBox(width: 6)],
          Flexible(child: Text(label, key: labelKey, overflow: TextOverflow.ellipsis)),
          Icon(Icons.arrow_drop_down, color: s.onSurfaceVariant),
        ]),
      ),
    );
  }
}

/// The bottom bar: "⋯ More" (labelled) and the primary action (Save / Edit), always visible.
class RecordBottomBar extends StatelessWidget {
  const RecordBottomBar({super.key, required this.onMore, required this.primary, required this.onPrimary, this.primaryKey = const ValueKey('save'), this.busy = false});
  final VoidCallback? onMore;
  final String primary;
  final VoidCallback? onPrimary;
  final Key primaryKey;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Row(children: [
          OutlinedButton(
            key: const ValueKey('more'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
            onPressed: onMore,
            child: Text('⋯ ${l.recordMore}'),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: FilledButton(
              key: primaryKey,
              style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
              onPressed: onPrimary,
              child: busy ? const BrandProgress.short() : Text(primary, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
        ]),
      ),
    );
  }
}

/// A row of a sheet: the label, the current value, a chevron when it opens something.
class SheetRow extends StatelessWidget {
  const SheetRow({super.key, required this.label, this.value, this.onTap, this.danger = false, this.icon});
  final String label;
  final String? value;
  final VoidCallback? onTap;
  final bool danger;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    return ListTile(
      minTileHeight: kRecordTap + 4,
      leading: icon == null ? null : Icon(icon, color: danger ? s.error : null),
      title: Text(label, style: danger ? TextStyle(color: s.error) : null),
      trailing: value == null ? null : ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.45),
        child: Text(value!, textAlign: TextAlign.end, overflow: TextOverflow.ellipsis, style: TextStyle(color: s.onSurfaceVariant)),
      ),
      onTap: onTap,
    );
  }
}

/// A bottom sheet of the record (More, payment, tax): [children] then Close (key `sheet_close`).
Future<T?> showRecordSheet<T>(BuildContext context, {Key? key, String? title, required List<Widget> Function(BuildContext) children}) {
  final l = AppLocalizations.of(context)!;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: ConstrainedBox(
        key: key,
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * 0.85),
        child: ListView(shrinkWrap: true, children: [
          if (title != null) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 8), child: Text(title, style: Theme.of(c).textTheme.titleMedium)),
          ...children(c),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: OutlinedButton(
              key: const ValueKey('sheet_close'),
              style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(kRecordTap)),
              onPressed: () => Navigator.of(c).pop(),
              child: Text(l.recordClose),
            ),
          ),
        ]),
      ),
    ),
  );
}

/// A large choice card: what the answer is and what it means; the selected one is outlined.
class ChoiceCard extends StatelessWidget {
  const ChoiceCard({super.key, required this.title, this.subtitle, this.media, required this.selected, required this.onTap});
  final String title;
  final String? subtitle;

  /// Shown on top inside the card (a receipt crop of what this answer reads), so each option is one piece.
  final Widget? media;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Material(
      color: selected ? s.primaryContainer.withValues(alpha: 0.5) : s.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: selected ? s.primary : s.outline, width: selected ? 2.5 : 1.5)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 56),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (media != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: ClipRRect(borderRadius: BorderRadius.circular(6), child: media)),
              Row(children: [
              Icon(selected ? Icons.radio_button_checked : Icons.radio_button_unchecked, color: selected ? s.primary : s.outline),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: amountStyle(context, base: t.titleMedium).copyWith(fontWeight: FontWeight.w600)),
                  if (subtitle != null) Text(subtitle!, style: t.bodySmall?.copyWith(color: s.onSurfaceVariant)),
                ]),
              ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The photo strip on top of the record: the kept photo by default (the item highlight on it), the drawn
/// receipt (labelled) when no photo is kept. Under the strip: Photo / Read text (only with a photo) and Whole
/// receipt (a pushed page with the full receipt view, its legend and "Delete photo").
class PhotoStrip extends StatefulWidget {
  const PhotoStrip(
      {super.key, required this.layout, required this.marks, this.selection, this.photo, this.height = 168, this.onDeletePhoto, this.viewKey = const ValueKey('receipt_view')});
  final ReceiptLayout layout;
  final ReceiptMarks marks;
  final ReceiptSelection? selection;
  final File? photo;
  final double height;
  final VoidCallback? onDeletePhoto;
  final Key viewKey;

  @override
  State<PhotoStrip> createState() => _PhotoStripState();
}

class _PhotoStripState extends State<PhotoStrip> {
  late bool _photo = widget.photo != null;

  @override
  void didUpdateWidget(PhotoStrip old) {
    super.didUpdateWidget(old);
    if (widget.photo == null) _photo = false;
    if (old.photo == null && widget.photo != null) _photo = true;
  }

  void _whole() {
    final l = AppLocalizations.of(context)!;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (c) => Scaffold(
        key: const ValueKey('whole_receipt'),
        appBar: AppBar(title: Text(l.recordWholeReceipt)),
        body: LayoutBuilder(
          builder: (c, box) => SingleChildScrollView(
            padding: const EdgeInsets.all(12),
            child: ReceiptView(
              key: const ValueKey('receipt_view_whole'),
              layout: widget.layout,
              marks: widget.marks,
              selection: widget.selection,
              photo: widget.photo,
              photoFirst: true,
              height: math.max(200, box.maxHeight - 180),
              onDeletePhoto: widget.onDeletePhoto == null
                  ? null
                  : () {
                      Navigator.of(c).pop();
                      widget.onDeletePhoto!();
                    },
            ),
          ),
        ),
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final s = Theme.of(context).colorScheme;
    final photo = widget.photo;
    return Material(
      key: const ValueKey('photo_strip'),
      color: s.surfaceContainerHigh,
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
          child: ReceiptView(
            key: widget.viewKey,
            layout: widget.layout,
            marks: widget.marks,
            selection: widget.selection,
            photo: photo,
            mode: _photo,
            compact: true,
            height: widget.height,
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 8, children: [
            TextButton.icon(
              key: const ValueKey('strip_whole'),
              style: TextButton.styleFrom(minimumSize: const Size(kRecordTap, kRecordTap)),
              onPressed: _whole,
              icon: const Icon(Icons.open_in_full, size: 18),
              label: Text(l.recordWholeReceipt),
            ),
            if (photo != null)
              SegmentedButton<bool>(
                key: const ValueKey('receipt_mode'),
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(minimumSize: const Size(kRecordTap, kRecordTap), visualDensity: VisualDensity.standard),
                segments: [
                  ButtonSegment(value: true, label: Text(l.receiptViewPhoto, key: const ValueKey('receipt_mode_photo'))),
                  ButtonSegment(value: false, label: Text(l.receiptViewText, key: const ValueKey('receipt_mode_text'))),
                ],
                selected: {_photo},
                onSelectionChanged: (v) => setState(() => _photo = v.first),
              ),
          ]),
        ),
      ]),
    );
  }
}

/// The photo (or the drawing) cropped to [lines]: the editor's evidence above the fields. The same boxes as on
/// the strip ([price] filled, [name] outlined), at the same image-pixel spots.
class ReceiptCrop extends StatelessWidget {
  const ReceiptCrop({super.key, required this.layout, this.photo, this.price = const {}, this.name = const {}, this.maxHeight = 120});
  final ReceiptLayout layout;
  final File? photo;
  final Set<int> price, name;
  final double maxHeight;

  @override
  Widget build(BuildContext context) {
    final img = layout.imageSize;
    final ls = [for (final i in {...price, ...name}) ?layout.line(i)];
    if (ls.isEmpty || img.width <= 0 || img.height <= 0) return const SizedBox.shrink();
    var r = ls.map((l) => l.bounds).reduce((a, b) => a.expandToInclude(b));
    // a little padding round the line's own box, less than the gap to the next line: no half-cut neighbours
    final padY = r.height * 0.2;
    r = Rect.fromLTRB(math.max(0, r.left - img.width * 0.03), math.max(0, r.top - padY), math.min(img.width, r.right + img.width * 0.03),
        math.min(img.height, r.bottom + padY));
    final colors = ReceiptColors.of(Theme.of(context).colorScheme);
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth.isFinite ? box.maxWidth : 360.0;
      var scale = w / r.width;
      if (r.height * scale > maxHeight) scale = maxHeight / r.height;
      final painter = ReceiptPainter(
        layout: layout,
        scale: scale,
        colors: colors,
        drawText: photo == null,
        priceLines: price,
        nameLines: name,
        textStyle: DefaultTextStyle.of(context).style.copyWith(decoration: TextDecoration.none),
      );
      final full = Size(img.width * scale, img.height * scale);
      return Container(
        key: const ValueKey('receipt_crop'),
        color: colors.paper,
        alignment: Alignment.center,
        child: SizedBox(
          width: r.width * scale,
          height: r.height * scale,
          child: ClipRect(
            child: OverflowBox(
              alignment: Alignment.topLeft,
              minWidth: full.width,
              maxWidth: full.width,
              minHeight: full.height,
              maxHeight: full.height,
              child: Transform.translate(
                offset: Offset(-r.left * scale, -r.top * scale),
                child: SizedBox.fromSize(
                  size: full,
                  child: Stack(fit: StackFit.expand, children: [
                    if (photo != null) Image.file(photo!, fit: BoxFit.fill, key: const ValueKey('receipt_crop_photo')),
                    CustomPaint(key: const ValueKey('receipt_crop_boxes'), painter: painter),
                  ]),
                ),
              ),
            ),
          ),
        ),
      );
    });
  }
}
