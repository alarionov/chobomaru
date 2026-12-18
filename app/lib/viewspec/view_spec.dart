// Declarative view spec (docs/view-spec.md): which blocks a screen shows, in what order, reading which
// fields of the core's period document. Screens render the spec and compute nothing. The chat model
// will edit it through a tool, so: versioned, validated with readable errors, unknown blocks degrade to
// an "unsupported block" card instead of failing. Pure Dart (no Flutter), usable from tools and tests.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show ChangeNotifier;

/// The version this build writes. Version 1 (`{"version":1,"blocks":[...]}`) still loads, as one page.
const viewSpecVersion = 2;
const viewSpecVersions = [1, 2];

const periodKinds = ['month', 'quarter', 'year_to_date', 'year'];

/// Block types this build can draw.
const knownBlockTypes = ['totals', 'donut', 'budget_bars', 'bars', 'month_trend', 'table'];

/// One kind of content per page (owner rule): a page holds chart blocks or table blocks, never both.
const chartBlockTypes = ['donut', 'bars', 'budget_bars', 'month_trend'];
const tableBlockTypes = ['table', 'totals'];

/// `money` = the amount in the row's own `currency` (its minor units), e.g. `USD 1,234.00`; yen when
/// the row has no currency or it is JPY.
const formats = ['yen', 'int', 'text', 'money'];
const barLabels = ['none', 'category', 'payment_method', 'source'];

/// Page-level actions the screen draws under a page's blocks.
const pageActions = ['fixed_costs'];

const maxPages = 5;

/// What a path in the period document holds (the validator's schema, store-and-periods.md "Periods").
enum PathType { number, text, mapNumber, mapObject, list }

class PathInfo {
  const PathInfo(this.type, [this.fields = const [], this.groupRows]);
  final PathType type;

  /// For mapObject / list: the names valid inside each entry.
  final List<String> fields;

  /// For a list of groups (`foreign`): the path of the group whose entries are the rows (`items`).
  final String? groupRows;
}

/// Fields of a fixed-cost item (store-and-periods.md "Fixed costs, budgets and rates").
const fixedItemFields = [
  'id', 'label', 'currency', 'budget', 'actual', 'budget_original', 'actual_original', 'payment_method', 'account',
];

const periodPaths = <String, PathInfo>{
  'kind': PathInfo(PathType.text),
  'start': PathInfo(PathType.text),
  'end': PathInfo(PathType.text),
  'total': PathInfo(PathType.number),
  'refunds': PathInfo(PathType.number),
  'claim_total': PathInfo(PathType.number),
  'rows': PathInfo(PathType.number),
  'flagged': PathInfo(PathType.number),
  'deleted_duplicates': PathInfo(PathType.number),
  'rejected': PathInfo(PathType.number),
  'budget_total': PathInfo(PathType.number),
  'budgeted_actual': PathInfo(PathType.number),
  'pending.rows': PathInfo(PathType.number),
  'pending.amount': PathInfo(PathType.number),
  'by_category': PathInfo(PathType.mapObject, ['actual', 'budget', 'remaining', 'over']),
  'by_group': PathInfo(PathType.mapObject, ['actual', 'budget', 'remaining', 'over']),
  // やりくり費: by_category without fixed rows, and its totals (variable_budget = budget_total)
  'variable_by_category': PathInfo(PathType.mapObject, ['actual', 'budget', 'remaining', 'over']),
  'variable_budget': PathInfo(PathType.number),
  'variable_actual': PathInfo(PathType.number),
  'variable_remaining': PathInfo(PathType.number),
  'by_payment_method': PathInfo(PathType.mapNumber),
  'by_source': PathInfo(PathType.mapNumber),
  'top_shops': PathInfo(PathType.list, ['store', 'amount', 'rows']),
  // with_fixed (the app always asks for it): fixed costs, one block per foreign currency, 支出計
  'budget_all': PathInfo(PathType.number),
  'actual_all': PathInfo(PathType.number),
  'fixed.total_budget': PathInfo(PathType.number),
  'fixed.total_actual': PathInfo(PathType.number),
  'fixed.items': PathInfo(PathType.list, fixedItemFields),
  'foreign': PathInfo(PathType.list, fixedItemFields, 'items'),
};

/// Entry fields of a map path, usable as table columns: `key` (the id, shown through `labels`) and,
/// for a map of numbers, `value`.
List<String> mapFields(PathInfo info) =>
    ['key', if (info.type == PathType.mapNumber) 'value', if (info.type == PathType.mapObject) ...info.fields];

