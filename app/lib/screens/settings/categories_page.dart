// Settings > Categories: the book's categories by group, with the fixed-cost group shown read-only (fixed costs
// and "mark as fixed" live under Summary > Fixed; a plain sentence points there). Add (a name and a group; a new
// id the book never used), rename, delete (the entries move to a category the user picks; the count is shown
// before the one confirm; one Undo), a link to the Budgets screen (budgets_page.dart: every category's monthly
// budget, from this month on; budgets are edited there, not here) and a link to Rules. No reorder in v1. Core calls:
// lib/store/category_store.dart.
import 'package:material_ui/material_ui.dart';

import '../../app/plain_error.dart' show logRaw;
import '../../chat/chat_book.dart';
import '../../l10n/app_localizations.dart';
import '../../store/category_store.dart';
import '../../ui/brand_progress.dart';
import '../../ui/display_names.dart';
import 'budgets_page.dart';
import 'rules_page.dart';

class CategoriesPage extends StatefulWidget {
  const CategoriesPage({super.key, required this.store, this.rulesBook, this.onChanged, this.clock = DateTime.now});
  final CategoryStore store;

  /// The book behind the Rules link (null: the link is off).
  final ChatBook? rulesBook;

  /// After every change and Undo (the app's book revision: Summary, Book and pickers reload).
  final VoidCallback? onChanged;
  final DateTime Function() clock;

  @override
  State<CategoriesPage> createState() => _CategoriesPageState();
}

class _CategoriesPageState extends State<CategoriesPage> {
  CategoryTree? _tree;
  bool _failed = false;
  bool _working = false;

