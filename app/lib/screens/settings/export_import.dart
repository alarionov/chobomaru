// Settings > Data: Export and Import of the whole book (lib/data/exchange). Export: a dialog (book file
// or sheet only, optional password) -> the system "Save to Files" dialog; Import: the system file picker
// -> password only for a protected file -> a preview page (dry run) -> explicit Import. Local files only.
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;
import 'package:intl/intl.dart' show DateFormat;
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart' show getTemporaryDirectory;

import '../../app/app_model.dart' show appVersion;
import '../../app/app_scope.dart';
import '../../app/storage_full.dart';
import '../../data/exchange/book_exchange.dart';
import '../../data/exchange/book_format.dart';
import '../../data/exchange/exchange_store.dart';
import '../../data/exchange/file_gateway.dart';
import '../../data/exchange/protected_container.dart';
import '../../core/json_read.dart' show JsonRead;
import '../../l10n/app_localizations.dart';
import '../../ui/brand_progress.dart';
import '../../ui/display_names.dart' show categoryName;
import '../../ui/format.dart';

/// The exchange for the open book, or null when no book is open. Tests replace [exchangeFactory] and
/// [exchangeFiles].
BookExchange? Function(AppServices s) exchangeFactory = defaultExchange;
FileGateway exchangeFiles = const SystemFileGateway();

BookExchange? defaultExchange(AppServices s) {
  final b = s.book;
  if (b == null) return null;
  final e = s.engine;
  return BookExchange(
    store: BookStoreExchange(b),
    appVersion: appVersion,
    coreVersion: e?.version,
    container: defaultProtectedContainer(hasCore: e?.hasContainer ?? false, call: e?.container, tempDir: getTemporaryDirectory),
  );
}

/// A refusal in plain words. [file]: the picked file's display name; every refusal of an import names it (too
/// large or too deeply nested, damaged, made by a newer version, not a book file). Without a file, [tooLarge] is
/// the export's "too large to save as one file".
String exchangeProblemText(AppLocalizations l, ExchangeProblem p, {String? file}) => switch (p) {
      ExchangeProblem.notABook when file != null => l.exchangeRefusedNotABook(file),
      ExchangeProblem.newerFormat when file != null => l.exchangeRefusedNewer(file),
      ExchangeProblem.damaged when file != null => l.exchangeRefusedDamaged(file),
      ExchangeProblem.tooLarge when file != null => l.exchangeRefusedTooLarge(file),
      ExchangeProblem.tooLarge => l.exchangeExportTooLarge,
      ExchangeProblem.tooLargeForOneFile => l.exchangeTooLargeForOneFile,
      ExchangeProblem.notABook => l.exchangeNotABook,
      ExchangeProblem.newerFormat => l.exchangeNewer,
      ExchangeProblem.damaged => l.exchangeDamaged,
      ExchangeProblem.wrongPassword => l.exchangeWrongPassword,
      ExchangeProblem.protectedUnsupported => l.exchangeProtectedUnsupported,
      ExchangeProblem.emptyPassword => l.exchangeEmptyPassword,
      ExchangeProblem.invalidPassword => l.exchangeInvalidPassword,
      ExchangeProblem.noMemory => l.exchangeNoMemory,
      ExchangeProblem.fileAccess => l.exchangeFileAccess,
      ExchangeProblem.containerFailed => l.exchangeContainerFailed,
    };

/// Problems of a protected file the user fixes by typing the password again (the dialog stays).
const passwordRetryProblems = {ExchangeProblem.wrongPassword, ExchangeProblem.emptyPassword, ExchangeProblem.invalidPassword};

/// The Export and Import buttons, next to each other.
class ExportImportButtons extends StatefulWidget {
  const ExportImportButtons({super.key, this.enabled = true});
  final bool enabled;
  @override
  State<ExportImportButtons> createState() => ExportImportButtonsState();
}

class ExportImportButtonsState extends State<ExportImportButtons> {
  /// A flow is open (buttons disabled); [progress]: the app is reading or writing (bar shown).
  bool working = false, progress = false;

  /// The flow open is an import: its reading and writing is a long wait (BrandProgress.long, the mascot);
  /// an export keeps the thin bar.
  bool importing = false;

  Future<T> _busy<T>(Future<T> f) async {
    setState(() => progress = true);
    try {
      return await f;
    } finally {
      if (mounted) setState(() => progress = false);
    }
  }

  AppServices? get _services => context.getInheritedWidgetOfExactType<AppScope>()?.notifier;

