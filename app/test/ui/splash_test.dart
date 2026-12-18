// The launch splash (lib/ui/splash.dart): shown once per process on a cold start and never on a resume,
// held for kSplashHold then faded (no fade under Reduce Motion), never waiting on the model; and the native
// launch screen (LaunchScreen.storyboard + LaunchMark.imageset) is the same picture at the same size on the
// same background, so Flutter's first frame does not jump.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:chobomaru/app/theme.dart';
import 'package:chobomaru/ui/splash.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _app = ValueKey('app');
final _splash = find.byKey(const ValueKey('splash'));

Widget _host(ui.Image? image) => MaterialApp(theme: lightTheme, home: SplashGate(image: image, child: const Scaffold(body: Text('app', key: _app))));

/// PNG width and height from the IHDR chunk.
(int, int) pngSize(Uint8List b) => (ByteData.sublistView(b).getUint32(16), ByteData.sublistView(b).getUint32(20));

void main() {
  late ui.Image image;
  setUp(() async {
    SplashGate.debugReset();
  });
  setUpAll(() async {
    image = await createTestImage(width: 600, height: 720);
  });

  testWidgets('cold start: the splash alone for the hold, then a fade into the app, once', (t) async {
    await t.pumpWidget(_host(image));
    expect(_splash, findsOneWidget);
    expect(find.byKey(_app), findsNothing, reason: 'nothing under the splash can take a tap');
    expect(t.getSize(find.byType(RawImage)), kLaunchMarkSize);
    await t.pump(kSplashHold - const Duration(milliseconds: 1));
    expect(_splash, findsOneWidget);
    expect(find.byKey(_app), findsNothing);
    await t.pump(const Duration(milliseconds: 2));
    await t.pump(kSplashFade ~/ 2);
    // fading: the app is under it, the splash half transparent and not hit-testable
    expect(find.byKey(_app), findsOneWidget);
    expect(_splash, findsOneWidget);
    final fade = t.widget<FadeTransition>(find.ancestor(of: _splash, matching: find.byType(FadeTransition)).first);
    expect(fade.opacity.value, inExclusiveRange(0.2, 0.8));
    await t.pumpAndSettle();
    expect(_splash, findsNothing);
    expect(find.byKey(_app), findsOneWidget);
    expect(SplashGate.shownThisProcess, isTrue);
  });

  test('the hold is about a second, the whole splash under 1.5 s', () {
    expect(kSplashHold.inMilliseconds, inInclusiveRange(800, 1200));
    expect((kSplashHold + kSplashFade).inMilliseconds, lessThanOrEqualTo(1500));
  });

  testWidgets('a warm resume never shows it, nor a rebuilt app in the same process', (t) async {
    await t.pumpWidget(_host(image));
    await t.pump(kSplashHold);
    await t.pumpAndSettle();
    expect(_splash, findsNothing);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(_splash, findsNothing);
    expect(find.byKey(_app), findsOneWidget);
    // the whole tree rebuilt (e.g. the engine re-attaching): still the app at once
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_host(image));
    expect(_splash, findsNothing);
    expect(find.byKey(_app), findsOneWidget);
  });

  testWidgets('the app keeps its state when the splash goes', (t) async {
    final key = GlobalKey<_CounterState>();
    await t.pumpWidget(MaterialApp(home: SplashGate(image: image, child: _Counter(key: key))));
    await t.pump(kSplashHold + const Duration(milliseconds: 1));
    key.currentState!.n = 7;
    await t.pumpAndSettle();
    expect(key.currentState!.n, 7);
  });

  testWidgets('Reduce Motion: no fade, the app simply appears after the hold', (t) async {
    t.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(t.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await t.pumpWidget(_host(image));
    expect(_splash, findsOneWidget);
    await t.pump(kSplashHold);
    await t.pump();
    expect(_splash, findsNothing);
    expect(find.byType(FadeTransition).evaluate().where((e) => find.descendant(of: find.byWidget(e.widget), matching: _splash).evaluate().isNotEmpty), isEmpty);
    expect(find.byKey(_app), findsOneWidget);
  });

  testWidgets('no picture: no splash at all (the journeys, or an unreadable asset)', (t) async {
    await t.pumpWidget(_host(null));
    expect(_splash, findsNothing);
    expect(find.byKey(_app), findsOneWidget);
    expect(SplashGate.shownThisProcess, isFalse);
  });

  testWidgets('the splash does not wait on the model: the hold is a fixed timer, the load starts as before', (t) async {
    // the hold ends on time while something the app waits for never finishes
    final never = Completer<void>().future;
    await t.pumpWidget(MaterialApp(home: SplashGate(image: image, child: FutureBuilder(future: never, builder: (_, _) => const Text('app', key: _app)))));
    await t.pump(kSplashHold);
    await t.pumpAndSettle();
    expect(_splash, findsNothing);
    expect(find.byKey(_app), findsOneWidget);
    // the splash knows nothing of the model, and the shell starts the load in initState, unconditionally
    final splashSrc = File('lib/ui/splash.dart').readAsLinesSync().where((l) => !l.trimLeft().startsWith('//')).join('\n');
    expect(splashSrc.contains("import '../app/"), isFalse);
    expect(RegExp(r'\bmodel\b|AppModel|modelLoaded|loadModel', caseSensitive: false).hasMatch(splashSrc), isFalse);
    final shell = File('lib/app/shell.dart').readAsStringSync();
    expect(RegExp(r'void initState\(\) \{[^}]*model\.init\(\);', dotAll: true).hasMatch(shell), isTrue);
    // main reads only settings and the picture before runApp (no model load awaited)
    final main = File('lib/main.dart').readAsStringSync();
    final beforeRun = main.substring(main.indexOf('Future<void> main()'), main.indexOf('runApp('));
    expect(beforeRun.contains('.init('), isFalse);
    expect(RegExp(r'await (\S+)').allMatches(beforeRun).map((m) => m[1]).toList(), ['model.readSettings();', 'picture;']);
  });

  group('the native launch screen matches the Flutter first frame', () {
    final storyboard = File('ios/Runner/Base.lproj/LaunchScreen.storyboard').readAsStringSync();
    const set = 'ios/Runner/Assets.xcassets/LaunchMark.imageset';

    test('the background is the app theme\'s light surface', () {
      final m = RegExp(r'<color key="backgroundColor" red="([\d.]+)" green="([\d.]+)" blue="([\d.]+)"').firstMatch(storyboard)!;
      final c = lightTheme.colorScheme.surface;
      expect(double.parse(m[1]!), closeTo(c.r, 0.002));
      expect(double.parse(m[2]!), closeTo(c.g, 0.002));
      expect(double.parse(m[3]!), closeTo(c.b, 0.002));
    });

    test('LaunchMark, centred, at the Flutter splash size; the asset sizes agree', () {
      expect(storyboard.contains('image="LaunchMark"'), isTrue);
      expect(storyboard.contains('<constraint firstAttribute="width" constant="${kLaunchMarkSize.width.toInt()}"'), isTrue);
      expect(storyboard.contains('<constraint firstAttribute="height" constant="${kLaunchMarkSize.height.toInt()}"'), isTrue);
      expect(RegExp(r'firstItem="YRO-k0-Ey4" firstAttribute="centerX" secondItem="Ze5-6b-2t3" secondAttribute="centerX"').hasMatch(storyboard), isTrue);
      expect(RegExp(r'firstItem="YRO-k0-Ey4" firstAttribute="centerY" secondItem="Ze5-6b-2t3" secondAttribute="centerY"').hasMatch(storyboard), isTrue);
      for (final (scale, native, flutter) in [
        (1, '$set/LaunchMark.png', kLaunchMarkAsset),
        (2, '$set/LaunchMark@2x.png', launchMarkVariant(2)),
        (3, '$set/LaunchMark@3x.png', launchMarkVariant(3)),
      ]) {
        final a = File(native).readAsBytesSync(), b = File(flutter).readAsBytesSync();
        expect(pngSize(a), ((kLaunchMarkSize.width * scale).toInt(), (kLaunchMarkSize.height * scale).toInt()), reason: native);
        expect(a, b, reason: 'the same pixels for iOS and Flutter at @${scale}x');
      }
      expect(File('$set/Contents.json').readAsStringSync(), allOf(contains('LaunchMark@2x.png'), contains('LaunchMark@3x.png')));
    });
  });
}

class _Counter extends StatefulWidget {
  const _Counter({super.key});
  @override
  State<_Counter> createState() => _CounterState();
}

class _CounterState extends State<_Counter> {
  int n = 0;
  @override
  Widget build(BuildContext context) => Text('$n', key: _app);
}
