// Build switches and the provisional launch defaults, in one place. Each default is one line here.
//
// --dart-define=CHOBO_STORE=true: the App Store build. The single store switch: chat as [kChatInStore] says, and every developer-only surface absent (see [developerUi]): the Developer switch and
//   section in Settings (data-set export, GPU / threads / context, extract format, OCR row joining,
//   diagnostics), the debug strips that follow the developer switch, the "by cable from the Mac" model push
//   explanation and the student add-on removal.
// CHOBO_BUNDLED_MODEL: the model ships inside the app bundle (read-only); see lib/app/model_delivery.dart.
//   Follows the store switch (store = bundled, one switch, as the bundle id); an explicit
//   --dart-define=CHOBO_BUNDLED_MODEL=false is only for store-id screenshot builds without the model.
// CHOBO_MODEL_DELIVERY=bundled|packs|documents|download: how the model gets onto the phone (model_delivery.dart).
//   Unset (the default) keeps the rule above: store = bundled, dev = documents. `packs` = Apple-hosted asset packs
//   (store-packs builds: tools/ios/upload-testflight.sh PACKS=1; iOS 26.4 minimum, no model in the app).
// CHOBO_PACK_PROBE=true: the milestone-1 "pack probe" build. Its only effect: the pack diagnostics line (Settings,
//   shown visibly under the Model section) may show in a store build ([packProbeUi]); nothing else of the developer surface does.
import 'package:material_ui/material_ui.dart' show Locale;

/// The App Store build (`--dart-define=CHOBO_STORE=true`). app_model reads this later for the data-set path.
const bool kStoreBuild = bool.fromEnvironment('CHOBO_STORE');

/// The model is part of the app bundle: always in the store build (`CHOBO_STORE=true`), never in the dev build
/// unless `--dart-define=CHOBO_BUNDLED_MODEL=true`.
const bool kBundledModel = bool.fromEnvironment('CHOBO_BUNDLED_MODEL', defaultValue: kStoreBuild);

/// iOS ppocr straightens a tilted receipt (default on). `--dart-define=CHOBO_STRAIGHTEN=false`: reads as in v7b,
/// plain OCR on the original photo (the OCR channel is asked not to straighten) and no straightened image is
/// ever adopted as the photo (lib/app/app_model.dart _processOne).
const bool kStraighten = bool.fromEnvironment('CHOBO_STRAIGHTEN', defaultValue: true);

// ---- PROVISIONAL launch defaults (owner has not answered yet; flip each here)
/// The introduction (3 skippable screens) on the first launch.
const bool kOnboarding = true;

/// Chat in the store build. Owner ruling 2026-12-13: "keep the chat, put experimental on it": true in every
/// delivery mode (bundled and packs). The tab is always there; without the model it explains the model and
/// offers the download (lib/screens/packs/ai_model_explainer.dart). Known risk: the chat prefix overflows the
/// 4096-token context at about 40 categories (handled by the chat prompt-fit work, not here).
const bool kChatInStore = true;

/// Dark mode (false: the app is always light and Settings shows no theme choice).
const bool kDarkMode = false;

/// The language when the device's is neither Japanese nor English.
const Locale kFallbackLocale = Locale('ja');

/// The chat tab is shown.
bool chatEnabled({bool store = kStoreBuild}) => !store || kChatInStore;
const bool kChatEnabled = !kStoreBuild || kChatInStore;

/// Developer-only UI may be shown (never in the store build).
bool developerUi({bool store = kStoreBuild}) => !store;

/// `--dart-define=CHOBO_MODEL_DELIVERY=...` (empty: the default rule; see model_delivery.dart kModelDeliveryKind).
const String kModelDeliveryDefine = String.fromEnvironment('CHOBO_MODEL_DELIVERY');

/// `--dart-define=CHOBO_PACK_PROBE=true`: the pack-probe TestFlight build (milestone 1).
const bool kPackProbe = bool.fromEnvironment('CHOBO_PACK_PROBE');

/// The one, explicit exception to [developerUi] in a store build: the pack diagnostics line (read-only, with a
/// Copy button), only in a packs build that is also a probe build. It is diagnostics only: no user feature is
/// behind it. In a dev build the Developer section shows it whenever the build uses packs.
bool packProbeUi({bool store = kStoreBuild, bool probe = kPackProbe, required bool packs}) => packs && (probe || !store);
