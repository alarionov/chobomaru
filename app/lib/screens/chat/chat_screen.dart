// Chat tab: questions about the book and small changes by conversation (lib/chat/chat_controller.dart).
// Model turns stream into bubbles; tool calls show as readable cards; anything that changes the book
// waits for Confirm. Uses only AppScope (engine, book, developer, ensureModelLoaded, bookChanged).
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../app/app_scope.dart';
import '../../chat/chat_backend.dart';
import '../../chat/chat_book.dart';
import '../../chat/chat_controller.dart';
import '../../chat/chat_fit.dart';
import '../../core/model_gate.dart';
import '../../l10n/app_localizations.dart';
import '../../ui/format.dart';
import '../../ui/ime.dart';
import '../../ui/needs_model_note.dart';
import 'chat_widgets.dart';
import '../../app/plain_error.dart';
import '../../ui/brand_progress.dart';

class ChatScreen extends StatefulWidget {
  /// [backend], [book] and [clock] are for tests; the app takes them from AppScope.
  const ChatScreen({super.key, this.backend, this.book, this.clock, this.gate});
  final ChatBackend? backend;

  /// One model call at a time with the Scan queue; default [ModelGate.instance].
  final ModelGate? gate;
  final ChatBook? book;
  final DateTime Function()? clock;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  ChatController? _c;
  Object? _engineKey;
  Object? _bookKey;
  final _input = TextEditingController();
  final _focus = FocusNode();
  Timer? _tick;
  bool _loading = false; // a model load is running (set in build; keeps the timer ticking)

  // EditableText clears the composing range before it calls onSubmitted, so the state at onSubmitted
  // is not enough: remember a composition that ended in the same event (Enter that commits the IME
  // text must not also send).
  bool _wasComposing = false;
  bool _justCommitted = false;

