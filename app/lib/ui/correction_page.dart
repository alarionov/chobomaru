// Review screen, design A "read first, tap to edit" (design/review-redesign/A.html + the owner's corrections):
// one screen, one tap to save. On top a photo strip (lib/ui/record/record_view.dart PhotoStrip: the kept photo by
// default, else the drawn read text; Photo / Read text / Whole receipt below it, never on the paper; the
// selected or questionable lines lit). Then the banner: green "Looks right", or blue naming the thing with a
// button that opens the first flagged line ("Check ヨーグルト 4P ›"), or the fill-in note without AI. Under it the
// "Checked" block: only facts the core returned (check.checks less kInternalChecks; item_suspects' `checked`
// block and per-item `reader` / `confirmed`, core pass15f), collapsed by default. Then the record,
// read-only: shop, date, total, category and payment chips, the items as plain rows (a split grouped by
// category, the unmatched remainder its own row). A flagged line is blue with "?"; the flag stays until a choice
// or an edit is made. Tapping any line pushes its editor (lib/ui/record/line_editor.dart): the photo crop of
// the line, the reason, the suggested answers as large cards (item_suspects targets, the printed dates), then
// the manual field (AmountFit for amounts), Previous / Next between the flagged lines, Done. The editors use
// this page's controllers: nothing is saved before Save.
// Save is always visible at the bottom, beside "More" (payment, tax, registration number, Retake, Discard this
// scan; Delete is the saved record's, in the Book). Save keeps all of: final.json + the book with the core's
// duplicate protection, the split, the rule offer ("Always file '<word>' as <category>?" for the item changed
// last: a confirm dialog, propose_item_rule, only Confirm writes the rule event), removals with one Undo
// (`item_removals` in final.json / meta.json), "Remove N marked items…" only when the core's remove_marked makes
// the sum hold. Developer adds the debug strip.
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart' show TextInputFormatter;
import 'tax_line.dart';

import '../app/save_guard.dart';
import '../app/storage_full.dart';
import '../dataset/dataset.dart';
import '../app/app_model.dart' show Processed;
import '../app/ocr_lines.dart' show ocrLineMode;
import '../app/receipt_photos.dart';
import '../app/receipt_save.dart';
import 'result_page.dart' show DebugStrip, ReviewField, ReviewProblem, checkSentence, dateReasonCodes, reviewProblems;
import '../app/app_scope.dart';
import '../l10n/app_localizations.dart';
import '../store/book_store.dart';
import 'display_names.dart';
import 'format.dart';
import 'amount_field.dart';
import 'record/line_editor.dart';
import 'record/record_view.dart';
import 'ime.dart';
import 'receipt_view.dart';
import '../app/plain_error.dart';
import '../core/json_read.dart' show CoreAnswerError;

/// Writes final.json for [item]; the default writes into its data-set folder (skipped when the data
/// set is off or the item has no folder).
typedef FinalWriter = Future<void> Function(Processed item, Map<String, Object?> doc);

Future<void> writeFinalToDataset(Processed item, Map<String, Object?> doc, {bool enabled = kSaveDataset}) async {
  if (!enabled || item.datasetDir == null) return;
  await DatasetFolder.at(Directory(item.datasetDir!)).writeFinal(doc); // also meta.json saved / event_id
}

class CorrectionPage extends StatefulWidget {
  const CorrectionPage(
      {super.key, required this.item, this.ledger, this.storeOp, this.useBookStore = true, this.writeFinal, this.onRetake, this.categories, this.onSaved});
  final Processed item;

  /// The book answered a save (no error): the Scan tab clears the receipt from "To review" here, inside the same
  /// guarded save (lib/app/save_guard.dart), so a subscription lapse mid-save never leaves it listed.
  final Future<void> Function(Map<String, Object?> storeResult)? onSaved;

  /// Store ops beside [ledger] (undo_list, classify, ...); null = the open book's.
  final StoreOp? storeOp;

  /// (id, label) of the book's categories; null = the default set.
  final List<(String, String)>? categories;

  /// "Retake": the Scan tab takes a new photo in this receipt's place (null hides the button).
  final VoidCallback? onRetake;

  /// The book; null = [BookStore.current] when [useBookStore], else no book.
  final LedgerApi? ledger;
  final bool useBookStore;
  final FinalWriter? writeFinal;

  @override
  State<CorrectionPage> createState() => CorrectionPageState();
}

/// A stored amount as its field opens: grouped (1,280) through [AmountFit.group], the one rule of every amount
/// field (coordinator ruling 2026-12-13); read back with parseYen, which ignores the separators.
String amountText(Object? v) => v == null ? '' : (v is num ? AmountFit.group(v) : '$v');

class _ItemFields {
  _ItemFields(Map? m, [this.suggested, this.origIndex])
      : name = TextEditingController(text: '${m?['name'] ?? ''}'),
        amount = TextEditingController(text: amountText(m?['amount'])),
        tax = TextEditingController(text: m?['tax_rate'] == null ? '' : '${m!['tax_rate']}');
  final TextEditingController name, amount, tax;

  /// The user's category for this item; null = the receipt's main category.
  String? category;

  /// The classifier's answer for this item (offered first in the picker).
  final String? suggested;

  /// Its position in the model's answer (null: added by the user).
  final int? origIndex;

  /// Its block in the list (a tapped receipt line scrolls here) and the price field's focus.
  final key = GlobalKey();
  final amountFocus = FocusNode();
  void dispose() {
    name.dispose();
    amount.dispose();
    tax.dispose();
    amountFocus.dispose();
  }
}

class CorrectionPageState extends State<CorrectionPage> {
  late final Map<String, Object?> original; // the model's receipt
  List<(String, String)> get categories => widget.categories ?? [for (final (id, label) in defaultCategories) (id, label)];

  /// [categories] / [payments] with display names (display_names.dart); ids unchanged. Not in initState.
  List<(String, String)> get _shownCategories => displayCategories(AppLocalizations.of(context), categories);
  List<(String, String)> get _shownPayments => [for (final (id, name) in payments) (id, displayPayment(context, id, name))];

  /// The core's split for the items' current categories (the dry run of the same event; null: one category).
  Allocation? split;

  /// The core refused the split preview (unsupported | unallocatable): saved unsplit, said plainly.
  String? splitRefused;
  int _splitGen = 0;
  late final TextEditingController merchant, date, total, registration;
  final items = <_ItemFields>[];
  final watchers = <TextEditingController, ComposingWatcher>{};
  final errors = <TextEditingController, String>{};
  String category = defaultCategories.first.$1;
  String paymentMethod = defaultPaymentMethods.first.$1;

  /// (id, label) of the book's payment methods (store op payment_methods); the default set until they
  /// are read, or when there is no book.
  List<(String, String)> payments = [for (final (id, _, label) in defaultPaymentMethods) (id, label)];
  bool saving = false;

  /// The receipt's main category as it opened (an item's suggestion when the classifier gave none).
  late final String _openedMain;

  /// The item changed last, offered "this item -> that category next time", and the core's proposal for
  /// it (`item_word`, `valid`, ...; null while it is asked or when there is no book).
  _ItemFields? _ruleItem;
  String? _ruleTo;
  Map<String, Object?>? _ruleProposal;
  int _ruleGen = 0;

  /// What to check (empty for "Looks right") and the field that gets the highlight and the cursor. The items
  /// sum check leaves once the core's item_suspects says the current items add up ([suspects] `sum_holds`).
  late final List<ReviewProblem> _baseProblems;
  List<ReviewProblem> get problems =>
      suspects?.sumHolds == true ? [for (final p in _baseProblems) if (p.code != _sumCheck) p] : _baseProblems;
  Set<ReviewField> get flagged => {for (final p in problems) ?p.field};
  static const _sumCheck = 'check:items_sum_to_subtotals';

  /// The core's item_suspects for [_suspectsKept] (asked only when the model's items did not add up).
  ItemSuspects? suspects;

  /// The core's latest item_suspects answer for the current items, whichever path asked it (the marks above, or
  /// the sources when the items add up): its `checked` block and per-item `confirmed` / `reader` feed the
  /// "Checked" lines (core pass15f). Null until it answers, or without OCR lines.
  ItemSuspects? _facts;
  List<_ItemFields> _suspectsKept = const [];
  int _suspectsGen = 0;
  bool get _sumCheckFailed => _baseProblems.any((p) => p.code == _sumCheck);

  /// The last removal (one Undo brings all of it back): (position in [items], item), ascending.
  List<(int, _ItemFields)>? _lastRemoval;

  /// The model's items the user removed -> final.json / meta.json `item_removals` record.
  final _removals = <_ItemFields, Map<String, Object?>>{};
  ReviewField? get focus => problems.map((p) => p.field).nonNulls.firstOrNull;

  /// The receipt view: its lines (null: no OCR reading), the selection shared with the record and the
  /// editors, the last known source of every item (also of a removed one, drawn struck through).
  late final ReceiptLayout? _layout = ReceiptLayout.fromOcr(widget.item.ocr);
  final selection = ReceiptSelection();
  final _sourceOf = <_ItemFields, SuspectItem>{};

  /// Lines the user answered (a choice or an edit in its editor): their flag goes, whatever the core said.
  /// A line is 'shop' | 'date' | 'total' | 'registration' | an item's [_ItemFields].
  final _touched = <Object>{};

  /// The "Checked" block: null = its default (open when something is flagged).
  bool? _checkedOpen;

