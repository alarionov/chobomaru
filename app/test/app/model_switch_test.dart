// The model on this phone (2026-12-12): the switch, no-AI mode, Delete model file, Remove add-on, the
// free-space rule, Import from Files, delete-all keeps models/, and Delete for one scan.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/core/model_gate.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/wait.dart';

import 'app_model_test.dart' show Dirs, FakeRuntime, receiptLines;

const _gb = 1000 * 1000 * 1000;

/// FakeRuntime whose code-only extract (opts.content) answers like the core's replay path: the date
/// resolution and a code-found registration number, everything else from the empty answer.
class CodeRuntime extends FakeRuntime {
  final codeCalls = <Map<String, Object?>>[];
  @override
  Future<(String, int)> extract(List<Object?> lines, Map<String, Object?> opts) async {
    if (!opts.containsKey('content')) return super.extract(lines, opts);
    codeCalls.add(opts);
    return (
      jsonEncode({
        'decision': 'ask',
        'reasons': ['check:values_printed'],
        'date': {'resolution': {'date': '2026-05-28'}},
        'date_iso': '2026-05-28',
        'date_flagged': false,
        'receipt': {'merchant': '', 'total': 0, 'items': [], 'adjustments': [], 'registration_number': 'T1234567890123'},
        'registration_number_source': 'code',
        'registration_line': 5,
        'registration_candidates': [
          {'number': 'T1234567890123', 'line': 5, 'anchor': 'T', 'check_digit': true}
        ],
      }),
      0
    );
  }
}

class Env {
  Env(this.d, {this.free});
  final Dirs d;
  int? free;
  final ops = <Map<String, Object?>>[];
  final rows = <Map<String, Object?>>[];

