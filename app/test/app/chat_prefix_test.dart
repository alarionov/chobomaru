// The chat prompt prefix apart from "model ready" (iOS simulator finding 2026-12-13: the prefix was built
// from defaultCategories before the book opened, then rebuilt from the book's categories on the next
// launch, 62-73 s on the CPU, and modelLoaded waited for it). Fake runtime and a fake prefix builder that
// keeps a key file like chat_prompt_state.dart's `.key` sidecar.
import 'dart:async';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/build_flags.dart';
import 'package:chobomaru/chat/chat_prompt_state.dart' show PrefixStop, PrefixStopped;
import 'package:chobomaru/chat/chat_tools.dart' show ChatCategory;
import 'package:chobomaru/core/model_gate.dart';
import 'package:chobomaru/store/book_store.dart' show defaultCategories;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/wait.dart';
import 'app_model_test.dart' show Dirs, FakeRuntime, receiptLines;

/// An invented book tree (13 categories; none of the default tree's ids).
final bookCategories = <ChatCategory>[for (var i = 0; i < 13; i++) ('c$i', 'カテゴリ$i')];

/// Imports when the key file matches the categories (and the model did not change), else computes and
/// writes the key: the app-side cache validation of prepareChatPrefix.
class FakeChatPrefix {
  FakeChatPrefix(this.dir);
  final Directory dir;
  final calls = <List<ChatCategory>>[];
  final computed = <List<ChatCategory>>[];

  /// When set, each build waits for it (or for its stop: user work preempts the build).
  Completer<void>? hold;

  /// The builds stopped for user work.
  int stopped = 0;

  File get _key => File('${dir.path}/models/states/chat.state.key');

  Future<String> call(List<ChatCategory> cats, bool modelChanged, PrefixStop stop) async {
    calls.add(cats);
    if (hold != null) await Future.any([hold!.future, stop.whenStopped]);
    if (stop.stopped) {
      stopped++;
      throw PrefixStopped(); // nothing kept (no key written)
    }
    final key = cats.map((c) => '${c.$1}=${c.$2}').join(';');
    if (!modelChanged && _key.existsSync() && _key.readAsStringSync() == key) return 'chat prefix imported';
    computed.add(cats);
    _key
      ..createSync(recursive: true)
      ..writeAsStringSync(key);
    return 'chat prefix computed';
  }
}

/// Records the chobo_memory_pressure levels the app sends.
class PressureRuntime extends FakeRuntime {
  final pressure = <int>[];
  @override
  Future<void> memoryPressure(int level) async => pressure.add(level);
}

class SlowLoadRuntime extends FakeRuntime {
  final loadGate = Completer<void>();
  @override
  Future<int> loadModel(Map<String, Object?> spec) async {
    await loadGate.future;
    return super.loadModel(spec);
  }
}

AppModel chatModel(Dirs d, FakeRuntime rt, FakeChatPrefix prefix,
        {required bool chat, required List<ChatCategory> Function() categories}) =>
    AppModel(
      platform: const PlatformDefaults(isIOS: true, isSimulator: false),
      env: AppEnv(
        rootDir: () async => d.root,
        supportDir: () async => d.support,
        startRuntime: () async => rt,
        ocrInit: (_) async => {'ok': true, 'engines': ['ppocr']},
        ocr: (p, e) async => {'engine': e, 'lines': receiptLines},
        datasetOn: false,
        tempDirs: () async => [Directory('${d.base.path}/no-temp')],
        chat: chat,
        chatCategories: () async => categories(),
        prepareChat: prefix.call,
        chatPrefixDelay: Duration.zero,
      ),
      gate: ModelGate(),
    );

