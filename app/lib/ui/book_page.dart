// Book page: the month's summary (chobo_ledger_period kind "month") with a previous/next month picker,
// and the stored rows (chobo_store_op {"op":"rows","all":true}). Held rows (possible duplicates still
// waiting) get Keep / Drop, which call chobo_ledger_decide.
import 'package:material_ui/material_ui.dart';

import '../app/plain_error.dart';
import '../l10n/app_localizations.dart';
import '../store/book_store.dart';
import '../store/money.dart';

class BookPage extends StatefulWidget {
  const BookPage({super.key, required this.book});
  final BookStore book;
  @override
  State<BookPage> createState() => _BookPageState();
}

class _BookPageState extends State<BookPage> {
  DateTime month = DateTime(DateTime.now().year, DateTime.now().month);
  Map<String, Object?>? period;
  List<Map<String, Object?>> rows = const [];
  String? error;
  bool loading = false;

  static final _labels = {for (final (id, l) in defaultCategories) id: l, for (final (id, _, l) in defaultPaymentMethods) id: l};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => loading = true);
    try {
      period = await widget.book.month(month);
      rows = await widget.book.rows();
      error = null;
    } catch (e) {
      logRaw('book page', e);
      if (mounted) error = plainFailure(AppLocalizations.of(context)!, e);
    }
    if (mounted) setState(() => loading = false);
  }

  void _shift(int d) {
    month = DateTime(month.year, month.month + d);
    _load();
  }

  Future<void> _decide(String key, String decision) async {
    String msg;
    try {
      await widget.book.decide({'key': key, 'decision': decision, 'at': isoLocal(DateTime.now())});
      msg = decision == 'keep' ? 'Kept $key' : 'Dropped $key';
    } catch (e) {
      msg = 'Decision failed: $e';
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final bold = Theme.of(context).textTheme.titleMedium;
    final p = period ?? const {};
    final ym = '${month.year}-${month.month.toString().padLeft(2, '0')}';
    final monthRows = rows.where((r) => '${r['date']}'.startsWith(ym)).toList().reversed.toList();
    final byCat = (p['by_category'] as Map?) ?? const {};
    final pending = (p['pending'] as Map?) ?? const {};
    return Scaffold(
      appBar: AppBar(title: const Text('Book'), actions: [
        TextButton(
          key: const ValueKey('book_backup'),
          onPressed: () async {
            String msg;
            try {
              final r = await widget.book.backup(DateTime.now().toUtc());
              msg = 'backup: ${r['path']} (${r['bytes']} bytes)';
            } catch (e) {
              msg = 'backup failed: $e';
            }
            if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
          },
          child: const Text('Backup'),
        ),
      ]),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Row(children: [
              IconButton(key: const ValueKey('prev_month'), onPressed: loading ? null : () => _shift(-1), icon: const Icon(Icons.chevron_left)),
              Expanded(child: Center(child: Text(ym, key: const ValueKey('month'), style: bold))),
              IconButton(key: const ValueKey('next_month'), onPressed: loading ? null : () => _shift(1), icon: const Icon(Icons.chevron_right)),
            ]),
            const Text('test data: may be reset by an update', style: TextStyle(color: Colors.orange)),
            if (loading) const LinearProgressIndicator(),
            if (error != null) Text(error!, style: const TextStyle(color: Colors.red)),
            if (period != null) ...[
              Text('total ¥${p['total']}  ·  ${p['rows']} rows', style: bold),
              Text('refunds ¥${p['refunds']}  ·  pending ${pending['rows'] ?? 0} (¥${pending['amount'] ?? 0})'),
              Text('possible duplicates ${p['flagged']} (dropped ${p['deleted_duplicates']})  ·  rejected ${p['rejected']}'),
              for (final e in byCat.entries)
                Text('  ${_labels[e.key] ?? e.key}: ¥${(e.value as Map)['actual']}'
                    '${(e.value as Map)['budget'] == null ? '' : ' / budget ¥${(e.value as Map)['budget']}'}'),
            ],
            const Divider(),
            Text('Receipts in $ym (${monthRows.length})', style: bold),
            for (final r in monthRows)
              ListTile(
                dense: true,
                title: Text('${r['date']}  ${r['store']}  ${r['currency'] != null && r['currency'] != 'JPY' ? foreignAmount(r['amount_original'] as num?, '${r['currency']}') : '¥${r['amount_jpy']}'}'),
                subtitle: Text('${_labels[r['category']] ?? r['category']} · ${_labels[r['payment_method']] ?? r['payment_method']}'
                    ' · ${r['source']} · ${r['state']}${r['flag'] == null ? '' : ' · ${r['flag']}'}'),
                trailing: r['state'] == 'held'
                    ? Wrap(spacing: 4, children: [
                        TextButton(onPressed: () => _decide('${r['event_id']}', 'delete'), child: const Text('Drop')),
                        FilledButton(onPressed: () => _decide('${r['event_id']}', 'keep'), child: const Text('Keep')),
                      ])
                    : null,
              ),
          ],
        ),
      ),
    );
  }
}
