// Scan history: the receipts processed in earlier sessions, read from their data-set folders (pass-1
// layout and later: `<root>/dataset/<UTC ts>Z-<sha8>/{original.*, ocr-*.json, request.json, result.json,
// model_raw.txt, meta.json, final.json?}`). Nothing is written, nothing is processed again.
// A finished receipt that was never saved nor discarded (result.json with decision accept / ask /
// not_receipt, no final.json) is restored into "To review" as a normal receipt (review screen, Save): an
// app kill or relaunch never strands it. Only saved or discarded ones (final.json) and failed ones are
// read-only history. Folders still queued / processing are the interrupted ones (Scan shows them
// separately); abandoned ones, folders without meta.json and stray files (screenshots, stats.json) are
// skipped.
import 'dart:convert';
import 'dart:io';

import '../../app/app_model.dart' show Processed, ProcessStage;

/// The read-only history only (see [readScanFolders]).
List<Processed> readScanHistory(Directory root, {Set<String> skip = const {}}) => readScanFolders(root, skip: skip).history;

/// Decisions of a finished read that can still be reviewed and saved.
const reviewableDecisions = {'accept', 'ask', 'not_receipt'};

/// The earlier sessions' receipts, each newest first (meta.json processed_at_utc, else the folder name):
/// [restored] = finished, neither saved nor discarded (no final.json): back into "To review";
/// [history] = the rest (saved, discarded, failed): read only. [skip] = folder paths already shown.
({List<Processed> restored, List<Processed> history}) readScanFolders(Directory root, {Set<String> skip = const {}}) {
  final d = Directory('${root.path}/dataset');
  if (!d.existsSync()) return (restored: <Processed>[], history: <Processed>[]);
  final out = <(String, Processed)>[];
  for (final dir in d.listSync(followLinks: false).whereType<Directory>()) {
    if (skip.contains(dir.path)) continue;
    try {
      final it = _read(dir);
      if (it != null) out.add(it);
    } catch (_) {
      continue; // an unreadable folder is not listed
    }
  }
  out.sort((a, b) => b.$1.compareTo(a.$1));
  return (
    restored: [for (final (_, it) in out) if (!it.history) it],
    history: [for (final (_, it) in out) if (it.history) it],
  );
}

Map<String, Object?>? _json(File f) {
  if (!f.existsSync()) return null;
  final j = jsonDecode(f.readAsStringSync());
  return j is Map ? j.cast<String, Object?>() : null;
}

(String, Processed)? _read(Directory dir) {
  final meta = _json(File('${dir.path}/meta.json'));
  if (meta == null) return null;
  final status = '${meta['status'] ?? ''}';
  if (status == 'queued' || status == 'processing' || status == 'abandoned') return null;
  final files = dir.listSync(followLinks: false).whereType<File>().toList();
  String name(File f) => f.uri.pathSegments.last;
  final original = files.where((f) => name(f).startsWith('original.')).firstOrNull;
  if (original == null) return null;
  final result = _json(File('${dir.path}/result.json'));
  // the OCR the model was given (meta.json ocr.engine), else any ocr-*.json
  final engine = (meta['ocr'] as Map?)?['engine'];
  final ocrFile = files.where((f) => name(f) == 'ocr-$engine.json').firstOrNull ??
      files.where((f) => name(f).startsWith('ocr-') && name(f).endsWith('.json')).firstOrNull;
  final t = (meta['timings_ms'] as Map?) ?? const {};
  int ms(String k) => (t[k] as num?)?.toInt() ?? 0;
  final fin = _json(File('${dir.path}/final.json'));
  final decision = result?['decision'];
  final restore = fin == null && result != null && reviewableDecisions.contains(decision);
  final it = Processed(original.path, datasetDir: dir.path, history: !restore)
    ..stage = ProcessStage.done
    ..result = result
    ..ocr = ocrFile == null ? null : _json(ocrFile)
    // the second engine's reading (iOS data set: Vision)
    ..altOcr = engine == 'vision' ? null : _json(File('${dir.path}/ocr-vision.json'))
    // the alt_ocr the extract was given (request.json opts): the review's item_suspects gets the same one
    ..dateOpts = {
      if (((_json(File('${dir.path}/request.json'))?['opts'] as Map?)?['alt_ocr']) case final Map alt) 'alt_ocr': alt.cast<String, Object?>(),
    }
    ..ocrJoinRows = (meta['ocr'] as Map?)?['join_rows'] == true // the line mode it was read with
    ..status = result != null ? '${result['decision'] ?? status}' : (status.isEmpty ? 'error' : status)
    ..error = meta['error'] as String?
    ..ocrMs = ms('ocr')
    ..extractMs = ms('extract')
    ..totalMs = ms('total')
    ..pausedDuringExtract = meta['paused_during_extract'] == true;
  if (it.result == null && it.error == null) it.error = 'no result.json';
  if (fin != null) {
    // saved only when the book took it (added, or kept after the duplicate question); the same receipt
    // again or a declined duplicate is not in the book, and must never be reported as saved
    final sr = fin['store_result'];
    final outcome = sr is Map ? sr['outcome'] : null;
    final inBook = outcome == null || outcome == 'added' || (sr is Map && sr['decision'] == 'keep');
    it.finalState = fin['discarded'] == true ? 'discarded' : (inBook ? 'saved' : 'not_saved');
    final at = fin['confirmed_at'];
    it.finalAt = at is String ? at : null;
  }
  // sort key: 20261211T093000 (processed_at_utc without separators, or the folder name's timestamp)
  final at = meta['processed_at_utc'] is String
      ? (meta['processed_at_utc'] as String).replaceAll(RegExp(r'[-:]'), '')
      : dir.uri.pathSegments.where((s) => s.isNotEmpty).last;
  return (at, it);
}
