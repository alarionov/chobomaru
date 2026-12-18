// The app shell: MaterialApp (Material 3, light/dark and ja/en following the system) and the five tabs
// in a bottom NavigationBar. Tabs stay alive in an IndexedStack.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../chat/chat_backend.dart';

import '../l10n/app_localizations.dart';
import '../screens/book/book_screen.dart';
import '../screens/chat/chat_gate.dart';
import '../screens/chat/chat_screen.dart';
import '../screens/onboarding/onboarding.dart';
import '../screens/scan/image_source.dart';
import '../screens/scan/scan_screen.dart';
import '../screens/subscribe/subscribe_screen.dart';
import '../screens/settings/model_section.dart' show GetModelPage;
import '../screens/settings/settings_screen.dart';
import '../screens/summary/summary_screen.dart';
import '../store/book_migrator.dart';
import '../ui/keyboard.dart';
import '../ui/brand.dart';
import '../ui/splash.dart';
import 'app_model.dart';
import 'app_scope.dart';
import 'build_flags.dart';
import 'model_delivery.dart' show ModelDeliveryKind;
import 'save_guard.dart';
import 'subscription/subscription_controller.dart';
import 'subscription/subscription_store.dart';
import 'theme.dart';

/// MaterialApp with the app's theme and localisation; [home] defaults to the shell. Tests pass a
/// [locale] / [themeMode] and a single screen.
class ChoboMaterialApp extends StatelessWidget {
  const ChoboMaterialApp({super.key, required this.home, this.locale, this.themeMode = ThemeMode.system});
  final Widget home;
  final Locale? locale;
  final ThemeMode themeMode;

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: Brand.productName,
        onGenerateTitle: Brand.nameOf,
        theme: lightTheme,
        darkTheme: darkTheme,
        themeMode: themeMode,
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        localeListResolutionCallback: resolveLocale,
        home: home,
        builder: (context, child) => KeyboardDismiss(child: child!),
      );
}

/// The device's language when Chobo has it, else [kFallbackLocale] (provisional: Japanese).
Locale resolveLocale(List<Locale>? device, Iterable<Locale> supported) {
  for (final d in device ?? const <Locale>[]) {
    for (final s in supported) {
      if (s.languageCode == d.languageCode) return s;
    }
  }
  return kFallbackLocale;
}

Locale? localeOf(String pref) => switch (pref) { 'ja' => const Locale('ja'), 'en' => const Locale('en'), _ => null };
ThemeMode themeOf(String pref) => !kDarkMode ? ThemeMode.light : switch (pref) { 'light' => ThemeMode.light, 'dark' => ThemeMode.dark, _ => ThemeMode.system };

/// The real app: one [AppModel] for the whole process. [model] has read settings.json already
/// (main does that before the first frame); init (core, book, OCR, model auto-load) runs here.
class ChoboApp extends StatefulWidget {
  const ChoboApp({super.key, required this.model, this.imageSource, this.splash, this.subscriptionStore});
  final AppModel model;
  final ImageSource? imageSource;

  /// The App Store subscription; null: [subscriptionStoreFor] (StoreKit in the store build, no paywall otherwise).
  final SubscriptionStore? subscriptionStore;

  /// The launch picture (main decodes it before runApp): shown over the app on a cold start, see
  /// lib/ui/splash.dart. Null (the journeys): no splash.
  final ui.Image? splash;
  @override
  State<ChoboApp> createState() => _ChoboAppState();
}

class _ChoboAppState extends State<ChoboApp> {
  AppModel get model => widget.model;
  late final ImageSource source = widget.imageSource ?? PickerImageSource();
  late final SubscriptionController subscription = SubscriptionController(
      store: widget.subscriptionStore ?? subscriptionStoreFor(), readPref: (k) => model.prefs[k], writePref: model.setPref);
  String _locale = '', _theme = '';

  @override
  void initState() {
    super.initState();
    _locale = model.settings.locale;
    _theme = model.settings.theme;
    if (!developerUi()) model.developer.value = false; // the store build has no developer UI
    model.addListener(_onModel);
    gatePackResume(model, subscription);
    model.init();
    unawaited(subscription.start()); // store build: the remembered entitlement at once, then StoreKit; dev: nothing
  }

  void _onModel() {
    if (model.settings.locale != _locale || model.settings.theme != _theme) {
      setState(() {
        _locale = model.settings.locale;
        _theme = model.settings.theme;
      });
    }
  }

