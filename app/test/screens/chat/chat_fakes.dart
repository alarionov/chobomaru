import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/app/app_scope.dart';
import 'package:chobomaru/chat/chat_backend.dart';
import 'package:chobomaru/chat/chat_book.dart';
import 'package:chobomaru/chat/chat_tools.dart';
import 'package:chobomaru/core/engine.dart';
import 'package:chobomaru/store/book_store.dart';
import 'package:material_ui/material_ui.dart';

/// Each model turn is a stream the test feeds by hand (tokens, then the reply).
class FakeBackend implements ChatBackend {
  /// The request of each turn (householdTurn), and its messages.
  final requests = <Map<String, Object?>>[];
  final calls = <List<Map<String, Object?>>>[];
  final turns = <StreamController<ChatEvent>>[];
  int cancels = 0;

  StreamController<ChatEvent> get current => turns.last;
  List<Map<String, Object?>> get lastMessages => calls.last;

  @override
  Stream<ChatEvent> turn(Map<String, Object?> request) {
    requests.add(request);
    calls.add((request['messages'] as List).cast<Map<String, Object?>>());
    final c = StreamController<ChatEvent>();
    turns.add(c);
    return c.stream;
  }

  @override
  void cancel() {
    cancels++;
    if (turns.isNotEmpty && !current.isClosed) {
      current.addError(ChatCancelled());
      current.close();
    }
  }

  void token(String s) => current.add(ChatToken(s));

  void finish({String content = '', List<(String, Map<String, Object?>)> calls = const []}) {
    current.add(ChatDone(reply(content: content, calls: calls)));
    current.close();
  }
}

ChatReply reply({String content = '', List<(String, Map<String, Object?>)> calls = const []}) => ChatReply.parse(jsonEncode({
      'content': content,
      'tool_calls': [
        for (final (i, (n, a)) in calls.indexed) {'id': 'call_test$i', 'name': n, 'arguments': jsonEncode(a)}
      ],
      'finish_reason': calls.isEmpty ? 'stop' : 'tool_calls',
      'usage': {'prompt_tokens': 812, 'completion_tokens': 24, 'cached_tokens': 640},
      'timings': {'prompt_ms': 3100, 'gen_ms': 2600},
      'state_restored': true,
    }));

class FakeBook implements ChatBook {
  FakeBook({this.tree = defaultCategories});
  final List<ChatCategory> tree;
  final applied = <Map<String, Object?>>[];
  final ops = <Map<String, Object?>>[];
  final periods = <Map<String, Object?>>[];
  Map<String, Object?> proposal = const {};

  @override
  Future<List<ChatCategory>> categories() async => tree;

  @override
  Future<Map<String, Object?>> period(Map<String, Object?> spec) async {
    periods.add(spec);
    return (jsonDecode(File('test/fixtures/summary_month.json').readAsStringSync()) as Map).cast<String, Object?>();
  }

  @override
  Future<Map<String, Object?>> op(Map<String, Object?> op) async {
    ops.add(op);
    return proposal;
  }

  @override
  Future<Map<String, Object?>> apply(Map<String, Object?> event) async {
    applied.add(event);
    return {'event_id': event['event_id'], 'outcome': 'added', 'duplicate_of': null, 'decisions_needed': []};
  }

  final decided = <Map<String, Object?>>[];

  @override
  Future<Map<String, Object?>> decide(Map<String, Object?> decision) async {
    decided.add(decision);
    return {};
  }
}

class FakeServices extends AppServices {
  FakeServices({bool developer = false}) : developer = ValueNotifier(developer);
  int loads = 0;
  @override
  final ValueNotifier<int> bookRevision = ValueNotifier(0);
  @override
  final ValueNotifier<bool> developer;
  bool present = true;
  DateTime? loadStarted;
  @override
  bool get modelPresent => present;
  @override
  DateTime? get modelLoadStarted => loadStarted;
  @override
  BookStore? get book => null;
  @override
  String get bookStatus => 'book: fake';
  @override
  CoreEngine? get engine => null;
  @override
  Future<void> ensureModelLoaded() async => loads++;
  @override
  bool get modelLoaded => loads > 0;
  @override
  bool get modelLoading => loadStarted != null;
  @override
  Directory? get root => null;

  /// get_app_status's answer; null: the default of AppServices.
  Map<String, Object?>? status;
  int statusCalls = 0;
  @override
  Future<Map<String, Object?>> appStatus() async {
    statusCalls++;
    return status ?? await super.appStatus();
  }
}
