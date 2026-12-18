// v7 journey 15: export carries the ids that link book rows to scan folders, iOS simulator, real core and model
// (tools/v7-sim.sh j15). Synthetic receipts: synth1 (Approve green), synth3 (date edited, Save), j12a (one item
// moved: two split rows of one event, Save).
//  - Settings > Export (.chobo.zip; the save sheet scripted, the bytes kept) -> rows.json (chobo-rows-v2, the core's export since book schema 6):
//    every receipt entry of lines[] carries event_id and file_sha256 (64 hex); per receipt they equal the
//    scan folder's meta.json event_id (== final.json event_id) and the folder's -<sha8>; the split rows share
//    one event_id; book.csv has one record per lines[] entry.
//  - The zip is written to <Documents>/v7-j15/export.chobo.zip with expect.json, and the runner pulls it and
//    <Documents>/dataset/ to <out>/j15/ for tools/v7-private-set-check.sh (eval/chobo_eval/private_set.py).
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/data/exchange/file_gateway.dart';
import 'package:chobomaru/screens/settings/export_import.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';

import 'v7_common.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  tag = 'CHOBO_V7J15';

  testWidgets('journey 15: export rows carry event_id and file_sha256', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    await ensureModelFiles(t, 'v7j15');
    final src = ScriptedSource();
    final m = await startV7(t, src, month: '2026-05');
    await wipeAll(t, m);
    // ---- save three receipts: synth1 alone first (Approve green must not take j12a, which is split by hand)
    final s1 = (await pickAndRead(t, m, src, [await copyImage('synth1', 'j15-synth1.jpg')])).single;
    await tapKey(t, 'approve_green', settleMs: 2500);
    await waitFor(t, () => s1.reviewed == 'saved', 'synth1 approved', seconds: 60, must: false);
    check(s1.reviewed == 'saved', 'synth1 saved by Approve green');
    if (s1.reviewed != 'saved') {
      await openReview(t, s1);
      await saveAndClose(t, '00-synth1-saved');
    }
    final read = await pickAndRead(t, m, src, [await copyImage('synth3', 'j15-synth3.jpg'), await copyV7('j12a', 'j15-j12a.jpg')]);
    final s3 = read[0], s12 = read[1];
    await openReview(t, s3);
    await enterField(t, 'date', '2026-05-29');
    check((await saveAndClose(t, '01-synth3-saved')).contains('Saved'), 'synth3 saved');
    await openReview(t, s12);
    final n = itemIndex(t, '電池');
    check(n >= 0, 'j12a: 単3電池 on the review screen');
    await moveItem(t, n < 0 ? itemCount() - 1 : n, otherThan(m.categoryOf(s12)));
    await waitFor(t, () => has('split_preview') || has('split_refused'), 'split preview', seconds: 60, must: false);
    check((await saveAndClose(t, '02-j12a-saved')).contains('Saved'), 'j12a saved (split)');
    final saved = [s1, s3, s12];
    final bookRows = await liveRows();
    log('ROWS ${rowsText(bookRows)}');
    check(bookRows.length == 4, 'the book has 4 rows (synth1, synth3, j12a x2)');
    check(bookRows.every((r) => '${r['event_id'] ?? ''}'.isNotEmpty && RegExp(r'^[0-9a-f]{64}$').hasMatch('${r['file_sha256']}')),
        'every book row has event_id and file_sha256 (rows op)');

    // ---- meta.json of each scan folder
    final metaIds = <Processed, String?>{};
    for (final it in saved) {
      final meta = folderJson(it, 'meta.json'), fin = folderJson(it, 'final.json');
      metaIds[it] = meta['event_id'] as String?;
      log('FOLDER ${it.datasetDir!.split('/').last} meta.saved=${meta['saved']} meta.event_id=${meta['event_id']} final.event_id=${fin['event_id']}');
      check(meta['saved'] == true && meta['event_id'] is String && meta['event_id'] == fin['event_id'],
          '${it.imagePath.split('/').last}: meta.json saved, event_id == final.json event_id');
    }
    check(metaIds.values.toSet().length == 3, 'three different event ids');

    // ---- export through Settings
    final files = ScriptedFiles();
    exchangeFiles = files;
    await tapKey(t, 'tab_settings', settleMs: 1200);
    await reveal(t, 'exchange_export');
    await tapKey(t, 'exchange_export');
    await shot(t, '03-export-dialog');
    await tapKey(t, 'export_continue', settleMs: 300);
    await waitFor(t, () => files.saved.isNotEmpty, 'export saved', seconds: 120);
    await idle(t, 800);
    exchangeFiles = const SystemFileGateway();
    final (zipName, zipBytes) = files.saved.removeAt(0);
    final zip = ZipDecoder().decodeBytes(zipBytes);
    String member(String name) => utf8.decode(zip.findFile(name)?.readBytes() ?? const <int>[]);
    final rowsJson = (jsonDecode(member('rows.json')) as Map).cast<String, Object?>();
    final csvRecords = const LineSplitter().convert(member('book.csv').replaceFirst('﻿', '')).where((l) => l.trim().isNotEmpty).length - 1;
    final lines = ((rowsJson['lines'] as List?) ?? const []).cast<Map>();
    log('EXPORT $zipName bytes=${zipBytes.length} format=${rowsJson['format']} lines=${lines.length} pending=${(rowsJson['pending'] as List?)?.length} csv_records=$csvRecords');
    for (final l in lines) {
      log('EXPORT LINE ${jsonEncode({for (final k in ['line', 'date', 'amount_jpy', 'source', 'event_id', 'file_sha256']) k: l[k]})}');
    }
    check(zipName.endsWith('.chobo.zip') && rowsJson['format'] == 'chobo-rows-v2', 'export: .chobo.zip with rows.json chobo-rows-v2');
    check(lines.length == 4 && csvRecords == lines.length, 'rows.json has 4 lines, book.csv 4 records');
    final receiptLines = lines.where((l) => l['source'] == 'receipt').toList();
    check(receiptLines.length == 4 && receiptLines.every((l) => '${l['event_id'] ?? ''}'.isNotEmpty && RegExp(r'^[0-9a-f]{64}$').hasMatch('${l['file_sha256']}')),
        'every receipt line carries event_id and file_sha256');
    for (final it in saved) {
      final id = metaIds[it];
      final mine = receiptLines.where((l) => l['event_id'] == id).toList();
      final sha8 = it.datasetDir!.split('-').last;
      final name = it.imagePath.split('/').last;
      check(mine.isNotEmpty && mine.every((l) => '${l['file_sha256']}'.startsWith(sha8)), '$name: export lines with its meta.json event_id, file_sha256 == the folder\'s $sha8');
      final rows = [for (final r in bookRows) if (r['event_id'] == id) r];
      check(mine.length == rows.length && mine.fold<num>(0, (a, l) => a + (l['amount_jpy'] as num)) == rows.fold<num>(0, (a, r) => a + (r['amount_jpy'] as num)),
          '$name: export lines == its book rows (count and yen)');
    }
    check(receiptLines.where((l) => l['event_id'] == metaIds[s12]).length == 2, 'j12a: both split rows carry the one event_id');
    check({for (final l in receiptLines) l['event_id']}.difference(metaIds.values.toSet()).isEmpty, 'no export line without a scan folder');

    // ---- for the host: the export and what the private-set check must find
    final docs = await getApplicationDocumentsDirectory();
    final out = Directory('${docs.path}/v7-j15')..createSync(recursive: true);
    File('${out.path}/export.chobo.zip').writeAsBytesSync(zipBytes, flush: true);
    File('${out.path}/expect.json').writeAsStringSync(jsonEncode({'linked': saved.length, 'export_rows': receiptLines.length, 'folders': saved.length}), flush: true);
    log('wrote ${out.path}/export.chobo.zip and expect.json');
    await showBookAndSummary(t, '04');
    endRun('j15');
    expect(failures, isEmpty);
  });
}