  void _snack(String t, {SnackBarAction? action}) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t), action: action));

  /// The display name of the file being imported (named in every refusal); null outside an import.
  String? _fileName;

  Future<void> _guard(Future<void> Function(AppLocalizations l, BookExchange x) f) async {
    final l = AppLocalizations.of(context)!;
    _fileName = null;
    final s = _services;
    final x = s == null ? null : exchangeFactory(s);
    if (x == null) {
      _snack(l.exchangeNoBook);
      return;
    }
    setState(() => working = true);
    try {
      await f(l, x);
    } on ExchangeException catch (e) {
      if (mounted) _snack(exchangeProblemText(l, e.problem, file: _fileName));
    } catch (e) {
      // the core refused the file as over one of its limits (status 4 LIMIT, too_deep / limit)
      final p = isOneFileLimit(e) ? ExchangeProblem.tooLargeForOneFile : ExchangeProblem.tooLarge;
      if (mounted) _snack(isLimitError(e) ? exchangeProblemText(l, p, file: _fileName) : failText(l, e, l.exchangeFailed));
    } finally {
      if (mounted) setState(() => working = false);
    }
  }

  Future<void> export() => _guard((l, x) async {
        final choice = await showDialog<ExportChoice>(
          context: context,
          builder: (_) => ExportDialog(passwordAvailable: x.container.available),
        );
        if (choice == null || !mounted) return;
        // a book larger than an import is proven to read back (kProvenImportReceipts): say so first; the user can
        // save one period per file (only periods that fit are offered), or write the whole book anyway
        ExportPeriod? period;
        var warned = false;
        if (!choice.csvOnly) {
          final byMonth = await _busy(x.entriesByMonth());
          if (!mounted) return;
          if (BookExchange.overProvenCeiling(byMonth.values.fold(0, (a, b) => a + b))) {
            final choices = BookExchange.periodChoices(byMonth);
            final a = await showDialog<BigBookAction>(
                context: context, builder: (_) => BigBookDialog(offerPeriod: choices.any((c) => c.fits)));
            if (a == null || a == BigBookAction.cancel || !mounted) return;
            warned = true;
            if (a == BigBookAction.period) {
              period = await showDialog<ExportPeriod>(context: context, builder: (_) => PeriodChoiceDialog(choices: choices));
              if (period == null || !mounted) return;
            }
          }
        }
        String? password;
        if (choice.withPassword) {
          password = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const SetPasswordPage()));
          if (password == null || !mounted) return;
          final ok = await showDialog<bool>(context: context, builder: (_) => const ForgetWarningDialog());
          if (ok != true || !mounted) return;
        }
        final file = await _busy(x.buildExport(csvOnly: choice.csvOnly, password: password, receiptText: choice.receiptText, period: period));
        password = null; // never kept
        // within the count but over what the core takes in one call (large receipts): the same choice, for this file
        if (file.overOneFile && !(warned && period == null)) {
          if (!mounted) return;
          final b = await showDialog<BigBookAction>(context: context, builder: (_) => const BigBookDialog(offerPeriod: false, file: true));
          if (b != BigBookAction.anyway || !mounted) return;
        }
        final saved = await exchangeFiles.save(file.name, file.bytes, file.mimeType);
        if (saved != null && mounted) _snack(l.exchangeSaved(saved));
      });

  Future<void> import() async {
    importing = true;
    try {
      await _import();
    } finally {
      importing = false;
    }
  }

  Future<void> _import() => _guard((l, x) async {
        // the picked bytes are dropped once read (a big book file is tens of MB); only its name stays
        PickedFile? picked = await exchangeFiles.pick();
        if (picked == null || !mounted) return;
        final name = _fileName = picked.name;
        BookPackage? pkg;
        if (x.isProtected(picked)) {
          if (!x.container.available) throw ExchangeException(ExchangeProblem.protectedUnsupported);
          String? error;
          while (pkg == null) {
            if (!mounted) return;
            final pw = await showDialog<String>(context: context, builder: (_) => OpenPasswordDialog(error: error));
            if (pw == null || !mounted) return;
            try {
              pkg = await _busy(x.decode(picked, password: pw));
            } on ExchangeException catch (e) {
              if (!passwordRetryProblems.contains(e.problem)) rethrow;
              error = exchangeProblemText(l, e.problem, file: name);
            }
          }
        } else {
          pkg = await _busy(x.decode(picked));
        }
        picked = null;
        final pv = await _busy(x.preview(pkg!));
        if (!mounted) return;
        final go = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => ImportPreviewPage(preview: pv, fileName: name)));
        if (go != true || !mounted) return;
        final r = await _busy(x.confirm(pv));
        _services?.bookChanged();
        if (!mounted) return;
        // entries that do not fit are left out (never the whole file): say how many, in plain words, with the list
        // on request (the preview said so before the confirm). Nothing here writes anything.
        if (r.notImported.isNotEmpty) {
          final list = await showDialog<bool>(context: context, builder: (_) => ImportSummaryDialog(result: r));
          if (!mounted) return;
          if (list == true) {
            await Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => NotImportedPage(entries: r.notImported)));
            if (!mounted) return;
          }
        }
        _snack(
          l.exchangeImported(r.added),
          action: SnackBarAction(
            label: l.exchangeUndo,
            onPressed: () async {
              await x.undoImport(r);
              _services?.bookChanged();
              if (mounted) _snack(l.exchangeUndone);
            },
          ),
        );
      });

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final on = widget.enabled && !working;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(
            child: FilledButton.tonalIcon(
              key: const ValueKey('exchange_export'),
              onPressed: on ? export : null,
              icon: const Icon(Icons.save_alt),
              label: Text(l.exchangeExport),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: FilledButton.tonalIcon(
              key: const ValueKey('exchange_import'),
              onPressed: on ? import : null,
              icon: const Icon(Icons.file_open_outlined),
              label: Text(l.exchangeImport),
            ),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(l.exchangeHint, style: Theme.of(context).textTheme.bodySmall),
        ),
        if (progress && importing)
          const Padding(
              padding: EdgeInsets.only(top: 8), child: Center(child: BrandProgress.long(key: ValueKey('import_wait'), size: 96)))
        else if (progress)
          const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
      ]),
    );
  }
}

