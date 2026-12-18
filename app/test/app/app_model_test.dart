// AppModel without FFI: fake runtime, fake OCR, temp dirs.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/model_delivery.dart' show ModelDeliveryKind;
import 'package:chobomaru/core/model_gate.dart';
import 'package:chobomaru/core/chobo_ffi.dart' show ChoboError;
import 'package:chobomaru/screens/scan/exif_gps.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../screens/scan/exif_gps_test.dart' show syntheticJpeg;

class FakeRuntime implements ModelRuntime {
  FakeRuntime({this.failGpu = false});
  final bool failGpu;
  final loads = <Map<String, Object?>>[];
  final prepares = <Map<String, Object?>>[];
  int extracts = 0;
  final opts = <Map<String, Object?>>[];
  @override
  String get version => '{"core":"0.3.0"}';
  @override
  String get specHash => '0123456789abcdef';
  @override
  Future<int> loadModel(Map<String, Object?> spec) async {
    loads.add(spec);
    if (failGpu && spec['n_gpu_layers'] != 0) throw StateError('metal init failed');
    return 1234;
  }

  @override
  Future<String> metrics() async => '{"model_sha256":"${'ab' * 32}"}';
  @override
  Future<int> modePrepare(Map<String, Object?> spec) async {
    prepares.add(spec);
    return 10;
  }

  @override
  Future<int> modeStateExport(String mode, String path) async {
    File(path).writeAsStringSync('state');
    return 5;
  }

  /// When set, each extract waits for the next completer (tests drive the queue step by step).
  List<Completer<void>>? gates;

  /// Core-like chobo_cancel (pass15f): stops the running extract; with nothing running it is ignored (never
  /// reaches the next call).
  bool _cancelFlag = false, _running = false;
  int cancels = 0;

  /// What a cancelled extract fails with (default CHOBO_CANCELLED); a core may answer another error after a cancel.
  Object Function() cancelError = () => ChoboError(7, 'cancelled');

  /// The next gated extract fails with this (no cancel involved).
  Object? failNext;
  final extractOrder = <String>[];

  @override
  Future<(String, int)> extract(List<Object?> lines, Map<String, Object?> opts) async {
    extracts++;
    this.opts.add(opts);
    extractOrder.add('${lines.first}');
    try {
      _running = true;
      if (_cancelFlag) throw ChoboError(7, 'cancelled');
      if (gates != null) {
        final g = gates!.removeAt(0);
        await g.future;
        if (_cancelFlag) throw cancelError();
        final f = failNext;
        failNext = null;
        if (f != null) throw f;
      }
      return (File('test/fixtures/result_accept.json').readAsStringSync(), 900);
    } finally {
      _running = false;
      _cancelFlag = false;
    }
  }

  bool get running => _running;

  @override
  Future<void> memoryPressure(int level) async {}
  int unloads = 0;
  @override
  Future<void> unloadModel() async => unloads++;
  @override
  void cancel() {
    cancels++;
    if (_running) _cancelFlag = true;
  }
}

/// OCR lines that pass the not-a-receipt gate (receipt_gate.dart).
const receiptLines = [
  {'text': 'フレッシュマートさくら'},
  {'text': '2026/05/28 10:15'},
  {'text': '牛乳 ¥248'},
  {'text': '食パン ¥198'},
  {'text': '合計 ¥1,569'},
];

class Dirs {
  Dirs() : base = Directory.systemTemp.createTempSync('chobo_model_');
  final Directory base;
  Directory get root => Directory('${base.path}/root')..createSync(recursive: true);
  Directory get support => Directory('${base.path}/support')..createSync(recursive: true);
  void modelFile() => File('${root.path}/models/$modelFileName')
    ..createSync(recursive: true)
    ..writeAsStringSync('gguf');
}

