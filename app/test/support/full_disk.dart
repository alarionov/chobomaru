// A full disk for host tests: inside [withFullDisk], every write to a matching file (default: the
// `*.tmp` files every atomic write goes through) writes part of its bytes and then throws
// FileSystemException ENOSPC, as iOS / Android do when the storage runs out mid-write.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

const kNoSpace = OSError('No space left on device', 28);

Future<T> withFullDisk<T>(Future<T> Function() body, {bool Function(String path)? match}) =>
    IOOverrides.runWithIOOverrides(body, _FullDisk(match ?? (String p) => p.endsWith('.tmp')));

final class _FullDisk extends IOOverrides {
  _FullDisk(this.match);
  final bool Function(String path) match;
  @override
  File createFile(String path) {
    final real = super.createFile(path);
    return match(path) ? _FullFile(real) : real;
  }
}

class _FullFile implements File {
  _FullFile(this._f);
  final File _f;

  Never _full() => throw FileSystemException('Cannot write file', _f.path, kNoSpace);

  void _partial(List<int> bytes) {
    // part of the data reached the disk before it ran out
    _f.writeAsBytesSync(bytes.sublist(0, bytes.length ~/ 2));
  }

  @override
  Future<File> writeAsBytes(List<int> bytes, {FileMode mode = FileMode.write, bool flush = false}) async {
    _partial(bytes);
    _full();
  }

  @override
  void writeAsBytesSync(List<int> bytes, {FileMode mode = FileMode.write, bool flush = false}) {
    _partial(bytes);
    _full();
  }

  @override
  Future<File> writeAsString(String contents, {FileMode mode = FileMode.write, Encoding encoding = utf8, bool flush = false}) async {
    _partial(encoding.encode(contents));
    _full();
  }

  @override
  void writeAsStringSync(String contents, {FileMode mode = FileMode.write, Encoding encoding = utf8, bool flush = false}) {
    _partial(encoding.encode(contents));
    _full();
  }

  @override
  String get path => _f.path;
  @override
  Uri get uri => _f.uri;
  @override
  Directory get parent => _f.parent;
  @override
  File get absolute => _f.absolute;
  @override
  bool existsSync() => _f.existsSync();
  @override
  Future<bool> exists() => _f.exists();
  @override
  void deleteSync({bool recursive = false}) => _f.deleteSync(recursive: recursive);
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) => _f.delete(recursive: recursive);
  @override
  Future<File> rename(String newPath) => _f.rename(newPath);
  @override
  File renameSync(String newPath) => _f.renameSync(newPath);
  @override
  int lengthSync() => _f.lengthSync();

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError('full-disk fake: ${invocation.memberName}');
}
