// Release checklist v6 (docs/release-checklist.md B.8), rc2: upgrade over three seeded layouts, iOS simulator,
// real model on the CPU (tools/rc2-sim.sh). Builds on integration_test/s8upgrade_sim_test.dart (v4b, empty
// schema-4 book) and pass3_stages_test.dart (pass-1 layout, schema-3 book). Synthetic data only.
// CHOBO_LAYOUT: v4empty | v4rows | v3.   CHOBO_STAGE:
//  - make:     the old book made by this core stopped at the old schema (store_open schema_target 4 / 3), set up
//              as the old app did (13 categories; v4 with the classifier, v3 without), plus the layout's rows:
//                v4rows: a receipt row with file_sha256, manual rows (one pending), a refund, a rule, budgets;
//                v3: one manual row.
//              Copied to CHOBO_OUT/book-<layout>.sqlite; the "before" snapshot (core rows, categories, rules,
//              budgets, payment methods, the month's period document) to CHOBO_OUT/before-<layout>.json.
//  - upgrade:  CHOBO_SEED/docs (+ support/) copied in, the model linked (the add-on is part of the seed for
//              v4rows / v3, none for v4empty); first launch: migrated to the current schema, the pre-migration
//              copy is the old file (header user_version), rows identical, the notice, settings kept (settings.json
//              and the book's categories / rules / budgets / payment methods), the categories add_fixed_categories
//              added, nothing outside book/ changed, the old unsaved receipts in "To review" with Save, auto-load;
//              Book + Summary checked against the before snapshot. v4empty also runs the s8 flow (synth1 saved
//              with the software keyboard + Done bar, model switch off/on, the scan deleted).
//  - relaunch: no notice; nothing migrated or added again; settings kept; auto-load; Book + Summary again.
// Every check logs "CHOBO_RC2 J8<layout> PASS|FAIL <what>"; screenshots on "CHOBO_SHOT <name>".
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/shell.dart';
import 'package:chobomaru/core/engine.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/screens/scan/image_source.dart';
import 'package:chobomaru/screens/scan/scan_history.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:chobomaru/ui/format.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'onboarding_skip.dart';
import 'lazy_list.dart';
import 'sim_common.dart';

const stage = String.fromEnvironment('CHOBO_STAGE');
const layout = String.fromEnvironment('CHOBO_LAYOUT');
const imagesDir = String.fromEnvironment('CHOBO_IMAGES_DIR');
const modelSrc = String.fromEnvironment('CHOBO_MODEL_SRC');
const seedDir = String.fromEnvironment('CHOBO_SEED');
const outDir = String.fromEnvironment('CHOBO_OUT');
const rcptSha = String.fromEnvironment('CHOBO_RCPT_SHA'); // v4rows: the seeded saved receipt's image sha256
const holdSec = int.fromEnvironment('CHOBO_SHOT_HOLD', defaultValue: 3);

String get tag => switch (layout) { 'v4empty' => 'j8a', 'v4rows' => 'j8b', _ => 'j8c' };
int get oldSchema => layout == 'v3' ? 3 : 4;

// ignore: avoid_print
void log(String s) => print('CHOBO_RC2 ${tag.toUpperCase()} $s');

final failures = <String>[];
void check(bool ok, String what) {
  log('${ok ? 'PASS' : 'FAIL'} $what');
  if (!ok) failures.add(what);
}

class ScriptedSource implements ImageSource {
  final next = <String>[];
  @override
  Future<List<String>> capture() async => next.isEmpty ? const [] : [next.removeAt(0)];
  @override
  Future<List<String>> choose() async {
    final all = [...next];
    next.clear();
    return all;
  }
}

Future<void> idle(WidgetTester t, int ms) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (DateTime.now().isBefore(end)) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump();
  }
}

Future<bool> waitFor(WidgetTester t, bool Function() ok, String what, {int seconds = 900, bool must = true}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ok()) {
    if (DateTime.now().isAfter(end)) {
      if (must) fail('timeout waiting for $what');
      log('timeout waiting for $what');
      return false;
    }
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await t.pump();
  }
  return true;
}

Future<void> shot(WidgetTester t, String name) async {
  await idle(t, 400);
  // ignore: avoid_print
  print('CHOBO_SHOT $tag-$name');
  await idle(t, holdSec * 1000);
}

Future<void> tap(WidgetTester t, Finder f, {int settleMs = 800}) async {
  await t.ensureVisible(f.first);
  await t.pump();
  await t.tap(f.first);
  await idle(t, settleMs);
}

