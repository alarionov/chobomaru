// Questionable items on the review screen (core op item_suspects, faked here): the core marks, the app shows.
// Fast-food shapes (qty marks read as prices; a set price given to each component), one sentence per reason
// (en and ja), the per-item delete with Undo, "Remove N marked items…" through a confirm sheet (cancel changes
// nothing, confirm removes, one Undo restores all), no button for a proposal that is not all marked, the total
// unchanged and the checks rerun to green, the meta.json record, and "Show on receipt" with the photo and with
// the read lines.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart' show Processed;
import 'package:chobomaru/app/receipt_save.dart';
import 'package:chobomaru/app/shell.dart' show ChoboMaterialApp;
import 'package:chobomaru/dataset/dataset.dart';
import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:chobomaru/ui/receipt_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:chobomaru/ui/record/record_view.dart';

import '../../support/record_nav.dart' show closeEditor;

const _allReasons = [
  'qty_token',
  'alt_reads_quantity',
  'alt_reads_differently',
  'no_price_format',
  'amount_reused',
  'amount_not_printed',
  'summary_line',
  'removal_fixes_sum',
];

/// A fake core: item_suspects marks items by name ([reasons]); the sum, `sum_holds`, the sources (lines whose
/// text is the name / whose digits are the amount) and `remove_marked` follow the items it is given, so a
/// rerun after a removal answers for the new list. [proposals] are returned as given while the sum fails.
class _Core implements LedgerApi {
  _Core(this.reasons, {this.proposals = const []});
  final Map<String, List<String>> reasons;
  final List<Map<String, Object?>> proposals;
  final calls = <Map<String, Object?>>[];
  final events = <Map<String, Object?>>[];

  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) async {
    if ((e['options'] as Map?)?['dry_run'] == true) {
      return {
        'allocation': {'mode': 'inclusive', 'parts': [], 'main_category': 'food', 'unallocated': 0}
      };
    }
    events.add(e);
    return {'event_id': e['event_id'], 'outcome': 'added', 'decisions_needed': []};
  }

  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> d) async => {};

  Future<Object?> op(Map<String, Object?> o) async {
    calls.add(o);
    if (o['op'] != 'item_suspects') throw StateError('op ${o['op']}');
    final rc = (o['receipt'] as Map).cast<String, Object?>();
    final total = rc['total'] as int;
    final items = (rc['items'] as List).cast<Map>();
    final lines = (o['lines'] as List).cast<Map>();
    final sum = items.fold<int>(0, (a, i) => a + ((i['amount'] as int?) ?? 0));
    final out = <Map<String, Object?>>[];
    final marked = <int>[];
    for (final (k, i) in items.indexed) {
      final rs = reasons['${i['name']}'] ?? const <String>[];
      final suspect = rs.any((r) => r != 'removal_fixes_sum');
      if (suspect) marked.add(k);
      final amt = [for (final (n, l) in lines.indexed) if ('${l['text']}'.replaceAll(RegExp(r'\D'), '') == '${i['amount']}') n];
      final name = [for (final (n, l) in lines.indexed) if (l['text'] == i['name']) n];
      out.add({
        'index': k,
        'amount': i['amount'],
        'source': {'amount': amt.isEmpty ? null : amt, 'name': name.isEmpty ? null : name},
        'suspect': suspect,
        'reasons': rs,
      });
    }
    final after = sum - marked.fold<int>(0, (a, k) => a + ((items[k]['amount'] as int?) ?? 0));
    return {
      'sum': sum,
      'targets': [
        {'check': 'total', 'amount': total}
      ],
      'sum_holds': sum == total,
      'items': out,
      'proposals': sum == total ? [] : proposals,
      'remove_marked': marked.isNotEmpty && sum != total && after == total ? {'remove': marked, 'sum': after, 'holds': 'total'} : null,
    };
  }
}