  /// Every change of this state, for the pushed line editor (it shows the same fields).
  final _rev = ValueNotifier<int>(0);

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _rev.value++;
  }

  Future<void> _loadPayments() async {
    final b = _ledger;
    if (b is! BookStore) return;
    try {
      final p = [for (final m in await b.paymentMethods()) ('${m['id']}', '${m['label'] ?? m['id']}')];
      if (p.isEmpty || !mounted) return;
      setState(() {
        payments = p;
        if (!p.any((x) => x.$1 == paymentMethod)) paymentMethod = p.first.$1;
      });
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    final r = widget.item.result ?? const {};
    // the prefilled values, in final.json's receipt shape (final.json `changed` compares against these)
    original = originalReceipt(r.cast<String, Object?>());
    if (!categories.any((c) => c.$1 == category)) category = categories.first.$1;
    if (widget.item.category != null && categories.any((c) => c.$1 == widget.item.category)) category = widget.item.category!;
    _openedMain = category;
    String s(Object? v) => v == null ? '' : '$v';
    merchant = TextEditingController(text: s(original['merchant'] ?? original['store']));
    date = TextEditingController(text: s(r['date_iso'] ?? original['date']));
    total = TextEditingController(text: amountText(original['total']));
    registration = TextEditingController(text: s(original['registration_number']));
    for (final c in [date, total, registration]) {
      _watch(c);
    }
    final sugg = widget.item.classifierItems;
    for (final (n, i) in ((original['items'] as List?) ?? const []).indexed) {
      _addItem(i as Map?, n < sugg.length ? sugg[n] : null, n);
    }
    _loadPayments();
    selection.addListener(_selected);
  }

  /// A line tapped on the receipt strip: its line editor opens (only from the record itself).
  void _selected() {
    if (!selection.fromView || !mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    final t = selection.target;
    if (t?.item case final n? when n >= 0 && n < items.length) {
      _openLine(items[n]);
    } else if (t?.field case final f?) {
      _openLine(f.name);
    }
  }

  bool _problemsRead = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_problemsRead) return;
    _problemsRead = true;
    _baseProblems = widget.item.result == null ? const [] : reviewProblems(AppLocalizations.of(context)!, widget.item.result!);
    _checkSuspects();
  }

  /// The core's item_suspects for the current items (pure: writes nothing). Only while the model's items did
  /// not add up; the lines are the per-box OCR lines with their boxes, plus the second engine's when it read.
  Future<void> _checkSuspects() async {
    final store = _store;
    if (!_sumCheckFailed) {
      _loadSources();
      return;
    }
    if (store == null) return;
    final gen = ++_suspectsGen;
    final kept = _kept;
    final rc = ((widget.item.result?['receipt'] as Map?) ?? const {}).cast<String, Object?>();
    final receipt = <String, Object?>{
      ...rc,
      'total': parseYen(total.text) ?? rc['total'],
      'items': [
        for (final f in kept)
          {
            for (final e in {'name': f.name.text.trim(), 'amount': parseYen(f.amount.text), 'tax_rate': parseTaxRate(f.tax.text)}.entries)
              if (e.value != null) e.key: e.value
          }
      ],
    };
    try {
      final s = await store.itemSuspects(receipt: receipt, lines: ocrBoxLines(widget.item.ocr), altOcr: widget.item.extractAltOcr);
      if (mounted && gen == _suspectsGen) {
        setState(() {
          suspects = s;
          _facts = s;
          _suspectsKept = kept;
          for (final (k, f) in kept.indexed) {
            if (s.item(k) case final si?) _sourceOf[f] = si;
          }
        });
      }
    } catch (e) {
      debugPrint('POC item_suspects: $e');
      if (mounted && gen == _suspectsGen) setState(() => suspects = null);
    }
  }

  /// The items' source lines for the receipt view when the items add up (item_suspects is not asked for
  /// marks then): the same pure core op, its `source` kept and nothing else shown.
  Future<void> _loadSources() async {
    final store = _store;
    if (store == null || _layout == null || items.isEmpty) return;
    final kept = _kept;
    final rc = ((widget.item.result?['receipt'] as Map?) ?? const {}).cast<String, Object?>();
    try {
      final s = await store.itemSuspects(receipt: {
        ...rc,
        'items': [
          for (final f in kept)
            {
              for (final e in {'name': f.name.text.trim(), 'amount': parseYen(f.amount.text), 'tax_rate': parseTaxRate(f.tax.text)}.entries)
                if (e.value != null) e.key: e.value
            }
        ],
      }, lines: ocrBoxLines(widget.item.ocr), altOcr: widget.item.extractAltOcr);
      if (!mounted) return;
      setState(() {
        _facts = s;
        for (final (k, f) in kept.indexed) {
          if (s.item(k) case final si?) _sourceOf[f] = si;
        }
      });
    } catch (e) {
      debugPrint('POC item sources: $e');
    }
  }

  /// The receipt view's marks: every item's source lines (by list position), the removed ones, and the
  /// fields' lines the core gave (the date finder's line; total and shop lines are not given yet).
  ReceiptMarks get _marks {
    final ms = <int, ItemSource>{};
    for (final (n, f) in items.indexed) {
      final s = _sourceOf[f];
      if (s == null) continue;
      // the core's best line only (its lists are best first; the others are other candidates, not this item)
      ms[n] = ItemSource(amount: _best(s.amountLines), name: _best(s.nameLines), marked: _suspectOf(f)?.suspect ?? false);
    }
    return ReceiptMarks(
      items: ms,
      removed: [
        for (final f in _removals.keys)
          if (_sourceOf[f] case final s?) ItemSource(amount: _best(s.amountLines), name: _best(s.nameLines), removed: true)
      ],
      fields: {if (_dateLine case final d?) ReceiptField.date: [d]},
    );
  }

  static List<int> _best(List<int>? lines) => lines == null || lines.isEmpty ? const [] : [lines.first];

  /// The OCR line the core's date finder took the date from (result `date.resolution`), only when the
  /// model got one line per box (joined rows number the lines differently).
  int? get _dateLine {
    final it = widget.item;
    if (ocrLineMode(it.ocr, joinRows: it.ocrJoinRows) != 'lines') return null;
    final res = ((it.result?['date'] as Map?)?['resolution'] as Map?) ?? const {};
    final iso = res['date'] ?? it.result?['date_iso'];
    for (final c in (res['candidates'] as List?) ?? const []) {
      if (c is Map && c['iso'] == iso && c['line'] is int) return c['line'] as int;
    }
    return null;
  }

  /// The core's answer for [f] (null: not asked, or [f] came after the answer).
  SuspectItem? _suspectOf(_ItemFields f) {
    final k = _suspectsKept.indexOf(f);
    return k < 0 ? null : suspects?.item(k);
  }

  void _watch(TextEditingController c) => watchers[c] = ComposingWatcher(c, () => _settle(c));

  void _addItem([Map? m, String? suggested, int? origIndex]) {
    final f = _ItemFields(m, suggested, origIndex);
    items.add(f);
    _watch(f.amount);
    _watch(f.tax);
  }

  /// The name of item [i] of the confirmed items (the core's item index), or "item n".
  String _itemName(int i) {
    final k = _kept;
    final n = i >= 0 && i < k.length ? k[i].name.text.trim() : '';
    return n.isEmpty ? '#${i + 1}' : n;
  }

  String _label(String id) => _shownCategories.firstWhere((c) => c.$1 == id, orElse: () => (id, id)).$2;
  String _catOf(_ItemFields f) => f.category ?? category;
  bool get _itemsDiffer => items.map(_catOf).toSet().length > 1;

  /// The receipt's main category: every item that still follows it changes with it.
  void _setMain(String v) {
    setState(() => category = v);
    widget.item.category = v;
    _replan();
  }

  ReceiptStore? get _store {
    final ledger = _ledger;
    if (ledger == null) return null;
    if (widget.storeOp != null) return ReceiptStore(ledger: ledger, op: widget.storeOp!);
    final b = BookStore.current;
    return widget.ledger == null && b != null ? ReceiptStore(ledger: ledger, op: b.rawOp) : null;
  }

  /// The confirmed items with their categories, in `receipt.classify.items` order (the rows validate keeps).
  List<_ItemFields> get _kept => [for (final f in items) if (f.name.text.trim().isNotEmpty || f.amount.text.isNotEmpty) f];

  /// `item_categories` for the save and the preview (empty when every item has the main category).
  List<Map<String, Object?>> get _itemCategories => itemCategoriesOf([for (final f in _kept) _catOf(f)], category);

  /// The current fields as a receipt, without showing errors; null while one is not valid.
  ConfirmedReceipt? _draft() {
    final d = parseIsoDate(date.text), t = parseYen(total.text);
    if (d == null || t == null || merchant.text.trim().isEmpty) return null;
    return ConfirmedReceipt(merchant: merchant.text.trim(), date: d, total: t, category: category, items: [
      for (final f in _kept)
        {'name': f.name.text.trim(), 'amount': parseYen(f.amount.text), 'tax_rate': parseTaxRate(f.tax.text)}
    ]);
  }

  /// Asks the core for the split of the current items (the same event as a dry run; only when they differ).
  Future<void> _replan() async {
    final gen = ++_splitGen;
    final store = _store, r = _draft();
    if (!_itemsDiffer || store == null || r == null) {
      if (mounted) {
        setState(() {
          split = null;
          splitRefused = null;
        });
      }
      return;
    }
    try {
      final event = reviewEvent(
          r: r, ocrLines: _ocrLines.isEmpty ? const ['-'] : _ocrLines, eventId: 'preview', now: DateTime.now(), extras: receiptExtras(widget.item.result), itemCategories: _itemCategories);
      final a = await store.preview(event);
      if (mounted && gen == _splitGen) {
        setState(() {
          split = a;
          splitRefused = null;
        });
      }
    } catch (e) {
      final code = splitRefusal(e);
      debugPrint('POC split preview: $e');
      if (mounted && gen == _splitGen) {
        setState(() {
          split = null;
          splitRefused = code;
        });
      }
    }
  }

  Future<void> _pickItemCategory(_ItemFields f) async {
    final l = AppLocalizations.of(context)!;
    final current = _catOf(f);
    final order = [
      if (f.suggested != null) _shownCategories.firstWhere((c) => c.$1 == f.suggested, orElse: () => (f.suggested!, f.suggested!)),
      for (final c in _shownCategories) if (c.$1 != f.suggested) c,
    ];
    final v = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.7),
          child: ListView(shrinkWrap: true, children: [
            ListTile(title: Text(l.reviewItemCategory, style: Theme.of(c).textTheme.titleMedium)),
            for (final (id, label) in order)
              ListTile(
                key: ValueKey('pick_cat_$id'),
                title: Text(label),
                subtitle: id == f.suggested ? Text(l.reviewSuggested) : null,
                trailing: id == current ? const Icon(Icons.check) : null,
                onTap: () => Navigator.of(c).pop(id),
              ),
          ]),
        ),
      ),
    );
    if (v == null || !mounted) return;
    setState(() => f.category = v == category ? null : v);
    _offerRule(f);
    await _replan();
  }

  /// After the user moved [f]: offer the rule when its category is not the classifier's (only ever for
  /// the item changed last; never a fixed-cost category, which [categories] leaves out).
  /// Only when Settings "Suggest a rule when I change an item's category" is on (off by default).
  Future<void> _offerRule(_ItemFields f) async {
    final gen = ++_ruleGen;
    final to = _catOf(f), name = f.name.text.trim(), store = _store;
    final offer = context.findAncestorWidgetOfExactType<AppScope>()?.notifier?.offerItemRules ?? false;
    final moved = offer && to != (f.suggested ?? _openedMain) && categories.any((c) => c.$1 == to);
    setState(() {
      _ruleItem = moved && name.isNotEmpty && store != null ? f : null;
      _ruleTo = to;
      _ruleProposal = null;
    });
    if (_ruleItem == null) return;
    try {
      final p = await store!.proposeItemRule(itemLabel: name, category: to, now: DateTime.now());
      if (mounted && gen == _ruleGen) setState(() => _ruleProposal = p);
    } catch (e) {
      debugPrint('POC propose_item_rule: $e');
      if (mounted && gen == _ruleGen) setState(() => _ruleItem = null);
    }
  }

  String _ruleWord(Map<String, Object?> p, _ItemFields f) {
    final w = '${p['item_word'] ?? ''}'.trim();
    return w.isNotEmpty ? w : f.name.text.trim();
  }

  /// The core's problem in plain words (valid:false or a category the book does not have), else null.
  String? _ruleProblem(AppLocalizations l, Map<String, Object?> p) {
    if (p['valid'] == true && p['needs_category'] == null) return null;
    final ps = [for (final x in (p['problems'] as List?) ?? const []) x is Map ? '${x['message'] ?? x['code'] ?? x}' : '$x'];
    return l.reviewRuleProblem(ps.isNotEmpty ? ps.join('; ') : l.reviewRuleNeedsCategory);
  }

  /// The confirm dialog; only Confirm writes the rule event (past purchases only when ticked).
  Future<void> _confirmRule(_ItemFields f) async {
    final first = _ruleProposal, store = _store;
    if (first == null || store == null) return;
    final l = AppLocalizations.of(context)!;
    final to = _catOf(f), name = f.name.text.trim(), shop = merchant.text.trim();
    var p = first;
    var onlyShop = false, past = false, asking = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        final problem = _ruleProblem(l, p);
        final wc = (p['would_change'] as List?) ?? const [];
        final small = Theme.of(c).textTheme.bodySmall;
        Future<void> limit(bool v) async {
          set(() {
            onlyShop = v;
            asking = true;
          });
          try {
            final np = v ? await store.proposeItemRule(itemLabel: name, category: to, shop: shop, now: DateTime.now()) : first;
            set(() => p = np);
          } catch (e) {
            logRaw('propose item rule', e);
            set(() => p = {'valid': false, 'problems': [plainFailure(AppLocalizations.of(context)!, e)]});
          }
          set(() => asking = false);
        }

        return AlertDialog(
          key: const ValueKey('rule_dialog'),
          title: Text(l.reviewRuleTitle),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.reviewRuleOffer(_ruleWord(p, f), _label(to)), style: Theme.of(c).textTheme.titleSmall),
              const SizedBox(height: 8),
              if (problem != null)
                Text(problem, key: const ValueKey('rule_problem'), style: TextStyle(color: Theme.of(c).colorScheme.error))
              else ...[
                // the rule in the app's words, from its fields (never the core's Japanese explanation)
                if (p['rule'] is Map)
                  Text(ruleRecordSentence(l, (p['rule'] as Map).cast<String, Object?>(), _label, withPast: past),
                      key: const ValueKey('rule_explanation')),
                const SizedBox(height: 4),
                if (wc.isEmpty)
                  Text(l.reviewRulePastNone, key: const ValueKey('rule_past_none'), style: small)
                else
                  // pass15c: would_change is exactly what will change (the exact number, not "up to")
                  CheckboxListTile(
                    key: const ValueKey('rule_past'),
                    contentPadding: EdgeInsets.zero,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: Text(l.reviewRulePast(wc.length)),
                    subtitle: Text(l.reviewRulePastHint),
                    value: past,
                    onChanged: asking ? null : (v) => set(() => past = v ?? false),
                  ),
                // what stays as it is (would_skip per kind), also when nothing changes
                for (final t in ruleStaysTexts(l, ruleStaysOf(p)))
                  Padding(padding: const EdgeInsets.only(top: 2), child: Text(t, key: ValueKey('rule_stays_$t'), style: small)),
              ],
              if (shop.isNotEmpty)
                CheckboxListTile(
                  key: const ValueKey('rule_only_shop'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(l.reviewRuleOnlyAt(shop)),
                  value: onlyShop,
                  onChanged: asking ? null : (v) => limit(v ?? false),
                ),
              if (asking) const LinearProgressIndicator(),
            ]),
          ),
          actions: [
            TextButton(key: const ValueKey('rule_cancel'), onPressed: () => Navigator.of(c).pop(false), child: Text(l.shellCancel)),
            if (problem == null)
              FilledButton(
                  key: const ValueKey('rule_confirm'), onPressed: asking ? null : () => Navigator.of(c).pop(true), child: Text(l.reviewRuleConfirm)),
          ],
        );
      }),
    );
    if (ok != true || !mounted || _ruleProblem(l, p) != null) return;
    final messenger = ScaffoldMessenger.of(context);
    final services = context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier;
    try {
      final r = await store.confirmItemRule(p, DateTime.now(), applyToPast: past);
      final n = (r['past_purchases_changed'] as num?)?.toInt() ?? 0;
      final left = ruleLeftTexts(l, leftByOriginOf(r['past_purchases_left_by_origin']), total: (r['past_purchases_left_as_filed'] as num?)?.toInt() ?? 0);
      services?.bookChanged();
      if (mounted) {
        setState(() {
          _ruleItem = null;
          _ruleProposal = null;
        });
      }
      messenger.showSnackBar(SnackBar(
          key: const ValueKey('rule_saved'),
          content: Text([n > 0 ? l.reviewRuleSavedPast(n) : l.reviewRuleSaved(_ruleWord(p, f), _label(to)), ...left].join('\n'))));
    } catch (e) {
      messenger.showSnackBar(SnackBar(key: const ValueKey('rule_failed'), content: Text(failText(l, e, l.reviewRuleFailed))));
    }
  }

  /// Removes [fs] from the list as ONE removal (one Undo; the previous removal becomes final). [via]: item
  /// (its delete button) | marked (the confirmed "Remove N marked items…"). The total is never touched.
  void _removeItems(List<_ItemFields> fs, String via) {
    for (final (_, f) in _lastRemoval ?? const <(int, _ItemFields)>[]) {
      f.dispose();
    }
    final removed = [for (final f in fs) if (items.contains(f)) (items.indexOf(f), f)]..sort((a, b) => a.$1.compareTo(b.$1));
    for (final (_, f) in removed) {
      final s = _suspectOf(f);
      if (f.origIndex != null) {
        _removals[f] = {
          'index': f.origIndex,
          'name': f.name.text.trim(),
          'amount': parseYen(f.amount.text),
          'suspect': s?.suspect ?? false,
          'reasons': s?.reasons ?? const <String>[],
          'via': via,
        };
      }
      for (final c in [f.amount, f.tax]) {
        watchers.remove(c)?.dispose();
        errors.remove(c);
      }
      items.remove(f);
      if (_ruleItem == f) {
        _ruleItem = null;
        _ruleProposal = null;
        _ruleGen++;
      }
    }
    setState(() => _lastRemoval = removed.isEmpty ? null : removed);
    _replan();
    _checkSuspects();
  }

  /// Undo of the last removal: every item of it back in its place.
  void _undoRemoval() {
    final r = _lastRemoval;
    if (r == null) return;
    setState(() {
      for (final (pos, f) in r) {
        items.insert(pos.clamp(0, items.length), f);
        _watch(f.amount);
        _watch(f.tax);
        _removals.remove(f);
      }
      _lastRemoval = null;
    });
    _replan();
    _checkSuspects();
  }

  /// final.json / meta.json `item_removals` (the model's items the user removed), by the answer's index.
  Map<String, Object?> get _removalRecord => _removals.isEmpty
      ? const {}
      : {'item_removals': [..._removals.values]..sort((a, b) => (a['index'] as int).compareTo(b['index'] as int))};

  @override
  void dispose() {
    for (final w in watchers.values) {
      w.dispose();
    }
    for (final c in [merchant, date, total, registration]) {
      c.dispose();
    }
    for (final f in [...items, for (final (_, f) in _lastRemoval ?? const <(int, _ItemFields)>[]) f]) {
      f.dispose();
    }
    selection.removeListener(_selected);
    selection.dispose();
    _rev.dispose();
    super.dispose();
  }

  /// Parse + normalise one field. Never called while it is composing (on save, or when composing ends).
  /// Returns false if the field is invalid (the error is shown on it).
  bool _settle(TextEditingController c, {bool rebuild = true}) {
    if (isComposing(c.value)) return true; // the save path checks this separately
    final l = AppLocalizations.of(context)!;
    final t = c.text.trim();
    String? norm, err;
    final isItemAmount = items.any((f) => f.amount == c), isTax = items.any((f) => f.tax == c);
    if (c == total) {
      final v = parseYen(t);
      v == null ? err = l.correctionErrWholeYen : norm = '$v';
    } else if (c == date) {
      final v = parseIsoDate(t);
      v == null ? err = l.correctionErrDate : norm = v;
    } else if (c == registration) {
      if (t.isEmpty) {
        norm = '';
      } else {
        final v = parseRegistration(t);
        v == null ? err = l.correctionErrRegistration : norm = v;
      }
    } else if (isItemAmount || isTax) {
      if (t.isEmpty) {
        norm = '';
      } else {
        final v = isTax ? parseTaxRate(t) : parseYen(t);
        v == null ? err = isTax ? l.correctionErrPercent : l.correctionErrYen : norm = '$v';
      }
    } else {
      return true;
    }
    if (norm != null && norm != c.text) {
      c.value = TextEditingValue(text: norm, selection: TextSelection.collapsed(offset: norm.length));
    }
    if (err == null) {
      errors.remove(c);
    } else {
      errors[c] = err;
    }
    if (rebuild && mounted) setState(() {});
    if (rebuild && err == null && (c == total || isItemAmount || isTax) && _itemsDiffer) _replan();
    if (rebuild && err == null && (c == total || isItemAmount)) _checkSuspects();
    return err == null;
  }

  /// All fields valid -> the confirmed receipt, else null (errors shown).
  ConfirmedReceipt? validate() {
    final l = AppLocalizations.of(context)!;
    var ok = true;
    final composing = [merchant, date, total, registration, for (final f in items) ...[f.name, f.amount, f.tax]]
        .where((c) => isComposing(c.value));
    if (composing.isNotEmpty) {
      for (final c in composing) {
        errors[c] = l.correctionErrComposing;
      }
      ok = false;
    }
    for (final c in [date, total, registration, for (final f in items) ...[f.amount, f.tax]]) {
      if (!isComposing(c.value)) ok = _settle(c, rebuild: false) && ok;
    }
    if (merchant.text.trim().isEmpty) {
      errors[merchant] = l.correctionErrRequired;
      ok = false;
    } else if (!isComposing(merchant.value)) {
      errors.remove(merchant);
    }
    setState(() {});
    if (!ok) return null;
    return ConfirmedReceipt(
      merchant: merchant.text.trim(),
      date: date.text,
      total: parseYen(total.text)!,
      registrationNumber: registration.text.isEmpty ? null : registration.text,
      items: [
        for (final f in items)
          if (f.name.text.trim().isNotEmpty || f.amount.text.isNotEmpty)
            {
              'name': f.name.text.trim(),
              'amount': f.amount.text.isEmpty ? null : parseYen(f.amount.text),
              'tax_rate': f.tax.text.isEmpty ? null : int.parse(f.tax.text),
            }
      ],
      category: category,
      paymentMethod: paymentMethod,
    );
  }

  LedgerApi? get _ledger => widget.ledger ?? (widget.useBookStore ? BookStore.current : null);

  /// final.json of the scan (developer data set). Never throws: the book is the record, and a failed
  /// final.json (a full disk) must not leave the save half done on screen (spinner stuck, no answer).
  Future<void> _write(Map<String, Object?> doc) async {
    try {
      await (widget.writeFinal ?? (it, d) => writeFinalToDataset(it, d))(widget.item, doc);
    } catch (e) {
      debugPrint('POC final.json not written: $e');
    }
  }

  List<String> get _ocrLines => widget.item.ocrLines;

  Future<void> save() async {
    if (saving) return;
    final l = AppLocalizations.of(context)!;
    final services = context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier;
    final start = services?.bookStart;
    final startText = _date(start);
    var r = validate();
    if (r == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.correctionFixFields)));
      return;
    }
    setState(() => saving = true);
    final now = DateTime.now();
    Map<String, Object?> storeResult = {};
    String? eventId;
    final ledger = _ledger;
    // items with different categories: the core splits the receipt in the same event (the preview shown)
    final itemCats = _itemsDiffer ? _itemCategories : const <Map<String, Object?>>[];
    final confirmed = r;
    final removals = _removalRecord;
    Future<void> writeFinal() =>
        _write({...finalJson(r: confirmed, original: original, confirmedAt: now, storeResult: storeResult, eventId: eventId), ...removals});
    if (ledger == null) {
      storeResult = {'error': 'store not open', 'detail': BookStore.status};
      await writeFinal();
      await _tell(l.correctionNotSavedTitle, l.correctionNotSavedBody(plainReason(l, BookStore.status)));
    } else {
      final store = _store ?? ReceiptStore(ledger: ledger, op: (_) async => throw StateError('no store ops'));
      final it = widget.item;
      final sha = await imageShaOf(it.imagePath, it.datasetDir);
      // the book's photo home (photos/<file_sha256>): kept after the book took the receipt, when the setting is on
      final photos = switch (services) { final BookPhotoServices p => p, _ => null };
      final keepPhoto = photos != null && photos.keepPhotos && sha != null && photoSource(it.imagePath, it.datasetDir) != null;
      // the book write and the "To review" clearing run to completion together (the subscription lock waits)
      final o = await saveGuard.run(() async {
       final o = await saveReceipt(
        store: store,
        r: confirmed,
        original: original,
        ocrLines: _ocrLines,
        imageSha: sha,
        now: now,
        writeFinal: _write,
        extras: receiptExtras(it.result),
        itemCategories: itemCats,
        extra: removals,
        artifact: receiptArtifact(it.ocr, scanDate: it.scanDate, photoKept: keepPhoto),
       );
       if (!o.storeResult.containsKey('error')) await widget.onSaved?.call(o.storeResult);
       return o;
      });
      storeResult = o.storeResult;
      eventId = o.eventId;
      if (keepPhoto && o.stored) unawaited(photos.keepSavedPhoto(imagePath: it.imagePath, datasetDir: it.datasetDir, sha: sha, artifactId: o.eventId)); // in the background
      if (!storeResult.containsKey('error')) services?.bookChanged(); // Book and Summary reload
      final outcome = storeResult['outcome'];
      if (storeResult.containsKey('error')) {
        final err = storeResult['error'];
        logRaw('receipt save', err);
        await _tell(l.correctionSaveFailedTitle, plainFailure(l, err));
      } else if (o.counted) {
        // every scan counts at once (the core's default, pass15); duplicates are resolved in Book > Find duplicates
        final note = '${start != null && confirmed.date.compareTo(start) < 0 ? '\n\n${l.resultBeforeBookStart(startText)}' : ''}'
            '${storeResult['split_refused'] != null ? '\n\n${l.reviewSplitRefused}' : ''}';
        await _tell(l.correctionSavedTitle, '${l.correctionSavedBody(confirmed.merchant, yen(confirmed.total), _date(confirmed.date))}$note');
      } else {
        // an outcome this app does not know: the document goes to final.json and the log, the user gets plain words
        logRaw('receipt save outcome', storeResult);
        await _tell(l.correctionSaveFailedTitle, plainFailure(l, CoreAnswerError('outcome $outcome')));
      }
    }
    // the views may have closed meanwhile (a subscription lapse): never pop a page that is no longer this one
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? true)) Navigator.of(context).pop(storeResult);
  }

  Future<void> discard() async {
    await _write({'discarded': true});
    if (mounted) Navigator.of(context).pop(const {'discarded': true});
  }

  Future<void> _tell(String title, String body) => showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: Text(body),
          actions: [TextButton(key: const ValueKey('ok'), onPressed: () => Navigator.of(c).pop(), child: Text(AppLocalizations.of(c)!.shellOk))],
        ),
      );


  /// The other text reader's date when the date guard says the two readers disagree (`alt_date`), else null.
  String? get _altDate {
    final r = widget.item.result ?? const <String, Object?>{};
    final alt = r['alt_date'];
    return alt is String && parseIsoDate(alt) != null && dateReasonCodes(r.cast<String, Object?>()).contains('engines_disagree') ? alt : null;
  }

  String _date(String? iso) => iso == null ? '' : localDate(context, iso);

  /// The items of [rm] still on the list (indexes are into [_suspectsKept]).
  List<_ItemFields> _marked(SuspectRemoval rm) => [
        for (final i in rm.remove)
          if (i >= 0 && i < _suspectsKept.length && items.contains(_suspectsKept[i])) _suspectsKept[i]
      ];

  /// "Remove N marked items…": a sheet lists each item (name, amount) and the items' sum before -> after
  /// against the printed figure; only Confirm removes them (one Undo brings all back).
  Future<void> _confirmRemoveMarked(SuspectRemoval rm) async {
    final l = AppLocalizations.of(context)!;
    final fs = _marked(rm), s = suspects;
    if (fs.isEmpty || s == null) return;
    final target = s.targets[rm.holds] ?? rm.sum;
    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (c) {
        final theme = Theme.of(c);
        return SafeArea(
          child: ConstrainedBox(
            key: const ValueKey('remove_marked_sheet'),
            constraints: BoxConstraints(maxHeight: MediaQuery.of(c).size.height * 0.8),
            child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(16, 16, 16, 8), children: [
              Text(l.reviewRemoveMarkedTitle, style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(l.reviewRemoveMarkedBody, style: theme.textTheme.bodySmall),
              for (final (k, f) in fs.indexed)
                ListTile(
                  key: ValueKey('rm_item_$k'),
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  title: Text(f.name.text.trim().isEmpty ? '—' : f.name.text.trim()),
                  subtitle: Text([for (final r in _suspectOf(f)?.reasons ?? const <String>[]) suspectReasonSentence(l, r, _suspectOf(f)!, s)].join(' ')),
                  trailing: Text(yen(parseYen(f.amount.text) ?? 0), style: amountStyle(c, base: theme.textTheme.bodyLarge)),
                ),
              const Divider(),
              Text(l.reviewRemoveMarkedSum(yen(s.sum), yen(rm.sum)), key: const ValueKey('rm_sum'), style: amountStyle(c, base: theme.textTheme.titleSmall)),
              Text('${rm.holds}'.startsWith('total') ? l.reviewRemoveMarkedTotal(yen(target)) : l.reviewRemoveMarkedSubtotal(yen(target)),
                  key: const ValueKey('rm_target'), style: amountStyle(c, base: theme.textTheme.bodyMedium)),
              const SizedBox(height: 12),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                TextButton(key: const ValueKey('rm_cancel'), onPressed: () => Navigator.of(c).pop(false), child: Text(l.shellCancel)),
                const SizedBox(width: 8),
                FilledButton(key: const ValueKey('rm_confirm'), onPressed: () => Navigator.of(c).pop(true), child: Text(l.reviewRemoveMarkedConfirm(fs.length))),
              ]),
            ]),
          ),
        );
      },
    );
    if (ok == true && mounted) _removeItems(fs, 'marked');
  }

  /// The kept photo: the scan folder's `original.*` (removed when "Keep receipt photos" is off or the photo
  /// was deleted: then there is none, the picked file is not shown in its place); without a scan folder, the
  /// picked file while it still exists. Null: the receipt is shown drawn from the read text only.
  File? get _photo {
    final d = widget.item.datasetDir;
    if (d != null) return photoOf(d);
    final f = File(widget.item.imagePath);
    return f.existsSync() ? f : null;
  }

  /// "Delete photo" under the photo: a confirm, then only the image file goes (the scan stays).
  Future<void> _deletePhoto() async {
    final l = AppLocalizations.of(context)!;
    final dir = widget.item.datasetDir;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(l.receiptDeletePhotoTitle),
        content: Text(l.receiptDeletePhotoBody),
        actions: [
          TextButton(key: const ValueKey('photo_delete_cancel'), onPressed: () => Navigator.pop(c, false), child: Text(l.shellCancel)),
          TextButton(key: const ValueKey('photo_delete_confirm'), onPressed: () => Navigator.pop(c, true), child: Text(l.receiptDeletePhoto)),
        ],
      ),
    );
    if (ok != true || dir == null || !mounted) return;
    final app = context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier;
    if (app case final PhotoServices p) {
      await p.removePhotoOf(dir);
    } else {
      await removePhoto(dir);
    }
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l.receiptPhotoDeleted)));
  }

  // ---- the record (design A: read first, tap to edit) -------------------------------------------------------

  /// The problem field of [line] ('shop' | 'date' | 'total' | 'registration'), else null.
  static ReviewField? _fieldOf(Object line) => switch (line) {
        'shop' => ReviewField.shop,
        'date' => ReviewField.date,
        'total' => ReviewField.total,
        'registration' => ReviewField.registration,
        _ => null,
      };

  TextEditingController? _controllerOf(Object line) => switch (line) {
        'shop' => merchant,
        'date' => date,
        'total' => total,
        'registration' => registration,
        _ => null,
      };

  /// The core (or a missing value) points at [line]; an item when the core marked it questionable. Independent
  /// of the user's answers ([_flagged] is the shown flag).
  bool _problemAt(Object line) {
    if (line is _ItemFields) return _suspectOf(line)?.suspect ?? false;
    final f = _fieldOf(line);
    return f != null && flagged.contains(f);
  }

  /// A validation error on one of [line]'s fields.
  String? _errorAt(Object line) {
    if (line is _ItemFields) return errors[line.amount] ?? errors[line.tax];
    final c = _controllerOf(line);
    return c == null ? null : errors[c];
  }

  /// The line is shown flagged (blue "?"): a problem the user has not answered yet, or an error.
  bool _flagged(Object line) => _errorAt(line) != null || (_problemAt(line) && !_touched.contains(line));

  /// The flagged lines in screen order (answered ones too: Previous / Next stay stable).
  List<Object> get _flagLines => [
        for (final l in const ['shop', 'date', 'total']) if (_problemAt(l)) l,
        for (final f in items) if (_problemAt(f)) f,
        if (_problemAt('registration')) 'registration',
      ];

  /// The line the banner's button opens: the first unanswered flagged line, else the first flagged line, else
  /// (the items do not add up and no item is marked) the first item.
  Object? get _firstFlag {
    final ls = _flagLines;
    final open = ls.where((l) => !_touched.contains(l)).firstOrNull ?? ls.firstOrNull;
    if (open != null) return open;
    if (flagged.contains(ReviewField.items) && items.isNotEmpty) return items.first;
    return null;
  }

  void _touch(Object line) {
    if (_touched.contains(line)) return;
    setState(() => _touched.add(line));
  }

  String _itemTitle(_ItemFields f) => f.name.text.trim().isEmpty ? '—' : f.name.text.trim();

  /// The sentences of the problems pointing at [line] (the item's own reasons for an item).
  List<String> _reasonsAt(AppLocalizations l, Object line) {
    if (line is _ItemFields) {
      final s = _suspectOf(line), all = suspects;
      if (s == null || all == null || !s.suspect) return const [];
      return [for (final r in s.reasons) suspectReasonSentence(l, r, s, all)];
    }
    final f = _fieldOf(line);
    return [for (final p in problems) if (p.field == f) p.sentence];
  }

  /// The "Checked" block: only facts the core returned. First the core's checks a person checks on a receipt
  /// (`check.checks`, [kPersonChecks], the fixed wording; a line is left out when its thing is not printed: no tax
  /// lines read, no registration number), then the core's item_suspects facts (pass15f [coreCheckedFacts]: prices on
  /// their item's line from the per-item `confirmed`, the second reading's verdict, several printed dates). Nothing
  /// is worked out here.
  List<CheckedFact> _checkedFacts(AppLocalizations l) {
    final r = widget.item.result ?? const <String, Object?>{};
    final checks = (((r['check'] as Map?) ?? const {})['checks'] as Map?) ?? const {};
    final out = <CheckedFact>[
      for (final name in kPersonChecks)
        if (checks[name] case final bool ok)
          if (!(name == 'tax_consistent' && _taxLines(l).isEmpty) && !(name == 'registration_format' && registration.text.trim().isEmpty))
            CheckedFact(checkLine(l, name, ok), ok: ok, key: name),
    ];
    if (_facts case final f?) out.addAll(coreCheckedFacts(l, f));
    return out;
  }

  /// The banner: green / blue (naming the thing) / the fill-in note.
  Widget _banner(AppLocalizations l) {
    final r = widget.item.result ?? const <String, Object?>{};
    final first = _firstFlag;
    final action = first == null ? null : _checkLabel(l, first);
    final body = <String>{for (final p in problems) p.sentence}.join('\n');
    if (r['no_ai'] == true) {
      return RecordBanner(
        key: ValueKey(r['too_long'] == true ? 'decision_too_long' : 'decision_no_ai'),
        kind: BannerKind.fill,
        // too long to read fully (the model's answer was cut, or did not fit): said plainly; the code fill prefilled it
        title: r['too_long'] == true ? l.reviewTooLong : l.recordFillIn,
        body: [for (final p in problems.where((p) => p.dateGuard)) p.sentence].join('\n').nullIfEmpty,
        action: action,
        onAction: first == null ? null : () => _openLine(first),
      );
    }
    if (problems.isEmpty) {
      final facts = _checkedFacts(l);
      final open = _checkedOpen ?? false;
      return RecordBanner(
        kind: BannerKind.ok,
        title: l.reviewLooksRight,
        body: l.recordNothingToCheck,
        open: facts.isEmpty ? null : open,
        onTap: facts.isEmpty ? null : () => setState(() => _checkedOpen = !open),
      );
    }
    final marked = suspects?.items.where((i) => i.suspect).length ?? 0;
    final title = switch (focus) {
      ReviewField.date => l.recordBannerDate,
      ReviewField.total => l.recordBannerTotal,
      ReviewField.shop => l.recordBannerShop,
      ReviewField.registration => l.recordBannerRegistration,
      ReviewField.items when marked > 0 => l.recordBannerItems(marked),
      _ => l.recordBannerItemsAll,
    };
    // the items' case: the core's sum against the printed figure says it best ("¥11,820; the receipt says ¥10,668")
    final s = suspects, target = suspects?.targets['total'] ?? suspects?.targets.values.firstOrNull;
    final itemsBody = focus == ReviewField.items && s != null && !s.sumHolds && target != null ? l.recordSumOff(yen(s.sum), yen(target)) : null;
    final rest = <String>{for (final p in problems) if (itemsBody == null || p.code != _sumCheck) p.sentence};
    return RecordBanner(
        kind: BannerKind.check,
        title: title,
        body: [?itemsBody, ...rest].join('\n').nullIfEmpty ?? body,
        action: action,
        onAction: first == null ? null : () => _openLine(first));
  }

  String _checkLabel(AppLocalizations l, Object line) => switch (line) {
        final _ItemFields f when _problemAt(f) => l.recordCheckItem(_itemTitle(f)),
        _ItemFields _ => l.recordCheckItems,
        'shop' when merchant.text.trim().isEmpty => l.recordFillShop,
        'shop' => l.recordCheckShop,
        'date' => l.recordCheckDate,
        'total' => l.recordCheckTotal,
        _ => l.recordCheckRegistration,
      };

  // ---- the line editor ------------------------------------------------------------------------------------

  /// Opens [line]'s editor (a pushed full-screen page; Previous / Next move inside it).
  Future<void> _openLine(Object line) async {
    if (saving) return;
    if (line is _ItemFields && items.contains(line)) selection.select(ReceiptTarget.item(items.indexOf(line)));
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => _EditorHost(page: this, first: line)));
    if (mounted) setState(() {});
  }

  /// The lines Previous / Next walk: the flagged ones, when [line] is one of them (none for any other line).
  List<Object> _walkOf(Object line) {
    final f = _flagLines;
    return f.contains(line) ? f : const [];
  }

  /// An item's tax rate as a choice (8% / 10% / none), not a free number: it writes the item's tax controller
  /// ('8', '10' or empty). A rate read otherwise (e.g. 5) shows no segment selected until one is chosen.
  Widget _taxRate(_ItemFields f, int n, AppLocalizations l) {
    final cur = f.tax.text.trim();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      Text(l.reviewTax, style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: 4),
      SegmentedButton<String>(
        key: ValueKey('item_tax_$n'),
        emptySelectionAllowed: true,
        showSelectedIcon: false,
        style: SegmentedButton.styleFrom(minimumSize: const Size(56, kEditorTap)),
        segments: [
          ButtonSegment(value: '8', label: Text('8%', key: ValueKey('item_tax_${n}_8'))),
          ButtonSegment(value: '10', label: Text('10%', key: ValueKey('item_tax_${n}_10'))),
          ButtonSegment(value: '', label: Text(l.recordRateNone, key: ValueKey('item_tax_${n}_none'))),
        ],
        selected: {if (const {'8', '10', ''}.contains(cur)) cur},
        onSelectionChanged: saving
            ? null
            : (v) {
                if (v.isEmpty) return;
                setState(() {
                  f.tax.text = v.first;
                  _touch(f);
                  errors.remove(f.tax);
                });
                if (_itemsDiffer) _replan();
              },
      ),
    ]);
  }

  /// A field of an editor: a flagged-free large field; an amount in [AmountFit] (full width, never cut).
  Widget _editField(Object line, TextEditingController c, String? label, String key,
      {TextInputType? keyboard, TextStyle? style, bool amount = false, bool autofocus = false, FocusNode? focusNode, String? hint}) {
    TextField f(List<TextInputFormatter>? formatters) => TextField(
      key: ValueKey(key),
      controller: c,
      focusNode: focusNode,
      keyboardType: keyboard,
      inputFormatters: formatters,
      autofocus: autofocus,
      textAlign: amount ? TextAlign.right : TextAlign.start,
      style: style,
      decoration: InputDecoration(labelText: label, hintText: hint, errorText: errors[c], border: const OutlineInputBorder()),
      // IME rule: nothing happens while composing; afterwards only a stale error is cleared.
      onChanged: (_) {
        if (isComposing(c.value)) return;
        _touch(line);
        if (errors.containsKey(c)) setState(() => errors.remove(c));
        // the split preview follows the amounts (the core's dry run; only once items differ)
        if (_itemsDiffer && (c == total || items.any((f) => f.amount == c || f.tax == c))) _replan();
      },
    );
    // amounts group while typing (1,280); read them with parseYen
    return amount
        ? AmountFit(controller: c, style: style, fill: true, child: f([AmountFit.formatter(signed: true)]))
        : f(null);
  }

  /// [line]'s editor page (rebuilt on every change of this state).
  Widget _editor(BuildContext context, Object line, {VoidCallback? onPrevious, VoidCallback? onNext, required VoidCallback onDone}) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final reasons = _reasonsAt(l, line);
    final photo = _photo, layout = _layout;
    Widget? crop(Set<int> price, Set<int> name) =>
        layout == null || {...price, ...name}.isEmpty ? null : ReceiptCrop(layout: layout, photo: photo, price: price, name: name);
    if (line is _ItemFields) {
      final f = line;
      final n = items.indexOf(f);
      final (price, name) = _marks.highlightOf(ReceiptTarget.item(n));
      final big = amountStyle(context, base: theme.textTheme.headlineSmall);
      return LineEditorPage(
        title: l.recordItemOf(items.length, n + 1),
        crop: crop(price, name),
        reasons: reasons,
        choices: _itemChoices(l, f),
        onPrevious: onPrevious,
        onNext: onNext,
        onDone: onDone,
        fields: [
          _editField(f, f.name, l.correctionItemName, 'item_name_$n'),
          kEditorGap,
          _editField(f, f.amount, l.recordPrice, 'item_amount_$n',
              amount: true, style: big, keyboard: const TextInputType.numberWithOptions(signed: true), focusNode: f.amountFocus),
          kEditorGap,
          Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            _taxRate(f, n, l),
            RecordChip(key: ValueKey('item_cat_$n'), label: _label(_catOf(f)), onTap: saving ? null : () => _pickItemCategory(f)),
          ]),
          // "this item -> that category next time": only for the item changed last
          if (f == _ruleItem && _ruleProposal != null && _catOf(f) == _ruleTo)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: ValueKey('item_rule_$n'),
                style: TextButton.styleFrom(minimumSize: const Size(0, kRecordTap)),
                onPressed: saving ? null : () => _confirmRule(f),
                icon: const Icon(Icons.rule, size: 18),
                label: Text(l.reviewRuleOffer(_ruleWord(_ruleProposal!, f), _label(_catOf(f)))),
              ),
            ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton.icon(
              key: ValueKey('item_delete_$n'),
              style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error, minimumSize: const Size(0, kRecordTap)),
              onPressed: saving
                  ? null
                  : () {
                      onDone();
                      _removeItems([f], 'item');
                    },
              icon: const Icon(Icons.delete_outline),
              label: Text(l.reviewItemDelete),
            ),
          ),
        ],
      );
    }
    switch (line) {
      case 'date':
        final lineOf = _dateLine;
        final dateChoices = _dateChoices(l);
        return LineEditorPage(
          title: l.recordDate,
          // with choices, each printed date's crop sits inside its own card (two options, read as two)
          crop: lineOf == null || dateChoices.isNotEmpty ? null : crop({lineOf}, const {}),
          reasons: reasons,
          choices: [
            for (final (iso, sub, ln) in dateChoices)
              ChoiceCard(
                key: ValueKey(iso == _altDate ? 'use_alt_date' : 'date_choice_$iso'),
                media: ln != null && layout != null ? ReceiptCrop(layout: layout, photo: photo, price: {ln}, maxHeight: 72) : null,
                title: localDate(context, iso),
                subtitle: sub,
                // nothing is chosen until the user taps a card (or types): the flag stays till then
                selected: _touched.contains('date') && date.text == iso,
                onTap: () => setState(() {
                  date.text = iso;
                  errors.remove(date);
                  _touched.add('date');
                }),
              ),
          ],
          onPrevious: onPrevious,
          onNext: onNext,
          onDone: onDone,
          fields: [
            // another date: the calendar is the main control, the typed field under it
            Text(l.recordOtherDate, style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            FilledButton.tonalIcon(
              key: const ValueKey('date_calendar'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
              onPressed: () => _pickDate(),
              icon: const Icon(Icons.calendar_month),
              label: Text(l.recordCalendar),
            ),
            kEditorGap,
            _editField('date', date, null, 'date',
                hint: 'YYYY-MM-DD', keyboard: TextInputType.datetime, style: amountStyle(context, base: theme.textTheme.titleLarge)),
          ],
        );
      case 'category':
        return LineEditorPage(
          title: l.correctionCategory,
          onDone: onDone,
          choices: [
            for (final (id, label) in _shownCategories)
              ChoiceCard(
                key: ValueKey('cat_choice_$id'),
                title: label,
                selected: _touched.contains('category') && id == category,
                onTap: () {
                  _touched.add('category');
                  if (id != category) _setMain(id);
                  onDone();
                },
              ),
          ],
        );
      default:
        final c = _controllerOf(line)!;
        final (label, key) = switch (line) {
          'shop' => (l.correctionMerchant, 'merchant'),
          'total' => (l.correctionTotal, 'total'),
          _ => (l.correctionRegistration, 'registration'),
        };
        final isTotal = line == 'total';
        return LineEditorPage(
          title: switch (line) { 'shop' => l.correctionMerchant, 'total' => l.recordTotal, _ => l.recordRegistration },
          reasons: reasons,
          onPrevious: onPrevious,
          onNext: onNext,
          onDone: onDone,
          fields: [
            _editField(line, c, label, key,
                amount: isTotal,
                autofocus: c.text.isEmpty,
                keyboard: isTotal ? const TextInputType.numberWithOptions(signed: true) : null,
                style: isTotal ? amountStyle(context, base: theme.textTheme.headlineSmall) : theme.textTheme.titleLarge),
          ],
        );
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final cur = DateTime.tryParse(date.text) ?? now;
    final d = await showDatePicker(context: context, initialDate: cur, firstDate: DateTime(2000), lastDate: DateTime(now.year + 1, 12, 31));
    if (d == null || !mounted) return;
    final iso = '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    setState(() {
      date.text = iso;
      errors.remove(date);
      _touched.add('date');
    });
  }

  /// The dates the core offers, each with its role: the date resolution's candidates (the printed text of
  /// their line), the other reading's date (`alt_date`), and the current value when it is none of them.
  List<(String, String?, int?)> _dateChoices(AppLocalizations l) {
    final r = widget.item.result ?? const <String, Object?>{};
    final res = ((r['date'] as Map?)?['resolution'] as Map?) ?? const {};
    final out = <(String, String?, int?)>[];
    final seen = <String>{};
    for (final c in (res['candidates'] as List?) ?? const []) {
      if (c is! Map || c['iso'] is! String || parseIsoDate(c['iso'] as String) == null || !seen.add(c['iso'] as String)) continue;
      final ln = c['line'] is int ? c['line'] as int : null;
      final text = ln == null ? null : _layout?.line(ln)?.text;
      out.add((c['iso'] as String, text == null ? null : l.recordDatePrinted(text), ln));
    }
    if (_altDate case final alt? when seen.add(alt)) out.add((alt, l.recordDateOtherReading, null));
    // a choice is only offered when there is more than one date to choose from
    if (out.isEmpty) return const [];
    final cur = parseIsoDate(date.text);
    if (cur != null && seen.add(cur)) out.insert(0, (cur, l.recordDateNow, null));
    return out.length < 2 ? const [] : out;
  }

  /// An item's suggested answers, kept from the first time the core marked it (so a choice stays visible
  /// after the core re-checks): the price that makes the items add up to the printed figure (only when the core
  /// marked this one item and gave the figure), and the price as read.
  final _choiceBase = <_ItemFields, (int fix, int asRead, int target, int diff, int count)>{};

  List<Widget> _itemChoices(AppLocalizations l, _ItemFields f) {
    final s = suspects, si = _suspectOf(f);
    if (!_choiceBase.containsKey(f) && s != null && si != null && si.suspect && !s.sumHolds && si.amount != null) {
      final target = s.targets['total'] ?? s.targets.values.firstOrNull;
      final marked = s.items.where((i) => i.suspect).length;
      final read = si.amount!.toInt();
      if (target != null && marked == 1) {
        final fix = target - (s.sum - read);
        if (fix > 0 && fix != read) _choiceBase[f] = (fix, read, target, s.sum - target, s.items.length);
      }
    }
    final b = _choiceBase[f];
    if (b == null) return const [];
    final n = items.indexOf(f);
    final cur = parseYen(f.amount.text);
    void use(int v) => setState(() {
          f.amount.text = AmountFit.group(v);
          errors.remove(f.amount);
          _touched.add(f);
          _settle(f.amount);
        });
    return [
      ChoiceCard(
        key: ValueKey('item_choice_fix_$n'),
        title: l.recordChoiceFixes(yen(b.$1), b.$5, yen(b.$3)),
        selected: cur == b.$1 && _touched.contains(f),
        onTap: () => use(b.$1),
      ),
      ChoiceCard(
        key: ValueKey('item_choice_read_$n'),
        title: b.$4 >= 0 ? l.recordChoiceOver(yen(b.$2), yen(b.$4)) : l.recordChoiceUnder(yen(b.$2), yen(-b.$4)),
        selected: cur == b.$2 && _touched.contains(f),
        onTap: () => use(b.$2),
      ),
    ];
  }

  // ---- sheets ---------------------------------------------------------------------------------------------

  Future<void> _more() async {
    final l = AppLocalizations.of(context)!;
    final taxLines = _taxLines(l);
    final payLabel = _shownPayments.firstWhere((p) => p.$1 == paymentMethod, orElse: () => (paymentMethod, paymentMethod)).$2;
    await showRecordSheet<void>(context, key: const ValueKey('more_sheet'), children: (c) => [
          SheetRow(key: const ValueKey('more_payment'), label: l.correctionPayment, value: payLabel, onTap: () {
            Navigator.of(c).pop();
            _payment();
          }),
          SheetRow(key: const ValueKey('more_tax'), label: l.reviewTax, value: taxLines.firstOrNull ?? '—', onTap: () {
            Navigator.of(c).pop();
            _tax();
          }),
          SheetRow(key: const ValueKey('more_registration'), label: l.recordRegistration, value: registration.text.isEmpty ? '—' : registration.text, onTap: () {
            Navigator.of(c).pop();
            _openLine('registration');
          }),
          if (widget.onRetake != null)
            SheetRow(key: const ValueKey('retake'), label: l.recordRetakePhoto, icon: Icons.photo_camera_outlined, onTap: () {
              Navigator.of(c).pop();
              widget.onRetake!();
            }),
          // an unsaved scan: one Discard (Delete is the saved record's, in the Book)
          SheetRow(key: const ValueKey('discard'), label: l.recordDiscardScan, icon: Icons.delete_outline, onTap: () {
            Navigator.of(c).pop();
            discard();
          }),
        ]);
  }

  Future<void> _payment() async {
    final l = AppLocalizations.of(context)!;
    final v = await showRecordSheet<String>(context, key: const ValueKey('payment_sheet'), title: l.correctionPayment, children: (c) => [
          for (final (id, label) in _shownPayments)
            ListTile(
              key: ValueKey('pay_$id'),
              minTileHeight: kRecordTap + 4,
              title: Text(label),
              trailing: id == paymentMethod ? const Icon(Icons.check) : null,
              onTap: () => Navigator.of(c).pop(id),
            ),
        ]);
    if (v != null && mounted) setState(() => paymentMethod = v);
  }

  List<String> _taxLines(AppLocalizations l) {
    final rc = (widget.item.result?['receipt'] as Map?) ?? const {};
    return [
      for (final rate in const [8, 10])
        if (taxLine(l, rate, rc['subtotal_$rate'] is num ? rc['subtotal_$rate'] as num : null, rc['tax_$rate'] is num ? rc['tax_$rate'] as num : null)
            case final String line)
          line,
    ];
  }

  Future<void> _tax() async {
    final l = AppLocalizations.of(context)!;
    final lines = _taxLines(l);
    await showRecordSheet<void>(context, key: const ValueKey('tax_sheet'), title: l.reviewTax, children: (c) => [
          if (lines.isEmpty) ListTile(title: Text(l.recordTaxNone)),
          for (final t in lines) ListTile(title: Text(t, style: amountStyle(c, base: Theme.of(c).textTheme.bodyLarge))),
        ]);
  }

  // ---- build ----------------------------------------------------------------------------------------------

  /// The record's rows of item [f] (position [n]).
  Widget _itemRow(AppLocalizations l, _ItemFields f, int n) {
    final flag = _flagged(f);
    final src = _sourceOf[f];
    final err = _errorAt(f);
    return RecordRow(
      key: ValueKey('item_row_$n'),
      title: _itemTitle(f),
      note: err, // the reason is said once: in the banner, and on the line's editor
      amount: f.amount.text.isEmpty ? '—' : yen(parseYen(f.amount.text) ?? 0),
      flagged: flag,
      // a quiet marker only where the core did not find the price on the receipt
      quiet: !flag && src != null && src.amountLines == null ? l.recordNotFoundMark : null,
      onTap: saving ? null : () => _openLine(f),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = AppLocalizations.of(context)!;
    final developer = context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier?.developer;
    final bookStart = context.dependOnInheritedWidgetOfExactType<AppScope>()?.notifier?.bookStart;
    final beforeStart = bookStart != null && date.text.length == 10 && date.text.compareTo(bookStart) < 0;
    final small = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final facts = _checkedFacts(l);
    // collapsed by default in every state: one line, so the chips and the items stay on the first screen
    final checkedOpen = _checkedOpen ?? false;
    final grouped = _itemsDiffer && split != null && split!.parts.length > 1;
    final layout = _layout;
    final photo = _photo;
    final kept = _kept;
    final totalValue = parseYen(total.text);
    return Scaffold(
      appBar: AppBar(title: Text(l.reviewTitle)),
      // Save stays in reach however long the itemised list is (one tap to save); More holds the rare controls
      bottomNavigationBar: RecordBottomBar(onMore: saving ? null : _more, primary: l.correctionSave, onPrimary: saving ? null : save, busy: saving),
      body: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (layout != null)
          PhotoStrip(
            layout: layout,
            marks: _marks,
            selection: selection,
            photo: photo,
            // a strip of about a seventh of the screen (lower at large text), so the banner and the record keep
            // the first screen
            height: scale >= 1.6 ? 64 : (MediaQuery.sizeOf(context).height * 0.14 / (scale >= 1.2 ? 1.3 : 1)).clamp(64.0, 160.0),
            onDeletePhoto: photo != null && widget.item.datasetDir != null && !saving ? _deletePhoto : null,
          ),
        Expanded(
          child: ListView(
            key: const ValueKey('review_form'),
            // the list never hides its last rows under Save
            padding: const EdgeInsets.only(top: 12, bottom: 32),
            children: [
              if (widget.item.pausedDuringExtract)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(l.scanPausedNote, key: const ValueKey('paused_note'), style: theme.textTheme.bodySmall),
                ),
              Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 4), child: _banner(l)),
              if (facts.isNotEmpty && (problems.isNotEmpty || checkedOpen))
                CheckedBlock(
                    facts: facts,
                    open: checkedOpen,
                    others: problems.isNotEmpty,
                    onToggle: () => setState(() => _checkedOpen = !checkedOpen)),
              const SizedBox(height: 4),
              RecordRow(
                key: const ValueKey('line_shop'),
                title: merchant.text.trim().isEmpty ? l.recordShopEnter : merchant.text.trim(),
                note: _errorAt('shop'),
                titleStyle: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700),
                flagged: _flagged('shop'),
                divider: false,
                onTap: saving ? null : () => _openLine('shop'),
              ),
              RecordRow(
                key: const ValueKey('line_date'),
                title: parseIsoDate(date.text) == null ? l.recordDateEnter : localDate(context, date.text),
                note: _errorAt('date'),
                flagged: _flagged('date'),
                muted: true,
                divider: false,
                onTap: saving ? null : () => _openLine('date'),
              ),
              if (beforeStart)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: Text(l.resultBeforeBookStart(localDate(context, bookStart)),
                      key: const ValueKey('before_book_start'), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.tertiary)),
                ),
              RecordRow(
                key: const ValueKey('line_total'),
                title: totalValue == null ? l.recordTotalEnter : l.recordTotal,
                note: _errorAt('total'),
                amount: totalValue == null ? null : yen(totalValue),
                amountStyle: amountStyle(context, base: theme.textTheme.headlineMedium).copyWith(fontWeight: FontWeight.w700),
                flagged: _flagged('total'),
                muted: totalValue != null,
                divider: false,
                onTap: saving ? null : () => _openLine('total'),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                child: Wrap(spacing: 8, runSpacing: 8, children: [
                  RecordChip(
                    key: const ValueKey('category'),
                    label: grouped ? l.recordSplitChip(split!.parts.length) : _label(category),
                    onTap: saving ? null : () => _openLine('category'),
                  ),
                  RecordChip(
                    key: const ValueKey('payment'),
                    label: _shownPayments.firstWhere((p) => p.$1 == paymentMethod, orElse: () => (paymentMethod, paymentMethod)).$2,
                    onTap: saving ? null : _payment,
                  ),
                ]),
              ),
              if (grouped)
                Padding(
                  key: const ValueKey('split_preview'),
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                  child: Text(l.recordSplitSaved(split!.parts.length), style: small),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, children: [
                  Text(l.correctionItems(items.length), key: const ValueKey('items_title'), style: theme.textTheme.titleSmall),
                  Text(l.recordTapToChange, style: small),
                ]),
              ),
              // the core's remove_marked, only when removing every marked item makes the items add up: a visible
              // button that opens the confirm sheet (nothing is removed by this tap)
              if (suspects?.removeMarked case final rm? when rm.holds != null && _marked(rm).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      key: const ValueKey('remove_marked'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, kRecordTap)),
                      onPressed: saving ? null : () => _confirmRemoveMarked(rm),
                      icon: const Icon(Icons.playlist_remove),
                      label: Text(l.reviewRemoveMarked(_marked(rm).length)),
                    ),
                  ),
                ),
              if (grouped) ...[
                // a split: the items grouped by category, each group's amount the core's; the remainder its own row
                for (final p in split!.parts) ...[
                  Padding(
                    key: ValueKey('split_group_${p.category}'),
                    padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                    child: Row(children: [
                      Expanded(child: Text(_label(p.category), style: theme.textTheme.titleSmall)),
                      Text(yen(p.amount), key: ValueKey('split_${p.category}'), style: amountStyle(context, base: theme.textTheme.titleSmall)),
                    ]),
                  ),
                  for (final k in p.items)
                    if (k >= 0 && k < kept.length && items.contains(kept[k])) _itemRow(l, kept[k], items.indexOf(kept[k])),
                ],
                for (final (n, f) in items.indexed)
                  if (!split!.parts.any((p) => p.items.any((k) => k >= 0 && k < kept.length && kept[k] == f))) _itemRow(l, f, n),
                if (split!.unallocated != 0)
                  RecordRow(
                    key: const ValueKey('split_unallocated'),
                    title: l.recordUnmatched,
                    note: l.recordUnmatchedNote(_label(split!.main)),
                    amount: yen(split!.unallocated),
                    muted: true,
                  ),
                // items without a tax rate (the core's step 0): which rate it assumed, or that it counted by amount
                for (final MapEntry(key: i, value: rate) in split!.rateAssumed.entries)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                    child: Text(l.reviewSplitRateAssumed(_itemName(i), rate), key: ValueKey('split_rate_assumed_$i'), style: small),
                  ),
                if (split!.rateUnknown.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                    child: Text(l.reviewSplitRateUnknown(split!.rateUnknown.map(_itemName).join(', ')), key: const ValueKey('split_rate_unknown'), style: small),
                  ),
              ] else
                for (final (n, f) in items.indexed) _itemRow(l, f, n),
              if (_lastRemoval case final r?)
                Padding(
                  key: const ValueKey('items_removed'),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(children: [
                    Expanded(child: Text(l.reviewItemsRemoved(r.length), style: small)),
                    TextButton.icon(
                      key: const ValueKey('items_undo'),
                      style: TextButton.styleFrom(minimumSize: const Size(0, kRecordTap)),
                      onPressed: saving ? null : _undoRemoval,
                      icon: const Icon(Icons.undo),
                      label: Text(l.reviewItemsUndo),
                    ),
                  ]),
                ),
              // "Add item" at the end of the list (opens the new item's editor)
              InkWell(
                key: const ValueKey('item_add'),
                onTap: saving
                    ? null
                    : () {
                        setState(_addItem);
                        _openLine(items.last);
                      },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: kRecordTap),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(children: [
                      Icon(Icons.add, color: theme.colorScheme.primary),
                      const SizedBox(width: 8),
                      Flexible(child: Text(l.correctionAddItem, style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w600))),
                    ]),
                  ),
                ),
              ),
              // shown only once the items' categories differ (never mentioned otherwise)
              if (_itemsDiffer && splitRefused != null)
                Padding(
                  key: const ValueKey('split_refused'),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                  child: Text(l.reviewSplitRefused, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.tertiary)),
                ),
              if (saving) const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 0), child: LinearProgressIndicator()),
              if (developer != null)
                ValueListenableBuilder<bool>(
                  valueListenable: developer,
                  builder: (context, on, _) => on ? Padding(padding: const EdgeInsets.all(16), child: DebugStrip(item: widget.item)) : const SizedBox.shrink(),
                ),
            ],
          ),
        ),
      ]),
    );
  }
}