/// A key on a lazy list's unbuilt part is scrolled to first (lazy_list.dart).
Future<void> tapKey(WidgetTester t, String key, {int settleMs = 800}) async {
  if (find.byKey(ValueKey(key)).evaluate().isEmpty) await reveal(t, key);
  await tap(t, find.byKey(ValueKey(key)), settleMs: settleMs);
}

Future<void> back(WidgetTester t) async {
  while (find.byType(BackButton).evaluate().isNotEmpty) {
    await tap(t, find.byType(BackButton));
  }
}

Future<void> dismissDialogs(WidgetTester t) async {
  for (var i = 0; i < 3 && find.byType(AlertDialog).evaluate().isNotEmpty; i++) {
    final ok = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextButton));
    if (ok.evaluate().isEmpty) break;
    await tap(t, ok.last);
  }
}

String dialogText() =>
    find.descendant(of: find.byType(AlertDialog), matching: find.byType(Text)).evaluate().map((e) => (e.widget as Text).data).join(' | ');

Map<String, int> listing(Directory d) {
  final out = <String, int>{};
  if (!d.existsSync()) return out;
  for (final e in d.listSync(recursive: true, followLinks: false)) {
    final rel = e.path.substring(d.path.length + 1);
    if (e is File) out[rel] = e.lengthSync();
    if (e is Link) out[rel] = File(e.path).lengthSync(); // the model symlink: size of the target
  }
  return out;
}

void copyTree(Directory from, Directory to) {
  if (!from.existsSync()) return;
  for (final e in from.listSync(recursive: true, followLinks: false)) {
    final rel = e.path.substring(from.path.length + 1);
    if (e is Directory) Directory('${to.path}/$rel').createSync(recursive: true);
    if (e is File) {
      File('${to.path}/$rel').parent.createSync(recursive: true);
      e.copySync('${to.path}/$rel');
    }
  }
}

double keyboardInset(WidgetTester t) => t.view.viewInsets.bottom / t.view.devicePixelRatio;

Map<String, Object?> obj(String s) => s.isEmpty ? {} : (jsonDecode(s) as Map).cast<String, Object?>();
List<Map<String, Object?>> maps(Object? l) => [for (final e in (l as List? ?? const [])) (e as Map).cast<String, Object?>()];

/// The month the seeded rows are in (this month).
DateTime get thisMonth => DateTime(DateTime.now().year, DateTime.now().month, 1);
String get ym => '${thisMonth.year}-${thisMonth.month.toString().padLeft(2, '0')}';
String day(int d) => '$ym-${d.toString().padLeft(2, '0')}';

/// The period numbers compared before / after (the core's month document with the app's spec).
const periodKeys = ['total', 'refunds', 'actual_all', 'budget_all', 'variable_actual', 'variable_budget', 'variable_remaining', 'pending'];
Map<String, Object?> periodNumbers(Map<String, Object?> doc) => {for (final k in periodKeys) k: doc[k]};

/// The schema the linked core migrates to (`info.schema_latest`; core pass14: 5, pass15: 8). Since pass15 the app
/// takes it from the core (BookStore.latestSchema, from migration_status), never from a Dart constant.
Future<int> coreSchema() async {
  final info = await BookStore.current!.op({'op': 'info'});
  final latest = (info['schema_latest'] as num?)?.toInt() ?? BookStore.latestSchema ?? 0;
  log('SCHEMA core latest=$latest app latestSchema=${BookStore.latestSchema}');
  return latest;
}

/// settings.json as a map without `onboarding_done` (sorted keys).
Map<String, Object?> withoutOnboarding(String json) {
  final m = (jsonDecode(json) as Map).cast<String, Object?>()..remove('onboarding_done');
  return {for (final k in m.keys.toList()..sort()) k: m[k]};
}

Future<AppModel> launch(WidgetTester t, ScriptedSource src) async {
  final m = AppModel();
  await m.readSettings();
  runApp(ChoboApp(model: m, imageSource: src));
  await t.pump();
  await waitFor(t, () => m.ocrInfo != 'OCR not initialised' && !m.bookOpening && m.root != null, 'init', seconds: 300);
  await skipOnboarding(t);
  return m;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('rc2 journey 8 $layout $stage', (t) async {
    pinSemanticsOff(t); // sim_common.dart: no SemanticsHandle left by an iOS accessibility query
    final docs = await getApplicationDocumentsDirectory();
    final support = await getApplicationSupportDirectory();
    log('stage $stage layout $layout docs=${docs.path} support=${support.path}');
    switch (stage) {
      case 'make':
        await make(docs);
      case 'upgrade':
        await upgrade(t, docs, support);
      case 'relaunch':
        await relaunch(t, docs, support);
      default:
        fail('unknown CHOBO_STAGE $stage');
    }
    log('END stage $stage failures=${failures.length} $failures');
    expect(failures, isEmpty);
  });
}