/// A few event-loop turns, before checking that something did NOT happen.
Future<void> settle() async {
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

List<String> modes(FakeRuntime rt) => [for (final p in rt.prepares) '${p['mode']}'];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Dirs d;
  setUp(() => d = Dirs());
  tearDown(() {
    try {
      d.base.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('a build without chat (chat: false): the chat prefix is never built; the model is ready after the extract prefix', () async {
    expect(chatEnabled(store: true), isTrue); // the store build has chat now (kChatInStore); chat: false is kept as a switch
    d.modelFile();
    final rt = FakeRuntime();
    final prefix = FakeChatPrefix(d.root);
    final m = chatModel(d, rt, prefix, chat: false, categories: () => bookCategories);
    await m.readSettings();
    await m.init();
    await m.load();
    expect(m.modelLoaded, isTrue);
    expect(modes(rt), ['extract']);
    m.bookChanged();
    await m.ensureChatReady(); // nothing calls it in this build; even so, no prefix
    await settle();
    expect(prefix.calls, isEmpty);
    expect(m.chatPrefixBuilding, isFalse);
    expect(m.loadInfo, isNot(contains('chat prefix')));
    expect(File('${d.root.path}/models/states/chat.state.key').existsSync(), isFalse);
  });

  test('chat on, fresh install: built once from the book\'s categories (never the defaults); the next launch imports it', () async {
    d.modelFile();
    final prefix = FakeChatPrefix(d.root);
    final rt = FakeRuntime();
    final m = chatModel(d, rt, prefix, chat: true, categories: () => bookCategories);
    await m.readSettings();
    await m.init();
    await m.load();
    await until(() => prefix.calls.length == 1 && !m.chatPrefixBuilding, what: 'first chat prefix');
    expect(prefix.calls, [bookCategories]);
    for (final c in prefix.calls) {
      expect(c, isNot(equals(defaultCategories)));
    }
    expect(m.chatPrefixInfo, 'chat prefix computed');
    expect(m.loadInfo, contains('chat prefix computed'));
    // a save with the same categories (bookChanged) and a chat turn: nothing is rebuilt
    m.bookChanged();
    await settle();
    await m.ensureChatReady();
    expect(prefix.calls, hasLength(1));
    m.dispose();

    // next launch, same model and categories: one import, no compute
    final rt2 = FakeRuntime();
    final m2 = chatModel(d, rt2, prefix, chat: true, categories: () => bookCategories);
    await m2.readSettings();
    await m2.init();
    await m2.load();
    await until(() => prefix.calls.length == 2 && !m2.chatPrefixBuilding, what: 'chat prefix on the next launch');
    expect(prefix.calls, hasLength(2));
    expect(prefix.computed, [bookCategories]); // computed once, on the first launch only
    expect(m2.chatPrefixInfo, 'chat prefix imported');
  });

  test('a category change rebuilds the chat prefix once', () async {
    d.modelFile();
    final prefix = FakeChatPrefix(d.root);
    var cats = bookCategories;
    final m = chatModel(d, FakeRuntime(), prefix, chat: true, categories: () => cats);
    await m.readSettings();
    await m.init();
    await m.load();
    await until(() => prefix.calls.length == 1 && !m.chatPrefixBuilding, what: 'first chat prefix');
    expect(prefix.computed, hasLength(1));
    cats = [...bookCategories, ('new', '新しいカテゴリ')];
    m.bookChanged(); // e.g. a confirmed rule added a category
    m.bookChanged();
    await until(() => prefix.calls.length == 2 && !m.chatPrefixBuilding, what: 'rebuilt chat prefix');
    await m.ensureChatReady();
    expect(prefix.calls, hasLength(2));
    expect(prefix.computed.last, cats);
    // changed where no bookChanged follows: the next chat turn has it rebuilt in the background (once)
    cats = bookCategories;
    await m.ensureChatReady();
    await m.ensureChatReady();
    await until(() => prefix.calls.length == 3 && !m.chatPrefixBuilding, what: 'prefix after a chat turn');
    await settle();
    expect(prefix.calls, hasLength(3));
    expect(prefix.calls.last, bookCategories);
  });

  test('the model is ready (Settings, scan, app status) while the chat prefix is still being built', () async {
    d.modelFile();
    final prefix = FakeChatPrefix(d.root)..hold = Completer<void>();
    final m = chatModel(d, FakeRuntime(), prefix, chat: true, categories: () => bookCategories);
    await m.readSettings();
    await m.init();
    await m.ensureModelLoaded(); // what Scan and Settings wait for
    await until(() => prefix.calls.length == 1, what: 'chat prefix started');
    expect(prefix.calls, hasLength(1)); // started, not finished
    expect(m.modelLoaded, isTrue);
    expect(m.modelLoading, isFalse);
    expect(m.chatPrefixBuilding, isTrue);
    expect(m.chatPreparing, isFalse); // Chat never shows "Getting chat ready…" for the background prefix
    expect(((await m.appStatus())['model'] as Map)['state'], 'loaded');
    await m.ensureChatReady(); // a chat turn never waits for the prefix
    expect(prefix.calls, hasLength(1));
    prefix.hold!.complete();
    await until(() => !m.chatPrefixBuilding, what: 'prefix done');
    expect(prefix.calls, hasLength(1));
  });

  test('a scan that waited for the model load starts before the chat prefix; the prefix follows when the queue is idle', () async {
    d.modelFile();
    final img = File('${d.base.path}/IMG_1.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xDA, 0, 4, 1, 2, 0xFF, 0xD9]);
    final extractGate = Completer<void>();
    final rt = SlowLoadRuntime()..gates = [extractGate];
    final prefix = FakeChatPrefix(d.root);
    final m = chatModel(d, rt, prefix, chat: true, categories: () => bookCategories);
    await m.readSettings();
    await m.init();
    expect(m.modelLoading, isTrue);
    // the Scan tab: wait for the running auto-load, then queue the photo
    final scan = m.ensureModelLoaded().then((_) => m.processPaths([img.path]));
    rt.loadGate.complete();
    await until(() => rt.extracts == 1, what: 'the extract');
    await settle();
    expect(rt.extracts, 1); // the extract is running
    expect(prefix.calls, isEmpty); // the chat prefix waits for the queue
    extractGate.complete();
    await scan;
    await until(() => prefix.calls.length == 1 && !m.chatPrefixBuilding, what: 'chat prefix after the queue');
    expect(prefix.calls, [bookCategories]);
    expect(modes(rt), ['extract']); // the extract prefix at load; the chat prefix through its own builder
  });

  test('(d) a scan started during a chat prefix build runs first (the build is stopped); the prefix is built afterwards', () async {
    d.modelFile();
    final img = File('${d.base.path}/IMG_2.jpg')..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xDA, 0, 4, 1, 2, 0xFF, 0xD9]);
    final rt = FakeRuntime();
    final prefix = FakeChatPrefix(d.root)..hold = Completer<void>(); // a build that would take ~70 s
    final m = chatModel(d, rt, prefix, chat: true, categories: () => bookCategories);
    await m.readSettings();
    await m.init();
    await m.ensureModelLoaded();
    await until(() => prefix.calls.length == 1 && m.modelGate.holder == 'prepare', what: 'prefix build holds the model');
    final sw = Stopwatch()..start();
    await m.processPaths([img.path]); // never waits for the prefix
    expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
    expect(rt.extracts, 1);
    expect(prefix.stopped, 1);
    expect(prefix.computed, isEmpty); // nothing kept from the stopped build
    expect(m.chatPrefixStops, 1);
    prefix.hold = null; // the next build runs through
    await until(() => prefix.computed.length == 1 && !m.chatPrefixBuilding, what: 'prefix rebuilt after the scan');
    expect(prefix.calls, hasLength(2));
    expect(prefix.computed.single, bookCategories);
    expect(m.chatPrefixInfo, 'chat prefix computed');
    expect(m.modelGate.busy, isFalse);
  });

  test('(d) a chat turn during a chat prefix build does not wait: the turn preempts it and runs without it', () async {
    d.modelFile();
    final prefix = FakeChatPrefix(d.root)..hold = Completer<void>();
    final m = chatModel(d, FakeRuntime(), prefix, chat: true, categories: () => bookCategories);
    await m.readSettings();
    await m.init();
    await m.ensureModelLoaded();
    await until(() => m.modelGate.holder == 'prepare', what: 'prefix build holds the model');
    // what ChatController does for a turn: ensureReady, then the model gate
    final sw = Stopwatch()..start();
    await m.ensureChatReady();
    final release = await m.modelGate.acquire('chat');
    expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
    expect(prefix.stopped, 1);
    expect(m.chatPreparing, isFalse); // no "Getting chat ready…"
    await settle();
    expect(prefix.calls, hasLength(1)); // not restarted while the turn holds the model
    prefix.hold = null;
    release();
    await until(() => prefix.computed.length == 1 && !m.chatPrefixBuilding, what: 'prefix rebuilt after the turn');
    expect(prefix.calls, hasLength(2));
  });

  // core pass15g: after chobo_memory_pressure (levels 1-3) every model entry point works again; mode_prepare
  // reloads the model. The interim "no_model from prepare = retry after the next request" is gone: a prepare after
  // memory pressure simply works.
  test('after OS memory warnings (pressure 1, then 3) the chat prefix is prepared again and works', () async {
    d.modelFile();
    final rt = PressureRuntime();
    final prefix = FakeChatPrefix(d.root);
    final m = chatModel(d, rt, prefix, chat: true, categories: () => bookCategories);
    await m.readSettings();
    await m.init();
    await m.ensureModelLoaded();
    await until(() => prefix.computed.length == 1 && !m.chatPrefixBuilding, what: 'the first prefix');
    // two OS memory warnings within 10 s (chobo/sys memoryWarning): chobo_memory_pressure(1), then (3)
    for (var i = 0; i < 2; i++) {
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage('chobo/sys', const StandardMethodCodec().encodeMethodCall(const MethodCall('memoryWarning')), (_) {});
    }
    await until(() => rt.pressure.length == 2, what: 'both warnings handled');
    expect(rt.pressure, [1, 3]);
    expect(m.modelLoaded, isFalse, reason: 'level 3: the core dropped the model');
    await m.ensureModelLoaded();
    await until(() => prefix.calls.length == 2 && !m.chatPrefixBuilding, what: 'the prefix prepared again');
    expect(m.chatPrefixInfo, isNot(contains('fail')));
    expect(m.chatPrefixInfo, anyOf('chat prefix imported', 'chat prefix computed'));
    expect(m.loadInfo, isNot(contains('chat prefix failed')));
  });
}
