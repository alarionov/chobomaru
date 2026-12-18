// Settings > Model (2026-12-12): the switch "AI model on this phone" with the model's size and the free
// space always shown, "Delete model file" and "Remove student add-on" as their own explicit actions with a
// confirm (never a side effect of the switch), and "Get the model" (GetModelPage: the cable push explained,
// Import from Files through the system document picker, the free-space tip before any fetch).
import 'dart:async';

import 'package:file_picker/file_picker.dart' show FilePicker, FileType;
import 'package:material_ui/material_ui.dart';

import '../../app/app_model.dart' show modelFileName;
import '../../app/app_scope.dart' show AppServices;
import '../../app/build_flags.dart';
import '../../app/model_delivery.dart' show ModelDeliveryKind, PackHost, kModelDeliveryKind;
import '../../app/model_files.dart';
import '../../app/packs/pack_delivery.dart';
import '../../app/storage_full.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/brand_progress.dart';
import '../packs/ai_model_card.dart';

/// The model loading: a long wait with nothing else to look at (BrandProgress.long, the mascot).
const _loadingWait = Padding(
    padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Center(child: BrandProgress.long(key: ValueKey('model_loading_wait'), size: 96)));

class ModelSection extends StatefulWidget {
  const ModelSection({super.key, required this.m, this.pickFile, this.kind = kModelDeliveryKind, this.store = kStoreBuild, this.locked = false});
  final ModelFileServices m;

  /// Packs: Settings opened from the subscribe screen (no subscription yet): the download is offered after
  /// subscribing, as the subscribe screen says.
  final bool locked;

  /// Bundled: the model is part of the app; the switch stays, no delete, add-on removal, import or Check again.
  final ModelDeliveryKind kind;

  /// The store build: no student add-on removal and no cable push (developer-only).
  final bool store;

  /// The document picker (tests pass a fake); returns the picked file's path or null.
  final Future<String?> Function()? pickFile;
  @override
  State<ModelSection> createState() => _ModelSectionState();
}