/// What to do with a book larger than an import is proven to read back.
enum BigBookAction { period, anyway, cancel }

/// The warning before writing a book with more entries than kProvenImportReceipts ([file]: a file whose import is
/// over what the core takes in one call): "Export one period…" (the main action, when some period fits:
/// [offerPeriod]), "Export anyway", Cancel.
class BigBookDialog extends StatelessWidget {
  const BigBookDialog({super.key, required this.offerPeriod, this.file = false});
  final bool offerPeriod, file;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return AlertDialog(
      key: const ValueKey('big_book'),
      title: Text(l.exchangeBigTitle),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(file ? l.exchangeBigFileBody : l.exchangeBigBody, key: const ValueKey('big_book_body')),
        if (offerPeriod) ...[const SizedBox(height: 8), Text(l.exchangeBigPeriodHint)],
      ]),
      actions: [
        TextButton(key: const ValueKey('big_book_cancel'), onPressed: () => Navigator.pop(context, BigBookAction.cancel), child: Text(l.shellCancel)),
        if (offerPeriod) ...[
          TextButton(key: const ValueKey('big_book_anyway'), onPressed: () => Navigator.pop(context, BigBookAction.anyway), child: Text(l.exchangeExportAnyway)),
          FilledButton(key: const ValueKey('big_book_period'), onPressed: () => Navigator.pop(context, BigBookAction.period), child: Text(l.exchangeExportPeriod)),
        ] else
          FilledButton(key: const ValueKey('big_book_anyway'), onPressed: () => Navigator.pop(context, BigBookAction.anyway), child: Text(l.exchangeExportAnyway)),
      ],
    );
  }
}

/// The plain name of [p]: "2025", "2025, January–June", "March 2025" (ja 2025年, 2025年1〜6月, 2025年3月).
String periodName(AppLocalizations l, ExportPeriod p) => switch (p.kind) {
      PeriodKind.year => l.exchangePeriodYear('${p.year}'),
      PeriodKind.half => p.part == 1 ? l.exchangePeriodFirstHalf('${p.year}') : l.exchangePeriodSecondHalf('${p.year}'),
      PeriodKind.month => DateFormat.yMMMM(l.localeName).format(DateTime(p.year, p.part)),
    };

/// The period picker ([BookExchange.periodChoices]): each period that fits one file, with its entries; a month that
/// does not fit is shown with a plain sentence and cannot be chosen. Pops the period chosen.
class PeriodChoiceDialog extends StatelessWidget {
  const PeriodChoiceDialog({super.key, required this.choices});
  final List<PeriodChoice> choices;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    return SimpleDialog(
      key: const ValueKey('period_choice'),
      title: Text(l.exchangeChoosePeriod),
      children: [
        for (final c in choices)
          if (c.fits)
            SimpleDialogOption(
              key: ValueKey('period_${c.period.tag}'),
              onPressed: () => Navigator.pop(context, c.period),
              child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(l.exchangePeriodItem(periodName(l, c.period), c.entries))),
            )
          else
            Padding(
              key: ValueKey('period_${c.period.tag}_too_large'),
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.exchangePeriodItem(periodName(l, c.period), c.entries), style: TextStyle(color: theme.disabledColor)),
                Text(l.exchangeMonthTooLarge, style: theme.textTheme.bodySmall),
              ]),
            ),
        TextButton(key: const ValueKey('period_cancel'), onPressed: () => Navigator.pop(context), child: Text(l.shellCancel)),
      ],
    );
  }
}

