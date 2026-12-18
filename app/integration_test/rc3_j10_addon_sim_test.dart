// Release checklist journey 10 (add-on present vs absent), iOS simulator, real model on the CPU. Two stages
// on one simulator, the app kept installed between them (CHOBO_STAGE; tools/rc3-sim.sh ... "base addon"):
//   base:  the model alone (push-model.sh --sim, no adapter) -> loads, format "fenced"; synth1 read: meta.json
//          format fenced, no adapter, not applied -> Approve green -> Book 1 row, Summary counts it.
//   addon: the student add-on pushed (push-model.sh --sim --adapter --adapter-only, the owner's path), the app
//          opened again -> loads with it, format "bare"; synth3 read: meta.json format bare, adapter.gguf,
//          adapter_applied true + sha -> reviewed and saved -> Book 2 rows. Then Settings > Remove add-on ->
//          the base model reloads ("fenced") -> synth1b read: fenced, no adapter -> its Save counts at once
//          (core pass15: the same receipt as synth1 is a second entry, resolved later in Find duplicates) ->
//          Book 3 rows; Summary totals.
// Synthetic data only. Screenshots on "CHOBO_SHOT <name>".
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';

import 'rc3_common.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

const stage = String.fromEnvironment('CHOBO_STAGE', defaultValue: 'base');

Future<void> developerView(WidgetTester t, AppModel m, String name) async {
  m.developer.value = true;
  await tapKey(t, 'tab_settings', settleMs: 1000);
  final f = find.byKey(const ValueKey('extract_format_now'));
  await t.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first, maxScrolls: 80);
  await idle(t, 400);
  log('DEV $name extract_format_now="${t.widget<Text>(f).data}" adapterInfo=${m.adapterInfo}');
  await shot(t, name);
}

