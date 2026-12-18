// The introduction (first launch only; again from Settings > About > Introduction). Calm, plain words:
//  1. a welcome: the mark (or Brand's mascot, lib/ui/brand.dart), one line, one Start button and a small
//     Skip (no feature list);
//  2. "Everything stays on this iPhone";
//  3. the model step, worded by what it does for the user (the size in small print), adaptive through
//     ModelDelivery: not shown when the model is bundled; for documents, "you can add it later in Settings"
//     (Load from file only in developer builds, [developerUi]); for download, progress / pause / resume /
//     cancel, the Wi-Fi and space note, and Load from file as the fallback (this build's download is a
//     stub that says it is not available).
// Screens 2-3 have Skip, "n of total" (counted from screen 2, shown when there are two) and Next; Next on
// the last one ends it. The choices once shown here live in Settings: Receipt photos > Keep receipt photos,
// Model > the model switch.
// Nothing is asked here: no permission, no picker, no camera. "Onboarding done" is the settings.json key
// [kOnboardingDoneKey].
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_model.dart' show SettingsServices;
import '../../app/app_scope.dart';
import '../../app/build_flags.dart';
import '../../app/model_delivery.dart';
import '../../app/model_files.dart';
import '../../l10n/app_localizations.dart';
import '../settings/model_section.dart' show ModelSection, SpaceTip;
import '../../app/plain_error.dart';
import '../../ui/brand.dart';

const kOnboardingDoneKey = 'onboarding_done';

bool onboardingDone(AppServices s) => s.prefs[kOnboardingDoneKey] == true;

/// The screens shown, in order.
enum OnboardingStep { welcome, privacy, model }

List<OnboardingStep> onboardingSteps(ModelDelivery delivery) =>
    [OnboardingStep.welcome, OnboardingStep.privacy, if (delivery.showsOnboardingStep) OnboardingStep.model];

/// Brand's mascot for the welcome, or null.
Mascot? get brandMascot => Brand.mascot;

/// The delivery for whatever [s] is (AppModel: the build's kind; a fake without model files: documents
/// without import).
ModelDelivery deliveryFor(Object s, {ModelDeliveryKind kind = kModelDeliveryKind}) {
  final path = s is SettingsServices ? s.modelPath : '';
  if (s is ModelFileServices) return modelDeliveryFor(s, kind: kind, modelPath: path);
  return DocumentsDelivery(
      present: () => s is AppServices && s.modelPresent, importer: (p, {onProgress, cancel}) async => const ImportResult(ImportEnd.failed));
}

/// Shows [child] once the introduction is done (or when [enabled] is false); the introduction otherwise.
class OnboardingGate extends StatefulWidget {
  const OnboardingGate(
      {super.key, required this.services, required this.child, this.delivery, this.enabled = kOnboarding, this.onImport, this.developer, this.mascot});
  final AppServices services;
  final Widget child;
  final ModelDelivery? delivery;
  final bool enabled;

  /// Opens Load from file (the app: Settings' Get the model page); null: no such button.
  final void Function(BuildContext context)? onImport;

  /// A developer build (the Load from file button shows); null: [developerUi].
  final bool? developer;

  /// The welcome's mascot; null: [brandMascot].
  final Mascot? mascot;
  @override
  State<OnboardingGate> createState() => _OnboardingGateState();
}

class _OnboardingGateState extends State<OnboardingGate> {
  late bool done = !widget.enabled || onboardingDone(widget.services);
  late final ModelDelivery delivery = widget.delivery ?? deliveryFor(widget.services);

  @override
  Widget build(BuildContext context) => done
      ? widget.child
      : OnboardingFlow(
          services: widget.services,
          delivery: delivery,
          onImport: widget.onImport,
          developer: widget.developer,
          mascot: widget.mascot,
          onDone: () {
            unawaited(widget.services.setPref(kOnboardingDoneKey, true).catchError((Object e) => debugPrint('POC onboarding pref: $e'))); // shown again next time at worst
            setState(() => done = true);
          },
        );
}

class OnboardingFlow extends StatefulWidget {
  const OnboardingFlow(
      {super.key, required this.services, required this.delivery, required this.onDone, this.onImport, this.developer, this.mascot});
  final Object services;
  final ModelDelivery delivery;
  final VoidCallback onDone;
  final void Function(BuildContext context)? onImport;
  final bool? developer;
  final Mascot? mascot;
  @override
  State<OnboardingFlow> createState() => OnboardingFlowState();
}

class OnboardingFlowState extends State<OnboardingFlow> {
  int page = 0;
  late final steps = onboardingSteps(widget.delivery);