class ExportChoice {
  const ExportChoice({required this.csvOnly, required this.withPassword, this.receiptText = ReceiptText.masked});
  final bool csvOnly;
  final bool withPassword;

  /// The receipts' read text in the book file (the sheet never has it). Masked by default.
  final ReceiptText receiptText;
}

/// What to export: the book file (optionally with a password) or the sheet only.
class ExportDialog extends StatefulWidget {
  const ExportDialog({super.key, required this.passwordAvailable});
  final bool passwordAvailable;
  @override
  State<ExportDialog> createState() => _ExportDialogState();
}

class _ExportDialogState extends State<ExportDialog> {
  bool csvOnly = false, withPassword = false;
  ReceiptText receiptText = ReceiptText.masked;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final canPassword = widget.passwordAvailable && !csvOnly;
    return AlertDialog(
      title: Text(l.exchangeExportTitle),
      content: SingleChildScrollView(
        child: RadioGroup<bool>(
          groupValue: csvOnly,
          onChanged: (v) => setState(() {
            csvOnly = v ?? false;
            if (csvOnly) withPassword = false;
          }),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            RadioListTile<bool>(
              key: const ValueKey('export_kind_book'),
              contentPadding: EdgeInsets.zero,
              value: false,
              title: Text(l.exchangeKindBook),
              subtitle: Text(l.exchangeKindBookHint),
            ),
            // the password box only where this build can seal (a core without the container shows none)
            if (widget.passwordAvailable) CheckboxListTile(
              key: const ValueKey('export_password'),
              contentPadding: const EdgeInsets.only(left: 32),
              controlAffinity: ListTileControlAffinity.leading,
              value: withPassword,
              onChanged: canPassword ? (v) => setState(() => withPassword = v ?? false) : null,
              title: Text(l.exchangeWithPassword),
              subtitle: Text(l.exchangePasswordNote, style: theme.textTheme.bodySmall),
            ),
            // the receipts' read text (book file only): masked by default
            Padding(
              padding: const EdgeInsets.only(left: 32, top: 8),
              child: Text(l.exchangeReceiptText, key: const ValueKey('export_text_title'), style: theme.textTheme.titleSmall),
            ),
            RadioGroup<ReceiptText>(
              groupValue: receiptText,
              onChanged: (v) => setState(() => receiptText = v ?? ReceiptText.masked),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                for (final (v, title, hint) in [
                  (ReceiptText.masked, l.exchangeTextMasked, l.exchangeTextMaskedHint),
                  (ReceiptText.full, l.exchangeTextFull, l.exchangeTextFullHint),
                  (ReceiptText.none, l.exchangeTextNone, l.exchangeTextNoneHint),
                ])
                  RadioListTile<ReceiptText>(
                    key: ValueKey('export_text_${v.name}'),
                    contentPadding: const EdgeInsets.only(left: 32),
                    enabled: !csvOnly,
                    value: v,
                    title: Text(title),
                    subtitle: Text(hint, style: theme.textTheme.bodySmall),
                  ),
              ]),
            ),
            RadioListTile<bool>(
              key: const ValueKey('export_kind_csv'),
              contentPadding: EdgeInsets.zero,
              value: true,
              title: Text(l.exchangeKindCsv),
              subtitle: Text(l.exchangeKindCsvHint),
            ),
            // 1.0: no photos in either kind of file; said plainly before the save
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(l.exchangeNoPhotos, key: const ValueKey('export_no_photos'), style: theme.textTheme.bodySmall),
            ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l.shellCancel)),
        FilledButton(
          key: const ValueKey('export_continue'),
          onPressed: () => Navigator.pop(context, ExportChoice(csvOnly: csvOnly, withPassword: withPassword && canPassword, receiptText: receiptText)),
          child: Text(l.exchangeContinue),
        ),
      ],
    );
  }
}

/// Autofill hints of [PasswordField]: none, except iOS (see the field).
List<String> passwordFieldAutofillHints(TargetPlatform p) => p == TargetPlatform.iOS ? const [AutofillHints.oneTimeCode] : const [];

/// A password field with a visible show/hide control. Never prefilled, no autofill, no suggestions.
class PasswordField extends StatefulWidget {
  const PasswordField({super.key, required this.controller, required this.label, this.errorText, this.helperText, this.onChanged, this.onSubmitted, this.autofocus = false});
  final TextEditingController controller;
  final String label;
  final String? errorText, helperText;
  final ValueChanged<String>? onChanged, onSubmitted;
  final bool autofocus;
  @override
  State<PasswordField> createState() => _PasswordFieldState();
}