/// A receipt whose items do not add up to [total] (the model's check failed), with one OCR line per box.
Processed _receipt(List<(String, int)> items, List<String> lines, {int total = 950, String? dir, Map<String, Object?>? alt}) => Processed('/nonexistent/r.jpg', datasetDir: dir)
  ..ocr = {
    'engine': 'ppocr',
    'image_size': [400, 700],
    'lines': [
      for (final (n, t) in lines.indexed)
        {
          'text': t,
          'box': [20, 20 + n * 50, 380, 60 + n * 50],
          'row': n,
        }
    ],
  }
  ..altOcr = alt
  // what the extract was given (dateGuardOpts): item_suspects gets the same alt_ocr
  ..dateOpts = {'alt_ocr': ?alt}
  ..classifierItems = [for (final _ in items) 'food']
  ..category = 'food'
  ..result = {
    'decision': 'ask',
    'date_iso': '2026-12-10',
    'reasons': ['check:items_sum_to_subtotals'],
    'check': {
      'checks': {'items_sum_to_subtotals': false}
    },
    'receipt': {
      'merchant': 'バーガー屋',
      'total': total,
      'items': [
        for (final (n, a) in items) {'name': n, 'amount': a, 'tax_rate': 8}
      ],
    },
  };

// 810, 12, 12, 17, 140 vs 950: the 12 / 12 / 17 are quantity marks read as prices
const _qtyItems = [('ハンバーガー', 810), ('ポテトM', 12), ('コーラM', 12), ('ナゲット', 17), ('アップルパイ', 140)];
const _qtyLines = ['ハンバーガー', '¥810', 'ポテトM', '12', 'コーラM', '12', 'ナゲット', '17', 'アップルパイ', '¥140', '合計', '¥950'];
const _qtyReasons = {
  'ポテトM': ['qty_token', 'removal_fixes_sum'],
  'コーラM': ['qty_token', 'removal_fixes_sum'],
  'ナゲット': ['qty_token', 'removal_fixes_sum'],
};

// 810, 810, 810, 140 vs 950: the set price given to each component line
const _setItems = [('バーガーセット', 810), ('ポテトM', 810), ('コーラM', 810), ('アップルパイ', 140)];
const _setLines = ['バーガーセット', '¥810', 'ポテトM', 'コーラM', 'アップルパイ', '¥140', '合計', '¥950'];
const _setReasons = {
  'ポテトM': ['amount_reused'],
  'コーラM': ['amount_reused'],
};

