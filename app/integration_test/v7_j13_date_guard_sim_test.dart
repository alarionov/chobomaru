// v7 journey 13: the date guard, iOS simulator, real core and model (tools/v7-sim.sh j13). Synthetic receipts
// (integration_test/assets/v7, each with an EXIF DateTimeOriginal = the scan date the app sends):
//   j13_weekday  2026-05-18 printed with (水) (it is a Monday), EXIF 2026-05-18      -> weekday_mismatch
//   j13_future   2026-05-20 printed, EXIF 2026-05-10                                  -> after_scan_date
//   j13_old      2025-03-14 printed, EXIF 2026-05-10 (422 days)                       -> older_than_max_age
//   j13_inj      2026-05-21 printed, EXIF 2026-05-21; INJECTED second reader         -> engines_disagree
// Each: status ask, not approvable in bulk, meta.json scan_date / scan_date_source "exif" / date_reasons /
// saved false / event_id null, the review screen shows the reason's sentence with the cursor in the date field,
// the book stays empty until Save; after Save the row has the chosen date and meta.json saved / event_id.
// INJECTED (not real): engines_disagree. A Vision reading that differs from PP-OCR cannot be produced honestly
// on the simulator, so the AppEnv.ocr hook (the app's own OCR seam) returns, for "vision" on j13_inj only, the
// main engine's real lines with the date line rewritten to 2026-05-27 (logged "INJECTED"). Everything after it
// is real: the app sends them as alt_ocr, the core's guard compares, the review screen offers "Use {date}",
// one tap fills the field, Save writes the row.
import 'dart:convert';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/ocr/ocr.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'v7_common.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

const injName = 'j13_inj.jpg';
const injAltDate = '2026-05-27';

String mainEngine = 'ppocr';
bool realVision = false;
int injectedLines = 0;

/// The INJECTED second reading: the main engine's real lines of [path], the printed 2026-05-21 rewritten to
/// 2026-05-27, labelled engine "vision" (+ "injected": true).
Future<Map<String, Object?>> injectedVision(String path) async {
  final main = (jsonDecode(jsonEncode(await Ocr.ocr(path, engine: mainEngine))) as Map).cast<String, Object?>();
  final re = RegExp(r'(2026\s*年\s*0?5\s*月\s*)21(\s*日)');
  injectedLines = 0;
  for (final l in (main['lines'] as List?) ?? const []) {
    if (l is Map && l['text'] is String && re.hasMatch(l['text'] as String)) {
      l['text'] = (l['text'] as String).replaceAllMapped(re, (x) => '${x[1]}27${x[2]}');
      injectedLines++;
    }
  }
  log('INJECTED alt_ocr for $injName: main engine $mainEngine lines with the date rewritten to $injAltDate (lines changed: $injectedLines)');
  return {...main, 'engine': 'vision', 'injected': true};
}

/// The app's OCR seam: the real engines, except the INJECTED "vision" reading of j13_inj.
Future<Map<String, Object?>> ocrHook(String path, String engine) async {
  if (engine == 'vision' && path.endsWith('/$injName')) return injectedVision(path);
  if (engine == 'vision' && !realVision) throw StateError('no vision engine on this device');
  return Ocr.ocr(path, engine: engine);
}

class Case {
  const Case(this.file, this.code, this.sentence, this.printed, this.scanDate, this.saveDate);
  final String file, code, sentence, printed, scanDate;

  /// The date typed before Save (null: Save as read; for the injected case the alt date is tapped).
  final String? saveDate;
}