class _PasswordFieldState extends State<PasswordField> {
  bool shown = false;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return TextField(
      controller: widget.controller,
      autofocus: widget.autofocus,
      obscureText: !shown,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      // Never offered to a password manager. No hints turns Flutter's autofill off, but iOS still shows its
      // "Passwords" bar (keychain) over any secure field; content type "one-time code" is the only one it
      // does not pair with the keychain, so iOS gets that hint (nothing to fill: no SMS code is pending).
      autofillHints: passwordFieldAutofillHints(defaultTargetPlatform),
      keyboardType: TextInputType.visiblePassword,
      onChanged: widget.onChanged,
      onSubmitted: widget.onSubmitted,
      decoration: InputDecoration(
        labelText: widget.label,
        errorText: widget.errorText,
        helperText: widget.helperText,
        helperMaxLines: 2,
        errorMaxLines: 2,
        border: const OutlineInputBorder(),
        suffixIcon: IconButton(
          key: ValueKey('${widget.key is ValueKey ? (widget.key as ValueKey).value : 'pw'}_toggle'),
          tooltip: shown ? l.exchangeHidePassword : l.exchangeShowPassword,
          icon: Icon(shown ? Icons.visibility_off : Icons.visibility),
          onPressed: () => setState(() => shown = !shown),
        ),
      ),
    );
  }
}

/// Export with password: asked twice; at least [minPasswordLength] characters; a strength hint; no
/// composition rules. Pops the password (the fields are cleared) or null.
class SetPasswordPage extends StatefulWidget {
  const SetPasswordPage({super.key});
  @override
  State<SetPasswordPage> createState() => _SetPasswordPageState();
}

class _SetPasswordPageState extends State<SetPasswordPage> {
  final a = TextEditingController(), b = TextEditingController();
  String? errA, errB;

  @override
  void dispose() {
    a.clear();
    b.clear();
    a.dispose();
    b.dispose();
    super.dispose();
  }

  String _strength(AppLocalizations l) => switch (passwordStrength(a.text)) {
        PasswordStrength.tooShort => l.exchangeTooShort(minPasswordLength),
        PasswordStrength.fair => l.exchangeStrengthFair,
        PasswordStrength.good => l.exchangeStrengthGood,
        PasswordStrength.strong => l.exchangeStrengthStrong,
      };

  void _done() {
    final l = AppLocalizations.of(context)!;
    setState(() {
      errA = a.text.runes.length < minPasswordLength ? l.exchangeTooShort(minPasswordLength) : null;
      errB = errA == null && a.text != b.text ? l.exchangeMismatch : null;
    });
    if (errA != null || errB != null) return;
    final p = a.text;
    a.clear();
    b.clear();
    Navigator.pop(context, p);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l.exchangeSetPasswordTitle)),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Text(l.exchangePasswordNote),
        const SizedBox(height: 16),
        PasswordField(
          key: const ValueKey('password_a'),
          controller: a,
          autofocus: true,
          label: l.exchangePassword,
          errorText: errA,
          helperText: a.text.isEmpty ? l.exchangeTooShort(minPasswordLength) : _strength(l),
          onChanged: (_) => setState(() => errA = null),
        ),
        const SizedBox(height: 16),
        PasswordField(
          key: const ValueKey('password_b'),
          controller: b,
          label: l.exchangePasswordAgain,
          errorText: errB,
          onChanged: (_) => setState(() => errB = null),
          onSubmitted: (_) => _done(),
        ),
        const SizedBox(height: 24),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(l.shellCancel)),
          const SizedBox(width: 8),
          FilledButton(key: const ValueKey('password_continue'), onPressed: _done, child: Text(l.exchangeContinue)),
        ]),
      ]),
    );
  }
}

/// Before saving a protected file: a forgotten password cannot be recovered by anyone.
class ForgetWarningDialog extends StatelessWidget {
  const ForgetWarningDialog({super.key});
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(l.exchangeForgetTitle),
      content: Text(l.exchangeForgetBody),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: Text(l.shellCancel)),
        FilledButton(key: const ValueKey('forget_ok'), onPressed: () => Navigator.pop(context, true), child: Text(l.exchangeForgetOk)),
      ],
    );
  }
}

/// Import of a protected file: one field; [error] is the plain retry message (wrong password, ...). No lockout.
class OpenPasswordDialog extends StatefulWidget {
  const OpenPasswordDialog({super.key, this.error});
  final String? error;
  @override
  State<OpenPasswordDialog> createState() => _OpenPasswordDialogState();
}

class _OpenPasswordDialogState extends State<OpenPasswordDialog> {
  final c = TextEditingController();

  @override
  void dispose() {
    c.clear();
    c.dispose();
    super.dispose();
  }

