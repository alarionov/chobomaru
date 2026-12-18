// The date guard's app side (core docs/llm-runtime.md "Date guard"): scan_date from EXIF or the import
// day, alt_ocr from the data set's Vision pass, meta.json records. Fake runtime and OCR, temp dirs.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/core/model_gate.dart';
import 'package:chobomaru/app/model_files.dart' show codeOnlyResult;
import 'package:chobomaru/screens/scan/exif_gps.dart';
import 'package:chobomaru/screens/scan/scan_history.dart' show readScanFolders;
import 'package:flutter_test/flutter_test.dart';

import 'app_model_test.dart' show Dirs, FakeRuntime, receiptLines;

/// A JPEG whose Exif IFD holds DateTimeOriginal [dto] ("YYYY:MM:DD HH:MM:SS"), little or big endian.
Uint8List exifJpeg(String dto, {bool bigEndian = false}) {
  final e = bigEndian ? Endian.big : Endian.little;
  final tiff = ByteData(64);
  tiff.setUint8(0, bigEndian ? 0x4D : 0x49);
  tiff.setUint8(1, bigEndian ? 0x4D : 0x49);
  tiff.setUint16(2, 42, e);
  tiff.setUint32(4, 8, e);
  // IFD0: one entry, the Exif IFD pointer
  tiff.setUint16(8, 1, e);
  tiff.setUint16(10, 0x8769, e);
  tiff.setUint16(12, 4, e);
  tiff.setUint32(14, 1, e);
  tiff.setUint32(18, 26, e);
  tiff.setUint32(22, 0, e);
  // Exif IFD: DateTimeOriginal, ASCII, 20 bytes at 44
  tiff.setUint16(26, 1, e);
  tiff.setUint16(28, 0x9003, e);
  tiff.setUint16(30, 2, e);
  tiff.setUint32(32, 20, e);
  tiff.setUint32(36, 44, e);
  tiff.setUint32(40, 0, e);
  final t = tiff.buffer.asUint8List();
  t.setRange(44, 63, ascii.encode(dto));
  final app1 = [...ascii.encode('Exif'), 0, 0, ...t];
  final len = app1.length + 2;
  return Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE1, len >> 8, len & 0xFF, ...app1, 0xFF, 0xDA, 0, 4, 1, 2, 0xFF, 0xD9]);
}

const visionLines = [
  {'text': 'フレッシュマートさくら'},
  {'text': '2026/05/26 10:15'},
  {'text': '合計 ¥1,569'},
];

/// A runtime whose result carries the date guard's fields.
class GuardRuntime extends FakeRuntime {
  @override
  Future<(String, int)> extract(List<Object?> lines, Map<String, Object?> opts) async {
    final (text, ms) = await super.extract(lines, opts);
    final r = jsonDecode(text) as Map<String, Object?>;
    return (
      jsonEncode({
        ...r,
        'decision': 'ask',
        'reasons': ['date_flagged'],
        'date_flagged': true,
        'date_reasons': ['weekday_mismatch', 'engines_disagree'],
        'date_max_age_days': 400,
        'alt_date': '2026-05-26',
      }),
      ms
    );
  }
}

AppModel build(Dirs d, FakeRuntime rt, {List<String> engines = const ['ppocr'], bool dataset = true, bool visionFails = false}) => AppModel(gate: ModelGate(), 
      platform: const PlatformDefaults(isIOS: true, isSimulator: false),
      env: AppEnv(
        rootDir: () async => d.root,
        supportDir: () async => d.support,
        startRuntime: () async => rt,
        ocrInit: (_) async => {'ok': true, 'engines': engines},
        ocr: (p, e) async {
          if (e == 'vision' && visionFails) throw StateError('vision failed');
          return {'engine': e, 'lines': e == 'vision' ? visionLines : receiptLines};
        },
        datasetOn: dataset,
      ),
    );

