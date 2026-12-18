// v7 journey 18: Settings "Receipt photos" (lib/screens/settings/photos_section.dart, lib/app/receipt_photos.dart),
// iOS simulator, real core and model (tools/v7-sim.sh j18). Synthetic j11a + j12a (photos kept), j11b (photo
// not kept) from integration_test/assets/v7.
//  1. "Keep receipt photos" (keep_photos) is on by default (no keep_photos key in settings.json).
//  2. j11a + j12a read and saved: each scan folder keeps original.*; Settings shows the space used
//     (photos_used: "Photos on this phone: <n> (<size>)" of every kept photo file: original.* and, where the
//     tree keeps saved receipts' photos in the book's photos/, those too).
//  3. The switch tapped off (subtitle: only new scans); j11b read: its folder has no original.* but keeps the
//     OCR json, request/result and meta.json; the two kept photos stay; its review screen has no Photo / Read
//     text toggle (receipt_mode) and the drawing works (a tapped drawn line opens its item's editor); saved.
//  4. "Delete all photos, keep the book" (photos_delete): the sheet names the count and size; Cancel changes
//     nothing; Confirm removes every original.* (and photos/ files), every other json file is byte-identical (meta.json only gains
//     image_sha256 / image_bytes / photo_removed_utc), the book rows are identical, Settings shows 0 photos,
//     and dataset/ is still excluded from backup (Sys.backupExcluded).
//  5. The switch back on through the UI.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/receipt_photos.dart';
import 'package:chobomaru/app/receipt_save.dart';
import 'package:chobomaru/core/sys.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:chobomaru/ui/receipt_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'v7_common.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

/// The photo files kept on the phone: every scan folder's original.* and the book's photos/ (schema v6: a saved
/// receipt's photo at `<root>/photos/<file_sha256>.<ext>`, when the tree has it), by path -> bytes.
Map<String, int> photoFiles(Directory root) {
  final out = <String, int>{};
  for (final sub in ['dataset', 'photos']) {
    final d = Directory('${root.path}/$sub');
    if (!d.existsSync()) continue;
    for (final f in d.listSync(recursive: true).whereType<File>()) {
      final name = f.uri.pathSegments.last;
      if (sub == 'photos' ? !name.endsWith('.tmp') : name.startsWith('original.')) out[f.path.substring(root.path.length + 1)] = f.lengthSync();
    }
  }
  return out;
}