  void _open() {
    final p = c.text;
    c.clear();
    Navigator.pop(context, p);
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return AlertDialog(
      title: Text(l.exchangeOpenPasswordTitle),
      content: PasswordField(
        key: const ValueKey('open_password'),
        controller: c,
        autofocus: true,
        label: l.exchangePassword,
        errorText: widget.error,
        onSubmitted: (_) => _open(),
      ),
      actions: [
        TextButton(key: const ValueKey('open_password_cancel'), onPressed: () => Navigator.pop(context), child: Text(l.shellCancel)),
        FilledButton(key: const ValueKey('open_password_ok'), onPressed: _open, child: Text(l.exchangeOpen)),
      ],
    );
  }
}

/// The preview of an import (one screen, one kind of content): what the file adds, then Import or Cancel.
/// Why the import would refuse the file, in one plain sentence (core pass15e `will_refuse`; the core's message is
/// never shown).
String importRefusalText(AppLocalizations l, ImportRefusal r, {String? file}) => switch (r) {
      ImportRefusal.tooLarge when file != null => l.exchangeRefusedTooLarge(file),
      ImportRefusal.notUpdated => l.exchangePreviewRefusedNotUpdated,
      ImportRefusal.unreadableLines => l.exchangePreviewRefusedLines,
      ImportRefusal.usedEventId => l.exchangePreviewRefusedAgain,
      ImportRefusal.tooLarge => l.exchangePreviewRefusedTooLarge,
      ImportRefusal.tooLargeForOneFile => l.exchangeTooLargeForOneFile,
      ImportRefusal.other => l.exchangePreviewRefused,
    };

/// What the file's settings do to this book (core pass15g `settings`), as plain sentences `(key, text)`: one per
/// non-empty part, the categories by their display names ([name]: id -> name), never ids or the core's text.
List<(String, String)> settingsAppliedLines(AppLocalizations l, SettingsApplied s, String Function(String id) name) {
  final ja = l.localeName.startsWith('ja');
  String names(List<String> ids) => ids.map(name).join(ja ? '、' : ', ');
  return [
    if (s.categoriesAdded.isNotEmpty)
      ('pv_set_categories_added', l.exchangeSetCategoriesAdded(s.categoriesAdded.length, names(s.categoriesAdded))),
    for (final (id, to) in s.categoriesDeleted)
      ('pv_set_deleted_$id', to == null ? l.exchangeSetCategoryDeleted(name(id)) : l.exchangeSetCategoryDeletedTo(name(id), name(to))),
    for (final d in s.deletesSkipped)
      (
        'pv_set_kept_${d.id}',
        switch (d.reason) {
          SkipReason.inUse => l.exchangeSetDeleteKeptInUse(name(d.id)),
          SkipReason.missingTarget when d.reassignedTo != null => l.exchangeSetDeleteKeptNoTarget(name(d.id), name(d.reassignedTo!)),
          SkipReason.notInBook => l.exchangeSetDeleteNotInBook(name(d.id)),
          _ => l.exchangeSetDeleteKept(name(d.id)),
        }
      ),
    if (s.rowsRefiled > 0) ('pv_set_rows_refiled', l.exchangeSetRowsRefiled(s.rowsRefiled)),
    if (s.budgetsAdded > 0) ('pv_set_budgets_added', l.exchangeSetBudgetsAdded(s.budgetsAdded)),
    if (s.budgetsReplaced > 0) ('pv_set_budgets_replaced', l.exchangeSetBudgetsReplaced(s.budgetsReplaced)),
    if (s.budgetsRemoved > 0) ('pv_set_budgets_removed', l.exchangeSetBudgetsRemoved(s.budgetsRemoved)),
    if (s.paymentMethodsAdded > 0) ('pv_set_payment_methods_added', l.exchangeSetPaymentMethodsAdded(s.paymentMethodsAdded)),
    if (s.fixedItemsAdded > 0) ('pv_set_fixed_items_added', l.exchangeSetFixedItemsAdded(s.fixedItemsAdded)),
    if (s.rulesAdded > 0) ('pv_set_rules_added', l.exchangeSetRulesAdded(s.rulesAdded)),
  ];
}

class ImportPreviewPage extends StatefulWidget {
  const ImportPreviewPage({super.key, required this.preview, this.fileName});
  final ImportPreview preview;

  /// The picked file's display name (named in a refusal).
  final String? fileName;
  @override
  State<ImportPreviewPage> createState() => _ImportPreviewPageState();
}

