// The store build has no developer data-set capture: kSaveDataset is compiled to false there, so no scan
// folder (request/result/model answer) is written; photos are kept only through "Keep receipt photos".
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('kSaveDataset is gated by the store build flag', () {
    final src = File('lib/dataset/dataset.dart').readAsStringSync();
    expect(src, contains("bool.fromEnvironment('CHOBO_DATASET', defaultValue: true) && !kStoreBuild"));
  });

  test('every data-set write path is gated by kSaveDataset / datasetOn', () {
    // the writers take their default from kSaveDataset (AppEnv.datasetOn, writeFinalToDataset.enabled)
    final model = File('lib/app/app_model.dart').readAsStringSync();
    expect(model, contains('this.datasetOn = kSaveDataset'));
    final page = File('lib/ui/correction_page.dart').readAsStringSync();
    expect(page, contains('bool enabled = kSaveDataset'));
  });

  test('developer mode cannot be on in the store build', () {
    final model = File('lib/app/app_model.dart').readAsStringSync();
    expect(model, contains('developer.value = settings.developer && developerUi()'));
  });
}
