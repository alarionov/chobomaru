// Fakes for the shell's screens (Scan, Result, Settings): no FFI, no files.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/core/engine.dart';
import 'package:chobomaru/screens/scan/image_source.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:material_ui/material_ui.dart';

Map<String, Object?> fixture(String name) =>
    (jsonDecode(File('test/fixtures/$name.json').readAsStringSync()) as Map).cast<String, Object?>();

Processed fixtureItem(String name) => Processed('/x/$name.jpg')
  ..stage = ProcessStage.done
  ..ocrMs = 1200
  ..extractMs = 61000
  ..totalMs = 63000
  ..ocr = {'lines': List.filled(30, {'text': 'x'})}
  ..memory = 'footprint 2900 MB, available 1800 MB'
  ..result = fixture(name)
  ..status = '${fixture(name)['decision']}';

class FakeImageSource implements ImageSource {
  FakeImageSource({this.shots = const [], this.chosen = const []});
  final List<String> shots, chosen;
  int captures = 0, chooses = 0;
  @override
  Future<List<String>> capture() async => captures < shots.length ? [shots[captures++]] : const [];
  @override
  Future<List<String>> choose() async {
    chooses++;
    return chosen;
  }
}

/// One fake for AppServices + ScanServices + SettingsServices.
class FakeApp extends AppServices implements ScanServices, SettingsServices {
  FakeApp({this.platform = const PlatformDefaults(isIOS: true, isSimulator: false), bool loaded = true}) : modelLoaded = loaded;

  @override
  final PlatformDefaults platform;
  @override
  bool modelLoaded;
  @override
  bool modelLoading = false;
  @override
  DateTime? modelLoadStarted;
  @override
  final interrupted = <Interrupted>[];
  @override
  final history = <Processed>[];
  final resumed = <Interrupted>[], dismissed = <Interrupted>[];
  @override
  Future<void> resume(Interrupted r) async {
    interrupted.remove(r);
    resumed.add(r);
    notifyListeners();
  }

  @override
  Future<void> dismiss(Interrupted r) async {
    interrupted.remove(r);
    dismissed.add(r);
    notifyListeners();
  }

  @override
  Map<String, Object?> get prefs => settings.toJson();
  @override
  Future<void> setPref(String key, Object? value) async {
    value == null ? settings.values.remove(key) : settings.values[key] = value;
    await saveSettings();
  }
  @override
  bool busy = false;
  @override
  String? scanBlocker;
  @override
  bool gpuFallback = false;
  @override
  final items = <Processed>[];
  final processed = <List<String>>[];
  int loads = 0;
  bool cancelled = false;

  /// processPaths waits for this when set (to look at the progress UI).
  Future<void>? hold;

  @override
  Directory? get root => null;
  @override
  CoreEngine? get engine => null;
  @override
  BookStore? get book => null;
  @override
  String bookStatus = 'book: /root/book/book.sqlite (rows 3, held 0)';
  @override
  bool bookOpenFailed = false;
  @override
  bool get canBackUp => true;
  @override
  final developer = ValueNotifier<bool>(false);
  @override
  final bookRevision = ValueNotifier<int>(0);

  /// ensureModelLoaded waits for this when set (a model load that does not finish).
  Future<void>? loadHold;

  @override
  Future<void> ensureModelLoaded() async {
    loads++;
    if (loadHold != null) {
      modelLoading = true;
      modelLoadStarted = DateTime.now();
      notifyListeners();
      await loadHold;
      modelLoading = false;
      modelLoadStarted = null;
    }
    modelLoaded = true;
    notifyListeners();
  }

  @override
  Future<void> processPaths(List<String> paths) async {
    processed.add(paths);
    final batch = [for (final p in paths) Processed(p)];
    items.insertAll(0, batch.reversed);
    busy = true;
    for (final it in batch) {
      it
        ..stage = ProcessStage.understanding
        ..status = 'model'
        ..watch.start();
      notifyListeners();
      if (hold != null) await hold;
      it
        ..watch.stop()
        ..stage = ProcessStage.done
        ..result = fixture('result_accept')
        ..status = 'accept';
    }
    busy = false;
    notifyListeners();
  }

  @override
  void cancel() => cancelled = true;

  final cancelledItems = <Processed>[], retried = <Processed>[];
  final reviewed = <String, String>{}; // image path -> outcome
  final retaken = <String, String>{}; // old path -> new path
  @override
  void cancelItem(Processed it) {
    cancelled = true;
    cancelledItems.add(it);
    it.cancelRequested = true;
    notifyListeners();
  }

  @override
  Future<void> retry(Processed it) async {
    retried.add(it);
    notifyListeners();
  }

  @override
  Future<void> markReviewed(Processed it, String outcome) async {
    it.reviewed = outcome;
    reviewed[it.imagePath] = outcome;
    notifyListeners();
  }

  @override
  Future<void> retake(Processed it, String newPath) async {
    it.reviewed = 'retaken';
    retaken[it.imagePath] = newPath;
    items.remove(it);
    notifyListeners();
  }

  // settings
  @override
  AppSettings settings = AppSettings();
  int saves = 0;
  @override
  Future<void> saveSettings() async {
    saves++;
    notifyListeners();
  }

  @override
  String get modelPath => '/var/mobile/Containers/Data/Application/…/Documents/models/$modelFileName';
  @override
  bool modelPresent = true;
  @override
  String? adapterInfo;
  @override
  String get extractFormat => chooseExtractFormat(adapterConfigured: adapterInfo != null, adapterApplied: adapterInfo != null, override: settings.extractFormat);
  @override
  String? bookStart;
  @override
  int? get modelSize => modelPresent ? 3106738272 : null;
  @override
  String loadInfo = 'loaded in 5400 ms; extract prefix imported in 300 ms\nn_gpu_layers -1';
  @override
  String? modelSha = '740185b21d22ceb83a11c3aa62ad5842ef32c70f6096d756bbee85a1e4ec34b8';
  @override
  void checkModel() {}
  @override
  String coreInfo = 'core 0.3.0 · spec 0123456789ab';
  @override
  String ocrInfo = 'OCR ready: engines [ppocr, vision], using ppocr';
  @override
  String memInfo = 'footprint 2900 MB, available 1800 MB';
  @override
  final memoryWarnings = <String>[];
  @override
  Future<(String, String)> exportData() async => ('/root/dataset-export.zip', '1.0 MB');
  @override
  Future<String> backupBook() async => '/root/book/backup.sqlite';
  @override
  Future<void> resetBook() async {}
  WipeCounts counts = const WipeCounts(datasetFolders: 12, stats: true, bookRows: 40, bookBackups: 2, queued: 1);
  final wipes = <(bool, bool, bool)>[];
  int exportsFirst = 0;
  @override
  Future<WipeCounts> wipeCounts() async => counts;
  @override
  Future<List<String>> exportFirst() async {
    exportsFirst++;
    return ['dataset-export.zip', 'book-export.sqlite'];
  }

  @override
  Future<int> wipe({required bool dataset, required bool book, required bool exportedFirst}) async {
    wipes.add((dataset, book, exportedFirst));
    return 0;
  }
  @override
  int get effectiveGpuLayers => settings.nGpuLayers ?? ((settings.useGpu ?? platform.gpu) ? -1 : 0);
  @override
  int get effectiveThreads => settings.nThreads ?? platform.threads;
  @override
  int get effectiveCtx => settings.nCtx ?? defaultCtx;
  @override
  int get defaultCtx => platform.ctx;
}
