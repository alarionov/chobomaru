// The Chat tab without the model (owner 2026-12-13: "keep the chat, put experimental on it"): the explainer (mascot,
// its still under Reduce Motion; the Experimental mark; the plain sentences with the one size figure) and below it
// the SAME download card as Scan (one PackDelivery: one state source), en and ja for absent, downloading, failed,
// memory-gated (no button, no request of any kind) and ready (switches to the chat without a restart); one
// Experimental mark everywhere (no 試験中 left); AiModelCard is built only by Scan, Settings and the explainer.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/model_delivery.dart';
import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/app/packs/pack_delivery.dart';
import 'package:chobomaru/app/packs/pack_platform.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/screens/chat/chat_gate.dart';
import 'package:chobomaru/screens/packs/ai_model_card.dart';
import 'package:chobomaru/screens/scan/scan_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_pack_platform.dart';
import '../../support/shell_fakes.dart';
import '../packs/packs_screens_test.dart' show PackApp;

const en = Locale('en'), ja = Locale('ja');

/// A bundled build on a phone below the memory floor: the model is in the app, the gate blocks it.
class _GatedBundled extends FakeApp {
  @override
  String? get modelBlock => 'device';
  @override
  bool get belowMemoryFloor => true;
  @override
  bool get modelPresent => true;
}