/// The pushed line editor: the review state's editor for the current line, rebuilt on every change of that
/// state; Previous / Next move to the neighbouring flagged line inside this one page.
class _EditorHost extends StatefulWidget {
  const _EditorHost({required this.page, required this.first});
  final CorrectionPageState page;
  final Object first;

  @override
  State<_EditorHost> createState() => _EditorHostState();
}

class _EditorHostState extends State<_EditorHost> {
  late Object _line = widget.first;

  /// The flagged lines as they were when the editor opened: a line keeps its place in the walk after its flag
  /// goes (a choice or an edit), so Previous / Next stay put.
  late final List<Object> _walk = widget.page._walkOf(widget.first);

  void _go(Object to) {
    final p = widget.page;
    if (to is _ItemFields && p.items.contains(to)) p.selection.select(ReceiptTarget.item(p.items.indexOf(to)));
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _line = to);
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<int>(
        valueListenable: widget.page._rev,
        builder: (context, _, _) {
          final p = widget.page;
          // the line went (an item removed): back to the record
          if (_line is _ItemFields && !p.items.contains(_line)) return const SizedBox.shrink();
          final walk = [for (final w in _walk) if (w is! _ItemFields || p.items.contains(w)) w];
          final i = walk.indexOf(_line);
          final multi = walk.length > 1 && i >= 0;
          return KeyedSubtree(
            key: ValueKey(_line),
            child: p._editor(
              context,
              _line,
              onPrevious: multi && i > 0 ? () => _go(walk[i - 1]) : null,
              onNext: multi && i < walk.length - 1 ? () => _go(walk[i + 1]) : null,
              onDone: () {
                FocusManager.instance.primaryFocus?.unfocus();
                if (Navigator.of(context).canPop()) Navigator.of(context).pop();
              },
            ),
          );
        },
      );
}

