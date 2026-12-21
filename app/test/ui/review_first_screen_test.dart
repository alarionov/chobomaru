// The review screen on a phone (design A, "read first, tap to edit"): what needs attention is on the first
// screen, without scrolling (owner's design driver "easy by default"). Regression (2026-12-13): the drawn receipt
// (up to 420 pt) sat above the check sentence and the fields, so on a phone both were off-screen at first sight.
// At 375x667 and 375x812, en and ja, text x1 and x2, for an accepted receipt, an "ask" receipt (a date check)
// and a receipt with a questionable item (core item_suspects, faked): the banner's sentence and its button
// ("Check …") lie fully on screen above Save, the record (the shop line) starts on the first screen, the photo
// strip's controls sit below the strip, every amount on the first screen is whole (no clipped digits), and the
// questionable lines are marked on the strip. The banner's button opens the first flagged line's editor.
// Layout errors (overflows) fail the test.
import 'package:chobomaru/app/app_model.dart' show Processed;
import 'package:chobomaru/app/shell.dart' show ChoboMaterialApp;
import 'package:chobomaru/store/book_store.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:chobomaru/ui/receipt_view.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/golden.dart' show loadGoldenFonts, needsJapaneseFont;

/// A fake core: item_suspects marks the items named in [marked]; the sources are the lines whose text is the
/// name / whose digits are the amount.
class _Core implements LedgerApi {
  _Core(this.marked);
  final Set<String> marked;

  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> e) async => {
        'allocation': {'mode': 'inclusive', 'parts': [], 'main_category': 'food', 'unallocated': 0}
      };

  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> d) async => {};

  Future<Object?> op(Map<String, Object?> o) async {
    if (o['op'] != 'item_suspects') throw StateError('op ${o['op']}');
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
            'suspect': marked.contains(i['name']),
            'reasons': marked.contains(i['name']) ? ['qty_token'] : <String>[],
          }
      ],
      'proposals': [],
      'remove_marked': null,
    };
  }
}

const _items = [('ハンバーガー', 810), ('ポテトM', 12), ('コーラM', 12), ('ナゲット', 17), ('アップルパイ', 140)];
const _lines = ['テストバーガー', '2026/12/10', 'ハンバーガー', '¥810', 'ポテトM', '12', 'コーラM', '12', 'ナゲット', '17', 'アップルパイ', '¥140', '合計', '¥950'];

/// [reasons]: the model's failed checks (empty: accepted). [total]: the printed total.
Processed _receipt(List<String> reasons, {int total = 950}) => Processed('/nonexistent/r.jpg')
  ..ocr = {
    'engine': 'ppocr',
    'image_size': [400, 760],
    'lines': [
      for (final (n, t) in _lines.indexed) {'text': t, 'box': [20, 20 + n * 50, 380, 60 + n * 50], 'row': n}
    ],
  }
  ..classifierItems = [for (final _ in _items) 'food']
  ..category = 'food'
  ..result = {
    'decision': reasons.isEmpty ? 'accept' : 'ask',
    'date_iso': '2026-12-10',
    'reasons': reasons,
    'receipt': {
      'merchant': 'テストバーガー',
      'total': total,
      'items': [
        for (final (n, a) in _items) {'name': n, 'amount': a, 'tax_rate': 8}
      ],
    },
  };

typedef _Case = ({String name, Processed Function() item, Set<String> marked, String? editor});

final _cases = <_Case>[
  // the items add up to the total (991 - 41 = 950: the quantity marks removed)
  (name: 'accepted', item: () => _receipt(const [], total: 991), marked: const {}, editor: null),
  (name: 'ask (date)', item: () => _receipt(const ['check:date_plausible'], total: 991), marked: const {}, editor: 'date'),
  (
    name: 'questionable item',
    item: () => _receipt(const ['check:items_sum_to_subtotals']),
    marked: const {'ポテトM', 'コーラM', 'ナゲット'},
    editor: 'item_amount_1'
  ),
];

/// [inner] lies fully inside [outer] (half a pixel of rounding).
void _inside(Rect inner, Rect outer, String what) {
  expect(inner.left >= outer.left - 0.5 && inner.top >= outer.top - 0.5 && inner.right <= outer.right + 0.5 && inner.bottom <= outer.bottom + 0.5, isTrue,
      reason: '$what $inner is not inside $outer');
}

