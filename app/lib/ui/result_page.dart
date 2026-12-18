// Read-only result screen (earlier sessions' receipts, saved receipts and failed reads): the receipt in plain
// language, the decision with the reasons in words; a SAVED receipt raises no question (review marks belong to the
// review: "Saved in the book", no reasons, no Correct). This session's unsaved receipts open the review screen
// (correction_page.dart) instead. Shared here: the check -> sentence / field mapping and the Developer
// strip.
// Developer switch: a compact debug strip and the raw result JSON.
import 'dart:convert';

import 'package:material_ui/material_ui.dart';

import '../app/app_model.dart' show Processed;
import '../app/app_scope.dart';
import '../l10n/app_localizations.dart';
import 'correction_page.dart';
import 'format.dart';
import 'scan_delete.dart';

/// Every check name the core can emit (core/data/rules/checks_spec.json `check_names_v3b`), as a sentence.
String checkSentence(AppLocalizations l, String name) => switch (name) {
      'schema_valid' => l.resultCheckSchemaValid,
      'items_sum_to_subtotals' => l.resultCheckItemsSumToSubtotals,
      'tax_consistent' => l.resultCheckTaxConsistent,
      'parts_sum_to_total' => l.resultCheckPartsSumToTotal,
      'date_plausible' => l.resultCheckDatePlausible,
      'registration_format' => l.resultCheckRegistrationFormat,
      'items_plausible' => l.resultCheckItemsPlausible,
      'values_printed' => l.resultCheckValuesPrinted,
      'adjustments_valid' => l.resultCheckAdjustmentsValid,
      'tax_null_allowed' => l.resultCheckTaxNullAllowed,
      'no_review_reason' => l.resultCheckNoReviewReason,
      'values_on_lines' => l.resultCheckValuesOnLines,
      _ => l.resultCheckOther(name),
    };

/// The date guard's reasons (result `date_reasons`, core docs/llm-runtime.md "Date guard") of [r].
List<String> dateReasonCodes(Map<String, Object?> r) => [for (final c in (r['date_reasons'] as List?) ?? const []) '$c'];

/// A date-guard reason as one plain sentence; null for a code this app does not know.
String? dateReasonSentence(AppLocalizations l, String code, Map<String, Object?> r) => switch (code) {
      'weekday_mismatch' => l.reviewDateWeekday,
      'after_scan_date' => l.reviewDateAfterScan,
      'older_than_max_age' => l.reviewDateTooOld((r['date_max_age_days'] as num?)?.toInt() ?? 400),
      'engines_disagree' => l.reviewDateEngines,
      'ambiguous' => l.reviewDateAmbiguous,
      'conflict' => l.reviewDateConflict,
      'none' => l.reviewDateNone,
      'no_year' => l.reviewDateNoYear,
      _ => null,
    };

/// The sentences of [r]'s known date-guard reasons, in the core's order.
List<String> dateReasonSentences(AppLocalizations l, Map<String, Object?> r) =>
    [for (final c in dateReasonCodes(r)) ?dateReasonSentence(l, c, r)];

/// The decision's reasons as sentences: result.json `reasons` (`check:<name>`, date_flagged,
/// invalid_json, not_an_object), plus failing `check.checks` and `date_flagged` if not listed, plus the
/// review reasons (`check.review_reason`: non_taxable, mixed_inclusive_exclusive).
List<String> reasonSentences(AppLocalizations l, Map<String, Object?> r) {
  final codes = <String>[for (final c in (r['reasons'] as List?) ?? const []) '$c'];
  final check = (r['check'] as Map?) ?? const {};
  final checks = (check['checks'] as Map?) ?? const {};
  for (final e in checks.entries) {
    if (e.value == false && !codes.contains('check:${e.key}')) codes.add('check:${e.key}');
  }
  if (r['date_flagged'] == true && !codes.contains('date_flagged')) codes.add('date_flagged');
  final out = <String>[];
  for (final c in codes) {
    if (c.startsWith('check:')) {
      final name = c.substring(6);
      out.add(checkSentence(l, name));
      if (name == 'no_review_reason') {
        for (final rr in (check['review_reason'] as List?) ?? const []) {
          out.add(switch ('$rr') {
            'non_taxable' => l.resultReviewNonTaxable,
            'mixed_inclusive_exclusive' => l.resultReviewMixed,
            _ => l.resultCheckOther('$rr'),
          });
        }
      }
    } else {
      out.add(switch (c) {
        _ when c.startsWith('not_receipt:') => l.notReceiptTitle,
        'date_flagged' when dateReasonSentences(l, r).isNotEmpty => dateReasonSentences(l, r).join(' '),
        'date_flagged' => l.resultReasonDateFlagged,
        'too_long' => l.reviewTooLong,
        'invalid_json' => l.resultReasonInvalidJson,
        'not_an_object' => l.resultReasonNotAnObject,
        _ => l.resultCheckOther(c),
      });
    }
  }
  return out.toSet().toList();
}