/// Fields of a group in a list of groups (`foreign`): usable in a group's subtotal row.
const groupFields = ['currency', 'budget_original', 'actual_original'];

class ViewBlock {
  ViewBlock({required this.type, this.id, this.title, this.kinds, required this.props});

  final String type;
  final String? id;

  /// Literal text or a known label key (docs/view-spec.md); null = the block's default title.
  final String? title;

  /// Show only for these period kinds; null = all.
  final List<String>? kinds;

  /// The rest of the block's JSON (path, fields, columns, ...).
  final Map<String, Object?> props;

  bool get supported => knownBlockTypes.contains(type);

  bool shownFor(String kind) => kinds == null || kinds!.contains(kind);

  String? str(String key) => props[key] is String ? props[key] as String : null;

  List<Map<String, Object?>> maps(String key) {
    final v = props[key];
    return v is List ? [for (final e in v) if (e is Map) e.cast<String, Object?>()] : const [];
  }

  factory ViewBlock.fromJson(Map<String, Object?> j) {
    final props = Map<String, Object?>.of(j)..removeWhere((k, _) => const {'type', 'id', 'title', 'kinds'}.contains(k));
    final k = j['kinds'];
    return ViewBlock(
      type: j['type'] is String ? j['type'] as String : '?',
      id: j['id'] is String ? j['id'] as String : null,
      title: j['title'] is String ? j['title'] as String : null,
      kinds: k is List ? [for (final e in k) e.toString()] : null,
      props: props,
    );
  }

  Map<String, Object?> toJson() => {
        'type': type,
        if (id != null) 'id': id,
        if (title != null) 'title': title,
        if (kinds != null) 'kinds': kinds,
        ...props,
      };
}

/// One page of a screen: the Summary's segmented control shows one segment per page.
class ViewPage {
  ViewPage({required this.id, this.title, required this.blocks, this.actions = const []});

  final String id;

  /// Literal text or a known label key; null = the id.
  final String? title;
  final List<ViewBlock> blocks;

  /// Page-level actions ([pageActions]), drawn under the blocks.
  final List<String> actions;

  factory ViewPage.fromJson(Map<String, Object?> j, int index) => ViewPage(
        id: j['id'] is String ? j['id'] as String : 'page${index + 1}',
        title: j['title'] is String ? j['title'] as String : null,
        blocks: _blocksOf(j['blocks']),
        actions: [if (j['actions'] is List) for (final a in j['actions'] as List) '$a'],
      );

  Map<String, Object?> toJson() => {
        'id': id,
        if (title != null) 'title': title,
        'blocks': [for (final b in blocks) b.toJson()],
        if (actions.isNotEmpty) 'actions': actions,
      };
}

List<ViewBlock> _blocksOf(Object? v) => [
      if (v is List)
        for (final b in v)
          if (b is Map) ViewBlock.fromJson(b.cast<String, Object?>())
    ];

class ViewSpec {
  ViewSpec({this.version = viewSpecVersion, required this.pages});

  /// A one-page spec (the version-1 shape).
  factory ViewSpec.single(List<ViewBlock> blocks) => ViewSpec(version: 1, pages: [ViewPage(id: 'main', blocks: blocks)]);

  final int version;
  final List<ViewPage> pages;

  /// Every block of every page, in order.
  List<ViewBlock> get blocks => [for (final p in pages) ...p.blocks];

  /// Lenient parse (non-object blocks are dropped); call [validateViewSpec] first when the input
  /// comes from the model. A version-1 spec (`blocks` at the top) becomes one page, id `main`.
  factory ViewSpec.fromJson(Map<String, Object?> j) {
    final pages = j['pages'];
    if (pages is List) {
      final maps = [for (final p in pages) if (p is Map) p.cast<String, Object?>()];
      return ViewSpec(version: 2, pages: [for (var i = 0; i < maps.length; i++) ViewPage.fromJson(maps[i], i)]);
    }
    return ViewSpec.single(_blocksOf(j['blocks']));
  }

  Map<String, Object?> toJson() => version == 1 && pages.length == 1
      ? {'version': 1, 'blocks': [for (final b in pages.single.blocks) b.toJson()]}
      : {'version': 2, 'pages': [for (final p in pages) p.toJson()]};

  /// Does any block need the 12 month documents of the period's year (the month trend)?
  bool needsMonths(String kind) => blocks.any((b) => b.type == 'month_trend' && b.shownFor(kind));
}

