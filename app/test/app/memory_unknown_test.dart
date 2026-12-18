// An unknown memory reading (not taken yet at the first frame, or unreadable) is never shown as "this iPhone cannot
// do AI" (Mac paywall journey 2026-12-14: a fresh install showed subscribeBenefitNoAi on a phone that runs the model,
// because the packs build's modelBlock is 'device' while the reading is unknown). Only AppServices.belowMemoryFloor
// (a KNOWN reading below the floor) says so; the download gate stays strict (unknown = no request: see
// test/app/packs/app_model_packs_test.dart). Readers: the locked subscribe screen, the Chat explainer, Scan's card.
import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/app/model_delivery.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/app/subscription/entitlement.dart';
import 'package:chobomaru/app/subscription/subscription_controller.dart';
import 'package:chobomaru/screens/chat/chat_gate.dart';
import 'package:chobomaru/screens/packs/ai_model_explainer.dart';
import 'package:chobomaru/screens/scan/scan_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/fake_subscription_store.dart';
import '../support/shell_fakes.dart';

const en = Locale('en');
const benefit = 'Unlocks the whole app: read receipts with the AI on your iPhone, keep and view your book, and use Chat (Experimental).';
const benefitNoAi = 'AI reading is not available on this iPhone. The subscription lets you keep and view your book, adding entries by hand.';
const tooSmall = 'AI reading needs an iPhone with 6 GB of memory or more. You can still make entries by hand.';

/// The memory reading as a packs-build AppModel reports it: unknown (null) blocks the model ('device') but is not
/// below the floor; known small is both; known large is neither.
class _Mem extends FakeApp {
  _Mem() : super(loaded: false);
  int? physical;
  static const floor = 6000000000;
  void read(int? v) {
    physical = v;
    notifyListeners();
  }

  @override
  bool get belowMemoryFloor => physical != null && physical! < floor;
  @override
  String? get modelBlock => physical == null || belowMemoryFloor ? 'device' : null;
  @override
  bool get modelPresent => false;
}

void main() {
  group('the locked subscribe screen', () {
    Future<SubscriptionController> locked(WidgetTester t, _Mem f) async {
      final c = testController(FakeSubscriptionStore(reading: const StoreReading(state: 'none')));
      await c.start();
      await t.pumpWidget(SubscriptionScope(
          controller: c,
          child: AppScope(services: f, child: ChoboMaterialApp(locale: en, home: HomePage(model: f, imageSource: FakeImageSource(), showChat: false, store: true)))));
      await t.pumpAndSettle();
      return c;
    }

    String text(WidgetTester t) => t.widget<Text>(find.byKey(const ValueKey('subscribe_benefit'))).data!;

    testWidgets('memory unknown: the full benefit, never "not available on this iPhone"', (t) async {
      final f = _Mem();
      final c = await locked(t, f);
      expect(f.modelBlock, 'device', reason: 'the load gate stays closed while unknown');
      expect(text(t), benefit);
      await t.pumpWidget(const SizedBox());
      c.dispose();
    });

    testWidgets('known below the floor: the no-AI sentence', (t) async {
      final f = _Mem()..physical = 4000000000;
      final c = await locked(t, f);
      expect(text(t), benefitNoAi);
      await t.pumpWidget(const SizedBox());
      c.dispose();
    });

    testWidgets('the reading arrives after the first frame: the sentence follows without a restart (large, then a small phone)', (t) async {
      final f = _Mem();
      final c = await locked(t, f);
      f.read(8000000000);
      await t.pump();
      expect(text(t), benefit);
      final g = _Mem();
      await t.pumpWidget(const SizedBox());
      final c2 = await locked(t, g);
      g.read(4000000000);
      await t.pump();
      expect(text(t), benefitNoAi, reason: 'the locked shell is rebuilt when the services notify');
      await t.pumpWidget(const SizedBox());
      c.dispose();
      c2.dispose();
    });
  });

  group('the Chat explainer', () {
    testWidgets('memory unknown: the size sentence, not the too-small one; known small: the too-small one', (t) async {
      for (final (physical, gated) in [(null, false), (4000000000, true)]) {
        final f = _Mem()..physical = physical;
        expect(AiModelExplainer.gated(f, null), gated);
        await t.pumpWidget(AppScope(
            services: f,
            child: ChoboMaterialApp(locale: en, home: ChatGate(deliveryKind: ModelDeliveryKind.bundled, chat: (_) => const SizedBox()))));
        await t.pump();
        expect(find.byKey(const ValueKey('ai_explainer_gated')), gated ? findsOneWidget : findsNothing, reason: '$physical');
        expect(find.text(tooSmall), gated ? findsOneWidget : findsNothing);
      }
    });
  });

  group('Scan', () {
    testWidgets('memory unknown: the no-AI card does not say the phone is too small; known small does', (t) async {
      for (final (physical, small) in [(null, false), (4000000000, true)]) {
        final f = _Mem()..physical = physical;
        await t.pumpWidget(AppScope(services: f, child: ChoboMaterialApp(locale: en, home: ScanScreen(scan: f, source: FakeImageSource()))));
        await t.pumpAndSettle();
        expect(find.text(tooSmall), small ? findsOneWidget : findsNothing, reason: '$physical');
      }
    });
  });
}
