// No test hook is reachable in a build that goes to review: every bool.fromEnvironment test hook in lib/ is forced off
// in the store build. Today the one such hook is CHOBO_FAKE_CONTAINER (protected_container.dart, fakeContainerHook).
import 'dart:io';

import 'package:chobomaru/data/exchange/protected_container.dart' show fakeContainerHook;
import 'package:chobomaru/app/model_files.dart' show testPhysicalMemory;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('CHOBO_FAKE_CONTAINER is forced off in a store build', () {
    expect(fakeContainerHook(store: true, define: true), isFalse);
    expect(fakeContainerHook(store: true, define: false), isFalse);
    expect(fakeContainerHook(store: false, define: true), isTrue);
    expect(fakeContainerHook(store: false, define: false), isFalse);
  });

  test('CHOBO_TEST_PHYS_MEM is ignored in release builds', () {
    expect(testPhysicalMemory(release: true, value: 5900000000), isNull);
    expect(testPhysicalMemory(release: false, value: 5900000000), 5900000000);
  });

  test('CHOBO_DATASET is off in a store build', () {
    final src = File('lib/dataset/dataset.dart').readAsStringSync();
    expect(src, contains("bool.fromEnvironment('CHOBO_DATASET', defaultValue: true) && !kStoreBuild"));
  });

  test('the hook is read only through fakeContainerHook', () {
    final src = File('lib/data/exchange/protected_container.dart').readAsStringSync();
    expect(RegExp(r'\b_fakeDefine\b').allMatches(src).length, 2, reason: 'declared once, used once (the default of fakeContainerHook)');
    final users = Directory('lib').listSync(recursive: true).whereType<File>()
        .where((f) => f.path.endsWith('.dart') && f.readAsStringSync().contains("'CHOBO_FAKE_CONTAINER'"))
        .map((f) => f.path.replaceAll(r'\', '/')).toList();
    expect(users, ['lib/data/exchange/protected_container.dart']);
  });

  test('every test-hook define in lib/ is known and handled', () {
    // the defines lib/ reads; a new CHOBO_* define must be added here with how it is kept out of review builds
    const known = {
      'CHOBO_STORE', 'CHOBO_BUNDLED_MODEL', 'CHOBO_STRAIGHTEN', 'CHOBO_MODEL_DELIVERY', 'CHOBO_PACK_PROBE',
      'CHOBO_FAKE_CONTAINER', 'CHOBO_PAYWALL', 'CHOBO_CTX_8192',
      'CHOBO_DATASET', // && !kStoreBuild (dataset.dart)
      'CHOBO_TEST_PHYS_MEM', // ignored in release builds (model_files.dart testPhysicalMemory)
      'CHOBO_OCR_ENGINE', // a default (ppocr), not a hook; the store build passes none
    };
    final found = <String>{};
    for (final f in Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      for (final m in RegExp(r"fromEnvironment\('(CHOBO_[A-Z0-9_]+)'").allMatches(f.readAsStringSync())) {
        found.add(m.group(1)!);
      }
    }
    expect(found.difference(known), isEmpty, reason: 'new define: decide how a store build keeps it off, then list it');
  });
}
