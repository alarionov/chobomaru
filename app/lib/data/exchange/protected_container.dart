// Password-protected export files (`.chobo.enc`). The cryptography lives in the CORE (chobo_container:
// Argon2id + XChaCha20-Poly1305, core docs/export-container.md); the app never implements crypto in Dart
// and adds no crypto plugin. Implementations of [ProtectedContainer]:
//   - [CoreProtectedContainer] (default when the linked core has chobo_container): the real container,
//     run on the core isolate through a private temp directory;
//   - [PendingCoreContainer]: a core without chobo_container (the checkbox is shown disabled; a protected
//     file is refused with a plain message);
//   - [FakeProtectedContainer]: host tests (no native library), and --dart-define=CHOBO_FAKE_CONTAINER=true.
//     It is NOT encryption (the bytes are stored as they are); it only exercises the flow.
// Passwords are never stored, logged or kept after the call returns.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../../core/json_read.dart' show object;

import 'package:crypto/crypto.dart' show sha256;

import '../../core/chobo_ffi.dart' show ChoboError, ChoboStatus;
import '../../app/build_flags.dart' show kStoreBuild;
import 'book_format.dart';
import 'exchange_limits.dart';

const protectedExtension = '.chobo.enc';

/// Minimum password length (no composition rules).
const minPasswordLength = 8;

abstract class ProtectedContainer {
  /// This build can make and open protected files.
  bool get available;

  /// True when [bytes] are a protected container (magic bytes only; no password needed).
  bool probe(Uint8List bytes);

  /// Wraps [plain] (a book file) for [password].
  Future<Uint8List> seal(Uint8List plain, String password);

  /// The book file inside; throws [ExchangeException] wrongPassword (retry) or damaged.
  Future<Uint8List> open(Uint8List sealed, String password);
}

/// A file named `*.chobo.enc` is treated as protected even when this build cannot read its header.
bool looksProtected(ProtectedContainer c, String fileName, Uint8List bytes) =>
    c.probe(bytes) || fileName.toLowerCase().endsWith(protectedExtension);

/// Until the core container lands: nothing can be sealed or opened.
class PendingCoreContainer implements ProtectedContainer {
  const PendingCoreContainer();
  @override
  bool get available => false;
  @override
  bool probe(Uint8List bytes) => false;
  @override
  Future<Uint8List> seal(Uint8List plain, String password) =>
      throw ExchangeException(ExchangeProblem.protectedUnsupported);
  @override
  Future<Uint8List> open(Uint8List sealed, String password) =>
      throw ExchangeException(ExchangeProblem.protectedUnsupported);
}

/// Flow-only stand-in (NOT encryption): `CHOBO-FAKE-CONTAINER\n` + sha256(password) + the plain bytes.
class FakeProtectedContainer implements ProtectedContainer {
  const FakeProtectedContainer();
  static final _magic = utf8.encode('CHOBO-FAKE-CONTAINER\n');

  @override
  bool get available => true;

  @override
  bool probe(Uint8List bytes) {
    if (bytes.length < _magic.length + 32) return false;
    for (var i = 0; i < _magic.length; i++) {
      if (bytes[i] != _magic[i]) return false;
    }
    return true;
  }

  @override
  Future<Uint8List> seal(Uint8List plain, String password) async =>
      Uint8List.fromList([..._magic, ...sha256.convert(utf8.encode(password)).bytes, ...plain]);

  @override
  Future<Uint8List> open(Uint8List sealed, String password) async {
    if (!probe(sealed)) throw ExchangeException(ExchangeProblem.damaged, 'not a container');
    final want = sealed.sublist(_magic.length, _magic.length + 32);
    final got = sha256.convert(utf8.encode(password)).bytes;
    for (var i = 0; i < 32; i++) {
      if (want[i] != got[i]) throw ExchangeException(ExchangeProblem.wrongPassword);
    }
    return Uint8List.sublistView(sealed, _magic.length + 32);
  }
}

/// One chobo_container call: the op JSON and the password as UTF-8 bytes (the runner zeroes them).
/// Returns the result JSON text; throws [ChoboError] with the core's last-error JSON.
typedef ContainerCall = Future<String> Function(Map<String, Object?> op, Uint8List? password);

/// The core's error code (chobo_last_error `code`) -> the problem the UI shows; null: a generic failure.
ExchangeProblem? containerProblem(String code) => switch (code) {
      // the core gives one answer for a wrong password and any damage, on purpose: the user retries
      'wrong_password_or_damaged' => ExchangeProblem.wrongPassword,
      'not_protected' => ExchangeProblem.damaged,
      'empty_password' => ExchangeProblem.emptyPassword,
      'invalid_password' => ExchangeProblem.invalidPassword,
      'no_memory' => ExchangeProblem.noMemory,
      'cannot_open' || 'io_error' => ExchangeProblem.fileAccess,
      'too_deep' || 'limit' => ExchangeProblem.tooLarge,
      _ => null,
    };

/// `code` of a chobo_last_error JSON text, or ''.
String _errorCode(String detail) {
  try {
    final j = jsonDecode(detail);
    return j is Map ? '${j['code'] ?? ''}' : '';
  } catch (_) {
    return '';
  }
}

