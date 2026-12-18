// Invented receipts for the review record (design A states a–e, design/review-redesign/A.html) and a fake
// core that answers like the recorded one: item_suspects (sum, targets, sum_holds, per item suspect / reasons /
// source) and the split dry run (allocation parts by the items' categories, the remainder to the main category).
// No owner data: every shop, item and number here is made up.
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:chobomaru/app/app_model.dart' show Processed;
import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A fake core: item_suspects marks the items named in [marked] with [reason]; the sources are the lines whose
/// text is the item's name / whose digits are its amount. apply: the dry-run allocation by item category.
class RecordCore implements LedgerApi {
  RecordCore({this.marked = const {}, this.reason = 'alt_reads_differently', this.checked, this.differ = const {}});
  final Set<String> marked;
  final String reason;

  /// Core pass15f: the `checked` block to answer (null: none, an older core); per item, `reader` is `differ` for
  /// the names in [differ] (else `agree` when [checked] says a second reader ran, else `not_checked`) and
  /// `confirmed` = not suspect and not in [differ], as the core defines it.
  final Map<String, Object?>? checked;
  final Set<String> differ;
  final suspectCalls = <Map<String, Object?>>[];
  final applied = <Map<String, Object?>>[];

  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) async {
    final dry = ((e['options'] as Map?) ?? const {})['dry_run'] == true;
    if (!dry) applied.add(e);
    final rc = (e['receipt'] as Map?) ?? const {};
    final cl = (rc['classify'] as Map?) ?? const {};
    final items = ((cl['items'] as List?) ?? const []).cast<Map>();
    final main = '${(((e['rows'] as List?) ?? const []).firstOrNull as Map?)?['category'] ?? 'food'}';
    final cats = {for (final c in ((e['item_categories'] as List?) ?? const []).cast<Map>()) c['index'] as int: '${c['category']}'};
    final parts = <String, (int, List<int>)>{};
    var sum = 0;
    for (final (k, i) in items.indexed) {
      final a = (i['amount'] as num?)?.toInt() ?? 0;
      sum += a;
      final c = cats[k] ?? main;
      final p = parts[c] ?? (0, <int>[]);
      parts[c] = (p.$1 + a, [...p.$2, k]);
    }
    final total = (cl['total'] as num?)?.toInt() ?? sum;
    final rest = total - sum;
    if (rest != 0) {
      final p = parts[main] ?? (0, <int>[]);
      parts[main] = (p.$1 + rest, p.$2);
    }
    return {
      'event_id': e['event_id'],
      'outcome': 'added',
      'allocation': {
        'mode': 'inclusive',
        'parts': [for (final MapEntry(key: c, value: p) in parts.entries) {'category': c, 'amount': p.$1, 'items': p.$2}],
        'main_category': main,
        'unallocated': rest,
      },
    };
  }

  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> d) async => {};

  Future<Object?> op(Map<String, Object?> o) async {
    if (o['op'] != 'item_suspects') return const <Object?>[];
    suspectCalls.add(o);
    final rc = (o['receipt'] as Map).cast<String, Object?>();
    final items = (rc['items'] as List).cast<Map>();
    final lines = (o['lines'] as List).cast<Map>();
    final sum = items.fold<int>(0, (a, i) => a + ((i['amount'] as int?) ?? 0));
    return {
      'sum': sum,
      'targets': [
        {'check': 'total', 'amount': rc['total']}
      ],
      'sum_holds': sum == rc['total'],
      'items': [
        for (final (k, i) in items.indexed)
          {
            'index': k,
            'amount': i['amount'],
            'source': {
              'amount': [for (final (n, l) in lines.indexed) if ('${l['text']}'.replaceAll(RegExp(r'\D'), '') == '${i['amount']}') n],
              'name': [for (final (n, l) in lines.indexed) if (l['text'] == i['name']) n],
            },
            'suspect': sum != rc['total'] && marked.contains(i['name']),
            'reasons': sum != rc['total'] && marked.contains(i['name']) ? [reason] : <String>[],
            if (checked != null) ...{
              'reader': differ.contains(i['name']) ? 'differ' : (checked!['second_reader'] == true ? 'agree' : 'not_checked'),
              'confirmed': !(sum != rc['total'] && marked.contains(i['name'])) && !differ.contains(i['name']),
            },
          }
      ],
      'proposals': [],
      'remove_marked': null,
      'checked': ?checked,
    };
  }
}