  CategoryStore get _store => widget.store;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final tree = await _store.categories();
      if (!mounted) return;
      setState(() {
        _tree = tree;
        _failed = false;
      });
    } catch (e) {
      logRaw('categories', e);
      if (mounted) setState(() => _failed = true);
    }
  }

  void _changed() {
    widget.onChanged?.call();
    _load();
  }

  String _name(CategoryEntry c) => displayCategory(context, c.id, c.label);

  void _snack(String text, {bool undo = false}) {
    final l = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
      content: Text(text),
      action: undo
          ? SnackBarAction(
              key: const Key('cat-undo'),
              label: l.catUndo,
              onPressed: () async {
                try {
                  await _store.undo();
                  messenger.showSnackBar(SnackBar(content: Text(l.catUndone)));
                } catch (e) {
                  logRaw('category undo', e);
                  messenger.showSnackBar(SnackBar(content: Text(l.catUndoFailed)));
                }
                _changed();
              },
            )
          : null,
    ));
  }

  /// A name no other live category shows (as displayed, case and spaces ignored).
  bool _nameTaken(String name, {String? except}) {
    String k(String s) => s.replaceAll(RegExp(r'\s'), '').toLowerCase();
    return _tree!.live.any((c) => c.id != except && (k(_name(c)) == k(name) || k(c.label) == k(name)));
  }

  // ---- add ----

  Future<void> _add() async {
    final l = AppLocalizations.of(context)!;
    final groups = [for (final c in _tree!.live) if (!c.fixed && c.parent == null) c];
    final r = await showDialog<(String, String?)>(
      context: context,
      builder: (c) => _NameDialog(
        title: l.catAddTitle,
        confirm: l.catAddConfirm,
        validate: (s) => s.trim().isEmpty ? l.catErrName : (_nameTaken(s.trim()) ? l.catErrSameName : null),
        groups: [(null, l.catGroupNone), for (final g in groups) (g.id, _name(g))],
      ),
    );
    if (r == null || !mounted) return;
    final (label, parent) = r;
    await _do(() async {
      await _store.add(id: nextCategoryId(_tree!.usedIds), label: label, parent: parent, at: widget.clock());
      _snack(l.catAdded(label), undo: true);
    }, refused: l.catAddRefused);
  }

  // ---- rename ----

  Future<void> _rename(CategoryEntry c) async {
    final l = AppLocalizations.of(context)!;
    final r = await showDialog<(String, String?)>(
      context: context,
      builder: (_) => _NameDialog(
        title: l.catRenameTitle(_name(c)),
        confirm: l.catRenameConfirm,
        initial: _name(c),
        validate: (s) => s.trim().isEmpty ? l.catErrName : (_nameTaken(s.trim(), except: c.id) ? l.catErrSameName : null),
      ),
    );
    if (r == null || !mounted || r.$1 == _name(c)) return;
    await _do(() async {
      await _store.setLabel(c.id, r.$1, widget.clock());
      _snack(l.catRenamed(r.$1), undo: true);
    });
  }

  // ---- delete ----

  Future<void> _delete(CategoryEntry c) async {
    final l = AppLocalizations.of(context)!;
    final targets = [for (final x in _tree!.live) if (!x.fixed && x.id != c.id) x];
    if (targets.isEmpty) {
      _snack(l.catNoTarget);
      return;
    }
    final target = await showDialog<String>(
      context: context,
      builder: (_) => _DeleteDialog(
        name: _name(c),
        targets: [for (final x in targets) (x.id, _name(x))],
        initial: targets.any((x) => x.id == 'other') ? 'other' : targets.first.id,
        count: _store.entriesIn(c.id, hasChildren: _tree!.hasChildren(c.id)),
      ),
    );
    if (target == null || !mounted) return;
    await _do(() async {
      final r = await _store.delete(c.id, target, widget.clock());
      _snack(l.catDeleted(r.rows, _name(c)), undo: true);
    });
  }

  // ---- budgets: the shared Budgets screen, from this month on ----

  Future<void> _budgets() => openBudgetsPage(context, store: _store, month: widget.clock(), onChanged: _changed, clock: widget.clock);

  Future<void> _do(Future<void> Function() f, {String? refused}) async {
    final l = AppLocalizations.of(context)!;
    setState(() => _working = true);
    try {
      await f();
      _changed();
    } on CategoryRefused catch (e) {
      logRaw('category change', e);
      _snack(e.code == 'conflict' && refused != null ? refused : l.catFailed);
      await _load();
    } catch (e) {
      logRaw('category change', e);
      _snack(l.catFailed);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  /// A category's actions: rename, delete, Close. A fixed-cost category only points to Summary > Fixed.
  Future<void> _open(CategoryEntry c) async {
    final l = AppLocalizations.of(context)!;
    final t = Theme.of(context);
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (s) => SingleChildScrollView(
        key: const Key('cat-sheet'),
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text(_name(c), style: t.textTheme.titleLarge)),
          if (c.fixed)
            Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text(l.catFixedNote, key: const Key('cat-fixed-note')))
          else ...[
            ListTile(
              key: const Key('cat-action-rename'),
              leading: const Icon(Icons.edit_outlined),
              title: Text(l.catRename),
              onTap: () => Navigator.of(s).pop('rename'),
            ),
            ListTile(
              key: const Key('cat-action-delete'),
              leading: Icon(Icons.delete_outline, color: t.colorScheme.error),
              title: Text(l.catDelete, style: TextStyle(color: t.colorScheme.error)),
              onTap: () => Navigator.of(s).pop('delete'),
            ),
          ],
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: TextButton(
                key: const Key('cat-sheet-close'),
                style: TextButton.styleFrom(minimumSize: const Size(64, 48)),
                onPressed: () => Navigator.of(s).pop(),
                child: Text(l.catClose),
              ),
            ),
          ),
        ]),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'rename':
        await _rename(c);
      case 'delete':
        await _delete(c);
    }
  }

  Widget _header(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
        child: Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
      );

  Widget _row(CategoryEntry c, {required int depth}) {
    return ListTile(
      key: ValueKey('cat_${c.id}'),
      minTileHeight: 48,
      contentPadding: EdgeInsetsDirectional.only(start: 16.0 + 24 * depth, end: 16),
      title: Text(_name(c)),
      trailing: c.fixed ? null : const Icon(Icons.chevron_right),
      enabled: !_working,
      onTap: () => _open(c),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final tree = _tree;
    Widget body;
    if (_failed) {
      body = Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(l.catLoadFailed, key: const Key('cat-failed'))));
    } else if (tree == null) {
      body = const Center(child: BrandProgress.short(size: 32));
    } else {
      int depth(CategoryEntry c) {
        var d = 0;
        for (var p = c.parent; p != null && d < 20; p = tree.byId(p)?.parent) {
          d++;
        }
        return d;
      }

      final variable = [for (final c in tree.live) if (!c.fixed) c];
      final fixed = [for (final c in tree.live) if (c.fixed) c];
      final fixedRoot = fixed.where((c) => c.parent == null || !(tree.byId(c.parent!)?.fixed ?? false)).toList();
      body = ListView(key: const Key('cat-list'), padding: const EdgeInsets.only(bottom: 200), children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 0), child: Text(l.catIntro)),
        if (_working) const LinearProgressIndicator(),
        _header(l.catYours),
        for (final c in variable) _row(c, depth: depth(c)),
        if (fixed.isNotEmpty) ...[
          _header(fixedRoot.length == 1 ? _name(fixedRoot.single) : l.summaryPageFixed),
          Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 4), child: Text(l.catFixedNote, key: const Key('cat-fixed-section-note'))),
          for (final c in fixed)
            if (!fixedRoot.contains(c) || fixedRoot.length > 1) _row(c, depth: depth(c) - 1 < 0 ? 0 : depth(c) - 1),
        ],
        const Divider(height: 32),
        ListTile(
          key: const Key('cat-budgets'),
          minTileHeight: 48,
          leading: const Icon(Icons.savings_outlined),
          title: Text(l.budgetsTitle),
          subtitle: Text(l.budgetsSettingsSubtitle),
          trailing: const Icon(Icons.chevron_right),
          enabled: !_working,
          onTap: _budgets,
        ),
        ListTile(
          key: const Key('cat-rules'),
          minTileHeight: 48,
          leading: const Icon(Icons.rule),
          title: Text(l.catRules),
          subtitle: Text(l.catRulesSubtitle),
          enabled: widget.rulesBook != null,
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RulesPage(book: widget.rulesBook!))),
        ),
      ]);
    }
    return Scaffold(
      appBar: AppBar(title: Text(l.catTitle)),
      body: body,
      floatingActionButton: tree == null
          ? null
          : FloatingActionButton.extended(
              key: const Key('cat-add'),
              onPressed: _working ? null : _add,
              icon: const Icon(Icons.add),
              label: Text(l.catAdd),
            ),
    );
  }
}