/// Walks a dotted path (`pending.amount`, `by_category`) into a document; null when absent.
Object? resolvePath(Object? doc, String path) {
  Object? cur = doc;
  for (final seg in path.split('.')) {
    if (cur is Map && cur.containsKey(seg)) {
      cur = cur[seg];
    } else {
      return null;
    }
  }
  return cur;
}

/// Readable problems with [json] (empty = valid). Messages say where, what, and what is allowed, so a
/// small model can fix its own mistake.
List<String> validateViewSpec(Object? json) {
  final errors = <String>[];
  if (json is! Map) return ['The spec must be a JSON object like {"version":2,"pages":[{"id","title","blocks":[...]}]}.'];
  final version = json['version'];
  if (!viewSpecVersions.contains(version)) {
    errors.add('"version" must be 2 (or 1 for a single list of blocks) (got ${jsonEncode(version)}).');
    return errors;
  }
  final ids = <String>{};
  if (version == 1) {
    _checkBlocks(json['blocks'], '', ids, errors);
    return errors;
  }
  final pages = json['pages'];
  if (pages is! List || pages.isEmpty) {
    errors.add('"pages" must be a non-empty list of {"id","title","blocks":[...]}.');
    return errors;
  }
  if (pages.length > maxPages) errors.add('"pages" has ${pages.length} entries; at most $maxPages.');
  final pageIds = <String>{};
  for (var i = 0; i < pages.length; i++) {
    final p = pages[i];
    final w = 'pages[$i]';
    if (p is! Map) {
      errors.add('$w must be an object {"id","title","blocks":[...]}.');
      continue;
    }
    final id = p['id'];
    if (id is! String || id.isEmpty) {
      errors.add('$w: "id" must be a non-empty string.');
    } else if (!pageIds.add(id)) {
      errors.add('$w: duplicate page id "$id".');
    }
    if (p['title'] != null && p['title'] is! String) errors.add('$w: "title" must be a string.');
    final actions = p['actions'];
    if (actions != null && (actions is! List || actions.any((a) => !pageActions.contains(a)))) {
      errors.add('$w: "actions" must be a list of ${pageActions.join(', ')}.');
    }
    _checkBlocks(p['blocks'], '$w ', ids, errors);
    final blocks = p['blocks'];
    if (blocks is List) {
      final types = [for (final b in blocks) if (b is Map) b['type']];
      final charts = types.where(chartBlockTypes.contains).toSet();
      final tables = types.where(tableBlockTypes.contains).toSet();
      if (charts.isNotEmpty && tables.isNotEmpty) {
        errors.add('$w mixes charts (${charts.join(', ')}) with tables (${tables.join(', ')}): one kind of content per '
            'page. Put chart blocks (${chartBlockTypes.join(', ')}) and table blocks (${tableBlockTypes.join(', ')}) on '
            'separate pages.');
      }
    }
  }
  return errors;
}

void _checkBlocks(Object? blocks, String at, Set<String> ids, List<String> errors) {
  if (blocks is! List || blocks.isEmpty) {
    errors.add('$at"blocks" must be a non-empty list.'.trimLeft());
    return;
  }
  if (blocks.length > 30) errors.add('$at"blocks" has ${blocks.length} entries; at most 30.'.trimLeft());
  for (var i = 0; i < blocks.length; i++) {
    final b = blocks[i];
    final where = '${at}blocks[$i]';
    if (b is! Map) {
      errors.add('$where must be an object with a "type".');
      continue;
    }
    final type = b['type'];
    if (type is! String) {
      errors.add('$where has no "type". Types: ${knownBlockTypes.join(', ')}.');
      continue;
    }
    final w = '$where ($type)';
    if (!knownBlockTypes.contains(type)) {
      errors.add('$where: unknown block type "$type". Types: ${knownBlockTypes.join(', ')}.');
      continue;
    }
    final id = b['id'];
    if (id != null) {
      if (id is! String || id.isEmpty) {
        errors.add('$w: "id" must be a non-empty string.');
      } else if (!ids.add(id)) {
        errors.add('$w: duplicate id "$id".');
      }
    }
    if (b['title'] != null && b['title'] is! String) errors.add('$w: "title" must be a string.');
    final kinds = b['kinds'];
    if (kinds != null) {
      if (kinds is! List || kinds.any((k) => !periodKinds.contains(k))) {
        errors.add('$w: "kinds" must be a list of ${periodKinds.join(', ')}.');
      }
    }
    _checkBlock(type, b.cast<String, Object?>(), w, errors);
  }
}