// ---------------------------------------------------------------- make: the old book + its snapshot

Future<void> make(Directory docs) async {
  final e = await CoreEngine.start(config: jsonEncode({'threads': 4}));
  final path = '${docs.path}/book/book.sqlite';
  Directory('${docs.path}/book').createSync(recursive: true);
  await e.storeOpen({'path': path, 'create': true, 'schema_target': oldSchema});
  final now = DateTime.now();
  final at = isoLocal(now);
  final setup = defaultSetup(now); // the old app's 13 categories (no fixed-cost group)
  if (oldSchema < 4) setup.remove('classifier'); // v3 has no classifier
  log('setup ${await e.storeOp({'op': 'setup', ...setup})}');
  Future<void> apply(Map<String, Object?> ev) async => log('apply ${ev['event_id']} -> ${await e.ledgerApply(ev)}');
  Map<String, Object?> manual(String id, String date, int jpy, String store, {String cat = 'food', String pm = 'cash', String status = 'posted', String note = ''}) => {
        'event_id': id, 'received': at, 'source': 'manual',
        'rows': [
          {'date': date, 'category': cat, 'currency': 'JPY', 'amount_jpy': jpy, 'payment_method': pm, 'store': store, 'claim': false, 'note': note, 'status': status}
        ],
      };
  if (layout == 'v4rows') {
    final prev = DateTime(thisMonth.year, thisMonth.month - 1, 1);
    final prevYm = '${prev.year}-${prev.month.toString().padLeft(2, '0')}';
    log('budgets ${await e.storeOp({'op': 'setup', 'budgets': [
          {'category': 'food', 'monthly': 30000, 'from': prevYm},
          {'category': 'daily_goods', 'monthly': 5000, 'from': ym},
        ], 'at': at})}');
    await apply({'event_id': 'rc2-rule-1', 'received': at, 'source': 'rule', 'op': 'add', 'rule': {
      'rule_id': 'rc2u1', 'classifier': 'household', 'conditions': {'shop': 'ことりマート'}, 'scope': null,
      'action': {'category': 'daily_goods'}, 'origin': 'chat', 'created': null, 'explanation': '',
    }});
    final r = ConfirmedReceipt(merchant: 'フレッシュマートさくら', date: day(3), total: 1569, registrationNumber: 'T1234567890123');
    final evId = receiptEventId(now, rcptSha);
    final res = obj(await e.ledgerApply(buildReceiptEvent(
        r: r, eventId: evId, received: now, imageSha256: rcptSha,
        ocrLines: const ['フレッシュマートさくら', '東京都テスト区1-2-3', '2026年12月03日', '合計 ¥1,569', '登録番号 T1234567890123'])));
    log('apply receipt $evId -> $res');
    // the dataset folder's final.json for this saved receipt (the script puts it into the seeded folder)
    File('$outDir/final-rcpt.json').writeAsStringSync(jsonEncode(finalJson(
        r: r, original: r.receiptJson(), confirmedAt: now, storeResult: res, eventId: evId)));
    await apply(manual('rc2-man-1', day(5), 2400, 'スーパーみどり'));
    await apply(manual('rc2-man-2', day(6), 1200, '食堂さくら', cat: 'dining_out', pm: 'card', status: 'pending'));
    await apply(manual('rc2-man-3', day(7), 860, 'ことりマート', cat: 'daily_goods', pm: 'qr'));
    await apply(manual('rc2-refund-1', day(8), -500, 'スーパーみどり', note: '返品'));
    await apply(manual('rc2-man-4', '$prevYm-20', 3300, '薬局さくら', cat: 'daily_goods', pm: 'card'));
  } else if (layout == 'v3') {
    await apply(manual('man-pass1-0001', day(2), 980, 'パス1商店', note: 'pass-1 row'));
  }
  final info = obj(await e.storeOp({'op': 'info'}));
  Future<Object?> tryOp(Map<String, Object?> op) async {
    try {
      return jsonDecode(await e.storeOp(op));
    } catch (x) {
      return {'error': '$x'};
    }
  }

  Object? period;
  try {
    period = obj(await e.ledgerPeriod(appPeriodSpec(monthSpec(thisMonth))));
  } catch (x) {
    period = {'error': '$x'};
  }
  final before = {
    'info': info,
    'rows': await tryOp({'op': 'rows', 'all': true}),
    'categories': await tryOp({'op': 'categories'}),
    'rules': await tryOp({'op': 'rules'}),
    'budgets': await tryOp({'op': 'budgets'}),
    'payment_methods': await tryOp({'op': 'payment_methods'}),
    'period': period,
  };
  await e.storeClose();
  File('$outDir/before-$layout.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(before));
  for (final sfx in ['', '-wal', '-shm']) {
    final f = File('$path$sfx');
    if (f.existsSync()) f.copySync('$outDir/book-$layout.sqlite$sfx');
  }
  log('MAKE header user_version=${BookStore.fileSchema(File('$outDir/book-$layout.sqlite'))} rows_live=${info['rows_live']} '
      'schema_version=${info['schema_version']} period=${period is Map ? jsonEncode(periodNumbers(period.cast<String, Object?>())) : period}');
  check(BookStore.fileSchema(File('$outDir/book-$layout.sqlite')) == oldSchema, 'made a schema-$oldSchema book');
}

