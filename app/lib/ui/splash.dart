// The launch splash: the brand mark with the large and the small name under it (lib/ui/brand.dart), centred on the light theme's surface.
// iOS shows the same picture first, statically (ios/Runner/Base.lproj/LaunchScreen.storyboard, image
// LaunchMark); Flutter's first frame draws the identical picture at the same size and place, holds it on a
// cold start, then fades into the app. Both pictures come from one rendering
// (tool/splash/render_launch_mark_test.dart), so there is no jump between them.
//
// The splash never waits for anything: the core, the book and the model load start in ChoboApp's initState
// exactly as before, and the hold is a fixed timer. A warm resume never shows it (it is built once per
// process). Reduce Motion (MediaQuery.disableAnimations): no fade, the app simply appears.
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/services.dart' show rootBundle;
import 'package:material_ui/material_ui.dart';

import 'brand.dart';

/// The lockup's size in logical points (the LaunchMark image's @1x size; @2x/@3x are 2 and 3 times it).
const Size kLaunchMarkSize = Size(280, 240);

/// The splash is held this long after Flutter's first frame (the native launch screen shows before it).
const Duration kSplashHold = Duration(milliseconds: 900);

/// Then it fades out over this (not under Reduce Motion).
const Duration kSplashFade = Duration(milliseconds: 300);

const String kLaunchMarkAsset = 'assets/splash/launch_mark.png';

/// The asset variant for [dpr] (the Flutter asset layout: 2.0x/ and 3.0x/ beside the 1x file).
String launchMarkVariant(double dpr) => dpr >= 2.5
    ? 'assets/splash/3.0x/launch_mark.png'
    : dpr >= 1.5
        ? 'assets/splash/2.0x/launch_mark.png'
        : kLaunchMarkAsset;

/// Decodes the lockup before runApp, so Flutter's first frame already has it (an Image.asset would paint
/// one empty frame first). Null when it cannot be read: the app then starts without the Flutter splash.
Future<ui.Image?> loadLaunchMark({double? devicePixelRatio}) async {
  try {
    final views = WidgetsBinding.instance.platformDispatcher.views;
    final dpr = devicePixelRatio ?? (views.isEmpty ? 3.0 : views.first.devicePixelRatio);
    final data = await rootBundle.load(launchMarkVariant(dpr));
    final codec = await ui.instantiateImageCodec(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    return (await codec.getNextFrame()).image;
  } catch (e) {
    debugPrint('POC splash image: $e');
    return null;
  }
}

/// The splash picture alone: the light surface, the lockup centred on the whole screen (not the safe
/// area), exactly as the storyboard lays it out.
class SplashView extends StatelessWidget {
  const SplashView({super.key, required this.image});
  final ui.Image image;

  @override
  Widget build(BuildContext context) => ColoredBox(
        key: const ValueKey('splash'),
        color: Theme.of(context).colorScheme.surface,
        child: Center(
          child: Semantics(
            label: Brand.spokenName,
            image: true,
            child: RawImage(image: image, width: kLaunchMarkSize.width, height: kLaunchMarkSize.height, fit: BoxFit.fill, filterQuality: FilterQuality.medium),
          ),
        ),
      );
}

enum _Phase { hold, fade, done }

/// Shows [child] behind the splash on the process's first build: the splash alone for [hold], then (unless
/// Reduce Motion is on) fading out over [fade] with [child] under it. [child] is built only from the fade
/// on, so nothing under the splash can take a tap. With no [image], or once the splash has been shown in
/// this process, it is just [child].
class SplashGate extends StatefulWidget {
  const SplashGate({super.key, required this.image, required this.child, this.hold = kSplashHold, this.fade = kSplashFade});
  final ui.Image? image;
  final Widget child;
  final Duration hold, fade;

  static bool _shown = false;

  /// The splash was shown in this process (a warm resume, or a rebuilt app, does not show it again).
  static bool get shownThisProcess => _shown;

  @visibleForTesting
  static void debugReset() => _shown = false;

  @override
  State<SplashGate> createState() => _SplashGateState();
}

class _SplashGateState extends State<SplashGate> with SingleTickerProviderStateMixin {
  late _Phase phase;
  Timer? _timer;
  late final AnimationController _fade = AnimationController(vsync: this, duration: widget.fade, value: 1);

  @override
  void initState() {
    super.initState();
    if (widget.image == null || SplashGate._shown) {
      phase = _Phase.done;
      return;
    }
    SplashGate._shown = true;
    phase = _Phase.hold;
    _timer = Timer(widget.hold, _holdEnded);
  }

  void _holdEnded() {
    if (!mounted) return;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      setState(() => phase = _Phase.done);
      return;
    }
    setState(() => phase = _Phase.fade);
    _fade.reverse().whenCompleteOrCancel(() {
      if (mounted) setState(() => phase = _Phase.done);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _fade.dispose();
    super.dispose();
  }

  @override
  // one Stack throughout, [child] first: it keeps its state when the splash above it goes away
  Widget build(BuildContext context) => Stack(fit: StackFit.expand, children: [
        if (phase != _Phase.hold) widget.child,
        if (phase == _Phase.hold) SplashView(image: widget.image!),
        if (phase == _Phase.fade) IgnorePointer(child: FadeTransition(opacity: _fade, child: SplashView(image: widget.image!))),
      ]);
}
