// Settings tab: model (status, load), data (export, book backup), the Developer switch and, behind it,
// the load settings (GPU switch, n_gpu_layers, n_threads, n_ctx) and diagnostics. Persisted in
// <root>/settings.json by the model. Number fields are validated on submit / save, never while an
// IME composition is in progress.
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_model.dart';
import '../../app/app_scope.dart';
import '../../app/build_flags.dart';
import '../../app/model_delivery.dart' show ModelDeliveryKind, PackHost, kModelDeliveryKind;
import '../../app/model_files.dart' show ModelFileServices;
import '../../app/packs/pack_delivery.dart' show PackDelivery;
import '../packs/ai_model_card.dart' show PackDiagnosticsTile;
import '../../app/receipt_photos.dart' show PhotoServices;
import '../../app/storage_full.dart';
import '../../chat/chat_book.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/ime.dart';
import '../../data/exchange/feature.dart';
import '../onboarding/onboarding.dart';
import 'export_import.dart';
import 'licenses.dart';
import 'model_section.dart';
import 'photos_section.dart';
import 'rules_page.dart';
import 'budgets_page.dart';
import 'categories_page.dart';
import '../../store/category_store.dart';
import '../subscribe/settings_subscription.dart';
import '../../app/subscription/subscription_controller.dart' show SubscriptionScope;

class SettingsScreen extends StatefulWidget {
  const SettingsScreen(
      {super.key, required this.s, this.store = kStoreBuild, this.rulesBook, this.categoryStore, this.onBack, this.deliveryKind = kModelDeliveryKind, this.probe = kPackProbe});
  final SettingsServices s;

  /// How the model gets onto the phone in this build, and the pack-probe build (CHOBO_PACK_PROBE): with packs in a
  /// probe build, the pack diagnostics line shows under the Model section, visibly (no hidden gesture; build_flags.dart
  /// packProbeUi: diagnostics only; no user feature is behind it). A dev packs build shows it with the Developer switch.
  final ModelDeliveryKind deliveryKind;
  final bool probe;

  /// Settings opened from the subscribe screen (lib/screens/subscribe/subscribe_screen.dart LockedShell): a back
  /// button returns there. Null: Settings is a tab.
  final VoidCallback? onBack;

  /// The book behind Settings > Categories > Rules (tests); default: the open book.
  final ChatBook? rulesBook;

  /// The categories and budgets behind Settings > Categories (tests); default: the open book.
  final CategoryStore? categoryStore;

  /// The store build: no Developer switch or section (build_flags.dart).
  final bool store;
  @override
  State<SettingsScreen> createState() => SettingsScreenState();
}

class SettingsScreenState extends State<SettingsScreen> {
  late final gpuLayers = TextEditingController(text: '${s.effectiveGpuLayers}');
  late final threads = TextEditingController(text: '${s.effectiveThreads}');
  late final ctx = TextEditingController(text: '${s.effectiveCtx}');
  final errors = <TextEditingController, String>{};
  bool working = false;
  Timer? _ticker;

  SettingsServices get s => widget.s;

  PackDelivery? get _packDelivery {
    final s = this.s;
    if (widget.deliveryKind != ModelDeliveryKind.packs || s is! PackHost) return null;
    final d = (s as PackHost).packDelivery;
    return d is PackDelivery ? d : null;
  }

  bool get _probeAllowed => _packDelivery != null && packProbeUi(store: widget.store, probe: widget.probe, packs: true);

