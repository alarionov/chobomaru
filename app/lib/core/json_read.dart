// Reading the core's JSON answers without unchecked casts. A core answer of the wrong shape (a key missing,
// a wrong type, null, a list where an object belongs, text that is not JSON) must never crash the app
// with a cast error or leave it half way through an action:
//   - at the decode boundary ([coreObject], [coreList]) an answer that is not the expected document throws
//     [CoreAnswerError], which the UI turns into a plain message (lib/app/plain_error.dart);
//   - inside a document every field is read with the tolerant getters below ([JsonRead]): a missing or
//     wrongly typed field reads as null (or an empty list / object), never as a TypeError.
// Guarded by test/screens/book/core_json_tolerance_test.dart (malformed answers through a fake core).
import 'dart:convert';

/// The core answered something that is not the document the app expects. Its text is for the log only;
/// the user sees plain words (lib/app/plain_error.dart).
class CoreAnswerError implements Exception {
  CoreAnswerError(this.what);
  final String what;
  @override
  String toString() => 'unexpected core answer: $what';
}

Object? _decode(String s, String what) {
  try {
    return jsonDecode(s);
  } on FormatException {
    throw CoreAnswerError('$what: not JSON');
  }
}

/// A core answer that must be a JSON object; an empty answer is `{}`.
Map<String, Object?> coreObject(String s, {String what = 'answer'}) {
  if (s.isEmpty) return <String, Object?>{};
  final v = _decode(s, what);
  if (v is Map) return v.cast<String, Object?>();
  throw CoreAnswerError('$what: ${v == null ? 'null' : v.runtimeType} instead of an object');
}

/// A core answer that must be a JSON array of objects (non-object entries are dropped); an empty answer is `[]`.
List<Map<String, Object?>> coreList(String s, {String what = 'answer'}) {
  if (s.isEmpty) return const [];
  final v = _decode(s, what);
  if (v is List) return objects(v);
  throw CoreAnswerError('$what: ${v == null ? 'null' : v.runtimeType} instead of a list');
}

/// Any JSON answer (null when empty); text that is not JSON throws [CoreAnswerError].
Object? coreAny(String s, {String what = 'answer'}) => s.isEmpty ? null : _decode(s, what);

/// [v] as an object, else empty.
Map<String, Object?> object(Object? v) => v is Map ? v.cast<String, Object?>() : <String, Object?>{};

/// [v] as an object, else null.
Map<String, Object?>? objectOrNull(Object? v) => v is Map ? v.cast<String, Object?>() : null;

/// [v] as a list, else empty.
List<Object?> list(Object? v) => v is List ? v : const [];

/// The objects in [v] (a list); other entries are dropped.
List<Map<String, Object?>> objects(Object? v) => [for (final e in list(v)) if (e is Map) e.cast<String, Object?>()];

String? str(Object? v) => v is String ? v : null;
num? number(Object? v) => v is num ? v : null;
int? integer(Object? v) => v is num ? v.toInt() : null;

/// Tolerant field reads on a decoded JSON object.
extension JsonRead on Map {
  String? str(String k) => this[k] is String ? this[k] as String : null;
  num? num_(String k) => this[k] is num ? this[k] as num : null;
  int? int_(String k) => this[k] is num ? (this[k] as num).toInt() : null;
  bool? bool_(String k) => this[k] is bool ? this[k] as bool : null;
  Map<String, Object?> obj(String k) => object(this[k]);
  Map<String, Object?>? objOrNull(String k) => objectOrNull(this[k]);
  List<Object?> list_(String k) => list(this[k]);
  List<Map<String, Object?>> objs(String k) => objects(this[k]);
}