class _ImportPreviewPageState extends State<ImportPreviewPage> {
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final theme = Theme.of(context);
    final p = widget.preview;
    final m = p.package.meta;
    final c = p.settingsCounts;
    // the manifest is the file's: read tolerantly (a value of another type or shape reads as absent, never thrown)
    final created = m.str('created_utc');
    final version = m.str('app_version');
    Widget fact(String key, String t, {Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Text(t, key: ValueKey(key), style: theme.textTheme.bodyLarge?.copyWith(color: color)),
        );
    final canImport = !p.sameFile && (p.rows > 0 || p.held > 0);
    final fileLine = created == null
        ? null
        : Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(l.exchangePreviewFile(localDate(context, created), version ?? '?'), style: theme.textTheme.bodySmall),
          );
    final refusal = p.refusal;
    if (refusal != null) {
      // core pass15e: the import would refuse the whole file. One plain sentence (never the core's message), the
      // lines behind it when there are any, and no Import: nothing is saved.
      return Scaffold(
        appBar: AppBar(title: Text(l.exchangePreviewTitle)),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          ?fileLine,
          fact('pv_refused', importRefusalText(l, refusal, file: widget.fileName), color: theme.colorScheme.error),
          if (p.notImported.isNotEmpty)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton(
                key: const ValueKey('pv_not_imported_list'),
                onPressed: () => Navigator.of(context)
                    .push<void>(MaterialPageRoute(builder: (_) => NotImportedPage(entries: p.notImported, preview: true))),
                child: Text(l.exchangeNotImportedShow),
              ),
            ),
          const SizedBox(height: 24),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            FilledButton(key: const ValueKey('import_close'), onPressed: () => Navigator.pop(context), child: Text(l.exchangePreviewClose)),
          ]),
        ]),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(l.exchangePreviewTitle)),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        ?fileLine,
        fact('pv_rows', l.exchangePreviewRows(p.rows)),
        if (p.firstDate != null) fact('pv_dates', l.exchangePreviewDates(localDate(context, p.firstDate), localDate(context, p.lastDate))),
        fact('pv_total', l.exchangePreviewTotal(yen(p.total))),
        for (final e in (p.foreignTotals.entries.toList()..sort((a, b) => a.key.compareTo(b.key))))
          fact('pv_foreign_${e.key}', l.exchangePreviewForeign(e.key, e.value)),
        // every line counts at once (core pass15b); only entries the file itself marks come back marked
        fact('pv_dups', l.exchangePreviewDuplicates(p.possibleDuplicates)),
        if (p.possibleDuplicates > 0) Text(l.exchangePreviewMarkedHint, key: const ValueKey('pv_dups_hint'), style: theme.textTheme.bodySmall),
        if (p.held > 0) fact('pv_held', l.exchangePreviewHeld(p.held)),
        // core pass15d: the dry run's not_imported is exactly what the import will leave out (unreadable lines
        // included): said before the confirm, with the list; nothing is saved until Import
        if (leftOutCount(p.notImported) > 0)
          fact('pv_not_imported', l.exchangePreviewNotImported(leftOutCount(p.notImported)), color: theme.colorScheme.error),
        if (p.notImported.isNotEmpty)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              key: const ValueKey('pv_not_imported_list'),
              onPressed: () => Navigator.of(context)
                  .push<void>(MaterialPageRoute(builder: (_) => NotImportedPage(entries: p.notImported, preview: true))),
              child: Text(l.exchangeNotImportedShow),
            ),
          ),
        if (p.sameFile) fact('pv_same', l.exchangePreviewSameFile, color: theme.colorScheme.error),
        const SizedBox(height: 8),
        Text(
          l.exchangePreviewSettings(
              c['categories'] ?? 0, c['rules'] ?? 0, c['budgets'] ?? 0, c['payment_methods'] ?? 0, c['fixed_items'] ?? 0),
          key: const ValueKey('pv_settings'),
        ),
        // what the file's settings do to this book, as the core's dry run reports it (pass15g `settings`); nothing
        // when it does not
        for (final (k, text) in settingsAppliedLines(l, p.settings, (id) => categoryName(l, id, p.categoryLabels[id] ?? id)))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(text, key: ValueKey(k)),
          ),
        const SizedBox(height: 8),
        Text(l.exchangePreviewKeeps, style: theme.textTheme.bodySmall),
        if (p.restoredWithoutDetails > 0) ...[
          const SizedBox(height: 4),
          Text(l.exchangePreviewNoDetails(p.restoredWithoutDetails),
              key: const ValueKey('pv_no_details'), style: theme.textTheme.bodySmall),
        ],
        const SizedBox(height: 4),
        Text(l.exchangePreviewRephoto, key: const ValueKey('pv_rephoto'), style: theme.textTheme.bodySmall),
        const SizedBox(height: 4),
        Text(l.exchangeNoPhotos, key: const ValueKey('pv_no_photos'), style: theme.textTheme.bodySmall),
        const SizedBox(height: 24),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          TextButton(key: const ValueKey('import_cancel'), onPressed: () => Navigator.pop(context), child: Text(l.shellCancel)),
          const SizedBox(width: 8),
          FilledButton(
            key: const ValueKey('import_confirm'),
            onPressed: canImport ? () => Navigator.pop(context, true) : null,
            child: Text(l.exchangeConfirm),
          ),
        ]),
      ]),
    );
  }
}