bool keepSwitch(WidgetTester t) => t.widget<SwitchListTile>(find.byKey(const ValueKey('keep_photos'))).value;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V7J18';

  testWidgets('journey 18: keep receipt photos, delete all photos, keep the book', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    await ensureModelFiles(t, 'v7j18');
    final src = ScriptedSource();
    final m = await startV7(t, src);
    await wipeAll(t, m);
    final root = m.root!;

    // ---- 1. on by default
    if (m.settings.values.containsKey('keep_photos')) {
      log('setup: settings.json had keep_photos=${m.settings.values['keep_photos']} from an earlier run: key removed (the default)');
      await m.setKeepPhotos(true); // the default: the key removed
    }
    await settingsShow(t, 'keep_photos');
    check(keepSwitch(t) && m.keepPhotos, '"Keep receipt photos" is on by default');
    check(textOf(t, 'keep_photos_subtitle') == 'The photo of each new scan stays on this phone.', 'subtitle: new scans keep their photo');
    await shot(t, '01-default-on');

    // ---- 2. two receipts with their photos
    final kept = await pickAndRead(t, m, src, [await copyV7('j11a', 'j18-j11a.jpg'), await copyV7('j12a', 'j18-j12a.jpg')]);
    for (final it in kept) {
      check(photosIn(it.datasetDir).length == 1, '${it.imagePath.split('/').last}: the scan folder keeps original.*');
      await openReview(t, it);
      check((await saveAndClose(t, '02-saved-${it.imagePath.split('/').last.replaceAll('.jpg', '')}')).contains('Saved'), '${it.imagePath.split('/').last} saved');
    }
    final usage = photoUsageOf(root);
    final files1 = photoFiles(root);
    log('photo files ${jsonEncode(files1)}');
    check(usage.count == files1.length && usage.bytes == files1.values.fold<int>(0, (a, b) => a + b) && usage.count >= 2,
        'the space used counts every kept photo file (${files1.length})');
    await settingsShow(t, 'photos_used');
    final usedText = textUnder('photos_used');
    log('usage count=${usage.count} bytes=${usage.bytes} shown "$usedText"');
    check(usedText == 'Photos on this phone: ${usage.count} (${photoSizeText(usage.bytes)})', 'Settings shows the space used: ${usage.count} photos, ${photoSizeText(usage.bytes)}');
    await shot(t, '03-space-used');

    // ---- 3. off: the next scan keeps no photo, its scan folder stays
    await settingsShow(t, 'keep_photos');
    await tapKey(t, 'keep_photos', settleMs: 1200);
    check(!keepSwitch(t) && !m.keepPhotos && m.settings.values['keep_photos'] == false, 'the switch is off (settings.json keep_photos false)');
    check((textOf(t, 'keep_photos_subtitle') ?? '').contains('does not delete photos already kept'), 'subtitle: turning it off does not delete kept photos');
    check(jsonEncode(photoFiles(root)) == jsonEncode(files1), 'the switch deletes nothing (every photo file still kept)');
    await shot(t, '04-switch-off');
    final off = (await pickAndRead(t, m, src, [await copyV7('j11b', 'j18-j11b.jpg')])).single;
    final offFiles = folderFiles(off.datasetDir!).keys.toList()..sort();
    log('off scan folder ${off.datasetDir!.split('/').last}: $offFiles');
    check(photosIn(off.datasetDir).isEmpty, 'the new scan keeps no original.*');
    check(offFiles.contains('meta.json') && offFiles.contains('result.json') && offFiles.any((f) => f.startsWith('ocr-') && f.endsWith('.json')),
        'its scan folder keeps the OCR json, result.json and meta.json');
    check(jsonEncode(photoFiles(root)) == jsonEncode(files1), 'the earlier photos stay, and no new photo file is kept');
    await openReview(t, off);
    // the receipt is the photo strip above the record (without a photo: the drawing)
    await waitFor(t, () => has('receipt_canvas') || has('receipt_view'), 'the receipt view', seconds: 30, must: false);
    await reveal(t, 'receipt_view');
    await idle(t, 800);
    check(has('receipt_drawn') && textOf(t, 'receipt_drawn_label') == 'Drawn from the read text, not the photo', 'no photo: the drawn receipt');
    check(!has('receipt_mode') && !has('receipt_mode_photo') && !has('receipt_photo'), 'no photo: no Photo / Read text toggle');
    // the drawing still selects: tap the first item's price line
    final st = t.state<CorrectionPageState>(find.byType(CorrectionPage));
    final items = [for (final f in st.items) (f.name.text.trim(), int.tryParse(f.amount.text.trim()))];
    final rc = ((off.result?['receipt'] as Map?) ?? const {}).cast<String, Object?>();
    final s = await ReceiptStore.current()!.itemSuspects(
      receipt: {
        ...rc,
        'items': [
          for (final (n, a) in items) {'name': n, 'amount': ?a}
        ],
      },
      lines: ocrBoxLines(off.ocr),
    );
    final layout = ReceiptLayout.fromOcr(off.ocr)!;
    final src0 = s.items.where((i) => (i.amountLines ?? const []).isNotEmpty && layout.line(i.amountLines!.first) != null).firstOrNull;
    log('items ${jsonEncode([for (final (n, a) in items) [n, a]])} first source ${src0?.index} -> ${src0?.amountLines}');
    check(src0 != null, 'the core found where an item was read');
    if (src0 != null) {
      await reveal(t, 'receipt_canvas');
      final canvas = find.byKey(const ValueKey('receipt_canvas'));
      final scale = t.getSize(canvas).width / layout.imageSize.width;
      final line = layout.line(src0.amountLines!.first)!;
      // the drawing scrolls inside its own height (the compact strip): bring the line into the pane first
      final pane = find.ancestor(of: canvas, matching: find.byType(SingleChildScrollView)).first;
      final paneRect = visibleRect(t, pane);
      final at0 = t.getTopLeft(canvas) + line.bounds.center * scale;
      if (!paneRect.contains(at0)) {
        await t.dragFrom(paneRect.center, Offset(0, (paneRect.center.dy - at0.dy).clamp(-2000.0, 2000.0)));
        await idle(t, 800);
      }
      await t.tapAt(t.getTopLeft(canvas) + line.bounds.center * scale);
      await idle(t, 1500);
      log('tapped "${line.text}": editor=${has('line_editor')} item field=${has('item_amount_${src0.index}')}');
      check(has('line_editor') && has('item_amount_${src0.index}'), 'no photo: a tapped drawn line still opens its item\'s editor');
      await shot(t, '05-off-review-drawn', keepFocus: true);
      FocusManager.instance.primaryFocus?.unfocus();
      await closeEditor(t);
      await idle(t, 500);
    }
    check((await saveAndClose(t, '06-off-saved')).contains('Saved'), 'j11b saved without a photo');
    final offRows = await rowsOfItem(off);
    check(offRows.length == 1 && offRows.single['amount_jpy'] == 440, 'j11b: one ¥440 row');
    check(RegExp(r'^[0-9a-f]{64}$').hasMatch('${offRows.firstOrNull?['file_sha256']}'), 'j11b row still carries the photo\'s sha256');

    // ---- 4. Delete all photos, keep the book
    final scans = [...kept, off];
    final filesBefore = {for (final it in scans) it.datasetDir!: folderFiles(it.datasetDir!)};
    final rowsBefore = jsonEncode(await liveRows());
    final usage2 = photoUsageOf(root);
    final photosBefore = photoFiles(root);
    log('before delete: ${usage2.count} photos ${usage2.bytes} B; rows ${rowsText(await liveRows())}');
    await settingsShow(t, 'photos_delete');
    await tapKey(t, 'photos_delete', settleMs: 1500);
    final title = textOf(t, 'photos_delete_title') ?? '', body = textOf(t, 'photos_delete_body') ?? '';
    log('sheet: "$title" / "$body"');
    check(has('photos_delete_sheet') && title == 'Delete all ${usage2.count} photos?' && body.startsWith('${photoSizeText(usage2.bytes)} will be freed.'),
        'the confirm sheet: ${usage2.count} photos, ${photoSizeText(usage2.bytes)}');
    await shot(t, '07-delete-sheet');
    await tapKey(t, 'photos_delete_cancel', settleMs: 1200);
    check(!has('photos_delete_sheet'), 'Cancel closes the sheet');
    check(jsonEncode({for (final it in scans) it.datasetDir!: folderFiles(it.datasetDir!)}) == jsonEncode(filesBefore) &&
            jsonEncode(photoFiles(root)) == jsonEncode(photosBefore),
        'Cancel: nothing changed (every scan file, every photo)');
    await settingsShow(t, 'photos_delete');
    await tapKey(t, 'photos_delete', settleMs: 1500);
    await tapKey(t, 'photos_delete_confirm', settleMs: 1500);
    await waitFor(t, () => photoUsageOf(root).count == 0, 'photos deleted', seconds: 60, must: false);
    await idle(t, 1500);
    log('photo files after: ${jsonEncode(photoFiles(root))}');
    check(photoUsageOf(root).count == 0 && photoFiles(root).isEmpty && scans.every((it) => photosIn(it.datasetDir).isEmpty),
        'Confirm: no original.* left in any scan folder (and no book photo)');
    var jsonSame = true;
    for (final it in scans) {
      final dir = it.datasetDir!;
      final was = filesBefore[dir]!, now = folderFiles(dir);
      for (final e in was.entries) {
        if (e.key.startsWith('original.')) continue;
        if (e.key == 'meta.json') {
          final a = (jsonDecode(e.value) as Map), b = (jsonDecode(now[e.key] ?? '{}') as Map);
          final changed = diffKeys(a, b);
          final ok = changed.every((k) => const {'image_sha256', 'image_bytes', 'photo_removed_utc'}.contains(k) && !a.containsKey(k));
          if (!ok) log('${dir.split('/').last} meta.json changed keys $changed');
          jsonSame &= ok;
        } else if (now[e.key] != e.value) {
          log('${dir.split('/').last} ${e.key} changed');
          jsonSame = false;
        }
      }
      check(Directory(dir).existsSync(), '${dir.split('/').last} still there');
    }
    check(jsonSame, 'the json files are unchanged (meta.json only records the removed photo\'s sha256 / size / time)');
    check(jsonEncode(await liveRows()) == rowsBefore, 'the book rows are unchanged');
    final ex = await Sys.backupExcluded();
    log('backupExcluded after the delete: ${jsonEncode(ex)}');
    check(ex['dataset'] == true, 'dataset/ is still excluded from backup');
    await settingsShow(t, 'photos_used');
    check(textUnder('photos_used') == 'Photos on this phone: 0 (0 B)', 'Settings shows 0 photos');
    await shot(t, '08-deleted');

    // ---- 5. the switch back on
    await settingsShow(t, 'keep_photos');
    await tapKey(t, 'keep_photos', settleMs: 1200);
    check(keepSwitch(t) && m.keepPhotos && !m.settings.values.containsKey('keep_photos'), 'the switch back on (the default)');
    await showBookAndSummary(t, '09');
    endRun('j18');
    expect(failures, isEmpty);
  });
}
