// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get bookPrevMonth => 'Previous month';

  @override
  String get bookNextMonth => 'Next month';

  @override
  String get bookPickMonth => 'Choose month';

  @override
  String get bookPrevYear => 'Previous year';

  @override
  String get bookNextYear => 'Next year';

  @override
  String get bookTotal => 'Total';

  @override
  String get bookRefunds => 'Refunds';

  @override
  String get bookColDate => 'Date';

  @override
  String get bookColShop => 'Shop';

  @override
  String get bookColCategory => 'Category';

  @override
  String get bookColPayment => 'Payment';

  @override
  String get bookColAmount => 'Amount';

  @override
  String get bookSourceReceipt => 'Receipt';

  @override
  String get bookSourceManual => 'Manual';

  @override
  String get bookSourceImport => 'Import';

  @override
  String get bookSourceFixed => 'Fixed';

  @override
  String get bookEmptyMonth => 'No entries this month.';

  @override
  String get bookNoBook => 'No book yet';

  @override
  String get bookNoBookHint =>
      'The household book could not be opened. Check Settings or restart the app.';

  @override
  String get bookRetry => 'Retry';

  @override
  String get bookPossibleDuplicate => 'Possible duplicate';

  @override
  String get bookKeep => 'Keep';

  @override
  String get bookDrop => 'Drop';

  @override
  String get bookKeptSnack => 'Kept.';

  @override
  String get bookDroppedSnack => 'Dropped.';

  @override
  String get bookDetailTitle => 'Entry';

  @override
  String get bookFieldStatus => 'Status';

  @override
  String get bookStatusPosted => 'Posted';

  @override
  String get bookStatusPending => 'Pending';

  @override
  String get bookFieldSource => 'Source';

  @override
  String get bookFieldClaim => 'Claim';

  @override
  String get bookYes => 'Yes';

  @override
  String get bookFieldNote => 'Note';

  @override
  String get bookReceiptImage => 'Receipt photo';

  @override
  String get bookNoReceiptImage => 'No receipt photo for this entry.';

  @override
  String get bookEdit => 'Edit';

  @override
  String get bookEditUnavailable =>
      'Editing is not available yet. Delete the entry and add it again.';

  @override
  String get bookDelete => 'Delete';

  @override
  String get bookDeleted => 'Entry deleted.';

  @override
  String get bookUndo => 'Undo';

  @override
  String get bookUndone => 'Restored.';

  @override
  String get bookAddEntry => 'Add entry';

  @override
  String get bookAmountHelp => 'Whole yen. Use a minus sign for refunds.';

  @override
  String get bookAmountRequired => 'Enter an amount.';

  @override
  String get bookAmountInvalid => 'Enter a whole number of yen, not zero.';

  @override
  String get bookCategoryRequired => 'Choose a category.';

  @override
  String get bookPaymentRequired => 'Choose a payment method.';

  @override
  String get bookSave => 'Save';

  @override
  String get bookSaved => 'Saved.';

  @override
  String get bookNotSavedTitle => 'Not saved';

  @override
  String bookMonthShort(String month) {
    String _temp0 = intl.Intl.selectLogic(month, {
      '1': 'Jan',
      '2': 'Feb',
      '3': 'Mar',
      '4': 'Apr',
      '5': 'May',
      '6': 'Jun',
      '7': 'Jul',
      '8': 'Aug',
      '9': 'Sep',
      '10': 'Oct',
      '11': 'Nov',
      '12': 'Dec',
      'other': '$month',
    });
    return '$_temp0';
  }

  @override
  String bookPendingRows(int count) {
    return 'Pending ($count)';
  }

  @override
  String bookLoadFailed(String error) {
    return 'Could not load the book: $error';
  }

  @override
  String bookActionFailed(String error) {
    return 'Failed: $error';
  }

  @override
  String bookUndoFailed(String error) {
    return 'Could not undo: $error';
  }

  @override
  String bookSaveFailed(String error) {
    return 'Could not save: $error';
  }

  @override
  String bookRejectedBody(String outcome) {
    return 'The entry was not added (reason: $outcome).';
  }

  @override
  String get bookEditTitle => 'Edit entry';

  @override
  String get bookEdited => 'Changes saved.';

  @override
  String get bookEditUnsupportedTitle => 'Cannot edit this entry';

  @override
  String get bookEditUnsupportedMixed =>
      'This entry was paid with more than one payment method. Editing such entries is not supported yet: delete it and add it again.';

  @override
  String get bookEditUnsupportedForeign =>
      'This entry is in a foreign currency. Editing such entries is not supported yet: delete it and add it again.';

  @override
  String get bookPaymentMixed => 'Mixed';

  @override
  String bookNotConverted(String amounts) {
    return 'plus $amounts, not converted';
  }

  @override
  String get dupMenuItem => 'Find duplicates';

  @override
  String get dupTitle => 'Find duplicates';

  @override
  String get dupUnavailable =>
      'Finding duplicates works once your book has been updated. Nothing was changed.';

  @override
  String dupLoadFailed(String error) {
    return 'Could not look for duplicates: $error';
  }

  @override
  String get dupNone => 'No duplicates found.';

  @override
  String get dupExactTitle => 'Exact copies';

  @override
  String get dupExactHint => 'The same receipt saved more than once.';

  @override
  String dupSavedTimes(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'saved $n times',
      one: 'saved once',
    );
    return '$_temp0';
  }

  @override
  String dupRemoveExtra(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Remove $n extra copies (keep the earliest)…',
      one: 'Remove 1 extra copy (keep the earliest)…',
    );
    return '$_temp0';
  }

  @override
  String get dupExactSheetTitle => 'Remove the extra copies?';

  @override
  String get dupKeepsEarliest =>
      'The earliest saved copy of each receipt stays in the book. These are removed:';

  @override
  String get dupSameSheetTitle => 'Same receipt: remove the others?';

  @override
  String dupKeeps(String entry) {
    return 'Stays in the book: $entry. These are removed:';
  }

  @override
  String dupLeaving(String amount) {
    return '−$amount from your totals';
  }

  @override
  String dupRemoveN(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Remove $n',
      one: 'Remove 1',
    );
    return '$_temp0';
  }

  @override
  String dupRemoved(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Removed $n copies.',
      one: 'Removed 1 copy.',
    );
    return '$_temp0';
  }

  @override
  String get dupContentTitle => 'Same content';

  @override
  String get dupContentHint =>
      'Receipts with the same shop, date, total and items, from different photos.';

  @override
  String dupReceiptN(int n) {
    return 'Receipt $n';
  }

  @override
  String get dupMatch => 'Match';

  @override
  String get dupSame => 'Same';

  @override
  String get dupDiffers => 'Differs';

  @override
  String get dupFieldItems => 'Items';

  @override
  String get dupFieldPhoto => 'Photo';

  @override
  String get dupActionSame => 'Same receipt';

  @override
  String get dupActionSeparate => 'Separate purchases';

  @override
  String get dupActionLater => 'Later';

  @override
  String dupSameLeaves(String amount) {
    return 'Same receipt: −$amount from your totals';
  }

  @override
  String get dupSeparateDone =>
      'Marked as separate purchases. They won\'t be shown again.';

  @override
  String get dupLaterDone => 'Hidden until next time.';

  @override
  String get bookItemsTitle => 'Items';

  @override
  String get bookItemsHint =>
      'Tap an item to move it to another category. Only this receipt changes.';

  @override
  String bookItemMoveTitle(String name, String amount) {
    return 'Move $name ($amount) to:';
  }

  @override
  String bookItemMoved(String amount, String from, String to) {
    return '$amount: $from → $to';
  }

  @override
  String get bookItemUnchanged => 'Nothing changed.';

  @override
  String get bookItemMoveUndone => 'The item is back where it was.';

  @override
  String get bookChangedInBook => 'Changed in the book';

  @override
  String get budgetsTitle => 'Budgets';

  @override
  String get budgetsEdit => 'Edit budgets';

  @override
  String get budgetsSettingsSubtitle => 'A monthly budget for each category';

  @override
  String get budgetsTotal => 'Total monthly budget';

  @override
  String get budgetsFixedNote =>
      'Fixed costs are not listed here. Set them under Summary → Fixed.';

  @override
  String get budgetsNone => 'No budget';

  @override
  String budgetsClearFor(String name) {
    return 'Clear the budget for $name';
  }

  @override
  String get budgetsSaved => 'Budgets saved.';

  @override
  String get budgetsLoadFailed => 'Could not read your budgets.';

  @override
  String get budgetsNoCategories => 'There are no categories to budget yet.';

  @override
  String get budgetsDiscardTitle => 'Discard your changes?';

  @override
  String get budgetsDiscardBody => 'The budgets you typed have not been saved.';

  @override
  String get budgetsKeepEditing => 'Keep editing';

  @override
  String get budgetsDiscard => 'Discard';

  @override
  String budgetsGroupOther(String name) {
    return '$name (other)';
  }

  @override
  String get catTitle => 'Categories';

  @override
  String get catSettingsSubtitle => 'Add, rename or delete categories';

  @override
  String get catIntro => 'Tap a category to rename or delete it.';

  @override
  String get catYours => 'Your categories';

  @override
  String get catFixedNote =>
      'Fixed costs are set under Summary → Fixed. They have no budget here.';

  @override
  String get catLoadFailed => 'Could not read your categories.';

  @override
  String get catAdd => 'Add a category';

  @override
  String get catAddTitle => 'New category';

  @override
  String get catName => 'Name';

  @override
  String get catGroup => 'Group';

  @override
  String get catGroupNone => 'No group';

  @override
  String get catAddConfirm => 'Add';

  @override
  String catAdded(String name) {
    return 'Added $name.';
  }

  @override
  String get catErrName => 'Type a name.';

  @override
  String get catErrSameName => 'There is already a category with this name.';

  @override
  String get catAddRefused =>
      'This category could not be added. Please try again.';

  @override
  String get catRename => 'Rename';

  @override
  String catRenameTitle(String name) {
    return 'Rename $name';
  }

  @override
  String get catRenameConfirm => 'Save';

  @override
  String catRenamed(String name) {
    return 'Renamed to $name.';
  }

  @override
  String get catDelete => 'Delete';

  @override
  String catDeleteTitle(String name) {
    return 'Delete $name?';
  }

  @override
  String get catDeleteMoveTo => 'Move its entries to';

  @override
  String get catDeleteCounting => 'Counting entries…';

  @override
  String catDeleteCount(int count, String target) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count entries will move to $target.',
      one: '1 entry will move to $target.',
      zero: 'No entries are filed under it.',
    );
    return '$_temp0';
  }

  @override
  String get catDeleteRules =>
      'Its rules and its budget go with it: rules file into the new category, the budget is removed.';

  @override
  String get catDeleteConfirm => 'Delete';

  @override
  String catDeleted(int count, String name) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Deleted $name. $count entries moved.',
      one: 'Deleted $name. 1 entry moved.',
      zero: 'Deleted $name.',
    );
    return '$_temp0';
  }

  @override
  String get catNoTarget =>
      'Add another category first: the entries need somewhere to go.';

  @override
  String get catBudgetNone => 'No budget';

  @override
  String get catRules => 'Rules';

  @override
  String get catRulesSubtitle =>
      '\"Always file this as that\": see and delete your rules';

  @override
  String get catClose => 'Close';

  @override
  String get catFailed => 'That did not work. Nothing was changed.';

  @override
  String get catUndo => 'Undo';

  @override
  String get catUndone => 'Undone.';

  @override
  String get catUndoFailed => 'Could not undo.';

  @override
  String budgetSheetTitle(String name) {
    return 'Budget for $name';
  }

  @override
  String budgetFrom(String month) {
    return 'From $month on. Earlier months keep their budget.';
  }

  @override
  String get budgetAmount => 'Monthly budget';

  @override
  String get budgetSave => 'Save';

  @override
  String get budgetClear => 'Clear';

  @override
  String get budgetClose => 'Close';

  @override
  String get budgetErrAmount => 'Type an amount, or tap Clear for no budget.';

  @override
  String get budgetSaved => 'Budget saved.';

  @override
  String get budgetCleared => 'Budget cleared.';

  @override
  String get budgetFixed =>
      'This is a fixed cost. Set it under Summary → Fixed.';

  @override
  String get budgetCantClear =>
      'Clearing a budget is not possible yet. The budget was left as it was.';

  @override
  String get budgetSet => '— Set';

  @override
  String get budgetEmpty =>
      'No budgets yet. Set a monthly budget per category to see what is left.';

  @override
  String get budgetEmptyButton => 'Set budgets';

  @override
  String get chatTitle => 'Chat';

  @override
  String get chatEmpty =>
      'Ask about your household book.\nFor example: “How much did I spend on food this month?”';

  @override
  String get chatInputHint => 'Message';

  @override
  String get chatAnswerHint => 'Answer the question';

  @override
  String get chatSend => 'Send';

  @override
  String get chatStop => 'Stop';

  @override
  String chatThinking(int seconds) {
    return 'Thinking… $seconds s';
  }

  @override
  String get chatWorking => 'Working…';

  @override
  String get chatStopped => 'Stopped.';

  @override
  String get chatConfirm => 'Confirm';

  @override
  String get chatCancel => 'Cancel';

  @override
  String get chatConfirmHint => 'Nothing changes until you tap Confirm.';

  @override
  String get chatAwaitingConfirm => 'Tap Confirm or Cancel on the card first.';

  @override
  String get chatStateDone => 'Saved';

  @override
  String get chatStateLookedUp => 'Looked up';

  @override
  String get chatStateApplying => 'Saving…';

  @override
  String get chatStateDeclined => 'Cancelled. Nothing was changed.';

  @override
  String chatStateFailed(String detail) {
    return 'Could not do this: $detail';
  }

  @override
  String get chatToolPeriod => 'Look up totals';

  @override
  String get chatToolAppStatus => 'Check the app status';

  @override
  String get chatFieldProcessing => 'Being read';

  @override
  String get chatFieldWaitingReview => 'Waiting for review';

  @override
  String get chatFieldSavedToday => 'Saved today';

  @override
  String get chatToolManual => 'Add a purchase';

  @override
  String get chatToolRuleAdd => 'New category rule';

  @override
  String get chatToolRuleRemove => 'Remove a category rule';

  @override
  String chatToolOther(String name) {
    return 'Action: $name';
  }

  @override
  String get chatFieldPeriod => 'Period';

  @override
  String get chatFieldTotal => 'Total';

  @override
  String get chatFieldDate => 'Date';

  @override
  String get chatFieldAmount => 'Amount';

  @override
  String get chatFieldCategory => 'Category';

  @override
  String get chatFieldStore => 'Shop';

  @override
  String get chatFieldPayment => 'Payment';

  @override
  String get chatFieldNote => 'Note';

  @override
  String get chatFieldRule => 'Rule';

  @override
  String get chatFieldWhy => 'Why';

  @override
  String get chatFieldNewCategory => 'New category';

  @override
  String chatPeriodRange(String from, String to) {
    return '$from – $to';
  }

  @override
  String get chatPastNone =>
      'No past purchases change. The rule applies from now on.';

  @override
  String chatPastApply(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Also re-file $count past purchases',
      one: 'Also re-file 1 past purchase',
    );
    return '$_temp0';
  }

  @override
  String get chatPastApplyHint => 'Off: only new receipts follow the rule.';

  @override
  String get chatPayCash => 'Cash';

  @override
  String get chatPayCard => 'Credit card';

  @override
  String get chatPayQr => 'QR payment';

  @override
  String get chatPayEmoney => 'E-money';

  @override
  String get chatPossibleDuplicate =>
      'This looks like a purchase that is already in the book. Check it in Book.';

  @override
  String chatNotAvailable(String detail) {
    return 'Chat is not available: $detail';
  }

  @override
  String get chatNoEngine => 'the model runtime is not running';

  @override
  String get chatModelError => 'The model could not answer. Please try again.';

  @override
  String get chatParseError =>
      'The model\'s reply could not be read. Please try rewording your message.';

  @override
  String get chatRawJson => 'Raw JSON';

  @override
  String chatDevStats(
    int tokens,
    String tps,
    int prompt,
    int cached,
    String restored,
  ) {
    return '$tokens tokens · $tps tok/s · prompt $prompt · cached $cached · state restored: $restored';
  }

  @override
  String chatLoadingModel(int seconds) {
    return 'Loading model… $seconds s';
  }

  @override
  String get chatGettingReady => 'Getting chat ready…';

  @override
  String get chatNoModel =>
      'The model file is not on this device yet. See the Settings tab for where to put it.';

  @override
  String chatDevProfile(String sample, String decode) {
    return 'sampling $sample% · decode $decode%';
  }

  @override
  String get chatTitleExperimental => 'Chat (Experimental)';

  @override
  String get chatEmptyExperimental =>
      'Experimental: ask about your household book, record a purchase or change how purchases are filed. The assistant can look up totals and propose changes; nothing is saved until you tap Confirm, and it can make mistakes.';

  @override
  String get chatStatusPending => 'Not saved yet — confirm above';

  @override
  String get chatStatusSaved => 'Saved';

  @override
  String get chatStatusCancelled => 'Cancelled';

  @override
  String get chatStatusNotSaved => 'Not saved';

  @override
  String chatNeedDetail(String detail) {
    return 'I need more detail: $detail';
  }

  @override
  String get chatProblemAmount => 'the amount in yen';

  @override
  String get chatProblemCategory => 'which category';

  @override
  String get chatProblemDate => 'the date';

  @override
  String get chatProblemPeriod => 'which period (e.g. this month)';

  @override
  String get chatProblemMonth => 'which month';

  @override
  String get chatProblemYear => 'which year';

  @override
  String get chatProblemCondition => 'which items or shops this is about';

  @override
  String get chatProblemRuleOp => 'whether to add or remove the rule';

  @override
  String get chatProblemPayment => 'how you paid';

  @override
  String get chatProblemOther => 'what you would like to do';

  @override
  String get chatListSeparator => ', ';

  @override
  String get chatPossibleDuplicateCounted =>
      'Counted. It may repeat a purchase already in the book: Book > Find duplicates can tidy it.';

  @override
  String get chatFieldPast => 'Past purchases';

  @override
  String chatFitCategories(int count) {
    return 'Chat can\'t start: you have too many categories for the chat ($count). Reading receipts still works.';
  }

  @override
  String get chatFitMessage =>
      'This message is too long for the chat. Please send a shorter one.';

  @override
  String get chatExperimental => 'Experimental';

  @override
  String get chatExplainPurpose =>
      'The AI model reads your receipts and answers questions about your own records, right on this iPhone. Nothing leaves the phone.';

  @override
  String chatExplainSize(String size) {
    return 'The AI model is $size. Wi-Fi is recommended for the download.';
  }

  @override
  String get chatExperimentalNote =>
      'Chat is experimental. It answers questions about your own records only and gives no financial, tax or legal advice. Answers may be wrong, so check figures in the Book.';

  @override
  String get correctionTitle => 'Correct / save';

  @override
  String get correctionMerchant => 'Shop';

  @override
  String get correctionDate => 'Date (YYYY-MM-DD)';

  @override
  String get correctionTotal => 'Total (¥)';

  @override
  String get correctionRegistration => 'Registration number (T + 13 digits)';

  @override
  String get correctionCategory => 'Category';

  @override
  String get correctionPayment => 'Payment';

  @override
  String correctionItems(int count) {
    return 'Items ($count)';
  }

  @override
  String get correctionItemName => 'Name';

  @override
  String get correctionItemYen => '¥';

  @override
  String get correctionItemTax => '%';

  @override
  String get correctionAddItem => 'Add item';

  @override
  String get correctionSave => 'Save';

  @override
  String get correctionDiscard => 'Discard';

  @override
  String get correctionErrWholeYen => 'whole yen amount';

  @override
  String get correctionErrDate => 'date YYYY-MM-DD';

  @override
  String get correctionErrRegistration => 'T + 13 digits, or empty';

  @override
  String get correctionErrYen => 'yen';

  @override
  String get correctionErrPercent => '%';

  @override
  String get correctionErrRequired => 'required';

  @override
  String get correctionErrComposing => 'finish typing first';

  @override
  String get correctionFixFields => 'Fix the marked fields';

  @override
  String get correctionNotSavedTitle => 'Not saved to the book';

  @override
  String correctionNotSavedBody(String detail) {
    return 'The household book is not open ($detail).';
  }

  @override
  String get correctionSaveFailedTitle => 'Could not save to the book';

  @override
  String get correctionSavedTitle => 'Saved';

  @override
  String correctionSavedBody(String shop, String total, String date) {
    return 'Added to the book: $shop $total on $date.';
  }

  @override
  String get correctionDupTitle => 'Possible duplicate';

  @override
  String correctionDupBody(
    String shop,
    String total,
    String date,
    String oldShop,
    String oldTotal,
    String oldDate,
  ) {
    return '$shop $total on $date looks like an earlier purchase:\n$oldShop $oldTotal on $oldDate.\n\nIt is held (not counted) until you choose.';
  }

  @override
  String get correctionDupDrop => 'Drop';

  @override
  String get correctionDupKeep => 'Keep';

  @override
  String get correctionKeptTitle => 'Kept';

  @override
  String get correctionKeptBody =>
      'Added to the book, marked as a possible duplicate.';

  @override
  String get correctionDroppedTitle => 'Dropped';

  @override
  String get correctionDroppedBody => 'Not added to the book.';

  @override
  String get correctionDecisionFailedTitle => 'Decision failed';

  @override
  String correctionDecisionFailedBody(String detail) {
    return 'The receipt stays held (not counted). Decide it later on the Book page.\n$detail';
  }

  @override
  String correctionOutcomeTitle(String outcome) {
    return 'Book: $outcome';
  }

  @override
  String get errBookAnswer =>
      'Something went wrong reading the book. Nothing was changed.';

  @override
  String get errReasonBookAnswer =>
      'something went wrong reading the book. Nothing was changed.';

  @override
  String get errReasonStorage => 'your phone is out of storage.';

  @override
  String get errReasonFile => 'a file could not be read or saved.';

  @override
  String get errReasonUnexpected => 'something went wrong. Please try again.';

  @override
  String get errReasonBookNotUpdated =>
      'your book has not finished updating yet. Nothing was changed.';

  @override
  String get exchangeExport => 'Export';

  @override
  String get exchangeImport => 'Import';

  @override
  String get exchangeHint =>
      'You choose where the file goes, in Files. Nothing is uploaded.';

  @override
  String get exchangeExportTitle => 'Export the book';

  @override
  String get exchangeKindBook => 'Book and settings (.chobo.zip)';

  @override
  String get exchangeKindBookHint =>
      'This app can import it again. The sheet inside opens in a spreadsheet.';

  @override
  String get exchangeKindCsv => 'Sheet only (.csv)';

  @override
  String get exchangeKindCsvHint =>
      'For a spreadsheet app. This app cannot import it back.';

  @override
  String get exchangeWithPassword => 'With password';

  @override
  String get exchangePasswordNote =>
      'Only this app can open a password-protected file.';

  @override
  String get exchangeContinue => 'Continue';

  @override
  String get exchangeSetPasswordTitle => 'Set a password';

  @override
  String get exchangePassword => 'Password';

  @override
  String get exchangePasswordAgain => 'Password again';

  @override
  String get exchangeShowPassword => 'Show password';

  @override
  String get exchangeHidePassword => 'Hide password';

  @override
  String exchangeTooShort(int n) {
    return 'At least $n characters.';
  }

  @override
  String get exchangeMismatch => 'The two passwords are different.';

  @override
  String get exchangeStrengthFair => 'Strength: fair. Longer is stronger.';

  @override
  String get exchangeStrengthGood => 'Strength: good.';

  @override
  String get exchangeStrengthStrong => 'Strength: strong.';

  @override
  String get exchangeForgetTitle => 'Keep this password safe';

  @override
  String get exchangeForgetBody =>
      'If you forget this password, nobody can open the file: not you, not this app, not anyone. It cannot be recovered or reset.';

  @override
  String get exchangeForgetOk => 'I understand, save';

  @override
  String exchangeSaved(String name) {
    return '$name: Saved';
  }

  @override
  String get exchangeOpenPasswordTitle => 'This file has a password';

  @override
  String get exchangeWrongPassword =>
      'Wrong password, or the file is damaged. Try again.';

  @override
  String get exchangeOpen => 'Open';

  @override
  String get exchangeNotABook => 'This is not a book file from this app.';

  @override
  String get exchangeNewer =>
      'This file was made by a newer version of this app. Update the app, then import it.';

  @override
  String get exchangeDamaged => 'This file is damaged and cannot be imported.';

  @override
  String get exchangeProtectedUnsupported =>
      'This file has a password. This version of the app cannot open password-protected files yet.';

  @override
  String get exchangeEmptyPassword => 'Enter the password.';

  @override
  String get exchangeInvalidPassword =>
      'This password contains characters that cannot be used. Type it again.';

  @override
  String get exchangeNoMemory =>
      'Not enough memory for the password step. Close other apps and try again.';

  @override
  String get exchangeFileAccess =>
      'Could not read or write the temporary file. Check the free space and try again.';

  @override
  String get exchangeContainerFailed =>
      'The password step could not finish. Try again.';

  @override
  String exchangeFailed(String detail) {
    return 'Could not finish: $detail';
  }

  @override
  String get exchangeNoBook => 'The book is not open.';

  @override
  String get exchangePreviewTitle => 'Check before importing';

  @override
  String exchangePreviewFile(String date, String version) {
    return 'File made $date (app version $version)';
  }

  @override
  String exchangePreviewRows(int n) {
    return 'Rows to add: $n';
  }

  @override
  String exchangePreviewDates(String from, String to) {
    return 'Dates: $from to $to';
  }

  @override
  String exchangePreviewTotal(String amount) {
    return 'Total: $amount';
  }

  @override
  String exchangePreviewDuplicates(int n) {
    return 'Marked as possible duplicates in the file: $n';
  }

  @override
  String exchangePreviewHeld(int n) {
    return 'Rows set aside (unknown category or payment method): $n';
  }

  @override
  String get exchangePreviewSameFile =>
      'This file was already imported into this book. No rows would be added.';

  @override
  String exchangePreviewSettings(
    int categories,
    int rules,
    int budgets,
    int methods,
    int fixed,
  ) {
    return 'Settings added or updated: $categories categories, $rules rules, $budgets budgets, $methods payment methods, $fixed fixed costs.';
  }

  @override
  String exchangePreviewForeign(String currency, String amount) {
    return 'plus $currency $amount, not converted';
  }

  @override
  String get exchangePreviewKeeps => 'Nothing in this book is removed.';

  @override
  String exchangePreviewNoDetails(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n rows will be restored without their details.',
      one: '1 row will be restored without its details.',
    );
    return '$_temp0';
  }

  @override
  String get exchangePreviewRephoto =>
      'A receipt photographed again after a restore is not recognised as a duplicate.';

  @override
  String get exchangeNoPhotos => 'Receipt photos are not included in the file.';

  @override
  String get exchangeConfirm => 'Import';

  @override
  String exchangeImported(int n) {
    return 'Imported $n rows.';
  }

  @override
  String get exchangeUndo => 'Undo';

  @override
  String get exchangeUndone => 'Import undone.';

  @override
  String get exchangeReceiptText => 'Text read from receipts';

  @override
  String get exchangeTextMasked => 'Hide private numbers';

  @override
  String get exchangeTextMaskedHint =>
      'Numbers such as card or phone numbers are hidden.';

  @override
  String get exchangeTextFull => 'All text';

  @override
  String get exchangeTextFullHint =>
      'As it was read, card and phone numbers included.';

  @override
  String get exchangeTextNone => 'No text';

  @override
  String get exchangeTextNoneHint =>
      'The read text is left out. Your purchases are exported as usual.';

  @override
  String get exchangePreviewMarkedHint =>
      'They come back marked. You decide on each one in the Book. Every other row is added.';

  @override
  String exchangeNotImported(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n entries were not imported.',
      one: '1 entry was not imported.',
    );
    return '$_temp0';
  }

  @override
  String get exchangeNotImportedTitle => 'Import finished';

  @override
  String get exchangeNotImportedRest =>
      'Everything else in the file was imported.';

  @override
  String get exchangeNotImportedShow => 'See the list';

  @override
  String get exchangeNotImportedOk => 'OK';

  @override
  String get exchangeNotImportedListTitle => 'Not imported';

  @override
  String get exchangeNotImportedListHint =>
      'These entries of the file were left out. Your book has everything else. You can add one by hand if you need it.';

  @override
  String exchangeNotImportedLine(int line) {
    return 'Line $line of the sheet';
  }

  @override
  String exchangeNotImportedPending(int n) {
    return 'Entry not counted yet (no. $n)';
  }

  @override
  String exchangeNotImportedHeld(int n) {
    return 'Possible duplicate (no. $n)';
  }

  @override
  String get exchangeNotImportedEntry => 'An entry of the file';

  @override
  String get exchangeWhyDate => 'The date cannot be read.';

  @override
  String get exchangeWhyAmount => 'The amount cannot be read.';

  @override
  String get exchangeWhyCurrency => 'Its currency is not one this book knows.';

  @override
  String get exchangeWhyPayment =>
      'Its payment split cannot be read or does not add up.';

  @override
  String get exchangeWhyDamaged => 'This part of the file is damaged.';

  @override
  String get exchangeWhyDoesNotFit =>
      'It does not fit this book (a category, payment method, fixed cost, amount or rate).';

  @override
  String get exchangeWhyOther => 'It could not be read.';

  @override
  String exchangePreviewNotImported(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n entries will not be imported.',
      one: '1 entry will not be imported.',
    );
    return '$_temp0';
  }

  @override
  String exchangeNotImportedDetails(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n purchases came in without their receipt details.',
      one: '1 purchase came in without its receipt details.',
    );
    return '$_temp0';
  }

  @override
  String get exchangeNotImportedListHintPreview =>
      'These entries of the file will be left out. Everything else will be imported. You can add one by hand later if you need it.';

  @override
  String exchangeNotImportedLines(int n) {
    return 'Line details in the file (no. $n)';
  }

  @override
  String exchangeNotImportedArtifact(int n) {
    return 'Receipt details (no. $n)';
  }

  @override
  String exchangeNotImportedSection(String section) {
    String _temp0 = intl.Intl.selectLogic(section, {
      'pending': 'All entries not counted yet',
      'held': 'All possible duplicates',
      'artifacts': 'All receipt details',
      'lines': 'All line details',
      'other': 'A part of the file',
    });
    return '$_temp0';
  }

  @override
  String get exchangeWhyClaim => 'The claim mark (請求) cannot be read.';

  @override
  String get exchangeWhyMissingLine =>
      'Its line is missing from the sheet (the file was cut short or edited).';

  @override
  String get exchangeWhyEntryDamaged => 'This entry is damaged or incomplete.';

  @override
  String get exchangeWhyNotPlaced => 'It could not be saved in this book.';

  @override
  String get exchangeWhyDuplicate =>
      'It is in the file twice. The first one was used.';

  @override
  String get exchangeWhyDetails =>
      'The purchase was imported, but without its receipt details (they do not add up).';

  @override
  String get exchangePreviewRefusedNotUpdated =>
      'This file cannot be imported yet: your book has not finished updating. Nothing was saved.';

  @override
  String get exchangePreviewRefusedLines =>
      'This file cannot be imported: some of its lines cannot be read. Nothing was saved.';

  @override
  String get exchangePreviewRefusedAgain =>
      'This file cannot be imported again right now. Nothing was saved.';

  @override
  String get exchangePreviewRefused =>
      'This file cannot be imported into this book. Nothing was saved.';

  @override
  String get exchangePreviewClose => 'Close';

  @override
  String exchangeSetCategoriesAdded(int n, String names) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n categories added: $names',
      one: '1 category added: $names',
    );
    return '$_temp0';
  }

  @override
  String exchangeSetCategoryDeleted(String name) {
    return 'Category $name is deleted (the file deletes it and this book does not use it).';
  }

  @override
  String exchangeSetCategoryDeletedTo(String name, String target) {
    return 'Category $name is deleted (the file deletes it and this book does not use it). The file\'s entries in it go to $target.';
  }

  @override
  String exchangeSetDeleteKeptInUse(String name) {
    return 'Category $name was deleted in the file but is used in this book: kept.';
  }

  @override
  String exchangeSetDeleteKeptNoTarget(String name, String target) {
    return 'Category $name was deleted in the file, but $target, where its entries would go, is not here: kept.';
  }

  @override
  String exchangeSetDeleteNotInBook(String name) {
    return 'Category $name was deleted in the file; this book does not have it.';
  }

  @override
  String exchangeSetDeleteKept(String name) {
    return 'Category $name was deleted in the file but is kept in this book.';
  }

  @override
  String exchangeSetRowsRefiled(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n entries already in this book move to another category.',
      one: '1 entry already in this book moves to another category.',
    );
    return '$_temp0';
  }

  @override
  String exchangeSetBudgetsAdded(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n budgets added',
      one: '1 budget added',
    );
    return '$_temp0';
  }

  @override
  String exchangeSetBudgetsReplaced(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n budgets replaced',
      one: '1 budget replaced',
    );
    return '$_temp0';
  }

  @override
  String exchangeSetBudgetsRemoved(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n budgets removed',
      one: '1 budget removed',
    );
    return '$_temp0';
  }

  @override
  String exchangeSetPaymentMethodsAdded(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n payment methods added',
      one: '1 payment method added',
    );
    return '$_temp0';
  }

  @override
  String exchangeSetFixedItemsAdded(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n fixed costs added',
      one: '1 fixed cost added',
    );
    return '$_temp0';
  }

  @override
  String exchangeSetRulesAdded(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n rules added',
      one: '1 rule added',
    );
    return '$_temp0';
  }

  @override
  String exchangeRefusedTooLarge(String file) {
    return '“$file” is too large or too complex to import. Nothing was changed.';
  }

  @override
  String exchangeRefusedDamaged(String file) {
    return '“$file” is damaged and cannot be imported. Nothing was changed.';
  }

  @override
  String exchangeRefusedNewer(String file) {
    return '“$file” was made by a newer version of this app. Update the app, then import it. Nothing was changed.';
  }

  @override
  String exchangeRefusedNotABook(String file) {
    return '“$file” is not a book file from this app. Nothing was changed.';
  }

  @override
  String get exchangeExportTooLarge =>
      'This book is too large to save as one file. Nothing was saved.';

  @override
  String get exchangePreviewRefusedTooLarge =>
      'This file is too large or too complex to import. Nothing was saved.';

  @override
  String get exchangeBigTitle => 'A large book';

  @override
  String get exchangeBigBody =>
      'This book is larger than this version can read back in one file.';

  @override
  String get exchangeExportAnyway => 'Export anyway';

  @override
  String get exchangeBigPeriodHint =>
      'You can save one part of it per file instead: a year, a half-year or a month.';

  @override
  String get exchangeBigFileBody =>
      'This file would be larger than this version can read back in one go.';

  @override
  String get exchangeExportPeriod => 'Export one period…';

  @override
  String get exchangeChoosePeriod => 'Which period?';

  @override
  String exchangePeriodYear(String year) {
    return '$year';
  }

  @override
  String exchangePeriodFirstHalf(String year) {
    return '$year, January–June';
  }

  @override
  String exchangePeriodSecondHalf(String year) {
    return '$year, July–December';
  }

  @override
  String exchangePeriodItem(String period, int n) {
    return '$period: $n entries';
  }

  @override
  String get exchangeMonthTooLarge =>
      'This month is too large to export in one file in this version.';

  @override
  String get exchangeTooLargeForOneFile =>
      'This file is too large to import in one go. Export it by year instead.';

  @override
  String get modelSwitchTitle => 'AI model on this phone';

  @override
  String modelSizeFree(String size, String free) {
    return 'Model $size · $free free on this phone';
  }

  @override
  String modelSizeFreeUnknown(String size) {
    return 'Model $size · free space unknown';
  }

  @override
  String get modelStateOn => 'On · loaded';

  @override
  String modelStateLoading(String secs) {
    return 'On · loading… $secs s';
  }

  @override
  String get modelStateOnNotLoaded => 'On · not loaded yet';

  @override
  String get modelStateOff => 'Off · the file stays on the phone';

  @override
  String get modelStateMissing => 'Not on this phone yet';

  @override
  String get modelOffNote =>
      'AI is off. Scans still read the photo; you type what is missing. Chat needs the model.';

  @override
  String get modelMissingNote =>
      'Without the model, scans still read the photo; you type what is missing. Chat needs the model.';

  @override
  String get modelGet => 'Get the model';

  @override
  String get modelCheckAgain => 'Check again';

  @override
  String get modelCheckAgainHint =>
      '“Check again” looks for the model file on this phone again, for example after you copied it.';

  @override
  String modelDeleteButton(String size) {
    return 'Delete model file (frees $size)';
  }

  @override
  String get modelDeleteTitle => 'Delete the model file?';

  @override
  String modelDeleteBody(String model, String size) {
    return 'This deletes from this phone:\n• the AI model ($model, $size)\n• its checksum file\n• the student add-on, if it is there\n• the saved prompt states\n\nYour receipts, their photos and the book stay.\n\nTo use AI again, the model must be copied back ($size): by cable from the Mac, or with “Import model from Files”.';
  }

  @override
  String get modelDeleteConfirm => 'Delete model file';

  @override
  String modelDeleted(String size) {
    return 'Model file deleted. $size freed.';
  }

  @override
  String modelAdapterButton(String size) {
    return 'Remove student add-on ($size)';
  }

  @override
  String get modelAdapterTitle => 'Remove the student add-on?';

  @override
  String modelAdapterBody(String size) {
    return 'This deletes adapter.gguf ($size) from this phone. The base model stays and reads receipts on its own. The next load checks the model file again (this takes a little longer once).\n\nTo get the add-on back, copy it by cable from the Mac.';
  }

  @override
  String get modelAdapterConfirm => 'Remove';

  @override
  String get modelAdapterRemoved => 'Student add-on removed.';

  @override
  String get modelGetTitle => 'Get the model';

  @override
  String modelGetIntro(String file, String size) {
    return 'The AI model is one file: $file ($size). It stays on this phone; nothing is sent anywhere.';
  }

  @override
  String get modelCableTitle => 'By cable from the Mac (for now)';

  @override
  String get modelCableBody =>
      'For now the model is copied by cable from the Mac: connect this iPhone, open the app once, and on the Mac run tools/push-model.sh. Then tap “Check again”.';

  @override
  String get modelFilesTitle => 'Import from Files';

  @override
  String get modelFilesBody =>
      'If the model file is in the Files app on this iPhone, you can import it. While it is copied it is on the phone twice for a moment.';

  @override
  String get modelImport => 'Import model from Files';

  @override
  String modelImportProgress(String done, String total) {
    return 'Copying… $done of $total';
  }

  @override
  String get modelImportCancel => 'Stop';

  @override
  String get modelImportDone =>
      'Model imported and checked. It is loading now.';

  @override
  String get modelImportNotGguf =>
      'This is not a model file (GGUF). Nothing was copied.';

  @override
  String get modelImportWrong =>
      'This is not the model this app expects (its checksum differs). The copy was removed.';

  @override
  String get modelImportNoSpace =>
      'The phone ran out of space during the copy. The partial copy was removed; nothing else changed.';

  @override
  String modelImportFailed(String detail) {
    return 'The import failed: $detail';
  }

  @override
  String get modelImportCancelled =>
      'Import stopped. The partial copy was removed.';

  @override
  String get spaceTightTitle => 'Space is tight';

  @override
  String spaceTightBody(String free, String need, String left) {
    return '$free free. The model needs $need, so about $left would be left. The phone may get slow when it is almost full.';
  }

  @override
  String get spaceContinue => 'Continue';

  @override
  String get spaceNotNow => 'Not now';

  @override
  String get spaceShortTitle => 'Not enough space';

  @override
  String spaceShortBody(String free, String need, String toFree) {
    return '$free free, the model needs $need. Free at least $toFree (Settings › General › iPhone Storage), then try again.';
  }

  @override
  String get modelDeviceTooSmall =>
      'AI reading needs an iPhone with 6 GB of memory or more. You can still make entries by hand.';

  @override
  String get modelLoadFailed =>
      'The AI model could not start on this phone. You can still make entries by hand.';

  @override
  String get modelTryAgain => 'Try again';

  @override
  String get scanNoAiOff =>
      'AI is off. Photos are still read; you fill in what is missing.';

  @override
  String get scanNoAiMissing =>
      'Model not on this phone yet. Photos are still read; you fill in what is missing.';

  @override
  String get scanStageNoAi => 'Fill in';

  @override
  String get reviewNoAi =>
      'The date and the registration number are filled in where the app found them. Please type the rest.';

  @override
  String get chatNeedsModel =>
      'Chat needs the AI model. It is off or not on this phone yet.';

  @override
  String get chatOpenModelSettings => 'AI model settings';

  @override
  String get scanDelete => 'Delete';

  @override
  String get scanDeleteTitle => 'Delete this scan?';

  @override
  String get scanDeleteBody =>
      'The photo, the text read from it and the result are deleted from this phone. Deleting the photo cannot be undone.';

  @override
  String scanDeleteLinked(String store, String amount, String date) {
    return 'It was saved to the book: $store $amount ($date).';
  }

  @override
  String get scanDeleteAlsoRow => 'Also remove it from the book';

  @override
  String get scanDeleteAlsoRowNote =>
      'The book entry can be undone right after.';

  @override
  String get scanDeleted => 'Scan deleted.';

  @override
  String get scanDeletedWithRow => 'Scan deleted and removed from the book.';

  @override
  String get scanDeleteBusy => 'This receipt is still being processed.';

  @override
  String get scanUndoneRow =>
      'The book entry is back. The photo stays deleted.';

  @override
  String get bookEditDeleteTitle => 'Delete this entry?';

  @override
  String get bookEditDeleteBody =>
      'It is removed from the book. You can undo it right after.';

  @override
  String get scanStageTooLong => 'Too long: please check';

  @override
  String get reviewTooLong =>
      'This receipt is too long to read fully. Please check and complete it.';

  @override
  String nameCategory(String id) {
    String _temp0 = intl.Intl.selectLogic(id, {
      'food': 'Groceries',
      'treats': 'Treats & snacks',
      'dining_out': 'Dining out',
      'daily_goods': 'Household goods',
      'hobbies': 'Hobbies & fun',
      'beauty': 'Beauty & haircuts',
      'clothing': 'Clothing',
      'leisure': 'Leisure & outings',
      'medical': 'Medical',
      'social': 'Social & gifts',
      'transport': 'Transport',
      'children': 'Children',
      'fixed_costs': 'Fixed costs',
      'housing': 'Housing',
      'utilities': 'Utilities',
      'communication': 'Phone & internet',
      'insurance': 'Insurance',
      'taxes_pension': 'Taxes & pension',
      'other': 'Other',
    });
    return '$_temp0';
  }

  @override
  String namePayment(String id) {
    String _temp0 = intl.Intl.selectLogic(id, {
      'cash': 'Cash',
      'card': 'Credit card',
      'qr': 'QR payment',
      'emoney': 'E-money',
      'other': 'Other',
    });
    return '$_temp0';
  }

  @override
  String nameItemType(String type) {
    String _temp0 = intl.Intl.selectLogic(type, {
      'non_alcoholic': 'non-alcoholic drinks',
      'cooking_alcohol': 'cooking alcohol',
      'alcohol': 'alcohol',
      'tobacco': 'tobacco',
      'medicine': 'medicine',
      'baby': 'baby goods',
      'coffee': 'coffee',
      'sweets_snacks': 'sweets & snacks',
      'other': '$type',
    });
    return '$_temp0';
  }

  @override
  String nameShopType(String type) {
    String _temp0 = intl.Intl.selectLogic(type, {
      'children_shop': 'children\'s shop',
      'convenience': 'convenience store',
      'restaurant_cafe': 'restaurant or café',
      'bakery': 'bakery',
      'fuel_station': 'fuel station',
      'parking': 'parking',
      'taxi': 'taxi',
      'rail_bus_air': 'train or bus',
      'toll_road': 'toll road',
      'post_office': 'post office',
      'bookshop': 'bookshop',
      'hundred_yen': '100-yen shop',
      'home_center': 'home centre',
      'electronics': 'electronics store',
      'stationery': 'stationery shop',
      'clothing': 'clothing store',
      'leisure': 'leisure facility',
      'hobby_venue': 'entertainment venue',
      'hotel': 'hotel',
      'personal_care': 'clinic or pharmacy',
      'beauty_salon': 'hair salon',
      'government_fee': 'public office fee',
      'drugstore': 'drugstore',
      'supermarket': 'supermarket',
      'department_store': 'department store',
      'car_bicycle_shop': 'car or bicycle shop',
      'liquor_shop': 'liquor shop',
      'food_shop': 'food shop',
      'sweets_gift': 'sweets & gift shop',
      'other': '$type',
    });
    return '$_temp0';
  }

  @override
  String ruleCondItemWord(String word) {
    return 'item name contains “$word”';
  }

  @override
  String ruleCondItemType(String type) {
    return 'item type: $type';
  }

  @override
  String ruleCondShop(String shop) {
    return 'shop “$shop”';
  }

  @override
  String ruleCondShopType(String type) {
    return 'shop type: $type';
  }

  @override
  String ruleCondTaxRate(String rate) {
    return '$rate% tax';
  }

  @override
  String ruleCondAmountRange(String min, String max) {
    return 'total $min–$max';
  }

  @override
  String ruleCondAmountMin(String min) {
    return 'total $min or more';
  }

  @override
  String ruleCondAmountMax(String max) {
    return 'total up to $max';
  }

  @override
  String get ruleCondJoin => ', ';

  @override
  String get ruleScopeFromNow => 'from now on';

  @override
  String ruleScopeFrom(String date) {
    return 'from $date';
  }

  @override
  String ruleScopeWithPast(String scope) {
    return '$scope, and past purchases';
  }

  @override
  String ruleSentence(String conditions, String category, String scope) {
    return '$conditions → $category ($scope)';
  }

  @override
  String get onboardingSkip => 'Skip';

  @override
  String get onboardingNext => 'Next';

  @override
  String get onboardingStart => 'Start';

  @override
  String onboardingStep(int n, int total) {
    return '$n of $total';
  }

  @override
  String get onboardingWelcomeLine => 'A household book from your receipts';

  @override
  String get onboardingStaysTitle => 'Everything stays on this iPhone';

  @override
  String onboardingStaysBody(String app) {
    return 'Your receipts, photos and book are kept on this iPhone only. $app does not send them anywhere and has no account.';
  }

  @override
  String get onboardingModelTitle => 'Your receipts, filled in for you';

  @override
  String get onboardingModelBody =>
      'It reads the shop, the items and the total from the photo and fills them in for you, right here on this iPhone.';

  @override
  String get onboardingModelOptional =>
      'This is optional. Without it, the app still reads the photo and you type what is missing.';

  @override
  String onboardingModelSize(String size) {
    return 'Size: $size';
  }

  @override
  String get onboardingModelReady => 'It is ready on this iPhone.';

  @override
  String get onboardingModelLater => 'You can add it later in Settings.';

  @override
  String get onboardingModelSettings => 'Open model settings';

  @override
  String get onboardingModelImport => 'Load from file';

  @override
  String get onboardingDownload => 'Download';

  @override
  String onboardingDownloadWifi(String size) {
    return 'Use Wi-Fi: the download is $size.';
  }

  @override
  String get onboardingDownloadNotAvailable =>
      'Downloading is not available in this build. You can import the model from Files instead.';

  @override
  String get onboardingDownloadNoSpace =>
      'Not enough free space on this iPhone for the model.';

  @override
  String onboardingDownloadFailed(String detail) {
    return 'The download stopped: $detail';
  }

  @override
  String onboardingDownloadProgress(String done, String total) {
    return '$done of $total';
  }

  @override
  String get onboardingPause => 'Pause';

  @override
  String get onboardingResume => 'Resume';

  @override
  String get onboardingCancel => 'Cancel';

  @override
  String get aboutTitle => 'About';

  @override
  String get aboutIntro => 'Introduction';

  @override
  String get aboutIntroSubtitle => 'The first-launch screens again';

  @override
  String get aboutLicenses => 'Licences';

  @override
  String get aboutLicensesSubtitle => 'Open-source software and the AI model';

  @override
  String get modelBundledTitle => 'AI model (included in the app)';

  @override
  String modelBundledIncluded(String size) {
    return 'Included in the app · $size';
  }

  @override
  String get modelBundledMissing =>
      'The AI model that comes with the app was not found. Reinstall the app to restore it.';

  @override
  String modelDeleteBodyStore(String model, String size) {
    return 'This deletes from this phone:\n• the AI model ($model, $size)\n• its checksum file\n• the saved prompt states\n\nYour receipts, their photos and the book stay.\n\nTo use AI again, import the model again ($size) with “Import model from Files”.';
  }

  @override
  String get packsTitle => 'AI model';

  @override
  String packsNotDownloaded(String size) {
    return 'To read receipts with AI, download the AI model ($size). Wi-Fi is recommended. Meanwhile you can still add entries by hand and use the Book, Summary and Export.';
  }

  @override
  String get packsDownload => 'Download';

  @override
  String get packsDownloadingStarting => 'Downloading the AI model…';

  @override
  String get packsPaused =>
      'The download is paused. iOS continues it when a connection is available.';

  @override
  String get packsVerifying => 'Checking the AI model…';

  @override
  String get packsFailed => 'The AI model could not be downloaded.';

  @override
  String get packsVerifyFailed =>
      'The downloaded AI model is not correct. Delete it and download it again.';

  @override
  String get packsTryAgain => 'Try again';

  @override
  String get packsDeleteAndRetry => 'Delete and download again';

  @override
  String packsErrorDetail(String error) {
    return 'Details: $error';
  }

  @override
  String get packsReady => 'AI reading is ready.';

  @override
  String get packsReadyOk => 'OK';

  @override
  String packsSaved(String size) {
    return 'Saved on this iPhone · $size';
  }

  @override
  String get packsDelete => 'Delete AI model';

  @override
  String packsDeleteBody(String size) {
    return 'Frees $size. Using AI again needs the $size download.';
  }

  @override
  String get packsDeleted => 'The AI model has been deleted.';

  @override
  String get packsAfterSubscribe =>
      'You can download the AI model after subscribing.';

  @override
  String get packsNotify => 'Notify me when the download finishes';

  @override
  String get packsNotifySubtitle =>
      'Off unless you turn it on. iOS asks for permission when you do.';

  @override
  String get packsNotifyDenied =>
      'Notifications for this app are off in the iOS Settings app.';

  @override
  String get packsDiagTitle => 'Pack diagnostics';

  @override
  String get packsDiagCopy => 'Copy diagnostics';

  @override
  String get packsDiagCopied => 'Diagnostics copied.';

  @override
  String packsBeforeSubscribe(String size) {
    return 'Reading receipts with AI needs the AI model, which you download after subscribing (about $size, Wi-Fi recommended). Adding entries by hand works without it.';
  }

  @override
  String get packsNoNetwork =>
      'Cannot connect to the internet. Connect to Wi-Fi or another network, then try again.';

  @override
  String get packsInterrupted =>
      'The download stopped before it finished. Try again.';

  @override
  String packsNoSpace(String need, String free, String more) {
    return 'Not enough free space. The AI model needs about $need free, and $free is free now. Free about $more, then try again.';
  }

  @override
  String get packsNoSpaceSystem =>
      'Not enough free space for the AI model. Free some space on this iPhone, then try again.';

  @override
  String get packsUnavailable =>
      'The AI model is not available for this version of the app. Please update the app.';

  @override
  String get packsCancelled => 'The download was cancelled.';

  @override
  String packsUsage(String size) {
    return 'AI model files on this iPhone: $size';
  }

  @override
  String packsProgressSize(String done) {
    return '$done downloaded';
  }

  @override
  String get packsKeepOpen =>
      'Keep the app open until the download finishes. If you leave the app, the download may start again from the beginning.';

  @override
  String get packsRestarting => 'Downloading again from the start…';

  @override
  String get packsUnfinished => 'The download did not finish.';

  @override
  String get receiptDrawnLabel => 'Drawn from the read text, not the photo';

  @override
  String get receiptViewText => 'Read text';

  @override
  String get receiptViewPhoto => 'Photo';

  @override
  String get receiptLegendPrice => 'Price';

  @override
  String get receiptLegendName => 'Name';

  @override
  String get receiptLegendMarked => 'Questionable';

  @override
  String get receiptLegendRemoved => 'Removed';

  @override
  String get receiptLabelTotal => 'Total';

  @override
  String get receiptLabelDate => 'Date';

  @override
  String get receiptLabelShop => 'Shop';

  @override
  String receiptTappedLine(int n, String text) {
    return 'Line $n: $text';
  }

  @override
  String get receiptTapHint =>
      'Tap a line to see its full text and go to its item.';

  @override
  String get receiptNoLines => 'No text was read on this receipt.';

  @override
  String get receiptDeletePhoto => 'Delete photo';

  @override
  String get receiptDeletePhotoTitle => 'Delete this photo?';

  @override
  String get receiptDeletePhotoBody =>
      'The photo is removed from this phone. The read text, the answer and the book entry stay; the receipt is then shown as a drawing of the read text. This cannot be undone.';

  @override
  String get receiptPhotoDeleted =>
      'Photo deleted. The receipt is shown from the read text.';

  @override
  String get receiptTitle => 'Receipt';

  @override
  String get receiptPanelShow => 'Show the receipt';

  @override
  String get receiptPanelHide => 'Hide the receipt';

  @override
  String get errReasonPhotoGone =>
      'the photo is no longer on this phone, so it cannot be read again. Take or choose it again.';

  @override
  String get recordTapToChange => 'Tap a line to change it';

  @override
  String get recordNothingToCheck => 'nothing to check';

  @override
  String get recordBannerDate => 'Please check the date';

  @override
  String get recordBannerTotal => 'Please check the total';

  @override
  String get recordBannerShop => 'Please check the shop';

  @override
  String recordBannerItems(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Please check $count items',
      one: 'Please check 1 item',
    );
    return '$_temp0';
  }

  @override
  String get recordBannerItemsAll => 'Please check the items';

  @override
  String get recordBannerRegistration => 'Please check the registration no.';

  @override
  String get recordCheckDate => 'Check the date';

  @override
  String get recordCheckTotal => 'Check the total';

  @override
  String get recordCheckShop => 'Check the shop';

  @override
  String recordCheckItem(String name) {
    return 'Check $name';
  }

  @override
  String get recordCheckItems => 'Check the items';

  @override
  String get recordCheckRegistration => 'Check the registration no.';

  @override
  String get recordFillIn =>
      'The date and registration number are filled in where they were found. Please fill in the shop and the total.';

  @override
  String get recordFillShop => 'Fill in the shop';

  @override
  String get recordChecked => 'Checked';

  @override
  String get checkOkSchemaValid => 'The receipt was read in the expected form.';

  @override
  String get checkOkItemsSumToSubtotals =>
      'The items add up to the subtotal or total.';

  @override
  String get checkOkTaxConsistent =>
      'The tax amounts match the 8% / 10% rates.';

  @override
  String get checkOkPartsSumToTotal =>
      'The subtotals, tax and discounts add up to the total.';

  @override
  String get checkOkDatePlausible =>
      'The date is not in the future and not too old.';

  @override
  String get checkOkRegistrationFormat =>
      'The registration number is T + 13 digits, or not printed.';

  @override
  String get checkOkItemsPlausible => 'The items look like items.';

  @override
  String get checkOkValuesPrinted =>
      'The total, subtotals, tax and discounts are printed on the receipt.';

  @override
  String get checkOkAdjustmentsValid =>
      'The discounts and adjustments look right.';

  @override
  String get checkOkTaxNullAllowed =>
      'Every tax amount printed on the receipt was read.';

  @override
  String get checkOkNoReviewReason => 'The tax layout is a usual one.';

  @override
  String get checkOkValuesOnLines =>
      'The total and tax amounts were found on their lines.';

  @override
  String checkOkOther(String name) {
    return 'A check passed ($name).';
  }

  @override
  String recordSumHolds(String sum) {
    return 'The items add up to $sum, as printed.';
  }

  @override
  String recordSumOff(String sum, String target) {
    return 'The items add up to $sum; the receipt says $target.';
  }

  @override
  String get recordNotFoundMark => 'Not found on the receipt';

  @override
  String get recordTotal => 'Total';

  @override
  String get recordShopEnter => 'Shop: tap to enter';

  @override
  String get recordTotalEnter => 'Total: tap to enter';

  @override
  String get recordDateEnter => 'Date: tap to enter';

  @override
  String recordSplitChip(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Split: $count categories',
    );
    return '$_temp0';
  }

  @override
  String recordSplitSaved(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Saved as $count entries, one per category',
    );
    return '$_temp0';
  }

  @override
  String get recordUnmatched => 'Not matched to an item';

  @override
  String recordUnmatchedNote(String category) {
    return 'Counted under $category';
  }

  @override
  String get recordMore => 'More';

  @override
  String get recordClose => 'Close';

  @override
  String get recordDiscardScan => 'Discard this scan';

  @override
  String get recordRetakePhoto => 'Retake photo';

  @override
  String get recordRegistration => 'Registration no.';

  @override
  String get recordTaxNone => 'No tax lines were read.';

  @override
  String get recordWholeReceipt => 'Whole receipt';

  @override
  String get recordDate => 'Date';

  @override
  String recordItemOf(int count, int n) {
    return 'Item $n of $count';
  }

  @override
  String get recordPrevious => 'Previous check';

  @override
  String get recordNext => 'Next check';

  @override
  String get recordPrice => 'Price (¥)';

  @override
  String get recordCalendar => 'Calendar';

  @override
  String get recordOtherDate => 'Another date';

  @override
  String get recordDateQuestion => 'Which is the purchase date?';

  @override
  String recordDatePrinted(String text) {
    return 'printed as “$text”';
  }

  @override
  String get recordDateOtherReading => 'as the other reading sees it';

  @override
  String get recordDateNow => 'as filled in now';

  @override
  String recordChoiceFixes(String amount, int count, String target) {
    return '$amount: then the $count items add up to $target';
  }

  @override
  String recordChoiceOver(String amount, String diff) {
    return '$amount: as read; the items would be $diff over';
  }

  @override
  String recordChoiceUnder(String amount, String diff) {
    return '$amount: as read; the items would be $diff under';
  }

  @override
  String recordChoiceRemove(String target) {
    return 'Remove this item: then the items add up to $target';
  }

  @override
  String get recordOrTypeIt => 'Or type it:';

  @override
  String get recordEntryActions => 'Entry';

  @override
  String get recordRateNone => 'None';

  @override
  String recordCheckedOthers(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count other checks passed ✓',
      one: '1 other check passed ✓',
    );
    return '$_temp0';
  }

  @override
  String get checkLineItems => 'Items add up';

  @override
  String get checkLineItemsNo => 'Items do not add up';

  @override
  String get checkLineTax => 'Tax is right';

  @override
  String get checkLineTaxNo => 'Tax does not fit the rates';

  @override
  String get checkLineTotal => 'Total is right';

  @override
  String get checkLineTotalNo => 'Total does not add up';

  @override
  String get checkLineDate => 'Date was read';

  @override
  String get checkLineDateNo => 'Date needs a look';

  @override
  String get checkLineRegistration => 'Registration number was read';

  @override
  String get checkLineRegistrationNo => 'Registration number looks wrong';

  @override
  String get checkLinePricesOnLines => 'Every price is on its item\'s line';

  @override
  String checkLinePricesSome(int n, int total) {
    return '$n of $total prices are on their item\'s line';
  }

  @override
  String get checkLineReaderAgrees => 'A second reading agrees';

  @override
  String checkLineReaderDiffers(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'A second reading differs on $n values',
      one: 'A second reading differs on 1 value',
    );
    return '$_temp0';
  }

  @override
  String checkLineDates(int n) {
    return '$n dates are printed; the purchase date was taken';
  }

  @override
  String get resultTitle => 'Receipt';

  @override
  String get resultShop => 'Shop';

  @override
  String get resultDate => 'Date';

  @override
  String get resultTotal => 'Total';

  @override
  String get resultItems => 'Items';

  @override
  String get resultNoItems => 'No items were read.';

  @override
  String get resultAdjustments => 'Discounts and adjustments';

  @override
  String get resultNotRead => 'Not read';

  @override
  String get resultLooksGood => 'Looks good';

  @override
  String get resultLooksGoodBody => 'The amounts on this receipt add up.';

  @override
  String get resultPleaseCheck => 'Please check';

  @override
  String get resultPleaseCheckBody =>
      'A few points on this receipt need a check:';

  @override
  String get resultCouldNotRead => 'This receipt could not be read.';

  @override
  String get resultCorrect => 'Correct / save';

  @override
  String get resultSaveAsIs => 'Save as is';

  @override
  String get resultDeveloper => 'Developer details';

  @override
  String get resultRawJson => 'Raw result JSON';

  @override
  String resultBeforeBookStart(String date) {
    return 'This date is before the book\'s start ($date): it will not appear in the summaries.';
  }

  @override
  String get resultCheckSchemaValid =>
      'The receipt could not be read in the expected form.';

  @override
  String get resultCheckItemsSumToSubtotals =>
      'The items do not add up to the subtotal/total.';

  @override
  String get resultCheckTaxConsistent =>
      'The tax amounts do not match the 8% / 10% rates.';

  @override
  String get resultCheckPartsSumToTotal =>
      'The subtotals, tax and discounts do not add up to the total.';

  @override
  String get resultCheckDatePlausible =>
      'The date looks wrong (in the future, or too old).';

  @override
  String get resultCheckRegistrationFormat =>
      'The invoice registration number is not T + 13 digits.';

  @override
  String get resultCheckItemsPlausible =>
      'The items look wrong (none found, or a quantity line was read as an item).';

  @override
  String get resultCheckValuesPrinted =>
      'Some amounts (total, subtotals, tax or discounts) are not printed on the receipt.';

  @override
  String get resultCheckAdjustmentsValid =>
      'A discount or adjustment looks wrong.';

  @override
  String get resultCheckTaxNullAllowed =>
      'A tax amount printed on the receipt was not read.';

  @override
  String get resultCheckNoReviewReason =>
      'The receipt has a tax layout that a person should look at.';

  @override
  String get resultCheckValuesOnLines =>
      'The total or tax amounts were not found on their lines of the receipt.';

  @override
  String resultCheckOther(String name) {
    return 'A check did not pass ($name).';
  }

  @override
  String get resultReviewNonTaxable => 'It contains non-taxable items.';

  @override
  String get resultReviewMixed =>
      'It mixes tax-included and tax-excluded prices.';

  @override
  String get resultReasonInvalidJson =>
      'The answer of the reader could not be understood.';

  @override
  String get resultReasonNotAnObject =>
      'The answer of the reader was not a receipt.';

  @override
  String get resultReasonDateFlagged =>
      'The date could not be read with certainty.';

  @override
  String get resultHistoryNote =>
      'Read in an earlier session. Shown as it was read; it is not read or saved again here.';

  @override
  String get resultSaved => 'Saved in the book';

  @override
  String get resultSavedBody =>
      'You saved this receipt. To change it, open it in the Book.';

  @override
  String get reviewTitle => 'Review';

  @override
  String get reviewLooksRight => 'Looks right';

  @override
  String reviewPleaseCheck(String what) {
    return 'Please check: $what';
  }

  @override
  String get reviewTotalMissing => 'The total could not be read.';

  @override
  String get reviewDateMissing => 'The date could not be read.';

  @override
  String get reviewShopMissing => 'The shop name could not be read.';

  @override
  String get reviewDetails => 'Details';

  @override
  String get reviewTax => 'Tax';

  @override
  String reviewTaxOnly(String rate, String tax) {
    return '$rate% tax $tax';
  }

  @override
  String reviewTaxLine(String rate, String subtotal, String tax) {
    return '$rate%: $subtotal (tax $tax)';
  }

  @override
  String get reviewRetake => 'Retake';

  @override
  String get reviewNotSavedTitle => 'Not saved';

  @override
  String get reviewNotSavedBody => 'Nothing was added to the book.';

  @override
  String get notReceiptTitle => 'This does not look like a receipt';

  @override
  String notReceiptBody(String why) {
    return 'It was not read: $why. Take the photo again, or enter the purchase by hand.';
  }

  @override
  String get notReceiptTooFewLines => 'almost no text was found';

  @override
  String get notReceiptNoAmount => 'no amounts were found';

  @override
  String get notReceiptNoTotal => 'no total was found';

  @override
  String get notReceiptManual => 'Enter manually';

  @override
  String get notReceiptNoBook => 'The household book is not open.';

  @override
  String get reviewSplitTitle => 'Split by category';

  @override
  String get reviewSplitNote =>
      'Saved as one row per category. The largest part is the main category.';

  @override
  String get reviewItemCategory => 'Category of this item';

  @override
  String get reviewSuggested => 'Suggested';

  @override
  String reviewSplitUnallocated(String amount, String category) {
    return '$amount not matched to items, counted under $category';
  }

  @override
  String get reviewSplitRefused =>
      'This receipt cannot be split by category, so it is saved as one row in the main category.';

  @override
  String reviewRuleOffer(String item, String category) {
    return 'Always file \'$item\' as $category?';
  }

  @override
  String get reviewRuleTitle => 'Next time';

  @override
  String reviewRuleOnlyAt(String shop) {
    return 'Only at $shop';
  }

  @override
  String reviewRulePast(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Also change $count past purchases',
      one: 'Also change 1 past purchase',
    );
    return '$_temp0';
  }

  @override
  String get reviewRulePastHint => 'Off: only new receipts follow the rule.';

  @override
  String get reviewRulePastNone => 'No past purchases would change.';

  @override
  String reviewRuleProblem(String problem) {
    return 'This rule cannot be added: $problem';
  }

  @override
  String get reviewRuleNeedsCategory => 'this category is not in the book';

  @override
  String get reviewRuleConfirm => 'Confirm';

  @override
  String reviewRuleSaved(String item, String category) {
    return 'From now on \'$item\' is filed as $category.';
  }

  @override
  String reviewRuleSavedPast(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Rule added; $count past purchases changed.',
      one: 'Rule added; 1 past purchase changed.',
    );
    return '$_temp0';
  }

  @override
  String reviewRuleFailed(String error) {
    return 'The rule was not added: $error';
  }

  @override
  String reviewSplitRateAssumed(String item, int rate) {
    return '$item: tax rate not printed, $rate% assumed (the receipt\'s only rate)';
  }

  @override
  String reviewSplitRateUnknown(String items) {
    return 'Tax rate not read for $items: split by amount';
  }

  @override
  String get reviewDateWeekday =>
      'The printed weekday does not match this date.';

  @override
  String get reviewDateAfterScan =>
      'This date is after the day the photo was taken.';

  @override
  String reviewDateTooOld(int days) {
    return 'This date is more than $days days before the photo.';
  }

  @override
  String get reviewDateEngines => 'Read two ways: the dates differ.';

  @override
  String get reviewDateAmbiguous =>
      'The date can be read in more than one way.';

  @override
  String get reviewDateConflict => 'The receipt shows different dates.';

  @override
  String get reviewDateNone => 'No date was found on the receipt.';

  @override
  String get reviewDateNoYear => 'The year is not printed on the receipt.';

  @override
  String reviewUseDate(String date) {
    return 'Use $date';
  }

  @override
  String get reviewSuspectQtyToken =>
      'Looks like a quantity mark, not a price.';

  @override
  String get reviewSuspectAltQuantity =>
      'Read two ways: here it may be a quantity mark, not a price.';

  @override
  String get reviewSuspectAltDifferent =>
      'Read two ways: the digits here differ.';

  @override
  String get reviewSuspectNoPriceFormat =>
      'Printed without ¥ or a comma, unlike the other prices.';

  @override
  String reviewSuspectReused(int printed, int used) {
    String _temp0 = intl.Intl.pluralLogic(
      printed,
      locale: localeName,
      other: '$printed times',
      one: 'once',
    );
    return 'This price is printed $_temp0 but used $used times.';
  }

  @override
  String get reviewSuspectNotPrinted => 'Not found on the receipt.';

  @override
  String get reviewSuspectSummaryLine =>
      'Looks like a subtotal, total, tax, discount or payment line, not an item.';

  @override
  String get reviewSuspectFixesSum =>
      'Without it, the items add up to the printed figure.';

  @override
  String reviewSuspectOther(String code) {
    return 'Marked by the check ($code).';
  }

  @override
  String reviewRemoveMarked(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Remove $count marked items…',
      one: 'Remove 1 marked item…',
    );
    return '$_temp0';
  }

  @override
  String get reviewRemoveMarkedTitle => 'Remove these items?';

  @override
  String get reviewRemoveMarkedBody =>
      'The total stays as printed. You can undo this.';

  @override
  String reviewRemoveMarkedSum(String before, String after) {
    return 'Items add up to $before → $after';
  }

  @override
  String reviewRemoveMarkedTotal(String amount) {
    return 'Printed total: $amount';
  }

  @override
  String reviewRemoveMarkedSubtotal(String amount) {
    return 'Printed subtotal: $amount';
  }

  @override
  String reviewRemoveMarkedConfirm(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Remove $count items',
      one: 'Remove 1 item',
    );
    return '$_temp0';
  }

  @override
  String reviewItemsRemoved(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count items removed.',
      one: '1 item removed.',
    );
    return '$_temp0';
  }

  @override
  String get reviewItemsUndo => 'Undo';

  @override
  String get reviewShowOnReceipt => 'Show on receipt';

  @override
  String get reviewSourceTitle => 'Where this item was read';

  @override
  String get reviewSourcePrice => 'Price';

  @override
  String get reviewSourceName => 'Name';

  @override
  String get reviewSourceNoPhoto =>
      'The photo is not kept on this phone. The lines read:';

  @override
  String reviewSourceLine(String label, String text) {
    return '$label: $text';
  }

  @override
  String get reviewSourceClose => 'Close';

  @override
  String get reviewItemDelete => 'Remove this item';

  @override
  String ruleLeftAsFiled(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count purchases you filed yourself were left as they are.',
      one: '1 purchase you filed yourself was left as it is.',
    );
    return '$_temp0';
  }

  @override
  String ruleLeftImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count imported purchases were left as they are.',
      one: '1 imported purchase was left as it is.',
    );
    return '$_temp0';
  }

  @override
  String ruleLeftMigrated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count purchases from before the book update were left as they are.',
      one: '1 purchase from before the book update was left as it is.',
    );
    return '$_temp0';
  }

  @override
  String ruleLeftOther(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count other purchases were left as they are.',
      one: '1 other purchase was left as it is.',
    );
    return '$_temp0';
  }

  @override
  String ruleStaysUser(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count purchases you filed yourself stay as they are.',
      one: '1 purchase you filed yourself stays as it is.',
    );
    return '$_temp0';
  }

  @override
  String ruleStaysImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count imported purchases stay as they are.',
      one: '1 imported purchase stays as it is.',
    );
    return '$_temp0';
  }

  @override
  String ruleStaysMigrated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count purchases from before the book update stay as they are.',
      one: '1 purchase from before the book update stays as it is.',
    );
    return '$_temp0';
  }

  @override
  String ruleStaysSplit(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count receipts split across categories stay as they are.',
      one: '1 receipt split across categories stays as it is.',
    );
    return '$_temp0';
  }

  @override
  String ruleLeftSplit(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count receipts split across categories were left as they are.',
      one: '1 receipt split across categories was left as it is.',
    );
    return '$_temp0';
  }

  @override
  String get scanTitle => 'Scan receipts';

  @override
  String get scanChoosePhotos => 'Choose photos';

  @override
  String get scanTakePhoto => 'Take photo';

  @override
  String get scanTakeAnotherTitle => 'Take another?';

  @override
  String scanTakeAnotherBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count photos taken.',
      one: '1 photo taken.',
    );
    return '$_temp0 Take another photo, or read the receipts now.';
  }

  @override
  String get scanTakeAnotherYes => 'Take another';

  @override
  String get scanTakeAnotherNo => 'Read them now';

  @override
  String get scanStageQueued => 'Waiting';

  @override
  String get scanStagePreparing => 'Getting ready';

  @override
  String get scanStageReading => 'OCR (1/3)';

  @override
  String get scanStageUnderstanding => 'Reading (2/3)';

  @override
  String get scanStageChecking => 'Checking (3/3)';

  @override
  String get scanStageAccept => 'Looks right';

  @override
  String get scanStageAsk => 'Please check';

  @override
  String get scanStageError => 'Could not read';

  @override
  String get scanStageCancelled => 'Cancelled';

  @override
  String scanElapsed(String seconds) {
    return '$seconds s';
  }

  @override
  String get scanCancel => 'Cancel';

  @override
  String scanProgress(int done, int total) {
    return '$done of $total';
  }

  @override
  String get scanNotReadyOcr => 'Text reading is not available.';

  @override
  String get scanNotReadyCore => 'The receipt reader is not available.';

  @override
  String get scanModelMissing => 'The model file is missing. See Settings.';

  @override
  String scanModelFailed(String detail) {
    return 'The model could not be loaded: $detail';
  }

  @override
  String scanPickFailed(String detail) {
    return 'Could not open the photos: $detail';
  }

  @override
  String get scanEmpty =>
      'No receipts yet. Take a photo of a receipt, or choose photos you already have.';

  @override
  String get scanResults => 'Receipts';

  @override
  String get scanUnknownShop => 'Unknown shop';

  @override
  String get scanOpen => 'Open';

  @override
  String get scanModelLoading => 'Loading model…';

  @override
  String get scanOpenSettings => 'Open Settings';

  @override
  String get scanInterruptedTitle => 'Not finished — process again?';

  @override
  String scanInterruptedBody(String app, String name) {
    return '$app was closed while reading this receipt ($name).';
  }

  @override
  String get scanProcessAgain => 'Process';

  @override
  String get scanDismiss => 'Dismiss';

  @override
  String get scanPausedNote => 'Paused while the screen was off: slower';

  @override
  String get scanHistory => 'Earlier receipts';

  @override
  String scanHistoryProcessed(String date) {
    return 'Processed $date';
  }

  @override
  String get scanStageNotReceipt => 'Not a receipt';

  @override
  String get scanRetry => 'Process again';

  @override
  String get scanDiscardItem => 'Discard';

  @override
  String scanProcessing(int count) {
    return 'Processing ($count)';
  }

  @override
  String scanToReview(int count) {
    return 'To review ($count)';
  }

  @override
  String get scanQueuedNote =>
      'You can keep taking photos; they are read one after another.';

  @override
  String get scanWaitingForChat => 'Waiting for chat to finish…';

  @override
  String scanApproveGreen(int count) {
    return 'Approve green ($count)';
  }

  @override
  String scanApproveAll(int count) {
    return 'Approve all ($count)';
  }

  @override
  String get scanApproveAllTitle => 'Approve all?';

  @override
  String scanApproveAllBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count of these have unchecked amounts.',
      one: '1 of these has unchecked amounts.',
    );
    return '$_temp0 They are saved as read.';
  }

  @override
  String get scanApproveConfirm => 'Approve';

  @override
  String get scanApproveCancel => 'Cancel';

  @override
  String scanApprovedSaved(int count) {
    return '$count saved';
  }

  @override
  String get scanApproveUndo => 'Undo';

  @override
  String get scanApproveUndone => 'Not saved any more';

  @override
  String get scanCategory => 'Category';

  @override
  String get scanApproveNoBook => 'The household book is not open.';

  @override
  String get settingsTitle => 'Settings';

  @override
  String get settingsModel => 'Model';

  @override
  String settingsModelPresent(String size) {
    return 'Model file found ($size)';
  }

  @override
  String get settingsModelMissing => 'Model file missing';

  @override
  String settingsModelWhere(String file, String path) {
    return 'Copy $file to:\n$path';
  }

  @override
  String get settingsModelLoaded => 'Loaded';

  @override
  String get settingsModelNotLoaded => 'Not loaded';

  @override
  String get settingsModelLoading => 'Loading…';

  @override
  String get settingsLoad => 'Load model';

  @override
  String get settingsRecheck => 'Check again';

  @override
  String settingsLoadFailed(String detail) {
    return 'Could not load the model: $detail';
  }

  @override
  String get settingsData => 'Data';

  @override
  String get settingsExport => 'Save the data set as a file on this phone';

  @override
  String settingsExported(String path, String size) {
    return 'Saved on this phone: $path ($size)';
  }

  @override
  String settingsFailed(String detail) {
    return 'Failed: $detail';
  }

  @override
  String get settingsBookUnavailable => 'The book is not open.';

  @override
  String get settingsResetBook => 'Reset book';

  @override
  String get settingsResetBookTitle => 'Reset book?';

  @override
  String get settingsResetBookBody =>
      'The book could not be opened. Reset deletes book.sqlite (test data). Backups in book/ are kept.';

  @override
  String get settingsDeveloper => 'Developer';

  @override
  String get settingsDeveloperSubtitle => 'Show timings, memory and raw data';

  @override
  String get settingsDevSection => 'Developer settings';

  @override
  String get settingsGpuMetal => 'Use graphics chip (Metal)';

  @override
  String get settingsGpuGeneric => 'GPU offload (ignored on this device)';

  @override
  String get settingsAppliesNextLoad =>
      'Applies the next time the model is loaded.';

  @override
  String get settingsGpuLayers => 'n_gpu_layers (advanced)';

  @override
  String get settingsThreads => 'n_threads';

  @override
  String get settingsCtx => 'n_ctx';

  @override
  String get settingsSave => 'Save settings';

  @override
  String get settingsSaved => 'Settings saved';

  @override
  String get settingsErrInteger => 'Enter a whole number';

  @override
  String get settingsErrPositive => 'Enter a positive whole number';

  @override
  String get settingsErrComposing => 'Finish typing first';

  @override
  String get settingsFixFields => 'Fix the marked fields';

  @override
  String get settingsMemory => 'Memory';

  @override
  String get settingsLoadInfo => 'Model load';

  @override
  String get settingsSha => 'Model sha256';

  @override
  String get settingsCore => 'Core';

  @override
  String get settingsOcr => 'Text reading (OCR)';

  @override
  String get settingsBook => 'Book';

  @override
  String get settingsMemoryWarnings => 'Memory warnings';

  @override
  String get settingsAppearance => 'Language and appearance';

  @override
  String get settingsLanguage => 'Language';

  @override
  String get settingsSystem => 'System';

  @override
  String get settingsLangJa => '日本語';

  @override
  String get settingsLangEn => 'English';

  @override
  String get settingsTheme => 'Theme';

  @override
  String get settingsThemeLight => 'Light';

  @override
  String get settingsThemeDark => 'Dark';

  @override
  String get settingsWorking => 'Working…';

  @override
  String get settingsWipe => 'Delete all receipts and data';

  @override
  String get settingsWipeBlocked =>
      'Not available while a receipt is being read.';

  @override
  String get settingsWipeTitle => 'Delete receipts and data?';

  @override
  String get settingsWipeWill => 'This deletes:';

  @override
  String settingsWipeFolders(int count) {
    return '$count receipt folders, including their images';
  }

  @override
  String get settingsWipeStats => 'stats.json (rebuilt empty)';

  @override
  String settingsWipeBookRows(int count) {
    return 'The household book with $count rows';
  }

  @override
  String get settingsWipeBookClosed => 'The household book (not open)';

  @override
  String settingsWipeBackups(int count) {
    return '$count book backups in book/';
  }

  @override
  String settingsWipeBookPhotos(int count) {
    return '$count receipt photos of the book';
  }

  @override
  String settingsWipeQueue(int count) {
    return '$count unfinished receipts';
  }

  @override
  String get settingsWipeKeeps =>
      'This stays: the model file, the saved prompt states (models/states) and settings.json.';

  @override
  String get settingsWipeDataset => 'Receipt folders (data set)';

  @override
  String get settingsWipeBook => 'Household book';

  @override
  String get settingsWipeExportFirst => 'Save a copy first';

  @override
  String settingsWipeExported(String files) {
    return 'Exported: $files';
  }

  @override
  String get settingsWipeContinue => 'Delete…';

  @override
  String get settingsWipeConfirm => 'Delete';

  @override
  String get settingsWipeConfirmHint =>
      'Tap Delete to confirm. This cannot be undone.';

  @override
  String settingsWipeDone(int count) {
    return 'Done: $count receipts';
  }

  @override
  String get settingsExtractFormat => 'Extract output format';

  @override
  String get settingsExtractFormatAuto => 'Auto';

  @override
  String settingsExtractFormatNow(String format) {
    return 'Auto: bare when an adapter is loaded, else fenced. Next receipt: $format.';
  }

  @override
  String get settingsStaysOnPhone =>
      'Stays on this iPhone. Nothing is uploaded.';

  @override
  String get settingsOcrJoinRows => 'OCR: join lines by row (experimental)';

  @override
  String get settingsOcrJoinRowsSubtitle =>
      'The lines of one OCR row go to the model as one line. Next receipt.';

  @override
  String get settingsPhotos => 'Receipt photos';

  @override
  String get settingsKeepPhotos => 'Keep receipt photos';

  @override
  String get settingsKeepPhotosOn =>
      'The photo of each new scan stays on this phone.';

  @override
  String get settingsKeepPhotosOff =>
      'New scans keep only the read text. Turning this off does not delete photos already kept; use Delete all photos below.';

  @override
  String settingsPhotosUsed(int count, String size) {
    return 'Photos on this phone: $count ($size)';
  }

  @override
  String get settingsDeletePhotos => 'Delete all photos, keep the book';

  @override
  String settingsDeletePhotosTitle(int count) {
    return 'Delete all $count photos?';
  }

  @override
  String settingsDeletePhotosBody(String size) {
    return '$size will be freed. The scans, the read text and the book stay; receipts are then shown as drawings of the read text. This cannot be undone.';
  }

  @override
  String get settingsDeletePhotosConfirm => 'Delete photos';

  @override
  String settingsDeletePhotosDone(int count) {
    return '$count photos deleted. The book is unchanged.';
  }

  @override
  String get settingsDeletePhotosNone => 'No photos are kept on this phone.';

  @override
  String get settingsCategories => 'Categories and budgets';

  @override
  String get settingsRules => 'Rules';

  @override
  String get settingsRulesSubtitle =>
      '\"Always file this as that\": see and delete your rules';

  @override
  String get rulesTitle => 'Rules';

  @override
  String get rulesIntro =>
      'New purchases are filed by these rules. Deleting a rule does not change purchases already in the book.';

  @override
  String get rulesKindItem => 'Item rule';

  @override
  String get rulesKindShop => 'Shop rule';

  @override
  String rulesOnlyAt(String shop) {
    return 'only at $shop';
  }

  @override
  String get rulesEmpty => 'No rules yet';

  @override
  String get rulesEmptyHint =>
      'When you change an item\'s category on the review screen, the app asks whether to always file it that way. Your answers show up here.';

  @override
  String get rulesDelete => 'Delete rule';

  @override
  String get rulesDeleteTitle => 'Delete this rule?';

  @override
  String get rulesDeleteBody =>
      'New purchases will no longer be filed by this rule. Purchases already in the book keep their category.';

  @override
  String get rulesDeleteConfirm => 'Delete';

  @override
  String get rulesDeleted => 'Rule deleted.';

  @override
  String get rulesDeleteFailed => 'The rule could not be deleted.';

  @override
  String get rulesLoadFailed => 'The rules could not be read.';

  @override
  String get settingsOfferItemRules =>
      'Suggest a rule when I change an item\'s category';

  @override
  String get settingsOfferItemRulesSubtitle =>
      'Off: only that receipt changes.';

  @override
  String get shellTabScan => 'Scan';

  @override
  String get shellTabBook => 'Book';

  @override
  String get shellTabSummary => 'Summary';

  @override
  String get shellTabChat => 'Chat';

  @override
  String get shellTabSettings => 'Settings';

  @override
  String get shellOk => 'OK';

  @override
  String get shellCancel => 'Cancel';

  @override
  String shellBookOldSchema(String file) {
    return 'Your book was from an older version; it was saved as $file and a new book was started.';
  }

  @override
  String get shellGpuFallback => 'Graphics chip failed; using CPU';

  @override
  String get keyboardDone => 'Done';

  @override
  String get keyboardHide => 'Hide the keyboard';

  @override
  String get shellBookMigrated =>
      'Your book was updated to the new format. A copy of the old one was kept on this phone.';

  @override
  String get shellBookUpdating => 'Updating your book…';

  @override
  String get shellBookUpdatingHint =>
      'This happens once after an app update. Book, Summary and Scan open when it is done.';

  @override
  String shellBookUpdatingPercent(int percent) {
    return '$percent% done';
  }

  @override
  String shellBookUpdateFailed(String file) {
    return 'Your book could not be updated. It was kept as it was, and a copy from before the update is saved as $file.';
  }

  @override
  String get shellBookUpdateFailedNoCopy =>
      'Your book could not be updated. It was kept as it was.';

  @override
  String get shellStorageFull =>
      'Your phone is out of storage, so nothing was saved. Free up some space, then try again.';

  @override
  String shellBookUpdatingStep(int from, int to) {
    return 'Updating from version $from to version $to.';
  }

  @override
  String get shellNewerBook =>
      'This book was made by a newer version of the app. Update the app to open it. Your data is unchanged.';

  @override
  String get subscribeTitle => 'Subscription';

  @override
  String get subscribeBenefit =>
      'Unlocks the whole app: read receipts with the AI on your iPhone, keep and view your book, and use Chat (Experimental).';

  @override
  String get subscribeBenefitNoAi =>
      'AI reading is not available on this iPhone. The subscription lets you keep and view your book, adding entries by hand.';

  @override
  String get subscribeKeepData =>
      'Without a subscription, your data stays on this iPhone, and you can export it in Settings.';

  @override
  String subscribePriceLine(String price, String period) {
    return '$price every $period';
  }

  @override
  String subscribePeriodDay(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count days',
      one: 'day',
    );
    return '$_temp0';
  }

  @override
  String subscribePeriodWeek(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count weeks',
      one: 'week',
    );
    return '$_temp0';
  }

  @override
  String subscribePeriodMonth(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count months',
      one: 'month',
    );
    return '$_temp0';
  }

  @override
  String subscribePeriodYear(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count years',
      one: 'year',
    );
    return '$_temp0';
  }

  @override
  String subscribeRenewal(String period) {
    return 'Renews every $period until you cancel. Cancel any time in Settings > [your name] > Subscriptions.';
  }

  @override
  String get subscribeButton => 'Subscribe';

  @override
  String get subscribeRestore => 'Restore purchases';

  @override
  String get subscribeTerms => 'Terms of Use';

  @override
  String get subscribePrivacy => 'Privacy Policy';

  @override
  String get subscribeEula => 'License Agreement (EULA)';

  @override
  String get subscribeSettingsLink => 'Settings and export';

  @override
  String get subscribeChecking => 'Checking the subscription…';

  @override
  String get subscribeCouldNotCheck => 'Could not check the subscription.';

  @override
  String get subscribeTryAgain => 'Try again';

  @override
  String get subscribePending => 'Waiting for approval.';

  @override
  String get subscribeNotAvailable =>
      'The subscription is not available right now.';

  @override
  String get subscribeOffline =>
      'Could not reach the App Store. Check your connection and try again.';

  @override
  String get subscribeFailed =>
      'The purchase did not go through. Please try again.';

  @override
  String get subscribeRestoreNone =>
      'No subscription was found for this Apple Account.';

  @override
  String get subscribeRestoreFailed =>
      'Could not restore purchases. Please try again.';

  @override
  String get subscribeExpired =>
      'Your subscription has ended. Your data is still on this iPhone.';

  @override
  String get subscribeRevoked =>
      'Your subscription is no longer active. Your data is still on this iPhone.';

  @override
  String get subscribeBillingRetry =>
      'Apple could not renew your subscription. Check your payment details in Settings > [your name] > Subscriptions.';

  @override
  String get subscribeActive => 'Active';

  @override
  String get subscribeActiveGrace => 'Active. Apple is retrying the payment.';

  @override
  String get subscribeInactive => 'No active subscription';

  @override
  String get summaryTitle => 'Summary';

  @override
  String get summaryKindMonth => 'Month';

  @override
  String get summaryKindQuarter => 'Quarter';

  @override
  String get summaryKindYtd => 'YTD';

  @override
  String get summaryKindYear => 'Year';

  @override
  String summaryPeriodQuarter(String year, int n) {
    return '$year Q$n';
  }

  @override
  String summaryPeriodYear(String year) {
    return '$year';
  }

  @override
  String summaryPeriodYtd(String year) {
    return '$year year to date';
  }

  @override
  String get summaryPrev => 'Previous period';

  @override
  String get summaryNext => 'Next period';

  @override
  String get summaryEmptyNoBook => 'No book is open yet.';

  @override
  String get summaryNoData => 'Nothing recorded in this period.';

  @override
  String get summaryLoadError => 'Could not load the summary.';

  @override
  String get summaryRetry => 'Try again';

  @override
  String get summaryLabelTotal => 'Total';

  @override
  String get summaryLabelRefunds => 'Refunds';

  @override
  String get summaryLabelPending => 'Pending';

  @override
  String get summaryLabelRows => 'Entries';

  @override
  String get summaryLabelShop => 'Shop';

  @override
  String get summaryLabelAmount => 'Amount';

  @override
  String get summaryLabelGroups => 'Groups';

  @override
  String get summaryDonutOther => 'Other';

  @override
  String get summaryBlockCategory => 'By category';

  @override
  String get summaryBlockBudget => 'Budget vs actual';

  @override
  String get summaryBlockPayment => 'By payment method';

  @override
  String get summaryBlockSource => 'By source';

  @override
  String get summaryBlockTrend => 'Month by month';

  @override
  String get summaryBlockShops => 'Top shops';

  @override
  String summaryOverBy(String amount) {
    return '$amount over';
  }

  @override
  String summaryUnsupported(String type) {
    return 'This block is not supported: $type';
  }

  @override
  String summaryMonthN(int n) {
    return '$n';
  }

  @override
  String get summarySourceReceipt => 'Receipt';

  @override
  String get summarySourceManual => 'Manual';

  @override
  String get summarySourceImport => 'Import';

  @override
  String get summarySourceFixed => 'Fixed';

  @override
  String get summaryPagesLabel => 'Summary pages';

  @override
  String get summaryPageBudget => 'Budget';

  @override
  String get summaryPageFixed => 'Fixed';

  @override
  String get summaryPagePayment => 'Payment';

  @override
  String get summaryPageCharts => 'Charts';

  @override
  String get summaryBlockVariable => 'Variable costs';

  @override
  String get summaryLabelVariableTotal => 'Total';

  @override
  String get summaryBlockSpending => 'Spending total';

  @override
  String get summaryBlockFixed => 'Fixed costs';

  @override
  String get summaryBlockForeign => 'Fixed costs in other currencies';

  @override
  String get summaryLabelSubtotal => 'Subtotal';

  @override
  String get summaryLabelCategory => 'Category';

  @override
  String get summaryLabelBudget => 'Budget';

  @override
  String get summaryLabelActual => 'Actual';

  @override
  String get summaryLabelRemaining => 'Remaining';

  @override
  String get summaryLabelItem => 'Item';

  @override
  String get summaryLabelPaymentMethod => 'Method';

  @override
  String get summaryNoFixed => 'No fixed costs yet.';

  @override
  String get fixedAdd => 'Add fixed cost';

  @override
  String get fixedManage => 'Edit fixed costs';

  @override
  String get fixedListTitle => 'Fixed costs';

  @override
  String get fixedNewTitle => 'New fixed cost';

  @override
  String get fixedEditTitle => 'Edit fixed cost';

  @override
  String get fixedLabel => 'Name';

  @override
  String get fixedAmount => 'Amount per month';

  @override
  String get fixedCurrency => 'Currency';

  @override
  String get fixedDay => 'Day of month';

  @override
  String get fixedCategory => 'Category';

  @override
  String get fixedPayment => 'Payment method';

  @override
  String get fixedFrom => 'From';

  @override
  String get fixedTo => 'Until';

  @override
  String get fixedHasEnd => 'Ends in a set month';

  @override
  String get fixedSave => 'Save';

  @override
  String get fixedCancel => 'Cancel';

  @override
  String get fixedDelete => 'Delete';

  @override
  String get fixedEdit => 'Edit';

  @override
  String get fixedPrevMonth => 'Previous month';

  @override
  String get fixedNextMonth => 'Next month';

  @override
  String fixedDeleteTitle(String label) {
    return 'Delete “$label”?';
  }

  @override
  String get fixedDeleteBody => 'It is taken out of the budget of every month.';

  @override
  String get fixedInUse =>
      'This fixed cost has entries in the book, so it cannot be deleted. Set an end month instead, or delete its entries first.';

  @override
  String get fixedOverlap =>
      'This category also has a category budget, so this amount would be budgeted twice in the spending total. Use a category of its own for fixed costs.';

  @override
  String get fixedErrLabel => 'Enter a name.';

  @override
  String get fixedErrAmount => 'Enter an amount.';

  @override
  String get fixedErrDay => 'Enter a day from 1 to 31.';

  @override
  String get fixedErrTo => 'The end month cannot be before the start month.';

  @override
  String get fixedErrChoose => 'Choose one.';

  @override
  String fixedSaveError(String detail) {
    return 'Could not save: $detail';
  }

  @override
  String get fixedLoadError => 'Could not load the fixed costs.';

  @override
  String fixedRowSummary(String amount, int day, String from, String to) {
    return '$amount · day $day · $from–$to';
  }

  @override
  String get fixedOpenEnded => 'open-ended';
}
