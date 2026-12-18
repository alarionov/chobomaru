// The review screen's date-guard sentences (in the banner, which names the date and opens its editor), the
// date line flagged, and the other reading's date as a choice card in the date editor (en and ja).
import 'package:chobomaru/app/shell.dart' show ChoboMaterialApp;
import 'package:chobomaru/main.dart';
import 'package:chobomaru/ui/correction_page.dart';
import 'package:chobomaru/ui/record/record_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

Processed _item(Map<String, Object?> extra, {String decision = 'ask'}) => Processed('/nonexistent/r.jpg')
  ..ocr = {
    'lines': [
      {'text': 'テスト商店'},
      {'text': '合計 ¥1,280'},
    ]
  }
  ..result = {
    'decision': decision,
    'reasons': decision == 'ask' ? ['date_flagged'] : [],
    'date_iso': '2026-05-11',
    'date_flagged': decision == 'ask',
    'receipt': {'merchant': 'テスト商店', 'total': 1280, 'items': []},
    ...extra,
  };

Future<List<Map<String, Object?>>> _open(WidgetTester t, Processed item, {String locale = 'en'}) async {
  final written = <Map<String, Object?>>[];
  await t.pumpWidget(ChoboMaterialApp(
      locale: Locale(locale), home: CorrectionPage(key: UniqueKey(), item: item, useBookStore: false, writeFinal: (_, d) async => written.add(d))));
  await t.pumpAndSettle();
  return written;
}

TextEditingController _ctl(WidgetTester t, String key) => t.widget<TextField>(find.byKey(ValueKey(key))).controller!;

String _title(WidgetTester t) => t.widget<Text>(find.byKey(const ValueKey('decision_text'))).data!;
String _body(WidgetTester t) => t.widget<Text>(find.byKey(const ValueKey('decision_body'))).data!;
bool _dateFlagged(WidgetTester t) => t.widget<RecordRow>(find.byKey(const ValueKey('line_date'))).flagged;

Future<void> _openDate(WidgetTester t) async {
  await t.tap(find.byKey(const ValueKey('banner_action')));
  await t.pumpAndSettle();
  expect(find.byKey(const ValueKey('line_editor')), findsOneWidget);
}

void main() {
  const en = {
    'weekday_mismatch': 'The printed weekday does not match this date.',
    'after_scan_date': 'This date is after the day the photo was taken.',
    'older_than_max_age': 'This date is more than 400 days before the photo.',
    'engines_disagree': 'Read two ways: the dates differ.',
    'ambiguous': 'The date can be read in more than one way.',
    'conflict': 'The receipt shows different dates.',
    'none': 'No date was found on the receipt.',
    'no_year': 'The year is not printed on the receipt.',
  };
  for (final MapEntry(key: code, value: sentence) in en.entries) {
    testWidgets('$code: its sentence in the banner, the date flagged, the banner opens the date', (t) async {
      final parserStatus = const ['ambiguous', 'conflict', 'none', 'no_year'].contains(code);
      await _open(
          t,
          _item({
            'date_reasons': [code],
            'date_max_age_days': 400,
            if (parserStatus) 'date_iso': null,
          }));
      expect(_title(t), 'Please check the date');
      expect(_body(t), sentence);
      expect(find.textContaining('could not be read'), findsNothing); // replaced, not added to
      expect(_dateFlagged(t), isTrue);
      expect(t.widget<RecordRow>(find.byKey(const ValueKey('line_total'))).flagged, isFalse);
      await _openDate(t);
      expect(find.byKey(const ValueKey('date')), findsOneWidget);
      expect(find.text(sentence), findsOneWidget); // the reason on the editor
    });
  }

  testWidgets('several reasons: one sentence each, in the core order; the max age from the result', (t) async {
    await _open(
        t,
        _item({
          'date_reasons': ['weekday_mismatch', 'older_than_max_age'],
          'date_max_age_days': 30,
        }));
    expect(_body(t), '${en['weekday_mismatch']}\nThis date is more than 30 days before the photo.');
  });

  testWidgets('ja: the sentences are Japanese', (t) async {
    await _open(
        t,
        _item({
          'date_reasons': ['weekday_mismatch', 'engines_disagree'],
          'alt_date': '2026-05-12',
        }),
        locale: 'ja');
    expect(_body(t), '印字された曜日がこの日付と合いません。\n読み取りが2通りあります：日付が違います。');
    await _openDate(t);
    expect(find.byKey(const ValueKey('use_alt_date')), findsOneWidget);
  });

  testWidgets('engines_disagree: the other reading is a choice card that fills the date; nothing is saved', (t) async {
    final written = await _open(
        t,
        _item({
          'date_reasons': ['engines_disagree'],
          'alt_date': '2026-05-12',
        }));
    expect(_body(t), en['engines_disagree']);
    await _openDate(t);
    expect(_ctl(t, 'date').text, '2026-05-11');
    expect(find.descendant(of: find.byKey(const ValueKey('use_alt_date')), matching: find.text('May 12, 2026')), findsOneWidget);
    await t.tap(find.byKey(const ValueKey('use_alt_date')));
    await t.pumpAndSettle();
    expect(_ctl(t, 'date').text, '2026-05-12');
    await t.tap(find.byKey(const ValueKey('editor_done')));
    await t.pumpAndSettle();
    expect(_dateFlagged(t), isFalse); // answered
    expect(written, isEmpty); // only Save writes
  });

  testWidgets('no alt_date, or alt_date without engines_disagree: no card', (t) async {
    await _open(t, _item({'date_reasons': ['engines_disagree'], 'alt_date': null}));
    await _openDate(t);
    expect(find.byKey(const ValueKey('use_alt_date')), findsNothing);
    await t.tap(find.byKey(const ValueKey('editor_done')));
    await t.pumpAndSettle();
    await _open(t, _item({'date_reasons': ['weekday_mismatch'], 'alt_date': '2026-05-12'}));
    await _openDate(t);
    expect(find.byKey(const ValueKey('use_alt_date')), findsNothing);
  });

  testWidgets('no reasons: the plain date sentence; accepted: Looks right, nothing flagged', (t) async {
    await _open(t, _item({}));
    expect(_title(t), 'Please check the date');
    expect(_body(t), 'The date could not be read with certainty.');
    expect(_dateFlagged(t), isTrue);
    await _open(t, _item({}, decision: 'accept'));
    expect(find.text('Looks right'), findsOneWidget);
    expect(_dateFlagged(t), isFalse);
  });

  testWidgets('no-AI mode: the date reasons are listed in its note, the date flagged', (t) async {
    await _open(
        t,
        _item({
          'no_ai': true,
          'reasons': ['no_ai'],
          'date_reasons': ['after_scan_date'],
        }));
    expect(find.byKey(const ValueKey('decision_no_ai')), findsOneWidget);
    expect(_body(t), en['after_scan_date']);
    expect(_dateFlagged(t), isTrue);
  });
}