/// A field of the review screen that a problem points at (highlighted; the first one gets the cursor).
enum ReviewField { total, date, shop, items, registration }

/// The field a reason code (`check:<name>`, date_flagged, invalid_json, not_an_object) points at.
ReviewField? reasonField(String code) => switch (code) {
      'date_flagged' || 'check:date_plausible' => ReviewField.date,
      'check:parts_sum_to_total' || 'check:values_printed' || 'check:values_on_lines' || 'check:schema_valid' => ReviewField.total,
      'invalid_json' || 'not_an_object' => ReviewField.total,
      'check:items_sum_to_subtotals' || 'check:items_plausible' || 'check:tax_consistent' || 'check:tax_null_allowed' => ReviewField.items,
      'check:adjustments_valid' || 'check:no_review_reason' => ReviewField.items,
      'check:registration_format' => ReviewField.registration,
      _ => null,
    };

/// One thing the user should look at: a sentence and the field it points at (null = none).
class ReviewProblem {
  const ReviewProblem(this.sentence, this.field, {this.dateGuard = false, this.code});
  final String sentence;
  final ReviewField? field;

  /// The reason code it came from (`check:<name>`, date_flagged, ...); null for a missing value.
  final String? code;

  /// A date-guard reason (shown in the no-AI card too, where the other checks are not listed).
  final bool dateGuard;
}

/// What the review screen asks the user to check, most important first: missing total / date / shop,
/// then the decision's reasons (see [reasonSentences]) in the core's order. Empty for accept, unless a
/// value is missing.
List<ReviewProblem> reviewProblems(AppLocalizations l, Map<String, Object?> r) {
  final receipt = (r['receipt'] as Map?) ?? const {};
  final out = <ReviewProblem>[];
  final dateMissing = r['date_iso'] == null && (receipt['date'] == null || '${receipt['date']}'.isEmpty);
  // the date guard's reasons replace the general date sentences (one sentence per reason, cursor on the date)
  final dateGuard = [for (final s in dateReasonSentences(l, r)) ReviewProblem(s, ReviewField.date, dateGuard: true)];
  if (receipt['total'] is! num) out.add(ReviewProblem(l.reviewTotalMissing, ReviewField.total));
  if (dateMissing) {
    if (dateGuard.isEmpty) {
      out.add(ReviewProblem(l.reviewDateMissing, ReviewField.date));
    } else {
      out.addAll(dateGuard);
    }
  }
  if ('${receipt['merchant'] ?? receipt['store'] ?? ''}'.trim().isEmpty) out.add(ReviewProblem(l.reviewShopMissing, ReviewField.shop));
  if (r['decision'] != 'accept' && r['no_ai'] != true) {
    final codes = <String>[for (final c in (r['reasons'] as List?) ?? const []) '$c'];
    final checks = (((r['check'] as Map?) ?? const {})['checks'] as Map?) ?? const {};
    for (final e in checks.entries) {
      if (e.value == false && !codes.contains('check:${e.key}')) codes.add('check:${e.key}');
    }
    if (r['date_flagged'] == true && !codes.contains('date_flagged')) codes.add('date_flagged');
    for (final c in codes) {
      if (c == 'date_flagged' && dateMissing) continue; // already said: the date could not be read
      if (c == 'date_flagged' && dateGuard.isNotEmpty) {
        out.addAll(dateGuard);
        continue;
      }
      for (final s in reasonSentences(l, {'reasons': [c], 'check': r['check']})) {
        out.add(ReviewProblem(s, reasonField(c), code: c));
      }
    }
  } else if (r['no_ai'] == true && !dateMissing) {
    out.addAll(dateGuard);
  }
  final seen = <String>{};
  return [for (final p in out) if (seen.add(p.sentence)) p];
}

/// True when the owner saved [it] to the book (this session: reviewed `saved` / `manual`; an earlier session's:
/// final.json says the book took it). Save means the owner accepted it: no review marks after that.
bool savedReceipt(Processed it) => it.history ? it.finalState == 'saved' : (it.reviewed == 'saved' || it.reviewed == 'manual');