/// After an import that left entries out (`not_imported`): how many rows came in, how many entries did not (and how
/// many purchases came without their receipt details), and the way to the list. Pops true for "See the list".
class ImportSummaryDialog extends StatelessWidget {
  const ImportSummaryDialog({super.key, required this.result});
  final ImportResult result;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return AlertDialog(
      key: const ValueKey('import_summary'),
      title: Text(l.exchangeNotImportedTitle),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(l.exchangeImported(result.added), key: const ValueKey('import_summary_added')),
        const SizedBox(height: 8),
        if (leftOutCount(result.notImported) > 0)
          Text(l.exchangeNotImported(leftOutCount(result.notImported)), key: const ValueKey('import_summary_not_imported')),
        if (result.notImported.length > leftOutCount(result.notImported))
          Text(l.exchangeNotImportedDetails(result.notImported.length - leftOutCount(result.notImported)),
              key: const ValueKey('import_summary_no_details')),
        const SizedBox(height: 8),
        Text(l.exchangeNotImportedRest, style: Theme.of(context).textTheme.bodySmall),
      ]),
      actions: [
        TextButton(key: const ValueKey('import_summary_list'), onPressed: () => Navigator.pop(context, true), child: Text(l.exchangeNotImportedShow)),
        FilledButton(key: const ValueKey('import_summary_ok'), onPressed: () => Navigator.pop(context, false), child: Text(l.exchangeNotImportedOk)),
      ],
    );
  }
}

/// Where an entry that was not imported sat in the file, in plain words (core pass15d `location`): a line of the
/// sheet, or the n-th entry of a rows.json section; never an id or the core's text.
String notImportedWhere(AppLocalizations l, NotImported e) {
  if (e.file == 'csv' && e.line != null) return l.exchangeNotImportedLine(e.line!);
  final n = e.index == null || e.index! < 0 ? null : e.index! + 1;
  return switch ((e.section, n)) {
    ('pending', final int n) => l.exchangeNotImportedPending(n),
    ('held', final int n) => l.exchangeNotImportedHeld(n),
    ('lines', final int n) => l.exchangeNotImportedLines(n),
    ('artifacts', final int n) => l.exchangeNotImportedArtifact(n),
    (final String s, null) when e.file == 'rows_json' && const {'pending', 'held', 'lines', 'artifacts'}.contains(s) =>
      l.exchangeNotImportedSection(s),
    _ => l.exchangeNotImportedEntry,
  };
}

/// Why it was not imported, in plain words, by the core's `code` (never the core's text); a code the app does not
/// know gets the generic reason.
String notImportedWhy(AppLocalizations l, NotImportedCode c) => switch (c) {
      NotImportedCode.badDate => l.exchangeWhyDate,
      NotImportedCode.badAmount => l.exchangeWhyAmount,
      NotImportedCode.badClaim => l.exchangeWhyClaim,
      NotImportedCode.badPayment => l.exchangeWhyPayment,
      NotImportedCode.missingCsvLine => l.exchangeWhyMissingLine,
      NotImportedCode.malformedSection => l.exchangeWhyDamaged,
      NotImportedCode.malformedEntry => l.exchangeWhyEntryDamaged,
      NotImportedCode.unknownCurrency => l.exchangeWhyCurrency,
      NotImportedCode.doesNotFit => l.exchangeWhyDoesNotFit,
      NotImportedCode.notPlaced => l.exchangeWhyNotPlaced,
      NotImportedCode.duplicateEntry => l.exchangeWhyDuplicate,
      NotImportedCode.artifactDetailsInvalid => l.exchangeWhyDetails,
      NotImportedCode.unknown => l.exchangeWhyOther,
    };

/// The entries an import left out (or will leave out: [preview]), each with where it was in the file and the plain
/// reason. Read only.
class NotImportedPage extends StatelessWidget {
  const NotImportedPage({super.key, required this.entries, this.preview = false});
  final List<NotImported> entries;
  final bool preview;
  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l.exchangeNotImportedListTitle)),
      body: ListView(key: const ValueKey('not_imported_list'), children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 8), child: Text(preview ? l.exchangeNotImportedListHintPreview : l.exchangeNotImportedListHint)),
        for (final (i, e) in entries.indexed)
          ListTile(
            key: ValueKey('not_imported_$i'),
            title: Text(notImportedWhere(l, e)),
            subtitle: Text(notImportedWhy(l, e.code)),
          ),
      ]),
    );
  }
}
