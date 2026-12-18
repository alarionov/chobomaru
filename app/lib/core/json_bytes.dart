// JSON kept as UTF-8 bytes, for the few documents that can be large (a book file's rows.json: about 7 KB per
// receipt with its read text, so hundreds of MB for a big book). The bytes go from the file to the core without
// a Dart string or a decoded tree in between ([RawJson], [encodeJsonBytes]); the checks here read the bytes
// once, iteratively (no recursion, so a deeply nested document cannot overflow the stack). None of this is a
// validator: the core parses the document and refuses what is not JSON.
import 'dart:convert';
import 'dart:math' show Random;
import 'dart:typed_data';

/// A JSON document as UTF-8 bytes, spliced verbatim into an encoded event by [encodeJsonBytes]. An encoder that
/// cannot splice (jsonEncode, a host fake) gets the document as JSON text through [toJson] (the core takes both).
class RawJson {
  RawJson(this.bytes);
  final Uint8List bytes;

  /// The document as JSON text.
  Object? toJson() => utf8.decode(bytes);
}

/// True when [v] (an event: maps, lists, leaves) holds a [RawJson] anywhere.
bool containsRawJson(Object? v) {
  final todo = <Object?>[v];
  while (todo.isNotEmpty) {
    final x = todo.removeLast();
    if (x is RawJson) return true;
    if (x is Map) todo.addAll(x.values);
    if (x is List) todo.addAll(x);
  }
  return false;
}

/// [v] as UTF-8 JSON with every [RawJson] spliced in as its bytes (no escaping, no copy through a string).
/// [alloc] gives the output buffer of the exact length (a native buffer for the core); default a Dart list.
/// Everything else is encoded by jsonEncode (small: the event without its large member).
Uint8List encodeJsonBytes(Object? v, {Uint8List Function(int length)? alloc}) {
  final raws = <RawJson>[];
  final nonce = Random().nextInt(1 << 30);
  final text = jsonEncode(v, toEncodable: (o) {
    if (o is RawJson) {
      raws.add(o);
      return '\u0000raw${raws.length - 1}-$nonce\u0000';
    }
    return (o as dynamic).toJson();
  });
  final parts = <Uint8List>[];
  final order = <RawJson>[];
  var rest = text;
  for (var i = 0; i < raws.length; i++) {
    final mark = jsonEncode('\u0000raw$i-$nonce\u0000');
    final at = rest.indexOf(mark);
    if (at < 0) throw StateError('raw json mark not found');
    parts.add(utf8.encode(rest.substring(0, at)));
    order.add(raws[i]);
    rest = rest.substring(at + mark.length);
  }
  parts.add(utf8.encode(rest));
  var n = 0;
  for (final p in parts) {
    n += p.length;
  }
  for (final r in order) {
    n += r.bytes.length;
  }
  final out = alloc == null ? Uint8List(n) : alloc(n);
  var at = 0;
  for (var i = 0; i < parts.length; i++) {
    out.setRange(at, at + parts[i].length, parts[i]);
    at += parts[i].length;
    if (i < order.length) {
      final b = order[i].bytes;
      out.setRange(at, at + b.length, b);
      at += b.length;
    }
  }
  return out;
}

const _quote = 0x22, _backslash = 0x5c, _comma = 0x2c, _colon = 0x3a;
const _openObj = 0x7b, _closeObj = 0x7d, _openArr = 0x5b, _closeArr = 0x5d;
bool _space(int c) => c == 0x20 || c == 0x0a || c == 0x0d || c == 0x09;

/// The nesting depth of the JSON text [b] (objects and arrays; a scalar document is 0), read byte by byte
/// without recursion. Stops as soon as the depth passes [limit] and returns `limit + 1`. Strings are skipped
/// (escapes honoured), so brackets inside them do not count.
int jsonDepth(Uint8List b, {required int limit}) {
  var depth = 0, max = 0;
  var inString = false;
  for (var i = 0; i < b.length; i++) {
    final c = b[i];
    if (inString) {
      if (c == _backslash) {
        i++;
      } else if (c == _quote) {
        inString = false;
      }
      continue;
    }
    if (c == _quote) {
      inString = true;
    } else if (c == _openObj || c == _openArr) {
      if (++depth > max) {
        max = depth;
        if (max > limit) return limit + 1;
      }
    } else if (c == _closeObj || c == _closeArr) {
      depth--;
    }
  }
  return max;
}