  @override
  void initState() {
    super.initState();
    s.addListener(_changed);
    s.developer.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) => _changed());
  }

  @override
  void dispose() {
    s.removeListener(_changed);
    s.developer.removeListener(_changed);
    _ticker?.cancel();
    for (final c in [gpuLayers, threads, ctx]) {
      c.dispose();
    }
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    if (s.modelLoading) {
      _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
    } else {
      _ticker?.cancel();
      _ticker = null;
    }
    setState(() {});
  }

  /// Settings > About > Introduction: the first-launch screens again (closing returns here).
  void _openIntro() {
    final services = context.findAncestorWidgetOfExactType<AppScope>()?.notifier ?? s;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (c) => OnboardingFlow(
        services: services,
        delivery: deliveryFor(s),
        onImport: s is ModelFileServices
            ? (c2) => Navigator.of(c2).push(MaterialPageRoute<void>(builder: (_) => GetModelPage(m: s as ModelFileServices, store: widget.store)))
            : null,
        onDone: () => Navigator.of(c).pop(),
      ),
    ));
  }

  /// The book the Rules page reads and changes, or null while no book is open.
  ChatBook? get _rulesBook {
    if (widget.rulesBook != null) return widget.rulesBook;
    final b = s is AppServices ? (s as AppServices).book : null;
    return b == null ? null : BookStoreChatBook(b);
  }

  /// The categories and budgets of Settings > Categories and Settings > Budgets, or null while no book is open.
  CategoryStore? get _categoryStore {
    if (widget.categoryStore != null) return widget.categoryStore;
    final b = s is AppServices ? (s as AppServices).book : null;
    return b == null ? null : CoreCategoryStore.book(b);
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  /// Parses one field; null = invalid (error shown). Never called while the field is composing.
  int? _parse(TextEditingController c, AppLocalizations l) {
    final v = int.tryParse(toHalfWidth(c.text).trim().replaceAll(RegExp('[−－‐]'), '-'));
    String? err;
    if (c == gpuLayers) {
      if (v == null || v < -1 || v > 999) err = l.settingsErrInteger;
    } else if (v == null || v <= 0) {
      err = l.settingsErrPositive;
    }
    err == null ? errors.remove(c) : errors[c] = err;
    if (v != null && err == null && c.text != '$v') c.value = TextEditingValue(text: '$v', selection: TextSelection.collapsed(offset: '$v'.length));
    return err == null ? v : null;
  }

  /// Validates and saves the developer load settings. Refuses while any field is composing.
  Future<bool> saveFields() async {
    final l = AppLocalizations.of(context)!;
    final fields = [gpuLayers, threads, ctx];
    var ok = true;
    for (final c in fields) {
      if (isComposing(c.value)) {
        errors[c] = l.settingsErrComposing;
        ok = false;
      }
    }
    final values = {for (final c in fields) if (!isComposing(c.value)) c: _parse(c, l)};
    setState(() {});
    if (!ok || values.values.any((v) => v == null)) {
      _snack(l.settingsFixFields);
      return false;
    }
    final g = values[gpuLayers]!;
    final st = s.settings;
    st.useGpu = g != 0;
    st.nGpuLayers = g == 0 || g == -1 ? null : g; // -1 / 0 are what the switch means
    st.nThreads = values[threads] == s.platform.threads ? null : values[threads];
    st.nCtx = values[ctx] == s.defaultCtx ? null : values[ctx];
    await s.saveSettings();
    if (mounted) _snack(l.settingsSaved);
    return true;
  }

  Future<void> _setGpu(bool on) async {
    s.settings
      ..useGpu = on
      ..nGpuLayers = null;
    gpuLayers.text = on ? '-1' : '0';
    errors.remove(gpuLayers);
    await s.saveSettings();
  }

  Future<void> _run(Future<String> Function() f) async {
    final l = AppLocalizations.of(context)!;
    setState(() => working = true);
    try {
      _snack(await f());
    } catch (e) {
      _snack(failText(l, e, l.settingsFailed));
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> _load() async {
    final l = AppLocalizations.of(context)!;
    try {
      await s.ensureModelLoaded();
    } catch (e) {
      if (mounted) _snack(failText(l, e, l.settingsLoadFailed));
    }
  }

  Future<void> _reset() async {
    final l = AppLocalizations.of(context)!;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(l.settingsResetBookTitle),
        content: Text(l.settingsResetBookBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(l.shellCancel)),
          TextButton(key: const ValueKey('reset_book_confirm'), onPressed: () => Navigator.pop(c, true), child: Text(l.settingsResetBook)),
        ],
      ),
    );
    if (ok == true) await s.resetBook();
  }

  /// "Delete all receipts and data": sheet with live counts, two toggles, Export first, and a second
  /// confirming tap on a red Delete.
  Future<void> _wipe() async {
    final l = AppLocalizations.of(context)!;
    final counts = await s.wipeCounts();
    if (!mounted) return;
    final left = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (c) => WipeSheet(s: s, counts: counts),
    );
    if (left != null && mounted) _snack(l.settingsWipeDone(left));
  }

  Widget _header(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(t, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
      );

  Widget _number(TextEditingController c, String label, String key, {bool signed = false}) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: TextField(
          key: ValueKey(key),
          controller: c,
          keyboardType: TextInputType.numberWithOptions(signed: signed),
          decoration: InputDecoration(labelText: label, errorText: errors[c], border: const OutlineInputBorder()),
          // IME rule: nothing is parsed while composing; a stale error is cleared once it ends
          onChanged: (_) {
            if (!isComposing(c.value) && errors.containsKey(c)) setState(() => errors.remove(c));
          },
          onSubmitted: (_) {
            if (isComposing(c.value)) return;
            _parse(c, AppLocalizations.of(context)!);
            setState(() {});
          },
        ),
      );

  Widget _info(String label, String value, {String? key}) => ListTile(
        dense: true,
        title: Text(label),
        subtitle: SelectableText(value.isEmpty ? '—' : value, key: key == null ? null : ValueKey(key), style: const TextStyle(fontSize: 12)),
      );

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final dev = s.developer.value && developerUi(store: widget.store);
    final size = s.modelSize;
    final started = s.modelLoadStarted;
    final modelState = s.modelLoading
        ? '${l.settingsModelLoading}${started == null ? '' : ' ${l.scanElapsed((DateTime.now().difference(started).inMilliseconds / 1000).toStringAsFixed(0))}'}'
        : (s.modelLoaded ? l.settingsModelLoaded : l.settingsModelNotLoaded);
    return Scaffold(
      appBar: AppBar(
        title: Text(l.settingsTitle),
        leading: widget.onBack == null ? null : BackButton(key: const ValueKey('settings_back'), onPressed: widget.onBack),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          KeyedSubtree(key: const ValueKey('model_header'), child: _header(l.settingsModel)),
          // the switch "AI model on this phone", Delete model file, Remove add-on, Get the model
          if (s case final ModelFileServices m)
            ModelSection(m: m, store: widget.store, kind: widget.deliveryKind, locked: widget.onBack != null || !(SubscriptionScope.maybeOf(context)?.entitled ?? true))
          else ListTile(
            key: const ValueKey('model_status'),
            leading: Icon(s.modelPresent ? Icons.memory : Icons.report_outlined,
                color: s.modelPresent ? theme.colorScheme.primary : theme.colorScheme.error),
            title: Text(s.modelPresent ? l.settingsModelPresent(size == null ? '' : '${(size / 1e9).toStringAsFixed(2)} GB') : l.settingsModelMissing),
            subtitle: Text(s.modelPresent ? modelState : l.settingsModelWhere(modelFileName, s.modelPath)),
          ),
          // pack probe (milestone 1): the diagnostics line, visible in a probe build, else with the Developer switch
          if (_probeAllowed && (widget.probe || dev)) PackDiagnosticsTile(delivery: _packDelivery!, subscription: widget.probe ? SubscriptionScope.maybeOf(context) : null),
          if (s.gpuFallback)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(l.shellGpuFallback, key: const ValueKey('gpu_fallback'), style: theme.textTheme.bodySmall),
            ),
          if (s is! ModelFileServices) Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton(
                key: const ValueKey('load'),
                onPressed: s.modelLoading || s.modelLoaded || !s.modelPresent ? null : _load,
                child: Text(l.settingsLoad),
              ),
              OutlinedButton(key: const ValueKey('recheck'), onPressed: s.checkModel, child: Text(l.settingsRecheck)),
            ]),
          ),
          if (s.modelLoading && s is! ModelFileServices) const Padding(padding: EdgeInsets.fromLTRB(16, 12, 16, 0), child: LinearProgressIndicator()),
          _header(l.settingsAppearance),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Text(l.settingsLanguage, style: theme.textTheme.bodyMedium),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SegmentedButton<String>(
              key: const ValueKey('locale'),
              segments: [
                ButtonSegment(value: 'system', label: Text(l.settingsSystem)),
                ButtonSegment(value: 'ja', label: Text(l.settingsLangJa)),
                ButtonSegment(value: 'en', label: Text(l.settingsLangEn)),
              ],
              selected: {s.settings.locale},
              onSelectionChanged: (v) {
                s.settings.locale = v.first;
                s.saveSettings();
              },
            ),
          ),
          if (kDarkMode) Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Text(l.settingsTheme, style: theme.textTheme.bodyMedium),
          ),
          if (kDarkMode) Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SegmentedButton<String>(
              key: const ValueKey('theme'),
              segments: [
                ButtonSegment(value: 'system', label: Text(l.settingsSystem)),
                ButtonSegment(value: 'light', label: Text(l.settingsThemeLight)),
                ButtonSegment(value: 'dark', label: Text(l.settingsThemeDark)),
              ],
              selected: {s.settings.theme},
              onSelectionChanged: (v) {
                s.settings.theme = v.first;
                s.saveSettings();
              },
            ),
          ),
          if (s case final PhotoServices p) ...[
            _header(l.settingsPhotos),
            PhotosSection(p: p, enabled: !working && !s.busy),
          ],
          _header(l.settingsCategories),
          ListTile(
            key: const ValueKey('budgets'),
            leading: const Icon(Icons.savings_outlined),
            title: Text(l.budgetsTitle),
            subtitle: Text(l.budgetsSettingsSubtitle),
            enabled: _categoryStore != null,
            onTap: () {
              final st = _categoryStore;
              if (st == null) return;
              final app = s is AppServices ? s as AppServices : context.findAncestorWidgetOfExactType<AppScope>()?.notifier;
              // from Settings: budgets from this month on
              openBudgetsPage(context, store: st, month: DateTime.now(), onChanged: () => app?.bookChanged());
            },
          ),
          ListTile(
            key: const ValueKey('categories'),
            leading: const Icon(Icons.category_outlined),
            title: Text(l.catTitle),
            subtitle: Text(l.catSettingsSubtitle),
            enabled: _categoryStore != null,
            onTap: () {
              final st = _categoryStore;
              if (st == null) return;
              final app = s is AppServices ? s as AppServices : context.findAncestorWidgetOfExactType<AppScope>()?.notifier;
              Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => CategoriesPage(store: st, rulesBook: _rulesBook, onChanged: app?.bookChanged)));
            },
          ),
          ListTile(
            key: const ValueKey('rules'),
            leading: const Icon(Icons.rule),
            title: Text(l.settingsRules),
            subtitle: Text(l.settingsRulesSubtitle),
            enabled: _rulesBook != null,
            onTap: () {
              final b = _rulesBook;
              if (b != null) Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RulesPage(book: b)));
            },
          ),
          if (context.findAncestorWidgetOfExactType<AppScope>()?.notifier case final app?)
            SwitchListTile(
              key: const ValueKey('offer_item_rules'),
              secondary: const Icon(Icons.lightbulb_outline),
              title: Text(l.settingsOfferItemRules),
              subtitle: Text(l.settingsOfferItemRulesSubtitle),
              value: app.offerItemRules,
              onChanged: (v) async {
                await app.setOfferItemRules(v);
                if (mounted) setState(() {});
              },
            ),
          _header(l.settingsData),
          if (working) const Padding(padding: EdgeInsets.symmetric(horizontal: 16), child: LinearProgressIndicator()),
          if (exchangeEnabled) ExportImportButtons(enabled: !working), // export_import.dart
          ListTile(
            key: const ValueKey('wipe'),
            leading: Icon(Icons.delete_forever, color: s.busy ? null : theme.colorScheme.error),
            title: Text(l.settingsWipe, style: s.busy ? null : TextStyle(color: theme.colorScheme.error)),
            subtitle: s.busy ? Text(l.settingsWipeBlocked) : null,
            enabled: !working && !s.busy,
            onTap: _wipe,
          ),
          // a second deletion path: developer builds only; in the store build "Delete all" is the one way (provisional)
          if (s.bookOpenFailed && developerUi(store: widget.store))
            ListTile(
              key: const ValueKey('reset_book'),
              leading: Icon(Icons.restart_alt, color: theme.colorScheme.error),
              title: Text(l.settingsResetBook),
              subtitle: Text(s.bookStatus),
              onTap: _reset,
            ),
          // store build: status, Restore purchases, Terms, Privacy (nothing here opens Scan, Book or Summary)
          ...subscriptionSettings(context, header: _header),
          _header(l.aboutTitle),
          ListTile(
            key: const ValueKey('about_intro'),
            leading: const Icon(Icons.waving_hand_outlined),
            title: Text(l.aboutIntro),
            subtitle: Text(l.aboutIntroSubtitle),
            onTap: _openIntro,
          ),
          ListTile(
            key: const ValueKey('about_licenses'),
            leading: const Icon(Icons.description_outlined),
            title: Text(l.aboutLicenses),
            subtitle: Text(l.aboutLicensesSubtitle),
            onTap: () => openLicenses(context, version: appVersion),
          ),
          if (developerUi(store: widget.store)) ...[
          const Divider(height: 32),
          SwitchListTile(
            key: const ValueKey('developer'),
            title: Text(l.settingsDeveloper),
            subtitle: Text(l.settingsDeveloperSubtitle),
            value: dev,
            onChanged: (v) => s.developer.value = v,
          ),
          ],
          if (dev) ...[
            _header(l.settingsDevSection),
            ListTile(
              key: const ValueKey('export'), // "Export data set" (receipt data-set zip in the app folder)
              leading: const Icon(Icons.save_alt),
              title: Text(l.settingsExport),
              subtitle: Text(l.settingsStaysOnPhone),
              enabled: !working,
              onTap: () => _run(() async {
                final (path, sz) = await s.exportData();
                return l.settingsExported(path, sz);
              }),
            ),
            SwitchListTile(
              key: const ValueKey('gpu'),
              title: Text(s.platform.isIOS ? l.settingsGpuMetal : l.settingsGpuGeneric),
              subtitle: Text(l.settingsAppliesNextLoad),
              value: s.effectiveGpuLayers != 0,
              onChanged: _setGpu,
            ),
            _number(gpuLayers, l.settingsGpuLayers, 'n_gpu_layers', signed: true),
            _number(threads, l.settingsThreads, 'n_threads'),
            _number(ctx, l.settingsCtx, 'n_ctx'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonal(key: const ValueKey('save_settings'), onPressed: saveFields, child: Text(l.settingsSave)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text(l.settingsExtractFormat, style: theme.textTheme.bodyMedium),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SegmentedButton<String>(
                key: const ValueKey('extract_format'),
                segments: [
                  ButtonSegment(value: 'auto', label: Text(l.settingsExtractFormatAuto)),
                  const ButtonSegment(value: 'fenced', label: Text('fenced')),
                  const ButtonSegment(value: 'bare', label: Text('bare')),
                ],
                selected: {s.settings.extractFormat ?? 'auto'},
                onSelectionChanged: (v) {
                  s.settings.extractFormat = v.first;
                  s.saveSettings();
                  setState(() {});
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Text(l.settingsExtractFormatNow(s.extractFormat),
                  key: const ValueKey('extract_format_now'), style: theme.textTheme.bodySmall),
            ),
            SwitchListTile(
              key: const ValueKey('ocr_join_rows'),
              title: Text(l.settingsOcrJoinRows),
              subtitle: Text(l.settingsOcrJoinRowsSubtitle),
              value: s.settings.ocrJoinRows,
              onChanged: (v) {
                s.settings.ocrJoinRows = v;
                s.saveSettings();
                setState(() {});
              },
            ),
            _info(l.settingsMemory, s.memInfo, key: 'dev_memory'),
            for (final w in s.memoryWarnings)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(w, style: TextStyle(color: theme.colorScheme.error, fontSize: 12)),
              ),
            _info(l.settingsLoadInfo, s.loadInfo, key: 'dev_load'),
            _info(l.settingsSha, s.modelSha ?? '', key: 'dev_sha'),
            _info('adapter', s.adapterInfo ?? 'none (base model)', key: 'dev_adapter'),
            _info(l.settingsCore, s.coreInfo),
            _info(l.settingsOcr, s.ocrInfo),
            _info(l.settingsBook, s.bookStatus),
          ],
        ],
      ),
    );
  }
}