/// The core's container (chobo_container). The file goes through the app's private temp directory
/// (input and output files are deleted when the call returns, also on failure; the core writes
/// `<out>.tmp` and renames it only on success). The password is passed as UTF-8 bytes that are zeroed
/// after the call; the core normalises it to NFC.
class CoreProtectedContainer implements ProtectedContainer {
  CoreProtectedContainer({required this.call, required this.tempDir});
  final ContainerCall call;

  /// The app's private temp directory (getTemporaryDirectory).
  final Future<Directory> Function() tempDir;

  static final _magic = ascii.encode('CHOBOENC');

  /// The container version this app reads (the core's probe says `supported` for the rest).
  static const version = 1;

  @override
  bool get available => true;

  /// The magic bytes only (no password needed); a newer version is still "protected" (open() says newer).
  @override
  bool probe(Uint8List bytes) {
    if (bytes.length < _magic.length) return false;
    for (var i = 0; i < _magic.length; i++) {
      if (bytes[i] != _magic[i]) return false;
    }
    return true;
  }

  static final _rnd = Random.secure();

  Future<T> _withFiles<T>(Uint8List input, Future<T> Function(String inPath, String outPath) f) async {
    final dir = Directory('${(await tempDir()).path}/chobo-container');
    await dir.create(recursive: true);
    final id = '${DateTime.now().microsecondsSinceEpoch}-${_rnd.nextInt(1 << 32)}';
    final inF = File('${dir.path}/$id.in'), outF = File('${dir.path}/$id.out');
    try {
      await inF.writeAsBytes(input, flush: true);
      return await f(inF.path, outF.path);
    } finally {
      for (final x in [inF, outF, File('${outF.path}.tmp')]) {
        try {
          if (x.existsSync()) x.deleteSync();
        } catch (_) {}
      }
    }
  }

  Future<String> _run(Map<String, Object?> op, String? password) async {
    final pw = password == null ? null : Uint8List.fromList(utf8.encode(password));
    try {
      return await call(op, pw);
    } on ChoboError catch (e) {
      final code = _errorCode(e.detail);
      final p = e.status == ChoboStatus.limit ? ExchangeProblem.tooLarge : containerProblem(code);
      if (p == null) throw ExchangeException(ExchangeProblem.containerFailed, code.isEmpty ? 'status ${e.status}' : code);
      throw ExchangeException(p, code);
    } finally {
      pw?.fillRange(0, pw.length, 0);
    }
  }

  @override
  Future<Uint8List> seal(Uint8List plain, String password) => _withFiles(plain, (inPath, outPath) async {
        await _run({'op': 'encrypt', 'in': inPath, 'out': outPath}, password);
        return File(outPath).readAsBytes();
      });

  @override
  Future<Uint8List> open(Uint8List sealed, String password) {
    // the same file limit as a plain book file, before anything is written or read
    if (sealed.length > ExchangeLimits.fileBytes) throw tooLarge('sealed ${sealed.length} bytes');
    return _withFiles(sealed, (inPath, outPath) async {
      final p = object(jsonDecode(await _run({'op': 'probe', 'path': inPath}, null)));
      if (p['protected'] != true) throw ExchangeException(ExchangeProblem.damaged, 'not_protected');
      if (p['supported'] != true) throw ExchangeException(ExchangeProblem.newerFormat, 'container version');
      await _run({'op': 'decrypt', 'in': inPath, 'out': outPath}, password);
      final out = File(outPath);
      final n = await out.length();
      if (n > ExchangeLimits.fileBytes) throw tooLarge('opened $n bytes');
      return out.readAsBytes();
    });
  }
}

/// The test hook --dart-define=CHOBO_FAKE_CONTAINER=true: forced off in a store build (like the developer surface), so no
/// build that goes to review can use the fake container ([fakeContainerHook]; test/policy/store_test_hooks_policy_test.dart).
const _fakeDefine = bool.fromEnvironment('CHOBO_FAKE_CONTAINER');
bool fakeContainerHook({bool store = kStoreBuild, bool define = _fakeDefine}) => define && !store;

/// The container this build uses (see the file comment). [hasCore]: the linked core has chobo_container;
/// [call] runs it on the core isolate (CoreEngine.container).
ProtectedContainer defaultProtectedContainer({bool hasCore = false, ContainerCall? call, Future<Directory> Function()? tempDir}) {
  if (fakeContainerHook()) return const FakeProtectedContainer();
  if (hasCore && call != null && tempDir != null) return CoreProtectedContainer(call: call, tempDir: tempDir);
  return const PendingCoreContainer();
}

enum PasswordStrength { tooShort, fair, good, strong }

/// A simple length-based hint; no composition rules.
PasswordStrength passwordStrength(String p) {
  final n = p.runes.length;
  if (n < minPasswordLength) return PasswordStrength.tooShort;
  if (n < 12) return PasswordStrength.fair;
  if (n < 16) return PasswordStrength.good;
  return PasswordStrength.strong;
}
