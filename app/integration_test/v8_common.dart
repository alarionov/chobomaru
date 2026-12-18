// Shared helpers of the v8 journeys 19-22 (tools/v8-sim.sh): core pass15 count mode, Find duplicates, the deferred
// book migration and item edits in a Book entry. Builds on v7_common.dart / rc3_common.dart (logging, taps, waits,
// the CHOBO_SHOT / CHOBO_PUSH host protocol). Synthetic images only (synth1 from CHOBO_IMAGES_DIR, the v7 receipts
// from CHOBO_V7_IMAGES); invented book entries only.
import 'dart:convert';

import 'package:chobomaru/store/book_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'v7_common.dart';

export 'v7_common.dart';

/// The core's stage-1 duplicate groups (what Find duplicates shows): (exact copies, same-content groups).
Future<(List<Map<String, Object?>>, List<Map<String, Object?>>)> dupGroups() async {
  final g = await BookStore.current!.op({'op': 'duplicate_groups', 'stage': 1});
  List<Map<String, Object?>> maps(Object? v) => [for (final x in (v is List ? v : const [])) if (x is Map) x.cast<String, Object?>()];
  final r = (maps(g['exact_copies']), maps(g['same_content']));
  log('DUPLICATES exact=${jsonEncode(r.$1)} same_content=${jsonEncode(r.$2)}');
  return r;
}

/// Book tab -> the Book menu -> Find duplicates; waits for the list, "none" or "not available yet".
Future<void> openFindDuplicates(WidgetTester t) async {
  await tapKey(t, 'tab_book', settleMs: 1500);
  await tapKey(t, 'book-menu', settleMs: 800);
  await tapKey(t, 'book-menu-find-duplicates', settleMs: 2000);
  await waitFor(t, () => has('dup-list') || has('dup-none') || has('dup-unavailable'), 'Find duplicates', seconds: 60);
  await idle(t, 800);
}

/// Scrolls the Find duplicates list to [key] and taps it.
Future<void> tapInDuplicates(WidgetTester t, String key) async {
  final f = find.byKey(ValueKey(key));
  if (f.evaluate().isEmpty) {
    try {
      await t.scrollUntilVisible(f, 200, scrollable: find.descendant(of: find.byKey(const ValueKey('dup-list')), matching: find.byType(Scrollable)).first);
    } catch (_) {}
  }
  await t.ensureVisible(f);
  await idle(t, 300);
  await tapKey(t, key, settleMs: 1200);
}

/// The confirmation sheet of a removal -> Confirm -> the "Removed" snackbar.
Future<void> confirmRemoval(WidgetTester t, String shotName) async {
  check(has('dup-sheet'), 'the removal asks first (what stays, what goes, the amount leaving)');
  await shot(t, shotName);
  await tapKey(t, 'dup-sheet-confirm', settleMs: 1500);
  await waitFor(t, () => has('dup-removed-snack'), 'the "Removed" snackbar', seconds: 30);
}

/// Taps the action (Undo) of the snackbar with [snackKey].
Future<void> snackUndo(WidgetTester t, String snackKey) =>
    tap(t, find.descendant(of: find.byKey(ValueKey(snackKey)), matching: find.byType(SnackBarAction)), settleMs: 1500);

void hideSnack() {
  final s = find.byType(Scaffold).evaluate();
  if (s.isNotEmpty) ScaffoldMessenger.maybeOf(s.first)?.hideCurrentSnackBar();
}

/// An invented manual entry posted straight to the core (setup for a journey about something else).
Future<Map<String, Object?>> postManual(String id, String date, int jpy, String store, {String cat = 'food'}) async {
  final r = await BookStore.current!.apply({
    'event_id': id,
    'received': isoLocal(DateTime.now()),
    'source': 'manual',
    'rows': [
      {'date': date, 'category': cat, 'currency': 'JPY', 'amount_jpy': jpy, 'payment_method': 'cash', 'store': store, 'claim': false, 'note': '', 'status': 'posted'}
    ],
  });
  log('posted $id -> ${jsonEncode(r)}');
  return r;
}