void main() {
  late Directory tmp;
  late FakePackPlatform fake;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('chobo_chat_gate_');
    fake = FakePackPlatform();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<PackApp> app({bool memoryOk = true}) async {
    final a = PackApp(fake, '${tmp.path}/v.json', memoryOk: memoryOk);
    await a.packs.check();
    return a;
  }

  Future<void> chat(WidgetTester t, AppServices a, {Locale locale = en, bool reduceMotion = false, ModelDeliveryKind kind = ModelDeliveryKind.packs}) async {
    t.view.physicalSize = const Size(800, 3000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(AppScope(
        services: a,
        child: ChoboMaterialApp(
            locale: locale,
            home: Builder(
                builder: (c) => MediaQuery(
                    data: MediaQuery.of(c).copyWith(disableAnimations: reduceMotion),
                    child: ChatGate(deliveryKind: kind, chat: (_) => const Scaffold(body: Text('the chat', key: ValueKey('the_chat')))))))));
    await t.pump();
  }

  String text(WidgetTester t, String key) => t.widget<Text>(find.byKey(ValueKey(key))).data!;

  final words = {
    en: (
      title: 'Chat (Experimental)',
      mark: 'Experimental',
      purpose: 'The AI model reads your receipts and answers questions about your own records, right on this iPhone. Nothing leaves the phone.',
      size: 'The AI model is 3.2 GB. Wi-Fi is recommended for the download.',
      note: 'Chat is experimental. It answers questions about your own records only and gives no financial, tax or legal advice. '
          'Answers may be wrong, so check figures in the Book.',
      gated: 'AI reading needs an iPhone with 6 GB of memory or more. You can still make entries by hand.',
      failed: 'The AI model could not be downloaded.',
    ),
    ja: (
      title: 'チャット（試験版）',
      mark: '試験版',
      purpose: 'AIモデルは、このiPhoneの中でレシートを読み取り、あなたの記録についての質問に答えます。データがiPhoneの外に出ることはありません。',
      size: 'AIモデルのサイズは3.2 GBです。ダウンロードにはWi-Fiをおすすめします。',
      note: 'チャットは試験版です。あなた自身の記録についての質問にだけ答え、お金・税金・法律の助言はしません。答えが間違っていることがあるので、金額は家計簿で確かめてください。',
      gated: 'AIでの読み取りには、メモリが6GB以上のiPhoneが必要です。入力は手動でできます。',
      failed: 'AIモデルをダウンロードできませんでした。',
    ),
  };

  for (final locale in [en, ja]) {
    final w = words[locale]!;
    group(locale.languageCode, () {
      testWidgets('absent: the explainer, the mark, the sentences, and the card with Download; nothing asked before the tap', (t) async {
        final a = await app();
        await chat(t, a, locale: locale);
        expect(text(t, 'chat_title'), w.title);
        expect(text(t, 'ai_explainer_experimental'), w.mark);
        expect(text(t, 'ai_explainer_purpose'), w.purpose);
        expect(text(t, 'ai_explainer_size'), w.size);
        expect(text(t, 'ai_explainer_note'), w.note);
        expect(find.byKey(const ValueKey('brand_progress_loop')), findsOneWidget);
        expect(find.byKey(const ValueKey('ai_model_download')), findsOneWidget);
        expect(find.byKey(const ValueKey('the_chat')), findsNothing);
        expect(fake.calls, ['status']);
      });

      testWidgets('downloading: the same progress as Scan; then ready: the chat itself, without a restart', (t) async {
        final a = await app();
        await chat(t, a, locale: locale);
        fake.ensureGate = Completer<void>();
        await t.tap(find.byKey(const ValueKey('ai_model_download')));
        await t.pump();
        fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: 1553369136, total: kModelBytes));
        await t.pump();
        expect(find.byKey(const ValueKey('ai_model_progress')), findsOneWidget);
        expect(text(t, 'ai_model_percent'), '49%'); // one percentage over both packs (RC1.1): half the model, no add-on bytes yet
        expect(find.byKey(const ValueKey('ai_model_keep_open')), findsOneWidget);
        fake.ensureGate!.complete();
        await t.pump();
        await t.pump();
        await t.pump();
        expect(a.packs.aiState, AiModelState.ready);
        expect(find.byKey(const ValueKey('the_chat')), findsOneWidget);
        expect(find.byKey(const ValueKey('ai_explainer')), findsNothing);
      });

      testWidgets('failed: the card\'s failure text and Try again', (t) async {
        fake.ensureErrors[kModelPackId] = const PackFailure('BAErrorDomain error 302');
        final a = await app();
        await a.packs.start();
        await chat(t, a, locale: locale);
        expect(text(t, 'ai_model_state'), w.failed);
        expect(find.byKey(const ValueKey('ai_model_retry')), findsOneWidget);
      });

      testWidgets('memory-gated (packs): the "cannot run" sentence, no button, no request of any kind', (t) async {
        final a = await app(memoryOk: false);
        await chat(t, a, locale: locale);
        expect(text(t, 'ai_explainer_gated'), w.gated);
        expect(find.byKey(const ValueKey('ai_explainer_size')), findsNothing);
        expect(find.byType(AiModelCard), findsNothing);
        expect(find.byType(TextButton), findsNothing);
        expect(find.byType(FilledButton), findsNothing);
        expect(text(t, 'ai_explainer_experimental'), w.mark);
        expect(fake.calls, isEmpty);
      });

      testWidgets('memory-gated (bundled): the same explainer, no button', (t) async {
        await chat(t, _GatedBundled(), locale: locale, kind: ModelDeliveryKind.bundled);
        expect(text(t, 'ai_explainer_gated'), w.gated);
        expect(find.byType(TextButton), findsNothing);
        expect(find.byKey(const ValueKey('the_chat')), findsNothing);
      });
    });
  }

  testWidgets('the mascot is a still under Reduce Motion', (t) async {
    final a = await app();
    await chat(t, a, reduceMotion: true);
    expect(find.byKey(const ValueKey('brand_progress_still')), findsOneWidget);
    expect(find.byKey(const ValueKey('brand_progress_loop')), findsNothing);
  });

  testWidgets('a bundled build with the model: the chat at once', (t) async {
    await chat(t, FakeApp(), kind: ModelDeliveryKind.bundled);
    expect(find.byKey(const ValueKey('the_chat')), findsOneWidget);
  });

  testWidgets('one widget, one state: Scan\'s card and Chat\'s card show the same PackDelivery', (t) async {
    final a = await app();
    await chat(t, a);
    final chatCard = t.widget<AiModelCard>(find.byType(AiModelCard));
    await t.pumpWidget(AppScope(
        services: a,
        child: ChoboMaterialApp(locale: en, home: ScanScreen(scan: a, source: FakeImageSource(), deliveryKind: ModelDeliveryKind.packs))));
    await t.pump();
    final scanCard = t.widget<AiModelCard>(find.byType(AiModelCard));
    expect(identical(chatCard.delivery, scanCard.delivery), isTrue);
    expect(identical(chatCard.delivery, a.packs), isTrue);
  });

  test('AiModelCard is built only by Scan, Settings and the explainer; the gate reads the services state', () {
    final hits = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart') && f.readAsStringSync().contains('AiModelCard(')) f.path.replaceAll(r'\', '/')
    ]..sort();
    expect(hits, [
      'lib/screens/packs/ai_model_card.dart',
      'lib/screens/packs/ai_model_explainer.dart',
      'lib/screens/scan/scan_screen.dart',
      'lib/screens/settings/model_section.dart',
    ]);
    expect(File('lib/screens/chat/chat_gate.dart').readAsStringSync(), contains('s.aiAvailable'));
    expect(File('lib/app/shell.dart').readAsStringSync(), contains('ChatGate(chat:'));
  });

  test('one Experimental mark (試験版 / Experimental) everywhere; no 試験中 left', () {
    for (final lang in ['en', 'ja']) {
      final arb = jsonDecode(File('lib/l10n/app_$lang.arb').readAsStringSync()) as Map<String, Object?>;
      expect(arb['chatTitleExperimental'] as String, contains(arb['chatExperimental'] as String), reason: lang);
      expect(arb['chatExperimentalNote'] as String, contains(lang == 'ja' ? '試験版' : 'experimental'), reason: lang);
      for (final e in arb.entries) {
        if (e.value is String) expect(e.value as String, isNot(contains('試験中')), reason: '$lang ${e.key}');
      }
    }
    final ja = jsonDecode(File('lib/l10n/app_ja.arb').readAsStringSync()) as Map<String, Object?>;
    expect(ja['chatEmptyExperimental'] as String, startsWith('試験版'));
  });
}