AppModel model(Dirs d, FakeRuntime rt, {Future<Map<String, Object?>> Function(String, String)? ocr, bool dataset = true, List<Directory>? tempDirs, bool straighten = true}) => AppModel(
      platform: const PlatformDefaults(isIOS: true, isSimulator: false),
      env: AppEnv(
        rootDir: () async => d.root,
        supportDir: () async => d.support,
        startRuntime: () async => rt,
        ocrInit: (_) async => {'ok': true, 'engines': ['ppocr']},
        ocr: ocr ?? (p, e) async => {'engine': e, 'lines': receiptLines},
        datasetOn: dataset,
        tempDirs: () async => tempDirs ?? [Directory('${d.base.path}/no-temp')],
        straighten: straighten,
      ),
      gate: ModelGate(), // its own: a test that fails mid-extract must not leave the app's gate held for the next
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Dirs d;
  setUp(() => d = Dirs());
  tearDown(() {
    try {
      d.base.deleteSync(recursive: true);
    } catch (_) {} // Windows: a file may still be open by a background load
  });

  test('settings.json round trip: version 1, atomic write, unknown keys kept, defaults when absent', () async {
    final f = File('${d.support.path}/settings.json');
    expect((await AppSettings.read(f)).toJson(), {'version': 1});
    final s = AppSettings()
      ..useGpu = false
      ..nThreads = 3
      ..locale = 'ja'
      ..theme = 'dark'
      ..lastTab = 2
      ..developer = true;
    s.values['book_month'] = '2026-12';
    await s.write(f);
    expect(File('${f.path}.tmp').existsSync(), isFalse);
    final j = jsonDecode(f.readAsStringSync()) as Map;
    expect(j, {'version': 1, 'gpu': false, 'n_threads': 3, 'locale': 'ja', 'theme': 'dark', 'last_tab': 2, 'developer': true, 'book_month': '2026-12'});
    final back = await AppSettings.read(f);
    expect([back.useGpu, back.nThreads, back.nCtx, back.locale, back.theme, back.lastTab, back.developer], [false, 3, null, 'ja', 'dark', 2, true]);
    f.writeAsStringSync('{broken');
    expect((await AppSettings.read(f)).locale, 'system');
  });

  test('cold start: persisted settings + model present -> auto-load with exactly those settings and the sha cache', () async {
    d.modelFile();
    await AppSettings({'gpu': true, 'n_threads': 3, 'n_ctx': 2048, 'developer': true}).write(File('${d.support.path}/settings.json'));
    final st = File('${d.root.path}/models/$modelFileName').statSync();
    File('${d.root.path}/models/$modelFileName.sha256.json')
        .writeAsStringSync(jsonEncode({'sha256': 'ab' * 32, 'size': st.size, 'mtime': st.modified.millisecondsSinceEpoch ~/ 1000}));
    final rt = FakeRuntime();
    final m = model(d, rt);
    await m.readSettings();
    expect(m.developer.value, isTrue);
    await m.init();
    await m.load(); // waits for the auto-load started by init
    expect(rt.loads, hasLength(1));
    final spec = rt.loads.single;
    expect(spec['n_gpu_layers'], -1);
    expect(spec['n_threads'], 3);
    expect(spec['n_ctx'], 2048);
    expect(spec['model_sha256'], 'ab' * 32); // no re-hash
    expect(m.modelLoaded, isTrue);
    expect(m.modelLoading, isFalse);
    expect(m.gpuFallback, isFalse);
    expect(rt.prepares.single['mode'], 'extract');
  });

  test('Metal load failure retries once on the CPU and records gpu_fallback', () async {
    d.modelFile();
    final rt = FakeRuntime(failGpu: true);
    final m = model(d, rt);
    await m.readSettings();
    await m.init();
    await m.load();
    expect([for (final l in rt.loads) l['n_gpu_layers']], [-1, 0]);
    expect(m.modelLoaded, isTrue);
    expect(m.gpuFallback, isTrue);
    expect(m.loadSettings['gpu_fallback'], isTrue);
    expect('${m.loadSettings['gpu_error']}', contains('metal init failed'));
  });

  test('no model file: no auto-load; Scan is not blocked (no-AI mode: code fills what it can)', () async {
    final rt = FakeRuntime();
    final m = model(d, rt);
    await m.readSettings();
    await m.init();
    expect(rt.loads, isEmpty);
    expect(m.scanBlocker, isNull);
    expect(m.aiAvailable, isFalse);
    expect(m.modelPresent, isFalse);
  });

  test('the original is in its data-set folder (status queued/processing) before OCR; GPS fields in meta.json', () async {
    d.modelFile();
    final img = File('${d.base.path}/IMG_1.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xDA, 0, 4, 1, 2, 0xFF, 0xD9]);
    final rt = FakeRuntime();
    Map<String, Object?>? metaAtOcr;
    bool? originalAtOcr;
    late AppModel m;
    m = model(d, rt, ocr: (p, e) async {
      final dir = m.items.first.datasetDir!;
      metaAtOcr = jsonDecode(File('$dir/meta.json').readAsStringSync()) as Map<String, Object?>;
      originalAtOcr = File('$dir/original.jpg').existsSync();
      return {'engine': e, 'lines': receiptLines};
    });
    await m.readSettings();
    await m.init();
    await m.ensureModelLoaded();
    await m.processPaths([img.path]);
    expect(originalAtOcr, isTrue);
    expect(metaAtOcr!['status'], 'processing');
    final dir = m.items.single.datasetDir!;
    final meta = jsonDecode(File('$dir/meta.json').readAsStringSync()) as Map;
    expect(meta['status'], 'accept');
    expect(meta['exif_present'], isFalse);
    expect(meta['exif_gps_removed'], isFalse);
    expect(meta['screen_kept_awake'], isTrue);
    expect(meta['paused_during_extract'], isFalse);
    expect((meta['load_settings'] as Map)['n_gpu_layers'], -1);
  });

  // Privacy invariant: GPS is zeroed in the stored original (the data-set copy), never kept on the phone.
  test('the stored original of a photo with GPS has no GPS block (meta says removed)', () async {
    d.modelFile();
    final jpeg = syntheticJpeg(Endian.little);
    expect(stripGpsExif(Uint8List.fromList(jpeg)).gpsFound, isTrue); // the fixture does carry GPS
    final img = File('${d.base.path}/IMG_GPS.jpg')..writeAsBytesSync(jpeg);
    final rt = FakeRuntime();
    final m = model(d, rt);
    await m.readSettings();
    await m.init();
    await m.ensureModelLoaded();
    await m.processPaths([img.path]);
    final dir = m.items.single.datasetDir!;
    final stored = File('$dir/original.jpg').readAsBytesSync();
    expect(stripGpsExif(Uint8List.fromList(stored)).gpsFound, isFalse);
    expect(stored.length, jpeg.length, reason: 'removed in place: the rest of the photo is kept byte for byte');
    final meta = jsonDecode(File('$dir/meta.json').readAsStringSync()) as Map;
    expect([meta['exif_gps_found'], meta['exif_gps_removed']], [true, true]);
  });

  test('interrupted receipt: found at launch, Process re-runs into the same folder, Dismiss -> abandoned', () async {
    d.modelFile();
    for (final (name, status) in [('20261211T010000Z-aaaaaaaa', 'processing'), ('20261211T020000Z-bbbbbbbb', 'queued'), ('20261211T000000Z-cccccccc', 'accept')]) {
      final dir = Directory('${d.root.path}/dataset/$name')..createSync(recursive: true);
      File('${dir.path}/original.jpg').writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
      File('${dir.path}/meta.json').writeAsStringSync(jsonEncode({'status': status, 'source_name': 'IMG_$name.jpg', 'exif_present': true, 'exif_gps_found': true, 'exif_gps_removed': true}));
    }
    final rt = FakeRuntime();
    final m = model(d, rt);
    await m.readSettings();
    await m.init();
    expect(m.interrupted.map((r) => r.folder!.split(RegExp(r'[/\\]')).last), ['20261211T020000Z-bbbbbbbb', '20261211T010000Z-aaaaaaaa']);
    final a = m.interrupted.last;
    await m.ensureModelLoaded();
    await m.resume(a);
    expect(rt.extracts, 1);
    final meta = jsonDecode(File('${a.folder}/meta.json').readAsStringSync()) as Map;
    expect(meta['status'], 'accept');
    expect(meta['exif_gps_removed'], isTrue); // kept from the first run
    expect(File('${a.folder}/result.json').existsSync(), isTrue);
    expect(Directory('${d.root.path}/dataset').listSync().whereType<Directory>(), hasLength(3)); // no new folder
    final b = m.interrupted.single;
    await m.dismiss(b);
    expect((jsonDecode(File('${b.folder}/meta.json').readAsStringSync()) as Map)['status'], 'abandoned');
    expect(m.interrupted, isEmpty);
    // a relaunch finds nothing left
    final m2 = model(d, FakeRuntime());
    await m2.readSettings();
    await m2.init();
    await m2.load();
    expect(m2.interrupted, isEmpty);
  });

  test('without the data set: a queue file in the support dir', () async {
    d.modelFile();
    final q = File('${d.support.path}/pending-receipts.json')..writeAsStringSync(jsonEncode(['/tmp/IMG_9.jpg']));
    final m = model(d, FakeRuntime(), dataset: false);
    await m.readSettings();
    await m.init();
    await m.load();
    expect(m.interrupted.single.imagePath, '/tmp/IMG_9.jpg');
    await m.dismiss(m.interrupted.single);
    expect(q.existsSync(), isFalse);
  });

  group('delete all receipts and data', () {
    late AppModel m;
    late int closes, reopens;
    Future<void> setUpData() async {
      d.modelFile();
      File('${d.root.path}/models/states/extract.state')
        ..createSync(recursive: true)
        ..writeAsStringSync('state');
      for (final n in ['A', 'B']) {
        Directory('${d.root.path}/dataset/$n').createSync(recursive: true);
        File('${d.root.path}/dataset/$n/original.jpg').writeAsBytesSync([1]);
        File('${d.root.path}/dataset/$n/meta.json').writeAsStringSync('{"status":"accept"}');
      }
      File('${d.root.path}/dataset/stats.json').writeAsStringSync('{}');
      for (final f in ['book.sqlite', 'book.sqlite-wal', 'backup-20261201T000000Z.sqlite']) {
        File('${d.root.path}/book/$f')
          ..createSync(recursive: true)
          ..writeAsStringSync('x');
      }
      closes = reopens = 0;
      m = AppModel(gate: ModelGate(), 
        platform: const PlatformDefaults(isIOS: true, isSimulator: false),
        env: AppEnv(
          rootDir: () async => d.root,
          supportDir: () async => d.support,
          startRuntime: () async => FakeRuntime(),
          ocrInit: (_) async => {'engines': ['ppocr']},
          closeBook: () async => closes++,
          reopenBook: () async {
            reopens++;
            File('${d.root.path}/book/book.sqlite').writeAsStringSync('new');
          },
          bookRows: () async => 7,
        ),
      );
      await m.readSettings();
      await m.init();
      await m.load();
    }

    List<String> names(String dir) => Directory(dir).existsSync()
        ? (Directory(dir).listSync().map((e) => e.uri.pathSegments.where((s) => s.isNotEmpty).last).toList()..sort())
        : [];
    Map<String, Object?> lastLog() =>
        jsonDecode(File('${d.root.path}/reset-log.jsonl').readAsLinesSync().last) as Map<String, Object?>;

    test('counts', () async {
      await setUpData();
      final c = await m.wipeCounts();
      expect([c.datasetFolders, c.stats, c.bookRows, c.bookBackups], [2, true, 7, 1]);
    });

    test('only the data set', () async {
      await setUpData();
      final models = names('${d.root.path}/models');
      expect(await m.wipe(dataset: true, book: false, exportedFirst: false), 0);
      expect(names('${d.root.path}/dataset'), ['stats.json']);
      expect(jsonDecode(File('${d.root.path}/dataset/stats.json').readAsStringSync())['count'], 0);
      expect(names('${d.root.path}/book'), ['backup-20261201T000000Z.sqlite', 'book.sqlite', 'book.sqlite-wal']);
      expect(closes, 0);
      expect(names('${d.root.path}/models'), models);
      expect(File('${d.root.path}/models/states/extract.state').readAsStringSync(), 'state');
      expect(lastLog(), containsPair('dataset_folders_deleted', 2));
      expect(lastLog(), containsPair('book_rows_deleted', 0));
    });

    test('a wipe of the data set re-flags the recreated folders excluded from backups (prepareFiles)', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      await setUpData();
      final calls = <String>[];
      final datasetEmptyAtMark = <bool>[];
      final markedNames = <String>{};
      const ch = MethodChannel('chobo/sys');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (c) async {
        calls.add(c.method);
        if (c.method == 'prepareFiles') {
          final ds = Directory('${d.root.path}/dataset');
          datasetEmptyAtMark.add(ds.existsSync() && ds.listSync().isEmpty); // the recreated folder, before stats.json
          markedNames.addAll([for (final n in (c.arguments as Map)['names'] as List) '$n']);
        }
        return null;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null));
      await m.wipe(dataset: true, book: false, exportedFirst: false);
      expect(calls, contains('prepareFiles'));
      expect(datasetEmptyAtMark, contains(isTrue), reason: 'prepareFiles runs after the recreate, not only before the delete');
      expect(markedNames, containsAll(['models', 'dataset', 'book']));
      expect(Directory('${d.root.path}/dataset').existsSync(), isTrue);
    });

    test('only the book', () async {
      await setUpData();
      await m.wipe(dataset: false, book: true, exportedFirst: true);
      expect(names('${d.root.path}/dataset'), ['A', 'B', 'stats.json']);
      expect(names('${d.root.path}/book'), ['book.sqlite']); // reopened new, backups gone
      expect(File('${d.root.path}/book/book.sqlite').readAsStringSync(), 'new');
      expect([closes, reopens], [1, 1]);
      expect(lastLog(), {'utc': lastLog()['utc'], 'dataset_folders_deleted': 0, 'book_rows_deleted': 7, 'book_backups_deleted': 1, 'book_photos_deleted': 0, 'exported_first': true});
    });

    test('both; models and settings untouched; export-first files at root survive', () async {
      await setUpData();
      File('${d.root.path}/dataset-export-20261211T000000Z.zip').writeAsStringSync('zip');
      await m.setPref('theme', 'dark');
      await m.wipe(dataset: true, book: true, exportedFirst: true);
      expect(names('${d.root.path}/dataset'), ['stats.json']);
      expect(names('${d.root.path}/book'), ['book.sqlite']);
      expect(File('${d.root.path}/models/$modelFileName').existsSync(), isTrue);
      expect(File('${d.root.path}/models/states/extract.state').existsSync(), isTrue);
      expect(File('${d.root.path}/dataset-export-20261211T000000Z.zip').existsSync(), isTrue);
      expect((await AppSettings.read(File('${d.support.path}/settings.json'))).theme, 'dark');
      expect(File('${d.root.path}/reset-log.jsonl').readAsLinesSync(), hasLength(1));
    });
  });

  test('bundled: the model AND the add-on load from the app bundle (bare format) with the pinned sha256; no sha cache anywhere', () async {
    // Regression (v7d bundled sim run 1): the add-on was looked up only in Documents/models, so a bundled
    // build loaded the base model alone (adapter null, format fenced); the sha cache was written into the
    // bundle (read-only on a phone: every launch would hash the 3 GB model again).
    final bundle = Directory('${d.base.path}/Runner.app/models')..createSync(recursive: true);
    File('${bundle.path}/$modelFileName').writeAsStringSync('gguf');
    File('${bundle.path}/$adapterFileName').writeAsBytesSync(List.filled(1000, 1));
    final rt = AdapterRuntime();
    final m = AppModel(
      platform: const PlatformDefaults(isIOS: true, isSimulator: false),
      env: AppEnv(
        rootDir: () async => d.root,
        supportDir: () async => d.support,
        startRuntime: () async => rt,
        ocrInit: (_) async => {'ok': true, 'engines': ['ppocr']},
        ocr: (p, e) async => {'engine': e, 'lines': receiptLines},
        tempDirs: () async => [Directory('${d.base.path}/no-temp')],
        deliveryKind: ModelDeliveryKind.bundled,
        bundleExecutable: '${d.base.path}/Runner.app/Runner',
        modelSha256: 'cd' * 32,
        adapterSha256: 'ef' * 32,
      ),
      gate: ModelGate(),
    );
    await m.readSettings();
    await m.init();
    await m.ensureModelLoaded();
    expect(m.modelLoaded, isTrue);
    final spec = rt.loads.single;
    expect(spec['model'], '${bundle.path}/$modelFileName');
    expect(spec['adapter'], '${bundle.path}/$adapterFileName');
    // the pins: the core trusts them and never reads the 3.1 GB file (no size/mtime: no re-hash condition)
    expect(spec['model_sha256'], 'cd' * 32);
    expect(spec['adapter_sha256'], 'ef' * 32);
    expect(spec.containsKey('model_size'), isFalse);
    expect(spec.containsKey('model_mtime'), isFalse);
    expect(spec['state_dir'], '${d.root.path}/models/states'); // Documents, never the bundle
    expect(m.extractFormat, 'bare');
    expect(m.adapterInfo, contains('adapter.gguf'));
    expect(File('${d.root.path}/models/$modelFileName.sha256.json').existsSync(), isFalse); // no sha cache when bundled
    expect(bundle.listSync().map((e) => e.uri.pathSegments.last).toSet(), {modelFileName, adapterFileName}); // nothing written there
  });

  test('bundled: delete, remove add-on and import are no-ops (bundle untouched, no reset-log); no pinned add-on sha: the core hashes it', () async {
    final bundle = Directory('${d.base.path}/Runner.app/models')..createSync(recursive: true);
    File('${bundle.path}/$modelFileName').writeAsStringSync('gguf');
    File('${bundle.path}/$adapterFileName').writeAsBytesSync(List.filled(1000, 1));
    final rt = AdapterRuntime();
    final m = AppModel(
      platform: const PlatformDefaults(isIOS: true, isSimulator: false),
      env: AppEnv(
        rootDir: () async => d.root,
        supportDir: () async => d.support,
        startRuntime: () async => rt,
        ocrInit: (_) async => {'ok': true, 'engines': ['ppocr']},
        ocr: (p, e) async => {'engine': e, 'lines': receiptLines},
        tempDirs: () async => [Directory('${d.base.path}/no-temp')],
        deliveryKind: ModelDeliveryKind.bundled,
        bundleExecutable: '${d.base.path}/Runner.app/Runner',
        adapterSha256: null,
      ),
      gate: ModelGate(),
    );
    await m.readSettings();
    await m.init();
    await m.ensureModelLoaded();
    expect(rt.loads.single.containsKey('adapter_sha256'), isFalse);
    await m.deleteModelFiles();
    await m.removeAdapter();
    final picked = File('${d.base.path}/picked.gguf')..writeAsStringSync('GGUF');
    final r = await m.importModel(picked.path);
    expect(r.ok, isFalse);
    expect(m.modelLoaded, isTrue, reason: 'nothing unloaded');
    expect(rt.unloads, 0);
    expect(bundle.listSync().map((e) => e.uri.pathSegments.last).toSet(), {modelFileName, adapterFileName});
    expect(File('${d.root.path}/reset-log.jsonl').existsSync(), isFalse);
    expect(File('${d.root.path}/models/$modelFileName').existsSync(), isFalse);
  });

  test('old-schema detection matches only old-schema errors; a newer book is never replaced', () {
    // core pass15g refuses a newer book on every open (defer_migration too): that book is the user's, from a newer
    // app; it is kept as it is, never copied aside and replaced by a new book
    expect(AppModel.isSchemaError(StateError('chobo error 2: schema_too_new: database schema 11 is newer')), isFalse);
    expect(AppModel.isSchemaError(ChoboError(2, '{"code":"schema_too_new","message":"database schema 11 is newer than this core (10)"}')), isFalse);
    expect(AppModel.isSchemaError(StateError('chobo error 2: schema_too_old: database schema 2')), isTrue);
    expect(AppModel.isSchemaError(StateError('chobo error 6: no such column: category.parent')), isTrue);
    expect(AppModel.isSchemaError(StateError('chobo error 6: disk I/O error')), isFalse);
    expect(AppModel.isSchemaError(StateError('chobo error 3: unimplemented')), isFalse);
  });

  test('adapter: loaded with the model (extract only); each receipt records adapter + adapter_applied; Developer info', () async {
    d.modelFile();
    File('${d.root.path}/models/$adapterFileName').writeAsBytesSync(List.filled(2000000, 1));
    final rt = AdapterRuntime();
    final m = model(d, rt);
    await m.readSettings();
    await m.init();
    await m.ensureModelLoaded();
    expect(rt.loads.single['adapter'], '${d.root.path}/models/$adapterFileName');
    expect(m.adapterInfo, contains('adapter.gguf (2.0 MB)'));
    expect(m.adapterInfo, contains('extract only'));
    expect(m.adapterInfo, contains('sha256 02d160b2830d3e89'));
    final img = File('${d.base.path}/IMG_2.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
    await m.processPaths([img.path]);
    final meta = jsonDecode(File('${m.items.single.datasetDir}/meta.json').readAsStringSync()) as Map;
    expect(meta['adapter'], 'adapter.gguf');
    expect(meta['adapter_applied'], isTrue);
    expect(meta['adapter_sha256'], startsWith('02d160b2830d3e89'));
    final result = jsonDecode(File('${m.items.single.datasetDir}/result.json').readAsStringSync()) as Map;
    expect([result['adapter'], result['adapter_applied']], ['adapter.gguf', true]);
  });

  test('extract format: bare exactly when an adapter is configured and applied; the override wins', () {
    String f(bool configured, bool applied, String? o) =>
        chooseExtractFormat(adapterConfigured: configured, adapterApplied: applied, override: o);
    // adapter: yes (applied) / no / failed (file there, not in the loaded model)
    expect([f(true, true, null), f(false, false, null), f(true, false, null)], ['bare', 'fenced', 'fenced']);
    expect([f(true, true, 'fenced'), f(false, false, 'fenced'), f(true, false, 'fenced')], ['fenced', 'fenced', 'fenced']);
    expect([f(true, true, 'bare'), f(false, false, 'bare'), f(true, false, 'bare')], ['bare', 'bare', 'bare']);
    expect(f(true, true, 'other'), 'bare'); // an unknown override is auto
    final s = AppSettings({'extract_format': 'nonsense'});
    expect(s.extractFormat, isNull);
    s.extractFormat = 'bare';
    expect(s.toJson(), {'version': 1, 'extract_format': 'bare'});
    s.extractFormat = 'auto';
    expect(s.toJson(), {'version': 1});
  });

  Future<(Map, Map, Map, Map)> runOne(AppModel m, FakeRuntime rt, String name) async {
    await m.readSettings();
    await m.init();
    await m.ensureModelLoaded();
    final img = File('${d.base.path}/$name.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
    await m.processPaths([img.path]);
    Map read(String f) => jsonDecode(File('${m.items.first.datasetDir}/$f').readAsStringSync()) as Map;
    return (read('meta.json'), read('result.json'), (read('request.json')['opts'] as Map), rt.opts.last);
  }

  void adapterFile() => File('${d.root.path}/models/$adapterFileName').writeAsBytesSync(List.filled(1000, 1));

  test('format per receipt: adapter applied -> bare in the core opts, request.json, result.json and meta.json', () async {
    d.modelFile();
    adapterFile();
    final rt = AdapterRuntime();
    final m = model(d, rt);
    final (meta, result, req, opts) = await runOne(m, rt, 'IMG_F1');
    expect([meta['format'], result['format'], req['format'], opts['format']], ['bare', 'bare', 'bare', 'bare']);
    expect(m.items.single.format, 'bare');
  });

  test('format: no adapter -> fenced; adapter that failed to load -> fenced', () async {
    d.modelFile();
    var rt = FakeRuntime();
    var (meta, result, _, opts) = await runOne(model(d, rt), rt, 'IMG_F2');
    expect([meta['format'], result['format'], opts['format']], ['fenced', 'fenced', 'fenced']);
    adapterFile(); // configured, but the core's metrics report no adapter: not applied
    rt = FakeRuntime();
    final m = model(d, rt);
    (meta, result, _, opts) = await runOne(m, rt, 'IMG_F3');
    expect(m.adapterInfo, contains('not in the loaded model'));
    expect([meta['format'], result['format'], opts['format']], ['fenced', 'fenced', 'fenced']);
  });

  test('format: the Developer override (settings.json extract_format) wins both ways and persists', () async {
    d.modelFile();
    adapterFile();
    File('${d.support.path}/settings.json').writeAsStringSync('{"version": 1, "extract_format": "fenced"}');
    var rt = AdapterRuntime();
    var m = model(d, rt);
    var (meta, _, _, opts) = await runOne(m, rt, 'IMG_F4');
    expect([meta['format'], opts['format'], meta['adapter_applied']], ['fenced', 'fenced', true]);
    m.settings.extractFormat = 'bare';
    await m.saveSettings();
    expect(jsonDecode(File('${d.support.path}/settings.json').readAsStringSync()), containsPair('extract_format', 'bare'));
    File('${d.root.path}/models/$adapterFileName').deleteSync(); // base model, forced bare
    rt = AdapterRuntime();
    m = model(d, rt);
    (meta, _, _, opts) = await runOne(m, rt, 'IMG_F5');
    expect([meta['format'], opts['format'], meta['adapter']], ['bare', 'bare', null]);
  });

  test('no adapter: meta records adapter null, adapter_applied false', () async {
    d.modelFile();
    final m = model(d, FakeRuntime());
    await m.readSettings();
    await m.init();
    await m.ensureModelLoaded();
    expect(m.adapterInfo, isNull);
    final img = File('${d.base.path}/IMG_3.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
    await m.processPaths([img.path]);
    final meta = jsonDecode(File('${m.items.single.datasetDir}/meta.json').readAsStringSync()) as Map;
    expect(meta.containsKey('adapter'), isTrue);
    expect(meta['adapter'], isNull);
    expect(meta['adapter_applied'], isFalse);
  });

  test('scan history: pass-1 folders listed newest first, read only; interrupted, abandoned and stray files skipped', () async {
    d.modelFile();
    final ds = Directory('${d.root.path}/dataset')..createSync(recursive: true);
    void folder(String name, String status, {String? decision, String? merchant, bool result = true}) {
      final dir = Directory('${ds.path}/$name')..createSync();
      File('${dir.path}/original.jpg').writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
      File('${dir.path}/ocr-ppocr.json').writeAsStringSync(jsonEncode({'engine': 'ppocr', 'lines': [{'text': 'a'}, {'text': 'b'}]}));
      File('${dir.path}/ocr-vision.json').writeAsStringSync(jsonEncode({'engine': 'vision', 'lines': []}));
      File('${dir.path}/request.json').writeAsStringSync(jsonEncode({'lines': ['a', 'b'], 'opts': {'today': '2026-12-01'}}));
      if (result) {
        File('${dir.path}/result.json').writeAsStringSync(jsonEncode({'decision': decision, 'date_iso': '2026-11-30', 'receipt': {'merchant': merchant, 'total': 980}}));
      }
      File('${dir.path}/model_raw.txt').writeAsStringSync('{}');
      File('${dir.path}/meta.json').writeAsStringSync(jsonEncode({
        'status': status,
        'processed_at_utc': '${name.substring(0, 4)}-${name.substring(4, 6)}-${name.substring(6, 8)}T${name.substring(9, 11)}:${name.substring(11, 13)}:${name.substring(13, 15)}.000Z',
        'ocr': {'engine': 'ppocr'},
        'timings_ms': {'ocr': 1100, 'extract': 52000, 'total': 53500},
      }));
    }

    folder('20261201T090000Z-11111111', 'accept', decision: 'accept', merchant: 'パス1商店');
    // saved (final.json): read-only history; the ask one has none: restored into "To review" (below)
    File('${ds.path}/20261201T090000Z-11111111/final.json').writeAsStringSync(jsonEncode({'discarded': false, 'confirmed_at': '2026-12-01T18:00:00+09:00'}));
    folder('20261203T090000Z-33333333', 'ask', decision: 'ask', merchant: 'テスト店');
    folder('20261202T090000Z-22222222', 'error', result: false);
    folder('20261204T090000Z-44444444', 'processing', result: false); // interrupted: shown as such, not here
    folder('20261205T090000Z-55555555', 'abandoned', result: false);
    File('${ds.path}/IMG_0002.PNG').writeAsBytesSync([1, 2, 3]); // a stray screenshot
    File('${ds.path}/stats.json').writeAsStringSync('{}');
    Directory('${ds.path}/not-a-receipt').createSync(); // no meta.json
    Map<String, String> snapshot() => {
          for (final f in ds.listSync(recursive: true).whereType<File>()) f.path: '${f.lengthSync()}:${f.lastModifiedSync().millisecondsSinceEpoch}'
        };
    final before = snapshot();

    final rt = FakeRuntime();
    final m = model(d, rt);
    await m.readSettings();
    await m.init();
    String name(Processed p) => p.datasetDir!.split(RegExp(r'[/\\]')).last;
    expect(m.history.map(name), ['20261202T090000Z-22222222', '20261201T090000Z-11111111']);
    expect(m.history.last.finalState, 'saved');
    expect(m.interrupted.map((r) => r.folder!.split(RegExp(r'[/\\]')).last), ['20261204T090000Z-44444444']);
    final ask = m.items.single; // finished, never saved nor discarded: back in "To review"
    expect(ask.history, isFalse);
    expect(ask.reviewed, isNull);
    expect(ask.finished, isTrue);
    expect(ask.status, 'ask');
    expect((ask.result!['receipt'] as Map)['merchant'], 'テスト店');
    expect(ask.imagePath, endsWith('original.jpg'));
    expect((ask.ocr!['lines'] as List), hasLength(2)); // the engine the model was given (meta ocr.engine)
    expect([ask.ocrMs, ask.extractMs, ask.totalMs], [1100, 52000, 53500]);
    expect(m.history[0].status, 'error');
    expect(m.history[0].error, isNotNull);
    expect(rt.extracts, 0); // nothing re-processed
    await m.load();
    expect(snapshot(), before); // nothing written into the old folders
  });

  group('OCR join lines by row (Developer)', () {
    final fixture = jsonDecode(File('test/fixtures/ocr_ppocr_synth1.json').readAsStringSync()) as Map<String, Object?>;
    final golden = (jsonDecode(File('test/fixtures/ocr_ppocr_synth1_lines.json').readAsStringSync()) as List).cast<String>();

    Future<(Map, List, Processed)> scan(bool? joinRows, String name) async {
      d.modelFile();
      if (joinRows != null) {
        File('${d.support.path}/settings.json').writeAsStringSync(jsonEncode({'version': 1, 'ocr_join_rows': joinRows}));
      }
      final m = model(d, FakeRuntime(), ocr: (p, e) async => {...fixture, 'engine': e});
      await m.readSettings();
      await m.init();
      await m.ensureModelLoaded();
      final img = File('${d.base.path}/$name.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xD9]);
      await m.processPaths([img.path]);
      final it = m.items.single;
      Map read(String f) => jsonDecode(File('${it.datasetDir}/$f').readAsStringSync()) as Map;
      return (read('meta.json'), read('request.json')['lines'] as List, it);
    }

    test('off (default): request.json lines byte-identical to the phone run; meta records lines mode', () async {
      final (meta, lines, it) = await scan(null, 'IMG_R0');
      expect(lines, golden);
      expect(it.modelLines, golden);
      expect(it.ocrLines, golden);
      expect(meta['ocr'], containsPair('join_rows', false));
      expect(meta['ocr'], containsPair('line_mode', 'lines'));
    });

    test('on: one line per engine row, x order, joined with a space; meta records rows mode', () async {
      final (meta, lines, it) = await scan(true, 'IMG_R1');
      final rows = {for (final l in fixture['lines'] as List) (l as Map)['row']};
      expect(lines, hasLength(rows.length));
      expect(lines.sublist(0, 8), [
        'フレッシュマートさくら',
        '福岡県福岡市博多区1-8-2',
        'TEL 08-8045-1147',
        '登録番号T8192373315738',
        '領収証',
        'R8年05月28日(木)',
        '歯ブラシ ¥198',
        'ボールペン ¥165',
      ]);
      expect(it.modelLines, lines);
      expect(it.ocrLines, golden); // the classifier and the receipt event keep the per-box lines
      expect(meta['ocr'], containsPair('join_rows', true));
      expect(meta['ocr'], containsPair('line_mode', 'rows'));
    });

    test('the switch persists in settings.json (absent when off)', () async {
      final m = model(d, FakeRuntime());
      await m.readSettings();
      expect(m.settings.ocrJoinRows, isFalse);
      m.settings.ocrJoinRows = true;
      await m.saveSettings();
      expect(jsonDecode(File('${d.support.path}/settings.json').readAsStringSync()), containsPair('ocr_join_rows', true));
      final m2 = model(d, FakeRuntime());
      await m2.readSettings();
      expect(m2.settings.ocrJoinRows, isTrue);
      m2.settings.ocrJoinRows = false;
      expect(m2.settings.toJson().containsKey('ocr_join_rows'), isFalse);
    });
  });
}

/// A runtime whose model was loaded with an adapter: extract results carry the core's identity fields.
class AdapterRuntime extends FakeRuntime {
  static const sha = '02d160b2830d3e89aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';
  @override
  Future<String> metrics() async => '{"model_sha256":"${'ab' * 32}","adapter_sha256":"$sha"}';
  @override
  Future<(String, int)> extract(List<Object?> lines, Map<String, Object?> opts) async {
    extracts++;
    this.opts.add(opts);
    final r = jsonDecode(File('test/fixtures/result_accept.json').readAsStringSync()) as Map<String, Object?>;
    final applied = loads.last['adapter'] != null;
    r['adapter'] = applied ? 'adapter.gguf' : null;
    r['adapter_applied'] = applied;
    r['adapter_sha256'] = applied ? sha : null;
    return (jsonEncode(r), 900);
  }
}
