// The book entry detail opens the saved receipt through its artifact (schema v6): the drawn receipt from the
// artifact's lines and boxes, with the photo toggle when photos/<file_sha256> holds its photo; no data set.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/receipt_photos.dart';
import 'package:chobomaru/screens/book/book_screen.dart';
import 'package:chobomaru/ui/receipt_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'book_fakes.dart';

const _png1x1 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

Map<String, Object?> artifact(String rowId, String sha) => {
      'id': rowId,
      'kind': 'receipt_photo',
      'file_sha256': sha,
      'image': 'present',
      'image_w': 400,
      'image_h': 300,
      'lines': [
        {'text': 'BURGER', 'box': [20, 40, 200, 80]},
        {'text': '¥810', 'box': [260, 40, 380, 80]},
        {'text': 'TOTAL ¥810', 'box': [20, 200, 380, 240]},
      ],
      'sources': {'total': [2], 'shop': [], 'date': []},
      'items': [
        {'idx': 0, 'name': 'BURGER', 'amount': 810, 'price_lines': [1], 'name_lines': [0], 'removed': null}
      ],
      'adjustments': [],
      'rows': [rowId],
    };

/// The detail page reads files (photos/, dataset/) with real IO: let it finish between frames.
Future<void> settleIo(WidgetTester t) async {
  for (var i = 0; i < 10; i++) {
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    await t.pump();
  }
  await t.pumpAndSettle();
}

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('chobo_row_receipt'));
  tearDown(() => root.deleteSync(recursive: true));

  Future<Map<String, Object?>> openDetail(WidgetTester t, FakeLedger l, FakeServices s) async {
    t.view.physicalSize = const Size(393 * 3, 852 * 3);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    final row = l.firstOf('2027-03')..['source'] = 'receipt';
    await t.pumpWidget(bookApp(BookScreen(source: l, initialMonth: DateTime(2027, 3), now: () => DateTime(2027, 3, 20, 12)), services: s));
    await t.pumpAndSettle();
    await t.tap(find.byKey(Key('book-row-${row['row_id']}')));
    await settleIo(t);
    return row;
  }

  test('layout and marks from an artifact', () {
    final a = artifact('r1', 'ab' * 32);
    final layout = ReceiptLayout.fromArtifact(a)!;
    expect(layout.imageSize, const Size(400, 300));
    expect([for (final l in layout.lines) (l.index, l.text)], [(0, 'BURGER'), (1, '¥810'), (2, 'TOTAL ¥810')]);
    final m = ReceiptMarks.fromArtifact(a);
    expect(m.items[0]!.amount, [1]);
    expect(m.items[0]!.name, [0]);
    expect(m.fields, {ReceiptField.total: [2]});
    final removed = ReceiptMarks.fromArtifact({
      ...a,
      'items': [
        {'idx': 0, 'price_lines': [1], 'name_lines': [0], 'removed': 'user'}
      ]
    });
    expect(removed.items, isEmpty);
    expect(removed.removedLines, {0, 1});
    expect(ReceiptLayout.fromArtifact({'lines': []}), isNull);
    expect(ReceiptLayout.fromArtifact(null), isNull);
  });

  testWidgets('a saved receipt with its book photo: drawn receipt and the photo toggle, no data set', (t) async {
    final l = FakeLedger.load();
    final sha = 'cd' * 32;
    await t.runAsync(() async {
      final src = File('${root.path}/IMG.png')..writeAsBytesSync(base64Decode(_png1x1));
      await keepBookPhoto(root, sha: sha, sourcePath: src.path);
    });
    final row = l.firstOf('2027-03');
    l.artifacts['${row['row_id']}'] = artifact('${row['row_id']}', sha);
    await openDetail(t, l, FakeServices(rootDir: root));
    expect(find.byKey(const Key('detail-receipt')), findsOneWidget);
    expect(find.byKey(const ValueKey('receipt_mode')), findsOneWidget);
    expect(find.byKey(const Key('detail-no-image')), findsNothing);
  });

  testWidgets('no photo kept: the drawn receipt alone; no artifact: the old "no photo" line', (t) async {
    final l = FakeLedger.load();
    final row = l.firstOf('2027-03');
    l.artifacts['${row['row_id']}'] = artifact('${row['row_id']}', 'ef' * 32);
    await openDetail(t, l, FakeServices(rootDir: root));
    expect(find.byKey(const Key('detail-receipt')), findsOneWidget);
    expect(find.byKey(const ValueKey('receipt_mode')), findsNothing);
    expect(find.text('Drawn from the read text, not the photo'), findsOneWidget);
    await t.pageBack();
    await t.pumpAndSettle();
    l.artifacts.clear();
    await t.tap(find.byKey(Key('book-row-${row['row_id']}')));
    await settleIo(t);
    expect(find.byKey(const Key('detail-receipt')), findsNothing);
    expect(find.byKey(const Key('detail-no-image')), findsOneWidget);
  });
}
