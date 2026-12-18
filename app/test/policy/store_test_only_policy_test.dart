// StoreKit testing never ships: the StoreKit journeys (integration_test/storekit_journeys_test.dart) drive an
// SKTestSession held by the XCTest StoreJourneysTests (ios/RunnerTests/RunnerTests.swift, RunnerTests target only)
// over the test-only channel chobo/storetest. The app's own code (lib/) never names that channel or the test
// session, and the Runner app's Swift sources never import StoreKitTest. The archived app is checked for the same
// strings by tools/ios/upload-testflight.sh (check_no_test_store) and tools/v9-release-checks.sh (NO STORE TEST).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  const banned = ['chobo/storetest', 'SKTestSession', 'StoreJourneysTests', 'StoreKitTest'];

  test('lib/ never names the StoreKit test channel or session', () {
    final hits = [
      for (final f in Directory('lib').listSync(recursive: true).whereType<File>())
        if (f.path.endsWith('.dart'))
          for (final b in banned)
            if (f.readAsStringSync().contains(b)) '${f.path}: $b'
    ];
    expect(hits, isEmpty);
  });

  test('the Runner app target sources never use StoreKit testing', () {
    final runner = Directory('ios-ocr-src/ios/Runner');
    if (!runner.existsSync()) return markTestSkipped('no ios-ocr-src/ios/Runner in this tree');
    final hits = [
      for (final f in runner.listSync(recursive: true).whereType<File>())
        if (RegExp(r'\.(swift|m|mm|h)$').hasMatch(f.path))
          for (final b in banned)
            if (f.readAsStringSync().contains(b)) '${f.path}: $b'
    ];
    expect(hits, isEmpty);
  });
}
