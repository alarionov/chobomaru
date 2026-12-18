// "Updating your book…": the book's migration as an app state (idle -> running -> done | failed), off the launch
// path (core pass15, store-and-periods.md "Migration off the launch path"). BookStore.open opens the book with
// `defer_migration` and asks `migration_status`; only when the CORE says a migration is pending does it call
// [BookMigrationController.migrate], which shows the state around the core's `migrate` op. The target is the
// core's `schema_latest`, never a Dart constant. The core reports no progress inside `migrate`: the panel shows
// the version step (from -> to) with an indeterminate bar. Line sources are filled in the background afterwards
// (BookStore.fillSources); they never block the book.
import 'package:flutter/foundation.dart';

import 'book_store.dart';

export 'book_store.dart' show BookMigrationFailed, MigrationStatus;

enum BookMigrationPhase { idle, running, done, failed }

/// What the shell shows. running: [progress] 0..1, or null (indeterminate), and the version step [from] ->
/// [to] when known. done: the one-time notice ([backup] = the pre-migration copy). failed: the book was kept;
/// [backup] names the copy.
@immutable
class BookMigrationState {
  const BookMigrationState._(this.phase, {this.progress, this.backup, this.from, this.to});
  static const idle = BookMigrationState._(BookMigrationPhase.idle);
  const BookMigrationState.running([double? progress, int? from, int? to]) : this._(BookMigrationPhase.running, progress: progress, from: from, to: to);
  const BookMigrationState.done(String? backup) : this._(BookMigrationPhase.done, backup: backup);
  const BookMigrationState.failed(String? backup) : this._(BookMigrationPhase.failed, backup: backup);

  final BookMigrationPhase phase;
  final double? progress;
  final String? backup;

  /// The book's schema and the core's latest (running only).
  final int? from, to;

  /// Book / Summary / Scan wait (running) or cannot use the book (failed).
  bool get blocksBook => phase == BookMigrationPhase.running || phase == BookMigrationPhase.failed;

  @override
  bool operator ==(Object other) =>
      other is BookMigrationState && other.phase == phase && other.progress == progress && other.backup == backup && other.from == from && other.to == to;
  @override
  int get hashCode => Object.hash(phase, progress, backup, from, to);
  @override
  String toString() => 'BookMigrationState($phase, $progress, $backup, $from->$to)';
}

/// Publishes [state] around the core's migration. Nothing pending: [migrate] is never called and [state]
/// stays idle (no "Updating" flash).
class BookMigrationController {
  final state = ValueNotifier<BookMigrationState>(BookMigrationState.idle);

  /// The [MigrationHook] of BookStore.open: running (with the version step) while [run] (the core's `migrate`)
  /// works; done with the pre-migration copy, or failed (rethrown) when it fails. Nothing migrated after all:
  /// back to idle, no notice.
  Future<BookMigration?> migrate(MigrationStatus status, Future<BookMigration?> Function() run) async {
    state.value = BookMigrationState.running(null, status.version, status.latest);
    try {
      final m = await run();
      state.value = m == null ? BookMigrationState.idle : BookMigrationState.done(m.backup);
      return m;
    } on BookMigrationFailed catch (e) {
      debugPrint('POC book migration failed (book kept; copy ${e.backup}): ${e.detail}');
      state.value = BookMigrationState.failed(e.backup);
      rethrow;
    } catch (e) {
      // anything else (an answer that cannot be read, I/O): never left "running"; the book waits, said plainly
      debugPrint('POC book migration did not finish: $e');
      state.value = const BookMigrationState.failed(null);
      rethrow;
    }
  }

  /// The book was reset (Settings, "reset book"): nothing waits any more.
  void reset() => state.value = BookMigrationState.idle;

  /// The shell showed the success notice.
  void noticeShown() {
    if (state.value.phase == BookMigrationPhase.done) state.value = BookMigrationState.idle;
  }
}