  @override
  void initState() {
    super.initState();
    _input.addListener(() {
      final now = isComposing(_input.value);
      if (_wasComposing && !now) {
        _justCommitted = true;
        scheduleMicrotask(() => _justCommitted = false);
      }
      _wasComposing = now;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppScope.of(context);
    // A new controller when the engine or the book appears or changes, as long as nothing was said yet.
    final engineKey = widget.backend ?? s.engine;
    final bookKey = widget.book ?? s.book;
    if (_c != null && (_c!.entries.isNotEmpty || (engineKey == _engineKey && bookKey == _bookKey))) return;
    _engineKey = engineKey;
    _bookKey = bookKey;
    _c?.removeListener(_onChange);
    _c?.dispose();
    _c = ChatController(
      backend: widget.backend ?? (s.engine == null ? null : EngineChatBackend(s.engine!)),
      book: widget.book ?? (s.book == null ? null : BookStoreChatBook(s.book!)),
      ensureReady: s.ensureChatReady,
      onBookChanged: s.bookChanged,
      gate: widget.gate ?? ModelGate.instance,
      appStatus: s.appStatus,
      contextSize: () => s.chatContextSize,
      countTokens: widget.backend == null && s.engine != null ? (r) => engineChatTokens(s.engine!, r) : null,
      detailText: (p) => chatDetailText(AppLocalizations.of(context)!, p),
      clock: widget.clock,
    )..addListener(_onChange);
  }

  void _onChange() {
    final busy = _c!.busy || _loading;
    if (busy && _tick == null) {
      _tick = Timer.periodic(const Duration(seconds: 1), (_) => mounted ? setState(() {}) : null);
    } else if (!busy) {
      _tick?.cancel();
      _tick = null;
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _tick?.cancel();
    _c?.removeListener(_onChange);
    _c?.dispose();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Never sends while the IME is composing (Enter then only commits the composition).
  void _send() {
    if (isComposing(_input.value) || _justCommitted) {
      _focus.requestFocus(); // Enter only committed the IME text: keep typing
      return;
    }
    final text = _input.text.trim();
    if (text.isEmpty || !_c!.canSend) return;
    _input.clear();
    _focus.unfocus(); // the keyboard goes down on send (it covers the tab bar)
    _c!.send(text);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final s = AppScope.of(context);
    final c = _c!;
    // a reply with no visible text yet gets no bubble (the thinking bar says the model is working): the core
    // holds back a reply that may be a call written without the opener, so no token may come before the call
    final items = [
      for (final e in c.entries.reversed)
        if (!(e is AssistantEntry && e.streaming && !e.stopped && e.text.isEmpty)) e
    ];
    final loadStarted = s.modelLoading ? s.modelLoadStarted : null;
    _loading = loadStarted != null || s.chatPreparing;
    if (_loading != (_tick != null) && !c.busy) WidgetsBinding.instance.addPostFrameCallback((_) => _onChange());
    return Scaffold(
      appBar: AppBar(title: Text(l.chatTitleExperimental, key: const ValueKey('chat_title'))),
      body: SafeArea(
        child: ValueListenableBuilder<bool>(
          valueListenable: s.developer,
          builder: (context, developer, _) => Column(
            children: [
              Expanded(
                child: items.isEmpty
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(32),
                          child: Text(l.chatEmptyExperimental,
                              textAlign: TextAlign.center,
                              style: Theme.of(context)
                                  .textTheme
                                  .bodyLarge
                                  ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                        ),
                      )
                    : ListView.builder(
                        key: const ValueKey('chat_list'),
                        reverse: true,
                        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                        itemCount: items.length,
                        itemBuilder: (context, i) => _entry(l, items[i], developer),
                      ),
              ),
              if (!s.aiAvailable && !s.modelLoaded)
                NeedsModelNote(services: s) // the switch is off or no model: a plain note + a shortcut to it
              else if (loadStarted != null && !c.busy)
                _loadingBar(context, l.chatLoadingModel(c.clock().difference(loadStarted).inSeconds.clamp(0, 99999)))
              else if (s.chatPreparing && s.modelLoaded)
                _loadingBar(context, l.chatGettingReady, key: const ValueKey('chat_getting_ready')),
              if (c.busy && c.turnStarted != null)
                ThinkingBar(seconds: c.clock().difference(c.turnStarted!).inSeconds.clamp(0, 99999), onStop: c.stop),
              if (c.awaitingConfirmation)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  child: Text(l.chatAwaitingConfirm, style: Theme.of(context).textTheme.bodySmall),
                ),
              if (developer && c.lastReply != null) _devStrip(context, l, c),
              _inputRow(l, c),
            ],
          ),
        ),
      ),
    );
  }

  Widget _entry(AppLocalizations l, ChatEntry e, bool developer) => switch (e) {
        UserEntry(:final text) => ChatBubble(text: text, mine: true),
        AssistantEntry() => e.stopped
            ? ChatBubble(
                text: e.text.isEmpty ? l.chatStopped : '${e.text}\n${l.chatStopped}',
                mine: false,
                icon: Icons.stop_circle_outlined)
            : ChatBubble(text: e.text, mine: false),
        QuestionEntry(:final question) => ChatBubble(text: question, mine: false, icon: Icons.help_outline),
        DetailEntry(:final problems) =>
          ChatBubble(key: const ValueKey('chat_detail'), text: chatDetailText(l, problems), mine: false, icon: Icons.help_outline),
        StatusEntry(:final tool) => ChatStatusLine(tool: tool),
        ToolEntry() => ToolCard(entry: e, controller: _c!, developer: developer),
        ErrorEntry(:final kind, :final detail) => ChatBubble(
            mine: false,
            icon: Icons.error_outline,
            text: switch (kind) {
                  ChatErrorKind.notAvailable => l.chatNotAvailable(detail.isEmpty ? l.chatNoEngine : plainReason(l, detail)),
                  ChatErrorKind.parse => l.chatParseError,
                  ChatErrorKind.model => l.chatModelError,
                  ChatErrorKind.tooLong => l.chatFitCategories(int.tryParse(detail) ?? 0),
                  ChatErrorKind.messageTooLong => l.chatFitMessage,
                } +
                (developer && detail.isNotEmpty && kind != ChatErrorKind.notAvailable && kind != ChatErrorKind.tooLong ? '\n$detail' : ''),
          ),
      };

  Widget _loadingBar(BuildContext context, String text, {Key key = const ValueKey('chat_loading_model')}) => Padding(
        key: key,
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Row(children: [
          const BrandProgress.short(size: 18),
          const SizedBox(width: 12),
          Expanded(child: Text(text, style: amountStyle(context))),
        ]),
      );

  Widget _devStrip(BuildContext context, AppLocalizations l, ChatController c) {
    final r = c.lastReply!;
    final tps = r.tokensPerSecond;
    final prof = r.profileShare;
    return Container(
      key: const ValueKey('chat_dev'),
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      child: Text(
        l.chatDevStats(r.completionTokens, tps == null ? '—' : tps.toStringAsFixed(1), r.promptTokens, r.cachedTokens,
            '${r.stateRestored}') +
            (prof == null
                ? ''
                : ' · ${l.chatDevProfile((prof.$1 * 100).toStringAsFixed(0), (prof.$2 * 100).toStringAsFixed(0))}'),
        style: Theme.of(context).textTheme.labelSmall,
      ),
    );
  }

  Widget _inputRow(AppLocalizations l, ChatController c) {
    final asking = c.entries.isNotEmpty && c.entries.last is QuestionEntry;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 8, 8),
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _input,
        builder: (context, v, _) {
          final canSend = c.canSend && v.text.trim().isNotEmpty && !isComposing(v);
          return Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('chat_input'),
                  controller: _input,
                  focusNode: _focus,
                  minLines: 1,
                  maxLines: 4,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => _send(),
                  decoration: InputDecoration(
                    hintText: asking ? l.chatAnswerHint : l.chatInputHint,
                    border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(24))),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton.filled(
                key: const ValueKey('chat_send'),
                tooltip: l.chatSend,
                onPressed: canSend ? _send : null,
                icon: const Icon(Icons.send),
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              ),
            ],
          );
        },
      ),
    );
  }
}