class _ModelSectionState extends State<ModelSection> {
  ModelFileServices get m => widget.m;
  bool _working = false;
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    m.addListener(_changed);
    if (m.freeBytes == null) unawaited(m.refreshFreeSpace());
  }

  @override
  void dispose() {
    m.removeListener(_changed);
    _tick?.cancel();
    super.dispose();
  }

  DateTime? _loadSeen;
  void _changed() {
    if (!mounted) return;
    if (m.modelLoading) {
      _loadSeen ??= DateTime.now();
      _tick ??= Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
    } else {
      _loadSeen = null;
      _tick?.cancel();
      _tick = null;
    }
    setState(() {});
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<bool> _confirm(String title, String body, String yes, Key key) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(body)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: Text(MaterialLocalizations.of(c).cancelButtonLabel)),
            FilledButton(
              key: key,
              style: FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error, foregroundColor: Theme.of(c).colorScheme.onError),
              onPressed: () => Navigator.pop(c, true),
              child: Text(yes),
            ),
          ],
        ),
      ) ==
      true;

  Future<void> _deleteModel() async {
    final l = AppLocalizations.of(context)!;
    final bytes = m.modelFilesBytes;
    final body = widget.store ? l.modelDeleteBodyStore : l.modelDeleteBody;
    if (!await _confirm(l.modelDeleteTitle, body(modelFileName, gb(m.modelSize ?? kModelBytes)), l.modelDeleteConfirm,
        const ValueKey('model_delete_confirm'))) {
      return;
    }
    setState(() => _working = true);
    try {
      await m.deleteModelFiles();
      if (mounted) _snack(l.modelDeleted(gb(bytes)));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _removeAdapter() async {
    final l = AppLocalizations.of(context)!;
    final size = gb(m.adapterBytes ?? 0);
    if (!await _confirm(l.modelAdapterTitle, l.modelAdapterBody(size), l.modelAdapterConfirm, const ValueKey('adapter_remove_confirm'))) return;
    setState(() => _working = true);
    try {
      await m.removeAdapter();
      if (mounted) _snack(l.modelAdapterRemoved);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  /// Why the model is not loaded now (lib/app/app_scope.dart AppServices.modelBlock): null | device | failed.
  String? get _block => m is AppServices ? (m as AppServices).modelBlock : null;

  /// One plain sentence for a blocked model; "Try again" after a failed load (never below the memory floor).
  Widget? _blockNote(AppLocalizations l, ThemeData theme) {
    final b = _block;
    if (b == null || !m.modelPresent) return null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(b == 'device' ? l.modelDeviceTooSmall : l.modelLoadFailed, key: const ValueKey('model_block'), style: theme.textTheme.bodyMedium),
        if (b == 'failed')
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: OutlinedButton(
              key: const ValueKey('model_try_again'),
              onPressed: _working ? null : () => (m as AppServices).retryModelLoad(),
              child: Text(l.modelTryAgain),
            ),
          ),
      ]),
    );
  }

  void _getModel() =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => GetModelPage(m: m, pickFile: widget.pickFile, store: widget.store)));

  Future<void> _deletePacks() async {
    final l = AppLocalizations.of(context)!;
    final size = kPacksSize;
    if (!await _confirm(l.packsDelete, l.packsDeleteBody(size), l.packsDelete, const ValueKey('model_delete_confirm'))) return;
    setState(() => _working = true);
    try {
      await m.deleteModelFiles();
      if (mounted) _snack(l.packsDeleted);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  bool get _notifyOn => m is AppServices && (m as AppServices).prefs['pack_notify'] == true;

  /// The opt-in notification (default off): on asks iOS for permission first, and is saved only when granted.
  Future<void> _setNotify(PackDelivery d, bool on) async {
    final l = AppLocalizations.of(context)!;
    if (m is! AppServices) return;
    if (on && !await d.requestNotifications()) {
      if (mounted) _snack(l.packsNotifyDenied);
      return;
    }
    await (m as AppServices).setPref('pack_notify', on ? true : null);
    if (mounted) setState(() {});
  }

  /// Packs (store-packs build): the one AI model card (download, progress, check, failure), and when the model is
  /// on this iPhone the enable switch and Delete AI model. The opt-in notification switch while it can download.
  Widget _packs(AppLocalizations l, ThemeData theme, String state, PackDelivery d) {
    final ready = d.aiState == AiModelState.ready;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: AiModelCard(delivery: d, locked: widget.locked, onDelete: m.deleteModelFiles)),
      if (!ready && d.usageBytes > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Text(l.packsUsage(gb(d.usageBytes)), key: const ValueKey('pack_usage'), style: theme.textTheme.bodySmall),
        ),
      if (ready) ...[
        SwitchListTile(
          key: const ValueKey('model_switch'),
          secondary: Icon(Icons.memory, color: m.modelEnabled ? theme.colorScheme.primary : theme.colorScheme.outline),
          title: Text(l.packsTitle),
          // the space every pack of ours takes (the current pair, plus an old one not removed yet)
          subtitle: Text('$state\n${l.packsSaved(gb(d.usageBytes))}', key: const ValueKey('model_state')),
          isThreeLine: true,
          value: m.modelEnabled,
          onChanged: _working ? null : (v) => m.setModelEnabled(v),
        ),
        if (m.modelLoading) _loadingWait,
        ?_blockNote(l, theme),
        if (!m.modelEnabled)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: Text(l.modelOffNote, key: const ValueKey('model_off_note'), style: theme.textTheme.bodySmall),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const ValueKey('model_delete'),
              style: OutlinedButton.styleFrom(foregroundColor: theme.colorScheme.error),
              onPressed: _working ? null : _deletePacks,
              icon: const Icon(Icons.delete_outline),
              label: Text(l.packsDelete),
            ),
          ),
        ),
      ],
      if (d.aiState == AiModelState.notDownloaded || d.aiState == AiModelState.downloading || d.aiState == AiModelState.failed)
        SwitchListTile(
          key: const ValueKey('pack_notify'),
          title: Text(l.packsNotify),
          subtitle: Text(l.packsNotifySubtitle),
          value: _notifyOn,
          onChanged: (v) => _setNotify(d, v),
        ),
      if (_working) const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 0), child: LinearProgressIndicator()),
    ]);
  }

  /// The bundled model (the store build): "included in the app", its size and state, and the enable switch (off
  /// unloads it, on loads it). Nothing to get, import, delete, remove or check again, and no free-space figure.
  Widget _bundled(AppLocalizations l, ThemeData theme, String state, String size) {
    final present = m.modelPresent;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SwitchListTile(
        key: const ValueKey('model_switch'),
        secondary: Icon(Icons.memory,
            key: const ValueKey('model_bundled'),
            color: !present
                ? theme.colorScheme.error
                : m.modelEnabled
                    ? theme.colorScheme.primary
                    : theme.colorScheme.outline),
        title: Text(l.modelBundledTitle),
        subtitle: Text(present ? '$state\n${l.modelBundledIncluded(size)}' : l.modelBundledMissing, key: const ValueKey('model_state')),
        isThreeLine: present,
        value: present && m.modelEnabled,
        onChanged: !present || _working ? null : (v) => m.setModelEnabled(v),
      ),
      if (m.modelLoading) _loadingWait,
      ?_blockNote(l, theme),
      if (present && !m.modelEnabled)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text(l.modelOffNote, key: const ValueKey('model_off_note'), style: theme.textTheme.bodySmall),
        ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final present = m.modelPresent;
    final size = gb(m.modelSize ?? kModelBytes);
    final free = m.freeBytes;
    final state = !present
        ? l.modelStateMissing
        : !m.modelEnabled
            ? l.modelStateOff
            : m.modelLoading
                ? l.modelStateLoading('${_loadSeen == null ? 0 : DateTime.now().difference(_loadSeen!).inSeconds}')
                : m.modelLoaded
                    ? l.modelStateOn
                    : l.modelStateOnNotLoaded;
    if (widget.kind == ModelDeliveryKind.bundled) return _bundled(l, theme, state, size);
    if (widget.kind == ModelDeliveryKind.packs && m is PackHost && (m as PackHost).packDelivery is PackDelivery) {
      return _packs(l, theme, state, (m as PackHost).packDelivery as PackDelivery);
    }
    final adapter = widget.store ? null : m.adapterBytes;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SwitchListTile(
        key: const ValueKey('model_switch'),
        secondary: Icon(present ? Icons.memory : Icons.memory_outlined, color: present && m.modelEnabled ? theme.colorScheme.primary : theme.colorScheme.outline),
        title: Text(l.modelSwitchTitle),
        subtitle: Text('$state\n${free == null ? l.modelSizeFreeUnknown(size) : l.modelSizeFree(size, gb(free))}', key: const ValueKey('model_state')),
        isThreeLine: true,
        value: present && m.modelEnabled,
        onChanged: _working
            ? null
            : (v) async {
                if (v && !present) {
                  if (!m.modelEnabled) await m.setModelEnabled(true);
                  _getModel();
                  return;
                }
                await m.setModelEnabled(v);
              },
      ),
      if (m.modelLoading) _loadingWait,
      ?_blockNote(l, theme),
      if (!present || !m.modelEnabled)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
          child: Text(present ? l.modelOffNote : l.modelMissingNote, key: const ValueKey('model_off_note'), style: theme.textTheme.bodySmall),
        ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
        child: Wrap(spacing: 8, runSpacing: 8, children: [
          if (!present) FilledButton.icon(key: const ValueKey('model_get'), onPressed: _getModel, icon: const Icon(Icons.folder_open), label: Text(l.modelGet)),
          OutlinedButton(key: const ValueKey('recheck'), onPressed: _working ? null : m.recheckModel, child: Text(l.modelCheckAgain)),
          if (present)
            OutlinedButton.icon(
              key: const ValueKey('model_delete'),
              style: OutlinedButton.styleFrom(foregroundColor: theme.colorScheme.error),
              onPressed: _working ? null : _deleteModel,
              icon: const Icon(Icons.delete_outline),
              label: Text(l.modelDeleteButton(gb(m.modelFilesBytes))),
            ),
          if (adapter != null)
            OutlinedButton.icon(
              key: const ValueKey('adapter_remove'),
              onPressed: _working ? null : _removeAdapter,
              icon: const Icon(Icons.remove_circle_outline),
              label: Text(l.modelAdapterButton(gb(adapter))),
            ),
        ]),
      ),
      // what "Check again" does, in one plain line
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
        child: Text(l.modelCheckAgainHint, key: const ValueKey('recheck_hint'), style: theme.textTheme.bodySmall),
      ),
      if (_working) const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 0), child: LinearProgressIndicator()),
    ]);
  }
}