// ---------------------------------------------------------------- the checks shared by upgrade and relaunch

Map<String, Object?> get before => obj(File('$outDir/before-$layout.json').readAsStringSync());

/// Rows identical: every field of every row the old book had, unchanged (the core's rows op, all states).
Future<List<Map<String, Object?>>> checkRows(String when) async {
  final want = maps(before['rows']);
  final got = await BookStore.current!.rows();
  final byId = {for (final r in got) r['row_id']: r};
  final diffs = <String>[];
  for (final r in want) {
    final g = byId[r['row_id']];
    if (g == null) {
      diffs.add('${r['row_id']} missing');
      continue;
    }
    for (final k in r.keys) {
      if (jsonEncode(r[k]) != jsonEncode(g[k])) diffs.add('${r['row_id']}.$k ${jsonEncode(r[k])} -> ${jsonEncode(g[k])}');
    }
  }
  log('ROWS $when: ${got.length} (live ${got.where((r) => r['state'] == 'live').length}) '
      '${jsonEncode(got.map((r) => [r['date'], r['source'], r['store'], r['amount_jpy'], r['category'], r['status'], r['state'], r['file_sha256'] != null]).toList())}');
  check(got.length == want.length && diffs.isEmpty, '$when: rows identical to the old book (${want.length} rows; diffs $diffs)');
  return got;
}

/// Settings in the book kept; returns the ids add_fixed_categories added (after minus before).
Future<List<String>> checkBookSettings(String when) async {
  final cats = obj(await BookStore.current!.engine.storeOp({'op': 'categories'}));
  final after = maps(cats['categories']);
  final afterById = {for (final c in after) c['id']: c};
  final b = before['categories'];
  final List<String> added;
  if (b is Map && b['categories'] is List) {
    final old = maps(b['categories']);
    final changed = <String>[];
    for (final c in old) {
      final a = afterById[c['id']];
      for (final k in c.keys) {
        if (a == null || jsonEncode(c[k]) != jsonEncode(a[k])) changed.add('${c['id']}.$k');
      }
    }
    final oldIds = [for (final c in old) c['id']];
    final order = [for (final c in after) if (oldIds.contains(c['id'])) c['id']];
    check(changed.isEmpty && jsonEncode(order) == jsonEncode(oldIds), '$when: the old categories kept (id, label, parent, order; changed $changed)');
    added = [for (final c in after) if (!oldIds.contains(c['id'])) '${c['id']}'];
  } else {
    // schema 3 has no categories op: the old set is the default 13 the book was set up with (host checks the table)
    final oldIds = [for (final (id, _) in defaultCategories) id];
    final changed = [
      for (final (id, label) in defaultCategories)
        if (afterById[id]?['label'] != label) id
    ];
    check(changed.isEmpty, '$when: the 13 old categories kept with their labels (changed $changed)');
    added = [for (final c in after) if (!oldIds.contains(c['id'])) '${c['id']}'];
  }
  log('CATEGORIES $when: classifier=${cats['classifier']} added=${jsonEncode([
        for (final c in after)
          if (added.contains(c['id'])) {'id': c['id'], 'label': c['label'], 'parent': c['parent'], 'fixed': c['fixed']}
      ])}');
  for (final k in ['rules', 'budgets', 'payment_methods']) {
    final want = before[k];
    if (want is Map && want.containsKey('error')) {
      log('$k before: ${want['error']} (old schema)');
      continue;
    }
    final got = jsonDecode(await BookStore.current!.engine.storeOp({'op': k}));
    check(jsonEncode(got) == jsonEncode(want), '$when: $k kept (${jsonEncode(got)})');
  }
  return added;
}