class ResultPage extends StatelessWidget {
  const ResultPage({super.key, required this.item});
  final Processed item;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final developer = context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier?.developer;
    final r = item.result ?? const <String, Object?>{};
    final receipt = (r['receipt'] as Map?) ?? const {};
    final items = (receipt['items'] as List?) ?? const [];
    final adj = (receipt['adjustments'] as List?) ?? const [];
    final decision = item.result == null ? 'error' : '${r['decision']}';
    // review marks belong to the review only: a receipt the owner saved raises no question again (no "Please
    // check", no reasons); to change it, the Book's Edit
    final saved = item.result != null && savedReceipt(item);
    final accept = decision == 'accept' || saved;
    final shop = '${receipt['merchant'] ?? receipt['store'] ?? ''}'.trim();
    final dateIso = r['date_iso'] as String?;
    final bookStart = context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier?.bookStart;
    final beforeStart = dateIso != null && bookStart != null && dateIso.compareTo(bookStart) < 0;
    final amount = amountStyle(context, base: theme.textTheme.bodyLarge);

    Widget field(String label, String value, {String? key, TextStyle? style}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            SizedBox(width: 72, child: Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant))),
            Expanded(child: Text(value, key: key == null ? null : ValueKey(key), textAlign: TextAlign.right, style: style ?? theme.textTheme.bodyLarge)),
          ]),
        );

    final reasons = accept ? const <String>[] : reasonSentences(l, r);
    final fg = accept ? theme.colorScheme.onPrimaryContainer : theme.colorScheme.onTertiaryContainer;
    final decisionCard = Card(
      key: const ValueKey('decision'),
      color: accept ? theme.colorScheme.primaryContainer : theme.colorScheme.tertiaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(accept ? Icons.check_circle : Icons.help, color: fg),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                saved ? l.resultSaved : (accept ? l.resultLooksGood : (decision == 'error' ? l.resultCouldNotRead : l.resultPleaseCheck)),
                style: theme.textTheme.titleMedium?.copyWith(color: fg),
              ),
            ),
          ]),
          if (accept) ...[const SizedBox(height: 8), Text(saved ? l.resultSavedBody : l.resultLooksGoodBody, style: TextStyle(color: fg))],
          if (!accept && reasons.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(l.resultPleaseCheckBody, style: TextStyle(color: fg)),
            for (final s in reasons)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('•  ', style: TextStyle(color: fg)),
                  Expanded(child: Text(s, style: TextStyle(color: fg))),
                ]),
              ),
          ],
        ]),
      ),
    );

    return Scaffold(
      appBar: AppBar(title: Text(l.resultTitle)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          decisionCard,
          const SizedBox(height: 8),
          if (item.pausedDuringExtract)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(l.scanPausedNote, key: const ValueKey('paused_note'), style: theme.textTheme.bodySmall),
            ),
          if (item.result != null) ...[
            field(l.resultShop, shop.isEmpty ? l.resultNotRead : shop, key: 'shop'),
            field(l.resultDate, dateIso == null ? l.resultNotRead : localDate(context, dateIso), key: 'date'),
            if (beforeStart)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(l.resultBeforeBookStart(localDate(context, bookStart)),
                    key: const ValueKey('before_book_start'), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.tertiary)),
              ),
            field(l.resultTotal, yen(receipt['total'] as num?), key: 'total', style: amountStyle(context, base: theme.textTheme.titleLarge)),
            const Divider(height: 24),
            Text(l.resultItems, style: theme.textTheme.titleSmall),
            if (items.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text(l.resultNoItems)),
            for (final i in items.whereType<Map>())
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(children: [
                  Expanded(child: Text('${i['name'] ?? ''}', style: theme.textTheme.bodyLarge)),
                  const SizedBox(width: 12),
                  Text(yen(i['amount'] as num?), style: amount),
                ]),
              ),
            if (adj.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(l.resultAdjustments, style: theme.textTheme.titleSmall),
              for (final a in adj.whereType<Map>())
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Row(children: [
                    Expanded(child: Text('${a['label'] ?? ''}', style: theme.textTheme.bodyLarge)),
                    Text(yen(a['amount'] as num?), style: amount),
                  ]),
                ),
            ],
            const SizedBox(height: 24),
            if (saved && !item.history)
              const SizedBox.shrink() // saved this session: changed from the Book, never reviewed again here
            else if (item.history)
              // an earlier session's receipt: shown as it was processed; never processed or saved again here
              Text(l.resultHistoryNote, key: const ValueKey('history_note'), style: theme.textTheme.bodyMedium)
            else
              // this session's receipts are reviewed and saved on the review screen (CorrectionPage)
              SizedBox(
                height: 52,
                child: FilledButton.icon(
                  key: const ValueKey('correct'),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<Object?>(builder: (_) => CorrectionPage(item: item))),
                  icon: const Icon(Icons.edit),
                  label: Text(l.resultCorrect),
                ),
              ),
          ],
          // Delete this scan (Scan history and failed receipts; the review screen has its own)
          ScanDeleteButton(item: item),
          if (developer != null)
            ValueListenableBuilder<bool>(
              valueListenable: developer,
              builder: (context, on, _) => on ? DebugStrip(item: item) : const SizedBox.shrink(),
            ),
        ],
      ),
    );
  }
}