/// The "Checked" lines from the core's item_suspects (pass15f), facts only, each the core's own:
/// - prices on their item's printed line: the per-item `confirmed` (all, or "n of m");
/// - the second reading (only when there was one): agrees, or differs on n values (`reader` on the items, the date
///   and the total; never "agrees" without a second reader, the core guarantees it);
/// - several full dates printed (`date_count` ≥ 2): said, with the purchase date taken.
/// Nothing without a `checked` block (an older core).
List<CheckedFact> coreCheckedFacts(AppLocalizations l, ItemSuspects s) {
  final c = s.checked;
  if (c == null) return const [];
  final n = s.items.length, confirmed = s.items.where((i) => i.confirmed).length;
  final differ = s.items.where((i) => i.reader == ReaderCheck.differ).length +
      [c.date.reader, c.total.reader].where((r) => r == ReaderCheck.differ).length;
  final agree = s.items.where((i) => i.reader == ReaderCheck.agree).length +
      [c.date.reader, c.total.reader].where((r) => r == ReaderCheck.agree).length;
  return [
    if (n > 0)
      confirmed == n
          ? CheckedFact(l.checkLinePricesOnLines, ok: true, key: 'prices_on_lines')
          : CheckedFact(l.checkLinePricesSome(confirmed, n), ok: false, key: 'prices_on_lines'),
    if (c.secondReader && differ > 0)
      CheckedFact(l.checkLineReaderDiffers(differ), ok: false, key: 'second_reader')
    else if (c.secondReader && agree > 0)
      CheckedFact(l.checkLineReaderAgrees, ok: true, key: 'second_reader'),
    if (c.dateCount >= 2) CheckedFact(l.checkLineDates(c.dateCount), ok: true, key: 'dates'),
  ];
}