/// The inline, non-blocking space tip: tight (Continue / Not now) or not enough (how much to free, no
/// attempt). Nothing for ok / unknown.
class SpaceTip extends StatelessWidget {
  const SpaceTip({super.key, required this.check, this.onContinue, this.onNotNow});
  final SpaceCheck check;
  final VoidCallback? onContinue, onNotNow;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final c = check;
    final short = c.verdict == SpaceVerdict.notEnough;
    if (c.verdict != SpaceVerdict.tight && !short) return const SizedBox.shrink();
    final fg = short ? theme.colorScheme.onErrorContainer : theme.colorScheme.onTertiaryContainer;
    return Card(
      key: ValueKey(short ? 'space_short' : 'space_tight'),
      color: short ? theme.colorScheme.errorContainer : theme.colorScheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(short ? Icons.storage : Icons.info_outline, color: fg),
            const SizedBox(width: 8),
            Expanded(child: Text(short ? l.spaceShortTitle : l.spaceTightTitle, style: theme.textTheme.titleMedium?.copyWith(color: fg))),
          ]),
          const SizedBox(height: 6),
          Text(
            short ? l.spaceShortBody(gb(c.free!), gb(c.need), gb(c.toFree)) : l.spaceTightBody(gb(c.free!), gb(c.need), gb(c.left!)),
            style: TextStyle(color: fg),
          ),
          if (!short)
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton(key: const ValueKey('space_not_now'), onPressed: onNotNow, child: Text(l.spaceNotNow)),
              FilledButton.tonal(key: const ValueKey('space_continue'), onPressed: onContinue, child: Text(l.spaceContinue)),
            ]),
        ]),
      ),
    );
  }
}

