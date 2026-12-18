// The chat prefix: chobo_mode_prepare with the household template and the live tree; the .key sidecar
// decides when to export again.
import 'dart:convert';
import 'dart:io';

import 'package:chobomaru/chat/chat_prompt_state.dart';
import 'package:chobomaru/core/engine.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeEngine implements CoreEngine {
  final prepares = <Map<String, Object?>>[];
  final exports = <String>[];
  final dryRuns = <Map<String, Object?>>[];

  /// The core's template data (tools, rule sentences): a new core build changes it.
  String template = 'v1';

  @override
  Future<int> modePrepare(Map<String, Object?> spec, {void Function(int id)? onId}) async {
    prepares.add(spec);
    return 1200;
  }

  @override
  Future<int> modeStateExport(String mode, String path, {void Function(int id)? onId}) async {
    exports.add(mode);
    File(path).writeAsStringSync('state');
    return 30;
  }

  @override
  Future<String> chatTurn(Map<String, Object?> turn, {void Function(String piece)? onToken, void Function(int id)? onId}) async {
    dryRuns.add(turn);
    // the core's dry run: the request it builds (here: from the categories, as the template does)
    return jsonEncode({'request_json': jsonEncode({'template': template, 'cats': turn['categories']})});
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  test('prefix prepare: household template + live tree; export on first run and on change only', () async {
    final dir = Directory.systemTemp.createTempSync('chat_prefix');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/states/chat.state');
    final e = FakeEngine();
    const tree = [('food', '食費'), ('user_1', 'コーヒー')];

    final r1 = await prepareChatPrefix(e, file, tree);
    expect(e.prepares.single, {
      'mode': 'chat',
      'template': 'household',
      'categories': [
        {'id': 'food', 'label': '食費'},
        {'id': 'user_1', 'label': 'コーヒー'},
      ],
    });
    expect(e.dryRuns.single['dry_run'], true);
    expect(e.dryRuns.single['template'], 'household');
    expect(e.exports, ['chat']);
    expect(r1, startsWith('chat prefix computed'));

    final r2 = await prepareChatPrefix(e, file, tree);
    expect(e.prepares.last['state_file'], file.path);
    expect(e.exports, hasLength(1));
    expect(r2, startsWith('chat prefix imported'));

    // a changed tree: computed and exported again
    final r3 = await prepareChatPrefix(e, file, [...tree, ('user_2', 'ペット')]);
    expect(e.prepares.last.containsKey('state_file'), isFalse);
    expect(e.exports, hasLength(2));
    expect(r3, startsWith('chat prefix computed'));

    // a new model: computed and exported again
    await prepareChatPrefix(e, file, [...tree, ('user_2', 'ペット')], modelChanged: true);
    expect(e.prepares.last.containsKey('state_file'), isFalse);
    expect(e.exports, hasLength(3));

    // a new core template (e.g. get_app_status added as a tool, one more rule), same tree and model:
    // the saved state is not reused; computed and exported again, then imported
    e.template = 'v2';
    final r5 = await prepareChatPrefix(e, file, [...tree, ('user_2', 'ペット')]);
    expect(e.prepares.last.containsKey('state_file'), isFalse);
    expect(e.exports, hasLength(4));
    expect(r5, startsWith('chat prefix computed'));
    expect(await prepareChatPrefix(e, file, [...tree, ('user_2', 'ペット')]), startsWith('chat prefix imported'));
  });

  test('a saved chat state the core refuses (same key: e.g. a new llama build) is rebuilt once AND saved again', () async {
    final dir = Directory.systemTemp.createTempSync('chat_prefix');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/states/chat.state');
    final e = RefusingEngine();
    const tree = [('food', '食費')];
    await prepareChatPrefix(e, file, tree);
    expect(e.exports, hasLength(1));
    e.build = 'b2'; // the core's state header no longer matches: it rebuilds silently
    final r = await prepareChatPrefix(e, file, tree);
    expect(e.prepares.last['state_file'], file.path);
    expect(r, startsWith('chat prefix rebuilt'));
    expect(e.exports, hasLength(2));
    expect(await prepareChatPrefix(e, file, tree), startsWith('chat prefix imported'));
    expect(e.exports, hasLength(2), reason: 'the next build imports: no rebuild on every launch');
  });
}

/// A core-like engine: the exported file records the build; an import of another build is rebuilt silently and
/// metrics `states.chat.file` says "" (pass15g), else the imported path.
class RefusingEngine extends FakeEngine {
  String build = 'b1';
  String _file = '';
  @override
  Future<int> modePrepare(Map<String, Object?> spec, {void Function(int id)? onId}) async {
    prepares.add(spec);
    final p = spec['state_file'] as String?;
    _file = p != null && File(p).readAsStringSync() == build ? p : '';
    return 1200;
  }

  @override
  Future<int> modeStateExport(String mode, String path, {void Function(int id)? onId}) async {
    exports.add(mode);
    File(path).writeAsStringSync(build);
    return 30;
  }

  @override
  Future<String> metrics() async => jsonEncode({
        'states': {
          'chat': {'file': _file}
        }
      });
}