/// Developer strip: the extract output format and generated vs visible output. Generated is
/// usage.completion_tokens (every sampled token, hidden thought included). The core gives no visible token
/// count, so "visible" is the length in characters of the reply content (the JSON) and of the hidden
/// thought (reasoning_content; always empty with bare).
String outputLine(Map<String, Object?> r) {
  final model = (r['model'] as Map?) ?? const {};
  final gen = ((model['usage'] as Map?) ?? const {})['completion_tokens'];
  final content = model['content'], thought = model['reasoning_content'];
  String chars(Object? v) => v is String ? '${v.length}' : '-';
  return 'format ${r['format'] ?? '-'} · generated ${gen ?? '-'} tok · '
      'visible ${chars(content)} chars, thought ${chars(thought)} chars (no visible token count from the core)';
}

/// Developer only: the registration number's source (core post-step: model | code), its OCR line and
/// the candidates the code search saw; null when the result has no such keys (older cores).
String? registrationLine(Map<String, Object?> r) {
  if (!r.containsKey('registration_number_source')) return null;
  final c = r['registration_candidates'];
  return 'registration ${r['registration_number_source'] ?? 'none'}'
      '${r['registration_line'] == null ? '' : ' · line ${r['registration_line']}'}'
      ' · candidates ${c is List ? c.length : '-'}${c is List && c.isNotEmpty ? ' ${jsonEncode(c)}' : ''}';
}

class DebugStrip extends StatelessWidget {
  const DebugStrip({super.key, required this.item});
  final Processed item;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final r = item.result ?? const <String, Object?>{};
    final model = (r['model'] as Map?) ?? const {};
    final usage = (model['usage'] as Map?) ?? const {};
    final timings = (model['timings'] as Map?) ?? const {};
    final prompt = usage['prompt_tokens'] ?? timings['prompt_n'];
    final gen = usage['completion_tokens'] ?? timings['predicted_n'];
    final cached = usage['cached_tokens'];
    num? tps = timings['predicted_per_second'] as num?;
    final genMs = timings['gen_ms'];
    if (tps == null && gen is num && genMs is num && genMs > 0) tps = gen * 1000 / genMs;
    final adapter = r['adapter'] ?? model['adapter'];
    final adapterSha = r['adapter_sha256'] ?? model['adapter_sha256'];
    final sampleMs = timings['sample_ms'], decodeMs = timings['decode_ms'];
    final share = sampleMs is num && decodeMs is num && sampleMs + decodeMs > 0
        ? 'sample ${(sampleMs * 100 / (sampleMs + decodeMs)).round()}% / decode ${(decodeMs * 100 / (sampleMs + decodeMs)).round()}%'
        : null;
    final small = amountStyle(context, base: theme.textTheme.bodySmall);
    final lines = [
      'OCR ${item.ocrMs} ms (${(item.ocr?['lines'] as List?)?.length ?? 0} lines) · model ${item.extractMs} ms · total ${item.totalMs} ms',
      'tokens prompt $prompt · gen $gen · cached ${cached ?? '-'} · ${tps == null ? '-' : tps.toStringAsFixed(1)} tok/s',
      outputLine(r),
      ?registrationLine(r),
      if (r['not_receipt'] is Map) 'not a receipt (code, no model call): ${jsonEncode(r['not_receipt'])}',
      ?share,
      if (item.memory != null) 'memory ${item.memory}',
      'adapter: ${adapter == null && adapterSha == null ? 'none (base model)' : '${adapter ?? ''}'
          '${adapterSha is String ? ' sha256 ${adapterSha.substring(0, adapterSha.length.clamp(0, 16))}' : ''}'
          '${r['adapter_applied'] == true ? ' (applied)' : ' (not applied)'}'}',
      if (item.exif != null) 'exif ${item.exif!.exifPresent ? 'present' : 'none'} · gps removed ${item.exif!.gpsRemoved}',
      if (item.datasetDir != null) 'saved: ${item.datasetDir}',
      if (item.error != null) 'error: ${item.error}',
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 24),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(l.resultDeveloper, style: theme.textTheme.titleSmall),
        Container(
          key: const ValueKey('debug_strip'),
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.all(8),
          color: theme.colorScheme.surfaceContainerHighest,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [for (final s in lines) Text(s, style: small)]),
        ),
        ExpansionTile(
          key: const ValueKey('raw_json'),
          tilePadding: EdgeInsets.zero,
          title: Text(l.resultRawJson),
          children: [SelectableText(const JsonEncoder.withIndent(' ').convert(r), style: const TextStyle(fontSize: 10))],
        ),
      ]),
    );
  }
}