/// Reads [n] through the Scan tab ("choose photos"); returns its item and logs its meta.json.
Future<Processed> read(WidgetTester t, AppModel m, ScriptedSource src, String n, String as, String phase, String wantFormat, bool wantAdapter) async {
  await tapKey(t, 'tab_scan', settleMs: 800);
  src.next.add(await copyImage(n, as));
  await tapKey(t, 'pick', settleMs: 1500);
  await waitFor(t, () => byName(m, as)?.finished == true && !m.busy, '$as read', seconds: 1200);
  final it = byName(m, as)!;
  final r = it.result ?? const {};
  final rc = (r['receipt'] as Map?) ?? const {};
  final meta = metaOf(it);
  log('READ $phase $as status=${it.status} format=${it.format} result.format=${r['format']} adapter_applied=${r['adapter_applied']} '
      'meta=${jsonEncode({for (final k in ['format', 'adapter', 'adapter_applied', 'adapter_sha256', 'status']) k: meta[k]})} '
      'shop=${rc['merchant']} date=${r['date_iso']} total=${rc['total']} extract_ms=${it.extractMs}');
  check(meta['format'] == wantFormat && r['format'] == wantFormat, '$phase: $as extract format "$wantFormat" (meta.json and result)');
  if (wantAdapter) {
    check(meta['adapter'] == adapterFileName && meta['adapter_applied'] == true && meta['adapter_sha256'] is String,
        '$phase: meta.json records the add-on (adapter.gguf, applied, sha256)');
  } else {
    check(meta['adapter'] == null && meta['adapter_applied'] != true, '$phase: meta.json records no add-on');
  }
  await shot(t, '$phase-$as-read');
  return it;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_RC3J10';

  testWidgets('journey 10 $stage', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final docs = await getApplicationDocumentsDirectory();
    final src = ScriptedSource();
    final adapter = File('${docs.path}/models/$adapterFileName');
    final now = DateTime.now();

    if (stage == 'base') {
      await hostPush(t, 'j10base', 'model');
      check(!adapter.existsSync(), 'base: no add-on on the phone');
      final m = await startApp(t, src: src, month: ymOf(now));
      await waitModel(t, m, 'base');
      check(m.modelLoaded && m.adapterSha == null && m.extractFormat == 'fenced', 'base: model loaded without add-on, format fenced');
      await developerView(t, m, '01-base-developer');
      final s1 = await read(t, m, src, 'synth1', 'synth1.jpg', '02-base', 'fenced', false);
      await tapKey(t, 'approve_green', settleMs: 2500);
      await waitFor(t, () => s1.reviewed == 'saved', 'synth1 approved', seconds: 60, must: false);
      final rows = await liveRows();
      log('ROWS ${jsonEncode(rows.map((r) => [r['date'], r['store'], r['amount_jpy'], r['category'], r['source']]).toList())}');
      final total = ((s1.result?['receipt'] as Map?)?['total'] as num?) ?? -1;
      check(rows.length == 1 && rows.single['source'] == 'receipt' && rows.single['amount_jpy'] == total, 'base: Book has synth1 (¥$total)');
      if (rows.isNotEmpty) {
        final ym = '${rows.single['date']}'.substring(0, 7);
        final doc = await monthDoc(ym);
        log('SUMMARY $ym total=${doc['total']}');
        check(doc['total'] == total, 'base: Summary $ym total ¥$total');
        await m.setPref('book_month', ym);
        await m.setPref('summary_period', {'kind': 'month', 'anchor': ym});
        File('${docs.path}/rc3-j10.json').writeAsStringSync(jsonEncode({'ym': ym, 'synth1': total}));
      }
      await showBookAndSummary(t, '03-base');
    } else {
      await hostPush(t, 'j10addon', 'adapter_only');
      check(adapter.existsSync() && adapter.lengthSync() > 40000000, 'addon: adapter.gguf pushed');
      final saved = jsonDecode(File('${docs.path}/rc3-j10.json').readAsStringSync()) as Map;
      final ym = saved['ym'] as String;
      final m = await startApp(t, src: src, month: ym);
      await waitModel(t, m, 'add-on');
      log('adapterSha=${m.adapterSha}');
      check(m.modelLoaded && m.adapterSha != null && m.extractFormat == 'bare', 'addon: loaded with the add-on, format bare');
      check((await liveRows()).length == 1, 'addon: the Book kept synth1 across the relaunch');
      await developerView(t, m, '11-addon-developer');

      // synth3 with the add-on: reviewed and saved
      final s3 = await read(t, m, src, 'synth3', 'synth3.jpg', '12-addon', 'bare', true);
      await tapKey(t, 'item_${s3.imagePath}', settleMs: 1500);
      await shot(t, '13-addon-synth3-review');
      // synth3 is the "ask" receipt: its check sentence points at a field the user fills (the date here)
      if (s3.result?['date_iso'] == null) {
        await setField(t, 'date', '2026-05-29');
        await idle(t, 500);
        log('synth3: date entered 2026-05-29 (the field the check sentence asked for)');
      }
      final ans = await tapSave(t);
      await shot(t, '14-addon-synth3-saved');
      await okDialogs(t);
      await backToRoot(t);
      var rows = await liveRows();
      log('ROWS ${jsonEncode(rows.map((r) => [r['date'], r['store'], r['amount_jpy'], r['category'], r['source']]).toList())}');
      check(ans.contains('Saved') && rows.length == 2, 'addon: synth3 saved -> Book 2 rows');

      // Remove add-on (Settings) -> base model again
      await tapKey(t, 'tab_settings', settleMs: 1000);
      // the Settings list keeps its scroll position (left at the Developer section, below the model section)
      for (var i = 0; i < 60 && find.byKey(const ValueKey('adapter_remove')).evaluate().isEmpty; i++) {
        await t.drag(find.byType(Scrollable).first, const Offset(0, 300));
        await idle(t, 200);
      }
      await reveal(t, 'adapter_remove');
      await idle(t, 300);
      await shot(t, '15-remove-addon-button');
      await tapKey(t, 'adapter_remove', settleMs: 800);
      await shot(t, '16-remove-addon-confirm');
      final sw = Stopwatch()..start();
      await tapKey(t, 'adapter_remove_confirm', settleMs: 1500);
      await waitFor(t, () => !adapter.existsSync(), 'add-on removed', seconds: 60);
      await idle(t, 1000);
      await waitModel(t, m, 'after Remove add-on');
      log('RELOAD after remove ms=${sw.elapsedMilliseconds}');
      check(!adapter.existsSync() && m.modelLoaded && m.adapterSha == null && m.extractFormat == 'fenced', 'Remove add-on: file gone, base model reloaded, format fenced');
      await developerView(t, m, '17-removed-developer');

      // the next receipt: fenced
      final s1b = await read(t, m, src, 'synth1b', 'synth1b.jpg', '18-removed', 'fenced', false);
      await tapKey(t, 'item_${s1b.imagePath}', settleMs: 1500);
      final saved1b = await tapSave(t);
      await shot(t, '19-synth1b-saved');
      check(saved1b.contains('Saved'), 'synth1b (same receipt as synth1): Save counts it at once (no duplicate question)');
      await okDialogs(t);
      await backToRoot(t);

      // the Book and the Summary
      rows = await liveRows();
      log('ROWS ${jsonEncode(rows.map((r) => [r['date'], r['store'], r['amount_jpy'], r['category'], r['source']]).toList())}');
      check(rows.length == 3 && rows.every((r) => r['source'] == 'receipt'), 'final: Book has synth1, synth3 and synth1b (counted; Find duplicates resolves it)');
      final byMonth = <String, num>{};
      for (final r in rows) {
        final k = '${r['date']}'.substring(0, 7);
        byMonth[k] = (byMonth[k] ?? 0) + ((r['amount_jpy'] as num?) ?? 0);
      }
      for (final e in byMonth.entries) {
        final doc = await monthDoc(e.key);
        log('SUMMARY ${e.key} total=${doc['total']} expected=${e.value} by_source=${jsonEncode(doc['by_source'])}');
        check(doc['total'] == e.value, 'final: Summary ${e.key} total ¥${e.value}');
      }
      await showBookAndSummary(t, '20-final');
    }
    endRun('journey 10 $stage');
    expect(failures, isEmpty);
  });
}