  @override
  void dispose() {
    model.removeListener(_onModel);
    subscription.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SubscriptionScope(
      controller: subscription,
      child: AppScope(
        services: model,
        child: ChoboMaterialApp(
          locale: localeOf(_locale),
          themeMode: themeOf(_theme),
          home: SplashGate(
            image: widget.splash,
            child: OnboardingGate(
              services: model,
              onImport: (c) => Navigator.of(c).push(MaterialPageRoute<void>(builder: (_) => GetModelPage(m: model))),
              child: HomePage(model: model, imageSource: source),
            ),
          ),
        ),
      ));
}

/// The paywall and the AI model download: a download requested earlier resumes at launch only while the
/// subscription grants access (SubscriptionController.mayResumeDownload); held otherwise, it resumes as soon as
/// access is granted (a purchase, Restore, or StoreKit's answer after "checking"). No paywall: unchanged.
void gatePackResume(AppModel model, SubscriptionController subscription) {
  if (!subscription.paywall) return;
  model.packResumeAllowed = () => subscription.mayResumeDownload;
  subscription.addListener(() {
    if (subscription.mayResumeDownload && model.env.deliveryKind == ModelDeliveryKind.packs) unawaited(model.packs.resumeIfHeld());
  });
}

/// The tab shell. Its State keeps the pass-2 integration-test surface (root, coreInfo, ocrInfo,
/// modelInfo, modelLoaded, loadInfo, items, exportInfo, processPaths) by forwarding to [AppModel].
class HomePage extends StatefulWidget {
  /// [model]: AppModel in the app; tests pass a fake that is also ScanServices and SettingsServices.
  const HomePage(
      {super.key, required this.model, required this.imageSource, this.chatBackend, bool? showChat, this.store = kStoreBuild, this.subscription})
      : showChat = showChat ?? (!store || kChatInStore), // chatEnabled(store: store), as a constant
        assert(model is ScanServices && model is SettingsServices);
  final AppServices model;
  final ImageSource imageSource;

  /// Tests: the chat's model side (the app takes the engine from AppScope).
  final ChatBackend? chatBackend;

  /// The chat tab is there (build_flags.dart chatEnabled: the store build too, kChatInStore).
  final bool showChat;

  /// The store build (default [kStoreBuild]; tests pass both): no developer-only way out of a newer book.
  final bool store;

  /// The subscription; null: [SubscriptionScope] (none: no paywall). Not entitled: [LockedShell] instead of the tabs.
  final SubscriptionController? subscription;
  @override
  State<HomePage> createState() => HomePageState();
}

/// The one-time book notice: the book was migrated (the old one kept), or an old-schema book replaced.
String noticeText(AppLocalizations l, String notice) => isMigratedNotice(notice) ? l.shellBookMigrated : l.shellBookOldSchema(notice);

class HomePageState extends State<HomePage> {
  /// The tab ids shown, in order (ids stay fixed: 0 scan, 1 book, 2 summary, 3 chat, 4 settings).
  late final List<int> visible = [0, 1, 2, if (widget.showChat) 3, 4];
  late int tab = visible.contains(settingsOf.settings.lastTab) ? settingsOf.settings.lastTab! : 0;
  AppServices get m => widget.model;
  ScanServices get scanOf => widget.model as ScanServices;
  SettingsServices get settingsOf => widget.model as SettingsServices;
  AppModel get _app => widget.model as AppModel;
  ValueNotifier<String?>? get _notice => m is AppModel ? (m as AppModel).notice : null;

  // integration-test surface (pass 2; the real AppModel only)
  Directory? get root => _app.root;
  String get coreInfo => _app.coreInfo;
  String get ocrInfo => _app.ocrInfo;
  String get modelInfo => _app.modelInfo;
  bool get modelLoaded => _app.modelLoaded;
  String get loadInfo => _app.loadInfo;
  List<Processed> get items => _app.items;
  String get exportInfo => _app.exportInfo;
  Future<void> processPaths(List<String> paths) => _app.processPaths(paths);

  @override
  void initState() {
    super.initState();
    _notice?.addListener(_showNotice);
    m.tabRequest.addListener(_tabRequested);
    m.bookMigration.addListener(_migrationChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _showNotice();
      _migrationChanged();
    });
  }

  SubscriptionController? _sub;

