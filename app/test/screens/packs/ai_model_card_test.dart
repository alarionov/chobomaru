// The AI model card of a packs build (lib/screens/packs/ai_model_card.dart), en and ja: each state's plain sentence
// and button, Download starting the request, the failure text verbatim with Try again, the ready notice once, the
// memory gate offering no download, the locked Settings wording; the subscribe screen's packs sentence (en, ja) and
// the unchanged memory-gated wording; the diagnostics line with Copy.
import 'dart:async';
import 'dart:io';

import 'package:chobomaru/app/model_files.dart';
import 'package:chobomaru/app/packs/pack_delivery.dart';
import 'package:chobomaru/app/packs/pack_platform.dart';
import 'package:chobomaru/app/packs/pack_verify.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/app/subscription/entitlement.dart';
import 'package:chobomaru/screens/packs/ai_model_card.dart';
import 'package:chobomaru/screens/subscribe/subscribe_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../support/fake_pack_platform.dart';
import '../../support/fake_subscription_store.dart';

const en = Locale('en'), ja = Locale('ja');

void main() {
  late Directory tmp;
  late FakePackPlatform fake;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('chobo_card_');
    fake = FakePackPlatform();
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  PackDelivery delivery({bool memoryOk = true}) => PackDelivery(
        platform: fake,
        memoryOk: () => memoryOk,
        cache: PackVerifyCache(File('${tmp.path}/v.json')),
        stat: (p) => PackFileStat(size: p == fake.modelPath ? kModelBytes : kAdapterBytes, mtime: 1),
      );

  Future<void> pump(WidgetTester t, Widget w, {Locale locale = en}) async {
    await t.pumpWidget(ChoboMaterialApp(locale: locale, home: Scaffold(body: ListView(children: [w]))));
    await t.pump();
  }

  String state(WidgetTester t) => t.widget<Text>(find.byKey(const ValueKey('ai_model_state'))).data!;

  for (final (locale, notDl, failed, verifying) in [
    (
      en,
      'To read receipts with AI, download the AI model (3.2 GB). Wi-Fi is recommended. Meanwhile you can still add entries by hand and use the Book, Summary and Export.',
      'The AI model could not be downloaded.',
      'Checking the AI model…'
    ),
    (ja, 'AIで読み取るには、AIモデル（3.2 GB）をダウンロードします。Wi-Fiでのダウンロードをおすすめします。その間も手入力、家計簿、集計、書き出しは使えます。', 'AIモデルをダウンロードできませんでした。', 'AIモデルを確認しています…'),
  ]) {
    testWidgets('${locale.languageCode}: not downloaded -> Download (one tap starts the request) -> downloading with progress -> checking -> ready', (t) async {
      final d = delivery();
      await d.check();
      await pump(t, AiModelCard(delivery: d), locale: locale);
      expect(state(t), notDl);
      expect(fake.calls, ['status'], reason: 'nothing requested before the tap');
      fake.ensureGate = Completer<void>();
      await t.tap(find.byKey(const ValueKey('ai_model_download')));
      await t.pump();
      expect(fake.calls, contains('ensure:$kModelPackId'));
      fake.push(const PackEvent(kModelPackId, PackEventKind.downloading, done: 1553369136, total: 3106738272));
      await t.pump();
      expect(state(t), locale == en ? 'Downloading the AI model…' : 'AIモデルをダウンロードしています…');
      // one percentage over both packs (RC1.1): half the model, nothing of the add-on yet = 49 %
      expect(t.widget<Text>(find.byKey(const ValueKey('ai_model_percent'))).data, '49%');
      expect(t.widget<Text>(find.byKey(const ValueKey('ai_model_size'))).data, locale == en ? '1.6 GB downloaded' : '1.6 GB ダウンロード済み');
      expect(t.widget<LinearProgressIndicator>(find.byKey(const ValueKey('ai_model_progress'))).value, closeTo(1553369136 / (3106738272 + kAdapterBytes), 1e-9));
      expect(find.byKey(const ValueKey('ai_model_download')), findsNothing);
      fake.push(const PackEvent(kModelPackId, PackEventKind.paused));
      await t.pump();
      expect(find.byKey(const ValueKey('ai_model_paused')), findsOneWidget);
      fake.probeGate = Completer<void>();
      fake.ensureGate!.complete();
      await t.pump();
      await t.pump();
      expect(state(t), verifying);
      fake.probeGate!.complete();
      await t.pump();
      await t.pump();
      expect(d.aiState, AiModelState.ready);
      expect(state(t), locale == en ? 'AI reading is ready.' : 'AIでの読み取りが使えるようになりました。');
    });

    testWidgets('${locale.languageCode}: failed -> the system text verbatim and Try again', (t) async {
      fake.ensureErrors[kModelPackId] = const PackFailure('BAErrorDomain error 302');
      final d = delivery();
      await d.start();
      await pump(t, AiModelCard(delivery: d), locale: locale);
      expect(state(t), failed);
      expect(find.textContaining('BAErrorDomain error 302'), findsOneWidget);
      fake.ensureErrors.clear();
      await t.tap(find.byKey(const ValueKey('ai_model_retry')));
      await t.pump();
      await t.pump();
      expect(d.aiState, AiModelState.ready);
    });
  }

  testWidgets('a failed check: "Delete and download again" (en, ja)', (t) async {
    fake.local.updateAll((_, _) => const PackStatus(PackLocal.available));
    fake.modelSha = 'ff' * 32;
    final d = delivery();
    await d.check();
    await pump(t, AiModelCard(delivery: d));
    expect(state(t), 'The downloaded AI model is not correct. Delete it and download it again.');
    expect(find.text('Delete and download again'), findsOneWidget);
    await pump(t, AiModelCard(delivery: d), locale: ja);
    expect(state(t), 'ダウンロードしたAIモデルが正しくありません。削除してもう一度ダウンロードしてください。');
    expect(find.text('削除して再ダウンロード'), findsOneWidget);
    fake.modelSha = kModelSha256;
    await t.tap(find.byKey(const ValueKey('ai_model_delete_retry')));
    await t.pump();
    await t.pump();
    expect(fake.calls, contains('remove:$kModelPackId'));
    expect(d.aiState, AiModelState.ready);
  });

  testWidgets('memory-gated: the existing sentence, no Download, nothing asked of the system', (t) async {
    final d = delivery(memoryOk: false);
    await d.check();
    await pump(t, AiModelCard(delivery: d));
    expect(state(t), 'AI reading needs an iPhone with 6 GB of memory or more. You can still make entries by hand.');
    expect(find.byKey(const ValueKey('ai_model_download')), findsNothing);
    expect(fake.calls, isEmpty);
  });

  testWidgets('Settings while not subscribed: the download is offered after subscribing (en, ja)', (t) async {
    final d = delivery();
    await d.check();
    await pump(t, AiModelCard(delivery: d, locked: true));
    expect(state(t), 'You can download the AI model after subscribing.');
    expect(find.byKey(const ValueKey('ai_model_download')), findsNothing);
    await pump(t, AiModelCard(delivery: d, locked: true), locale: ja);
    expect(state(t), 'AIモデルは購読後にダウンロードできます。');
  });

  testWidgets('the ready notice: once, in the app; OK dismisses it', (t) async {
    final d = delivery();
    await d.start();
    await pump(t, PackReadyBanner(delivery: d), locale: ja);
    expect(find.text('AIでの読み取りが使えるようになりました。'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('ai_model_ready_ok')));
    await t.pump();
    expect(find.byKey(const ValueKey('ai_model_ready_notice')), findsNothing);
  });

  testWidgets('diagnostics: the line and Copy diagnostics (the clipboard gets the line)', (t) async {
    final d = delivery();
    await d.start();
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (c) async {
      if (c.method == 'Clipboard.setData') copied = (c.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await pump(t, PackDiagnosticsTile(delivery: d));
    expect(find.textContaining('pack-probe 1 | path url | mmap ok'), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('pack_diagnostics_copy')));
    await t.pump();
    expect(copied, d.diag.line());
    expect(find.text('Diagnostics copied.'), findsOneWidget);
  });

  group('subscribe screen in a packs build', () {
    Future<void> sub(WidgetTester t, {required Locale locale, required bool aiReading, required bool packs}) async {
      t.view.physicalSize = const Size(800, 3000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      final c = testController(FakeSubscriptionStore(reading: const StoreReading(state: 'none')));
      await c.start();
      await t.pumpWidget(ChoboMaterialApp(locale: locale, home: SubscribeScreen(controller: c, aiReading: aiReading, packs: packs, onSettings: () {})));
      await t.pumpAndSettle();
      addTearDown(c.dispose);
    }

    String? packsLine(WidgetTester t) {
      final f = find.byKey(const ValueKey('subscribe_packs_download'));
      return f.evaluate().isEmpty ? null : t.widget<Text>(f).data;
    }

    testWidgets('en: says before any purchase that the model downloads after subscribing (3.2 GB, Wi-Fi)', (t) async {
      await sub(t, locale: en, aiReading: true, packs: true);
      expect(packsLine(t),
          'Reading receipts with AI needs the AI model, which you download after subscribing (about 3.2 GB, Wi-Fi recommended). Adding entries by hand works without it.');
      // above the Subscribe button
      expect(t.getTopLeft(find.byKey(const ValueKey('subscribe_packs_download'))).dy, lessThan(t.getTopLeft(find.byKey(const ValueKey('subscribe_buy'))).dy));
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('ja: the same sentence', (t) async {
      await sub(t, locale: ja, aiReading: true, packs: true);
      expect(packsLine(t), 'AIでレシートを読み取るには、購読後にAIモデル（約3.2 GB、Wi-Fi推奨）をダウンロードします。手入力はダウンロードなしで使えます。');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('memory-gated: the wording is unchanged and no download is mentioned (en, ja)', (t) async {
      await sub(t, locale: en, aiReading: false, packs: true);
      expect(packsLine(t), isNull);
      expect(t.widget<Text>(find.byKey(const ValueKey('subscribe_benefit'))).data,
          'AI reading is not available on this iPhone. The subscription lets you keep and view your book, adding entries by hand.');
      await t.pumpWidget(const SizedBox());
      await sub(t, locale: ja, aiReading: false, packs: true);
      expect(packsLine(t), isNull);
      expect(t.widget<Text>(find.byKey(const ValueKey('subscribe_benefit'))).data, 'このiPhoneではAIによる読み取りは使えません。サブスクリプションでは、手入力で家計簿をつけて見られます。');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a bundled build says nothing about a download', (t) async {
      await sub(t, locale: en, aiReading: true, packs: false);
      expect(packsLine(t), isNull);
      await t.pumpWidget(const SizedBox());
    });
  });
}
