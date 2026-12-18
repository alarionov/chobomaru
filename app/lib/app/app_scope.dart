// Shared app services for all tabs (pass 3). The shell owns the implementation (AppModel in
// app_model.dart); feature screens (Scan, Book, Summary, Chat, Settings) depend only on this file and
// on lib/ui/format.dart, so they can be built and tested in isolation with a fake.
import 'dart:io';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../core/engine.dart';
import '../store/book_migrator.dart';
import '../store/book_store.dart';

/// What every screen may use. Tests provide a fake (engine/book may be null: screens must then show
/// a plain "not available" state instead of failing).
abstract class AppServices extends ChangeNotifier {
  /// `<root>` of docs/platform-contract.md (Android external files dir, iOS Documents).
  Directory? get root;
  CoreEngine? get engine;

  /// The open household book, or null (not open / failed: see [bookStatus]).
  BookStore? get book;
  String get bookStatus;

  bool get modelLoaded;
  bool get modelLoading;

  /// Loads the model if it is present and not loaded yet; throws with a user-readable message otherwise.
  Future<void> ensureModelLoaded();

  /// Before a chat turn: [ensureModelLoaded], then the chat prompt prefix for the book's categories
  /// (built after the model is ready for scanning; nothing but Chat waits for it).
  Future<void> ensureChatReady() => ensureModelLoaded();

  /// The chat prompt prefix is being built (Chat shows "Getting chat ready…").
  bool get chatPreparing => false;

  /// The loaded model's n_ctx, which each chat turn must fit (chat_fit.dart); null: not loaded or unknown.
  int? get chatContextSize => null;

  /// Settings > Developer: shows timings, tokens, memory, adapter, raw JSON, load settings, sha.
  /// Off by default. The data set records everything regardless.
  ValueNotifier<bool> get developer;

  /// Bumped whenever book rows change (save, manual entry, delete, undo, chat tool): Book and
  /// Summary listen and reload.
  ValueNotifier<int> get bookRevision;
  void bookChanged() => bookRevision.value++;

  // ---- additive (pass 3, restart fixes); defaults so existing fakes keep compiling

  /// Settings "Suggest a rule when I change an item's category": off by default; off, an item moved on the
  /// review screen or in a Book entry changes that receipt only and no rule is offered.
  bool get offerItemRules => false;
  Future<void> setOfferItemRules(bool v) async {}

  /// The model file is on the device (false: point to Settings, which explains where it goes; not an
  /// error).
  bool get modelPresent => true;

  /// When the current model load started (auto-load at launch or a later load); null when not loading.
  /// Screens show "Loading model…" with the elapsed time from this.
  DateTime? get modelLoadStarted => null;

  /// The open book's `book_start` (YYYY-MM-DD, store op info); rows dated before it are not in the
  /// summaries. Null when unknown.
  String? get bookStart => null;

  /// Persisted preferences (`<application support>/settings.json`, docs/platform-contract.md):
  /// e.g. `book_month` ("YYYY-MM"), `summary_period` (a screen-defined string or map), `last_tab`.
  /// Read-only view; write with [setPref].
  Map<String, Object?> get prefs => const {};

  /// Stores one preference (JSON value; null removes it) and writes settings.json atomically.
  Future<void> setPref(String key, Object? value) async {}

  // ---- model on this phone (2026-12-12); defaults so existing fakes keep compiling

  /// Settings "AI model on this phone" (settings.json `model_enabled`, default on). Off = no-AI mode.
  bool get modelEnabled => true;

  /// The model can be used (now or after a load): the switch is on and the file is on the phone. False =
  /// no-AI mode: scans are read by OCR and code fills what it can; Chat says it needs the model.
  bool get aiAvailable => modelEnabled && modelPresent && modelBlock == null;

  /// Why the model is never loaded now: null | `device` (the phone has too little memory: lib/app/model_files.dart
  /// kMinPhysicalMemory) | `failed` (the last load failed or the app was killed during it; no automatic retry).
  String? get modelBlock => null;

  /// The memory reading is KNOWN and below the floor (lib/app/model_files.dart kMinPhysicalMemory): the only meaning
  /// of "this iPhone cannot do AI" in what the user sees. An unknown reading (not taken yet, or unreadable) is never
  /// shown as too small; it still never starts a download (PackDelivery.memoryOk stays strict).
  bool get belowMemoryFloor => false;

  /// Settings "Try again" after a failed load (`modelBlock == 'failed'`).
  Future<void> retryModelLoad() async {}

  /// The chat tool get_app_status: `{scanning: {processing, waiting_review, saved_today, recent: [{shop,
  /// date, total, decision, state: saved | waiting | discarded}]}, model: {state: loaded | loading | off |
  /// missing, addon: present | absent | applied}, tasks: [{kind: scan | model_load | import | export, state,
  /// progress?}]}` (recent: the last 10, newest first). Read only.
  Future<Map<String, Object?>> appStatus() async => {
        'scanning': const {'processing': 0, 'waiting_review': 0, 'saved_today': 0, 'recent': <Object?>[]},
        'model': {'state': modelLoaded ? 'loaded' : (modelLoading ? 'loading' : (!modelEnabled ? 'off' : (modelPresent ? 'off' : 'missing'))), 'addon': 'absent'},
        'tasks': const <Object?>[],
      };

  /// "Updating your book…" (lib/store/book_migrator.dart): while running (or after a failed migration) the
  /// shell shows the state on Book, Summary and Scan instead of the screens. Default: never migrating.
  ValueListenable<BookMigrationState> get bookMigration => _noMigration;
  static final _noMigration = ValueNotifier<BookMigrationState>(BookMigrationState.idle);

  /// The shell showed the one-time "book updated" notice for a finished migration.
  void bookMigrationNoticeShown() {}

  /// The book was made by a newer version of the app (core `schema_too_new`): the shell shows "update the app"
  /// instead of every tab (lib/app/shell.dart NewerBookPanel); the book file is left as it is. Default: never.
  ValueListenable<bool> get bookTooNew => _notNewer;
  static final _notNewer = ValueNotifier<bool>(false);

  /// A screen asks the shell to show a tab (e.g. Chat's "needs the AI model" opens Settings: 4).
  final tabRequest = ValueNotifier<int?>(null);
}

class AppScope extends InheritedNotifier<AppServices> {
  const AppScope({super.key, required AppServices services, required super.child}) : super(notifier: services);

  static AppServices of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