  void _next() => page + 1 < steps.length ? setState(() => page++) : widget.onDone();

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final counted = steps.length - 1; // the screens after the welcome
    if (steps[page] == OnboardingStep.welcome) return _Welcome(onStart: _next, onSkip: widget.onDone, mascot: widget.mascot ?? brandMascot);
    return Scaffold(
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 16),
              child: switch (steps[page]) {
                OnboardingStep.welcome || OnboardingStep.privacy => const _PrivacyStep(),
                OnboardingStep.model => ModelStep(
                    delivery: widget.delivery,
                    onImport: widget.onImport,
                    developer: widget.developer ?? developerUi(),
                    onModelSettings: modelSettingsOpener(widget.services)),
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            // at the largest text sizes the buttons' labels wrap (each button may take a third of the bar)
            child: Row(children: [
              Flexible(
                  child: TextButton(
                      key: const ValueKey('onboarding_skip'), onPressed: widget.onDone, child: Text(l.onboardingSkip, textAlign: TextAlign.center))),
              Expanded(
                child: Text(counted < 2 ? '' : l.onboardingStep(page, counted),
                    key: const ValueKey('onboarding_step'), textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
              ),
              Flexible(
                child: FilledButton(
                  key: const ValueKey('onboarding_next'),
                  onPressed: _next,
                  child: Text(l.onboardingNext, textAlign: TextAlign.center),
                ),
              ),
            ]),
          ),
        ]),
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.icon, this.text, {super.key});
  final IconData icon;
  final String text;
  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 48, color: Theme.of(context).colorScheme.primary),
        const SizedBox(height: 16),
        Text(text, style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 12),
      ]);
}

/// Screen 1: the mark, one line, Start, and a small Skip.
class _Welcome extends StatelessWidget {
  const _Welcome({required this.onStart, required this.onSkip, this.mascot});
  final VoidCallback onStart, onSkip;
  final Mascot? mascot;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Scaffold(
      key: const ValueKey('onboarding_welcome'),
      body: SafeArea(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, box) => SingleChildScrollView(
                padding: const EdgeInsets.symmetric(horizontal: 32),
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: box.maxHeight),
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    const SizedBox(height: 24),
                    if (mascot case final m?) BrandMascot(mascot: m) else const BrandMark(height: 96),
                    const SizedBox(height: 32),
                    Text(l.onboardingWelcomeLine,
                        key: const ValueKey('onboarding_welcome_line'), textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 24),
                  ]),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 8, 32, 8),
            child: FilledButton(
              key: const ValueKey('onboarding_next'),
              onPressed: onStart,
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
              child: Text(l.onboardingStart, textAlign: TextAlign.center),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Center(
              child: TextButton(
                key: const ValueKey('onboarding_skip'),
                onPressed: onSkip,
                style: TextButton.styleFrom(foregroundColor: theme.colorScheme.onSurfaceVariant, textStyle: theme.textTheme.bodyMedium),
                child: Text(l.onboardingSkip, textAlign: TextAlign.center),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}

/// Screen 2: everything stays on this iPhone.
class _PrivacyStep extends StatelessWidget {
  const _PrivacyStep();
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return Column(key: const ValueKey('onboarding_privacy'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Title(Icons.phone_iphone, l.onboardingStaysTitle, key: const ValueKey('onboarding_stays')),
      Text(l.onboardingStaysBody(Brand.nameOf(context)), style: Theme.of(context).textTheme.bodyLarge),
    ]);
  }
}

/// Opens Settings' model section on its own page (over the introduction; Back returns to it), for [services]
/// with model files; null otherwise. Only on a tap: nothing is opened or asked by itself.
void Function(BuildContext context)? modelSettingsOpener(Object services) => services is ModelFileServices
    ? (context) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ModelSettingsPage(m: services)))
    : null;

/// Settings > Model alone: the same section as in Settings (the switch, Get the model, Check again).
class ModelSettingsPage extends StatelessWidget {
  const ModelSettingsPage({super.key, required this.m});
  final ModelFileServices m;
  @override
  Widget build(BuildContext context) => Scaffold(
        key: const ValueKey('model_settings_page'),
        appBar: AppBar(title: Text(AppLocalizations.of(context)!.settingsModel)),
        body: ListView(padding: const EdgeInsets.only(top: 8, bottom: 32), children: [ModelSection(m: m)]),
      );
}

/// Screen 2, adaptive to the delivery kind.
class ModelStep extends StatefulWidget {
  const ModelStep({super.key, required this.delivery, this.onImport, this.developer = false, this.onModelSettings});
  final ModelDelivery delivery;
  final void Function(BuildContext context)? onImport;

  /// Opens the model section of Settings (a visible button on the step); null: no button.
  final void Function(BuildContext context)? onModelSettings;