class WipeSheet extends StatefulWidget {
  const WipeSheet({super.key, required this.s, required this.counts});
  final SettingsServices s;
  final WipeCounts counts;
  @override
  State<WipeSheet> createState() => _WipeSheetState();
}

class _WipeSheetState extends State<WipeSheet> {
  bool dataset = true, book = true, armed = false, working = false, exported = false;
  String? note;

  Future<void> _export() async {
    final l = AppLocalizations.of(context)!;
    setState(() => working = true);
    try {
      final files = await widget.s.exportFirst();
      exported = true;
      note = l.settingsWipeExported(files.join(', '));
    } catch (e) {
      note = failText(l, e, l.settingsFailed);
    }
    if (mounted) setState(() => working = false);
  }

  Future<void> _delete() async {
    final l = AppLocalizations.of(context)!;
    setState(() => working = true);
    try {
      final left = await widget.s.wipe(dataset: dataset, book: book, exportedFirst: exported);
      if (mounted) Navigator.of(context).pop(left);
    } catch (e) {
      if (mounted) {
        setState(() {
          working = false;
          note = failText(l, e, l.settingsFailed);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final c = widget.counts;
    Widget bullet(String t, {bool on = true}) => Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('•  $t', style: on ? null : TextStyle(color: theme.disabledColor, decoration: TextDecoration.lineThrough)),
        );
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
          Text(l.settingsWipeTitle, style: theme.textTheme.titleLarge),
          const SizedBox(height: 12),
          Text(l.settingsWipeWill, style: theme.textTheme.titleSmall),
          bullet(l.settingsWipeFolders(c.datasetFolders), on: dataset),
          bullet(l.settingsWipeStats, on: dataset),
          bullet(l.settingsWipeQueue(c.queued), on: dataset),
          bullet(c.bookRows == null ? l.settingsWipeBookClosed : l.settingsWipeBookRows(c.bookRows!), on: book),
          bullet(l.settingsWipeBackups(c.bookBackups), on: book),
          bullet(l.settingsWipeBookPhotos(c.bookPhotos), on: book),
          const SizedBox(height: 8),
          Text(l.settingsWipeKeeps, style: theme.textTheme.bodySmall),
          SwitchListTile(
            key: const ValueKey('wipe_dataset'),
            contentPadding: EdgeInsets.zero,
            title: Text(l.settingsWipeDataset),
            value: dataset,
            onChanged: working ? null : (v) => setState(() {
              dataset = v;
              armed = false;
            }),
          ),
          SwitchListTile(
            key: const ValueKey('wipe_book'),
            contentPadding: EdgeInsets.zero,
            title: Text(l.settingsWipeBook),
            value: book,
            onChanged: working ? null : (v) => setState(() {
              book = v;
              armed = false;
            }),
          ),
          OutlinedButton.icon(
            key: const ValueKey('wipe_export'),
            onPressed: working ? null : _export,
            icon: const Icon(Icons.save_alt),
            label: Text(l.settingsWipeExportFirst),
          ),
          if (note != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(note!, style: theme.textTheme.bodySmall)),
          if (working) const Padding(padding: EdgeInsets.only(top: 12), child: LinearProgressIndicator()),
          const SizedBox(height: 16),
          if (armed) Text(l.settingsWipeConfirmHint, style: TextStyle(color: theme.colorScheme.error)),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton(key: const ValueKey('wipe_cancel'), onPressed: working ? null : () => Navigator.of(context).pop(), child: Text(l.shellCancel)),
            const SizedBox(width: 8),
            if (!armed)
              OutlinedButton(
                key: const ValueKey('wipe_continue'),
                onPressed: working || !(dataset || book) ? null : () => setState(() => armed = true),
                child: Text(l.settingsWipeContinue),
              )
            else
              FilledButton(
                key: const ValueKey('wipe_confirm'),
                style: FilledButton.styleFrom(backgroundColor: theme.colorScheme.error, foregroundColor: theme.colorScheme.onError),
                onPressed: working ? null : _delete,
                child: Text(l.settingsWipeConfirm),
              ),
          ]),
        ]),
      ),
    );
  }
}
