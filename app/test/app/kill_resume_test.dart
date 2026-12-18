// Kill and resume: a multi-step write cut off by an app kill is finished at the next launch, or was atomic.
// The kill is simulated by the state it leaves on disk (the pending record plus a half-done set of files);
// a fresh AppModel is then launched on the same folders.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_model.dart';
import 'package:chobomaru/app/pending_op.dart';
import 'package:chobomaru/app/receipt_photos.dart';
import 'package:chobomaru/core/model_gate.dart';
import 'package:chobomaru/viewspec/default_spec.dart';
import 'package:chobomaru/viewspec/view_spec.dart';
import 'package:flutter_test/flutter_test.dart';

import 'app_model_test.dart' show Dirs, FakeRuntime;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Dirs d;
  var reopens = 0;
  setUp(() {
    d = Dirs();
    reopens = 0;
  });
  tearDown(() {
    try {
      d.base.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// A launch of the app on [d]'s folders (no core: the book is a file the fakes close and reopen).
  Future<AppModel> launch({void Function()? onReopen}) async {
    final m = AppModel(
      gate: ModelGate(),
      platform: const PlatformDefaults(isIOS: true, isSimulator: false),
      env: AppEnv(
        rootDir: () async => d.root,
        supportDir: () async => d.support,
        startRuntime: () async => FakeRuntime(),
        ocrInit: (_) async => {'engines': ['ppocr']},
        closeBook: () async {},
        reopenBook: () async {
          reopens++;
          onReopen?.call();
          File('${d.root.path}/book/book.sqlite').writeAsStringSync('new');
        },
        bookRows: () async => 3,
      ),
    );
    await m.readSettings();
    await m.init();
    return m;
  }

  File book(String sfx) => File('${d.root.path}/book/book.sqlite$sfx');
  final sha = 'ab' * 32;

  void bookFiles() {
    for (final f in [book(''), book('-wal'), File('${d.root.path}/book/backup-20261201T000000Z.sqlite')]) {
      f
        ..createSync(recursive: true)
        ..writeAsStringSync('old');
    }
    File('${d.root.path}/$kPhotosDir/$sha.jpg')
      ..createSync(recursive: true)
      ..writeAsBytesSync([1]);
  }

  test('Delete all: the record covers every step and is gone when it finished', () async {
    bookFiles();
    final m = await launch(onReopen: () => expect(PendingOp(d.root).file.existsSync(), isTrue));
    await m.wipe(dataset: true, book: true, exportedFirst: false);
    expect(reopens, 1);
    expect(PendingOp(d.root).file.existsSync(), isFalse);
  });

  test('Delete all cut off half way (old -wal, backups, photos left): finished at the next launch', () async {
    bookFiles();
    book('').deleteSync(); // the kill came after the book file, before its side files
    await PendingOp(d.root).begin({'op': 'wipe', 'dataset': true, 'book': true, 'exported_first': true});
    await launch();
    expect(book('-wal').existsSync(), isFalse, reason: 'an old -wal must never meet the new book');
    expect(File('${d.root.path}/book/backup-20261201T000000Z.sqlite').existsSync(), isFalse);
    expect(bookPhotoOf(d.root, sha), isNull);
    expect(PendingOp(d.root).file.existsSync(), isFalse);
    final log = jsonDecode(File('${d.root.path}/reset-log.jsonl').readAsLinesSync().last) as Map;
    expect(log['resumed_after_kill'], isTrue);
  });

  test('a launch without a record deletes nothing', () async {
    bookFiles();
    await launch();
    expect(book('-wal').existsSync(), isTrue);
    expect(bookPhotoOf(d.root, sha), isNotNull);
  });

  test('Delete all photos cut off half way: finished at the next launch; the book stays', () async {
    bookFiles();
    await PendingOp(d.root).begin({'op': 'delete_all_photos'});
    await launch();
    expect(bookPhotoOf(d.root, sha), isNull);
    expect(book('').readAsStringSync(), 'old');
    expect(PendingOp(d.root).file.existsSync(), isFalse);
  });

  test('a book-photo copy cut off by a kill is made at the next launch (source still there)', () async {
    final src = File('${d.base.path}/picked.jpg')..writeAsBytesSync([0xFF, 0xD8, ...List.filled(48, 3)]); // a JPEG (only image formats whose GPS can be removed are kept)
    File('${d.root.path}/photos-pending.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(jsonEncode([
        {'sha': sha, 'src': src.path},
        {'sha': 'cd' * 32, 'src': '${d.base.path}/gone.jpg'}, // the source went with tmp: drawn receipt
      ]));
    await launch();
    expect(bookPhotoOf(d.root, sha)!.lengthSync(), 50);
    expect(bookPhotoOf(d.root, 'cd' * 32), isNull);
    expect(File('${d.root.path}/photos-pending.json').existsSync(), isFalse);
  });

  test('a book-photo copy journals itself while it runs and clears the journal when done', () async {
    final m = await launch();
    final src = File('${d.base.path}/picked.jpg')..writeAsBytesSync([0xFF, 0xD8, ...List.filled(18, 3)]);
    final f = await m.keepSavedPhoto(imagePath: src.path, sha: sha);
    expect(f!.lengthSync(), 20);
    await m.photoWritesDone();
    expect(File('${d.root.path}/photos-pending.json').existsSync(), isFalse);
  });

  test('the Summary spec: two quick changes land in order, atomically (no temp file left)', () async {
    final s = SummarySpecStore();
    await s.attach(d.root);
    s.setFromJson({'version': 1, 'blocks': [{'type': 'bars', 'path': 'by_source', 'labels': 'source'}]});
    s.setFromJson(defaultSummarySpecJson);
    await s.saved;
    final s2 = SummarySpecStore();
    await s2.attach(d.root);
    expect(s2.current!.pages, isNotEmpty); // the second (v2 with pages) won
    expect(File('${d.root.path}/view-spec.json.tmp').existsSync(), isFalse);
  });
}
