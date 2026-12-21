// The public repository holds the app and core sources, but not the private build, signing, upload and
// simulator-journey scripts, the ios-ocr-src overlay or the working notes. A test whose subject is such a file
// skips with [heldBack]'s reason when the file is absent (public checkout) and runs in full where it exists.
import 'dart:io';

/// The iOS sources the policy tests read: the ios-ocr-src overlay the Mac build assembles from (private tree),
/// else ios/ itself (the public repository, where ios/ is the build tree).
final String iosSource = Directory('ios-ocr-src/ios').existsSync() ? 'ios-ocr-src/ios' : 'ios';

/// null when every path exists (run the test), else a skip reason naming the missing paths.
String? heldBack(List<String> paths) {
  final missing = [for (final p in paths) if (!File(p).existsSync() && !Directory(p).existsSync()) p];
  if (missing.isEmpty) return null;
  return 'not in the public repository (held back): ${missing.join(', ')}';
}

/// The file's text, or '' when it is held back (read at declaration time by groups that then skip).
String readIfPresent(String path) => File(path).existsSync() ? File(path).readAsStringSync() : '';