/// The system document picker (file_picker: UIDocumentPickerViewController with asCopy on iOS; no usage
/// description keys, no network).
Future<String?> pickModelFile() async {
  // path only: the file is not read into memory (the import copies it in chunks with progress)
  final f = await FilePicker.pickFile(type: FileType.any);
  return f?.path;
}

class GetModelPage extends StatefulWidget {
  const GetModelPage({super.key, required this.m, this.pickFile, this.store = kStoreBuild});
  final ModelFileServices m;
  final Future<String?> Function()? pickFile;

  /// The store build: no "by cable from the Mac" section (developer-only model push).
  final bool store;
  @override
  State<GetModelPage> createState() => GetModelPageState();
}

class GetModelPageState extends State<GetModelPage> {
  ModelFileServices get m => widget.m;

  /// The space tip shown (tight / not enough), or null.
  SpaceCheck? tip;
  bool copying = false;
  int done = 0, total = 0;
  String? message;
  Completer<void>? _stop;

  @override
  void initState() {
    super.initState();
    m.addListener(_changed);
  }

  @override
  void dispose() {
    m.removeListener(_changed);
    super.dispose();
  }

  void _changed() => mounted ? setState(() {}) : null;

  /// Import from Files: the space rule first (two copies at the peak), then the picker, then the copy.
  Future<void> startImport() async {
    final c = await m.spaceFor(const FilesSource());
    if (!mounted) return;
    switch (c.verdict) {
      case SpaceVerdict.ok || SpaceVerdict.unknown:
        setState(() => tip = null);
        await _pickAndCopy();
      case SpaceVerdict.tight || SpaceVerdict.notEnough:
        setState(() {
          tip = c;
          message = null;
        });
    }
  }