/// One invented receipt: the shop, the date line, items (name, amount), extra printed lines, the total.
class RecordReceipt {
  const RecordReceipt(this.shop, this.date, this.items, {this.extra = const [], required this.total, this.dateLine2});
  final String shop, date;
  final List<(String, int)> items;
  final List<(String, int)> extra;
  final int total;

  /// A second printed date (state b: the issue date at the bottom).
  final String? dateLine2;

  /// The printed lines, one box each (a name and its price are two boxes on one row).
  List<Map<String, Object?>> lines() {
    final out = <Map<String, Object?>>[];
    var row = 0;
    void line(String text, double x0, double x1) => out.add({'text': text, 'box': [x0, 40 + row * 44, x1, 74 + row * 44], 'row': row});
    line(shop, 60, 340);
    row++;
    line(date, 20, 300);
    row++;
    for (final (n, a) in [...items, ...extra]) {
      line(n, 20, 230);
      line('¥${_comma(a)}', 260, 380);
      row++;
    }
    line('合計', 20, 120);
    line('¥${_comma(total)}', 240, 380);
    row++;
    if (dateLine2 != null) {
      line(dateLine2!, 20, 330);
      row++;
    }
    return out;
  }

  int get height => 60 + (lines().map((l) => l['row'] as int).reduce((a, b) => a > b ? a : b) + 1) * 44 + 40;
}

String _comma(int v) => v.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+$)'), (m) => '${m[1]},');

/// (a) green: everything adds up, every check holds.
const recordA = RecordReceipt('フレッシュマートさくら', '2026/05/28(木) 18:42',
    [('ドリップコーヒー', 398), ('バナナ', 198), ('ベビーチーズ', 428), ('ミニトマト', 258), ('牛乳 1L', 287)],
    total: 1569);

/// (b) the date printed twice (the top with the time, the bottom "発行").
const recordB = RecordReceipt('ドラッグひばり', '2026/05/28(木) 18:42', [('ハンドソープ 詰替', 398), ('目薬 クール', 1280), ('ばんそうこう', 548), ('マスク 30枚', 1054)],
    total: 3280, dateLine2: '2026/05/29 09:02 発行');

/// (c) 8 items, ヨーグルト 4P read as ¥1,280 (the receipt adds up with ¥128).
const recordC = RecordReceipt('スーパーみどり', '2026/05/28(木) 17:10', [
  ('牛乳 1L', 248),
  ('食パン 6枚', 198),
  ('たまご 10個', 278),
  ('鶏もも肉', 698),
  ('キャベツ', 158),
  ('お米 5kg', 3980),
  ('ヨーグルト 4P', 1280),
  ('電気ケトル', 4980),
], total: 10668);

/// (d) two categories and a ¥30 bag fee that is no item.
const recordD = RecordReceipt('ホームセンターいずみ', '2026/05/27(水) 11:05', [
  ('緑茶 2L', 158),
  ('せんべい', 298),
  ('バナナ', 198),
  ('食パン 6枚', 596),
  ('トイレットペーパー', 698),
  ('台所用洗剤', 548),
  ('収納ケース', 2904),
], extra: [('袋代', 30)], total: 5430);

/// (e) read with the date and registration finder only: the shop and the total are typed.
const recordE = RecordReceipt('カグラザカ アオイ', '2026年6月2日(火) 14:10', [('ダイニングセット', 1234567)], total: 1234567);