/// The month's period document matches the old book's (rows and budgets unchanged), and Book + Summary show it.
Future<void> checkBookAndSummary(WidgetTester t, String when, {bool screens = true}) async {
  final doc = await BookStore.current!.month(thisMonth);
  final nums = periodNumbers(doc);
  final b = before['period'];
  log('PERIOD $ym $when ${jsonEncode(nums)} by_category=${jsonEncode(doc['by_category'])}');
  if (b is Map && !b.containsKey('error')) {
    check(jsonEncode(nums) == jsonEncode(periodNumbers(b.cast<String, Object?>())),
        '$when: period document $ym numbers identical to the old book\'s (${jsonEncode(periodNumbers(b.cast<String, Object?>()))})');
  } else {
    final live = [for (final r in maps(before['rows'])) if (r['state'] == 'live' && '${r['date']}'.startsWith(ym)) r];
    final sum = live.fold<int>(0, (s, r) => s + (r['amount_jpy'] as int));
    check(doc['total'] == sum, '$when: period document $ym total = the old rows\' sum $sum (${doc['total']})');
  }
  if (!screens) return;
  final liveRows = [for (final r in await BookStore.current!.rows()) if (r['state'] == 'live' && '${r['date']}'.startsWith(ym)) r];
  final l = AppLocalizations.of(t.element(find.byKey(const ValueKey('tab_book'))))!;
  await tapKey(t, 'tab_book', settleMs: 1500);
  for (final r in liveRows.take(4)) {
    final f = find.text('${r['store']}');
    if (f.evaluate().isEmpty) {
      await t.scrollUntilVisible(f, 200, scrollable: find.byType(Scrollable).first).catchError((_) {});
    }
    check(f.evaluate().isNotEmpty, '$when: Book $ym shows the row "${r['store']}" ${r['amount_jpy']}');
  }
  if (doc['total'] is num) check(find.textContaining(yen(doc['total'] as num)).evaluate().isNotEmpty || liveRows.isEmpty, '$when: Book shows the total ${yen(doc['total'] as num)}');
  await shot(t, '${when == 'first launch' ? '30' : '60'}-book');
  await tapKey(t, 'tab_summary', settleMs: 2000);
  await tap(t, find.descendant(of: find.byKey(const Key('summary-pages')), matching: find.text(l.summaryPageBudget)), settleMs: 1500);
  final actual = doc['actual_all'] as num?;
  if (actual != null && actual != 0) check(find.text(yen(actual)).evaluate().isNotEmpty, '$when: Summary Budget shows actual ${yen(actual)}');
  final budget = doc['budget_all'] as num?;
  if (budget != null && budget != 0) check(find.text(yen(budget)).evaluate().isNotEmpty, '$when: Summary Budget shows budget ${yen(budget)}');
  await shot(t, '${when == 'first launch' ? '31' : '61'}-summary-budget');
  await tapKey(t, 'tab_scan', settleMs: 800);
}

/// Old unsaved receipts (result.json, no final.json) are in "To review"; one opens with Save.
Future<void> checkToReview(WidgetTester t, AppModel m, Directory docs, String when) async {
  final ds = Directory('${docs.path}/dataset');
  final want = <String>{
    if (ds.existsSync())
      for (final d in ds.listSync().whereType<Directory>())
        if (File('${d.path}/result.json').existsSync() && !File('${d.path}/final.json').existsSync()) d.path
  };
  final got = {for (final it in m.items) if (it.datasetDir != null) it.datasetDir!};
  log('TO REVIEW $when: want ${want.length} got ${got.length}; history ${m.history.length}');
  check(want.isNotEmpty && got.containsAll(want), '$when: the ${want.length} old unsaved receipts are in "To review"');
  if (want.isEmpty) return;
  await tapKey(t, 'tab_scan', settleMs: 800);
  await shot(t, '${when == 'first launch' ? '20' : '55'}-to-review');
  final it = m.items.firstWhere((i) => want.contains(i.datasetDir));
  await tapKey(t, 'item_${it.imagePath}', settleMs: 1500);
  final save = find.byKey(const ValueKey('save')).evaluate().isNotEmpty;
  if (!save && find.byKey(const ValueKey('correct')).evaluate().isNotEmpty) await tapKey(t, 'correct', settleMs: 1200);
  check(save || find.byKey(const ValueKey('save')).evaluate().isNotEmpty, '$when: a restored receipt opens with Save');
  await shot(t, '${when == 'first launch' ? '21' : '56'}-restored-review');
  await back(t);
}

// ---------------------------------------------------------------- upgrade (first launch)