  Future<void> _pickAndCopy() async {
    final l = AppLocalizations.of(context)!;
    setState(() => tip = null);
    String? path;
    try {
      path = await (widget.pickFile ?? pickModelFile)();
    } catch (e) {
      setState(() => message = failText(l, e, l.modelImportFailed));
      return;
    }
    if (path == null || !mounted) return;
    setState(() {
      copying = true;
      done = 0;
      total = 0;
      message = null;
    });
    _stop = Completer<void>();
    final r = await m.importModel(path, onProgress: (d, t) {
      if (!mounted) return;
      setState(() {
        done = d;
        total = t;
      });
    }, cancel: _stop!.future);
    if (!mounted) return;
    setState(() {
      copying = false;
      message = switch (r.end) {
        ImportEnd.done => l.modelImportDone,
        ImportEnd.notGguf => l.modelImportNotGguf,
        ImportEnd.wrongModel => l.modelImportWrong,
        ImportEnd.noSpace => l.modelImportNoSpace,
        ImportEnd.cancelled => l.modelImportCancelled,
        ImportEnd.failed => failText(l, r.detail, l.modelImportFailed),
      };
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(l.modelGetTitle)),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(l.modelGetIntro(modelFileName, gb(kModelBytes)), style: theme.textTheme.bodyLarge),
        const SizedBox(height: 8),
        Text(m.freeBytes == null ? l.modelSizeFreeUnknown(gb(kModelBytes)) : l.modelSizeFree(gb(kModelBytes), gb(m.freeBytes!)),
            key: const ValueKey('get_free'), style: theme.textTheme.bodySmall),
        if (!widget.store) ...[
        const SizedBox(height: 20),
        Text(l.modelCableTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(l.modelCableBody, key: const ValueKey('cable_body')),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(
              key: const ValueKey('get_recheck'),
              onPressed: () async {
                await m.recheckModel();
                if (m.modelPresent && context.mounted) Navigator.of(context).pop();
              },
              child: Text(l.modelCheckAgain)),
        ),
        ],
        const SizedBox(height: 20),
        Text(l.modelFilesTitle, style: theme.textTheme.titleMedium),
        const SizedBox(height: 6),
        Text(l.modelFilesBody),
        const SizedBox(height: 8),
        if (copying) ...[
          LinearProgressIndicator(key: const ValueKey('import_progress'), value: total == 0 ? null : done / total),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(child: Text(l.modelImportProgress(gb(done), gb(total == 0 ? kModelBytes : total)))),
            TextButton(key: const ValueKey('import_stop'), onPressed: () => _stop?.isCompleted == false ? _stop!.complete() : null, child: Text(l.modelImportCancel)),
          ]),
        ] else
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              key: const ValueKey('import_files'),
              onPressed: startImport, // checks the space again each time (never starts a copy that cannot finish)
              icon: const Icon(Icons.folder_open),
              label: Text(l.modelImport),
            ),
          ),
        // the space tip right under the button it answers (inline, never a modal)
        if (tip != null) Padding(padding: const EdgeInsets.only(top: 8), child: SpaceTip(check: tip!, onContinue: _pickAndCopy, onNotNow: () => setState(() => tip = null))),
        if (message != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(message!, key: const ValueKey('import_message'))),
      ]),
    );
  }
}
