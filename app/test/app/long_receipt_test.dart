// A receipt too long for the model (2026-12-13): the extract's answer is cut at the length limit (core result
// `model.finish_reason: length`), or the prompt does not fit the context (status 4 LIMIT, code `context_full`).
// Either way the code fill runs (the same as the no-AI path: date and registration number where code finds them),
// the result is marked `too_long`, the review says so plainly, and the receipt is never approved in bulk. Only the
// core's own field is read; nothing in the model's answer is judged by the app.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/core/chobo_ffi.dart' show ChoboError;
import 'package:chobomaru/l10n/app_localizations.dart' show lookupAppLocalizations;
import 'package:chobomaru/ui/result_page.dart' show reasonSentences;
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

import 'app_model_test.dart' show Dirs, model;
import 'model_switch_test.dart' show CodeRuntime;

/// The model answers with [finishReason] (an accepted receipt otherwise), or fails with [error].
class LongRuntime extends CodeRuntime {
  LongRuntime({this.finishReason = 'length', this.error});
  final String finishReason;
  final Object? error;

  @override
  Future<(String, int)> extract(List<Object?> lines, Map<String, Object?> opts) async {
    if (opts.containsKey('content')) return super.extract(lines, opts);
    extracts++;
    if (error != null) throw error!;
    final r = jsonDecode(File('test/fixtures/result_accept.json').readAsStringSync()) as Map<String, Object?>;
    (r['model'] as Map)['finish_reason'] = finishReason;
    return (jsonEncode(r), 900);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Dirs d;
  setUp(() => d = Dirs());
  tearDown(() {
    try {
      d.base.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<(AppModel, Processed)> scan(LongRuntime rt) async {
    d.modelFile();
    final m = model(d, rt);
    await m.readSettings();
    await m.init();
    await m.ensureModelLoaded();
    final img = File('${d.base.path}/long.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
    await m.processPaths([img.path]);
    return (m, m.items.single);
  }

  for (final (name, rt) in [
    ('the answer is cut at the length limit (finish_reason length)', () => LongRuntime()),
    ('the prompt does not fit the context (LIMIT context_full)',
        () => LongRuntime(error: ChoboError(4, '{"code":"context_full","message":"prompt over the context","status":4}'))),
  ]) {
    test('$name: the code fill prefills, the result says too long, never approved in bulk', () async {
      final r = rt();
      final (m, it) = await scan(r);
      expect(r.extracts, 1, reason: 'one model call');
      expect(r.codeCalls, hasLength(1), reason: 'then the code fill (no model call)');
      expect(it.status, 'ask');
      expect(it.error, isNull);
      expect(it.result!['too_long'], isTrue);
      expect(it.result!['no_ai'], isTrue, reason: 'the no-AI review: the user completes it');
      expect(it.result!['reasons'], ['too_long']);
      expect(it.result!['date_iso'], '2026-05-28', reason: 'prefilled where code found it');
      expect((it.result!['receipt'] as Map)['registration_number'], 'T1234567890123');
      expect((it.result!['receipt'] as Map)['total'], isNull, reason: 'nothing of the cut answer is kept');
      expect(m.approvable(all: true), isEmpty);
      expect(m.approvable(all: false), isEmpty);
      final saved = jsonDecode(File('${it.datasetDir}/result.json').readAsStringSync()) as Map;
      expect(saved['too_long'], isTrue);
      for (final (lang, text) in [
        ('en', 'This receipt is too long to read fully. Please check and complete it.'),
        ('ja', 'レシートが長すぎて全部は読めませんでした。確認して入力してください。'),
      ]) {
        final l = lookupAppLocalizations(Locale(lang));
        expect(l.reviewTooLong, text);
        expect(reasonSentences(l, it.result!), [text]);
      }
    });
  }

  test('finish_reason stop: the model\'s answer as before (accepted, approvable)', () async {
    final (m, it) = await scan(LongRuntime(finishReason: 'stop'));
    expect(it.status, 'accept');
    expect(it.result!['too_long'], isNull);
    expect(m.approvable(all: false), [it]);
  });

  test('another core error is still an error (not the long-receipt state)', () async {
    final (_, it) = await scan(LongRuntime(error: ChoboError(2, '{"code":"invalid_input","message":"x","status":2}')));
    expect(it.status, 'error');
    expect(it.result?['too_long'], isNull);
  });
}