const cases = [
  Case('j13_weekday', 'weekday_mismatch', 'The printed weekday does not match this date.', '2026-05-18', '2026-05-18', null),
  Case('j13_future', 'after_scan_date', 'This date is after the day the photo was taken.', '2026-05-20', '2026-05-10', '2026-05-10'),
  Case('j13_old', 'older_than_max_age', 'This date is more than 400 days before the photo.', '2025-03-14', '2026-05-10', null),
  Case('j13_inj', 'engines_disagree', 'Read two ways: the dates differ.', '2026-05-21', '2026-05-21', injAltDate),
];

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V7J13';

  testWidgets('journey 13: the date guard', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    await ensureModelFiles(t, 'v7j13');
    final src = ScriptedSource();
    final m = await startV7(t, src, env: const AppEnv(ocr: ocrHook), month: '2026-05');
    mainEngine = m.activeOcrEngine;
    realVision = m.ocrEngines.contains('vision');
    if (!realVision) m.ocrEngines = [...m.ocrEngines, 'vision']; // so the app runs its second pass (INJECTED only for j13_inj)
    log('engines=${m.ocrEngines} main=$mainEngine real vision=$realVision');
    await wipeAll(t, m);

    final read = await pickAndRead(t, m, src, [for (final c in cases) await copyV7(c.file, '${c.file}.jpg')]);
    await shot(t, '01-to-review');
    check(injectedLines >= 1, 'INJECTED: the second reading of j13_inj carries 2026年05月27日');
    final green = m.approvable(all: false);
    check(read.every((it) => !green.contains(it)), 'none of the four is in "Approve green"');
    check((await liveRows()).isEmpty, 'nothing saved after reading');

    var saved = 0;
    for (final (i, c) in cases.indexed) {
      final it = read[i];
      final reasons = [for (final x in (it.result?['date_reasons'] as List?) ?? const []) '$x'];
      final meta = folderJson(it, 'meta.json');
      log('${c.file} status=${it.status} date_iso=${it.result?['date_iso']} reasons=$reasons alt_date=${it.result?['alt_date']} '
          'meta: scan_date=${meta['scan_date']} source=${meta['scan_date_source']} alt_ocr_sent=${meta['alt_ocr_sent']} '
          'date_reasons=${meta['date_reasons']} saved=${meta['saved']} event_id=${meta['event_id']}');
      check(it.status == 'ask' && it.result?['date_flagged'] == true, '${c.file}: ask with date_flagged');
      check(reasons.contains(c.code), '${c.file}: date_reasons has ${c.code}');
      check(it.result?['date_iso'] == c.printed, '${c.file}: the read date stays the printed ${c.printed}');
      check(meta['scan_date'] == c.scanDate && meta['scan_date_source'] == 'exif', '${c.file}: meta.json scan_date ${c.scanDate} from exif');
      check(jsonEncode(meta['date_reasons']).contains(c.code), '${c.file}: meta.json date_reasons has ${c.code}');
      check(meta['saved'] == false && meta['event_id'] == null, '${c.file}: meta.json saved false, no event_id before Save');
      if (c.code == 'engines_disagree') {
        check(meta['alt_ocr_sent'] == true && it.altOcrSent, '${c.file}: meta.json alt_ocr_sent true (INJECTED reading)');
        check(it.result?['alt_date'] == injAltDate, '${c.file}: alt_date $injAltDate');
      }

      await openReview(t, it);
      // the review is a read-only record: the banner leads to the first flagged line's editor
      final others = it.result?['reasons'] is List && (it.result!['reasons'] as List).any((r) => '$r'.startsWith('check:'));
      await revealKey(t, 'decision_text');
      final decision = textOf(t, 'decision_text');
      log('${c.file} review: decision="$decision" date="${fieldText(t, 'date')}"');
      check(hasText(c.sentence), '${c.file}: the screen says "${c.sentence}"');
      check(decision != null && decision.startsWith('Please check'), '${c.file}: "Please check: …"');
      // the banner action opens the FIRST problem's editor: the date when the date guard is the only one; when the
      // model's reading also fails an arithmetic check (a misread amount), that check comes first by design
      await tapKey(t, 'banner_action', settleMs: 1200);
      if (others) {
        log('${c.file}: the reading also fails ${it.result?['reasons']}: the banner opens the first problem\'s editor');
        check(has('line_editor'), '${c.file}: the banner action opens the first problem\'s editor');
      } else {
        check(has('line_editor') && has('date'), '${c.file}: the banner action opens the date editor');
      }
      await revealKey(t, 'date');
      check(fieldText(t, 'date') == c.printed, '${c.file}: the date field holds ${c.printed}');
      await shot(t, '02-${c.file}-review');
      await closeEditor(t);
      // leave without saving: still nothing in the book
      await backToRoot(t);
      check((await liveRows()).length == saved && it.reviewed == null && has('item_${it.imagePath}'), '${c.file}: back without Save: nothing saved, still in To review');
      await openReview(t, it);

      if (c.code == 'engines_disagree') {
        await revealKey(t, 'date'); // the date editor holds the choice cards
        final useText = find.descendant(of: find.byKey(const ValueKey('use_alt_date')), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).join(' ');
        log('${c.file} alt card: "$useText"');
        check(has('use_alt_date') && useText.isNotEmpty, '${c.file}: the other reading\'s date card (use_alt_date) is shown');
        await shot(t, '03-${c.file}-use-date');
        await tapKey(t, 'use_alt_date', settleMs: 800);
        await revealKey(t, 'date');
        check(fieldText(t, 'date') == injAltDate, '${c.file}: one tap fills the date field with $injAltDate (got ${fieldText(t, 'date')})');
        // (the card stays in the editor, now selected: the field holding the date is the check above)
        check((await liveRows()).length == saved, '${c.file}: the tap saved nothing');
        await shot(t, '04-${c.file}-date-filled');
        await closeEditor(t);
      } else if (c.saveDate != null) {
        await enterField(t, 'date', c.saveDate!);
      }
      final s = await saveAndClose(t, '05-${c.file}-saved');
      check(s.contains('Saved'), '${c.file}: saved');
      saved++;
      final want = c.saveDate ?? c.printed;
      final rows = await rowsOfItem(it);
      final meta2 = folderJson(it, 'meta.json');
      log('${c.file} rows ${rowsText(rows)} meta saved=${meta2['saved']} event_id=${meta2['event_id']}');
      check(rows.length == 1 && rows.single['date'] == want, '${c.file}: one book row dated $want');
      check(meta2['saved'] == true && meta2['event_id'] is String && rows.isNotEmpty && rows.single['event_id'] == meta2['event_id'],
          '${c.file}: meta.json saved true, event_id == the row\'s');
      check((await liveRows()).length == saved, 'the book has $saved rows');
    }
    await showBookAndSummary(t, '06');
    endRun('j13');
    expect(failures, isEmpty);
  });
}

/// Scrolls the review list (either way) until the widget with [key] is built and visible.
Future<void> revealKey(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  if (f.evaluate().isEmpty && editorRowOf(key) != null) {
    await reveal(t, key); // a field of a line editor: its record row is tapped
    return;
  }
  final scroll = find.byType(Scrollable).first;
  for (final delta in [-300.0, 300.0]) {
    if (f.evaluate().isNotEmpty) break;
    try {
      await t.scrollUntilVisible(f, delta, scrollable: scroll, maxScrolls: 40);
    } catch (_) {}
  }
  if (f.evaluate().isNotEmpty) await t.ensureVisible(f.first);
  await idle(t, 300);
}
