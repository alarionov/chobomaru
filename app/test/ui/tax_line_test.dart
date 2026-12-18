import 'package:chobomaru/l10n/app_localizations.dart';
import 'package:chobomaru/ui/correction_page.dart' show taxLine;
import 'package:chobomaru/ui/tax_line.dart';
import 'package:flutter/widgets.dart' show Locale;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a base equal to the tax is never a taxable amount (the 8%: ¥70 (tax ¥70) miss)', () {
    expect(plausibleTaxBase(8, 70, 70), isNull);
    expect(plausibleTaxBase(10, 100, 100), isNull);
  });

  test('plausible bases are kept: tax included and tax added, within rounding', () {
    expect(plausibleTaxBase(8, 950, 70), 950); // 950 × 8/108 = 70.4 (included)
    expect(plausibleTaxBase(8, 880, 70), 880); // 880 × 8/100 = 70.4 (added)
    expect(plausibleTaxBase(10, 1100, 100), 1100); // included
    expect(plausibleTaxBase(10, 1000, 100), 1000); // added
    expect(plausibleTaxBase(8, 951, 72), 951); // 951 × 8/108 = 70.4, within 3 yen
  });

  test('impossible bases are dropped: smaller than the tax, far off the rate, zero or missing', () {
    expect(plausibleTaxBase(8, 50, 70), isNull);
    expect(plausibleTaxBase(8, 5000, 70), isNull);
    expect(plausibleTaxBase(10, 950, 70), isNull);
    expect(plausibleTaxBase(8, 0, 70), isNull);
    expect(plausibleTaxBase(8, null, 70), isNull);
  });

  test('no tax to check against: a positive base is kept', () {
    expect(plausibleTaxBase(8, 950, null), 950);
  });

  test('the review line: base and tax when plausible, the tax alone when not, nothing when neither (en, ja)', () {
    for (final lang in ['en', 'ja']) {
      final l = lookupAppLocalizations(Locale(lang));
      final bad = taxLine(l, 8, 70, 70)!;
      expect(bad, contains('70'));
      expect(bad.split('70').length - 1, 1, reason: '$lang: the impossible base is not shown: $bad');
      expect(taxLine(l, 8, 950, 70), allOf(contains('950'), contains('70')));
      expect(taxLine(l, 8, null, null), isNull);
    }
  });
}