  /// The locked shell is shown (not entitled). Set at once at launch; on a lapse mid-use only after running saves
  /// have finished (lib/app/save_guard.dart).
  bool _locked = false, _lapsedInSettings = false;
  int _lapse = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = widget.subscription ?? SubscriptionScope.maybeOf(context);
    if (!identical(s, _sub)) {
      _sub?.removeListener(_subscriptionChanged);
      _sub = s?..addListener(_subscriptionChanged);
      _locked = !(s?.entitled ?? true);
    }
  }

  /// A lapse mid-use (launch, resume or Transaction.updates check): the locked views close to the subscribe
  /// screen. Pages opened from Scan, Book or Summary are closed WITHOUT saving (a receipt open in Review stays
  /// "To review"; a manual entry in progress is not saved: nothing is saved without the user's action). Opened
  /// from Settings, they stay (an export is not interrupted) and the locked shell starts on Settings.
  /// A save already running (a receipt into the book and out of "To review", an approval, a manual entry) runs to
  /// completion first: the lock waits for it (short), so a saved receipt is never left listed in "To review".
  void _subscriptionChanged() {
    if (!mounted) return;
    final seq = ++_lapse;
    if (_sub?.entitled ?? true) {
      if (_locked) setState(() => _locked = _lapsedInSettings = false);
      return;
    }
    if (_locked) return;
    unawaited(() async {
      await saveGuard.idle();
      await Future<void>.delayed(Duration.zero); // let the finished save's own page code run first
      if (!mounted || seq != _lapse || (_sub?.entitled ?? true) || _locked) return;
      _lapsedInSettings = tab == 4;
      if (!_lapsedInSettings) Navigator.of(context).popUntil((r) => r.isFirst);
      setState(() => _locked = true);
    }());
  }

  @override
  void dispose() {
    _sub?.removeListener(_subscriptionChanged);
    _notice?.removeListener(_showNotice);
    m.tabRequest.removeListener(_tabRequested);
    m.bookMigration.removeListener(_migrationChanged);
    super.dispose();
  }

  /// A screen asked for a tab (Chat's "AI model settings" -> Settings).
  void _tabRequested() {
    final t = m.tabRequest.value;
    if (t == null || !mounted) return;
    m.tabRequest.value = null;
    if (visible.contains(t)) _select(t);
  }

  void _select(int i) {
    // a snack bar belongs to the tab it came from: one with an action (Approve's Undo) would otherwise
    // stay up on the next tab and take a tap meant for that tab (e.g. the chat's Send)
    if (i != tab) ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
    setState(() => tab = i);
    m.setPref('last_tab', i);
  }

  void _showNotice() {
    final file = _notice?.value;
    if (file == null || !mounted) return;
    _notice!.value = null;
    _showDialog(file);
  }

  /// A finished migration: the existing one-time "book updated" notice, once.
  void _migrationChanged() {
    if (!mounted || m.bookMigration.value.phase != BookMigrationPhase.done) return;
    final backup = m.bookMigration.value.backup;
    m.bookMigrationNoticeShown();
    // AppModel: through its notice (one dialog at a time); other services: shown here
    if (_notice != null) {
      _notice!.value = migratedNotice(backup);
    } else {
      _showDialog(migratedNotice(backup));
    }
  }

  void _showDialog(String notice) {
    final l = AppLocalizations.of(context)!;
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        content: Text(noticeText(l, notice), key: const ValueKey('book_notice')),
        actions: [TextButton(onPressed: () => Navigator.of(c).pop(), child: Text(l.shellOk))],
      ),
    );
  }

  /// Book, Summary and Scan wait while the book is being updated (or show why it cannot be used after a
  /// failed update); Settings and Chat stay usable.
  Widget _bookGate(Widget screen) => ValueListenableBuilder<BookMigrationState>(
        valueListenable: m.bookMigration,
        builder: (_, s, _) => s.blocksBook ? BookMigrationPanel(state: s) : screen,
      );

  /// A book made by a newer app (core `schema_too_new`): "update the app" instead of every tab, so no screen
  /// shows an empty book. The store build shows only that, full screen (no tab bar: nothing else is reachable).
  /// A developer build keeps the tab bar and Settings, where its existing developer-only Reset book is (shown
  /// for any book that cannot open); every other tab shows the same screen. Nothing here touches the book file.
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<bool>(
        valueListenable: m.bookTooNew,
        builder: (context, newer, _) {
          if (newer && !developerUi(store: widget.store)) return const Scaffold(body: NewerBookPanel());
          final sub = _sub;
          if (sub == null || !_locked) return _tabs(context, newer: newer);
          // rebuilt when the services change: the memory reading arrives after the first frame, and an unknown
          // reading is never "AI is not available on this iPhone" (only a known one below the floor is)
          return ListenableBuilder(
            listenable: m,
            builder: (_, _) => LockedShell(
              controller: sub,
              aiReading: !m.belowMemoryFloor,
              startInSettings: _lapsedInSettings,
              settings: (back) => SettingsScreen(s: settingsOf, store: widget.store, onBack: back),
            ),
          );
        },
      );

  Widget _tabs(BuildContext context, {required bool newer}) {
    final l = AppLocalizations.of(context)!;
    Widget gate(Widget Function() screen) => newer ? const NewerBookPanel() : screen();
    return Scaffold(
      body: IndexedStack(
        index: tab,
        children: [
          gate(() => _bookGate(ScanScreen(scan: scanOf, source: widget.imageSource, onOpenSettings: () => _select(4)))),
          gate(() => _bookGate(const BookScreen())),
          gate(() => _bookGate(const SummaryScreen())),
          if (widget.showChat) gate(() => ChatGate(chat: (_) => ChatScreen(backend: widget.chatBackend))) else const SizedBox.shrink(),
          SettingsScreen(s: settingsOf, store: widget.store),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: visible.indexOf(tab),
        onDestinationSelected: (i) => _select(visible[i]),
        destinations: [
          NavigationDestination(
              key: const ValueKey('tab_scan'), icon: const Icon(Icons.document_scanner_outlined), selectedIcon: const Icon(Icons.document_scanner), label: l.shellTabScan),
          NavigationDestination(
              key: const ValueKey('tab_book'), icon: const Icon(Icons.menu_book_outlined), selectedIcon: const Icon(Icons.menu_book), label: l.shellTabBook),
          NavigationDestination(
              key: const ValueKey('tab_summary'), icon: const Icon(Icons.pie_chart_outline), selectedIcon: const Icon(Icons.pie_chart), label: l.shellTabSummary),
          if (widget.showChat)
            NavigationDestination(
              key: const ValueKey('tab_chat'), icon: const Icon(Icons.chat_bubble_outline), selectedIcon: const Icon(Icons.chat_bubble), label: l.shellTabChat),
          NavigationDestination(
              key: const ValueKey('tab_settings'), icon: const Icon(Icons.settings_outlined), selectedIcon: const Icon(Icons.settings), label: l.shellTabSettings),
        ],
      ),
    );
  }
}

