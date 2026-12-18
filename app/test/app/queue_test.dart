// Step 2 queue: sequential receipts, appends while busy, cancel (current / queued / stale), not a
// receipt before any model call, review outcomes. AppModel without FFI (fakes of app_model_test.dart).
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/full_disk.dart';
import '../support/wait.dart';
import 'app_model_test.dart' show Dirs, FakeRuntime, model, receiptLines;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Dirs d;
  setUp(() => d = Dirs());
  tearDown(() {
    try {
      d.base.deleteSync(recursive: true);
    } catch (_) {}
  });

  // OCR whose first line is the image's name, so the extract order shows the processing order
  Future<Map<String, Object?>> ocrNamed(String p, String e) async => {
        'engine': e,
        'lines': [{'text': p.split(RegExp(r'[/\\]')).last}, ...receiptLines.skip(1)],
      };

  Future<(AppModel, FakeRuntime)> start({Future<Map<String, Object?>> Function(String, String)? ocr}) async {
    d.modelFile();
    final rt = FakeRuntime();
    final m = model(d, rt, ocr: ocr ?? ocrNamed);
    await m.readSettings();
    await m.init();
    await m.ensureModelLoaded();
    return (m, rt);
  }

  String img(String name) => (File('${d.base.path}/$name')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9])).path;

  Processed item(AppModel m, String name) => m.items.firstWhere((i) => i.imagePath.endsWith(name));

  test('sequential, one model call at a time; adding while busy appends; all land finished', () async {
    final (m, rt) = await start();
    final g = [Completer<void>(), Completer<void>(), Completer<void>()];
    rt.gates = [...g];
    final first = m.processPaths([img('a.jpg'), img('b.jpg')]);
    await until(() => rt.running);
    expect(m.busy, isTrue);
    expect(item(m, 'a.jpg').stage, ProcessStage.understanding);
    expect(item(m, 'b.jpg').stage, ProcessStage.queued);
    // the user keeps shooting: c is appended, nothing else starts
    final second = m.processPaths([img('c.jpg')]);
    await until(() => m.items.length == 3 && m.queued.length == 2);
    expect(rt.extracts, 1);
    expect(m.items.map((i) => i.imagePath.split(RegExp(r'[/\\]')).last), ['c.jpg', 'b.jpg', 'a.jpg']); // newest first
    g[0].complete();
    await until(() => rt.extracts == 2);
    expect(item(m, 'a.jpg').status, 'accept');
    expect(item(m, 'c.jpg').stage, ProcessStage.queued);
    g[1].complete();
    g[2].complete();
    await Future.wait([first, second]);
    await until(() => !m.busy);
    expect(rt.extractOrder, ['a.jpg', 'b.jpg', 'c.jpg']);
    expect(m.items.every((i) => i.finished && i.status == 'accept'), isTrue);
    expect(m.items.map((i) => i.datasetDir).toSet(), hasLength(3)); // identical photos get their own folders
  });

  test('Cancel during the extract: that receipt is Cancelled, the next one continues; Process again', () async {
    final (m, rt) = await start();
    final g = [Completer<void>(), Completer<void>()];
    rt.gates = [...g];
    final all = m.processPaths([img('a.jpg'), img('b.jpg')]);
    await until(() => rt.running);
    m.cancel(); // the Scan tab's Cancel on the current receipt
    expect(rt.cancels, 1);
    g[0].complete(); // the core returns CHOBO_CANCELLED
    await until(() => rt.extracts == 2);
    final a = item(m, 'a.jpg');
    expect(a.status, 'cancelled');
    expect(a.error, isNull);
    expect((jsonDecode(File('${a.datasetDir}/meta.json').readAsStringSync()) as Map)['status'], 'cancelled');
    g[1].complete();
    await all;
    expect(item(m, 'b.jpg').status, 'accept'); // not broken by the cancel
    expect(rt.cancels, 1);
    // Process again: same folder, same place in the list
    final dir = a.datasetDir;
    rt.gates = null;
    await m.retry(a);
    final again = item(m, 'a.jpg');
    expect(identical(again, a), isFalse);
    expect(again.status, 'accept');
    expect(again.datasetDir, dir);
    expect(m.items.indexOf(again), 1);
  });

  test('Cancel of a queued receipt skips it without calling chobo_cancel', () async {
    final (m, rt) = await start();
    final g = Completer<void>();
    rt.gates = [g];
    final all = m.processPaths([img('a.jpg'), img('b.jpg')]);
    await until(() => rt.running);
    m.cancelItem(item(m, 'b.jpg'));
    await until(() => item(m, 'b.jpg').finished);
    expect(item(m, 'b.jpg').status, 'cancelled');
    expect(rt.cancels, 0); // a cancel with nothing of b's running would hit the NEXT request
    g.complete();
    await all;
    expect(item(m, 'a.jpg').status, 'accept');
    expect(rt.extracts, 1);
  });

  test('regression: a stale cancel (after the previous extract ended) never touches the next receipt; no re-run', () async {
    final (m, rt) = await start();
    rt.cancel(); // nothing running: a pass15f core ignores it (never sticky)
    await m.processPaths([img('a.jpg')]);
    expect(item(m, 'a.jpg').status, 'accept');
    expect(rt.extracts, 1, reason: 'run once: the re-send workaround for a sticky CANCELLED is gone');
  });

  test('an extract that comes back CANCELLED without a user cancel is an error of that receipt, never re-sent', () async {
    final (m, rt) = await start();
    final g = Completer<void>();
    rt.gates = [g];
    final all = m.processPaths([img('a.jpg')]);
    await until(() => rt.running);
    rt.cancel(); // a cancel that is not the user's (none of the app's paths sends one): CANCELLED comes back
    g.complete();
    await all;
    expect(item(m, 'a.jpg').status, 'cancelled');
    expect(rt.extracts, 1);
  });

  test('not a receipt: decided after OCR, no model call; result/meta record it; the queue goes on', () async {
    final (m, rt) = await start(
        ocr: (p, e) async => p.endsWith('page.jpg')
            ? {'engine': e, 'lines': [{'text': 'Meeting notes'}, {'text': 'Bring the slides'}]}
            : await ocrNamed(p, e));
    await m.processPaths([img('page.jpg'), img('a.jpg')]);
    final page = item(m, 'page.jpg');
    expect(page.status, 'not_receipt');
    expect(rt.extractOrder, ['a.jpg']); // only the receipt reached the model
    final r = jsonDecode(File('${page.datasetDir}/result.json').readAsStringSync()) as Map;
    expect(r['decision'], 'not_receipt');
    expect((r['not_receipt'] as Map)['reason'], 'too_few_lines');
    expect(File('${page.datasetDir}/request.json').existsSync(), isFalse);
    expect((jsonDecode(File('${page.datasetDir}/meta.json').readAsStringSync()) as Map)['status'], 'not_receipt');
    expect(item(m, 'a.jpg').status, 'accept');
  });

  test('review outcomes: discard writes final.json; retake queues the new photo in its place', () async {
    final (m, rt) = await start();
    await m.processPaths([img('a.jpg'), img('b.jpg')]);
    final a = item(m, 'a.jpg'), b = item(m, 'b.jpg');
    await m.markReviewed(a, 'discarded');
    expect(a.reviewed, 'discarded');
    expect(jsonDecode(File('${a.datasetDir}/final.json').readAsStringSync()), {'discarded': true, 'reason': 'discarded'});
    final at = m.items.indexOf(b);
    await m.retake(b, img('b2.jpg'));
    expect(b.reviewed, 'retaken');
    expect(m.items.contains(b), isFalse);
    expect(m.items[at].imagePath, endsWith('b2.jpg'));
    expect(m.items[at].status, 'accept');
    expect((jsonDecode(File('${b.datasetDir}/final.json').readAsStringSync()) as Map)['reason'], 'retaken');
    expect(rt.extracts, 3);
  });

  test('storage full: every meta.json write fails, yet a cancel and the rest of the queue finish (nothing unhandled)', () async {
    final (m, rt) = await start();
    await withFullDisk(() async {
      final all = m.processPaths([img('a.jpg'), img('b.jpg')]);
      // the first meta.json write already fails: a errors at once, so cancel b while it is still queued
      m.cancelItem(item(m, 'b.jpg'));
      await all;
    });
    // b: cancelled though its meta.json write failed (called unawaited: must not escape)
    expect(item(m, 'b.jpg').status, 'cancelled');
    // a: finished as an error, never left "processing" for ever
    expect(item(m, 'a.jpg').finished, isTrue);
    expect(item(m, 'a.jpg').status, 'error');
    await until(() => !m.busy, what: 'the queue to end');
  });
}
