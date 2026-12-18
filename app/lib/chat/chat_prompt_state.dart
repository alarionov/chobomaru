// Saved prompt prefix for the chat (mode "chat"), like the extract prefix in the model load
// (docs/platform-contract.md section 1): chobo_mode_prepare imports `<root>/models/states/chat.state`
// when it matches, else computes it; the file is exported when it was absent, stale or the model changed.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import '../app/private_dirs.dart';
import '../core/engine.dart';
import '../store/book_store.dart';
import 'chat_book.dart';
import 'chat_fit.dart';
import 'chat_tools.dart';

/// Called by AppModel once the model is ready for scanning AND the book is open, with the book's real
/// categories (never [defaultCategories] while the book is still opening: that built a prefix the next
/// launch had to rebuild), and again only when the categories change. Builds that leave out chat
/// ([chatEnabled] false) never call it. Returns a one-line status for the developer view.
/// [modelChanged]: the model hash cache changed (the saved file is then rebuilt, as for extract).
///
/// Keying (core llm-runtime.md "Prepared prefix", "Household chat request template"): the prefix is
/// {"mode": "chat", "template": "household", "categories"} — the same template and categories as the
/// turns; today's date sits in the last user message, outside the prefix. The core keys the saved state
/// by the rendered system message + tools and refuses (and rebuilds) a file built for another one, so a
/// stale file is never used. It does not say whether it refused (only its metrics show it), so the app keeps a `.key` sidecar to
/// know when to export again: the hash of the request the core builds for this template and tree
/// (a dry-run turn), which changes with the categories and with the core's template data.
Future<String> prepareChatPromptState(CoreEngine engine, Directory root,
    {BookStore? book, List<ChatCategory>? categories, bool modelChanged = false, PrefixStop? stop, int? nCtx}) async {
  categories ??= book == null ? defaultCategories : await BookStoreChatBook(book).categories();
  await PrivateDirs(root).ensure('models'); // models/ itself only through PrivateDirs (marked)
  return prepareChatPrefix(engine, File('${root.path}/models/states/chat.state'), categories,
      modelChanged: modelChanged, stop: stop, nCtx: nCtx);
}

/// [stop]: the build is background work and yields to user work (a scan, a chat turn): [PrefixStop.stop]
/// cancels its running core call (chobo_cancel through CoreEngine.cancelCall) and makes it end with
/// [PrefixStopped] before its next step. Nothing is exported and the `.key` is not written for a stopped
/// build, so it is built again later.
///
/// [nCtx] (the loaded model's n_ctx): the dry run's prompt tokens (the core's count, else [estimateChatTokens]) plus
/// the reply reserve must fit it, else nothing is prepared: decoding a prefix that cannot fit only fails at the
/// end (a core before 2026-12-13 decoded until the KV cache was full: ERR_INTERNAL "llama_process failed: 1").
/// Chat turns then show the plain "too many categories" state (chat_fit.dart).
Future<String> prepareChatPrefix(CoreEngine engine, File stateFile, List<ChatCategory> categories,
    {bool modelChanged = false, PrefixStop? stop, int? nCtx}) async {
  final keyFile = File('${stateFile.path}.key');
  final spec = chatPrefixSpec(categories);
  void track(int id) => stop?._onStop(() => engine.cancelCall(id));
  void check() {
    if (stop?.stopped ?? false) throw PrefixStopped();
  }

  try {
    check();
    final probe = householdTurn(const [
      {'role': 'user', 'content': 'A'}
    ], categories, '2000-01-01');
    final dry = jsonDecode(await engine.chatTurn({...probe, 'dry_run': true}, onId: track)) as Map;
    check(); // a result that came back after user work arrived is not used
    if (nCtx != null) {
      final tokens = dryRunTokens(dry) ?? estimateChatTokens(probe);
      if (!chatFits(tokens, nCtx)) {
        return 'chat prefix not built: $tokens prompt tokens + $chatReplyReserve reply > n_ctx $nCtx '
            '(${categories.length} categories)';
      }
    }
    final key = sha256.convert(utf8.encode('${dry['request_json']}')).toString();
    await stateFile.parent.create(recursive: true);
    final had = stateFile.existsSync() && keyFile.existsSync() && keyFile.readAsStringSync().trim() == key;
    final reuse = had && !modelChanged;
    check();
    final ms = await engine.modePrepare({...spec, if (reuse) 'state_file': stateFile.path}, onId: track);
    check();
    // the core rebuilds a refused file silently (pass15g); its metrics say where the prepared state came from
    // (`states.chat.file`: the imported path, "" after a rebuild): a refused file is saved again, once
    final imported = reuse && await _importedFrom(engine, stateFile.path) != false;
    check();
    var exp = '';
    if (!imported) {
      check();
      // the key goes first: an export that is stopped or fails half way never leaves a file the key vouches for
      if (keyFile.existsSync()) keyFile.deleteSync();
      exp = ', exported in ${await engine.modeStateExport('chat', stateFile.path, onId: track)} ms';
      check(); // stopped while exporting: the key is not written, so the file is never trusted
      keyFile.writeAsStringSync(key);
    }
    return 'chat prefix ${imported ? 'imported' : reuse ? 'rebuilt (saved state refused by the core)' : 'computed'} in $ms ms$exp '
        '(${categories.length} categories)';
  } catch (e) {
    if (e is PrefixStopped || (stop?.stopped ?? false)) throw PrefixStopped();
    if (isPromptTooLong(e)) return 'chat prefix not built: too long for the context (core: $e) (${categories.length} categories)';
    return 'chat prefix state failed: $e';
  }
}

/// Whether the core's prepared chat state was imported from [path] (metrics `states.chat.file`), or null when the
/// core does not say.
Future<bool?> _importedFrom(CoreEngine engine, String path) async {
  try {
    final s = ((jsonDecode(await engine.metrics()) as Map)['states'] as Map?)?['chat'];
    return s is Map && s['file'] is String ? s['file'] == path : null;
  } catch (_) {
    return null;
  }
}

/// Stops a background chat prefix build (user work wants the model): [stop] runs the cancel hooks of its
/// core calls once (chobo_cancel of the running one; a queued one is cancelled at its start), and every step
/// checks it before a call starts and after it returns, so a result that arrives after the stop is never used
/// (core pass15f ignores a cancel that races a call's start or end: the app discards instead).
class PrefixStop {
  bool _stopped = false;
  final _hooks = <void Function()>[];
  final _done = Completer<void>();

  bool get stopped => _stopped;

  /// Completes at [stop] (fakes wait on it).
  Future<void> get whenStopped => _done.future;

  void stop() {
    if (_stopped) return;
    _stopped = true;
    for (final h in _hooks) {
      h();
    }
    _hooks.clear();
    _done.complete();
  }

  void _onStop(void Function() hook) => _stopped ? hook() : _hooks.add(hook);
}

/// A chat prefix build ended early because user work wanted the model ([PrefixStop]); it is rebuilt later.
class PrefixStopped implements Exception {
  @override
  String toString() => 'chat prefix stopped for user work';
}
