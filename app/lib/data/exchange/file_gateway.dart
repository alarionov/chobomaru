// The system document pickers ("Save to Files" / open a file), behind an interface so tests use a fake.
// One plugin, file_picker (iOS: file_picker_darwin, UIDocumentPickerViewController: open with asCopy,
// save forExporting; also "Import model from Files"). No Info.plist usage keys, no permission prompt, no
// network code. The app never writes the export into its own folder.
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart' show FilePicker, FileType;

import 'exchange_limits.dart';

class PickedFile {
  PickedFile(this.name, this.bytes, {int? size}) : size = size ?? bytes.length;

  /// A file over the book-file limit: its name and size only (it was never read).
  PickedFile.tooLarge(this.name, this.size) : bytes = Uint8List(0);
  final String name;
  final Uint8List bytes;

  /// The file's size in bytes (the length of [bytes], unless it was too large to read).
  final int size;
}

abstract class FileGateway {
  /// The system save dialog with [bytes] under [fileName]. Returns the saved file's name, or null when
  /// the user cancelled.
  Future<String?> save(String fileName, Uint8List bytes, String mimeType);

  /// The system open dialog for one file. Returns its name and bytes, or null when cancelled. The copy
  /// the picker hands over in the app's temp folder is deleted before this returns.
  Future<PickedFile?> pick();
}

class SystemFileGateway implements FileGateway {
  const SystemFileGateway();

  @override
  Future<String?> save(String fileName, Uint8List bytes, String mimeType) async {
    // the plugin writes a temp copy for the exporter and deletes it after save, cancel or failure
    final uri = await FilePicker.saveFile(fileName: fileName, bytes: bytes, mimeType: mimeType);
    if (uri == null) return null;
    final seg = uri.pathSegments.where((s) => s.isNotEmpty);
    return seg.isEmpty ? fileName : Uri.decodeComponent(seg.last);
  }

  @override
  Future<PickedFile?> pick() async {
    final f = await FilePicker.pickFile(type: FileType.any);
    if (f == null) return null;
    final path = f.path;
    try {
      // a file over the limit is never read whole (BookExchange.decode refuses it by its size)
      final size = path == null ? await f.length() : await File(path).length();
      if (size != null && size > ExchangeLimits.fileBytes) return PickedFile.tooLarge(f.name, size);
      return PickedFile(f.name, path == null ? await f.readAsBytes() : await File(path).readAsBytes());
    } finally {
      // iOS hands over a copy (asCopy) under tmp/; delete it. A file outside the temp folder (desktop
      // pickers return the original) is never touched.
      if (path != null) {
        try {
          final tmp = Directory.systemTemp.resolveSymbolicLinksSync();
          final p = File(path);
          if (p.resolveSymbolicLinksSync().startsWith(tmp)) await p.delete();
        } catch (_) {}
      }
      try {
        await FilePicker.clearTemporaryFiles();
      } catch (_) {}
    }
  }
}