/// The scan of [r] as the review screen gets it. [reasons]: the model's failed checks; [checks]: the 12 named
/// checks (all true unless listed in [reasons]).
Processed recordScan(RecordReceipt r,
    {List<String> reasons = const [], Map<String, Object?> extra = const {}, String category = 'food', String? photoPath, bool noAi = false}) {
  final lines = r.lines();
  const names = [
    'schema_valid', 'items_sum_to_subtotals', 'tax_consistent', 'parts_sum_to_total', 'date_plausible', 'registration_format', //
    'items_plausible', 'values_printed', 'adjustments_valid', 'tax_null_allowed', 'no_review_reason', 'values_on_lines',
  ];
  final iso = r.date.startsWith('2026年') ? '2026-06-02' : r.date.substring(0, 10).replaceAll('/', '-');
  return Processed(photoPath ?? '/nonexistent/${r.shop}.jpg')
    ..ocr = {'engine': 'ppocr', 'image_size': [400, r.height], 'lines': lines}
    ..classifierItems = [for (final _ in r.items) category]
    ..category = category
    ..result = noAi
        ? {
            'decision': 'ask',
            'reasons': ['no_ai'],
            'no_ai': true,
            'date_iso': iso,
            'receipt': {'merchant': null, 'total': null, 'items': [], 'adjustments': [], 'registration_number': 'T7012345678901'},
            ...extra,
          }
        : {
            'decision': reasons.isEmpty ? 'accept' : 'ask',
            'date_iso': iso,
            'reasons': reasons,
            'check': {
              'checks': {for (final n in names) n: !reasons.contains('check:$n')},
              'review_reason': null,
            },
            'receipt': {
              'merchant': r.shop,
              'total': r.total,
              'registration_number': 'T7012345678901',
              'subtotal_10': r.total,
              'tax_10': (r.total / 11).round(),
              'items': [for (final (n, a) in r.items) {'name': n, 'amount': a, 'tax_rate': 10}],
            },
            ...extra,
          };
}

/// (b)'s extra result keys: the date guard's conflict and the resolution's two printed dates.
Map<String, Object?> recordBDate() {
  final lines = recordB.lines();
  int lineOf(String text) => lines.indexWhere((l) => l['text'] == text);
  return {
    'date_flagged': true,
    'date_reasons': ['conflict'],
    'date': {
      'resolution': {
        'date': '2026-05-28',
        'candidates': [
          {'iso': '2026-05-28', 'line': lineOf(recordB.date)},
          {'iso': '2026-05-29', 'line': lineOf(recordB.dateLine2!)},
        ],
      },
    },
  };
}

/// An invented "photo" of [r]: the printed lines on slightly warm paper, a little tilted shading, in the
/// image pixels of the boxes (so the highlight boxes sit on the text). Written to [path] (PNG).
Future<void> writeRecordPhoto(WidgetTester t, RecordReceipt r, String path) async {
  await t.runAsync(() async {
    final w = 400.0, h = r.height.toDouble();
    final rec = ui.PictureRecorder();
    final c = Canvas(rec, Rect.fromLTWH(0, 0, w, h));
    c.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFF3A3F3D));
    c.drawRect(Rect.fromLTWH(6, 4, w - 12, h - 8), Paint()..color = const Color(0xFFF6F1E6));
    for (final l in r.lines()) {
      final b = (l['box'] as List).cast<num>();
      final pb = ui.ParagraphBuilder(ui.ParagraphStyle(fontSize: 22, fontFamily: 'NotoSansJP'))
        ..pushStyle(ui.TextStyle(color: const Color(0xFF2B2B2B), fontFamily: 'NotoSansJP', fontSize: 22))
        ..addText('${l['text']}');
      final p = pb.build()..layout(ui.ParagraphConstraints(width: (b[2] - b[0]).toDouble() + 40));
      final x = '${l['text']}'.startsWith('¥') ? b[2] - p.maxIntrinsicWidth : b[0].toDouble();
      c.drawParagraph(p, Offset(x.toDouble(), b[1].toDouble() + 2));
    }
    final img = await rec.endRecording().toImage(w.toInt(), h.toInt());
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    File(path).writeAsBytesSync(Uint8List.sublistView(png!));
  });
}

/// Decodes [f] into the image cache (outside the fake-async zone), so an Image.file of it paints at once.
Future<void> decodePhoto(WidgetTester t, File f) async {
  await t.runAsync(() async {
    final done = Completer<void>();
    final stream = FileImage(f).resolve(ImageConfiguration.empty);
    late final ImageStreamListener l;
    l = ImageStreamListener((_, _) {
      if (!done.isCompleted) done.complete();
      stream.removeListener(l);
    }, onError: (e, _) {
      if (!done.isCompleted) done.completeError(e);
    });
    stream.addListener(l);
    await done.future.timeout(const Duration(seconds: 10));
  });
}