  /// Load from file shows (developer builds only).
  final bool developer;
  @override
  State<ModelStep> createState() => _ModelStepState();
}

class _ModelStepState extends State<ModelStep> {
  ModelDelivery get d => widget.delivery;
  DownloadPreflight? _pre;

  @override
  void initState() {
    super.initState();
    d.addListener(_changed);
    if (d case final DownloadDelivery dl) unawaited(dl.preflight().then((p) => mounted ? setState(() => _pre = p) : null, onError: (Object e) => debugPrint('POC preflight: $e')));
  }

  @override
  void dispose() {
    d.removeListener(_changed);
    super.dispose();
  }

  void _changed() => mounted ? setState(() {}) : null;

  Future<void> _import() async {
    final open = widget.onImport;
    if (open == null) return;
    open(context);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final st = d.status;
    final download = d.kind == ModelDeliveryKind.download;
    final busy = st.state == DeliveryState.downloading || st.state == DeliveryState.paused;
    final notAvailable = st.state == DeliveryState.error && st.error == kDeliveryNotAvailable;
    final importButton = widget.developer && widget.onImport != null && d.canImport
        ? OutlinedButton.icon(
            key: const ValueKey('onboarding_import'), onPressed: busy ? null : _import, icon: const Icon(Icons.folder_open), label: Text(l.onboardingModelImport))
        : null;
    return Column(key: const ValueKey('onboarding_model'), crossAxisAlignment: CrossAxisAlignment.start, children: [
      _Title(Icons.receipt_long, l.onboardingModelTitle),
      Text(l.onboardingModelBody, style: theme.textTheme.bodyLarge),
      if (st.state != DeliveryState.ready) ...[
        const SizedBox(height: 12),
        Text(l.onboardingModelOptional, style: theme.textTheme.bodyMedium),
      ],
      const SizedBox(height: 16),
      if (st.state == DeliveryState.ready)
        Text(l.onboardingModelReady, key: const ValueKey('onboarding_model_ready'), style: theme.textTheme.titleMedium)
      else ...[
        if (download) ...[
          if (_pre?.space.free != null)
            Text(l.modelSizeFree(gb(kModelBytes), gb(_pre!.space.free!)), key: const ValueKey('onboarding_space'), style: theme.textTheme.bodySmall),
          if (_pre != null) SpaceTip(check: _pre!.space),
          const SizedBox(height: 8),
          if (busy) ...[
            LinearProgressIndicator(key: const ValueKey('onboarding_progress'), value: st.progress),
            const SizedBox(height: 6),
            Text(l.onboardingDownloadProgress(gb(st.done), gb(st.total == 0 ? kModelBytes : st.total))),
            Wrap(spacing: 8, children: [
              if (st.state == DeliveryState.downloading)
                TextButton(key: const ValueKey('onboarding_pause'), onPressed: d.pause, child: Text(l.onboardingPause))
              else
                TextButton(key: const ValueKey('onboarding_resume'), onPressed: d.resume, child: Text(l.onboardingResume)),
              TextButton(key: const ValueKey('onboarding_cancel'), onPressed: d.cancel, child: Text(l.onboardingCancel)),
            ]),
          ] else if (!notAvailable)
            FilledButton.icon(
                key: const ValueKey('onboarding_download'), onPressed: d.start, icon: const Icon(Icons.download), label: Text(l.onboardingDownload)),
          if (st.state == DeliveryState.error)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                switch (st.error) {
                  kDeliveryNotAvailable => l.onboardingDownloadNotAvailable,
                  kDeliveryNoSpace => l.onboardingDownloadNoSpace,
                  final e => l.onboardingDownloadFailed(plainReason(l, e)),
                },
                key: const ValueKey('onboarding_download_error'),
              ),
            ),
        ],
        if (importButton != null) Padding(padding: const EdgeInsets.only(top: 8), child: importButton),
        const SizedBox(height: 16),
        // the small print: the size (and, for a download, Wi-Fi), then "later in Settings"
        Text(download ? l.onboardingDownloadWifi(gb(kModelBytes)) : l.onboardingModelSize(gb(kModelBytes)),
            key: ValueKey(download ? 'onboarding_wifi' : 'onboarding_size'), style: theme.textTheme.bodySmall),
        const SizedBox(height: 4),
        Text(l.onboardingModelLater, style: theme.textTheme.bodySmall),
        // the way there, as a visible button (never only a hidden path); opens only on a tap
        if (widget.onModelSettings case final open?)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton.icon(
              key: const ValueKey('onboarding_model_settings'),
              onPressed: busy ? null : () => open(context),
              icon: const Icon(Icons.settings_outlined),
              label: Text(l.onboardingModelSettings),
            ),
          ),
      ],
    ]);
  }
}
