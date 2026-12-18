// Licences (Settings > About > Licences): Flutter's LicenseRegistry already holds the Dart packages; the
// native components and the model are added by hand from assets/licenses/*.txt. Sources: the core's
// THIRD_PARTY.md (llama.cpp + ggml, nlohmann/json, SQLite, Monocypher, Unicode data compiled into the core),
// the OCR runtime and models, and Gemma 4 (Apache-2.0, with the statement that the files are modified).
import 'package:flutter/foundation.dart' show LicenseEntryWithLineBreaks, LicenseRegistry;
import 'package:flutter/services.dart' show AssetBundle, rootBundle;
import 'package:material_ui/material_ui.dart';

import '../../ui/brand.dart';

/// (packages, asset files joined in order) for each hand-added entry.
const kNativeLicenses = <(List<String>, List<String>)>[
  (['Gemma 4'], ['gemma-notice.txt', 'apache-2.0.txt']),
  (['llama.cpp', 'ggml'], ['llama-cpp-mit.txt']),
  (['PP-OCR models'], ['ppocr-notice.txt', 'apache-2.0.txt']),
  (['ONNX Runtime'], ['onnxruntime-mit.txt']),
  (['Monocypher'], ['monocypher.txt']),
  (['nlohmann/json'], ['nlohmann-json-mit.txt']),
  (['SQLite'], ['sqlite.txt']),
  (['Unicode data'], ['unicode-3.0.txt']),
];

bool _registered = false;

/// Adds [kNativeLicenses] to the LicenseRegistry once per process.
void registerNativeLicenses({AssetBundle? bundle}) {
  if (_registered) return;
  _registered = true;
  final b = bundle ?? rootBundle;
  LicenseRegistry.addLicense(() async* {
    for (final (packages, files) in kNativeLicenses) {
      final parts = [for (final f in files) await b.loadString('assets/licenses/$f')];
      yield LicenseEntryWithLineBreaks(packages, parts.join('\n\n'));
    }
  });
}

/// Opens Flutter's licence page with the hand-added entries.
void openLicenses(BuildContext context, {String? version}) {
  registerNativeLicenses();
  showLicensePage(context: context, applicationName: Brand.nameOf(context), applicationVersion: version);
}
