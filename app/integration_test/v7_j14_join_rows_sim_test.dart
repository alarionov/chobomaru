// v7 journey 14: the Developer switch "OCR: join lines by row" (setting ocr_join_rows), iOS simulator, real core
// and model (tools/v7-sim.sh j14). Synthetic synth1 (out/p3-images) read twice, byte-identical copies:
//  1. switch off (default): synth1 read -> meta.json ocr.join_rows false, line_mode "lines"; Approve green ->
//     one ¥1,569 row.
//  2. Settings > Developer > the switch tapped on (settings.json ocr_join_rows true); the copy read ->
//     meta.json ocr.join_rows true, line_mode "rows"; request.json gave the model the joined rows (fewer lines
//     than the per-box ones), while the per-box lines (the receipt event's ocr_lines, the core's same-receipt
//     key) are identical to the first read. Core pass15 counts every save: Approve green saves the copy too
//     (two ¥1,569 rows, the same photo), and the core's Find duplicates lists them as one exact copy
//     (reason same_image, the earliest kept). Resolving it through the screen is journey 19 (tools/v8-sim.sh).
//  3. The switch back off through the UI.
import 'dart:convert';

import 'package:chobomaru/screens/settings/settings_screen.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

import 'v7_common.dart';
import 'sim_common.dart';

Future<void> setJoinRows(WidgetTester t, bool on, String shotName) async {
  await tapKey(t, 'tab_settings', settleMs: 1200);
  final scroll = find.descendant(of: find.byType(SettingsScreen), matching: find.byType(Scrollable)).first;
  // the Settings list keeps its scroll offset between visits: look upward first, then downward
  final devKey = find.byKey(const ValueKey('developer'));
  for (final delta in [-300.0, 300.0]) {
    if (devKey.evaluate().isNotEmpty) break;
    try {
      await t.scrollUntilVisible(devKey, delta, scrollable: scroll, maxScrolls: 40);
    } catch (_) {}
  }
  await t.ensureVisible(devKey);
  await idle(t, 300);
  final dev = t.widget<SwitchListTile>(find.byKey(const ValueKey('developer')));
  if (!dev.value) await tapKey(t, 'developer', settleMs: 1000);
  await t.scrollUntilVisible(find.byKey(const ValueKey('ocr_join_rows')), 300, scrollable: scroll);
  await idle(t, 300);
  final sw = t.widget<SwitchListTile>(find.byKey(const ValueKey('ocr_join_rows')));
  if (sw.value != on) await tapKey(t, 'ocr_join_rows', settleMs: 1000);
  await shot(t, shotName);
  check(t.widget<SwitchListTile>(find.byKey(const ValueKey('ocr_join_rows'))).value == on, 'Settings: "OCR: join lines by row" is ${on ? 'on' : 'off'}');
  await tapKey(t, 'tab_scan', settleMs: 800);
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V7J14';

  testWidgets('journey 14: join lines by row, on vs off', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    await ensureModelFiles(t, 'v7j14');
    final src = ScriptedSource();
    final m = await startV7(t, src, month: '2026-05');
    await wipeAll(t, m);
    if (m.settings.ocrJoinRows) await setJoinRows(t, false, '00-switch-off');
    check(!m.settings.ocrJoinRows, 'the switch starts off');

    // ---- 1. off
    final off = (await pickAndRead(t, m, src, [await copyImage('synth1', 'j14-off-synth1.jpg')])).single;
    final metaOff = folderJson(off, 'meta.json'), reqOff = folderJson(off, 'request.json');
    final ocrOff = (metaOff['ocr'] as Map?) ?? const {};
    final linesOff = (reqOff['lines'] as List?) ?? const [];
    log('OFF meta.ocr=${jsonEncode(ocrOff)} request lines=${linesOff.length} per-box=${off.ocrLines.length} status=${off.status}');
    check(ocrOff['join_rows'] == false && ocrOff['line_mode'] == 'lines', 'off: meta.json ocr.join_rows false, line_mode "lines"');
    check(linesOff.length == off.ocrLines.length && jsonEncode(linesOff) == jsonEncode(off.ocrLines), 'off: the model got the per-box lines');
    check(off.status == 'accept', 'off: synth1 accept');
    await tapKey(t, 'approve_green', settleMs: 2500);
    await waitFor(t, () => off.reviewed == 'saved', 'synth1 approved', seconds: 60, must: false);
    var rows = await liveRows();
    log('ROWS ${rowsText(rows)}');
    check(rows.length == 1 && rows.single['amount_jpy'] == 1569, 'off: one ¥1,569 row');
    await shot(t, '01-off-saved');

    // ---- 2. on (through the Developer switch)
    await setJoinRows(t, true, '02-switch-on');
    check(m.settings.ocrJoinRows, 'settings: ocr_join_rows true');
    final on = (await pickAndRead(t, m, src, [await copyImage('synth1', 'j14-on-synth1.jpg')])).single;
    final metaOn = folderJson(on, 'meta.json'), reqOn = folderJson(on, 'request.json');
    final ocrOn = (metaOn['ocr'] as Map?) ?? const {};
    final linesOn = (reqOn['lines'] as List?) ?? const [];
    log('ON meta.ocr=${jsonEncode(ocrOn)} request lines=${linesOn.length} per-box=${on.ocrLines.length} status=${on.status} '
        'total=${(on.result?['receipt'] as Map?)?['total']} date=${on.result?['date_iso']}');
    check(ocrOn['join_rows'] == true && ocrOn['line_mode'] == 'rows', 'on: meta.json ocr.join_rows true, line_mode "rows"');
    check(jsonEncode(linesOn) == jsonEncode(on.modelLines) && linesOn.length <= on.ocrLines.length, 'on: the model got the joined rows (request.json lines == the rows)');
    log('on: ${linesOn.length} rows vs ${on.ocrLines.length} per-box lines (rows joined: ${linesOn.length < on.ocrLines.length})');
    check(jsonEncode(on.ocrLines) == jsonEncode(off.ocrLines), 'the per-box lines (the same-receipt key) are identical in both modes');
    await tapKey(t, 'approve_green', settleMs: 2500);
    await waitFor(t, () => on.reviewed == 'saved', 'the copy approved', seconds: 60, must: false);
    rows = await liveRows();
    log('ROWS ${rowsText(rows)}');
    check(on.reviewed == 'saved' && rows.length == 2 && rows.every((r) => r['amount_jpy'] == 1569), 'on: Approve green counts the copy at once (two ¥1,569 rows)');
    await shot(t, '03-on-counted');
    final groups = await BookStore.current!.op({'op': 'duplicate_groups', 'stage': 1});
    final exact = (groups['exact_copies'] as List?) ?? const [];
    log('DUPLICATES exact=${jsonEncode(exact)} same_content=${(groups['same_content'] as List?)?.length}');
    check(exact.length == 1 && (exact.single as Map)['reason'] == 'same_image' && ((exact.single as Map)['remove'] as List).length == 1,
        'Find duplicates: one exact copy (the same photo), one entry to remove, the earliest kept');

    // ---- 3. back off (from the root: the save dialog's page may still be on top)
    await backToRoot(t);
    await setJoinRows(t, false, '05-switch-off');
    check(!m.settings.ocrJoinRows, 'settings: ocr_join_rows back off');
    await showBookAndSummary(t, '06');
    endRun('j14');
    expect(failures, isEmpty);
  });
}