/// A name (and, for a new category, its group). Cancel / confirm; the name is checked on confirm.
class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title, required this.confirm, required this.validate, this.initial = '', this.groups});
  final String title, confirm, initial;
  final String? Function(String) validate;
  final List<(String?, String)>? groups;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.initial);
  String? _group;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _ok() {
    final e = widget.validate(_name.text);
    if (e != null) {
      setState(() => _error = e);
      return;
    }
    Navigator.of(context).pop((_name.text.trim(), _group));
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final groups = widget.groups;
    return AlertDialog(
      key: const Key('cat-name-dialog'),
      title: Text(widget.title),
      scrollable: true,
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          key: const Key('cat-name'),
          controller: _name,
          autofocus: true,
          maxLength: 40,
          decoration: InputDecoration(labelText: l.catName, errorText: _error, errorMaxLines: 3),
          onSubmitted: (_) => _ok(),
        ),
        if (groups != null && groups.length > 1) ...[
          const SizedBox(height: 8),
          DropdownButtonFormField<String?>(
            key: const Key('cat-group'),
            isExpanded: true,
            initialValue: _group,
            decoration: InputDecoration(labelText: l.catGroup),
            items: [for (final (id, name) in groups) DropdownMenuItem(value: id, child: Text(name, overflow: TextOverflow.ellipsis))],
            onChanged: (v) => setState(() => _group = v),
          ),
        ],
      ]),
      actions: [
        TextButton(key: const Key('cat-name-cancel'), onPressed: () => Navigator.of(context).pop(), child: Text(l.shellCancel)),
        FilledButton(key: const Key('cat-name-ok'), onPressed: _ok, child: Text(widget.confirm)),
      ],
    );
  }
}

/// Delete: where the entries go, how many move (counted before the confirm), one confirm.
class _DeleteDialog extends StatefulWidget {
  const _DeleteDialog({required this.name, required this.targets, required this.initial, required this.count});
  final String name;
  final List<(String, String)> targets;
  final String initial;
  final Future<int> count;

  @override
  State<_DeleteDialog> createState() => _DeleteDialogState();
}

class _DeleteDialogState extends State<_DeleteDialog> {
  late String _target = widget.initial;
  int? _count;
  bool _countFailed = false;

  @override
  void initState() {
    super.initState();
    widget.count.then((n) {
      if (mounted) setState(() => _count = n);
    }, onError: (Object e) {
      logRaw('category entries count', e);
      if (mounted) setState(() => _countFailed = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final t = Theme.of(context);
    final targetName = widget.targets.firstWhere((x) => x.$1 == _target).$2;
    return AlertDialog(
      key: const Key('cat-delete-dialog'),
      title: Text(l.catDeleteTitle(widget.name)),
      scrollable: true,
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        DropdownButtonFormField<String>(
          key: const Key('cat-delete-target'),
          isExpanded: true,
          initialValue: _target,
          decoration: InputDecoration(labelText: l.catDeleteMoveTo),
          items: [for (final (id, name) in widget.targets) DropdownMenuItem(value: id, child: Text(name, overflow: TextOverflow.ellipsis))],
          onChanged: (v) => setState(() => _target = v ?? _target),
        ),
        const SizedBox(height: 16),
        Text(
          _countFailed ? l.catFailed : (_count == null ? l.catDeleteCounting : l.catDeleteCount(_count!, targetName)),
          key: const Key('cat-delete-count'),
          style: t.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Text(l.catDeleteRules),
      ]),
      actions: [
        TextButton(key: const Key('cat-delete-cancel'), onPressed: () => Navigator.of(context).pop(), child: Text(l.shellCancel)),
        FilledButton(
          key: const Key('cat-delete-confirm'),
          style: FilledButton.styleFrom(backgroundColor: t.colorScheme.error, foregroundColor: t.colorScheme.onError),
          // the count is shown before the one confirm
          onPressed: _count == null ? null : () => Navigator.of(context).pop(_target),
          child: Text(l.catDeleteConfirm),
        ),
      ],
    );
  }
}