void _checkBlock(String type, Map<String, Object?> b, String w, List<String> e) {
  switch (type) {
    case 'totals':
      final fields = b['fields'];
      if (fields is! List || fields.isEmpty) {
        e.add('$w: "fields" must be a non-empty list of {"path","label","format"}.');
        return;
      }
      for (var i = 0; i < fields.length; i++) {
        final f = fields[i];
        if (f is! Map) {
          e.add('$w: fields[$i] must be an object.');
          continue;
        }
        _path(f['path'], '$w fields[$i]', e, const [PathType.number, PathType.text]);
        _format(f['format'], '$w fields[$i]', e);
      }
    case 'donut':
      _path(b['path'], w, e, const [PathType.mapObject]);
      if (b['outer'] != null) _path(b['outer'], '$w "outer"', e, const [PathType.mapObject]);
      _field(b['value'], b['path'], w, e);
    case 'budget_bars':
      _path(b['path'], w, e, const [PathType.mapObject]);
    case 'bars':
      _path(b['path'], w, e, const [PathType.mapNumber]);
      if (b['labels'] != null && !barLabels.contains(b['labels'])) e.add('$w: "labels" must be one of ${barLabels.join(', ')}.');
    case 'month_trend':
      _path(b['path'], w, e, const [PathType.number]);
    case 'table':
      _checkTable(b, w, e);
  }
}

/// `table`: `path` a list (top_shops, fixed.items, foreign) or a map (by_category, by_payment_method);
/// `columns` [{path, label, format, alert?}]; optional `labels` (how a map's `key` is shown), `where`
/// ({field: value}, list rows only), `total` {label, cells: {column path: number path of the document}},
/// and for a list of groups (foreign) `group` {title: group field, total: {label, cells: {column path: group field}}}.
void _checkTable(Map<String, Object?> b, String w, List<String> e) {
  final info = _path(b['path'], w, e, const [PathType.list, PathType.mapObject, PathType.mapNumber]);
  final isMap = info != null && info.type != PathType.list;
  final fields = info == null ? null : (isMap ? mapFields(info) : info.fields);
  final cols = b['columns'];
  final colPaths = <String>{};
  if (cols is! List || cols.isEmpty) {
    e.add('$w: "columns" must be a non-empty list of {"path","label","format"}.');
  } else {
    for (var i = 0; i < cols.length; i++) {
      final c = cols[i];
      if (c is! Map || c['path'] is! String) {
        e.add('$w: columns[$i] needs a "path" (a field of each row).');
        continue;
      }
      colPaths.add(c['path'] as String);
      if (fields != null && !fields.contains(c['path'])) {
        e.add('$w: columns[$i] path "${c['path']}" is not a field of ${b['path']} rows. Fields: ${fields.join(', ')}.');
      }
      if (c['alert'] != null && (fields == null || !fields.contains(c['alert']))) {
        e.add('$w: columns[$i] "alert" must name a true/false field of the rows (e.g. "over").');
      }
      _format(c['format'], '$w columns[$i]', e);
    }
  }
  if (b['labels'] != null && !barLabels.contains(b['labels'])) e.add('$w: "labels" must be one of ${barLabels.join(', ')}.');
  final where = b['where'];
  if (where != null && (where is! Map || isMap || where.keys.any((k) => fields != null && !fields.contains(k)))) {
    e.add('$w: "where" must be an object {field: value} over the fields of a list path.');
  }
  final total = b['total'];
  if (total != null) {
    _checkTotal(total, '$w "total"', colPaths, e, (p) => periodPaths[p]?.type == PathType.number,
        'a number path of the period document (${_pathsOf(const [PathType.number])})');
  }
  final group = b['group'];
  if (group != null) {
    if (info?.groupRows == null) {
      e.add('$w: "group" only applies to a list of groups (foreign).');
    } else if (group is! Map) {
      e.add('$w: "group" must be an object {"title","total"}.');
    } else {
      if (group['title'] != null && !groupFields.contains(group['title'])) {
        e.add('$w: "group" "title" must be one of ${groupFields.join(', ')}.');
      }
      if (group['total'] != null) {
        _checkTotal(group['total'], '$w "group" "total"', colPaths, e, groupFields.contains, 'a group field (${groupFields.join(', ')})');
      }
    }
  }
}