/// A check that held, as one plain sentence (the counterpart of result_page.dart checkSentence).
/// The core's checks (`check.checks`) that are bookkeeping of the reader, not something a person checks on a
/// receipt: never listed or counted in the "Checked" block. `values_on_lines` repeats `values_printed`.
const kInternalChecks = {'schema_valid', 'no_review_reason', 'adjustments_valid', 'tax_null_allowed', 'values_on_lines', 'items_plausible', 'values_printed'};

/// The core's checks a person checks on a receipt, in the order the "Checked" block lists them (the rest are
/// [kInternalChecks]).
const kPersonChecks = ['items_sum_to_subtotals', 'tax_consistent', 'parts_sum_to_total', 'date_plausible', 'registration_format'];

/// [name]'s short line in the "Checked" block (one line on a phone): held, or not.
String checkLine(AppLocalizations l, String name, bool ok) => switch (name) {
      'items_sum_to_subtotals' => ok ? l.checkLineItems : l.checkLineItemsNo,
      'tax_consistent' => ok ? l.checkLineTax : l.checkLineTaxNo,
      'parts_sum_to_total' => ok ? l.checkLineTotal : l.checkLineTotalNo,
      'date_plausible' => ok ? l.checkLineDate : l.checkLineDateNo,
      'registration_format' => ok ? l.checkLineRegistration : l.checkLineRegistrationNo,
      _ => ok ? checkOkSentence(l, name) : checkSentence(l, name),
    };