Future<void> upgrade(WidgetTester t, Directory docs, Directory support) async {
  copyTree(Directory('$seedDir/docs'), docs);
  copyTree(Directory('$seedDir/support'), support);
  Directory('${docs.path}/models').createSync(recursive: true);
  final link = Link('${docs.path}/models/$modelFileName');
  if (!link.existsSync()) link.createSync(modelSrc);
  final sFile = File('${support.path}/settings.json');
  final settingsBefore = sFile.existsSync() ? sFile.readAsStringSync() : null;
  final adapter = File('${docs.path}/models/$adapterFileName').existsSync();
  final before0 = listing(docs);
  log('B before: ${before0.length} files; book header user_version=${BookStore.fileSchema(File('${docs.path}/book/book.sqlite'))}; '
      'adapter present=$adapter; settings.json=${settingsBefore != null}; ${jsonEncode(before0)}');
  check(adapter == (layout != 'v4empty'), 'seed: add-on ${layout == 'v4empty' ? 'absent (layout as written)' : 'present (student add-on)'}');

  final t0 = DateTime.now();
  final src = ScriptedSource();
  final m = await launch(t, src);
  await idle(t, 1500);
  final shown = find.byKey(const ValueKey('book_notice')).evaluate().isNotEmpty;
  log('NOTICE shown=$shown text=${dialogText()}');
  check(shown, 'the upgrade notice is shown on the first launch');
  await shot(t, '10-upgrade-notice');
  await dismissDialogs(t);

  final mig = BookStore.lastMigration;
  final bookDir = Directory('${docs.path}/book');
  log('MIGRATION $mig; book dir ${listing(bookDir)}');
  final target = await coreSchema();
  check(mig != null && mig.from == oldSchema && mig.to == target, 'migrated from schema $oldSchema to $target (the core\'s latest)');
  final backup = mig?.backup;
  check(backup != null && RegExp(r'/backup-\d{8}T\d{6}Z-pre-migration\.sqlite$').hasMatch(backup), 'book/backup-…-pre-migration.sqlite written ($backup)');
  if (backup != null) {
    final hb = BookStore.fileSchema(File(backup));
    check(hb == oldSchema, 'the pre-migration copy has header user_version $oldSchema (= the old file) ($hb)');
    File(backup).copySync('$outDir/pre-migration-$layout.sqlite');
  }
  final hdr = BookStore.fileSchema(File('${bookDir.path}/book.sqlite'));
  final info = await BookStore.current!.op({'op': 'info'});
  log('BOOK info schema_version=${info['schema_version']} schema_opened_from=${info['schema_opened_from']} rows_live=${info['rows_live']} '
      'header=$hdr status=${m.bookStatus}');
  // the main file's header may still say the old version until the WAL is checkpointed (the host checks the file)
  check(info['schema_version'] == target && info['schema_opened_from'] == oldSchema,
      'book is now schema $target (opened from $oldSchema; main-file header before checkpoint $hdr)');

  await checkRows('first launch');
  final added = await checkBookSettings('first launch');
  File('$outDir/added-$layout.json').writeAsStringSync(jsonEncode(added));
  check(added.toSet().containsAll(const ['fixed_costs', 'housing', 'utilities', 'communication', 'insurance', 'taxes_pension']) && added.length == 6,
      'add_fixed_categories added the fixed-cost group + its 5 children: $added');
  final again = obj(await BookStore.current!.engine.storeOp({'op': 'categories'}));
  File('$outDir/categories-after-$layout.json').writeAsStringSync(jsonEncode(again['categories']));

  await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'auto-load', seconds: 900);
  log('LOAD first launch ${DateTime.now().difference(t0).inMilliseconds} ms loaded=${m.modelLoaded} adapter=${m.adapterInfo} '
      'format=${m.extractFormat} info=${m.loadInfo.split('\n').take(3).join(' | ')}');
  check(m.modelLoaded, 'the model auto-loads on the first launch');
  final after = listing(docs);
  final lost = [for (final e in before0.entries) if (!e.key.startsWith('book/') && after[e.key] != e.value) '${e.key} ${e.value}->${after[e.key]}'];
  final fresh = [for (final k in after.keys) if (!before0.containsKey(k)) k];
  log('B new files: $fresh');
  check(lost.isEmpty, 'nothing outside book/ lost or changed ($lost)');
  // the chat prefix cache (models/states/chat.state*) is written on every model load: a derived cache, listed
  final other = [for (final k in fresh) if (!k.startsWith('book/') && !k.startsWith('models/states/chat.state')) k];
  log('B new outside book/: chat prefix cache ${[for (final k in fresh) if (k.startsWith('models/states/chat.state')) k]}');
  check(other.isEmpty, 'nothing new outside book/ except the chat prefix cache ($other)');
  if (settingsBefore != null) {
    // the introduction's Skip (an old layout has no onboarding_done) rewrites settings.json with that one key added
    final now = sFile.readAsStringSync();
    final kept = now == settingsBefore || jsonEncode(withoutOnboarding(now)) == jsonEncode(withoutOnboarding(settingsBefore));
    check(kept, 'settings.json kept (byte for byte, or the same keys and values plus onboarding_done) (theme=${m.settings.theme} '
        'last_tab=${m.settings.lastTab}; before ${settingsBefore.replaceAll('\n', '')}; now ${now.replaceAll('\n', '')})');
  } else {
    log('SETTINGS the pass-1 layout has no settings.json; now ${sFile.existsSync() ? sFile.readAsStringSync().replaceAll('\n', '') : 'none'}');
  }
  final dsDirs = Directory('${docs.path}/dataset').listSync().whereType<Directory>().length;
  log('DATASET folders $dsDirs');
  await shot(t, '11-upgrade-loaded');

  await checkToReview(t, m, docs, 'first launch');
  await checkBookAndSummary(t, 'first launch');

  if (layout == 'v4empty') await s8Flow(t, m, docs, src);
}