Future<void> _open(WidgetTester t, _Core core, Processed it, {Locale locale = const Locale('en'), FinalWriter? writeFinal}) async {
  t.view.physicalSize = const Size(1200, 4800);
  t.view.devicePixelRatio = 2;
  addTearDown(t.view.reset);
  await t.pumpWidget(ChoboMaterialApp(
    locale: locale,
    home: Builder(
      builder: (c) => Scaffold(
        body: TextButton(
          key: const ValueKey('open'),
          onPressed: () => Navigator.of(c).push(MaterialPageRoute<void>(
              builder: (_) => CorrectionPage(item: it, ledger: core, storeOp: core.op, writeFinal: writeFinal ?? (_, _) async {}))),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await t.tap(find.byKey(const ValueKey('open')));
  await t.pumpAndSettle();
}

Future<void> _tap(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  await t.ensureVisible(f);
  await t.pumpAndSettle();
  await t.tap(f);
  await t.pumpAndSettle();
}

/// Save (its progress bar animates until the "Saved" dialog is closed, so frames are pumped by hand).
Future<void> _save(WidgetTester t) async {
  await t.ensureVisible(find.byKey(const ValueKey('save')));
  await t.pumpAndSettle();
  await t.tap(find.byKey(const ValueKey('save')));
  for (var i = 0; i < 10 && find.byKey(const ValueKey('ok')).evaluate().isEmpty; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
  await t.tap(find.byKey(const ValueKey('ok')));
  for (var i = 0; i < 5; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

ReceiptPainter _painter(WidgetTester t, String key) => t.widget<CustomPaint>(find.byKey(ValueKey(key))).painter! as ReceiptPainter;
String _text(WidgetTester t, String key) => (t.widget<Text>(find.byKey(ValueKey(key)))).data!;
String? _note(WidgetTester t, int n) => t.widget<RecordRow>(find.byKey(ValueKey('item_row_$n'))).note;
bool _flag(WidgetTester t, int n) => t.widget<RecordRow>(find.byKey(ValueKey('item_row_$n'))).flagged;
String _amount(WidgetTester t, int n) => t.widget<RecordRow>(find.byKey(ValueKey('item_row_$n'))).amount!;
String _name(WidgetTester t, int n) => t.widget<RecordRow>(find.byKey(ValueKey('item_row_$n'))).title;

/// Opens item [n]'s editor (the record row).
Future<void> _openItem(WidgetTester t, int n) async {
  await closeEditor(t);
  await _tap(t, 'item_row_$n');
  expect(find.byKey(const ValueKey('line_editor')), findsOneWidget);
}

/// Deletes item [n] from its editor (the editor closes).
Future<void> _delete(WidgetTester t, int n) async {
  await _openItem(t, n);
  await _tap(t, 'item_delete_$n');
}
final _en = lookupAppLocalizations(const Locale('en'));
final _ja = lookupAppLocalizations(const Locale('ja'));

void main() {
  testWidgets('quantity marks: marked with reasons, item_suspects gets the boxed lines and alt_ocr', (t) async {
    final core = _Core(_qtyReasons);
    final alt = {
      'engine': 'vision',
      'lines': [
        {'text': '1コ', 'box': [20, 170, 380, 210]}
      ]
    };
    await _open(t, core, _receipt(_qtyItems, _qtyLines, alt: alt));
    final call = core.calls.single;
    expect(call['op'], 'item_suspects');
    expect((call['lines'] as List).first, {'text': 'ハンバーガー', 'box': [20, 20, 380, 60], 'row': 0});
    expect((call['alt_ocr'] as Map)['engine'], 'vision');
    expect(((call['alt_ocr'] as Map)['lines'] as List).single, {'text': '1コ', 'box': [20, 170, 380, 210]});
    expect([for (final i in ((call['receipt'] as Map)['items'] as List)) (i as Map)['amount']], [810, 12, 12, 17, 140]);
    // the marked items flagged on the record with their reason; the others plain
    for (final n in [1, 2, 3]) {
      expect(_flag(t, n), isTrue);
      expect(_note(t, n), isNull); // the reason is on the item's editor, not repeated on the record
    }
    await _openItem(t, 1);
    expect(find.byKey(const ValueKey('editor_reason_Looks like a quantity mark, not a price.')), findsOneWidget);
    await closeEditor(t);
    expect(_flag(t, 0), isFalse);
    expect(_flag(t, 4), isFalse);
    expect(find.text('Remove 3 marked items…'), findsOneWidget);
  });

  testWidgets('a set price on each component: amount_reused, "printed once but used 3 times"; no alt_ocr without Vision', (t) async {
    final core = _Core(_setReasons);
    await _open(t, core, _receipt(_setItems, _setLines));
    expect(core.calls.single.containsKey('alt_ocr'), isFalse);
    expect([_flag(t, 1), _flag(t, 2)], [isTrue, isTrue]);
    for (final n in [1, 2]) {
      await _openItem(t, n);
      expect(find.byKey(const ValueKey('editor_reason_This price is printed once but used 3 times.')), findsOneWidget);
    }
    await closeEditor(t);
    expect(_flag(t, 0), isFalse);
    expect(find.text('Remove 2 marked items…'), findsOneWidget);
  });

  test('every reason code has its own sentence in en and ja', () {
    const item = SuspectItem(index: 0, amount: 810, amountLines: [1], suspect: true);
    const all = ItemSuspects(sum: 0, sumHolds: false, items: [item, SuspectItem(index: 1, amount: 810), SuspectItem(index: 2, amount: 810)]);
    for (final l in [_en, _ja]) {
      final s = [for (final c in _allReasons) suspectReasonSentence(l, c, item, all)];
      expect(s.toSet().length, _allReasons.length);
      for (final (k, x) in s.indexed) {
        expect(x, isNot(l.reviewSuspectOther(_allReasons[k])));
        expect(x, isNotEmpty);
      }
    }
    expect(suspectReasonSentence(_en, 'amount_not_printed', item, all), 'Not found on the receipt.');
    expect(suspectReasonSentence(_ja, 'amount_reused', item, all), 'この価格は1回しか印字されていないのに、3回使われています。');
  });

  for (final locale in const [Locale('en'), Locale('ja')]) {
    testWidgets('every reason shows its sentence on the screen (${locale.languageCode})', (t) async {
      final core = _Core({'ポテトM': _allReasons});
      await _open(t, core, _receipt(_qtyItems, _qtyLines), locale: locale);
      final l = lookupAppLocalizations(locale);
      final s = core.calls.single;
      final all = ItemSuspects.fromJson((await core.op(s) as Map).cast<String, Object?>());
      // the item's editor lists every reason, one sentence each
      await _openItem(t, 1);
      for (final c in _allReasons) {
        expect(find.byKey(ValueKey('editor_reason_${suspectReasonSentence(l, c, all.item(1)!, all)}')), findsOneWidget, reason: c);
      }
    });
  }

  testWidgets('the per-item delete is on every line and has one Undo', (t) async {
    final core = _Core(_qtyReasons);
    await _open(t, core, _receipt(_qtyItems, _qtyLines));
    for (var n = 0; n < 5; n++) {
      await _openItem(t, n);
      expect(find.byKey(ValueKey('item_delete_$n')), findsOneWidget);
    }
    await closeEditor(t);
    await _delete(t, 0);
    expect(find.text('Items (4)'), findsOneWidget);
    expect(find.text('1 item removed.'), findsOneWidget);
    expect(_name(t, 0), 'ポテトM');
    await _tap(t, 'items_undo');
    expect(find.text('Items (5)'), findsOneWidget);
    expect(_name(t, 0), 'ハンバーガー');
    expect(_amount(t, 0), '¥810');
    expect(find.byKey(const ValueKey('items_undo')), findsNothing);
  });

  testWidgets('Remove marked: the sheet lists them with before -> after; cancel changes nothing; confirm removes; '
      'the total stays and the checks rerun to green; one Undo restores all; Save records it', (t) async {
    final core = _Core(_qtyReasons);
    Map<String, Object?>? written;
    await _open(t, core, _receipt(_qtyItems, _qtyLines), writeFinal: (_, d) async => written = d);
    expect(_text(t, 'decision_text'), 'Please check 3 items');

    await _tap(t, 'remove_marked');
    expect(find.byKey(const ValueKey('remove_marked_sheet')), findsOneWidget);
    for (final (k, (name, amount)) in [('ポテトM', '¥12'), ('コーラM', '¥12'), ('ナゲット', '¥17')].indexed) {
      final tile = find.byKey(ValueKey('rm_item_$k'));
      expect(find.descendant(of: tile, matching: find.text(name)), findsOneWidget);
      expect(find.descendant(of: tile, matching: find.text(amount)), findsOneWidget);
    }
    expect(_text(t, 'rm_sum'), 'Items add up to ¥991 → ¥950');
    expect(_text(t, 'rm_target'), 'Printed total: ¥950');
    await _tap(t, 'rm_cancel');
    expect(find.text('Items (5)'), findsOneWidget);
    expect(core.calls.length, 1); // nothing reran: nothing changed
    expect(find.byKey(const ValueKey('items_undo')), findsNothing);

    await _tap(t, 'remove_marked');
    await _tap(t, 'rm_confirm');
    expect(find.text('Items (2)'), findsOneWidget);
    expect([_name(t, 0), _name(t, 1)], ['ハンバーガー', 'アップルパイ']);
    expect(t.widget<RecordRow>(find.byKey(const ValueKey('line_total'))).amount, '¥950'); // never changed by a removal
    expect(core.calls.length, 2); // the checks reran on the new items
    expect(_text(t, 'decision_text'), 'Looks right');
    expect(find.byKey(const ValueKey('remove_marked')), findsNothing);
    expect(find.text('3 items removed.'), findsOneWidget);

    await _tap(t, 'items_undo');
    expect(find.text('Items (5)'), findsOneWidget);
    expect([for (var n = 0; n < 5; n++) _amount(t, n)], ['¥810', '¥12', '¥12', '¥17', '¥140']);
    expect(_text(t, 'decision_text'), 'Please check 3 items');

    await _tap(t, 'remove_marked');
    await _tap(t, 'rm_confirm');
    await _save(t);
    final row = ((core.events.single['rows'] as List).single as Map);
    expect(row['amount_jpy'], 950);
    expect([for (final i in (((core.events.single['receipt'] as Map)['classify'] as Map)['items'] as List)) (i as Map)['amount']], [810, 140]);
    final rec = (written!['item_removals'] as List).cast<Map>();
    expect([for (final r in rec) r['index']], [1, 2, 3]);
    expect([for (final r in rec) r['amount']], [12, 12, 17]);
    expect(rec.every((r) => r['via'] == 'marked' && r['suspect'] == true), isTrue);
    expect(rec.first['reasons'], ['qty_token', 'removal_fixes_sum']);

    // meta.json carries the record beside the save state (the private regression set reads meta.json)
    final doc = written!;
    final meta = await t.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('chobo_suspects');
      try {
        await File('${dir.path}/meta.json').writeAsString(jsonEncode({'status': 'ask'}));
        await DatasetFolder.at(dir).writeFinal(doc);
        return jsonDecode(await File('${dir.path}/meta.json').readAsString()) as Map;
      } finally {
        await dir.delete(recursive: true);
      }
    });
    expect(meta!['status'], 'ask');
    expect(meta['saved'], isTrue);
    expect([for (final r in (meta['item_removals'] as List).cast<Map>()) r['index']], [1, 2, 3]);
  });

  testWidgets('an undone single delete is not recorded; a kept one is (via item)', (t) async {
    final core = _Core(_qtyReasons);
    Map<String, Object?>? written;
    await _open(t, core, _receipt(_qtyItems, _qtyLines), writeFinal: (_, d) async => written = d);
    await _delete(t, 4);
    await _tap(t, 'items_undo');
    await _delete(t, 3);
    await _save(t);
    final rec = (written!['item_removals'] as List).cast<Map>();
    expect(rec.single['index'], 3);
    expect(rec.single['via'], 'item');
    expect(rec.single['reasons'], ['qty_token', 'removal_fixes_sum']);
  });

  testWidgets('a proposal that is not all marked gives no button and no hint', (t) async {
    final core = _Core(const {}, proposals: [
      {'remove': [4], 'sum': 851, 'holds': 'total', 'all_suspect': false},
    ]);
    await _open(t, core, _receipt(_qtyItems, _qtyLines, total: 851));
    expect(core.calls, hasLength(1));
    expect(find.byKey(const ValueKey('remove_marked')), findsNothing);
    for (var n = 0; n < 5; n++) {
      expect(_flag(t, n), isFalse);
    }
    expect(find.textContaining('Remove'), findsNothing);
  });

  testWidgets('the photo strip with the stored photo: the item opened is lit on the photo and in its crop, price and name distinct', (t) async {
    final dir = Directory.systemTemp.createTempSync('chobo_photo');
    addTearDown(() => dir.deleteSync(recursive: true));
    // a 1x1 PNG as the data-set copy of the photo
    File('${dir.path}/original.png').writeAsBytesSync(base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=='));
    final core = _Core(_qtyReasons);
    await _open(t, core, _receipt(_qtyItems, _qtyLines, dir: dir.path));
    // the photo by default when one is kept; Photo / Read text below the strip
    expect(find.byKey(const ValueKey('receipt_photo_image')), findsOneWidget);
    expect(find.byKey(const ValueKey('receipt_mode')), findsOneWidget);
    // ポテトM is line 2, its price "12" line 3: price filled, name outlined (two sets, two colours)
    await _openItem(t, 1);
    expect(find.byKey(const ValueKey('receipt_crop_photo')), findsOneWidget);
    var p = _painter(t, 'receipt_crop_boxes');
    expect(p.priceLines, {3});
    expect(p.nameLines, {2});
    expect(p.colors.price, isNot(p.colors.name));
    await closeEditor(t);
    p = _painter(t, 'receipt_photo_boxes');
    expect(p.priceLines, {3});
    expect(p.nameLines, {2});
    expect(p.drawText, isFalse);
    // the read text: the same boxes, the three marked items' best lines styled in place
    await _tap(t, 'receipt_mode_text');
    p = _painter(t, 'receipt_canvas');
    expect(p.priceLines, {3});
    expect(p.markedLines, containsAll([2, 3, 4, 6, 7]));
    // Delete photo lives on the whole receipt
    expect(find.byKey(const ValueKey('receipt_delete_photo')), findsNothing);
    await _tap(t, 'strip_whole');
    expect(find.byKey(const ValueKey('receipt_delete_photo')), findsOneWidget);
  });

  testWidgets('no stored photo: the drawing only, no photo control; the crop draws the read text', (t) async {
    final core = _Core(_setReasons);
    await _open(t, core, _receipt(_setItems, _setLines));
    expect(find.byKey(const ValueKey('receipt_mode')), findsNothing);
    expect(find.byKey(const ValueKey('receipt_photo')), findsNothing);
    await _openItem(t, 2);
    expect(find.byKey(const ValueKey('receipt_crop_photo')), findsNothing);
    final p = _painter(t, 'receipt_crop_boxes');
    expect(p.drawText, isTrue);
    expect(p.priceLines, {1}); // ¥810
    expect(p.nameLines, {3}); // コーラM
  });

  testWidgets('a tapped line on the strip opens its item; a removed item is struck through where it sits', (t) async {
    final core = _Core(_qtyReasons);
    await _open(t, core, _receipt(_qtyItems, _qtyLines));
    // tap line 4 (コーラM, item 2): box y 220..260 in image pixels
    // no photo kept: the strip draws the read text
    final canvas = find.descendant(of: find.byKey(const ValueKey('receipt_view')), matching: find.byKey(const ValueKey('receipt_canvas')));
    final p = t.widget<CustomPaint>(canvas).painter! as ReceiptPainter;
    final scroll = find.descendant(of: find.byKey(const ValueKey('receipt_view')), matching: find.byType(Scrollable)).first;
    final origin = t.getTopLeft(canvas);
    final y = 240 * p.scale;
    // bring the line into the strip's window first
    final view = t.getRect(find.byKey(const ValueKey('receipt_view')));
    if (origin.dy + y > view.bottom - 4) {
      await t.drag(scroll, Offset(0, -(origin.dy + y - view.center.dy)));
      await t.pumpAndSettle();
    }
    await t.tapAt(t.getTopLeft(canvas) + Offset(200 * p.scale, y));
    await t.pumpAndSettle();
    expect(find.byKey(const ValueKey('line_editor')), findsOneWidget);
    expect(find.byKey(const ValueKey('item_amount_2')), findsOneWidget);
    expect(_painter(t, 'receipt_crop_boxes').nameLines, {4});
    expect(_painter(t, 'receipt_crop_boxes').priceLines, {3}); // the core's best price line for it
    await closeEditor(t);
    await _delete(t, 3);
    expect(t.widget<CustomPaint>(canvas).painter, isA<ReceiptPainter>().having((p) => p.removedLines, 'removed', containsAll([6, 7])));
  });

  test('ItemSuspects.fromJson reads the core document (null sources, holds, remove_marked)', () {
    final s = ItemSuspects.fromJson({
      'sum': 991,
      'targets': [
        {'check': 'total', 'amount': 950}
      ],
      'sum_holds': false,
      'items': [
        {'index': 0, 'amount': 810, 'source': {'amount': [1], 'name': [0]}, 'suspect': false, 'reasons': []},
        {'index': 1, 'amount': 41, 'source': {'amount': null, 'name': null}, 'suspect': true, 'reasons': ['amount_not_printed']},
      ],
      'proposals': [
        {'remove': [1], 'sum': 950, 'holds': 'total', 'all_suspect': true}
      ],
      'remove_marked': {'remove': [1], 'sum': 950, 'holds': 'total'},
    });
    expect(s.targets, {'total': 950});
    expect(s.item(1)!.amountLines, isNull);
    expect(s.item(0)!.nameLines, [0]);
    expect(s.removeMarked!.holds, 'total');
    expect(s.proposals.single.allSuspect, isTrue);
    expect(ItemSuspects.fromJson({'sum': 0, 'sum_holds': true, 'remove_marked': null}).removeMarked, isNull);
  });
}