void _checkTotal(Object? total, String w, Set<String> colPaths, List<String> e, bool Function(String) ok, String what) {
  if (total is! Map || total['cells'] is! Map) {
    e.add('$w must be {"label", "cells": {column path: value path}}.');
    return;
  }
  for (final en in (total['cells'] as Map).entries) {
    if (!colPaths.contains(en.key)) e.add('$w: cell "${en.key}" is not a column path.');
    if (en.value is! String || !ok(en.value as String)) e.add('$w: cell "${en.key}" must be $what.');
  }
}

void _format(Object? f, String w, List<String> e) {
  if (f != null && !formats.contains(f)) e.add('$w: "format" must be one of ${formats.join(', ')}.');
}

void _field(Object? field, Object? path, String w, List<String> e) {
  if (field == null) return;
  final info = path is String ? periodPaths[path] : null;
  if (field is! String || (info != null && !info.fields.contains(field))) {
    e.add('$w: "value" must be one of ${info?.fields.join(', ') ?? 'the entry fields'}.');
  }
}

PathInfo? _path(Object? p, String w, List<String> e, List<PathType> allowed) {
  if (p is! String || p.isEmpty) {
    e.add('$w: "path" is missing. Paths: ${_pathsOf(allowed)}.');
    return null;
  }
  final info = periodPaths[p];
  if (info == null) {
    final near = _nearest(p);
    e.add('$w: path "$p" is not a period field.${near == null ? '' : ' Did you mean "$near"?'} Paths: ${_pathsOf(allowed)}.');
    return null;
  }
  if (!allowed.contains(info.type)) {
    e.add('$w: path "$p" holds ${info.type.name}, not usable here. Paths: ${_pathsOf(allowed)}.');
    return null;
  }
  return info;
}

String _pathsOf(List<PathType> t) => [for (final en in periodPaths.entries) if (t.contains(en.value.type)) en.key].join(', ');

String? _nearest(String p) {
  String? best;
  var bd = 3;
  for (final k in periodPaths.keys) {
    final d = _lev(p, k);
    if (d < bd) {
      bd = d;
      best = k;
    }
  }
  return best;
}

int _lev(String a, String b) {
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final c = a[i - 1] == b[j - 1] ? 0 : 1;
      cur[j] = [prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + c].reduce((x, y) => x < y ? x : y);
    }
    prev = cur;
  }
  return prev[b.length];
}

/// The Summary screen's active spec, persisted to `<root>/view-spec.json`. null = built-in default.
class SummarySpecStore extends ChangeNotifier {
  ViewSpec? _current;
  File? _file;

  ViewSpec? get current => _current;

  set current(ViewSpec? v) {
    _current = v;
    notifyListeners();
    // one write at a time, in order: two quick changes must not land out of order (the older spec winning)
    _saved = _saved.then((_) => _persist());
  }

  Future<void> _saved = Future<void>.value();

  /// Completes when every change so far is on disk (tests; nothing in the app waits for it).
  Future<void> get saved => _saved;

  /// Binds to `<root>/view-spec.json` and loads it (an invalid or unreadable file is ignored).
  Future<void> attach(Directory root) async {
    final f = File('${root.path}/view-spec.json');
    if (_file?.path == f.path) return;
    _file = f;
    try {
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString());
        if (validateViewSpec(j).isEmpty) {
          _current = ViewSpec.fromJson((j as Map).cast<String, Object?>());
          notifyListeners();
        }
      }
    } catch (_) {}
  }

  Future<void> _persist() async {
    final f = _file;
    if (f == null) return;
    try {
      if (_current == null) {
        if (await f.exists()) await f.delete();
      } else {
        // atomic: a kill mid-write leaves the old file, never a cut one (temp file + rename)
        final tmp = File('${f.path}.tmp');
        await tmp.writeAsString(jsonEncode(_current!.toJson()), flush: true);
        await tmp.rename(f.path);
      }
    } catch (_) {}
  }

  /// For the chat tool: validates [json]; on success installs it and returns []; else returns the
  /// readable errors and changes nothing.
  List<String> setFromJson(Object? json) {
    final errs = validateViewSpec(json);
    if (errs.isEmpty) current = ViewSpec.fromJson((json as Map).cast<String, Object?>());
    return errs;
  }
}

final summarySpecStore = SummarySpecStore();

ViewSpec? get currentSummarySpec => summarySpecStore.current;
set currentSummarySpec(ViewSpec? v) => summarySpecStore.current = v;