/// The s8 flow on the empty v4b book: synth1 saved (software keyboard + Done bar), switch off/on, scan deleted.
Future<void> s8Flow(WidgetTester t, AppModel m, Directory docs, ScriptedSource src) async {
  await tapKey(t, 'tab_scan', settleMs: 500);
  final img = '${(await getTemporaryDirectory()).path}/rc2-synth1.jpg';
  File('$imagesDir/synth1.jpg').copySync(img);
  src.next.add(img);
  final sw = Stopwatch()..start();
  await tapKey(t, 'take_photo');
  await tapKey(t, 'scan_done');
  await waitFor(t, () => m.items.any((i) => i.imagePath == img && i.finished), 'receipt', seconds: 1200);
  final it = m.items.firstWhere((i) => i.imagePath == img);
  final rc = (it.result?['receipt'] as Map?) ?? const {};
  log('RECEIPT ${sw.elapsedMilliseconds} ms status=${it.status} total=${rc['total']} shop=${rc['merchant']} date=${it.result?['date_iso']} '
      'extract_ms=${it.extractMs} error=${it.error}');
  await shot(t, '40-receipt-done');
  await tapKey(t, 'item_${it.imagePath}', settleMs: 1500);
  FocusManager.instance.primaryFocus?.unfocus();
  await idle(t, 500);
  await reveal(t, 'total'); // the review is a record: the total field is in its line editor
  check(find.byKey(const ValueKey('total')).evaluate().isNotEmpty, 'the review has the total field (line editor)');
  await tapKey(t, 'total', settleMs: 300);
  await waitFor(t, () => keyboardInset(t) > 0, 'software keyboard', seconds: 20, must: false);
  await idle(t, 800);
  check(keyboardInset(t) > 0 && find.byKey(const ValueKey('keyboard_bar')).evaluate().isNotEmpty,
      'software keyboard up with the Done bar (inset ${keyboardInset(t).toStringAsFixed(0)})');
  await shot(t, '41-keyboard-done-bar');
  if (find.byKey(const ValueKey('keyboard_done')).evaluate().isNotEmpty) await tapKey(t, 'keyboard_done', settleMs: 300);
  await waitFor(t, () => keyboardInset(t) == 0, 'keyboard down', seconds: 20, must: false);
  check(keyboardInset(t) == 0, 'Done bar brings the keyboard down');
  await closeEditor(t);
  final save = find.byKey(const ValueKey('save'));
  await tap(t, save, settleMs: 1500);
  await waitFor(t, () => find.byType(AlertDialog).evaluate().isNotEmpty, 'saved dialog', seconds: 60);
  log('SAVED dialog=${dialogText()}');
  await shot(t, '42-receipt-saved');
  // core pass15 counts every save: no duplicate question
  await dismissDialogs(t);
  await back(t);
  final rows = [for (final r in await BookStore.current!.rows()) if (r['state'] == 'live') r];
  log('ROWS after save: ${rows.map((r) => '${r['date']} ${r['amount_jpy']} ${r['store']} ${r['source']} sha=${r['file_sha256'] != null}').toList()}');
  check(rows.length == 1 && rows.single['amount_jpy'] == rc['total'] && rows.single['file_sha256'] != null,
      'synth1 saved: one live row ¥${rc['total']} with its sha');
  if (rows.length == 1) {
    final doc = await BookStore.current!.month(DateTime.parse('${'${rows.single['date']}'.substring(0, 7)}-01'));
    check(doc['total'] == rows.single['amount_jpy'], 'period document counts the saved row (${doc['total']})');
  }

  await tapKey(t, 'tab_settings', settleMs: 500);
  final sw2 = Stopwatch()..start();
  await tapKey(t, 'model_switch', settleMs: 300);
  await waitFor(t, () => !m.modelLoaded, 'unloaded', seconds: 120);
  log('SWITCH off: unloaded in ${sw2.elapsedMilliseconds} ms enabled=${m.modelEnabled} file kept=${m.modelPresent}');
  check(!m.modelLoaded && m.modelPresent, 'switch off unloads, file kept');
  await shot(t, '43-switch-off');
  sw2.reset();
  await tapKey(t, 'model_switch', settleMs: 300);
  await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'reload', seconds: 600);
  log('SWITCH on: loaded=${m.modelLoaded} in ${sw2.elapsedMilliseconds} ms');
  check(m.modelLoaded, 'switch on loads');
  await shot(t, '44-switch-on');

  m.items.clear();
  m.history
    ..clear()
    ..addAll(readScanHistory(m.root!));
  m.bookChanged();
  await tapKey(t, 'tab_scan', settleMs: 800);
  final past = m.history.firstWhere((h) => File('${h.datasetDir}/final.json').existsSync());
  await tapKey(t, 'history_${past.datasetDir}', settleMs: 1200);
  await t.dragUntilVisible(find.byKey(const ValueKey('scan_delete')), find.byType(ListView).first, const Offset(0, -300));
  await idle(t, 300);
  await tapKey(t, 'scan_delete', settleMs: 1200);
  await shot(t, '45-delete-scan-confirm');
  await tapKey(t, 'scan_delete_confirm', settleMs: 1500);
  final live1 = [for (final r in await BookStore.current!.rows()) if (r['state'] == 'live') r];
  check(!Directory(past.datasetDir!).existsSync() && live1.isEmpty, 'scan deleted with its row (folder gone, live rows ${live1.length})');
  await shot(t, '46-scan-deleted');
  await idle(t, 6000); // the Undo snack bar times out
  final all = listing(docs);
  log('END dataset folders=${Directory('${docs.path}/dataset').listSync().whereType<Directory>().length} '
      'models=${[for (final k in all.keys) if (k.startsWith('models/')) k]} book=${[for (final k in all.keys) if (k.startsWith('book/')) k]}');
}

