import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../../store/money.dart';
import '../../ui/format.dart';
import '../../core/json_read.dart' show JsonRead;

/// A row of the core's `rows` op, typed for display.
class BookRow {
  BookRow(this.json);
  final Map<String, Object?> json;

  String get id => '${json['row_id'] ?? ''}'; // never a cast crash on a row the core sent without an id
  String get eventId => json.str('event_id') ?? '';
  String get date => json.str('date') ?? '';
  String get store => json.str('store') ?? '';
  String get category => json.str('category') ?? '';
  String get payment => json.str('payment_method') ?? '';
  /// The yen amount (0 when the row has none: a foreign row kept in its own currency).
  int get amount => json.num_('amount_jpy')?.toInt() ?? 0;

  /// The yen amount, or null (schema v5: a foreign row posted without a rate).
  int? get amountJpy => json.num_('amount_jpy')?.toInt();

  /// The amount in the row's own currency (the core's `amount_original`, in that currency's units).
  num? get amountOriginal => json.num_('amount_original');
  bool get foreign => currency != 'JPY';

  /// As the Book shows it: a foreign row in its own currency (`USD 9.99`, never 0 or blank; currencies
  /// are kept apart), a yen row as yen.
  String get amountText => foreign ? foreignAmount(amountOriginal ?? amountJpy, currency) : yen(amount);
  bool get negative => (foreign ? (amountOriginal ?? amountJpy ?? 0) : amount) < 0;
  String get note => json.str('note') ?? '';
  String get source => json.str('source') ?? '';
  String get status => json.str('status') ?? 'posted';
  String get state => json.str('state') ?? 'live';
  bool get claim => json['claim'] == true;
  String get currency => json.str('currency') ?? 'JPY';

  /// sha256 of the receipt photo the row came from (rows op), or null.
  String? get fileSha256 => json.str('file_sha256');

  /// The row's artifact (core pass15 `rows` gives it always: a receipt's is its event id, an import line's
  /// `<event>/<line>`); null from an older core.
  String? get artifactId => json.str('artifact_id');

  /// update_row takes single-payment JPY rows only (the core says `unsupported` otherwise).
  bool get editable => currency == 'JPY' && payment != 'mixed';
  String? get flag => json.str('flag');
  bool get held => state == 'held';
  bool get visible => state == 'live' || state == 'held';
}

/// The book's label for a payment method id ("mixed" for a split payment).
String paymentText(AppLocalizations l, String Function(String) label, String id) => id == 'mixed' ? l.bookPaymentMixed : label(id);

IconData sourceIcon(String source) => switch (source) {
      'receipt' => Icons.receipt_long,
      'manual' => Icons.edit_note,
      'import' => Icons.file_download_outlined,
      'fixed' => Icons.event_repeat,
      _ => Icons.help_outline,
    };

String sourceLabel(AppLocalizations l, String source) => switch (source) {
      'receipt' => l.bookSourceReceipt,
      'manual' => l.bookSourceManual,
      'import' => l.bookSourceImport,
      'fixed' => l.bookSourceFixed,
      _ => source,
    };

class SourceIcon extends StatelessWidget {
  const SourceIcon(this.source, {super.key});
  final String source;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return Tooltip(
      message: sourceLabel(l, source),
      child: Icon(sourceIcon(source), semanticLabel: sourceLabel(l, source), color: Theme.of(context).colorScheme.onSurfaceVariant),
    );
  }
}