Rect _rect(WidgetTester t, Finder f) => t.getRect(f);

void main() {
  // real glyph widths (the machine's Japanese font, as text_scale_overflow_test): the test font's square
  // glyphs make an English sentence about twice as long as on a phone
  setUpAll(loadGoldenFonts);

  for (final size in const [Size(375, 667), Size(375, 812)]) {
    for (final lang in const ['en', 'ja']) {
      for (final scale in const [1.0, 2.0]) {
        for (final c in _cases) {
          testWidgets('${size.width.toInt()}x${size.height.toInt()} $lang text x$scale, ${c.name}: banner and record on the first screen', (t) async {
            if (needsJapaneseFont case final why?) return markTestSkipped(why);
            t.view.physicalSize = size * 3;
            t.view.devicePixelRatio = 3;
            t.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(t.view.reset);
            addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
            final errors = <String>[];
            final old = FlutterError.onError;
            FlutterError.onError = (d) => errors.add(d.exceptionAsString().split('\n').first);
            try {
              final core = _Core(c.marked);
              await t.pumpWidget(ChoboMaterialApp(
                  locale: Locale(lang),
                  home: CorrectionPage(item: c.item(), ledger: core, storeOp: core.op, writeFinal: (_, _) async {})));
              await t.pumpAndSettle();
            } finally {
              FlutterError.onError = old;
            }
            expect(errors, isEmpty, reason: errors.toSet().join(' | '));

            final saveTop = _rect(t, find.byKey(const ValueKey('save'))).top;
            final above = Rect.fromLTRB(0, 0, size.width, saveTop);
            // the banner: its sentence and its button fully on screen above Save
            final sentence = find.byKey(const ValueKey('decision_text'));
            expect(sentence, findsOneWidget);
            _inside(_rect(t, sentence), above, 'banner sentence');
            if (c.editor != null) _inside(_rect(t, find.byKey(const ValueKey('banner_action'))), above, 'banner button');
            // the record starts on the first screen
            expect(_rect(t, find.byKey(const ValueKey('line_shop'))).top < saveTop, isTrue, reason: 'the shop line starts above Save');
            // the strip's controls below the strip, not on the paper
            final strip = _rect(t, find.byKey(const ValueKey('receipt_view')));
            expect(_rect(t, find.byKey(const ValueKey('strip_whole'))).top >= strip.bottom - 0.5, isTrue);
            // every amount on the first screen whole: inside the screen's width, no ellipsis or clipped line
            for (final e in find.descendant(of: find.byKey(const ValueKey('review_form')), matching: find.byType(RichText)).evaluate()) {
              final box = e.renderObject! as RenderParagraph;
              if (!box.text.toPlainText().startsWith('¥') || !box.attached) continue;
              final r = MatrixUtils.transformRect(box.getTransformTo(null), Offset.zero & box.size);
              if (r.top >= saveTop || r.bottom <= 0) continue;
              expect(box.didExceedMaxLines, isFalse, reason: '${box.text.toPlainText()} clipped');
              _inside(Rect.fromLTRB(r.left, 0, r.right, 0), Rect.fromLTRB(0, 0, size.width, 0), 'amount ${box.text.toPlainText()}');
            }
            // the questionable lines marked on the strip
            if (c.marked.isNotEmpty) {
              final p = t.widget<CustomPaint>(find.descendant(of: find.byKey(const ValueKey('receipt_view')), matching: find.byKey(const ValueKey('receipt_canvas')))).painter!
                  as ReceiptPainter;
              expect(p.markedLines, containsAll([4, 5, 6, 8, 9]));
            }

            // the banner's button opens the first flagged line's editor, its field on screen
            if (c.editor case final key?) {
              await t.tap(find.byKey(const ValueKey('banner_action')));
              await t.pumpAndSettle();
              expect(find.byKey(const ValueKey('line_editor')), findsOneWidget);
              final field = find.byKey(ValueKey(key));
              expect(field, findsOneWidget);
              _inside(_rect(t, field), _rect(t, find.byKey(const ValueKey('editor_list'))), 'editor field $key');
            }
          });
        }
      }
    }
  }
}