// ---------------------------------------------------------------- relaunch

Future<void> relaunch(WidgetTester t, Directory docs, Directory support) async {
  final t0 = DateTime.now();
  final m = await launch(t, ScriptedSource());
  await idle(t, 1500);
  final shown = find.byKey(const ValueKey('book_notice')).evaluate().isNotEmpty;
  log('RELAUNCH notice shown=$shown migration=${BookStore.lastMigration}');
  check(!shown && BookStore.lastMigration == null, 'relaunch: no notice, nothing migrated (the notice was shown once)');
  await shot(t, '50-relaunch');
  await dismissDialogs(t);
  final info = await BookStore.current!.op({'op': 'info'});
  final target = await coreSchema();
  check(info['schema_version'] == target && info['schema_opened_from'] == target,
      'relaunch: the book opens as schema $target, the core\'s latest (${info['schema_opened_from']})');
  final cats = obj(await BookStore.current!.engine.storeOp({'op': 'categories'}));
  check(jsonEncode(cats['categories']) == File('$outDir/categories-after-$layout.json').readAsStringSync(),
      'relaunch: categories as after the first launch (add_fixed_categories added nothing more)');
  final pre = Directory('${docs.path}/book').listSync().whereType<File>().where((f) => f.path.endsWith('-pre-migration.sqlite')).length;
  check(pre == 1, 'relaunch: still one pre-migration copy ($pre)');
  if (layout == 'v4empty') {
    final live = [for (final r in await BookStore.current!.rows()) if (r['state'] == 'live') r];
    check(live.isEmpty, 'relaunch: the book is empty again after the deleted scan (live ${live.length})');
  } else {
    await checkRows('relaunch');
    await checkBookSettings('relaunch');
  }
  await waitFor(t, () => m.modelLoaded || m.loadInfo.contains('fail'), 'auto-load', seconds: 900);
  log('RELAUNCH launch-to-ready ${DateTime.now().difference(t0).inMilliseconds} ms loaded=${m.modelLoaded} adapter=${m.adapterInfo} theme=${m.settings.theme} '
      'last_tab=${m.settings.lastTab} settings=${File('${support.path}/settings.json').existsSync() ? File('${support.path}/settings.json').readAsStringSync().replaceAll('\n', '') : 'none'}');
  check(m.modelLoaded, 'relaunch: the model auto-loads');
  if (layout != 'v3') check(m.settings.theme == 'dark', 'relaunch: settings kept (theme ${m.settings.theme})');
  log('RELAUNCH book dir ${listing(Directory('${docs.path}/book'))}');
  await shot(t, '51-relaunch-ready');
  if (layout != 'v4empty') {
    await checkToReview(t, m, docs, 'relaunch');
    await checkBookAndSummary(t, 'relaunch');
  }
}
