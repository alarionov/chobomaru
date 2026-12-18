// The recorded answers of the pass15 core (test/fixtures/core_pass15/*.json): the core's store ops run through its
// python binding on invented data (tool/core_pass15/record.sh + record.py; the snapshot path is one line in
// record.sh). Host tests cannot load the core (they run on the Windows Dart VM), so contract tests and fakes read
// the core's shapes from here instead of inventing them.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/core/chobo_ffi.dart' show ChoboError;

/// One recorded file (`duplicates`, `migration`, `items`, …) as JSON.
Map<String, Object?> recorded(String name) =>
    (jsonDecode(File('test/fixtures/core_pass15/$name.json').readAsStringSync()) as Map).cast<String, Object?>();

/// A recorded answer that is an object.
Map<String, Object?> answer(Object? v) => (v as Map).cast<String, Object?>();

/// A recorded `{rc, error}` (or `{rc, answer}`) call: the error as the engine throws it (ChoboError with the
/// core's last-error JSON), or the answer.
Object? replay(Object? call) {
  final c = (call as Map).cast<String, Object?>();
  if (c.containsKey('error')) throw ChoboError(c['rc'] as int, jsonEncode(c['error']));
  return c['answer'];
}

/// The recorded error of a `{rc, error}` call as the engine throws it.
ChoboError recordedError(Object? call) {
  final c = (call as Map).cast<String, Object?>();
  return ChoboError(c['rc'] as int, jsonEncode(c['error']));
}