  AppModel model(FakeRuntime rt, {String sha = kModelSha256}) => AppModel(
        platform: const PlatformDefaults(isIOS: true, isSimulator: false),
        gate: ModelGate(), // its own: a failed test must not hold the app's gate
        env: AppEnv(
          rootDir: () async => d.root,
          supportDir: () async => d.support,
          startRuntime: () async => rt,
          ocrInit: (_) async => {'ok': true, 'engines': ['ppocr']},
          ocr: (p, e) async => {'engine': e, 'lines': receiptLines},
          datasetOn: true,
          freeSpace: () async => free,
          closeBook: () async {},
          reopenBook: () async {},
          bookRows: () async => rows.length,
          bookOp: (op) async {
            ops.add(op);
            if (op['op'] == 'delete_row') rows.firstWhere((r) => r['row_id'] == op['row_id'])['state'] = 'deleted';
            if (op['op'] == 'undo') {
              for (final r in rows) {
                if (r['state'] == 'deleted') r['state'] = 'live';
              }
            }
            return {'ok': true};
          },
          bookRowsList: () async => [for (final r in rows) {...r}],
          modelSha256: sha,
        ),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Dirs d;
  late Env env;
  setUp(() {
    d = Dirs();
    env = Env(d, free: 40 * _gb);
  });
  tearDown(() {
    try {
      d.base.deleteSync(recursive: true);
    } catch (_) {}
  });

  File f(String rel) => File('${d.root.path}/$rel');
  void modelFiles() {
    d.modelFile();
    f('models/$modelFileName.sha256.json').writeAsStringSync(jsonEncode({'sha256': 'ab' * 32, 'size': 4, 'mtime': 0}));
    f('models/adapter.gguf').writeAsStringSync('GGUFlora');
    f('models/states/extract.state').createSync(recursive: true);
    f('models/states/chat.state').writeAsStringSync('chat');
  }

  void bookAndDataset() {
    f('book/book.sqlite').createSync(recursive: true);
    f('book/book.sqlite').writeAsStringSync('book');
    f('dataset/20261211T093000Z-0123abcd/meta.json').createSync(recursive: true);
    f('dataset/20261211T093000Z-0123abcd/meta.json').writeAsStringSync(jsonEncode({'status': 'accept'}));
    f('dataset/20261211T093000Z-0123abcd/original.jpg').writeAsBytesSync([1, 2, 3]);
  }

  Future<AppModel> started(FakeRuntime rt, {String sha = kModelSha256}) async {
    final m = env.model(rt, sha: sha);
    await m.readSettings();
    await m.init();
    await m.load();
    return m;
  }

  test('switch off: unloaded, no auto-load at the next start, the file stays; on: loads at once', () async {
    modelFiles();
    final rt = FakeRuntime();
    final m = await started(rt);
    expect(m.modelLoaded, isTrue);
    await m.setModelEnabled(false);
    expect(rt.unloads, 1);
    expect(m.modelLoaded, isFalse);
    expect(m.aiAvailable, isFalse);
    expect(f('models/$modelFileName').existsSync(), isTrue); // the switch never deletes
    expect(jsonDecode(File('${d.support.path}/settings.json').readAsStringSync())['model_enabled'], isFalse);
    await expectLater(m.ensureModelLoaded(), throwsA(isA<ModelUnavailable>().having((e) => e.kind, 'kind', 'off')));

    final rt2 = FakeRuntime();
    final m2 = await started(rt2); // next app start
    expect(rt2.loads, isEmpty);
    expect(m2.modelEnabled, isFalse);
    await m2.setModelEnabled(true);
    await m2.load();
    expect(rt2.loads, hasLength(1));
    expect(m2.modelLoaded, isTrue);
  });

  test('no-AI scan: OCR, then code fills the date and the registration number (no model call); review opens', () async {
    final rt = CodeRuntime();
    final m = await started(rt); // no model on the phone
    expect(m.aiAvailable, isFalse);
    expect(m.scanBlocker, isNull);
    final img = File('${d.base.path}/synth1.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
    await m.processPaths([img.path]);
    final it = m.items.single;
    expect(rt.extracts, 0); // no model call
    expect(rt.codeCalls.single['content'], jsonEncode(kEmptyAnswer));
    expect(rt.loads, isEmpty);
    expect(it.status, 'ask');
    expect(it.result!['no_ai'], isTrue);
    expect(it.result!['date_iso'], '2026-05-28');
    expect((it.result!['receipt'] as Map)['registration_number'], 'T1234567890123');
    expect((it.result!['receipt'] as Map)['total'], isNull); // no code rule: the user types it
    final saved = jsonDecode(File('${it.datasetDir}/result.json').readAsStringSync()) as Map;
    expect(saved['no_ai'], isTrue);
  });

  test('Delete model file: unload first; model, sha cache, add-on and states gone; book and data set stay; logged', () async {
    modelFiles();
    bookAndDataset();
    final rt = FakeRuntime();
    final m = await started(rt);
    final bytes = m.modelFilesBytes;
    await m.deleteModelFiles();
    expect(rt.unloads, 1);
    for (final p in ['models/$modelFileName', 'models/$modelFileName.sha256.json', 'models/adapter.gguf']) {
      expect(f(p).existsSync(), isFalse, reason: p);
    }
    expect(Directory('${d.root.path}/models/states').existsSync(), isFalse);
    expect(Directory('${d.root.path}/models').existsSync(), isTrue);
    expect(f('book/book.sqlite').readAsStringSync(), 'book');
    expect(f('dataset/20261211T093000Z-0123abcd/original.jpg').existsSync(), isTrue);
    expect(m.modelPresent, isFalse);
    expect(m.modelLoaded, isFalse);
    expect(m.modelEnabled, isTrue); // the switch shows off because the file is gone; it comes back with the file
    expect(m.aiAvailable, isFalse);
    final log = jsonDecode(f('reset-log.jsonl').readAsLinesSync().last) as Map;
    expect(log['action'], 'delete_model');
    expect(log['bytes_freed'], bytes);
    expect(log['deleted'], containsAll([modelFileName, 'adapter.gguf', 'states/']));
  });

  test('Delete while a receipt extract runs: the call is cancelled, the receipt gets the code fill, then delete', () async {
    modelFiles();
    final gate = Completer<void>();
    final rt = CodeRuntime()..gates = [gate];
    final m = await started(rt);
    final img = File('${d.base.path}/synth1.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
    final run = m.processPaths([img.path]);
    await until(() => rt.running, what: 'the extract to run');
    final del = m.deleteModelFiles();
    await until(() => rt.cancels == 1, what: 'the delete to cancel the extract');
    gate.complete(); // the core stops between tokens
    await run;
    await del;
    final it = m.items.single;
    expect(it.status, 'ask');
    expect(it.result!['no_ai'], isTrue); // not "cancelled": the code fill took over
    expect(rt.extracts, 1); // the cancelled model call only: no stale-cancel retry
    expect(rt.codeCalls, hasLength(1)); // then the code fill
    expect(f('models/$modelFileName').existsSync(), isFalse);
    expect(rt.unloads, 1);
  });

  test('model back after a delete: auto-load, and the sha256 is computed again (no cache)', () async {
    modelFiles();
    final rt = FakeRuntime();
    final m = await started(rt);
    expect(rt.loads.single['model_sha256'], 'ab' * 32);
    await m.deleteModelFiles();
    d.modelFile(); // pushed again by cable
    await m.recheckModel();
    await m.load();
    expect(rt.loads, hasLength(2));
    expect(rt.loads.last.containsKey('model_sha256'), isFalse); // the core re-verifies
    expect(m.modelLoaded, isTrue);
    expect(jsonDecode(f('models/$modelFileName.sha256.json').readAsStringSync())['sha256'], 'ab' * 32); // from metrics
  });

  test('Remove student add-on: only adapter.gguf (+ its extract state, sha cache); reload re-verifies; fenced', () async {
    modelFiles();
    final rt = FakeRuntime();
    final m = await started(rt);
    expect(rt.loads.single['adapter'], isNotNull);
    expect(m.adapterBytes, 8);
    await m.removeAdapter();
    await m.load();
    expect(f('models/adapter.gguf').existsSync(), isFalse);
    expect(f('models/$modelFileName').existsSync(), isTrue);
    expect(f('models/states/chat.state').existsSync(), isTrue);
    expect(rt.loads.last.containsKey('adapter'), isFalse);
    expect(rt.loads.last.containsKey('model_sha256'), isFalse);
    expect(m.extractFormat, 'fenced');
    expect((jsonDecode(f('reset-log.jsonl').readAsLinesSync().last) as Map)['action'], 'remove_adapter');
  });

  test('Delete all receipts and data keeps models/', () async {
    modelFiles();
    bookAndDataset();
    final m = await started(FakeRuntime());
    await m.wipe(dataset: true, book: true, exportedFirst: false);
    expect(f('dataset/20261211T093000Z-0123abcd/original.jpg').existsSync(), isFalse);
    for (final p in ['models/$modelFileName', 'models/$modelFileName.sha256.json', 'models/adapter.gguf', 'models/states/chat.state']) {
      expect(f(p).existsSync(), isTrue, reason: p);
    }
  });

  test('free space: ok, tight, not enough, unknown; a Files import counts the model twice', () async {
    const need = kModelBytes + kStatesBytes;
    final margin = spaceMargin(kModelBytes);
    expect(margin, kMarginFloorBytes); // 10% of 3.1 GB < 1 GiB
    expect(SpaceCheck.forFetch(free: need + margin + 1).verdict, SpaceVerdict.ok);
    final tight = SpaceCheck.forFetch(free: need + margin - 1);
    expect(tight.verdict, SpaceVerdict.tight);
    expect(tight.left, margin - 1);
    final short = SpaceCheck.forFetch(free: need - 100);
    expect(short.verdict, SpaceVerdict.notEnough);
    expect(short.toFree, 100);
    expect(SpaceCheck.forFetch(free: null).verdict, SpaceVerdict.unknown);
    expect(spaceMargin(20 * _gb), 2 * _gb); // a bigger model: 10%

    final m = await started(FakeRuntime()); // fake space reader
    env.free = 2 * kModelBytes + kStatesBytes + margin + 1;
    expect((await m.spaceFor(const FilesSource())).verdict, SpaceVerdict.ok);
    expect((await m.spaceFor(const CableSource())).verdict, SpaceVerdict.ok);
    env.free = kModelBytes + kStatesBytes + margin + 1; // enough for one copy, not for two
    expect((await m.spaceFor(const FilesSource())).verdict, SpaceVerdict.notEnough);
    expect((await m.spaceFor(const CableSource())).verdict, SpaceVerdict.ok);
    expect(m.freeBytes, env.free);
  });

  test('Import from Files: GGUF check, chunked copy with progress, sha checked, partial removed on failure', () async {
    final src = File('${d.base.path}/pick.gguf')..writeAsBytesSync([...kGgufMagic, ...List.filled(20 * 1024 * 1024, 7)]);
    final sha = sha256.convert(src.readAsBytesSync()).toString();
    final dest = '${d.root.path}/models/$modelFileName';
    Directory('${d.root.path}/models').createSync(recursive: true);
    final steps = <int>[];
    final ok = await importModelFile(src.path, dest, expectedSha: sha, onProgress: (done, total) => steps.add(done));
    expect(ok.end, ImportEnd.done);
    expect(ok.bytes, src.lengthSync());
    expect(steps.length, 3); // 8 + 8 + 4 MiB chunks
    expect(File(dest).lengthSync(), src.lengthSync());
    expect(File('$dest.part').existsSync(), isFalse);
    File(dest).deleteSync();
    final wrong = await importModelFile(src.path, dest, expectedSha: 'cd' * 32);
    expect(wrong.end, ImportEnd.wrongModel);
    expect(File(dest).existsSync() || File('$dest.part').existsSync(), isFalse);
    final notGguf = File('${d.base.path}/x.bin')..writeAsBytesSync([1, 2, 3, 4, 5]);
    expect((await importModelFile(notGguf.path, dest)).end, ImportEnd.notGguf);
    expect(isNoSpace(const FileSystemException('write', 'x', OSError('No space left on device', 28))), isTrue);

    // through AppModel: logged, sha cache written, loads
    final rt = FakeRuntime();
    final m = await started(rt, sha: sha);
    final r = await m.importModel(src.path);
    await m.load();
    expect(r.ok, isTrue);
    expect(m.modelPresent, isTrue);
    expect(rt.loads.single['model_sha256'], sha); // our hash went to the core as the cache (no second hash)
    expect((jsonDecode(f('reset-log.jsonl').readAsLinesSync().last) as Map)['action'], 'import_model');
  });

  test('Delete one scan: folder gone, stats rebuilt, linked book row deleted (delete_row) and undone', () async {
    bookAndDataset();
    f('dataset/20261211T093000Z-0123abcd/final.json').writeAsStringSync(jsonEncode({'event_id': 'r-1', 'store_result': {'event_id': 'r-1'}}));
    env.rows.add({'row_id': 'row-7', 'event_id': 'r-1', 'state': 'live', 'store': 'Shop', 'amount_jpy': 680, 'date': '2026-03-31'});
    final m = await started(FakeRuntime());
    final it = m.history.single;
    final link = await m.scanLink(it);
    expect(link.rowId, 'row-7');
    final r = await m.deleteScan(it, link: link, removeRow: true);
    expect(r.folderDeleted && r.rowDeleted, isTrue);
    expect(Directory('${d.root.path}/dataset/20261211T093000Z-0123abcd').existsSync(), isFalse);
    expect(m.history, isEmpty);
    // the only change is the row delete; the orphan-photos sweep after it only reads (orphan_photos)
    final changes = env.ops.where((o) => o['op'] != 'orphan_photos').toList();
    expect(changes.single['op'], 'delete_row');
    expect(changes.single['row_id'], 'row-7');
    expect((jsonDecode(f('dataset/stats.json').readAsStringSync()) as Map)['count'], 0);
    expect((jsonDecode(f('reset-log.jsonl').readAsLinesSync().last) as Map)['action'], 'delete_scan');
    await m.undoRowDelete();
    expect(env.ops.lastWhere((o) => o['op'] != 'orphan_photos')['op'], 'undo');
    expect(env.rows.single['state'], 'live');
  });

  test('Delete a scan saved as a split receipt: every row of its event goes, one Undo step per row', () async {
    bookAndDataset();
    f('dataset/20261211T093000Z-0123abcd/final.json').writeAsStringSync(jsonEncode({'event_id': 'r-2', 'store_result': {'event_id': 'r-2'}}));
    env.rows.addAll([
      {'row_id': 'r-2-c1', 'event_id': 'r-2', 'state': 'live', 'store': 'Taxi', 'amount_jpy': 530, 'date': '2026-05-29'},
      {'row_id': 'r-2-c2', 'event_id': 'r-2', 'state': 'live', 'store': 'Taxi', 'amount_jpy': 200, 'date': '2026-05-29'},
    ]);
    final m = await started(FakeRuntime());
    final link = await m.scanLink(m.history.single);
    expect(link.allRowIds, ['r-2-c1', 'r-2-c2']);
    expect(link.amount, 730); // the dialog names the receipt's whole amount
    await m.deleteScan(m.history.single, link: link, removeRow: true);
    expect([for (final o in env.ops) if (o['op'] == 'delete_row') o['row_id']], ['r-2-c1', 'r-2-c2']);
    expect(env.rows.every((r) => r['state'] == 'deleted'), isTrue);
    await m.undoRowDelete();
    expect(env.ops.where((o) => o['op'] == 'undo'), hasLength(2));
    expect(env.rows.every((r) => r['state'] == 'live'), isTrue);
  });
}