String checkOkSentence(AppLocalizations l, String name) => switch (name) {
      'schema_valid' => l.checkOkSchemaValid,
      'items_sum_to_subtotals' => l.checkOkItemsSumToSubtotals,
      'tax_consistent' => l.checkOkTaxConsistent,
      'parts_sum_to_total' => l.checkOkPartsSumToTotal,
      'date_plausible' => l.checkOkDatePlausible,
      'registration_format' => l.checkOkRegistrationFormat,
      'items_plausible' => l.checkOkItemsPlausible,
      'values_printed' => l.checkOkValuesPrinted,
      'adjustments_valid' => l.checkOkAdjustmentsValid,
      'tax_null_allowed' => l.checkOkTaxNullAllowed,
      'no_review_reason' => l.checkOkNoReviewReason,
      'values_on_lines' => l.checkOkValuesOnLines,
      _ => l.checkOkOther(name),
    };

extension on String {
  String? get nullIfEmpty => isEmpty ? null : this;
}

/// One reason code of the core's item_suspects as one plain sentence ([item] of [all]).
String suspectReasonSentence(AppLocalizations l, String code, SuspectItem item, ItemSuspects all) => switch (code) {
      'qty_token' => l.reviewSuspectQtyToken,
      'alt_reads_quantity' => l.reviewSuspectAltQuantity,
      'alt_reads_differently' => l.reviewSuspectAltDifferent,
      'no_price_format' => l.reviewSuspectNoPriceFormat,
      // printed: the lines the core found the price on; used: the items with this amount (the core's counts)
      'amount_reused' => l.reviewSuspectReused(item.amountLines?.length ?? 0, all.items.where((i) => i.amount == item.amount).length),
      'amount_not_printed' => l.reviewSuspectNotPrinted,
      'summary_line' => l.reviewSuspectSummaryLine,
      'removal_fixes_sum' => l.reviewSuspectFixesSum,
      _ => l.reviewSuspectOther(code),
    };

/// The review's tax line for [rate]: "8%: ¥950 (tax ¥70)" when the taxable amount is plausible
/// (lib/ui/tax_line.dart), "8% tax ¥70" when it is not, null when the receipt gives neither.
String? taxLine(AppLocalizations l, int rate, num? base, num? tax) {
  final b = plausibleTaxBase(rate, base, tax);
  if (b != null) return l.reviewTaxLine('$rate', yen(b), yen(tax));
  if (tax != null && tax != 0) return l.reviewTaxOnly('$rate', yen(tax));
  return null;
}