/// The values of the root object of the JSON text [b], by key: `(start, end)` byte offsets of each value
/// (whitespace trimmed). Empty when the root is not an object. A key that is not plain text is skipped. Reads
/// the bytes once, without recursion and without decoding the values.
Map<String, (int, int)> jsonTopLevelSpans(Uint8List b) {
  final out = <String, (int, int)>{};
  var i = 0;
  while (i < b.length && _space(b[i])) {
    i++;
  }
  if (i >= b.length || b[i] != _openObj) return out;
  var depth = 0, inString = false;
  int? strStart, valueStart;
  String? key;
  var expectKey = true;
  void close(int end) {
    if (key != null && valueStart != null) {
      var e = end;
      while (e > valueStart! && _space(b[e - 1])) {
        e--;
      }
      out[key!] = (valueStart!, e);
    }
    key = null;
    valueStart = null;
  }

  for (; i < b.length; i++) {
    final c = b[i];
    if (inString) {
      if (c == _backslash) {
        i++;
      } else if (c == _quote) {
        inString = false;
        if (depth == 1 && expectKey && strStart != null) {
          try {
            final k = jsonDecode(utf8.decode(Uint8List.sublistView(b, strStart, i + 1)));
            key = k is String ? k : null;
          } catch (_) {
            key = null;
          }
          strStart = null;
        }
      }
      continue;
    }
    if (depth == 1 && valueStart == null && !expectKey && !_space(c)) valueStart = i;
    if (c == _quote) {
      inString = true;
      if (depth == 1 && expectKey) strStart = i;
    } else if (c == _openObj || c == _openArr) {
      depth++;
    } else if (c == _closeObj || c == _closeArr) {
      depth--;
      if (depth == 0) {
        close(i);
        break;
      }
    } else if (depth == 1 && c == _colon) {
      expectKey = false;
    } else if (depth == 1 && c == _comma) {
      close(i);
      expectKey = true;
    }
  }
  return out;
}

/// The number of elements of the JSON array at `b[start, end)` (a span of [jsonTopLevelSpans]); 0 when it is
/// not an array. Counts the commas at the array's own level, without decoding anything.
int jsonArrayLength(Uint8List b, (int, int) span) {
  final (start, end) = span;
  if (start >= end || b[start] != _openArr) return 0;
  var depth = 0, n = 0, inString = false;
  var any = false;
  for (var i = start; i < end; i++) {
    final c = b[i];
    if (inString) {
      if (c == _backslash) {
        i++;
      } else if (c == _quote) {
        inString = false;
      }
      continue;
    }
    if (depth == 1 && !_space(c) && c != _closeArr) any = true;
    if (c == _quote) {
      inString = true;
    } else if (c == _openObj || c == _openArr) {
      depth++;
    } else if (c == _closeObj || c == _closeArr) {
      depth--;
      if (depth == 0) break;
    } else if (depth == 1 && c == _comma) {
      n++;
    }
  }
  return any ? n + 1 : 0;
}

/// True when [b] is one JSON object and nothing after it: the first byte (after whitespace) opens it, its
/// brackets balance and close at the last byte (whitespace aside), every string is closed, and there is no NUL
/// byte. Not a validator (the core parses it); it is what makes [b] safe to splice into an event as one value
/// ([encodeJsonBytes]): no byte of it can close the value early and add keys of its own.
bool jsonIsOneObject(Uint8List b) {
  var i = 0, end = b.length;
  while (i < end && _space(b[i])) {
    i++;
  }
  while (end > i && _space(b[end - 1])) {
    end--;
  }
  if (i >= end || b[i] != _openObj) return false;
  var depth = 0, inString = false;
  for (; i < end; i++) {
    final c = b[i];
    if (c == 0) return false;
    if (inString) {
      if (c == _backslash) {
        i++;
      } else if (c == _quote) {
        inString = false;
      }
      continue;
    }
    if (c == _quote) {
      inString = true;
    } else if (c == _openObj || c == _openArr) {
      depth++;
    } else if (c == _closeObj || c == _closeArr) {
      if (--depth == 0) return i == end - 1;
      if (depth < 0) return false;
    }
  }
  return false;
}
