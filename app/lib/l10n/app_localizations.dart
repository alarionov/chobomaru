import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_ja.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('ja'),
  ];

  /// No description provided for @bookPrevMonth.
  ///
  /// In en, this message translates to:
  /// **'Previous month'**
  String get bookPrevMonth;

  /// No description provided for @bookNextMonth.
  ///
  /// In en, this message translates to:
  /// **'Next month'**
  String get bookNextMonth;

  /// No description provided for @bookPickMonth.
  ///
  /// In en, this message translates to:
  /// **'Choose month'**
  String get bookPickMonth;

  /// No description provided for @bookPrevYear.
  ///
  /// In en, this message translates to:
  /// **'Previous year'**
  String get bookPrevYear;

  /// No description provided for @bookNextYear.
  ///
  /// In en, this message translates to:
  /// **'Next year'**
  String get bookNextYear;

  /// No description provided for @bookTotal.
  ///
  /// In en, this message translates to:
  /// **'Total'**
  String get bookTotal;

  /// No description provided for @bookRefunds.
  ///
  /// In en, this message translates to:
  /// **'Refunds'**
  String get bookRefunds;

  /// No description provided for @bookColDate.
  ///
  /// In en, this message translates to:
  /// **'Date'**
  String get bookColDate;

  /// No description provided for @bookColShop.
  ///
  /// In en, this message translates to:
  /// **'Shop'**
  String get bookColShop;

  /// No description provided for @bookColCategory.
  ///
  /// In en, this message translates to:
  /// **'Category'**
  String get bookColCategory;

  /// No description provided for @bookColPayment.
  ///
  /// In en, this message translates to:
  /// **'Payment'**
  String get bookColPayment;

  /// No description provided for @bookColAmount.
  ///
  /// In en, this message translates to:
  /// **'Amount'**
  String get bookColAmount;

  /// No description provided for @bookSourceReceipt.
  ///
  /// In en, this message translates to:
  /// **'Receipt'**
  String get bookSourceReceipt;

  /// No description provided for @bookSourceManual.
  ///
  /// In en, this message translates to:
  /// **'Manual'**
  String get bookSourceManual;

  /// No description provided for @bookSourceImport.
  ///
  /// In en, this message translates to:
  /// **'Import'**
  String get bookSourceImport;

  /// No description provided for @bookSourceFixed.
  ///
  /// In en, this message translates to:
  /// **'Fixed'**
  String get bookSourceFixed;

  /// No description provided for @bookEmptyMonth.
  ///
  /// In en, this message translates to:
  /// **'No entries this month.'**
  String get bookEmptyMonth;

  /// No description provided for @bookNoBook.
  ///
  /// In en, this message translates to:
  /// **'No book yet'**
  String get bookNoBook;

  /// No description provided for @bookNoBookHint.
  ///
  /// In en, this message translates to:
  /// **'The household book could not be opened. Check Settings or restart the app.'**
  String get bookNoBookHint;

  /// No description provided for @bookRetry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get bookRetry;

  /// No description provided for @bookPossibleDuplicate.
  ///
  /// In en, this message translates to:
  /// **'Possible duplicate'**
  String get bookPossibleDuplicate;

  /// No description provided for @bookKeep.
  ///
  /// In en, this message translates to:
  /// **'Keep'**
  String get bookKeep;

  /// No description provided for @bookDrop.
  ///
  /// In en, this message translates to:
  /// **'Drop'**
  String get bookDrop;

  /// No description provided for @bookKeptSnack.
  ///
  /// In en, this message translates to:
  /// **'Kept.'**
  String get bookKeptSnack;

  /// No description provided for @bookDroppedSnack.
  ///
  /// In en, this message translates to:
  /// **'Dropped.'**
  String get bookDroppedSnack;

  /// No description provided for @bookDetailTitle.
  ///
  /// In en, this message translates to:
  /// **'Entry'**
  String get bookDetailTitle;

  /// No description provided for @bookFieldStatus.
  ///
  /// In en, this message translates to:
  /// **'Status'**
  String get bookFieldStatus;

  /// No description provided for @bookStatusPosted.
  ///
  /// In en, this message translates to:
  /// **'Posted'**
  String get bookStatusPosted;

  /// No description provided for @bookStatusPending.
  ///
  /// In en, this message translates to:
  /// **'Pending'**
  String get bookStatusPending;

  /// No description provided for @bookFieldSource.
  ///
  /// In en, this message translates to:
  /// **'Source'**
  String get bookFieldSource;

  /// No description provided for @bookFieldClaim.
  ///
  /// In en, this message translates to:
  /// **'Claim'**
  String get bookFieldClaim;

  /// No description provided for @bookYes.
  ///
  /// In en, this message translates to:
  /// **'Yes'**
  String get bookYes;

  /// No description provided for @bookFieldNote.
  ///
  /// In en, this message translates to:
  /// **'Note'**
  String get bookFieldNote;

  /// No description provided for @bookReceiptImage.
  ///
  /// In en, this message translates to:
  /// **'Receipt photo'**
  String get bookReceiptImage;

  /// No description provided for @bookNoReceiptImage.
  ///
  /// In en, this message translates to:
  /// **'No receipt photo for this entry.'**
  String get bookNoReceiptImage;

  /// No description provided for @bookEdit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get bookEdit;

  /// No description provided for @bookEditUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Editing is not available yet. Delete the entry and add it again.'**
  String get bookEditUnavailable;

  /// No description provided for @bookDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get bookDelete;

  /// No description provided for @bookDeleted.
  ///
  /// In en, this message translates to:
  /// **'Entry deleted.'**
  String get bookDeleted;

  /// No description provided for @bookUndo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get bookUndo;

  /// No description provided for @bookUndone.
  ///
  /// In en, this message translates to:
  /// **'Restored.'**
  String get bookUndone;

  /// No description provided for @bookAddEntry.
  ///
  /// In en, this message translates to:
  /// **'Add entry'**
  String get bookAddEntry;

  /// No description provided for @bookAmountHelp.
  ///
  /// In en, this message translates to:
  /// **'Whole yen. Use a minus sign for refunds.'**
  String get bookAmountHelp;

  /// No description provided for @bookAmountRequired.
  ///
  /// In en, this message translates to:
  /// **'Enter an amount.'**
  String get bookAmountRequired;

  /// No description provided for @bookAmountInvalid.
  ///
  /// In en, this message translates to:
  /// **'Enter a whole number of yen, not zero.'**
  String get bookAmountInvalid;

  /// No description provided for @bookCategoryRequired.
  ///
  /// In en, this message translates to:
  /// **'Choose a category.'**
  String get bookCategoryRequired;

  /// No description provided for @bookPaymentRequired.
  ///
  /// In en, this message translates to:
  /// **'Choose a payment method.'**
  String get bookPaymentRequired;

  /// No description provided for @bookSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get bookSave;

  /// No description provided for @bookSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved.'**
  String get bookSaved;

  /// No description provided for @bookNotSavedTitle.
  ///
  /// In en, this message translates to:
  /// **'Not saved'**
  String get bookNotSavedTitle;

  /// No description provided for @bookMonthShort.
  ///
  /// In en, this message translates to:
  /// **'{month, select, 1{Jan} 2{Feb} 3{Mar} 4{Apr} 5{May} 6{Jun} 7{Jul} 8{Aug} 9{Sep} 10{Oct} 11{Nov} 12{Dec} other{{month}}}'**
  String bookMonthShort(String month);

  /// No description provided for @bookPendingRows.
  ///
  /// In en, this message translates to:
  /// **'Pending ({count})'**
  String bookPendingRows(int count);

  /// No description provided for @bookLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load the book: {error}'**
  String bookLoadFailed(String error);

  /// No description provided for @bookActionFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed: {error}'**
  String bookActionFailed(String error);

  /// No description provided for @bookUndoFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not undo: {error}'**
  String bookUndoFailed(String error);

  /// No description provided for @bookSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not save: {error}'**
  String bookSaveFailed(String error);

  /// No description provided for @bookRejectedBody.
  ///
  /// In en, this message translates to:
  /// **'The entry was not added (reason: {outcome}).'**
  String bookRejectedBody(String outcome);

  /// No description provided for @bookEditTitle.
  ///
  /// In en, this message translates to:
  /// **'Edit entry'**
  String get bookEditTitle;

  /// No description provided for @bookEdited.
  ///
  /// In en, this message translates to:
  /// **'Changes saved.'**
  String get bookEdited;

  /// No description provided for @bookEditUnsupportedTitle.
  ///
  /// In en, this message translates to:
  /// **'Cannot edit this entry'**
  String get bookEditUnsupportedTitle;

  /// No description provided for @bookEditUnsupportedMixed.
  ///
  /// In en, this message translates to:
  /// **'This entry was paid with more than one payment method. Editing such entries is not supported yet: delete it and add it again.'**
  String get bookEditUnsupportedMixed;

  /// No description provided for @bookEditUnsupportedForeign.
  ///
  /// In en, this message translates to:
  /// **'This entry is in a foreign currency. Editing such entries is not supported yet: delete it and add it again.'**
  String get bookEditUnsupportedForeign;

  /// No description provided for @bookPaymentMixed.
  ///
  /// In en, this message translates to:
  /// **'Mixed'**
  String get bookPaymentMixed;

  /// No description provided for @bookNotConverted.
  ///
  /// In en, this message translates to:
  /// **'plus {amounts}, not converted'**
  String bookNotConverted(String amounts);

  /// No description provided for @dupMenuItem.
  ///
  /// In en, this message translates to:
  /// **'Find duplicates'**
  String get dupMenuItem;

  /// No description provided for @dupTitle.
  ///
  /// In en, this message translates to:
  /// **'Find duplicates'**
  String get dupTitle;

  /// No description provided for @dupUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Finding duplicates works once your book has been updated. Nothing was changed.'**
  String get dupUnavailable;

  /// No description provided for @dupLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not look for duplicates: {error}'**
  String dupLoadFailed(String error);

  /// No description provided for @dupNone.
  ///
  /// In en, this message translates to:
  /// **'No duplicates found.'**
  String get dupNone;

  /// No description provided for @dupExactTitle.
  ///
  /// In en, this message translates to:
  /// **'Exact copies'**
  String get dupExactTitle;

  /// No description provided for @dupExactHint.
  ///
  /// In en, this message translates to:
  /// **'The same receipt saved more than once.'**
  String get dupExactHint;

  /// No description provided for @dupSavedTimes.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{saved once} other{saved {n} times}}'**
  String dupSavedTimes(int n);

  /// No description provided for @dupRemoveExtra.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{Remove 1 extra copy (keep the earliest)…} other{Remove {n} extra copies (keep the earliest)…}}'**
  String dupRemoveExtra(int n);

  /// No description provided for @dupExactSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove the extra copies?'**
  String get dupExactSheetTitle;

  /// No description provided for @dupKeepsEarliest.
  ///
  /// In en, this message translates to:
  /// **'The earliest saved copy of each receipt stays in the book. These are removed:'**
  String get dupKeepsEarliest;

  /// No description provided for @dupSameSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'Same receipt: remove the others?'**
  String get dupSameSheetTitle;

  /// No description provided for @dupKeeps.
  ///
  /// In en, this message translates to:
  /// **'Stays in the book: {entry}. These are removed:'**
  String dupKeeps(String entry);

  /// No description provided for @dupLeaving.
  ///
  /// In en, this message translates to:
  /// **'−{amount} from your totals'**
  String dupLeaving(String amount);

  /// No description provided for @dupRemoveN.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{Remove 1} other{Remove {n}}}'**
  String dupRemoveN(int n);

  /// No description provided for @dupRemoved.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{Removed 1 copy.} other{Removed {n} copies.}}'**
  String dupRemoved(int n);

  /// No description provided for @dupContentTitle.
  ///
  /// In en, this message translates to:
  /// **'Same content'**
  String get dupContentTitle;

  /// No description provided for @dupContentHint.
  ///
  /// In en, this message translates to:
  /// **'Receipts with the same shop, date, total and items, from different photos.'**
  String get dupContentHint;

  /// No description provided for @dupReceiptN.
  ///
  /// In en, this message translates to:
  /// **'Receipt {n}'**
  String dupReceiptN(int n);

  /// No description provided for @dupMatch.
  ///
  /// In en, this message translates to:
  /// **'Match'**
  String get dupMatch;

  /// No description provided for @dupSame.
  ///
  /// In en, this message translates to:
  /// **'Same'**
  String get dupSame;

  /// No description provided for @dupDiffers.
  ///
  /// In en, this message translates to:
  /// **'Differs'**
  String get dupDiffers;

  /// No description provided for @dupFieldItems.
  ///
  /// In en, this message translates to:
  /// **'Items'**
  String get dupFieldItems;

  /// No description provided for @dupFieldPhoto.
  ///
  /// In en, this message translates to:
  /// **'Photo'**
  String get dupFieldPhoto;

  /// No description provided for @dupActionSame.
  ///
  /// In en, this message translates to:
  /// **'Same receipt'**
  String get dupActionSame;

  /// No description provided for @dupActionSeparate.
  ///
  /// In en, this message translates to:
  /// **'Separate purchases'**
  String get dupActionSeparate;

  /// No description provided for @dupActionLater.
  ///
  /// In en, this message translates to:
  /// **'Later'**
  String get dupActionLater;

  /// No description provided for @dupSameLeaves.
  ///
  /// In en, this message translates to:
  /// **'Same receipt: −{amount} from your totals'**
  String dupSameLeaves(String amount);

  /// No description provided for @dupSeparateDone.
  ///
  /// In en, this message translates to:
  /// **'Marked as separate purchases. They won\'t be shown again.'**
  String get dupSeparateDone;

  /// No description provided for @dupLaterDone.
  ///
  /// In en, this message translates to:
  /// **'Hidden until next time.'**
  String get dupLaterDone;

  /// No description provided for @bookItemsTitle.
  ///
  /// In en, this message translates to:
  /// **'Items'**
  String get bookItemsTitle;

  /// No description provided for @bookItemsHint.
  ///
  /// In en, this message translates to:
  /// **'Tap an item to move it to another category. Only this receipt changes.'**
  String get bookItemsHint;

  /// No description provided for @bookItemMoveTitle.
  ///
  /// In en, this message translates to:
  /// **'Move {name} ({amount}) to:'**
  String bookItemMoveTitle(String name, String amount);

  /// The amount an item edit moved between categories, e.g. ¥680: 食費 → 嗜好品
  ///
  /// In en, this message translates to:
  /// **'{amount}: {from} → {to}'**
  String bookItemMoved(String amount, String from, String to);

  /// No description provided for @bookItemUnchanged.
  ///
  /// In en, this message translates to:
  /// **'Nothing changed.'**
  String get bookItemUnchanged;

  /// No description provided for @bookItemMoveUndone.
  ///
  /// In en, this message translates to:
  /// **'The item is back where it was.'**
  String get bookItemMoveUndone;

  /// No description provided for @bookChangedInBook.
  ///
  /// In en, this message translates to:
  /// **'Changed in the book'**
  String get bookChangedInBook;

  /// No description provided for @budgetsTitle.
  ///
  /// In en, this message translates to:
  /// **'Budgets'**
  String get budgetsTitle;

  /// No description provided for @budgetsEdit.
  ///
  /// In en, this message translates to:
  /// **'Edit budgets'**
  String get budgetsEdit;

  /// No description provided for @budgetsSettingsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'A monthly budget for each category'**
  String get budgetsSettingsSubtitle;

  /// No description provided for @budgetsTotal.
  ///
  /// In en, this message translates to:
  /// **'Total monthly budget'**
  String get budgetsTotal;

  /// No description provided for @budgetsFixedNote.
  ///
  /// In en, this message translates to:
  /// **'Fixed costs are not listed here. Set them under Summary → Fixed.'**
  String get budgetsFixedNote;

  /// No description provided for @budgetsNone.
  ///
  /// In en, this message translates to:
  /// **'No budget'**
  String get budgetsNone;

  /// No description provided for @budgetsClearFor.
  ///
  /// In en, this message translates to:
  /// **'Clear the budget for {name}'**
  String budgetsClearFor(String name);

  /// No description provided for @budgetsSaved.
  ///
  /// In en, this message translates to:
  /// **'Budgets saved.'**
  String get budgetsSaved;

  /// No description provided for @budgetsLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not read your budgets.'**
  String get budgetsLoadFailed;

  /// No description provided for @budgetsNoCategories.
  ///
  /// In en, this message translates to:
  /// **'There are no categories to budget yet.'**
  String get budgetsNoCategories;

  /// No description provided for @budgetsDiscardTitle.
  ///
  /// In en, this message translates to:
  /// **'Discard your changes?'**
  String get budgetsDiscardTitle;

  /// No description provided for @budgetsDiscardBody.
  ///
  /// In en, this message translates to:
  /// **'The budgets you typed have not been saved.'**
  String get budgetsDiscardBody;

  /// No description provided for @budgetsKeepEditing.
  ///
  /// In en, this message translates to:
  /// **'Keep editing'**
  String get budgetsKeepEditing;

  /// No description provided for @budgetsDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get budgetsDiscard;

  /// No description provided for @budgetsGroupOther.
  ///
  /// In en, this message translates to:
  /// **'{name} (other)'**
  String budgetsGroupOther(String name);

  /// No description provided for @catTitle.
  ///
  /// In en, this message translates to:
  /// **'Categories'**
  String get catTitle;

  /// No description provided for @catSettingsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Add, rename or delete categories'**
  String get catSettingsSubtitle;

  /// No description provided for @catIntro.
  ///
  /// In en, this message translates to:
  /// **'Tap a category to rename or delete it.'**
  String get catIntro;

  /// No description provided for @catYours.
  ///
  /// In en, this message translates to:
  /// **'Your categories'**
  String get catYours;

  /// No description provided for @catFixedNote.
  ///
  /// In en, this message translates to:
  /// **'Fixed costs are set under Summary → Fixed. They have no budget here.'**
  String get catFixedNote;

  /// No description provided for @catLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not read your categories.'**
  String get catLoadFailed;

  /// No description provided for @catAdd.
  ///
  /// In en, this message translates to:
  /// **'Add a category'**
  String get catAdd;

  /// No description provided for @catAddTitle.
  ///
  /// In en, this message translates to:
  /// **'New category'**
  String get catAddTitle;

  /// No description provided for @catName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get catName;

  /// No description provided for @catGroup.
  ///
  /// In en, this message translates to:
  /// **'Group'**
  String get catGroup;

  /// No description provided for @catGroupNone.
  ///
  /// In en, this message translates to:
  /// **'No group'**
  String get catGroupNone;

  /// No description provided for @catAddConfirm.
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get catAddConfirm;

  /// No description provided for @catAdded.
  ///
  /// In en, this message translates to:
  /// **'Added {name}.'**
  String catAdded(String name);

  /// No description provided for @catErrName.
  ///
  /// In en, this message translates to:
  /// **'Type a name.'**
  String get catErrName;

  /// No description provided for @catErrSameName.
  ///
  /// In en, this message translates to:
  /// **'There is already a category with this name.'**
  String get catErrSameName;

  /// No description provided for @catAddRefused.
  ///
  /// In en, this message translates to:
  /// **'This category could not be added. Please try again.'**
  String get catAddRefused;

  /// No description provided for @catRename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get catRename;

  /// No description provided for @catRenameTitle.
  ///
  /// In en, this message translates to:
  /// **'Rename {name}'**
  String catRenameTitle(String name);

  /// No description provided for @catRenameConfirm.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get catRenameConfirm;

  /// No description provided for @catRenamed.
  ///
  /// In en, this message translates to:
  /// **'Renamed to {name}.'**
  String catRenamed(String name);

  /// No description provided for @catDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get catDelete;

  /// No description provided for @catDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete {name}?'**
  String catDeleteTitle(String name);

  /// No description provided for @catDeleteMoveTo.
  ///
  /// In en, this message translates to:
  /// **'Move its entries to'**
  String get catDeleteMoveTo;

  /// No description provided for @catDeleteCounting.
  ///
  /// In en, this message translates to:
  /// **'Counting entries…'**
  String get catDeleteCounting;

  /// No description provided for @catDeleteCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{No entries are filed under it.} =1{1 entry will move to {target}.} other{{count} entries will move to {target}.}}'**
  String catDeleteCount(int count, String target);

  /// No description provided for @catDeleteRules.
  ///
  /// In en, this message translates to:
  /// **'Its rules and its budget go with it: rules file into the new category, the budget is removed.'**
  String get catDeleteRules;

  /// No description provided for @catDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get catDeleteConfirm;

  /// No description provided for @catDeleted.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =0{Deleted {name}.} =1{Deleted {name}. 1 entry moved.} other{Deleted {name}. {count} entries moved.}}'**
  String catDeleted(int count, String name);

  /// No description provided for @catNoTarget.
  ///
  /// In en, this message translates to:
  /// **'Add another category first: the entries need somewhere to go.'**
  String get catNoTarget;

  /// No description provided for @catBudgetNone.
  ///
  /// In en, this message translates to:
  /// **'No budget'**
  String get catBudgetNone;

  /// No description provided for @catRules.
  ///
  /// In en, this message translates to:
  /// **'Rules'**
  String get catRules;

  /// No description provided for @catRulesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'\"Always file this as that\": see and delete your rules'**
  String get catRulesSubtitle;

  /// No description provided for @catClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get catClose;

  /// No description provided for @catFailed.
  ///
  /// In en, this message translates to:
  /// **'That did not work. Nothing was changed.'**
  String get catFailed;

  /// No description provided for @catUndo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get catUndo;

  /// No description provided for @catUndone.
  ///
  /// In en, this message translates to:
  /// **'Undone.'**
  String get catUndone;

  /// No description provided for @catUndoFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not undo.'**
  String get catUndoFailed;

  /// No description provided for @budgetSheetTitle.
  ///
  /// In en, this message translates to:
  /// **'Budget for {name}'**
  String budgetSheetTitle(String name);

  /// No description provided for @budgetFrom.
  ///
  /// In en, this message translates to:
  /// **'From {month} on. Earlier months keep their budget.'**
  String budgetFrom(String month);

  /// No description provided for @budgetAmount.
  ///
  /// In en, this message translates to:
  /// **'Monthly budget'**
  String get budgetAmount;

  /// No description provided for @budgetSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get budgetSave;

  /// No description provided for @budgetClear.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get budgetClear;

  /// No description provided for @budgetClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get budgetClose;

  /// No description provided for @budgetErrAmount.
  ///
  /// In en, this message translates to:
  /// **'Type an amount, or tap Clear for no budget.'**
  String get budgetErrAmount;

  /// No description provided for @budgetSaved.
  ///
  /// In en, this message translates to:
  /// **'Budget saved.'**
  String get budgetSaved;

  /// No description provided for @budgetCleared.
  ///
  /// In en, this message translates to:
  /// **'Budget cleared.'**
  String get budgetCleared;

  /// No description provided for @budgetFixed.
  ///
  /// In en, this message translates to:
  /// **'This is a fixed cost. Set it under Summary → Fixed.'**
  String get budgetFixed;

  /// No description provided for @budgetCantClear.
  ///
  /// In en, this message translates to:
  /// **'Clearing a budget is not possible yet. The budget was left as it was.'**
  String get budgetCantClear;

  /// No description provided for @budgetSet.
  ///
  /// In en, this message translates to:
  /// **'— Set'**
  String get budgetSet;

  /// No description provided for @budgetEmpty.
  ///
  /// In en, this message translates to:
  /// **'No budgets yet. Set a monthly budget per category to see what is left.'**
  String get budgetEmpty;

  /// No description provided for @budgetEmptyButton.
  ///
  /// In en, this message translates to:
  /// **'Set budgets'**
  String get budgetEmptyButton;

  /// No description provided for @chatTitle.
  ///
  /// In en, this message translates to:
  /// **'Chat'**
  String get chatTitle;

  /// No description provided for @chatEmpty.
  ///
  /// In en, this message translates to:
  /// **'Ask about your household book.\nFor example: “How much did I spend on food this month?”'**
  String get chatEmpty;

  /// No description provided for @chatInputHint.
  ///
  /// In en, this message translates to:
  /// **'Message'**
  String get chatInputHint;

  /// No description provided for @chatAnswerHint.
  ///
  /// In en, this message translates to:
  /// **'Answer the question'**
  String get chatAnswerHint;

  /// No description provided for @chatSend.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get chatSend;

  /// No description provided for @chatStop.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get chatStop;

  /// No description provided for @chatThinking.
  ///
  /// In en, this message translates to:
  /// **'Thinking… {seconds} s'**
  String chatThinking(int seconds);

  /// No description provided for @chatWorking.
  ///
  /// In en, this message translates to:
  /// **'Working…'**
  String get chatWorking;

  /// No description provided for @chatStopped.
  ///
  /// In en, this message translates to:
  /// **'Stopped.'**
  String get chatStopped;

  /// No description provided for @chatConfirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get chatConfirm;

  /// No description provided for @chatCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get chatCancel;

  /// No description provided for @chatConfirmHint.
  ///
  /// In en, this message translates to:
  /// **'Nothing changes until you tap Confirm.'**
  String get chatConfirmHint;

  /// No description provided for @chatAwaitingConfirm.
  ///
  /// In en, this message translates to:
  /// **'Tap Confirm or Cancel on the card first.'**
  String get chatAwaitingConfirm;

  /// No description provided for @chatStateDone.
  ///
  /// In en, this message translates to:
  /// **'Saved'**
  String get chatStateDone;

  /// No description provided for @chatStateLookedUp.
  ///
  /// In en, this message translates to:
  /// **'Looked up'**
  String get chatStateLookedUp;

  /// No description provided for @chatStateApplying.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get chatStateApplying;

  /// No description provided for @chatStateDeclined.
  ///
  /// In en, this message translates to:
  /// **'Cancelled. Nothing was changed.'**
  String get chatStateDeclined;

  /// No description provided for @chatStateFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not do this: {detail}'**
  String chatStateFailed(String detail);

  /// No description provided for @chatToolPeriod.
  ///
  /// In en, this message translates to:
  /// **'Look up totals'**
  String get chatToolPeriod;

  /// No description provided for @chatToolAppStatus.
  ///
  /// In en, this message translates to:
  /// **'Check the app status'**
  String get chatToolAppStatus;

  /// No description provided for @chatFieldProcessing.
  ///
  /// In en, this message translates to:
  /// **'Being read'**
  String get chatFieldProcessing;

  /// No description provided for @chatFieldWaitingReview.
  ///
  /// In en, this message translates to:
  /// **'Waiting for review'**
  String get chatFieldWaitingReview;

  /// No description provided for @chatFieldSavedToday.
  ///
  /// In en, this message translates to:
  /// **'Saved today'**
  String get chatFieldSavedToday;

  /// No description provided for @chatToolManual.
  ///
  /// In en, this message translates to:
  /// **'Add a purchase'**
  String get chatToolManual;

  /// No description provided for @chatToolRuleAdd.
  ///
  /// In en, this message translates to:
  /// **'New category rule'**
  String get chatToolRuleAdd;

  /// No description provided for @chatToolRuleRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove a category rule'**
  String get chatToolRuleRemove;

  /// No description provided for @chatToolOther.
  ///
  /// In en, this message translates to:
  /// **'Action: {name}'**
  String chatToolOther(String name);

  /// No description provided for @chatFieldPeriod.
  ///
  /// In en, this message translates to:
  /// **'Period'**
  String get chatFieldPeriod;

  /// No description provided for @chatFieldTotal.
  ///
  /// In en, this message translates to:
  /// **'Total'**
  String get chatFieldTotal;

  /// No description provided for @chatFieldDate.
  ///
  /// In en, this message translates to:
  /// **'Date'**
  String get chatFieldDate;

  /// No description provided for @chatFieldAmount.
  ///
  /// In en, this message translates to:
  /// **'Amount'**
  String get chatFieldAmount;

  /// No description provided for @chatFieldCategory.
  ///
  /// In en, this message translates to:
  /// **'Category'**
  String get chatFieldCategory;

  /// No description provided for @chatFieldStore.
  ///
  /// In en, this message translates to:
  /// **'Shop'**
  String get chatFieldStore;

  /// No description provided for @chatFieldPayment.
  ///
  /// In en, this message translates to:
  /// **'Payment'**
  String get chatFieldPayment;

  /// No description provided for @chatFieldNote.
  ///
  /// In en, this message translates to:
  /// **'Note'**
  String get chatFieldNote;

  /// No description provided for @chatFieldRule.
  ///
  /// In en, this message translates to:
  /// **'Rule'**
  String get chatFieldRule;

  /// No description provided for @chatFieldWhy.
  ///
  /// In en, this message translates to:
  /// **'Why'**
  String get chatFieldWhy;

  /// No description provided for @chatFieldNewCategory.
  ///
  /// In en, this message translates to:
  /// **'New category'**
  String get chatFieldNewCategory;

  /// No description provided for @chatPeriodRange.
  ///
  /// In en, this message translates to:
  /// **'{from} – {to}'**
  String chatPeriodRange(String from, String to);

  /// No description provided for @chatPastNone.
  ///
  /// In en, this message translates to:
  /// **'No past purchases change. The rule applies from now on.'**
  String get chatPastNone;

  /// No description provided for @chatPastApply.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Also re-file 1 past purchase} other{Also re-file {count} past purchases}}'**
  String chatPastApply(int count);

  /// No description provided for @chatPastApplyHint.
  ///
  /// In en, this message translates to:
  /// **'Off: only new receipts follow the rule.'**
  String get chatPastApplyHint;

  /// No description provided for @chatPayCash.
  ///
  /// In en, this message translates to:
  /// **'Cash'**
  String get chatPayCash;

  /// No description provided for @chatPayCard.
  ///
  /// In en, this message translates to:
  /// **'Credit card'**
  String get chatPayCard;

  /// No description provided for @chatPayQr.
  ///
  /// In en, this message translates to:
  /// **'QR payment'**
  String get chatPayQr;

  /// No description provided for @chatPayEmoney.
  ///
  /// In en, this message translates to:
  /// **'E-money'**
  String get chatPayEmoney;

  /// No description provided for @chatPossibleDuplicate.
  ///
  /// In en, this message translates to:
  /// **'This looks like a purchase that is already in the book. Check it in Book.'**
  String get chatPossibleDuplicate;

  /// No description provided for @chatNotAvailable.
  ///
  /// In en, this message translates to:
  /// **'Chat is not available: {detail}'**
  String chatNotAvailable(String detail);

  /// No description provided for @chatNoEngine.
  ///
  /// In en, this message translates to:
  /// **'the model runtime is not running'**
  String get chatNoEngine;

  /// No description provided for @chatModelError.
  ///
  /// In en, this message translates to:
  /// **'The model could not answer. Please try again.'**
  String get chatModelError;

  /// No description provided for @chatParseError.
  ///
  /// In en, this message translates to:
  /// **'The model\'s reply could not be read. Please try rewording your message.'**
  String get chatParseError;

  /// No description provided for @chatRawJson.
  ///
  /// In en, this message translates to:
  /// **'Raw JSON'**
  String get chatRawJson;

  /// No description provided for @chatDevStats.
  ///
  /// In en, this message translates to:
  /// **'{tokens} tokens · {tps} tok/s · prompt {prompt} · cached {cached} · state restored: {restored}'**
  String chatDevStats(
    int tokens,
    String tps,
    int prompt,
    int cached,
    String restored,
  );

  /// No description provided for @chatLoadingModel.
  ///
  /// In en, this message translates to:
  /// **'Loading model… {seconds} s'**
  String chatLoadingModel(int seconds);

  /// No description provided for @chatGettingReady.
  ///
  /// In en, this message translates to:
  /// **'Getting chat ready…'**
  String get chatGettingReady;

  /// No description provided for @chatNoModel.
  ///
  /// In en, this message translates to:
  /// **'The model file is not on this device yet. See the Settings tab for where to put it.'**
  String get chatNoModel;

  /// No description provided for @chatDevProfile.
  ///
  /// In en, this message translates to:
  /// **'sampling {sample}% · decode {decode}%'**
  String chatDevProfile(String sample, String decode);

  /// No description provided for @chatTitleExperimental.
  ///
  /// In en, this message translates to:
  /// **'Chat (Experimental)'**
  String get chatTitleExperimental;

  /// No description provided for @chatEmptyExperimental.
  ///
  /// In en, this message translates to:
  /// **'Experimental: ask about your household book, record a purchase or change how purchases are filed. The assistant can look up totals and propose changes; nothing is saved until you tap Confirm, and it can make mistakes.'**
  String get chatEmptyExperimental;

  /// No description provided for @chatStatusPending.
  ///
  /// In en, this message translates to:
  /// **'Not saved yet — confirm above'**
  String get chatStatusPending;

  /// No description provided for @chatStatusSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved'**
  String get chatStatusSaved;

  /// No description provided for @chatStatusCancelled.
  ///
  /// In en, this message translates to:
  /// **'Cancelled'**
  String get chatStatusCancelled;

  /// No description provided for @chatStatusNotSaved.
  ///
  /// In en, this message translates to:
  /// **'Not saved'**
  String get chatStatusNotSaved;

  /// No description provided for @chatNeedDetail.
  ///
  /// In en, this message translates to:
  /// **'I need more detail: {detail}'**
  String chatNeedDetail(String detail);

  /// No description provided for @chatProblemAmount.
  ///
  /// In en, this message translates to:
  /// **'the amount in yen'**
  String get chatProblemAmount;

  /// No description provided for @chatProblemCategory.
  ///
  /// In en, this message translates to:
  /// **'which category'**
  String get chatProblemCategory;

  /// No description provided for @chatProblemDate.
  ///
  /// In en, this message translates to:
  /// **'the date'**
  String get chatProblemDate;

  /// No description provided for @chatProblemPeriod.
  ///
  /// In en, this message translates to:
  /// **'which period (e.g. this month)'**
  String get chatProblemPeriod;

  /// No description provided for @chatProblemMonth.
  ///
  /// In en, this message translates to:
  /// **'which month'**
  String get chatProblemMonth;

  /// No description provided for @chatProblemYear.
  ///
  /// In en, this message translates to:
  /// **'which year'**
  String get chatProblemYear;

  /// No description provided for @chatProblemCondition.
  ///
  /// In en, this message translates to:
  /// **'which items or shops this is about'**
  String get chatProblemCondition;

  /// No description provided for @chatProblemRuleOp.
  ///
  /// In en, this message translates to:
  /// **'whether to add or remove the rule'**
  String get chatProblemRuleOp;

  /// No description provided for @chatProblemPayment.
  ///
  /// In en, this message translates to:
  /// **'how you paid'**
  String get chatProblemPayment;

  /// No description provided for @chatProblemOther.
  ///
  /// In en, this message translates to:
  /// **'what you would like to do'**
  String get chatProblemOther;

  /// No description provided for @chatListSeparator.
  ///
  /// In en, this message translates to:
  /// **', '**
  String get chatListSeparator;

  /// No description provided for @chatPossibleDuplicateCounted.
  ///
  /// In en, this message translates to:
  /// **'Counted. It may repeat a purchase already in the book: Book > Find duplicates can tidy it.'**
  String get chatPossibleDuplicateCounted;

  /// No description provided for @chatFieldPast.
  ///
  /// In en, this message translates to:
  /// **'Past purchases'**
  String get chatFieldPast;

  /// The chat prompt does not fit the model's context because of the number of categories.
  ///
  /// In en, this message translates to:
  /// **'Chat can\'t start: you have too many categories for the chat ({count}). Reading receipts still works.'**
  String chatFitCategories(int count);

  /// The categories fit, but this message (with its tool results) does not fit the model's context.
  ///
  /// In en, this message translates to:
  /// **'This message is too long for the chat. Please send a shorter one.'**
  String get chatFitMessage;

  /// No description provided for @chatExperimental.
  ///
  /// In en, this message translates to:
  /// **'Experimental'**
  String get chatExperimental;

  /// No description provided for @chatExplainPurpose.
  ///
  /// In en, this message translates to:
  /// **'The AI model reads your receipts and answers questions about your own records, right on this iPhone. Nothing leaves the phone.'**
  String get chatExplainPurpose;

  /// No description provided for @chatExplainSize.
  ///
  /// In en, this message translates to:
  /// **'The AI model is {size}. Wi-Fi is recommended for the download.'**
  String chatExplainSize(String size);

  /// No description provided for @chatExperimentalNote.
  ///
  /// In en, this message translates to:
  /// **'Chat is experimental. It answers questions about your own records only and gives no financial, tax or legal advice. Answers may be wrong, so check figures in the Book.'**
  String get chatExperimentalNote;

  /// No description provided for @correctionTitle.
  ///
  /// In en, this message translates to:
  /// **'Correct / save'**
  String get correctionTitle;

  /// No description provided for @correctionMerchant.
  ///
  /// In en, this message translates to:
  /// **'Shop'**
  String get correctionMerchant;

  /// No description provided for @correctionDate.
  ///
  /// In en, this message translates to:
  /// **'Date (YYYY-MM-DD)'**
  String get correctionDate;

  /// No description provided for @correctionTotal.
  ///
  /// In en, this message translates to:
  /// **'Total (¥)'**
  String get correctionTotal;

  /// No description provided for @correctionRegistration.
  ///
  /// In en, this message translates to:
  /// **'Registration number (T + 13 digits)'**
  String get correctionRegistration;

  /// No description provided for @correctionCategory.
  ///
  /// In en, this message translates to:
  /// **'Category'**
  String get correctionCategory;

  /// No description provided for @correctionPayment.
  ///
  /// In en, this message translates to:
  /// **'Payment'**
  String get correctionPayment;

  /// No description provided for @correctionItems.
  ///
  /// In en, this message translates to:
  /// **'Items ({count})'**
  String correctionItems(int count);

  /// No description provided for @correctionItemName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get correctionItemName;

  /// No description provided for @correctionItemYen.
  ///
  /// In en, this message translates to:
  /// **'¥'**
  String get correctionItemYen;

  /// No description provided for @correctionItemTax.
  ///
  /// In en, this message translates to:
  /// **'%'**
  String get correctionItemTax;

  /// No description provided for @correctionAddItem.
  ///
  /// In en, this message translates to:
  /// **'Add item'**
  String get correctionAddItem;

  /// No description provided for @correctionSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get correctionSave;

  /// No description provided for @correctionDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get correctionDiscard;

  /// No description provided for @correctionErrWholeYen.
  ///
  /// In en, this message translates to:
  /// **'whole yen amount'**
  String get correctionErrWholeYen;

  /// No description provided for @correctionErrDate.
  ///
  /// In en, this message translates to:
  /// **'date YYYY-MM-DD'**
  String get correctionErrDate;

  /// No description provided for @correctionErrRegistration.
  ///
  /// In en, this message translates to:
  /// **'T + 13 digits, or empty'**
  String get correctionErrRegistration;

  /// No description provided for @correctionErrYen.
  ///
  /// In en, this message translates to:
  /// **'yen'**
  String get correctionErrYen;

  /// No description provided for @correctionErrPercent.
  ///
  /// In en, this message translates to:
  /// **'%'**
  String get correctionErrPercent;

  /// No description provided for @correctionErrRequired.
  ///
  /// In en, this message translates to:
  /// **'required'**
  String get correctionErrRequired;

  /// No description provided for @correctionErrComposing.
  ///
  /// In en, this message translates to:
  /// **'finish typing first'**
  String get correctionErrComposing;

  /// No description provided for @correctionFixFields.
  ///
  /// In en, this message translates to:
  /// **'Fix the marked fields'**
  String get correctionFixFields;

  /// No description provided for @correctionNotSavedTitle.
  ///
  /// In en, this message translates to:
  /// **'Not saved to the book'**
  String get correctionNotSavedTitle;

  /// No description provided for @correctionNotSavedBody.
  ///
  /// In en, this message translates to:
  /// **'The household book is not open ({detail}).'**
  String correctionNotSavedBody(String detail);

  /// No description provided for @correctionSaveFailedTitle.
  ///
  /// In en, this message translates to:
  /// **'Could not save to the book'**
  String get correctionSaveFailedTitle;

  /// No description provided for @correctionSavedTitle.
  ///
  /// In en, this message translates to:
  /// **'Saved'**
  String get correctionSavedTitle;

  /// No description provided for @correctionSavedBody.
  ///
  /// In en, this message translates to:
  /// **'Added to the book: {shop} {total} on {date}.'**
  String correctionSavedBody(String shop, String total, String date);

  /// No description provided for @correctionDupTitle.
  ///
  /// In en, this message translates to:
  /// **'Possible duplicate'**
  String get correctionDupTitle;

  /// No description provided for @correctionDupBody.
  ///
  /// In en, this message translates to:
  /// **'{shop} {total} on {date} looks like an earlier purchase:\n{oldShop} {oldTotal} on {oldDate}.\n\nIt is held (not counted) until you choose.'**
  String correctionDupBody(
    String shop,
    String total,
    String date,
    String oldShop,
    String oldTotal,
    String oldDate,
  );

  /// No description provided for @correctionDupDrop.
  ///
  /// In en, this message translates to:
  /// **'Drop'**
  String get correctionDupDrop;

  /// No description provided for @correctionDupKeep.
  ///
  /// In en, this message translates to:
  /// **'Keep'**
  String get correctionDupKeep;

  /// No description provided for @correctionKeptTitle.
  ///
  /// In en, this message translates to:
  /// **'Kept'**
  String get correctionKeptTitle;

  /// No description provided for @correctionKeptBody.
  ///
  /// In en, this message translates to:
  /// **'Added to the book, marked as a possible duplicate.'**
  String get correctionKeptBody;

  /// No description provided for @correctionDroppedTitle.
  ///
  /// In en, this message translates to:
  /// **'Dropped'**
  String get correctionDroppedTitle;

  /// No description provided for @correctionDroppedBody.
  ///
  /// In en, this message translates to:
  /// **'Not added to the book.'**
  String get correctionDroppedBody;

  /// No description provided for @correctionDecisionFailedTitle.
  ///
  /// In en, this message translates to:
  /// **'Decision failed'**
  String get correctionDecisionFailedTitle;

  /// No description provided for @correctionDecisionFailedBody.
  ///
  /// In en, this message translates to:
  /// **'The receipt stays held (not counted). Decide it later on the Book page.\n{detail}'**
  String correctionDecisionFailedBody(String detail);

  /// No description provided for @correctionOutcomeTitle.
  ///
  /// In en, this message translates to:
  /// **'Book: {outcome}'**
  String correctionOutcomeTitle(String outcome);

  /// The core answered something the app could not read (a malformed document). Plain; never the raw error.
  ///
  /// In en, this message translates to:
  /// **'Something went wrong reading the book. Nothing was changed.'**
  String get errBookAnswer;

  /// The reason after 'Could not …: '. Same meaning as errBookAnswer.
  ///
  /// In en, this message translates to:
  /// **'something went wrong reading the book. Nothing was changed.'**
  String get errReasonBookAnswer;

  /// No description provided for @errReasonStorage.
  ///
  /// In en, this message translates to:
  /// **'your phone is out of storage.'**
  String get errReasonStorage;

  /// No description provided for @errReasonFile.
  ///
  /// In en, this message translates to:
  /// **'a file could not be read or saved.'**
  String get errReasonFile;

  /// The reason after 'Could not …: ' for any other failure. The raw error text goes to the log only.
  ///
  /// In en, this message translates to:
  /// **'something went wrong. Please try again.'**
  String get errReasonUnexpected;

  /// No description provided for @errReasonBookNotUpdated.
  ///
  /// In en, this message translates to:
  /// **'your book has not finished updating yet. Nothing was changed.'**
  String get errReasonBookNotUpdated;

  /// No description provided for @exchangeExport.
  ///
  /// In en, this message translates to:
  /// **'Export'**
  String get exchangeExport;

  /// No description provided for @exchangeImport.
  ///
  /// In en, this message translates to:
  /// **'Import'**
  String get exchangeImport;

  /// No description provided for @exchangeHint.
  ///
  /// In en, this message translates to:
  /// **'You choose where the file goes, in Files. Nothing is uploaded.'**
  String get exchangeHint;

  /// No description provided for @exchangeExportTitle.
  ///
  /// In en, this message translates to:
  /// **'Export the book'**
  String get exchangeExportTitle;

  /// No description provided for @exchangeKindBook.
  ///
  /// In en, this message translates to:
  /// **'Book and settings (.chobo.zip)'**
  String get exchangeKindBook;

  /// No description provided for @exchangeKindBookHint.
  ///
  /// In en, this message translates to:
  /// **'This app can import it again. The sheet inside opens in a spreadsheet.'**
  String get exchangeKindBookHint;

  /// No description provided for @exchangeKindCsv.
  ///
  /// In en, this message translates to:
  /// **'Sheet only (.csv)'**
  String get exchangeKindCsv;

  /// No description provided for @exchangeKindCsvHint.
  ///
  /// In en, this message translates to:
  /// **'For a spreadsheet app. This app cannot import it back.'**
  String get exchangeKindCsvHint;

  /// No description provided for @exchangeWithPassword.
  ///
  /// In en, this message translates to:
  /// **'With password'**
  String get exchangeWithPassword;

  /// No description provided for @exchangePasswordNote.
  ///
  /// In en, this message translates to:
  /// **'Only this app can open a password-protected file.'**
  String get exchangePasswordNote;

  /// No description provided for @exchangeContinue.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get exchangeContinue;

  /// No description provided for @exchangeSetPasswordTitle.
  ///
  /// In en, this message translates to:
  /// **'Set a password'**
  String get exchangeSetPasswordTitle;

  /// No description provided for @exchangePassword.
  ///
  /// In en, this message translates to:
  /// **'Password'**
  String get exchangePassword;

  /// No description provided for @exchangePasswordAgain.
  ///
  /// In en, this message translates to:
  /// **'Password again'**
  String get exchangePasswordAgain;

  /// No description provided for @exchangeShowPassword.
  ///
  /// In en, this message translates to:
  /// **'Show password'**
  String get exchangeShowPassword;

  /// No description provided for @exchangeHidePassword.
  ///
  /// In en, this message translates to:
  /// **'Hide password'**
  String get exchangeHidePassword;

  /// No description provided for @exchangeTooShort.
  ///
  /// In en, this message translates to:
  /// **'At least {n} characters.'**
  String exchangeTooShort(int n);

  /// No description provided for @exchangeMismatch.
  ///
  /// In en, this message translates to:
  /// **'The two passwords are different.'**
  String get exchangeMismatch;

  /// No description provided for @exchangeStrengthFair.
  ///
  /// In en, this message translates to:
  /// **'Strength: fair. Longer is stronger.'**
  String get exchangeStrengthFair;

  /// No description provided for @exchangeStrengthGood.
  ///
  /// In en, this message translates to:
  /// **'Strength: good.'**
  String get exchangeStrengthGood;

  /// No description provided for @exchangeStrengthStrong.
  ///
  /// In en, this message translates to:
  /// **'Strength: strong.'**
  String get exchangeStrengthStrong;

  /// No description provided for @exchangeForgetTitle.
  ///
  /// In en, this message translates to:
  /// **'Keep this password safe'**
  String get exchangeForgetTitle;

  /// No description provided for @exchangeForgetBody.
  ///
  /// In en, this message translates to:
  /// **'If you forget this password, nobody can open the file: not you, not this app, not anyone. It cannot be recovered or reset.'**
  String get exchangeForgetBody;

  /// No description provided for @exchangeForgetOk.
  ///
  /// In en, this message translates to:
  /// **'I understand, save'**
  String get exchangeForgetOk;

  /// No description provided for @exchangeSaved.
  ///
  /// In en, this message translates to:
  /// **'{name}: Saved'**
  String exchangeSaved(String name);

  /// No description provided for @exchangeOpenPasswordTitle.
  ///
  /// In en, this message translates to:
  /// **'This file has a password'**
  String get exchangeOpenPasswordTitle;

  /// No description provided for @exchangeWrongPassword.
  ///
  /// In en, this message translates to:
  /// **'Wrong password, or the file is damaged. Try again.'**
  String get exchangeWrongPassword;

  /// No description provided for @exchangeOpen.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get exchangeOpen;

  /// No description provided for @exchangeNotABook.
  ///
  /// In en, this message translates to:
  /// **'This is not a book file from this app.'**
  String get exchangeNotABook;

  /// No description provided for @exchangeNewer.
  ///
  /// In en, this message translates to:
  /// **'This file was made by a newer version of this app. Update the app, then import it.'**
  String get exchangeNewer;

  /// No description provided for @exchangeDamaged.
  ///
  /// In en, this message translates to:
  /// **'This file is damaged and cannot be imported.'**
  String get exchangeDamaged;

  /// No description provided for @exchangeProtectedUnsupported.
  ///
  /// In en, this message translates to:
  /// **'This file has a password. This version of the app cannot open password-protected files yet.'**
  String get exchangeProtectedUnsupported;

  /// No description provided for @exchangeEmptyPassword.
  ///
  /// In en, this message translates to:
  /// **'Enter the password.'**
  String get exchangeEmptyPassword;

  /// No description provided for @exchangeInvalidPassword.
  ///
  /// In en, this message translates to:
  /// **'This password contains characters that cannot be used. Type it again.'**
  String get exchangeInvalidPassword;

  /// No description provided for @exchangeNoMemory.
  ///
  /// In en, this message translates to:
  /// **'Not enough memory for the password step. Close other apps and try again.'**
  String get exchangeNoMemory;

  /// No description provided for @exchangeFileAccess.
  ///
  /// In en, this message translates to:
  /// **'Could not read or write the temporary file. Check the free space and try again.'**
  String get exchangeFileAccess;

  /// No description provided for @exchangeContainerFailed.
  ///
  /// In en, this message translates to:
  /// **'The password step could not finish. Try again.'**
  String get exchangeContainerFailed;

  /// No description provided for @exchangeFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not finish: {detail}'**
  String exchangeFailed(String detail);

  /// No description provided for @exchangeNoBook.
  ///
  /// In en, this message translates to:
  /// **'The book is not open.'**
  String get exchangeNoBook;

  /// No description provided for @exchangePreviewTitle.
  ///
  /// In en, this message translates to:
  /// **'Check before importing'**
  String get exchangePreviewTitle;

  /// No description provided for @exchangePreviewFile.
  ///
  /// In en, this message translates to:
  /// **'File made {date} (app version {version})'**
  String exchangePreviewFile(String date, String version);

  /// No description provided for @exchangePreviewRows.
  ///
  /// In en, this message translates to:
  /// **'Rows to add: {n}'**
  String exchangePreviewRows(int n);

  /// No description provided for @exchangePreviewDates.
  ///
  /// In en, this message translates to:
  /// **'Dates: {from} to {to}'**
  String exchangePreviewDates(String from, String to);

  /// No description provided for @exchangePreviewTotal.
  ///
  /// In en, this message translates to:
  /// **'Total: {amount}'**
  String exchangePreviewTotal(String amount);

  /// No description provided for @exchangePreviewDuplicates.
  ///
  /// In en, this message translates to:
  /// **'Marked as possible duplicates in the file: {n}'**
  String exchangePreviewDuplicates(int n);

  /// No description provided for @exchangePreviewHeld.
  ///
  /// In en, this message translates to:
  /// **'Rows set aside (unknown category or payment method): {n}'**
  String exchangePreviewHeld(int n);

  /// No description provided for @exchangePreviewSameFile.
  ///
  /// In en, this message translates to:
  /// **'This file was already imported into this book. No rows would be added.'**
  String get exchangePreviewSameFile;

  /// No description provided for @exchangePreviewSettings.
  ///
  /// In en, this message translates to:
  /// **'Settings added or updated: {categories} categories, {rules} rules, {budgets} budgets, {methods} payment methods, {fixed} fixed costs.'**
  String exchangePreviewSettings(
    int categories,
    int rules,
    int budgets,
    int methods,
    int fixed,
  );

  /// No description provided for @exchangePreviewForeign.
  ///
  /// In en, this message translates to:
  /// **'plus {currency} {amount}, not converted'**
  String exchangePreviewForeign(String currency, String amount);

  /// No description provided for @exchangePreviewKeeps.
  ///
  /// In en, this message translates to:
  /// **'Nothing in this book is removed.'**
  String get exchangePreviewKeeps;

  /// No description provided for @exchangePreviewNoDetails.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{1 row will be restored without its details.} other{{n} rows will be restored without their details.}}'**
  String exchangePreviewNoDetails(int n);

  /// No description provided for @exchangePreviewRephoto.
  ///
  /// In en, this message translates to:
  /// **'A receipt photographed again after a restore is not recognised as a duplicate.'**
  String get exchangePreviewRephoto;

  /// No description provided for @exchangeNoPhotos.
  ///
  /// In en, this message translates to:
  /// **'Receipt photos are not included in the file.'**
  String get exchangeNoPhotos;

  /// No description provided for @exchangeConfirm.
  ///
  /// In en, this message translates to:
  /// **'Import'**
  String get exchangeConfirm;

  /// No description provided for @exchangeImported.
  ///
  /// In en, this message translates to:
  /// **'Imported {n} rows.'**
  String exchangeImported(int n);

  /// No description provided for @exchangeUndo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get exchangeUndo;

  /// No description provided for @exchangeUndone.
  ///
  /// In en, this message translates to:
  /// **'Import undone.'**
  String get exchangeUndone;

  /// No description provided for @exchangeReceiptText.
  ///
  /// In en, this message translates to:
  /// **'Text read from receipts'**
  String get exchangeReceiptText;

  /// No description provided for @exchangeTextMasked.
  ///
  /// In en, this message translates to:
  /// **'Hide private numbers'**
  String get exchangeTextMasked;

  /// No description provided for @exchangeTextMaskedHint.
  ///
  /// In en, this message translates to:
  /// **'Numbers such as card or phone numbers are hidden.'**
  String get exchangeTextMaskedHint;

  /// No description provided for @exchangeTextFull.
  ///
  /// In en, this message translates to:
  /// **'All text'**
  String get exchangeTextFull;

  /// No description provided for @exchangeTextFullHint.
  ///
  /// In en, this message translates to:
  /// **'As it was read, card and phone numbers included.'**
  String get exchangeTextFullHint;

  /// No description provided for @exchangeTextNone.
  ///
  /// In en, this message translates to:
  /// **'No text'**
  String get exchangeTextNone;

  /// No description provided for @exchangeTextNoneHint.
  ///
  /// In en, this message translates to:
  /// **'The read text is left out. Your purchases are exported as usual.'**
  String get exchangeTextNoneHint;

  /// No description provided for @exchangePreviewMarkedHint.
  ///
  /// In en, this message translates to:
  /// **'They come back marked. You decide on each one in the Book. Every other row is added.'**
  String get exchangePreviewMarkedHint;

  /// No description provided for @exchangeNotImported.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{1 entry was not imported.} other{{n} entries were not imported.}}'**
  String exchangeNotImported(int n);

  /// No description provided for @exchangeNotImportedTitle.
  ///
  /// In en, this message translates to:
  /// **'Import finished'**
  String get exchangeNotImportedTitle;

  /// No description provided for @exchangeNotImportedRest.
  ///
  /// In en, this message translates to:
  /// **'Everything else in the file was imported.'**
  String get exchangeNotImportedRest;

  /// No description provided for @exchangeNotImportedShow.
  ///
  /// In en, this message translates to:
  /// **'See the list'**
  String get exchangeNotImportedShow;

  /// No description provided for @exchangeNotImportedOk.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get exchangeNotImportedOk;

  /// No description provided for @exchangeNotImportedListTitle.
  ///
  /// In en, this message translates to:
  /// **'Not imported'**
  String get exchangeNotImportedListTitle;

  /// No description provided for @exchangeNotImportedListHint.
  ///
  /// In en, this message translates to:
  /// **'These entries of the file were left out. Your book has everything else. You can add one by hand if you need it.'**
  String get exchangeNotImportedListHint;

  /// No description provided for @exchangeNotImportedLine.
  ///
  /// In en, this message translates to:
  /// **'Line {line} of the sheet'**
  String exchangeNotImportedLine(int line);

  /// No description provided for @exchangeNotImportedPending.
  ///
  /// In en, this message translates to:
  /// **'Entry not counted yet (no. {n})'**
  String exchangeNotImportedPending(int n);

  /// No description provided for @exchangeNotImportedHeld.
  ///
  /// In en, this message translates to:
  /// **'Possible duplicate (no. {n})'**
  String exchangeNotImportedHeld(int n);

  /// No description provided for @exchangeNotImportedEntry.
  ///
  /// In en, this message translates to:
  /// **'An entry of the file'**
  String get exchangeNotImportedEntry;

  /// No description provided for @exchangeWhyDate.
  ///
  /// In en, this message translates to:
  /// **'The date cannot be read.'**
  String get exchangeWhyDate;

  /// No description provided for @exchangeWhyAmount.
  ///
  /// In en, this message translates to:
  /// **'The amount cannot be read.'**
  String get exchangeWhyAmount;

  /// No description provided for @exchangeWhyCurrency.
  ///
  /// In en, this message translates to:
  /// **'Its currency is not one this book knows.'**
  String get exchangeWhyCurrency;

  /// No description provided for @exchangeWhyPayment.
  ///
  /// In en, this message translates to:
  /// **'Its payment split cannot be read or does not add up.'**
  String get exchangeWhyPayment;

  /// No description provided for @exchangeWhyDamaged.
  ///
  /// In en, this message translates to:
  /// **'This part of the file is damaged.'**
  String get exchangeWhyDamaged;

  /// No description provided for @exchangeWhyDoesNotFit.
  ///
  /// In en, this message translates to:
  /// **'It does not fit this book (a category, payment method, fixed cost, amount or rate).'**
  String get exchangeWhyDoesNotFit;

  /// No description provided for @exchangeWhyOther.
  ///
  /// In en, this message translates to:
  /// **'It could not be read.'**
  String get exchangeWhyOther;

  /// No description provided for @exchangePreviewNotImported.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{1 entry will not be imported.} other{{n} entries will not be imported.}}'**
  String exchangePreviewNotImported(int n);

  /// No description provided for @exchangeNotImportedDetails.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{1 purchase came in without its receipt details.} other{{n} purchases came in without their receipt details.}}'**
  String exchangeNotImportedDetails(int n);

  /// No description provided for @exchangeNotImportedListHintPreview.
  ///
  /// In en, this message translates to:
  /// **'These entries of the file will be left out. Everything else will be imported. You can add one by hand later if you need it.'**
  String get exchangeNotImportedListHintPreview;

  /// No description provided for @exchangeNotImportedLines.
  ///
  /// In en, this message translates to:
  /// **'Line details in the file (no. {n})'**
  String exchangeNotImportedLines(int n);

  /// No description provided for @exchangeNotImportedArtifact.
  ///
  /// In en, this message translates to:
  /// **'Receipt details (no. {n})'**
  String exchangeNotImportedArtifact(int n);

  /// No description provided for @exchangeNotImportedSection.
  ///
  /// In en, this message translates to:
  /// **'{section, select, pending{All entries not counted yet} held{All possible duplicates} artifacts{All receipt details} lines{All line details} other{A part of the file}}'**
  String exchangeNotImportedSection(String section);

  /// No description provided for @exchangeWhyClaim.
  ///
  /// In en, this message translates to:
  /// **'The claim mark (請求) cannot be read.'**
  String get exchangeWhyClaim;

  /// No description provided for @exchangeWhyMissingLine.
  ///
  /// In en, this message translates to:
  /// **'Its line is missing from the sheet (the file was cut short or edited).'**
  String get exchangeWhyMissingLine;

  /// No description provided for @exchangeWhyEntryDamaged.
  ///
  /// In en, this message translates to:
  /// **'This entry is damaged or incomplete.'**
  String get exchangeWhyEntryDamaged;

  /// No description provided for @exchangeWhyNotPlaced.
  ///
  /// In en, this message translates to:
  /// **'It could not be saved in this book.'**
  String get exchangeWhyNotPlaced;

  /// No description provided for @exchangeWhyDuplicate.
  ///
  /// In en, this message translates to:
  /// **'It is in the file twice. The first one was used.'**
  String get exchangeWhyDuplicate;

  /// No description provided for @exchangeWhyDetails.
  ///
  /// In en, this message translates to:
  /// **'The purchase was imported, but without its receipt details (they do not add up).'**
  String get exchangeWhyDetails;

  /// No description provided for @exchangePreviewRefusedNotUpdated.
  ///
  /// In en, this message translates to:
  /// **'This file cannot be imported yet: your book has not finished updating. Nothing was saved.'**
  String get exchangePreviewRefusedNotUpdated;

  /// No description provided for @exchangePreviewRefusedLines.
  ///
  /// In en, this message translates to:
  /// **'This file cannot be imported: some of its lines cannot be read. Nothing was saved.'**
  String get exchangePreviewRefusedLines;

  /// No description provided for @exchangePreviewRefusedAgain.
  ///
  /// In en, this message translates to:
  /// **'This file cannot be imported again right now. Nothing was saved.'**
  String get exchangePreviewRefusedAgain;

  /// No description provided for @exchangePreviewRefused.
  ///
  /// In en, this message translates to:
  /// **'This file cannot be imported into this book. Nothing was saved.'**
  String get exchangePreviewRefused;

  /// No description provided for @exchangePreviewClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get exchangePreviewClose;

  /// No description provided for @exchangeSetCategoriesAdded.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{1 category added: {names}} other{{n} categories added: {names}}}'**
  String exchangeSetCategoriesAdded(int n, String names);

  /// No description provided for @exchangeSetCategoryDeleted.
  ///
  /// In en, this message translates to:
  /// **'Category {name} is deleted (the file deletes it and this book does not use it).'**
  String exchangeSetCategoryDeleted(String name);

  /// No description provided for @exchangeSetCategoryDeletedTo.
  ///
  /// In en, this message translates to:
  /// **'Category {name} is deleted (the file deletes it and this book does not use it). The file\'s entries in it go to {target}.'**
  String exchangeSetCategoryDeletedTo(String name, String target);

  /// No description provided for @exchangeSetDeleteKeptInUse.
  ///
  /// In en, this message translates to:
  /// **'Category {name} was deleted in the file but is used in this book: kept.'**
  String exchangeSetDeleteKeptInUse(String name);

  /// No description provided for @exchangeSetDeleteKeptNoTarget.
  ///
  /// In en, this message translates to:
  /// **'Category {name} was deleted in the file, but {target}, where its entries would go, is not here: kept.'**
  String exchangeSetDeleteKeptNoTarget(String name, String target);

  /// No description provided for @exchangeSetDeleteNotInBook.
  ///
  /// In en, this message translates to:
  /// **'Category {name} was deleted in the file; this book does not have it.'**
  String exchangeSetDeleteNotInBook(String name);

  /// No description provided for @exchangeSetDeleteKept.
  ///
  /// In en, this message translates to:
  /// **'Category {name} was deleted in the file but is kept in this book.'**
  String exchangeSetDeleteKept(String name);

  /// No description provided for @exchangeSetRowsRefiled.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{1 entry already in this book moves to another category.} other{{n} entries already in this book move to another category.}}'**
  String exchangeSetRowsRefiled(int n);

  /// No description provided for @exchangeSetBudgetsAdded.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{1 budget added} other{{n} budgets added}}'**
  String exchangeSetBudgetsAdded(int n);

  /// No description provided for @exchangeSetBudgetsReplaced.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{1 budget replaced} other{{n} budgets replaced}}'**
  String exchangeSetBudgetsReplaced(int n);

  /// No description provided for @exchangeSetBudgetsRemoved.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{1 budget removed} other{{n} budgets removed}}'**
  String exchangeSetBudgetsRemoved(int n);

  /// No description provided for @exchangeSetPaymentMethodsAdded.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{1 payment method added} other{{n} payment methods added}}'**
  String exchangeSetPaymentMethodsAdded(int n);

  /// No description provided for @exchangeSetFixedItemsAdded.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{1 fixed cost added} other{{n} fixed costs added}}'**
  String exchangeSetFixedItemsAdded(int n);

  /// No description provided for @exchangeSetRulesAdded.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{1 rule added} other{{n} rules added}}'**
  String exchangeSetRulesAdded(int n);

  /// No description provided for @exchangeRefusedTooLarge.
  ///
  /// In en, this message translates to:
  /// **'“{file}” is too large or too complex to import. Nothing was changed.'**
  String exchangeRefusedTooLarge(String file);

  /// No description provided for @exchangeRefusedDamaged.
  ///
  /// In en, this message translates to:
  /// **'“{file}” is damaged and cannot be imported. Nothing was changed.'**
  String exchangeRefusedDamaged(String file);

  /// No description provided for @exchangeRefusedNewer.
  ///
  /// In en, this message translates to:
  /// **'“{file}” was made by a newer version of this app. Update the app, then import it. Nothing was changed.'**
  String exchangeRefusedNewer(String file);

  /// No description provided for @exchangeRefusedNotABook.
  ///
  /// In en, this message translates to:
  /// **'“{file}” is not a book file from this app. Nothing was changed.'**
  String exchangeRefusedNotABook(String file);

  /// No description provided for @exchangeExportTooLarge.
  ///
  /// In en, this message translates to:
  /// **'This book is too large to save as one file. Nothing was saved.'**
  String get exchangeExportTooLarge;

  /// No description provided for @exchangePreviewRefusedTooLarge.
  ///
  /// In en, this message translates to:
  /// **'This file is too large or too complex to import. Nothing was saved.'**
  String get exchangePreviewRefusedTooLarge;

  /// No description provided for @exchangeBigTitle.
  ///
  /// In en, this message translates to:
  /// **'A large book'**
  String get exchangeBigTitle;

  /// No description provided for @exchangeBigBody.
  ///
  /// In en, this message translates to:
  /// **'This book is larger than this version can read back in one file.'**
  String get exchangeBigBody;

  /// No description provided for @exchangeExportAnyway.
  ///
  /// In en, this message translates to:
  /// **'Export anyway'**
  String get exchangeExportAnyway;

  /// No description provided for @exchangeBigPeriodHint.
  ///
  /// In en, this message translates to:
  /// **'You can save one part of it per file instead: a year, a half-year or a month.'**
  String get exchangeBigPeriodHint;

  /// No description provided for @exchangeBigFileBody.
  ///
  /// In en, this message translates to:
  /// **'This file would be larger than this version can read back in one go.'**
  String get exchangeBigFileBody;

  /// No description provided for @exchangeExportPeriod.
  ///
  /// In en, this message translates to:
  /// **'Export one period…'**
  String get exchangeExportPeriod;

  /// No description provided for @exchangeChoosePeriod.
  ///
  /// In en, this message translates to:
  /// **'Which period?'**
  String get exchangeChoosePeriod;

  /// No description provided for @exchangePeriodYear.
  ///
  /// In en, this message translates to:
  /// **'{year}'**
  String exchangePeriodYear(String year);

  /// No description provided for @exchangePeriodFirstHalf.
  ///
  /// In en, this message translates to:
  /// **'{year}, January–June'**
  String exchangePeriodFirstHalf(String year);

  /// No description provided for @exchangePeriodSecondHalf.
  ///
  /// In en, this message translates to:
  /// **'{year}, July–December'**
  String exchangePeriodSecondHalf(String year);

  /// No description provided for @exchangePeriodItem.
  ///
  /// In en, this message translates to:
  /// **'{period}: {n} entries'**
  String exchangePeriodItem(String period, int n);

  /// No description provided for @exchangeMonthTooLarge.
  ///
  /// In en, this message translates to:
  /// **'This month is too large to export in one file in this version.'**
  String get exchangeMonthTooLarge;

  /// No description provided for @exchangeTooLargeForOneFile.
  ///
  /// In en, this message translates to:
  /// **'This file is too large to import in one go. Export it by year instead.'**
  String get exchangeTooLargeForOneFile;

  /// No description provided for @modelSwitchTitle.
  ///
  /// In en, this message translates to:
  /// **'AI model on this phone'**
  String get modelSwitchTitle;

  /// No description provided for @modelSizeFree.
  ///
  /// In en, this message translates to:
  /// **'Model {size} · {free} free on this phone'**
  String modelSizeFree(String size, String free);

  /// No description provided for @modelSizeFreeUnknown.
  ///
  /// In en, this message translates to:
  /// **'Model {size} · free space unknown'**
  String modelSizeFreeUnknown(String size);

  /// No description provided for @modelStateOn.
  ///
  /// In en, this message translates to:
  /// **'On · loaded'**
  String get modelStateOn;

  /// No description provided for @modelStateLoading.
  ///
  /// In en, this message translates to:
  /// **'On · loading… {secs} s'**
  String modelStateLoading(String secs);

  /// No description provided for @modelStateOnNotLoaded.
  ///
  /// In en, this message translates to:
  /// **'On · not loaded yet'**
  String get modelStateOnNotLoaded;

  /// No description provided for @modelStateOff.
  ///
  /// In en, this message translates to:
  /// **'Off · the file stays on the phone'**
  String get modelStateOff;

  /// No description provided for @modelStateMissing.
  ///
  /// In en, this message translates to:
  /// **'Not on this phone yet'**
  String get modelStateMissing;

  /// No description provided for @modelOffNote.
  ///
  /// In en, this message translates to:
  /// **'AI is off. Scans still read the photo; you type what is missing. Chat needs the model.'**
  String get modelOffNote;

  /// No description provided for @modelMissingNote.
  ///
  /// In en, this message translates to:
  /// **'Without the model, scans still read the photo; you type what is missing. Chat needs the model.'**
  String get modelMissingNote;

  /// No description provided for @modelGet.
  ///
  /// In en, this message translates to:
  /// **'Get the model'**
  String get modelGet;

  /// No description provided for @modelCheckAgain.
  ///
  /// In en, this message translates to:
  /// **'Check again'**
  String get modelCheckAgain;

  /// No description provided for @modelCheckAgainHint.
  ///
  /// In en, this message translates to:
  /// **'“Check again” looks for the model file on this phone again, for example after you copied it.'**
  String get modelCheckAgainHint;

  /// No description provided for @modelDeleteButton.
  ///
  /// In en, this message translates to:
  /// **'Delete model file (frees {size})'**
  String modelDeleteButton(String size);

  /// No description provided for @modelDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete the model file?'**
  String get modelDeleteTitle;

  /// No description provided for @modelDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'This deletes from this phone:\n• the AI model ({model}, {size})\n• its checksum file\n• the student add-on, if it is there\n• the saved prompt states\n\nYour receipts, their photos and the book stay.\n\nTo use AI again, the model must be copied back ({size}): by cable from the Mac, or with “Import model from Files”.'**
  String modelDeleteBody(String model, String size);

  /// No description provided for @modelDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete model file'**
  String get modelDeleteConfirm;

  /// No description provided for @modelDeleted.
  ///
  /// In en, this message translates to:
  /// **'Model file deleted. {size} freed.'**
  String modelDeleted(String size);

  /// No description provided for @modelAdapterButton.
  ///
  /// In en, this message translates to:
  /// **'Remove student add-on ({size})'**
  String modelAdapterButton(String size);

  /// No description provided for @modelAdapterTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove the student add-on?'**
  String get modelAdapterTitle;

  /// No description provided for @modelAdapterBody.
  ///
  /// In en, this message translates to:
  /// **'This deletes adapter.gguf ({size}) from this phone. The base model stays and reads receipts on its own. The next load checks the model file again (this takes a little longer once).\n\nTo get the add-on back, copy it by cable from the Mac.'**
  String modelAdapterBody(String size);

  /// No description provided for @modelAdapterConfirm.
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get modelAdapterConfirm;

  /// No description provided for @modelAdapterRemoved.
  ///
  /// In en, this message translates to:
  /// **'Student add-on removed.'**
  String get modelAdapterRemoved;

  /// No description provided for @modelGetTitle.
  ///
  /// In en, this message translates to:
  /// **'Get the model'**
  String get modelGetTitle;

  /// No description provided for @modelGetIntro.
  ///
  /// In en, this message translates to:
  /// **'The AI model is one file: {file} ({size}). It stays on this phone; nothing is sent anywhere.'**
  String modelGetIntro(String file, String size);

  /// No description provided for @modelCableTitle.
  ///
  /// In en, this message translates to:
  /// **'By cable from the Mac (for now)'**
  String get modelCableTitle;

  /// No description provided for @modelCableBody.
  ///
  /// In en, this message translates to:
  /// **'For now the model is copied by cable from the Mac: connect this iPhone, open the app once, and on the Mac run tools/push-model.sh. Then tap “Check again”.'**
  String get modelCableBody;

  /// No description provided for @modelFilesTitle.
  ///
  /// In en, this message translates to:
  /// **'Import from Files'**
  String get modelFilesTitle;

  /// No description provided for @modelFilesBody.
  ///
  /// In en, this message translates to:
  /// **'If the model file is in the Files app on this iPhone, you can import it. While it is copied it is on the phone twice for a moment.'**
  String get modelFilesBody;

  /// No description provided for @modelImport.
  ///
  /// In en, this message translates to:
  /// **'Import model from Files'**
  String get modelImport;

  /// No description provided for @modelImportProgress.
  ///
  /// In en, this message translates to:
  /// **'Copying… {done} of {total}'**
  String modelImportProgress(String done, String total);

  /// No description provided for @modelImportCancel.
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get modelImportCancel;

  /// No description provided for @modelImportDone.
  ///
  /// In en, this message translates to:
  /// **'Model imported and checked. It is loading now.'**
  String get modelImportDone;

  /// No description provided for @modelImportNotGguf.
  ///
  /// In en, this message translates to:
  /// **'This is not a model file (GGUF). Nothing was copied.'**
  String get modelImportNotGguf;

  /// No description provided for @modelImportWrong.
  ///
  /// In en, this message translates to:
  /// **'This is not the model this app expects (its checksum differs). The copy was removed.'**
  String get modelImportWrong;

  /// No description provided for @modelImportNoSpace.
  ///
  /// In en, this message translates to:
  /// **'The phone ran out of space during the copy. The partial copy was removed; nothing else changed.'**
  String get modelImportNoSpace;

  /// No description provided for @modelImportFailed.
  ///
  /// In en, this message translates to:
  /// **'The import failed: {detail}'**
  String modelImportFailed(String detail);

  /// No description provided for @modelImportCancelled.
  ///
  /// In en, this message translates to:
  /// **'Import stopped. The partial copy was removed.'**
  String get modelImportCancelled;

  /// No description provided for @spaceTightTitle.
  ///
  /// In en, this message translates to:
  /// **'Space is tight'**
  String get spaceTightTitle;

  /// No description provided for @spaceTightBody.
  ///
  /// In en, this message translates to:
  /// **'{free} free. The model needs {need}, so about {left} would be left. The phone may get slow when it is almost full.'**
  String spaceTightBody(String free, String need, String left);

  /// No description provided for @spaceContinue.
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get spaceContinue;

  /// No description provided for @spaceNotNow.
  ///
  /// In en, this message translates to:
  /// **'Not now'**
  String get spaceNotNow;

  /// No description provided for @spaceShortTitle.
  ///
  /// In en, this message translates to:
  /// **'Not enough space'**
  String get spaceShortTitle;

  /// No description provided for @spaceShortBody.
  ///
  /// In en, this message translates to:
  /// **'{free} free, the model needs {need}. Free at least {toFree} (Settings › General › iPhone Storage), then try again.'**
  String spaceShortBody(String free, String need, String toFree);

  /// No description provided for @modelDeviceTooSmall.
  ///
  /// In en, this message translates to:
  /// **'AI reading needs an iPhone with 6 GB of memory or more. You can still make entries by hand.'**
  String get modelDeviceTooSmall;

  /// No description provided for @modelLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'The AI model could not start on this phone. You can still make entries by hand.'**
  String get modelLoadFailed;

  /// No description provided for @modelTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get modelTryAgain;

  /// No description provided for @scanNoAiOff.
  ///
  /// In en, this message translates to:
  /// **'AI is off. Photos are still read; you fill in what is missing.'**
  String get scanNoAiOff;

  /// No description provided for @scanNoAiMissing.
  ///
  /// In en, this message translates to:
  /// **'Model not on this phone yet. Photos are still read; you fill in what is missing.'**
  String get scanNoAiMissing;

  /// No description provided for @scanStageNoAi.
  ///
  /// In en, this message translates to:
  /// **'Fill in'**
  String get scanStageNoAi;

  /// No description provided for @reviewNoAi.
  ///
  /// In en, this message translates to:
  /// **'The date and the registration number are filled in where the app found them. Please type the rest.'**
  String get reviewNoAi;

  /// No description provided for @chatNeedsModel.
  ///
  /// In en, this message translates to:
  /// **'Chat needs the AI model. It is off or not on this phone yet.'**
  String get chatNeedsModel;

  /// No description provided for @chatOpenModelSettings.
  ///
  /// In en, this message translates to:
  /// **'AI model settings'**
  String get chatOpenModelSettings;

  /// No description provided for @scanDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get scanDelete;

  /// No description provided for @scanDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete this scan?'**
  String get scanDeleteTitle;

  /// No description provided for @scanDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'The photo, the text read from it and the result are deleted from this phone. Deleting the photo cannot be undone.'**
  String get scanDeleteBody;

  /// No description provided for @scanDeleteLinked.
  ///
  /// In en, this message translates to:
  /// **'It was saved to the book: {store} {amount} ({date}).'**
  String scanDeleteLinked(String store, String amount, String date);

  /// No description provided for @scanDeleteAlsoRow.
  ///
  /// In en, this message translates to:
  /// **'Also remove it from the book'**
  String get scanDeleteAlsoRow;

  /// No description provided for @scanDeleteAlsoRowNote.
  ///
  /// In en, this message translates to:
  /// **'The book entry can be undone right after.'**
  String get scanDeleteAlsoRowNote;

  /// No description provided for @scanDeleted.
  ///
  /// In en, this message translates to:
  /// **'Scan deleted.'**
  String get scanDeleted;

  /// No description provided for @scanDeletedWithRow.
  ///
  /// In en, this message translates to:
  /// **'Scan deleted and removed from the book.'**
  String get scanDeletedWithRow;

  /// No description provided for @scanDeleteBusy.
  ///
  /// In en, this message translates to:
  /// **'This receipt is still being processed.'**
  String get scanDeleteBusy;

  /// No description provided for @scanUndoneRow.
  ///
  /// In en, this message translates to:
  /// **'The book entry is back. The photo stays deleted.'**
  String get scanUndoneRow;

  /// No description provided for @bookEditDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete this entry?'**
  String get bookEditDeleteTitle;

  /// No description provided for @bookEditDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'It is removed from the book. You can undo it right after.'**
  String get bookEditDeleteBody;

  /// No description provided for @scanStageTooLong.
  ///
  /// In en, this message translates to:
  /// **'Too long: please check'**
  String get scanStageTooLong;

  /// No description provided for @reviewTooLong.
  ///
  /// In en, this message translates to:
  /// **'This receipt is too long to read fully. Please check and complete it.'**
  String get reviewTooLong;

  /// Display name of a DEFAULT category id (shown only while the book still has the default Japanese name). The id 'other' (the default Other category) uses the select's other branch.
  ///
  /// In en, this message translates to:
  /// **'{id, select, food{Groceries} treats{Treats & snacks} dining_out{Dining out} daily_goods{Household goods} hobbies{Hobbies & fun} beauty{Beauty & haircuts} clothing{Clothing} leisure{Leisure & outings} medical{Medical} social{Social & gifts} transport{Transport} children{Children} fixed_costs{Fixed costs} housing{Housing} utilities{Utilities} communication{Phone & internet} insurance{Insurance} taxes_pension{Taxes & pension} other{Other}}'**
  String nameCategory(String id);

  /// Display name of a DEFAULT payment method id.
  ///
  /// In en, this message translates to:
  /// **'{id, select, cash{Cash} card{Credit card} qr{QR payment} emoney{E-money} other{Other}}'**
  String namePayment(String id);

  /// No description provided for @nameItemType.
  ///
  /// In en, this message translates to:
  /// **'{type, select, non_alcoholic{non-alcoholic drinks} cooking_alcohol{cooking alcohol} alcohol{alcohol} tobacco{tobacco} medicine{medicine} baby{baby goods} coffee{coffee} sweets_snacks{sweets & snacks} other{{type}}}'**
  String nameItemType(String type);

  /// No description provided for @nameShopType.
  ///
  /// In en, this message translates to:
  /// **'{type, select, children_shop{children\'s shop} convenience{convenience store} restaurant_cafe{restaurant or café} bakery{bakery} fuel_station{fuel station} parking{parking} taxi{taxi} rail_bus_air{train or bus} toll_road{toll road} post_office{post office} bookshop{bookshop} hundred_yen{100-yen shop} home_center{home centre} electronics{electronics store} stationery{stationery shop} clothing{clothing store} leisure{leisure facility} hobby_venue{entertainment venue} hotel{hotel} personal_care{clinic or pharmacy} beauty_salon{hair salon} government_fee{public office fee} drugstore{drugstore} supermarket{supermarket} department_store{department store} car_bicycle_shop{car or bicycle shop} liquor_shop{liquor shop} food_shop{food shop} sweets_gift{sweets & gift shop} other{{type}}}'**
  String nameShopType(String type);

  /// No description provided for @ruleCondItemWord.
  ///
  /// In en, this message translates to:
  /// **'item name contains “{word}”'**
  String ruleCondItemWord(String word);

  /// No description provided for @ruleCondItemType.
  ///
  /// In en, this message translates to:
  /// **'item type: {type}'**
  String ruleCondItemType(String type);

  /// No description provided for @ruleCondShop.
  ///
  /// In en, this message translates to:
  /// **'shop “{shop}”'**
  String ruleCondShop(String shop);

  /// No description provided for @ruleCondShopType.
  ///
  /// In en, this message translates to:
  /// **'shop type: {type}'**
  String ruleCondShopType(String type);

  /// No description provided for @ruleCondTaxRate.
  ///
  /// In en, this message translates to:
  /// **'{rate}% tax'**
  String ruleCondTaxRate(String rate);

  /// No description provided for @ruleCondAmountRange.
  ///
  /// In en, this message translates to:
  /// **'total {min}–{max}'**
  String ruleCondAmountRange(String min, String max);

  /// No description provided for @ruleCondAmountMin.
  ///
  /// In en, this message translates to:
  /// **'total {min} or more'**
  String ruleCondAmountMin(String min);

  /// No description provided for @ruleCondAmountMax.
  ///
  /// In en, this message translates to:
  /// **'total up to {max}'**
  String ruleCondAmountMax(String max);

  /// No description provided for @ruleCondJoin.
  ///
  /// In en, this message translates to:
  /// **', '**
  String get ruleCondJoin;

  /// No description provided for @ruleScopeFromNow.
  ///
  /// In en, this message translates to:
  /// **'from now on'**
  String get ruleScopeFromNow;

  /// No description provided for @ruleScopeFrom.
  ///
  /// In en, this message translates to:
  /// **'from {date}'**
  String ruleScopeFrom(String date);

  /// No description provided for @ruleScopeWithPast.
  ///
  /// In en, this message translates to:
  /// **'{scope}, and past purchases'**
  String ruleScopeWithPast(String scope);

  /// No description provided for @ruleSentence.
  ///
  /// In en, this message translates to:
  /// **'{conditions} → {category} ({scope})'**
  String ruleSentence(String conditions, String category, String scope);

  /// No description provided for @onboardingSkip.
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get onboardingSkip;

  /// No description provided for @onboardingNext.
  ///
  /// In en, this message translates to:
  /// **'Next'**
  String get onboardingNext;

  /// No description provided for @onboardingStart.
  ///
  /// In en, this message translates to:
  /// **'Start'**
  String get onboardingStart;

  /// No description provided for @onboardingStep.
  ///
  /// In en, this message translates to:
  /// **'{n} of {total}'**
  String onboardingStep(int n, int total);

  /// No description provided for @onboardingWelcomeLine.
  ///
  /// In en, this message translates to:
  /// **'A household book from your receipts'**
  String get onboardingWelcomeLine;

  /// No description provided for @onboardingStaysTitle.
  ///
  /// In en, this message translates to:
  /// **'Everything stays on this iPhone'**
  String get onboardingStaysTitle;

  /// No description provided for @onboardingStaysBody.
  ///
  /// In en, this message translates to:
  /// **'Your receipts, photos and book are kept on this iPhone only. {app} does not send them anywhere and has no account.'**
  String onboardingStaysBody(String app);

  /// No description provided for @onboardingModelTitle.
  ///
  /// In en, this message translates to:
  /// **'Your receipts, filled in for you'**
  String get onboardingModelTitle;

  /// No description provided for @onboardingModelBody.
  ///
  /// In en, this message translates to:
  /// **'It reads the shop, the items and the total from the photo and fills them in for you, right here on this iPhone.'**
  String get onboardingModelBody;

  /// No description provided for @onboardingModelOptional.
  ///
  /// In en, this message translates to:
  /// **'This is optional. Without it, the app still reads the photo and you type what is missing.'**
  String get onboardingModelOptional;

  /// No description provided for @onboardingModelSize.
  ///
  /// In en, this message translates to:
  /// **'Size: {size}'**
  String onboardingModelSize(String size);

  /// No description provided for @onboardingModelReady.
  ///
  /// In en, this message translates to:
  /// **'It is ready on this iPhone.'**
  String get onboardingModelReady;

  /// No description provided for @onboardingModelLater.
  ///
  /// In en, this message translates to:
  /// **'You can add it later in Settings.'**
  String get onboardingModelLater;

  /// No description provided for @onboardingModelSettings.
  ///
  /// In en, this message translates to:
  /// **'Open model settings'**
  String get onboardingModelSettings;

  /// No description provided for @onboardingModelImport.
  ///
  /// In en, this message translates to:
  /// **'Load from file'**
  String get onboardingModelImport;

  /// No description provided for @onboardingDownload.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get onboardingDownload;

  /// No description provided for @onboardingDownloadWifi.
  ///
  /// In en, this message translates to:
  /// **'Use Wi-Fi: the download is {size}.'**
  String onboardingDownloadWifi(String size);

  /// No description provided for @onboardingDownloadNotAvailable.
  ///
  /// In en, this message translates to:
  /// **'Downloading is not available in this build. You can import the model from Files instead.'**
  String get onboardingDownloadNotAvailable;

  /// No description provided for @onboardingDownloadNoSpace.
  ///
  /// In en, this message translates to:
  /// **'Not enough free space on this iPhone for the model.'**
  String get onboardingDownloadNoSpace;

  /// No description provided for @onboardingDownloadFailed.
  ///
  /// In en, this message translates to:
  /// **'The download stopped: {detail}'**
  String onboardingDownloadFailed(String detail);

  /// No description provided for @onboardingDownloadProgress.
  ///
  /// In en, this message translates to:
  /// **'{done} of {total}'**
  String onboardingDownloadProgress(String done, String total);

  /// No description provided for @onboardingPause.
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get onboardingPause;

  /// No description provided for @onboardingResume.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get onboardingResume;

  /// No description provided for @onboardingCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get onboardingCancel;

  /// No description provided for @aboutTitle.
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get aboutTitle;

  /// No description provided for @aboutIntro.
  ///
  /// In en, this message translates to:
  /// **'Introduction'**
  String get aboutIntro;

  /// No description provided for @aboutIntroSubtitle.
  ///
  /// In en, this message translates to:
  /// **'The first-launch screens again'**
  String get aboutIntroSubtitle;

  /// No description provided for @aboutLicenses.
  ///
  /// In en, this message translates to:
  /// **'Licences'**
  String get aboutLicenses;

  /// No description provided for @aboutLicensesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Open-source software and the AI model'**
  String get aboutLicensesSubtitle;

  /// No description provided for @modelBundledTitle.
  ///
  /// In en, this message translates to:
  /// **'AI model (included in the app)'**
  String get modelBundledTitle;

  /// No description provided for @modelBundledIncluded.
  ///
  /// In en, this message translates to:
  /// **'Included in the app · {size}'**
  String modelBundledIncluded(String size);

  /// No description provided for @modelBundledMissing.
  ///
  /// In en, this message translates to:
  /// **'The AI model that comes with the app was not found. Reinstall the app to restore it.'**
  String get modelBundledMissing;

  /// No description provided for @modelDeleteBodyStore.
  ///
  /// In en, this message translates to:
  /// **'This deletes from this phone:\n• the AI model ({model}, {size})\n• its checksum file\n• the saved prompt states\n\nYour receipts, their photos and the book stay.\n\nTo use AI again, import the model again ({size}) with “Import model from Files”.'**
  String modelDeleteBodyStore(String model, String size);

  /// No description provided for @packsTitle.
  ///
  /// In en, this message translates to:
  /// **'AI model'**
  String get packsTitle;

  /// No description provided for @packsNotDownloaded.
  ///
  /// In en, this message translates to:
  /// **'To read receipts with AI, download the AI model ({size}). Wi-Fi is recommended. Meanwhile you can still add entries by hand and use the Book, Summary and Export.'**
  String packsNotDownloaded(String size);

  /// No description provided for @packsDownload.
  ///
  /// In en, this message translates to:
  /// **'Download'**
  String get packsDownload;

  /// No description provided for @packsDownloadingStarting.
  ///
  /// In en, this message translates to:
  /// **'Downloading the AI model…'**
  String get packsDownloadingStarting;

  /// No description provided for @packsPaused.
  ///
  /// In en, this message translates to:
  /// **'The download is paused. iOS continues it when a connection is available.'**
  String get packsPaused;

  /// No description provided for @packsVerifying.
  ///
  /// In en, this message translates to:
  /// **'Checking the AI model…'**
  String get packsVerifying;

  /// No description provided for @packsFailed.
  ///
  /// In en, this message translates to:
  /// **'The AI model could not be downloaded.'**
  String get packsFailed;

  /// No description provided for @packsVerifyFailed.
  ///
  /// In en, this message translates to:
  /// **'The downloaded AI model is not correct. Delete it and download it again.'**
  String get packsVerifyFailed;

  /// No description provided for @packsTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get packsTryAgain;

  /// No description provided for @packsDeleteAndRetry.
  ///
  /// In en, this message translates to:
  /// **'Delete and download again'**
  String get packsDeleteAndRetry;

  /// No description provided for @packsErrorDetail.
  ///
  /// In en, this message translates to:
  /// **'Details: {error}'**
  String packsErrorDetail(String error);

  /// No description provided for @packsReady.
  ///
  /// In en, this message translates to:
  /// **'AI reading is ready.'**
  String get packsReady;

  /// No description provided for @packsReadyOk.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get packsReadyOk;

  /// No description provided for @packsSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved on this iPhone · {size}'**
  String packsSaved(String size);

  /// No description provided for @packsDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete AI model'**
  String get packsDelete;

  /// No description provided for @packsDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'Frees {size}. Using AI again needs the {size} download.'**
  String packsDeleteBody(String size);

  /// No description provided for @packsDeleted.
  ///
  /// In en, this message translates to:
  /// **'The AI model has been deleted.'**
  String get packsDeleted;

  /// No description provided for @packsAfterSubscribe.
  ///
  /// In en, this message translates to:
  /// **'You can download the AI model after subscribing.'**
  String get packsAfterSubscribe;

  /// No description provided for @packsNotify.
  ///
  /// In en, this message translates to:
  /// **'Notify me when the download finishes'**
  String get packsNotify;

  /// No description provided for @packsNotifySubtitle.
  ///
  /// In en, this message translates to:
  /// **'Off unless you turn it on. iOS asks for permission when you do.'**
  String get packsNotifySubtitle;

  /// No description provided for @packsNotifyDenied.
  ///
  /// In en, this message translates to:
  /// **'Notifications for this app are off in the iOS Settings app.'**
  String get packsNotifyDenied;

  /// No description provided for @packsDiagTitle.
  ///
  /// In en, this message translates to:
  /// **'Pack diagnostics'**
  String get packsDiagTitle;

  /// No description provided for @packsDiagCopy.
  ///
  /// In en, this message translates to:
  /// **'Copy diagnostics'**
  String get packsDiagCopy;

  /// No description provided for @packsDiagCopied.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics copied.'**
  String get packsDiagCopied;

  /// No description provided for @packsBeforeSubscribe.
  ///
  /// In en, this message translates to:
  /// **'Reading receipts with AI needs the AI model, which you download after subscribing (about {size}, Wi-Fi recommended). Adding entries by hand works without it.'**
  String packsBeforeSubscribe(String size);

  /// No description provided for @packsNoNetwork.
  ///
  /// In en, this message translates to:
  /// **'Cannot connect to the internet. Connect to Wi-Fi or another network, then try again.'**
  String get packsNoNetwork;

  /// No description provided for @packsInterrupted.
  ///
  /// In en, this message translates to:
  /// **'The download stopped before it finished. Try again.'**
  String get packsInterrupted;

  /// No description provided for @packsNoSpace.
  ///
  /// In en, this message translates to:
  /// **'Not enough free space. The AI model needs about {need} free, and {free} is free now. Free about {more}, then try again.'**
  String packsNoSpace(String need, String free, String more);

  /// No description provided for @packsNoSpaceSystem.
  ///
  /// In en, this message translates to:
  /// **'Not enough free space for the AI model. Free some space on this iPhone, then try again.'**
  String get packsNoSpaceSystem;

  /// No description provided for @packsUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The AI model is not available for this version of the app. Please update the app.'**
  String get packsUnavailable;

  /// No description provided for @packsCancelled.
  ///
  /// In en, this message translates to:
  /// **'The download was cancelled.'**
  String get packsCancelled;

  /// No description provided for @packsUsage.
  ///
  /// In en, this message translates to:
  /// **'AI model files on this iPhone: {size}'**
  String packsUsage(String size);

  /// No description provided for @packsProgressSize.
  ///
  /// In en, this message translates to:
  /// **'{done} downloaded'**
  String packsProgressSize(String done);

  /// No description provided for @packsKeepOpen.
  ///
  /// In en, this message translates to:
  /// **'Keep the app open until the download finishes. If you leave the app, the download may start again from the beginning.'**
  String get packsKeepOpen;

  /// No description provided for @packsRestarting.
  ///
  /// In en, this message translates to:
  /// **'Downloading again from the start…'**
  String get packsRestarting;

  /// No description provided for @packsUnfinished.
  ///
  /// In en, this message translates to:
  /// **'The download did not finish.'**
  String get packsUnfinished;

  /// No description provided for @receiptDrawnLabel.
  ///
  /// In en, this message translates to:
  /// **'Drawn from the read text, not the photo'**
  String get receiptDrawnLabel;

  /// No description provided for @receiptViewText.
  ///
  /// In en, this message translates to:
  /// **'Read text'**
  String get receiptViewText;

  /// No description provided for @receiptViewPhoto.
  ///
  /// In en, this message translates to:
  /// **'Photo'**
  String get receiptViewPhoto;

  /// No description provided for @receiptLegendPrice.
  ///
  /// In en, this message translates to:
  /// **'Price'**
  String get receiptLegendPrice;

  /// No description provided for @receiptLegendName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get receiptLegendName;

  /// No description provided for @receiptLegendMarked.
  ///
  /// In en, this message translates to:
  /// **'Questionable'**
  String get receiptLegendMarked;

  /// No description provided for @receiptLegendRemoved.
  ///
  /// In en, this message translates to:
  /// **'Removed'**
  String get receiptLegendRemoved;

  /// No description provided for @receiptLabelTotal.
  ///
  /// In en, this message translates to:
  /// **'Total'**
  String get receiptLabelTotal;

  /// No description provided for @receiptLabelDate.
  ///
  /// In en, this message translates to:
  /// **'Date'**
  String get receiptLabelDate;

  /// No description provided for @receiptLabelShop.
  ///
  /// In en, this message translates to:
  /// **'Shop'**
  String get receiptLabelShop;

  /// No description provided for @receiptTappedLine.
  ///
  /// In en, this message translates to:
  /// **'Line {n}: {text}'**
  String receiptTappedLine(int n, String text);

  /// No description provided for @receiptTapHint.
  ///
  /// In en, this message translates to:
  /// **'Tap a line to see its full text and go to its item.'**
  String get receiptTapHint;

  /// No description provided for @receiptNoLines.
  ///
  /// In en, this message translates to:
  /// **'No text was read on this receipt.'**
  String get receiptNoLines;

  /// No description provided for @receiptDeletePhoto.
  ///
  /// In en, this message translates to:
  /// **'Delete photo'**
  String get receiptDeletePhoto;

  /// No description provided for @receiptDeletePhotoTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete this photo?'**
  String get receiptDeletePhotoTitle;

  /// No description provided for @receiptDeletePhotoBody.
  ///
  /// In en, this message translates to:
  /// **'The photo is removed from this phone. The read text, the answer and the book entry stay; the receipt is then shown as a drawing of the read text. This cannot be undone.'**
  String get receiptDeletePhotoBody;

  /// No description provided for @receiptPhotoDeleted.
  ///
  /// In en, this message translates to:
  /// **'Photo deleted. The receipt is shown from the read text.'**
  String get receiptPhotoDeleted;

  /// No description provided for @receiptTitle.
  ///
  /// In en, this message translates to:
  /// **'Receipt'**
  String get receiptTitle;

  /// No description provided for @receiptPanelShow.
  ///
  /// In en, this message translates to:
  /// **'Show the receipt'**
  String get receiptPanelShow;

  /// No description provided for @receiptPanelHide.
  ///
  /// In en, this message translates to:
  /// **'Hide the receipt'**
  String get receiptPanelHide;

  /// No description provided for @errReasonPhotoGone.
  ///
  /// In en, this message translates to:
  /// **'the photo is no longer on this phone, so it cannot be read again. Take or choose it again.'**
  String get errReasonPhotoGone;

  /// No description provided for @recordTapToChange.
  ///
  /// In en, this message translates to:
  /// **'Tap a line to change it'**
  String get recordTapToChange;

  /// No description provided for @recordNothingToCheck.
  ///
  /// In en, this message translates to:
  /// **'nothing to check'**
  String get recordNothingToCheck;

  /// No description provided for @recordBannerDate.
  ///
  /// In en, this message translates to:
  /// **'Please check the date'**
  String get recordBannerDate;

  /// No description provided for @recordBannerTotal.
  ///
  /// In en, this message translates to:
  /// **'Please check the total'**
  String get recordBannerTotal;

  /// No description provided for @recordBannerShop.
  ///
  /// In en, this message translates to:
  /// **'Please check the shop'**
  String get recordBannerShop;

  /// No description provided for @recordBannerItems.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Please check 1 item} other{Please check {count} items}}'**
  String recordBannerItems(int count);

  /// No description provided for @recordBannerItemsAll.
  ///
  /// In en, this message translates to:
  /// **'Please check the items'**
  String get recordBannerItemsAll;

  /// No description provided for @recordBannerRegistration.
  ///
  /// In en, this message translates to:
  /// **'Please check the registration no.'**
  String get recordBannerRegistration;

  /// No description provided for @recordCheckDate.
  ///
  /// In en, this message translates to:
  /// **'Check the date'**
  String get recordCheckDate;

  /// No description provided for @recordCheckTotal.
  ///
  /// In en, this message translates to:
  /// **'Check the total'**
  String get recordCheckTotal;

  /// No description provided for @recordCheckShop.
  ///
  /// In en, this message translates to:
  /// **'Check the shop'**
  String get recordCheckShop;

  /// No description provided for @recordCheckItem.
  ///
  /// In en, this message translates to:
  /// **'Check {name}'**
  String recordCheckItem(String name);

  /// No description provided for @recordCheckItems.
  ///
  /// In en, this message translates to:
  /// **'Check the items'**
  String get recordCheckItems;

  /// No description provided for @recordCheckRegistration.
  ///
  /// In en, this message translates to:
  /// **'Check the registration no.'**
  String get recordCheckRegistration;

  /// No description provided for @recordFillIn.
  ///
  /// In en, this message translates to:
  /// **'The date and registration number are filled in where they were found. Please fill in the shop and the total.'**
  String get recordFillIn;

  /// No description provided for @recordFillShop.
  ///
  /// In en, this message translates to:
  /// **'Fill in the shop'**
  String get recordFillShop;

  /// No description provided for @recordChecked.
  ///
  /// In en, this message translates to:
  /// **'Checked'**
  String get recordChecked;

  /// No description provided for @checkOkSchemaValid.
  ///
  /// In en, this message translates to:
  /// **'The receipt was read in the expected form.'**
  String get checkOkSchemaValid;

  /// No description provided for @checkOkItemsSumToSubtotals.
  ///
  /// In en, this message translates to:
  /// **'The items add up to the subtotal or total.'**
  String get checkOkItemsSumToSubtotals;

  /// No description provided for @checkOkTaxConsistent.
  ///
  /// In en, this message translates to:
  /// **'The tax amounts match the 8% / 10% rates.'**
  String get checkOkTaxConsistent;

  /// No description provided for @checkOkPartsSumToTotal.
  ///
  /// In en, this message translates to:
  /// **'The subtotals, tax and discounts add up to the total.'**
  String get checkOkPartsSumToTotal;

  /// No description provided for @checkOkDatePlausible.
  ///
  /// In en, this message translates to:
  /// **'The date is not in the future and not too old.'**
  String get checkOkDatePlausible;

  /// No description provided for @checkOkRegistrationFormat.
  ///
  /// In en, this message translates to:
  /// **'The registration number is T + 13 digits, or not printed.'**
  String get checkOkRegistrationFormat;

  /// No description provided for @checkOkItemsPlausible.
  ///
  /// In en, this message translates to:
  /// **'The items look like items.'**
  String get checkOkItemsPlausible;

  /// No description provided for @checkOkValuesPrinted.
  ///
  /// In en, this message translates to:
  /// **'The total, subtotals, tax and discounts are printed on the receipt.'**
  String get checkOkValuesPrinted;

  /// No description provided for @checkOkAdjustmentsValid.
  ///
  /// In en, this message translates to:
  /// **'The discounts and adjustments look right.'**
  String get checkOkAdjustmentsValid;

  /// No description provided for @checkOkTaxNullAllowed.
  ///
  /// In en, this message translates to:
  /// **'Every tax amount printed on the receipt was read.'**
  String get checkOkTaxNullAllowed;

  /// No description provided for @checkOkNoReviewReason.
  ///
  /// In en, this message translates to:
  /// **'The tax layout is a usual one.'**
  String get checkOkNoReviewReason;

  /// No description provided for @checkOkValuesOnLines.
  ///
  /// In en, this message translates to:
  /// **'The total and tax amounts were found on their lines.'**
  String get checkOkValuesOnLines;

  /// No description provided for @checkOkOther.
  ///
  /// In en, this message translates to:
  /// **'A check passed ({name}).'**
  String checkOkOther(String name);

  /// No description provided for @recordSumHolds.
  ///
  /// In en, this message translates to:
  /// **'The items add up to {sum}, as printed.'**
  String recordSumHolds(String sum);

  /// No description provided for @recordSumOff.
  ///
  /// In en, this message translates to:
  /// **'The items add up to {sum}; the receipt says {target}.'**
  String recordSumOff(String sum, String target);

  /// No description provided for @recordNotFoundMark.
  ///
  /// In en, this message translates to:
  /// **'Not found on the receipt'**
  String get recordNotFoundMark;

  /// No description provided for @recordTotal.
  ///
  /// In en, this message translates to:
  /// **'Total'**
  String get recordTotal;

  /// No description provided for @recordShopEnter.
  ///
  /// In en, this message translates to:
  /// **'Shop: tap to enter'**
  String get recordShopEnter;

  /// No description provided for @recordTotalEnter.
  ///
  /// In en, this message translates to:
  /// **'Total: tap to enter'**
  String get recordTotalEnter;

  /// No description provided for @recordDateEnter.
  ///
  /// In en, this message translates to:
  /// **'Date: tap to enter'**
  String get recordDateEnter;

  /// No description provided for @recordSplitChip.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, other{Split: {count} categories}}'**
  String recordSplitChip(int count);

  /// No description provided for @recordSplitSaved.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, other{Saved as {count} entries, one per category}}'**
  String recordSplitSaved(int count);

  /// No description provided for @recordUnmatched.
  ///
  /// In en, this message translates to:
  /// **'Not matched to an item'**
  String get recordUnmatched;

  /// No description provided for @recordUnmatchedNote.
  ///
  /// In en, this message translates to:
  /// **'Counted under {category}'**
  String recordUnmatchedNote(String category);

  /// No description provided for @recordMore.
  ///
  /// In en, this message translates to:
  /// **'More'**
  String get recordMore;

  /// No description provided for @recordClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get recordClose;

  /// No description provided for @recordDiscardScan.
  ///
  /// In en, this message translates to:
  /// **'Discard this scan'**
  String get recordDiscardScan;

  /// No description provided for @recordRetakePhoto.
  ///
  /// In en, this message translates to:
  /// **'Retake photo'**
  String get recordRetakePhoto;

  /// No description provided for @recordRegistration.
  ///
  /// In en, this message translates to:
  /// **'Registration no.'**
  String get recordRegistration;

  /// No description provided for @recordTaxNone.
  ///
  /// In en, this message translates to:
  /// **'No tax lines were read.'**
  String get recordTaxNone;

  /// No description provided for @recordWholeReceipt.
  ///
  /// In en, this message translates to:
  /// **'Whole receipt'**
  String get recordWholeReceipt;

  /// No description provided for @recordDate.
  ///
  /// In en, this message translates to:
  /// **'Date'**
  String get recordDate;

  /// No description provided for @recordItemOf.
  ///
  /// In en, this message translates to:
  /// **'Item {n} of {count}'**
  String recordItemOf(int count, int n);

  /// No description provided for @recordPrevious.
  ///
  /// In en, this message translates to:
  /// **'Previous check'**
  String get recordPrevious;

  /// No description provided for @recordNext.
  ///
  /// In en, this message translates to:
  /// **'Next check'**
  String get recordNext;

  /// No description provided for @recordPrice.
  ///
  /// In en, this message translates to:
  /// **'Price (¥)'**
  String get recordPrice;

  /// No description provided for @recordCalendar.
  ///
  /// In en, this message translates to:
  /// **'Calendar'**
  String get recordCalendar;

  /// No description provided for @recordOtherDate.
  ///
  /// In en, this message translates to:
  /// **'Another date'**
  String get recordOtherDate;

  /// No description provided for @recordDateQuestion.
  ///
  /// In en, this message translates to:
  /// **'Which is the purchase date?'**
  String get recordDateQuestion;

  /// No description provided for @recordDatePrinted.
  ///
  /// In en, this message translates to:
  /// **'printed as “{text}”'**
  String recordDatePrinted(String text);

  /// No description provided for @recordDateOtherReading.
  ///
  /// In en, this message translates to:
  /// **'as the other reading sees it'**
  String get recordDateOtherReading;

  /// No description provided for @recordDateNow.
  ///
  /// In en, this message translates to:
  /// **'as filled in now'**
  String get recordDateNow;

  /// No description provided for @recordChoiceFixes.
  ///
  /// In en, this message translates to:
  /// **'{amount}: then the {count} items add up to {target}'**
  String recordChoiceFixes(String amount, int count, String target);

  /// No description provided for @recordChoiceOver.
  ///
  /// In en, this message translates to:
  /// **'{amount}: as read; the items would be {diff} over'**
  String recordChoiceOver(String amount, String diff);

  /// No description provided for @recordChoiceUnder.
  ///
  /// In en, this message translates to:
  /// **'{amount}: as read; the items would be {diff} under'**
  String recordChoiceUnder(String amount, String diff);

  /// No description provided for @recordChoiceRemove.
  ///
  /// In en, this message translates to:
  /// **'Remove this item: then the items add up to {target}'**
  String recordChoiceRemove(String target);

  /// No description provided for @recordOrTypeIt.
  ///
  /// In en, this message translates to:
  /// **'Or type it:'**
  String get recordOrTypeIt;

  /// No description provided for @recordEntryActions.
  ///
  /// In en, this message translates to:
  /// **'Entry'**
  String get recordEntryActions;

  /// An item's tax rate choice: no consumption tax.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get recordRateNone;

  /// No description provided for @recordCheckedOthers.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 other check passed ✓} other{{count} other checks passed ✓}}'**
  String recordCheckedOthers(int count);

  /// No description provided for @checkLineItems.
  ///
  /// In en, this message translates to:
  /// **'Items add up'**
  String get checkLineItems;

  /// No description provided for @checkLineItemsNo.
  ///
  /// In en, this message translates to:
  /// **'Items do not add up'**
  String get checkLineItemsNo;

  /// No description provided for @checkLineTax.
  ///
  /// In en, this message translates to:
  /// **'Tax is right'**
  String get checkLineTax;

  /// No description provided for @checkLineTaxNo.
  ///
  /// In en, this message translates to:
  /// **'Tax does not fit the rates'**
  String get checkLineTaxNo;

  /// No description provided for @checkLineTotal.
  ///
  /// In en, this message translates to:
  /// **'Total is right'**
  String get checkLineTotal;

  /// No description provided for @checkLineTotalNo.
  ///
  /// In en, this message translates to:
  /// **'Total does not add up'**
  String get checkLineTotalNo;

  /// No description provided for @checkLineDate.
  ///
  /// In en, this message translates to:
  /// **'Date was read'**
  String get checkLineDate;

  /// No description provided for @checkLineDateNo.
  ///
  /// In en, this message translates to:
  /// **'Date needs a look'**
  String get checkLineDateNo;

  /// No description provided for @checkLineRegistration.
  ///
  /// In en, this message translates to:
  /// **'Registration number was read'**
  String get checkLineRegistration;

  /// No description provided for @checkLineRegistrationNo.
  ///
  /// In en, this message translates to:
  /// **'Registration number looks wrong'**
  String get checkLineRegistrationNo;

  /// No description provided for @checkLinePricesOnLines.
  ///
  /// In en, this message translates to:
  /// **'Every price is on its item\'s line'**
  String get checkLinePricesOnLines;

  /// No description provided for @checkLinePricesSome.
  ///
  /// In en, this message translates to:
  /// **'{n} of {total} prices are on their item\'s line'**
  String checkLinePricesSome(int n, int total);

  /// No description provided for @checkLineReaderAgrees.
  ///
  /// In en, this message translates to:
  /// **'A second reading agrees'**
  String get checkLineReaderAgrees;

  /// No description provided for @checkLineReaderDiffers.
  ///
  /// In en, this message translates to:
  /// **'{n, plural, =1{A second reading differs on 1 value} other{A second reading differs on {n} values}}'**
  String checkLineReaderDiffers(int n);

  /// No description provided for @checkLineDates.
  ///
  /// In en, this message translates to:
  /// **'{n} dates are printed; the purchase date was taken'**
  String checkLineDates(int n);

  /// No description provided for @resultTitle.
  ///
  /// In en, this message translates to:
  /// **'Receipt'**
  String get resultTitle;

  /// No description provided for @resultShop.
  ///
  /// In en, this message translates to:
  /// **'Shop'**
  String get resultShop;

  /// No description provided for @resultDate.
  ///
  /// In en, this message translates to:
  /// **'Date'**
  String get resultDate;

  /// No description provided for @resultTotal.
  ///
  /// In en, this message translates to:
  /// **'Total'**
  String get resultTotal;

  /// No description provided for @resultItems.
  ///
  /// In en, this message translates to:
  /// **'Items'**
  String get resultItems;

  /// No description provided for @resultNoItems.
  ///
  /// In en, this message translates to:
  /// **'No items were read.'**
  String get resultNoItems;

  /// No description provided for @resultAdjustments.
  ///
  /// In en, this message translates to:
  /// **'Discounts and adjustments'**
  String get resultAdjustments;

  /// No description provided for @resultNotRead.
  ///
  /// In en, this message translates to:
  /// **'Not read'**
  String get resultNotRead;

  /// No description provided for @resultLooksGood.
  ///
  /// In en, this message translates to:
  /// **'Looks good'**
  String get resultLooksGood;

  /// No description provided for @resultLooksGoodBody.
  ///
  /// In en, this message translates to:
  /// **'The amounts on this receipt add up.'**
  String get resultLooksGoodBody;

  /// No description provided for @resultPleaseCheck.
  ///
  /// In en, this message translates to:
  /// **'Please check'**
  String get resultPleaseCheck;

  /// No description provided for @resultPleaseCheckBody.
  ///
  /// In en, this message translates to:
  /// **'A few points on this receipt need a check:'**
  String get resultPleaseCheckBody;

  /// No description provided for @resultCouldNotRead.
  ///
  /// In en, this message translates to:
  /// **'This receipt could not be read.'**
  String get resultCouldNotRead;

  /// No description provided for @resultCorrect.
  ///
  /// In en, this message translates to:
  /// **'Correct / save'**
  String get resultCorrect;

  /// No description provided for @resultSaveAsIs.
  ///
  /// In en, this message translates to:
  /// **'Save as is'**
  String get resultSaveAsIs;

  /// No description provided for @resultDeveloper.
  ///
  /// In en, this message translates to:
  /// **'Developer details'**
  String get resultDeveloper;

  /// No description provided for @resultRawJson.
  ///
  /// In en, this message translates to:
  /// **'Raw result JSON'**
  String get resultRawJson;

  /// No description provided for @resultBeforeBookStart.
  ///
  /// In en, this message translates to:
  /// **'This date is before the book\'s start ({date}): it will not appear in the summaries.'**
  String resultBeforeBookStart(String date);

  /// No description provided for @resultCheckSchemaValid.
  ///
  /// In en, this message translates to:
  /// **'The receipt could not be read in the expected form.'**
  String get resultCheckSchemaValid;

  /// No description provided for @resultCheckItemsSumToSubtotals.
  ///
  /// In en, this message translates to:
  /// **'The items do not add up to the subtotal/total.'**
  String get resultCheckItemsSumToSubtotals;

  /// No description provided for @resultCheckTaxConsistent.
  ///
  /// In en, this message translates to:
  /// **'The tax amounts do not match the 8% / 10% rates.'**
  String get resultCheckTaxConsistent;

  /// No description provided for @resultCheckPartsSumToTotal.
  ///
  /// In en, this message translates to:
  /// **'The subtotals, tax and discounts do not add up to the total.'**
  String get resultCheckPartsSumToTotal;

  /// No description provided for @resultCheckDatePlausible.
  ///
  /// In en, this message translates to:
  /// **'The date looks wrong (in the future, or too old).'**
  String get resultCheckDatePlausible;

  /// No description provided for @resultCheckRegistrationFormat.
  ///
  /// In en, this message translates to:
  /// **'The invoice registration number is not T + 13 digits.'**
  String get resultCheckRegistrationFormat;

  /// No description provided for @resultCheckItemsPlausible.
  ///
  /// In en, this message translates to:
  /// **'The items look wrong (none found, or a quantity line was read as an item).'**
  String get resultCheckItemsPlausible;

  /// No description provided for @resultCheckValuesPrinted.
  ///
  /// In en, this message translates to:
  /// **'Some amounts (total, subtotals, tax or discounts) are not printed on the receipt.'**
  String get resultCheckValuesPrinted;

  /// No description provided for @resultCheckAdjustmentsValid.
  ///
  /// In en, this message translates to:
  /// **'A discount or adjustment looks wrong.'**
  String get resultCheckAdjustmentsValid;

  /// No description provided for @resultCheckTaxNullAllowed.
  ///
  /// In en, this message translates to:
  /// **'A tax amount printed on the receipt was not read.'**
  String get resultCheckTaxNullAllowed;

  /// No description provided for @resultCheckNoReviewReason.
  ///
  /// In en, this message translates to:
  /// **'The receipt has a tax layout that a person should look at.'**
  String get resultCheckNoReviewReason;

  /// No description provided for @resultCheckValuesOnLines.
  ///
  /// In en, this message translates to:
  /// **'The total or tax amounts were not found on their lines of the receipt.'**
  String get resultCheckValuesOnLines;

  /// No description provided for @resultCheckOther.
  ///
  /// In en, this message translates to:
  /// **'A check did not pass ({name}).'**
  String resultCheckOther(String name);

  /// No description provided for @resultReviewNonTaxable.
  ///
  /// In en, this message translates to:
  /// **'It contains non-taxable items.'**
  String get resultReviewNonTaxable;

  /// No description provided for @resultReviewMixed.
  ///
  /// In en, this message translates to:
  /// **'It mixes tax-included and tax-excluded prices.'**
  String get resultReviewMixed;

  /// No description provided for @resultReasonInvalidJson.
  ///
  /// In en, this message translates to:
  /// **'The answer of the reader could not be understood.'**
  String get resultReasonInvalidJson;

  /// No description provided for @resultReasonNotAnObject.
  ///
  /// In en, this message translates to:
  /// **'The answer of the reader was not a receipt.'**
  String get resultReasonNotAnObject;

  /// No description provided for @resultReasonDateFlagged.
  ///
  /// In en, this message translates to:
  /// **'The date could not be read with certainty.'**
  String get resultReasonDateFlagged;

  /// No description provided for @resultHistoryNote.
  ///
  /// In en, this message translates to:
  /// **'Read in an earlier session. Shown as it was read; it is not read or saved again here.'**
  String get resultHistoryNote;

  /// No description provided for @resultSaved.
  ///
  /// In en, this message translates to:
  /// **'Saved in the book'**
  String get resultSaved;

  /// No description provided for @resultSavedBody.
  ///
  /// In en, this message translates to:
  /// **'You saved this receipt. To change it, open it in the Book.'**
  String get resultSavedBody;

  /// No description provided for @reviewTitle.
  ///
  /// In en, this message translates to:
  /// **'Review'**
  String get reviewTitle;

  /// No description provided for @reviewLooksRight.
  ///
  /// In en, this message translates to:
  /// **'Looks right'**
  String get reviewLooksRight;

  /// No description provided for @reviewPleaseCheck.
  ///
  /// In en, this message translates to:
  /// **'Please check: {what}'**
  String reviewPleaseCheck(String what);

  /// No description provided for @reviewTotalMissing.
  ///
  /// In en, this message translates to:
  /// **'The total could not be read.'**
  String get reviewTotalMissing;

  /// No description provided for @reviewDateMissing.
  ///
  /// In en, this message translates to:
  /// **'The date could not be read.'**
  String get reviewDateMissing;

  /// No description provided for @reviewShopMissing.
  ///
  /// In en, this message translates to:
  /// **'The shop name could not be read.'**
  String get reviewShopMissing;

  /// No description provided for @reviewDetails.
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get reviewDetails;

  /// No description provided for @reviewTax.
  ///
  /// In en, this message translates to:
  /// **'Tax'**
  String get reviewTax;

  /// No description provided for @reviewTaxOnly.
  ///
  /// In en, this message translates to:
  /// **'{rate}% tax {tax}'**
  String reviewTaxOnly(String rate, String tax);

  /// No description provided for @reviewTaxLine.
  ///
  /// In en, this message translates to:
  /// **'{rate}%: {subtotal} (tax {tax})'**
  String reviewTaxLine(String rate, String subtotal, String tax);

  /// No description provided for @reviewRetake.
  ///
  /// In en, this message translates to:
  /// **'Retake'**
  String get reviewRetake;

  /// No description provided for @reviewNotSavedTitle.
  ///
  /// In en, this message translates to:
  /// **'Not saved'**
  String get reviewNotSavedTitle;

  /// No description provided for @reviewNotSavedBody.
  ///
  /// In en, this message translates to:
  /// **'Nothing was added to the book.'**
  String get reviewNotSavedBody;

  /// No description provided for @notReceiptTitle.
  ///
  /// In en, this message translates to:
  /// **'This does not look like a receipt'**
  String get notReceiptTitle;

  /// No description provided for @notReceiptBody.
  ///
  /// In en, this message translates to:
  /// **'It was not read: {why}. Take the photo again, or enter the purchase by hand.'**
  String notReceiptBody(String why);

  /// No description provided for @notReceiptTooFewLines.
  ///
  /// In en, this message translates to:
  /// **'almost no text was found'**
  String get notReceiptTooFewLines;

  /// No description provided for @notReceiptNoAmount.
  ///
  /// In en, this message translates to:
  /// **'no amounts were found'**
  String get notReceiptNoAmount;

  /// No description provided for @notReceiptNoTotal.
  ///
  /// In en, this message translates to:
  /// **'no total was found'**
  String get notReceiptNoTotal;

  /// No description provided for @notReceiptManual.
  ///
  /// In en, this message translates to:
  /// **'Enter manually'**
  String get notReceiptManual;

  /// No description provided for @notReceiptNoBook.
  ///
  /// In en, this message translates to:
  /// **'The household book is not open.'**
  String get notReceiptNoBook;

  /// No description provided for @reviewSplitTitle.
  ///
  /// In en, this message translates to:
  /// **'Split by category'**
  String get reviewSplitTitle;

  /// No description provided for @reviewSplitNote.
  ///
  /// In en, this message translates to:
  /// **'Saved as one row per category. The largest part is the main category.'**
  String get reviewSplitNote;

  /// No description provided for @reviewItemCategory.
  ///
  /// In en, this message translates to:
  /// **'Category of this item'**
  String get reviewItemCategory;

  /// No description provided for @reviewSuggested.
  ///
  /// In en, this message translates to:
  /// **'Suggested'**
  String get reviewSuggested;

  /// No description provided for @reviewSplitUnallocated.
  ///
  /// In en, this message translates to:
  /// **'{amount} not matched to items, counted under {category}'**
  String reviewSplitUnallocated(String amount, String category);

  /// No description provided for @reviewSplitRefused.
  ///
  /// In en, this message translates to:
  /// **'This receipt cannot be split by category, so it is saved as one row in the main category.'**
  String get reviewSplitRefused;

  /// No description provided for @reviewRuleOffer.
  ///
  /// In en, this message translates to:
  /// **'Always file \'{item}\' as {category}?'**
  String reviewRuleOffer(String item, String category);

  /// No description provided for @reviewRuleTitle.
  ///
  /// In en, this message translates to:
  /// **'Next time'**
  String get reviewRuleTitle;

  /// No description provided for @reviewRuleOnlyAt.
  ///
  /// In en, this message translates to:
  /// **'Only at {shop}'**
  String reviewRuleOnlyAt(String shop);

  /// No description provided for @reviewRulePast.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Also change 1 past purchase} other{Also change {count} past purchases}}'**
  String reviewRulePast(int count);

  /// No description provided for @reviewRulePastHint.
  ///
  /// In en, this message translates to:
  /// **'Off: only new receipts follow the rule.'**
  String get reviewRulePastHint;

  /// No description provided for @reviewRulePastNone.
  ///
  /// In en, this message translates to:
  /// **'No past purchases would change.'**
  String get reviewRulePastNone;

  /// No description provided for @reviewRuleProblem.
  ///
  /// In en, this message translates to:
  /// **'This rule cannot be added: {problem}'**
  String reviewRuleProblem(String problem);

  /// No description provided for @reviewRuleNeedsCategory.
  ///
  /// In en, this message translates to:
  /// **'this category is not in the book'**
  String get reviewRuleNeedsCategory;

  /// No description provided for @reviewRuleConfirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get reviewRuleConfirm;

  /// No description provided for @reviewRuleSaved.
  ///
  /// In en, this message translates to:
  /// **'From now on \'{item}\' is filed as {category}.'**
  String reviewRuleSaved(String item, String category);

  /// No description provided for @reviewRuleSavedPast.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Rule added; 1 past purchase changed.} other{Rule added; {count} past purchases changed.}}'**
  String reviewRuleSavedPast(int count);

  /// No description provided for @reviewRuleFailed.
  ///
  /// In en, this message translates to:
  /// **'The rule was not added: {error}'**
  String reviewRuleFailed(String error);

  /// No description provided for @reviewSplitRateAssumed.
  ///
  /// In en, this message translates to:
  /// **'{item}: tax rate not printed, {rate}% assumed (the receipt\'s only rate)'**
  String reviewSplitRateAssumed(String item, int rate);

  /// No description provided for @reviewSplitRateUnknown.
  ///
  /// In en, this message translates to:
  /// **'Tax rate not read for {items}: split by amount'**
  String reviewSplitRateUnknown(String items);

  /// No description provided for @reviewDateWeekday.
  ///
  /// In en, this message translates to:
  /// **'The printed weekday does not match this date.'**
  String get reviewDateWeekday;

  /// No description provided for @reviewDateAfterScan.
  ///
  /// In en, this message translates to:
  /// **'This date is after the day the photo was taken.'**
  String get reviewDateAfterScan;

  /// No description provided for @reviewDateTooOld.
  ///
  /// In en, this message translates to:
  /// **'This date is more than {days} days before the photo.'**
  String reviewDateTooOld(int days);

  /// No description provided for @reviewDateEngines.
  ///
  /// In en, this message translates to:
  /// **'Read two ways: the dates differ.'**
  String get reviewDateEngines;

  /// No description provided for @reviewDateAmbiguous.
  ///
  /// In en, this message translates to:
  /// **'The date can be read in more than one way.'**
  String get reviewDateAmbiguous;

  /// No description provided for @reviewDateConflict.
  ///
  /// In en, this message translates to:
  /// **'The receipt shows different dates.'**
  String get reviewDateConflict;

  /// No description provided for @reviewDateNone.
  ///
  /// In en, this message translates to:
  /// **'No date was found on the receipt.'**
  String get reviewDateNone;

  /// No description provided for @reviewDateNoYear.
  ///
  /// In en, this message translates to:
  /// **'The year is not printed on the receipt.'**
  String get reviewDateNoYear;

  /// No description provided for @reviewUseDate.
  ///
  /// In en, this message translates to:
  /// **'Use {date}'**
  String reviewUseDate(String date);

  /// No description provided for @reviewSuspectQtyToken.
  ///
  /// In en, this message translates to:
  /// **'Looks like a quantity mark, not a price.'**
  String get reviewSuspectQtyToken;

  /// No description provided for @reviewSuspectAltQuantity.
  ///
  /// In en, this message translates to:
  /// **'Read two ways: here it may be a quantity mark, not a price.'**
  String get reviewSuspectAltQuantity;

  /// No description provided for @reviewSuspectAltDifferent.
  ///
  /// In en, this message translates to:
  /// **'Read two ways: the digits here differ.'**
  String get reviewSuspectAltDifferent;

  /// No description provided for @reviewSuspectNoPriceFormat.
  ///
  /// In en, this message translates to:
  /// **'Printed without ¥ or a comma, unlike the other prices.'**
  String get reviewSuspectNoPriceFormat;

  /// No description provided for @reviewSuspectReused.
  ///
  /// In en, this message translates to:
  /// **'This price is printed {printed, plural, =1{once} other{{printed} times}} but used {used} times.'**
  String reviewSuspectReused(int printed, int used);

  /// No description provided for @reviewSuspectNotPrinted.
  ///
  /// In en, this message translates to:
  /// **'Not found on the receipt.'**
  String get reviewSuspectNotPrinted;

  /// No description provided for @reviewSuspectSummaryLine.
  ///
  /// In en, this message translates to:
  /// **'Looks like a subtotal, total, tax, discount or payment line, not an item.'**
  String get reviewSuspectSummaryLine;

  /// No description provided for @reviewSuspectFixesSum.
  ///
  /// In en, this message translates to:
  /// **'Without it, the items add up to the printed figure.'**
  String get reviewSuspectFixesSum;

  /// No description provided for @reviewSuspectOther.
  ///
  /// In en, this message translates to:
  /// **'Marked by the check ({code}).'**
  String reviewSuspectOther(String code);

  /// No description provided for @reviewRemoveMarked.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Remove 1 marked item…} other{Remove {count} marked items…}}'**
  String reviewRemoveMarked(int count);

  /// No description provided for @reviewRemoveMarkedTitle.
  ///
  /// In en, this message translates to:
  /// **'Remove these items?'**
  String get reviewRemoveMarkedTitle;

  /// No description provided for @reviewRemoveMarkedBody.
  ///
  /// In en, this message translates to:
  /// **'The total stays as printed. You can undo this.'**
  String get reviewRemoveMarkedBody;

  /// No description provided for @reviewRemoveMarkedSum.
  ///
  /// In en, this message translates to:
  /// **'Items add up to {before} → {after}'**
  String reviewRemoveMarkedSum(String before, String after);

  /// No description provided for @reviewRemoveMarkedTotal.
  ///
  /// In en, this message translates to:
  /// **'Printed total: {amount}'**
  String reviewRemoveMarkedTotal(String amount);

  /// No description provided for @reviewRemoveMarkedSubtotal.
  ///
  /// In en, this message translates to:
  /// **'Printed subtotal: {amount}'**
  String reviewRemoveMarkedSubtotal(String amount);

  /// No description provided for @reviewRemoveMarkedConfirm.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{Remove 1 item} other{Remove {count} items}}'**
  String reviewRemoveMarkedConfirm(int count);

  /// No description provided for @reviewItemsRemoved.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 item removed.} other{{count} items removed.}}'**
  String reviewItemsRemoved(int count);

  /// No description provided for @reviewItemsUndo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get reviewItemsUndo;

  /// No description provided for @reviewShowOnReceipt.
  ///
  /// In en, this message translates to:
  /// **'Show on receipt'**
  String get reviewShowOnReceipt;

  /// No description provided for @reviewSourceTitle.
  ///
  /// In en, this message translates to:
  /// **'Where this item was read'**
  String get reviewSourceTitle;

  /// No description provided for @reviewSourcePrice.
  ///
  /// In en, this message translates to:
  /// **'Price'**
  String get reviewSourcePrice;

  /// No description provided for @reviewSourceName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get reviewSourceName;

  /// No description provided for @reviewSourceNoPhoto.
  ///
  /// In en, this message translates to:
  /// **'The photo is not kept on this phone. The lines read:'**
  String get reviewSourceNoPhoto;

  /// No description provided for @reviewSourceLine.
  ///
  /// In en, this message translates to:
  /// **'{label}: {text}'**
  String reviewSourceLine(String label, String text);

  /// No description provided for @reviewSourceClose.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get reviewSourceClose;

  /// No description provided for @reviewItemDelete.
  ///
  /// In en, this message translates to:
  /// **'Remove this item'**
  String get reviewItemDelete;

  /// No description provided for @ruleLeftAsFiled.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 purchase you filed yourself was left as it is.} other{{count} purchases you filed yourself were left as they are.}}'**
  String ruleLeftAsFiled(int count);

  /// No description provided for @ruleLeftImported.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 imported purchase was left as it is.} other{{count} imported purchases were left as they are.}}'**
  String ruleLeftImported(int count);

  /// No description provided for @ruleLeftMigrated.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 purchase from before the book update was left as it is.} other{{count} purchases from before the book update were left as they are.}}'**
  String ruleLeftMigrated(int count);

  /// No description provided for @ruleLeftOther.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 other purchase was left as it is.} other{{count} other purchases were left as they are.}}'**
  String ruleLeftOther(int count);

  /// No description provided for @ruleStaysUser.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 purchase you filed yourself stays as it is.} other{{count} purchases you filed yourself stay as they are.}}'**
  String ruleStaysUser(int count);

  /// No description provided for @ruleStaysImported.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 imported purchase stays as it is.} other{{count} imported purchases stay as they are.}}'**
  String ruleStaysImported(int count);

  /// No description provided for @ruleStaysMigrated.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 purchase from before the book update stays as it is.} other{{count} purchases from before the book update stay as they are.}}'**
  String ruleStaysMigrated(int count);

  /// No description provided for @ruleStaysSplit.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 receipt split across categories stays as it is.} other{{count} receipts split across categories stay as they are.}}'**
  String ruleStaysSplit(int count);

  /// No description provided for @ruleLeftSplit.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 receipt split across categories was left as it is.} other{{count} receipts split across categories were left as they are.}}'**
  String ruleLeftSplit(int count);

  /// No description provided for @scanTitle.
  ///
  /// In en, this message translates to:
  /// **'Scan receipts'**
  String get scanTitle;

  /// No description provided for @scanChoosePhotos.
  ///
  /// In en, this message translates to:
  /// **'Choose photos'**
  String get scanChoosePhotos;

  /// No description provided for @scanTakePhoto.
  ///
  /// In en, this message translates to:
  /// **'Take photo'**
  String get scanTakePhoto;

  /// No description provided for @scanTakeAnotherTitle.
  ///
  /// In en, this message translates to:
  /// **'Take another?'**
  String get scanTakeAnotherTitle;

  /// No description provided for @scanTakeAnotherBody.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 photo taken.} other{{count} photos taken.}} Take another photo, or read the receipts now.'**
  String scanTakeAnotherBody(int count);

  /// No description provided for @scanTakeAnotherYes.
  ///
  /// In en, this message translates to:
  /// **'Take another'**
  String get scanTakeAnotherYes;

  /// No description provided for @scanTakeAnotherNo.
  ///
  /// In en, this message translates to:
  /// **'Read them now'**
  String get scanTakeAnotherNo;

  /// No description provided for @scanStageQueued.
  ///
  /// In en, this message translates to:
  /// **'Waiting'**
  String get scanStageQueued;

  /// No description provided for @scanStagePreparing.
  ///
  /// In en, this message translates to:
  /// **'Getting ready'**
  String get scanStagePreparing;

  /// No description provided for @scanStageReading.
  ///
  /// In en, this message translates to:
  /// **'OCR (1/3)'**
  String get scanStageReading;

  /// No description provided for @scanStageUnderstanding.
  ///
  /// In en, this message translates to:
  /// **'Reading (2/3)'**
  String get scanStageUnderstanding;

  /// No description provided for @scanStageChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking (3/3)'**
  String get scanStageChecking;

  /// No description provided for @scanStageAccept.
  ///
  /// In en, this message translates to:
  /// **'Looks right'**
  String get scanStageAccept;

  /// No description provided for @scanStageAsk.
  ///
  /// In en, this message translates to:
  /// **'Please check'**
  String get scanStageAsk;

  /// No description provided for @scanStageError.
  ///
  /// In en, this message translates to:
  /// **'Could not read'**
  String get scanStageError;

  /// No description provided for @scanStageCancelled.
  ///
  /// In en, this message translates to:
  /// **'Cancelled'**
  String get scanStageCancelled;

  /// No description provided for @scanElapsed.
  ///
  /// In en, this message translates to:
  /// **'{seconds} s'**
  String scanElapsed(String seconds);

  /// No description provided for @scanCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get scanCancel;

  /// No description provided for @scanProgress.
  ///
  /// In en, this message translates to:
  /// **'{done} of {total}'**
  String scanProgress(int done, int total);

  /// No description provided for @scanNotReadyOcr.
  ///
  /// In en, this message translates to:
  /// **'Text reading is not available.'**
  String get scanNotReadyOcr;

  /// No description provided for @scanNotReadyCore.
  ///
  /// In en, this message translates to:
  /// **'The receipt reader is not available.'**
  String get scanNotReadyCore;

  /// No description provided for @scanModelMissing.
  ///
  /// In en, this message translates to:
  /// **'The model file is missing. See Settings.'**
  String get scanModelMissing;

  /// No description provided for @scanModelFailed.
  ///
  /// In en, this message translates to:
  /// **'The model could not be loaded: {detail}'**
  String scanModelFailed(String detail);

  /// No description provided for @scanPickFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not open the photos: {detail}'**
  String scanPickFailed(String detail);

  /// No description provided for @scanEmpty.
  ///
  /// In en, this message translates to:
  /// **'No receipts yet. Take a photo of a receipt, or choose photos you already have.'**
  String get scanEmpty;

  /// No description provided for @scanResults.
  ///
  /// In en, this message translates to:
  /// **'Receipts'**
  String get scanResults;

  /// No description provided for @scanUnknownShop.
  ///
  /// In en, this message translates to:
  /// **'Unknown shop'**
  String get scanUnknownShop;

  /// No description provided for @scanOpen.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get scanOpen;

  /// No description provided for @scanModelLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading model…'**
  String get scanModelLoading;

  /// No description provided for @scanOpenSettings.
  ///
  /// In en, this message translates to:
  /// **'Open Settings'**
  String get scanOpenSettings;

  /// No description provided for @scanInterruptedTitle.
  ///
  /// In en, this message translates to:
  /// **'Not finished — process again?'**
  String get scanInterruptedTitle;

  /// No description provided for @scanInterruptedBody.
  ///
  /// In en, this message translates to:
  /// **'{app} was closed while reading this receipt ({name}).'**
  String scanInterruptedBody(String app, String name);

  /// No description provided for @scanProcessAgain.
  ///
  /// In en, this message translates to:
  /// **'Process'**
  String get scanProcessAgain;

  /// No description provided for @scanDismiss.
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get scanDismiss;

  /// No description provided for @scanPausedNote.
  ///
  /// In en, this message translates to:
  /// **'Paused while the screen was off: slower'**
  String get scanPausedNote;

  /// No description provided for @scanHistory.
  ///
  /// In en, this message translates to:
  /// **'Earlier receipts'**
  String get scanHistory;

  /// No description provided for @scanHistoryProcessed.
  ///
  /// In en, this message translates to:
  /// **'Processed {date}'**
  String scanHistoryProcessed(String date);

  /// No description provided for @scanStageNotReceipt.
  ///
  /// In en, this message translates to:
  /// **'Not a receipt'**
  String get scanStageNotReceipt;

  /// No description provided for @scanRetry.
  ///
  /// In en, this message translates to:
  /// **'Process again'**
  String get scanRetry;

  /// No description provided for @scanDiscardItem.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get scanDiscardItem;

  /// No description provided for @scanProcessing.
  ///
  /// In en, this message translates to:
  /// **'Processing ({count})'**
  String scanProcessing(int count);

  /// No description provided for @scanToReview.
  ///
  /// In en, this message translates to:
  /// **'To review ({count})'**
  String scanToReview(int count);

  /// No description provided for @scanQueuedNote.
  ///
  /// In en, this message translates to:
  /// **'You can keep taking photos; they are read one after another.'**
  String get scanQueuedNote;

  /// No description provided for @scanWaitingForChat.
  ///
  /// In en, this message translates to:
  /// **'Waiting for chat to finish…'**
  String get scanWaitingForChat;

  /// No description provided for @scanApproveGreen.
  ///
  /// In en, this message translates to:
  /// **'Approve green ({count})'**
  String scanApproveGreen(int count);

  /// No description provided for @scanApproveAll.
  ///
  /// In en, this message translates to:
  /// **'Approve all ({count})'**
  String scanApproveAll(int count);

  /// No description provided for @scanApproveAllTitle.
  ///
  /// In en, this message translates to:
  /// **'Approve all?'**
  String get scanApproveAllTitle;

  /// No description provided for @scanApproveAllBody.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 of these has unchecked amounts.} other{{count} of these have unchecked amounts.}} They are saved as read.'**
  String scanApproveAllBody(int count);

  /// No description provided for @scanApproveConfirm.
  ///
  /// In en, this message translates to:
  /// **'Approve'**
  String get scanApproveConfirm;

  /// No description provided for @scanApproveCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get scanApproveCancel;

  /// No description provided for @scanApprovedSaved.
  ///
  /// In en, this message translates to:
  /// **'{count} saved'**
  String scanApprovedSaved(int count);

  /// No description provided for @scanApproveUndo.
  ///
  /// In en, this message translates to:
  /// **'Undo'**
  String get scanApproveUndo;

  /// No description provided for @scanApproveUndone.
  ///
  /// In en, this message translates to:
  /// **'Not saved any more'**
  String get scanApproveUndone;

  /// No description provided for @scanCategory.
  ///
  /// In en, this message translates to:
  /// **'Category'**
  String get scanCategory;

  /// No description provided for @scanApproveNoBook.
  ///
  /// In en, this message translates to:
  /// **'The household book is not open.'**
  String get scanApproveNoBook;

  /// No description provided for @settingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settingsTitle;

  /// No description provided for @settingsModel.
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get settingsModel;

  /// No description provided for @settingsModelPresent.
  ///
  /// In en, this message translates to:
  /// **'Model file found ({size})'**
  String settingsModelPresent(String size);

  /// No description provided for @settingsModelMissing.
  ///
  /// In en, this message translates to:
  /// **'Model file missing'**
  String get settingsModelMissing;

  /// No description provided for @settingsModelWhere.
  ///
  /// In en, this message translates to:
  /// **'Copy {file} to:\n{path}'**
  String settingsModelWhere(String file, String path);

  /// No description provided for @settingsModelLoaded.
  ///
  /// In en, this message translates to:
  /// **'Loaded'**
  String get settingsModelLoaded;

  /// No description provided for @settingsModelNotLoaded.
  ///
  /// In en, this message translates to:
  /// **'Not loaded'**
  String get settingsModelNotLoaded;

  /// No description provided for @settingsModelLoading.
  ///
  /// In en, this message translates to:
  /// **'Loading…'**
  String get settingsModelLoading;

  /// No description provided for @settingsLoad.
  ///
  /// In en, this message translates to:
  /// **'Load model'**
  String get settingsLoad;

  /// No description provided for @settingsRecheck.
  ///
  /// In en, this message translates to:
  /// **'Check again'**
  String get settingsRecheck;

  /// No description provided for @settingsLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not load the model: {detail}'**
  String settingsLoadFailed(String detail);

  /// No description provided for @settingsData.
  ///
  /// In en, this message translates to:
  /// **'Data'**
  String get settingsData;

  /// No description provided for @settingsExport.
  ///
  /// In en, this message translates to:
  /// **'Save the data set as a file on this phone'**
  String get settingsExport;

  /// No description provided for @settingsExported.
  ///
  /// In en, this message translates to:
  /// **'Saved on this phone: {path} ({size})'**
  String settingsExported(String path, String size);

  /// No description provided for @settingsFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed: {detail}'**
  String settingsFailed(String detail);

  /// No description provided for @settingsBookUnavailable.
  ///
  /// In en, this message translates to:
  /// **'The book is not open.'**
  String get settingsBookUnavailable;

  /// No description provided for @settingsResetBook.
  ///
  /// In en, this message translates to:
  /// **'Reset book'**
  String get settingsResetBook;

  /// No description provided for @settingsResetBookTitle.
  ///
  /// In en, this message translates to:
  /// **'Reset book?'**
  String get settingsResetBookTitle;

  /// No description provided for @settingsResetBookBody.
  ///
  /// In en, this message translates to:
  /// **'The book could not be opened. Reset deletes book.sqlite (test data). Backups in book/ are kept.'**
  String get settingsResetBookBody;

  /// No description provided for @settingsDeveloper.
  ///
  /// In en, this message translates to:
  /// **'Developer'**
  String get settingsDeveloper;

  /// No description provided for @settingsDeveloperSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Show timings, memory and raw data'**
  String get settingsDeveloperSubtitle;

  /// No description provided for @settingsDevSection.
  ///
  /// In en, this message translates to:
  /// **'Developer settings'**
  String get settingsDevSection;

  /// No description provided for @settingsGpuMetal.
  ///
  /// In en, this message translates to:
  /// **'Use graphics chip (Metal)'**
  String get settingsGpuMetal;

  /// No description provided for @settingsGpuGeneric.
  ///
  /// In en, this message translates to:
  /// **'GPU offload (ignored on this device)'**
  String get settingsGpuGeneric;

  /// No description provided for @settingsAppliesNextLoad.
  ///
  /// In en, this message translates to:
  /// **'Applies the next time the model is loaded.'**
  String get settingsAppliesNextLoad;

  /// No description provided for @settingsGpuLayers.
  ///
  /// In en, this message translates to:
  /// **'n_gpu_layers (advanced)'**
  String get settingsGpuLayers;

  /// No description provided for @settingsThreads.
  ///
  /// In en, this message translates to:
  /// **'n_threads'**
  String get settingsThreads;

  /// No description provided for @settingsCtx.
  ///
  /// In en, this message translates to:
  /// **'n_ctx'**
  String get settingsCtx;

  /// No description provided for @settingsSave.
  ///
  /// In en, this message translates to:
  /// **'Save settings'**
  String get settingsSave;

  /// No description provided for @settingsSaved.
  ///
  /// In en, this message translates to:
  /// **'Settings saved'**
  String get settingsSaved;

  /// No description provided for @settingsErrInteger.
  ///
  /// In en, this message translates to:
  /// **'Enter a whole number'**
  String get settingsErrInteger;

  /// No description provided for @settingsErrPositive.
  ///
  /// In en, this message translates to:
  /// **'Enter a positive whole number'**
  String get settingsErrPositive;

  /// No description provided for @settingsErrComposing.
  ///
  /// In en, this message translates to:
  /// **'Finish typing first'**
  String get settingsErrComposing;

  /// No description provided for @settingsFixFields.
  ///
  /// In en, this message translates to:
  /// **'Fix the marked fields'**
  String get settingsFixFields;

  /// No description provided for @settingsMemory.
  ///
  /// In en, this message translates to:
  /// **'Memory'**
  String get settingsMemory;

  /// No description provided for @settingsLoadInfo.
  ///
  /// In en, this message translates to:
  /// **'Model load'**
  String get settingsLoadInfo;

  /// No description provided for @settingsSha.
  ///
  /// In en, this message translates to:
  /// **'Model sha256'**
  String get settingsSha;

  /// No description provided for @settingsCore.
  ///
  /// In en, this message translates to:
  /// **'Core'**
  String get settingsCore;

  /// No description provided for @settingsOcr.
  ///
  /// In en, this message translates to:
  /// **'Text reading (OCR)'**
  String get settingsOcr;

  /// No description provided for @settingsBook.
  ///
  /// In en, this message translates to:
  /// **'Book'**
  String get settingsBook;

  /// No description provided for @settingsMemoryWarnings.
  ///
  /// In en, this message translates to:
  /// **'Memory warnings'**
  String get settingsMemoryWarnings;

  /// No description provided for @settingsAppearance.
  ///
  /// In en, this message translates to:
  /// **'Language and appearance'**
  String get settingsAppearance;

  /// No description provided for @settingsLanguage.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get settingsLanguage;

  /// No description provided for @settingsSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get settingsSystem;

  /// No description provided for @settingsLangJa.
  ///
  /// In en, this message translates to:
  /// **'日本語'**
  String get settingsLangJa;

  /// No description provided for @settingsLangEn.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get settingsLangEn;

  /// No description provided for @settingsTheme.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get settingsTheme;

  /// No description provided for @settingsThemeLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get settingsThemeLight;

  /// No description provided for @settingsThemeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get settingsThemeDark;

  /// No description provided for @settingsWorking.
  ///
  /// In en, this message translates to:
  /// **'Working…'**
  String get settingsWorking;

  /// No description provided for @settingsWipe.
  ///
  /// In en, this message translates to:
  /// **'Delete all receipts and data'**
  String get settingsWipe;

  /// No description provided for @settingsWipeBlocked.
  ///
  /// In en, this message translates to:
  /// **'Not available while a receipt is being read.'**
  String get settingsWipeBlocked;

  /// No description provided for @settingsWipeTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete receipts and data?'**
  String get settingsWipeTitle;

  /// No description provided for @settingsWipeWill.
  ///
  /// In en, this message translates to:
  /// **'This deletes:'**
  String get settingsWipeWill;

  /// No description provided for @settingsWipeFolders.
  ///
  /// In en, this message translates to:
  /// **'{count} receipt folders, including their images'**
  String settingsWipeFolders(int count);

  /// No description provided for @settingsWipeStats.
  ///
  /// In en, this message translates to:
  /// **'stats.json (rebuilt empty)'**
  String get settingsWipeStats;

  /// No description provided for @settingsWipeBookRows.
  ///
  /// In en, this message translates to:
  /// **'The household book with {count} rows'**
  String settingsWipeBookRows(int count);

  /// No description provided for @settingsWipeBookClosed.
  ///
  /// In en, this message translates to:
  /// **'The household book (not open)'**
  String get settingsWipeBookClosed;

  /// No description provided for @settingsWipeBackups.
  ///
  /// In en, this message translates to:
  /// **'{count} book backups in book/'**
  String settingsWipeBackups(int count);

  /// No description provided for @settingsWipeBookPhotos.
  ///
  /// In en, this message translates to:
  /// **'{count} receipt photos of the book'**
  String settingsWipeBookPhotos(int count);

  /// No description provided for @settingsWipeQueue.
  ///
  /// In en, this message translates to:
  /// **'{count} unfinished receipts'**
  String settingsWipeQueue(int count);

  /// No description provided for @settingsWipeKeeps.
  ///
  /// In en, this message translates to:
  /// **'This stays: the model file, the saved prompt states (models/states) and settings.json.'**
  String get settingsWipeKeeps;

  /// No description provided for @settingsWipeDataset.
  ///
  /// In en, this message translates to:
  /// **'Receipt folders (data set)'**
  String get settingsWipeDataset;

  /// No description provided for @settingsWipeBook.
  ///
  /// In en, this message translates to:
  /// **'Household book'**
  String get settingsWipeBook;

  /// No description provided for @settingsWipeExportFirst.
  ///
  /// In en, this message translates to:
  /// **'Save a copy first'**
  String get settingsWipeExportFirst;

  /// No description provided for @settingsWipeExported.
  ///
  /// In en, this message translates to:
  /// **'Exported: {files}'**
  String settingsWipeExported(String files);

  /// No description provided for @settingsWipeContinue.
  ///
  /// In en, this message translates to:
  /// **'Delete…'**
  String get settingsWipeContinue;

  /// No description provided for @settingsWipeConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get settingsWipeConfirm;

  /// No description provided for @settingsWipeConfirmHint.
  ///
  /// In en, this message translates to:
  /// **'Tap Delete to confirm. This cannot be undone.'**
  String get settingsWipeConfirmHint;

  /// No description provided for @settingsWipeDone.
  ///
  /// In en, this message translates to:
  /// **'Done: {count} receipts'**
  String settingsWipeDone(int count);

  /// No description provided for @settingsExtractFormat.
  ///
  /// In en, this message translates to:
  /// **'Extract output format'**
  String get settingsExtractFormat;

  /// No description provided for @settingsExtractFormatAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get settingsExtractFormatAuto;

  /// No description provided for @settingsExtractFormatNow.
  ///
  /// In en, this message translates to:
  /// **'Auto: bare when an adapter is loaded, else fenced. Next receipt: {format}.'**
  String settingsExtractFormatNow(String format);

  /// No description provided for @settingsStaysOnPhone.
  ///
  /// In en, this message translates to:
  /// **'Stays on this iPhone. Nothing is uploaded.'**
  String get settingsStaysOnPhone;

  /// No description provided for @settingsOcrJoinRows.
  ///
  /// In en, this message translates to:
  /// **'OCR: join lines by row (experimental)'**
  String get settingsOcrJoinRows;

  /// No description provided for @settingsOcrJoinRowsSubtitle.
  ///
  /// In en, this message translates to:
  /// **'The lines of one OCR row go to the model as one line. Next receipt.'**
  String get settingsOcrJoinRowsSubtitle;

  /// No description provided for @settingsPhotos.
  ///
  /// In en, this message translates to:
  /// **'Receipt photos'**
  String get settingsPhotos;

  /// No description provided for @settingsKeepPhotos.
  ///
  /// In en, this message translates to:
  /// **'Keep receipt photos'**
  String get settingsKeepPhotos;

  /// No description provided for @settingsKeepPhotosOn.
  ///
  /// In en, this message translates to:
  /// **'The photo of each new scan stays on this phone.'**
  String get settingsKeepPhotosOn;

  /// No description provided for @settingsKeepPhotosOff.
  ///
  /// In en, this message translates to:
  /// **'New scans keep only the read text. Turning this off does not delete photos already kept; use Delete all photos below.'**
  String get settingsKeepPhotosOff;

  /// No description provided for @settingsPhotosUsed.
  ///
  /// In en, this message translates to:
  /// **'Photos on this phone: {count} ({size})'**
  String settingsPhotosUsed(int count, String size);

  /// No description provided for @settingsDeletePhotos.
  ///
  /// In en, this message translates to:
  /// **'Delete all photos, keep the book'**
  String get settingsDeletePhotos;

  /// No description provided for @settingsDeletePhotosTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete all {count} photos?'**
  String settingsDeletePhotosTitle(int count);

  /// No description provided for @settingsDeletePhotosBody.
  ///
  /// In en, this message translates to:
  /// **'{size} will be freed. The scans, the read text and the book stay; receipts are then shown as drawings of the read text. This cannot be undone.'**
  String settingsDeletePhotosBody(String size);

  /// No description provided for @settingsDeletePhotosConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete photos'**
  String get settingsDeletePhotosConfirm;

  /// No description provided for @settingsDeletePhotosDone.
  ///
  /// In en, this message translates to:
  /// **'{count} photos deleted. The book is unchanged.'**
  String settingsDeletePhotosDone(int count);

  /// No description provided for @settingsDeletePhotosNone.
  ///
  /// In en, this message translates to:
  /// **'No photos are kept on this phone.'**
  String get settingsDeletePhotosNone;

  /// No description provided for @settingsCategories.
  ///
  /// In en, this message translates to:
  /// **'Categories and budgets'**
  String get settingsCategories;

  /// No description provided for @settingsRules.
  ///
  /// In en, this message translates to:
  /// **'Rules'**
  String get settingsRules;

  /// No description provided for @settingsRulesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'\"Always file this as that\": see and delete your rules'**
  String get settingsRulesSubtitle;

  /// No description provided for @rulesTitle.
  ///
  /// In en, this message translates to:
  /// **'Rules'**
  String get rulesTitle;

  /// No description provided for @rulesIntro.
  ///
  /// In en, this message translates to:
  /// **'New purchases are filed by these rules. Deleting a rule does not change purchases already in the book.'**
  String get rulesIntro;

  /// No description provided for @rulesKindItem.
  ///
  /// In en, this message translates to:
  /// **'Item rule'**
  String get rulesKindItem;

  /// No description provided for @rulesKindShop.
  ///
  /// In en, this message translates to:
  /// **'Shop rule'**
  String get rulesKindShop;

  /// No description provided for @rulesOnlyAt.
  ///
  /// In en, this message translates to:
  /// **'only at {shop}'**
  String rulesOnlyAt(String shop);

  /// No description provided for @rulesEmpty.
  ///
  /// In en, this message translates to:
  /// **'No rules yet'**
  String get rulesEmpty;

  /// No description provided for @rulesEmptyHint.
  ///
  /// In en, this message translates to:
  /// **'When you change an item\'s category on the review screen, the app asks whether to always file it that way. Your answers show up here.'**
  String get rulesEmptyHint;

  /// No description provided for @rulesDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete rule'**
  String get rulesDelete;

  /// No description provided for @rulesDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete this rule?'**
  String get rulesDeleteTitle;

  /// No description provided for @rulesDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'New purchases will no longer be filed by this rule. Purchases already in the book keep their category.'**
  String get rulesDeleteBody;

  /// No description provided for @rulesDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get rulesDeleteConfirm;

  /// No description provided for @rulesDeleted.
  ///
  /// In en, this message translates to:
  /// **'Rule deleted.'**
  String get rulesDeleted;

  /// No description provided for @rulesDeleteFailed.
  ///
  /// In en, this message translates to:
  /// **'The rule could not be deleted.'**
  String get rulesDeleteFailed;

  /// No description provided for @rulesLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'The rules could not be read.'**
  String get rulesLoadFailed;

  /// No description provided for @settingsOfferItemRules.
  ///
  /// In en, this message translates to:
  /// **'Suggest a rule when I change an item\'s category'**
  String get settingsOfferItemRules;

  /// No description provided for @settingsOfferItemRulesSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Off: only that receipt changes.'**
  String get settingsOfferItemRulesSubtitle;

  /// No description provided for @shellTabScan.
  ///
  /// In en, this message translates to:
  /// **'Scan'**
  String get shellTabScan;

  /// No description provided for @shellTabBook.
  ///
  /// In en, this message translates to:
  /// **'Book'**
  String get shellTabBook;

  /// No description provided for @shellTabSummary.
  ///
  /// In en, this message translates to:
  /// **'Summary'**
  String get shellTabSummary;

  /// No description provided for @shellTabChat.
  ///
  /// In en, this message translates to:
  /// **'Chat'**
  String get shellTabChat;

  /// No description provided for @shellTabSettings.
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get shellTabSettings;

  /// No description provided for @shellOk.
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get shellOk;

  /// No description provided for @shellCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get shellCancel;

  /// No description provided for @shellBookOldSchema.
  ///
  /// In en, this message translates to:
  /// **'Your book was from an older version; it was saved as {file} and a new book was started.'**
  String shellBookOldSchema(String file);

  /// No description provided for @shellGpuFallback.
  ///
  /// In en, this message translates to:
  /// **'Graphics chip failed; using CPU'**
  String get shellGpuFallback;

  /// No description provided for @keyboardDone.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get keyboardDone;

  /// No description provided for @keyboardHide.
  ///
  /// In en, this message translates to:
  /// **'Hide the keyboard'**
  String get keyboardHide;

  /// No description provided for @shellBookMigrated.
  ///
  /// In en, this message translates to:
  /// **'Your book was updated to the new format. A copy of the old one was kept on this phone.'**
  String get shellBookMigrated;

  /// No description provided for @shellBookUpdating.
  ///
  /// In en, this message translates to:
  /// **'Updating your book…'**
  String get shellBookUpdating;

  /// No description provided for @shellBookUpdatingHint.
  ///
  /// In en, this message translates to:
  /// **'This happens once after an app update. Book, Summary and Scan open when it is done.'**
  String get shellBookUpdatingHint;

  /// No description provided for @shellBookUpdatingPercent.
  ///
  /// In en, this message translates to:
  /// **'{percent}% done'**
  String shellBookUpdatingPercent(int percent);

  /// No description provided for @shellBookUpdateFailed.
  ///
  /// In en, this message translates to:
  /// **'Your book could not be updated. It was kept as it was, and a copy from before the update is saved as {file}.'**
  String shellBookUpdateFailed(String file);

  /// No description provided for @shellBookUpdateFailedNoCopy.
  ///
  /// In en, this message translates to:
  /// **'Your book could not be updated. It was kept as it was.'**
  String get shellBookUpdateFailedNoCopy;

  /// Any write failed because the device storage is full (ENOSPC). Plain: nothing was changed.
  ///
  /// In en, this message translates to:
  /// **'Your phone is out of storage, so nothing was saved. Free up some space, then try again.'**
  String get shellStorageFull;

  /// No description provided for @shellBookUpdatingStep.
  ///
  /// In en, this message translates to:
  /// **'Updating from version {from} to version {to}.'**
  String shellBookUpdatingStep(int from, int to);

  /// No description provided for @shellNewerBook.
  ///
  /// In en, this message translates to:
  /// **'This book was made by a newer version of the app. Update the app to open it. Your data is unchanged.'**
  String get shellNewerBook;

  /// No description provided for @subscribeTitle.
  ///
  /// In en, this message translates to:
  /// **'Subscription'**
  String get subscribeTitle;

  /// No description provided for @subscribeBenefit.
  ///
  /// In en, this message translates to:
  /// **'Unlocks the whole app: read receipts with the AI on your iPhone, keep and view your book, and use Chat (Experimental).'**
  String get subscribeBenefit;

  /// No description provided for @subscribeBenefitNoAi.
  ///
  /// In en, this message translates to:
  /// **'AI reading is not available on this iPhone. The subscription lets you keep and view your book, adding entries by hand.'**
  String get subscribeBenefitNoAi;

  /// No description provided for @subscribeKeepData.
  ///
  /// In en, this message translates to:
  /// **'Without a subscription, your data stays on this iPhone, and you can export it in Settings.'**
  String get subscribeKeepData;

  /// No description provided for @subscribePriceLine.
  ///
  /// In en, this message translates to:
  /// **'{price} every {period}'**
  String subscribePriceLine(String price, String period);

  /// No description provided for @subscribePeriodDay.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{day} other{{count} days}}'**
  String subscribePeriodDay(int count);

  /// No description provided for @subscribePeriodWeek.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{week} other{{count} weeks}}'**
  String subscribePeriodWeek(int count);

  /// No description provided for @subscribePeriodMonth.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{month} other{{count} months}}'**
  String subscribePeriodMonth(int count);

  /// No description provided for @subscribePeriodYear.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{year} other{{count} years}}'**
  String subscribePeriodYear(int count);

  /// No description provided for @subscribeRenewal.
  ///
  /// In en, this message translates to:
  /// **'Renews every {period} until you cancel. Cancel any time in Settings > [your name] > Subscriptions.'**
  String subscribeRenewal(String period);

  /// No description provided for @subscribeButton.
  ///
  /// In en, this message translates to:
  /// **'Subscribe'**
  String get subscribeButton;

  /// No description provided for @subscribeRestore.
  ///
  /// In en, this message translates to:
  /// **'Restore purchases'**
  String get subscribeRestore;

  /// No description provided for @subscribeTerms.
  ///
  /// In en, this message translates to:
  /// **'Terms of Use'**
  String get subscribeTerms;

  /// No description provided for @subscribePrivacy.
  ///
  /// In en, this message translates to:
  /// **'Privacy Policy'**
  String get subscribePrivacy;

  /// No description provided for @subscribeEula.
  ///
  /// In en, this message translates to:
  /// **'License Agreement (EULA)'**
  String get subscribeEula;

  /// No description provided for @subscribeSettingsLink.
  ///
  /// In en, this message translates to:
  /// **'Settings and export'**
  String get subscribeSettingsLink;

  /// No description provided for @subscribeChecking.
  ///
  /// In en, this message translates to:
  /// **'Checking the subscription…'**
  String get subscribeChecking;

  /// No description provided for @subscribeCouldNotCheck.
  ///
  /// In en, this message translates to:
  /// **'Could not check the subscription.'**
  String get subscribeCouldNotCheck;

  /// No description provided for @subscribeTryAgain.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get subscribeTryAgain;

  /// No description provided for @subscribePending.
  ///
  /// In en, this message translates to:
  /// **'Waiting for approval.'**
  String get subscribePending;

  /// No description provided for @subscribeNotAvailable.
  ///
  /// In en, this message translates to:
  /// **'The subscription is not available right now.'**
  String get subscribeNotAvailable;

  /// No description provided for @subscribeOffline.
  ///
  /// In en, this message translates to:
  /// **'Could not reach the App Store. Check your connection and try again.'**
  String get subscribeOffline;

  /// No description provided for @subscribeFailed.
  ///
  /// In en, this message translates to:
  /// **'The purchase did not go through. Please try again.'**
  String get subscribeFailed;

  /// No description provided for @subscribeRestoreNone.
  ///
  /// In en, this message translates to:
  /// **'No subscription was found for this Apple Account.'**
  String get subscribeRestoreNone;

  /// No description provided for @subscribeRestoreFailed.
  ///
  /// In en, this message translates to:
  /// **'Could not restore purchases. Please try again.'**
  String get subscribeRestoreFailed;

  /// No description provided for @subscribeExpired.
  ///
  /// In en, this message translates to:
  /// **'Your subscription has ended. Your data is still on this iPhone.'**
  String get subscribeExpired;

  /// No description provided for @subscribeRevoked.
  ///
  /// In en, this message translates to:
  /// **'Your subscription is no longer active. Your data is still on this iPhone.'**
  String get subscribeRevoked;

  /// No description provided for @subscribeBillingRetry.
  ///
  /// In en, this message translates to:
  /// **'Apple could not renew your subscription. Check your payment details in Settings > [your name] > Subscriptions.'**
  String get subscribeBillingRetry;

  /// No description provided for @subscribeActive.
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get subscribeActive;

  /// No description provided for @subscribeActiveGrace.
  ///
  /// In en, this message translates to:
  /// **'Active. Apple is retrying the payment.'**
  String get subscribeActiveGrace;

  /// No description provided for @subscribeInactive.
  ///
  /// In en, this message translates to:
  /// **'No active subscription'**
  String get subscribeInactive;

  /// No description provided for @summaryTitle.
  ///
  /// In en, this message translates to:
  /// **'Summary'**
  String get summaryTitle;

  /// No description provided for @summaryKindMonth.
  ///
  /// In en, this message translates to:
  /// **'Month'**
  String get summaryKindMonth;

  /// No description provided for @summaryKindQuarter.
  ///
  /// In en, this message translates to:
  /// **'Quarter'**
  String get summaryKindQuarter;

  /// No description provided for @summaryKindYtd.
  ///
  /// In en, this message translates to:
  /// **'YTD'**
  String get summaryKindYtd;

  /// No description provided for @summaryKindYear.
  ///
  /// In en, this message translates to:
  /// **'Year'**
  String get summaryKindYear;

  /// No description provided for @summaryPeriodQuarter.
  ///
  /// In en, this message translates to:
  /// **'{year} Q{n}'**
  String summaryPeriodQuarter(String year, int n);

  /// No description provided for @summaryPeriodYear.
  ///
  /// In en, this message translates to:
  /// **'{year}'**
  String summaryPeriodYear(String year);

  /// No description provided for @summaryPeriodYtd.
  ///
  /// In en, this message translates to:
  /// **'{year} year to date'**
  String summaryPeriodYtd(String year);

  /// No description provided for @summaryPrev.
  ///
  /// In en, this message translates to:
  /// **'Previous period'**
  String get summaryPrev;

  /// No description provided for @summaryNext.
  ///
  /// In en, this message translates to:
  /// **'Next period'**
  String get summaryNext;

  /// No description provided for @summaryEmptyNoBook.
  ///
  /// In en, this message translates to:
  /// **'No book is open yet.'**
  String get summaryEmptyNoBook;

  /// No description provided for @summaryNoData.
  ///
  /// In en, this message translates to:
  /// **'Nothing recorded in this period.'**
  String get summaryNoData;

  /// No description provided for @summaryLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could not load the summary.'**
  String get summaryLoadError;

  /// No description provided for @summaryRetry.
  ///
  /// In en, this message translates to:
  /// **'Try again'**
  String get summaryRetry;

  /// No description provided for @summaryLabelTotal.
  ///
  /// In en, this message translates to:
  /// **'Total'**
  String get summaryLabelTotal;

  /// No description provided for @summaryLabelRefunds.
  ///
  /// In en, this message translates to:
  /// **'Refunds'**
  String get summaryLabelRefunds;

  /// No description provided for @summaryLabelPending.
  ///
  /// In en, this message translates to:
  /// **'Pending'**
  String get summaryLabelPending;

  /// No description provided for @summaryLabelRows.
  ///
  /// In en, this message translates to:
  /// **'Entries'**
  String get summaryLabelRows;

  /// No description provided for @summaryLabelShop.
  ///
  /// In en, this message translates to:
  /// **'Shop'**
  String get summaryLabelShop;

  /// No description provided for @summaryLabelAmount.
  ///
  /// In en, this message translates to:
  /// **'Amount'**
  String get summaryLabelAmount;

  /// No description provided for @summaryLabelGroups.
  ///
  /// In en, this message translates to:
  /// **'Groups'**
  String get summaryLabelGroups;

  /// The donut slice and legend row that holds the smallest categories when there are more than the chart can colour apart.
  ///
  /// In en, this message translates to:
  /// **'Other'**
  String get summaryDonutOther;

  /// No description provided for @summaryBlockCategory.
  ///
  /// In en, this message translates to:
  /// **'By category'**
  String get summaryBlockCategory;

  /// No description provided for @summaryBlockBudget.
  ///
  /// In en, this message translates to:
  /// **'Budget vs actual'**
  String get summaryBlockBudget;

  /// No description provided for @summaryBlockPayment.
  ///
  /// In en, this message translates to:
  /// **'By payment method'**
  String get summaryBlockPayment;

  /// No description provided for @summaryBlockSource.
  ///
  /// In en, this message translates to:
  /// **'By source'**
  String get summaryBlockSource;

  /// No description provided for @summaryBlockTrend.
  ///
  /// In en, this message translates to:
  /// **'Month by month'**
  String get summaryBlockTrend;

  /// No description provided for @summaryBlockShops.
  ///
  /// In en, this message translates to:
  /// **'Top shops'**
  String get summaryBlockShops;

  /// No description provided for @summaryOverBy.
  ///
  /// In en, this message translates to:
  /// **'{amount} over'**
  String summaryOverBy(String amount);

  /// No description provided for @summaryUnsupported.
  ///
  /// In en, this message translates to:
  /// **'This block is not supported: {type}'**
  String summaryUnsupported(String type);

  /// No description provided for @summaryMonthN.
  ///
  /// In en, this message translates to:
  /// **'{n}'**
  String summaryMonthN(int n);

  /// No description provided for @summarySourceReceipt.
  ///
  /// In en, this message translates to:
  /// **'Receipt'**
  String get summarySourceReceipt;

  /// No description provided for @summarySourceManual.
  ///
  /// In en, this message translates to:
  /// **'Manual'**
  String get summarySourceManual;

  /// No description provided for @summarySourceImport.
  ///
  /// In en, this message translates to:
  /// **'Import'**
  String get summarySourceImport;

  /// No description provided for @summarySourceFixed.
  ///
  /// In en, this message translates to:
  /// **'Fixed'**
  String get summarySourceFixed;

  /// No description provided for @summaryPagesLabel.
  ///
  /// In en, this message translates to:
  /// **'Summary pages'**
  String get summaryPagesLabel;

  /// No description provided for @summaryPageBudget.
  ///
  /// In en, this message translates to:
  /// **'Budget'**
  String get summaryPageBudget;

  /// No description provided for @summaryPageFixed.
  ///
  /// In en, this message translates to:
  /// **'Fixed'**
  String get summaryPageFixed;

  /// No description provided for @summaryPagePayment.
  ///
  /// In en, this message translates to:
  /// **'Payment'**
  String get summaryPagePayment;

  /// No description provided for @summaryPageCharts.
  ///
  /// In en, this message translates to:
  /// **'Charts'**
  String get summaryPageCharts;

  /// No description provided for @summaryBlockVariable.
  ///
  /// In en, this message translates to:
  /// **'Variable costs'**
  String get summaryBlockVariable;

  /// No description provided for @summaryLabelVariableTotal.
  ///
  /// In en, this message translates to:
  /// **'Total'**
  String get summaryLabelVariableTotal;

  /// No description provided for @summaryBlockSpending.
  ///
  /// In en, this message translates to:
  /// **'Spending total'**
  String get summaryBlockSpending;

  /// No description provided for @summaryBlockFixed.
  ///
  /// In en, this message translates to:
  /// **'Fixed costs'**
  String get summaryBlockFixed;

  /// No description provided for @summaryBlockForeign.
  ///
  /// In en, this message translates to:
  /// **'Fixed costs in other currencies'**
  String get summaryBlockForeign;

  /// No description provided for @summaryLabelSubtotal.
  ///
  /// In en, this message translates to:
  /// **'Subtotal'**
  String get summaryLabelSubtotal;

  /// No description provided for @summaryLabelCategory.
  ///
  /// In en, this message translates to:
  /// **'Category'**
  String get summaryLabelCategory;

  /// No description provided for @summaryLabelBudget.
  ///
  /// In en, this message translates to:
  /// **'Budget'**
  String get summaryLabelBudget;

  /// No description provided for @summaryLabelActual.
  ///
  /// In en, this message translates to:
  /// **'Actual'**
  String get summaryLabelActual;

  /// No description provided for @summaryLabelRemaining.
  ///
  /// In en, this message translates to:
  /// **'Remaining'**
  String get summaryLabelRemaining;

  /// No description provided for @summaryLabelItem.
  ///
  /// In en, this message translates to:
  /// **'Item'**
  String get summaryLabelItem;

  /// No description provided for @summaryLabelPaymentMethod.
  ///
  /// In en, this message translates to:
  /// **'Method'**
  String get summaryLabelPaymentMethod;

  /// No description provided for @summaryNoFixed.
  ///
  /// In en, this message translates to:
  /// **'No fixed costs yet.'**
  String get summaryNoFixed;

  /// No description provided for @fixedAdd.
  ///
  /// In en, this message translates to:
  /// **'Add fixed cost'**
  String get fixedAdd;

  /// No description provided for @fixedManage.
  ///
  /// In en, this message translates to:
  /// **'Edit fixed costs'**
  String get fixedManage;

  /// No description provided for @fixedListTitle.
  ///
  /// In en, this message translates to:
  /// **'Fixed costs'**
  String get fixedListTitle;

  /// No description provided for @fixedNewTitle.
  ///
  /// In en, this message translates to:
  /// **'New fixed cost'**
  String get fixedNewTitle;

  /// No description provided for @fixedEditTitle.
  ///
  /// In en, this message translates to:
  /// **'Edit fixed cost'**
  String get fixedEditTitle;

  /// No description provided for @fixedLabel.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get fixedLabel;

  /// No description provided for @fixedAmount.
  ///
  /// In en, this message translates to:
  /// **'Amount per month'**
  String get fixedAmount;

  /// No description provided for @fixedCurrency.
  ///
  /// In en, this message translates to:
  /// **'Currency'**
  String get fixedCurrency;

  /// No description provided for @fixedDay.
  ///
  /// In en, this message translates to:
  /// **'Day of month'**
  String get fixedDay;

  /// No description provided for @fixedCategory.
  ///
  /// In en, this message translates to:
  /// **'Category'**
  String get fixedCategory;

  /// No description provided for @fixedPayment.
  ///
  /// In en, this message translates to:
  /// **'Payment method'**
  String get fixedPayment;

  /// No description provided for @fixedFrom.
  ///
  /// In en, this message translates to:
  /// **'From'**
  String get fixedFrom;

  /// No description provided for @fixedTo.
  ///
  /// In en, this message translates to:
  /// **'Until'**
  String get fixedTo;

  /// No description provided for @fixedHasEnd.
  ///
  /// In en, this message translates to:
  /// **'Ends in a set month'**
  String get fixedHasEnd;

  /// No description provided for @fixedSave.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get fixedSave;

  /// No description provided for @fixedCancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get fixedCancel;

  /// No description provided for @fixedDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get fixedDelete;

  /// No description provided for @fixedEdit.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get fixedEdit;

  /// No description provided for @fixedPrevMonth.
  ///
  /// In en, this message translates to:
  /// **'Previous month'**
  String get fixedPrevMonth;

  /// No description provided for @fixedNextMonth.
  ///
  /// In en, this message translates to:
  /// **'Next month'**
  String get fixedNextMonth;

  /// No description provided for @fixedDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete “{label}”?'**
  String fixedDeleteTitle(String label);

  /// No description provided for @fixedDeleteBody.
  ///
  /// In en, this message translates to:
  /// **'It is taken out of the budget of every month.'**
  String get fixedDeleteBody;

  /// No description provided for @fixedInUse.
  ///
  /// In en, this message translates to:
  /// **'This fixed cost has entries in the book, so it cannot be deleted. Set an end month instead, or delete its entries first.'**
  String get fixedInUse;

  /// No description provided for @fixedOverlap.
  ///
  /// In en, this message translates to:
  /// **'This category also has a category budget, so this amount would be budgeted twice in the spending total. Use a category of its own for fixed costs.'**
  String get fixedOverlap;

  /// No description provided for @fixedErrLabel.
  ///
  /// In en, this message translates to:
  /// **'Enter a name.'**
  String get fixedErrLabel;

  /// No description provided for @fixedErrAmount.
  ///
  /// In en, this message translates to:
  /// **'Enter an amount.'**
  String get fixedErrAmount;

  /// No description provided for @fixedErrDay.
  ///
  /// In en, this message translates to:
  /// **'Enter a day from 1 to 31.'**
  String get fixedErrDay;

  /// No description provided for @fixedErrTo.
  ///
  /// In en, this message translates to:
  /// **'The end month cannot be before the start month.'**
  String get fixedErrTo;

  /// No description provided for @fixedErrChoose.
  ///
  /// In en, this message translates to:
  /// **'Choose one.'**
  String get fixedErrChoose;

  /// No description provided for @fixedSaveError.
  ///
  /// In en, this message translates to:
  /// **'Could not save: {detail}'**
  String fixedSaveError(String detail);

  /// No description provided for @fixedLoadError.
  ///
  /// In en, this message translates to:
  /// **'Could not load the fixed costs.'**
  String get fixedLoadError;

  /// No description provided for @fixedRowSummary.
  ///
  /// In en, this message translates to:
  /// **'{amount} · day {day} · {from}–{to}'**
  String fixedRowSummary(String amount, int day, String from, String to);

  /// No description provided for @fixedOpenEnded.
  ///
  /// In en, this message translates to:
  /// **'open-ended'**
  String get fixedOpenEnded;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'ja'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'ja':
      return AppLocalizationsJa();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