/// "Updating your book…" with progress (determinate when the core reports it, else the version step), or, after a failed update,
/// that the book was kept and where the pre-migration copy is.
class BookMigrationPanel extends StatelessWidget {
  const BookMigrationPanel({super.key, required this.state});
  final BookMigrationState state;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final failed = state.phase == BookMigrationPhase.failed;
    final p = state.progress;
    final copy = state.backup?.split(RegExp(r'[/\\]')).last;
    return SafeArea(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (failed) ...[
              Icon(Icons.error_outline, color: theme.colorScheme.error, size: 40),
              const SizedBox(height: 16),
              Text(copy == null ? l.shellBookUpdateFailedNoCopy : l.shellBookUpdateFailed(copy),
                  key: const ValueKey('book_update_failed'), textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
            ] else ...[
              Text(l.shellBookUpdating, key: const ValueKey('book_updating'), style: theme.textTheme.titleMedium),
              const SizedBox(height: 16),
              LinearProgressIndicator(key: const ValueKey('book_updating_progress'), value: p),
              if (p != null) ...[
                const SizedBox(height: 8),
                Text(l.shellBookUpdatingPercent((p * 100).floor()), key: const ValueKey('book_updating_percent')),
              ],
              // the core reports no progress inside its migrate: the step it is taking
              if (p == null && state.from != null && state.to != null) ...[
                const SizedBox(height: 8),
                Text(l.shellBookUpdatingStep(state.from!, state.to!), key: const ValueKey('book_updating_step')),
              ],
              const SizedBox(height: 16),
              Text(l.shellBookUpdatingHint, textAlign: TextAlign.center, style: theme.textTheme.bodySmall),
            ],
          ]),
        ),
      ),
    );
  }
}

/// A book made by a newer version of the app (core `schema_too_new`): one plain sentence, built like the failed
/// update state above (an icon, no mascot, no button). Nothing to tap: no reset, no delete; the book is left as it is.
class NewerBookPanel extends StatelessWidget {
  const NewerBookPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return SafeArea(
      key: const ValueKey('newer_book'),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.system_update_outlined, color: theme.colorScheme.primary, size: 40),
            const SizedBox(height: 16),
            Text(l.shellNewerBook, key: const ValueKey('newer_book_text'), textAlign: TextAlign.center, style: theme.textTheme.bodyLarge),
          ]),
        ),
      ),
    );
  }
}