String isoDay(DateTime t) => '${t.year.toString().padLeft(4, '0')}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Dirs d;
  setUp(() => d = Dirs());
  tearDown(() {
    try {
      d.base.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<(AppModel, Processed)> scan(FakeRuntime rt, Uint8List bytes,
      {List<String> engines = const ['ppocr'], bool dataset = true, bool withModel = true, bool visionFails = false}) async {
    if (withModel) d.modelFile();
    final img = File('${d.base.path}/IMG_${bytes.length}.jpg')..writeAsBytesSync(bytes);
    final m = build(d, rt, engines: engines, dataset: dataset, visionFails: visionFails);
    await m.readSettings();
    await m.init();
    if (withModel) await m.ensureModelLoaded();
    await m.processPaths([img.path]);
    return (m, m.items.single);
  }

  Map read(Processed it, String f) => jsonDecode(File('${it.datasetDir}/$f').readAsStringSync()) as Map;

  group('exifDateOriginal', () {
    test('little and big endian; the local wall-clock date as written', () {
      expect(exifDateOriginal(exifJpeg('2026:05:28 23:59:00')), '2026-05-28');
      expect(exifDateOriginal(exifJpeg('2025:12:31 00:00:01', bigEndian: true)), '2025-12-31');
    });
    test('no date: not a JPEG, no Exif, an empty or impossible value', () {
      expect(exifDateOriginal(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47])), isNull);
      expect(exifDateOriginal(Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9])), isNull);
      expect(exifDateOriginal(exifJpeg('0000:00:00 00:00:00')), isNull);
      expect(exifDateOriginal(exifJpeg('2026:02:30 10:00:00')), isNull);
    });
    test('the GPS strip of the data-set copy keeps the date', () {
      final b = exifJpeg('2026:05:28 10:15:00');
      stripGpsExif(b);
      expect(exifDateOriginal(b), '2026-05-28');
    });
  });

  test('EXIF path: scan_date is the photo date, source exif, in the core opts, request.json and meta.json', () async {
    final rt = FakeRuntime();
    final (_, it) = await scan(rt, exifJpeg('2026:05:28 10:15:00'));
    expect(rt.opts.last['scan_date'], '2026-05-28');
    expect(rt.opts.last['scan_date_source'], 'exif');
    expect(rt.opts.last.containsKey('alt_ocr'), isFalse); // Android-like: one engine
    expect(rt.opts.last.containsKey('date_guard'), isFalse); // the core defaults
    final req = read(it, 'request.json')['opts'] as Map;
    expect([req['scan_date'], req['scan_date_source']], ['2026-05-28', 'exif']);
    final meta = read(it, 'meta.json');
    expect([meta['scan_date'], meta['scan_date_source'], meta['alt_ocr_sent'], meta['date_reasons']], ['2026-05-28', 'exif', false, null]);
    expect([meta['saved'], meta['event_id']], [false, null]); // not saved yet
  });

  test('import path: no EXIF date -> the import day (local), source import; also without the data set', () async {
    final before = isoDay(DateTime.now());
    final rt = FakeRuntime();
    final (_, it) = await scan(rt, Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xDA, 0, 4, 1, 2, 0xFF, 0xD9]));
    final after = isoDay(DateTime.now());
    expect(rt.opts.last['scan_date_source'], 'import');
    expect([before, after], contains(rt.opts.last['scan_date']));
    expect(read(it, 'meta.json')['scan_date_source'], 'import');

    final rt2 = FakeRuntime();
    final (_, it2) = await scan(rt2, exifJpeg('2026:04:01 09:00:00'), dataset: false);
    expect(it2.datasetDir, isNull);
    expect([rt2.opts.last['scan_date'], rt2.opts.last['scan_date_source']], ['2026-04-01', 'exif']);
  });

  test('Vision result exists (iOS data set): alt_ocr with its per-box lines; the receipt event lines stay ppocr', () async {
    final rt = FakeRuntime();
    final (_, it) = await scan(rt, exifJpeg('2026:05:28 10:15:00'), engines: ['ppocr', 'vision']);
    // per box with the geometry (the date guard reads the texts; item_suspects compares per item)
    expect(rt.opts.last['alt_ocr'], {
      'engine': 'vision',
      'lines': [
        for (final l in visionLines) {'text': l['text'], if (l['box'] is List) 'box': l['box'], if (l['row'] is int) 'row': l['row']}
      ]
    });
    expect([for (final l in (rt.opts.last['alt_ocr'] as Map)['lines'] as List) (l as Map)['text']], [for (final l in visionLines) l['text']],
        reason: 'the date guard reads the same texts as before');
    // core pass15f: the review's item_suspects gets exactly the alt_ocr the extract was given, also after a relaunch
    expect(it.extractAltOcr, rt.opts.last['alt_ocr']);
    expect((read(it, 'request.json')['opts'] as Map)['alt_ocr'], rt.opts.last['alt_ocr']);
    // reopened after a relaunch (from the data-set folder): the same alt_ocr, read back from request.json
    final again = readScanFolders(d.root);
    String folder(String? p) => p!.split(RegExp(r'[\\/]')).last;
    final all = [...again.restored, ...again.history];
    expect(all, isNotEmpty);
    final back = all.singleWhere((p) => folder(p.datasetDir) == folder(it.datasetDir));
    expect(back.extractAltOcr, rt.opts.last['alt_ocr']);
    // one Vision pass only: its file is the one stored for the data set
    expect(read(it, 'ocr-vision.json')['lines'], hasLength(visionLines.length));
    // the same-receipt key input (receipt event ocr_lines) and the model lines: the main engine only
    expect(it.ocrLines, [for (final l in receiptLines) l['text']]);
    expect(it.modelLines, [for (final l in receiptLines) l['text']]);
    expect(it.ocrLines, isNot(contains('2026/05/26 10:15')));
    expect(read(it, 'request.json')['lines'], [for (final l in receiptLines) l['text']]);
    expect(read(it, 'meta.json')['alt_ocr_sent'], isTrue);
  });

  test('no Vision result: Vision failed, or no data set (no Vision pass) -> no alt_ocr', () async {
    final rt = FakeRuntime();
    final (_, it) = await scan(rt, exifJpeg('2026:05:28 10:15:00'), engines: ['ppocr', 'vision'], visionFails: true);
    expect(rt.opts.last.containsKey('alt_ocr'), isFalse);
    expect(read(it, 'meta.json')['alt_ocr_sent'], isFalse);
    final rt2 = FakeRuntime();
    await scan(rt2, exifJpeg('2026:05:28 10:15:00'), engines: ['ppocr', 'vision'], dataset: false);
    expect(rt2.opts.last.containsKey('alt_ocr'), isFalse);
  });

  test('meta.json records the core date reasons', () async {
    final rt = GuardRuntime();
    final (_, it) = await scan(rt, exifJpeg('2026:05:28 10:15:00'), engines: ['ppocr', 'vision']);
    final meta = read(it, 'meta.json');
    expect(meta['date_reasons'], ['weekday_mismatch', 'engines_disagree']);
    expect(meta['alt_ocr_sent'], isTrue);
    expect(it.result!['alt_date'], '2026-05-26');
  });

  test('no-AI path: the same date opts; the code-only result keeps the date reasons', () async {
    final rt = FakeRuntime();
    final (_, it) = await scan(rt, exifJpeg('2026:05:28 10:15:00'), withModel: false);
    final req = read(it, 'request.json');
    expect(req['no_ai'], isTrue);
    expect([(req['opts'] as Map)['scan_date'], (req['opts'] as Map)['scan_date_source']], ['2026-05-28', 'exif']);
    final r = codeOnlyResult({
      'date_iso': '2026-05-28',
      'date_flagged': true,
      'date_reasons': ['after_scan_date'],
      'date_max_age_days': 400,
      'receipt': {},
    });
    expect([r['date_reasons'], r['date_max_age_days'], r.containsKey('alt_date')], [['after_scan_date'], 400, false]);
    expect(codeOnlyResult({'date_iso': '2026-05-28', 'receipt': {}}).containsKey('date_reasons'), isFalse);
  });
}
