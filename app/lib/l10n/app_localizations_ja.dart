// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Japanese (`ja`).
class AppLocalizationsJa extends AppLocalizations {
  AppLocalizationsJa([String locale = 'ja']) : super(locale);

  @override
  String get bookPrevMonth => '前の月';

  @override
  String get bookNextMonth => '次の月';

  @override
  String get bookPickMonth => '月を選ぶ';

  @override
  String get bookPrevYear => '前の年';

  @override
  String get bookNextYear => '次の年';

  @override
  String get bookTotal => '合計';

  @override
  String get bookRefunds => '返金';

  @override
  String get bookColDate => '日付';

  @override
  String get bookColShop => '店舗';

  @override
  String get bookColCategory => 'カテゴリ';

  @override
  String get bookColPayment => '支払方法';

  @override
  String get bookColAmount => '金額';

  @override
  String get bookSourceReceipt => 'レシート';

  @override
  String get bookSourceManual => '手入力';

  @override
  String get bookSourceImport => '取込';

  @override
  String get bookSourceFixed => '固定費';

  @override
  String get bookEmptyMonth => 'この月の記録はありません。';

  @override
  String get bookNoBook => '帳簿がありません';

  @override
  String get bookNoBookHint => '帳簿を開けませんでした。設定を確認するか、アプリを再起動してください。';

  @override
  String get bookRetry => '再試行';

  @override
  String get bookPossibleDuplicate => '重複の可能性';

  @override
  String get bookKeep => '残す';

  @override
  String get bookDrop => '捨てる';

  @override
  String get bookKeptSnack => '残しました。';

  @override
  String get bookDroppedSnack => '捨てました。';

  @override
  String get bookDetailTitle => '記録';

  @override
  String get bookFieldStatus => '状態';

  @override
  String get bookStatusPosted => '確定';

  @override
  String get bookStatusPending => '未確定';

  @override
  String get bookFieldSource => '入力元';

  @override
  String get bookFieldClaim => '請求';

  @override
  String get bookYes => 'はい';

  @override
  String get bookFieldNote => 'メモ';

  @override
  String get bookReceiptImage => 'レシート写真';

  @override
  String get bookNoReceiptImage => 'この記録にはレシート写真がありません。';

  @override
  String get bookEdit => '編集';

  @override
  String get bookEditUnavailable => '編集はまだできません。削除して入力し直してください。';

  @override
  String get bookDelete => '削除';

  @override
  String get bookDeleted => '削除しました。';

  @override
  String get bookUndo => '元に戻す';

  @override
  String get bookUndone => '元に戻しました。';

  @override
  String get bookAddEntry => '記録を追加';

  @override
  String get bookAmountHelp => '整数の円。返金はマイナスで入力。';

  @override
  String get bookAmountRequired => '金額を入力してください。';

  @override
  String get bookAmountInvalid => '0以外の整数の円で入力してください。';

  @override
  String get bookCategoryRequired => 'カテゴリを選んでください。';

  @override
  String get bookPaymentRequired => '支払方法を選んでください。';

  @override
  String get bookSave => '保存';

  @override
  String get bookSaved => '保存しました。';

  @override
  String get bookNotSavedTitle => '保存されませんでした';

  @override
  String bookMonthShort(String month) {
    return '$month月';
  }

  @override
  String bookPendingRows(int count) {
    return '未確定（$count件）';
  }

  @override
  String bookLoadFailed(String error) {
    return '帳簿を読み込めませんでした：$error';
  }

  @override
  String bookActionFailed(String error) {
    return '失敗しました：$error';
  }

  @override
  String bookUndoFailed(String error) {
    return '元に戻せませんでした：$error';
  }

  @override
  String bookSaveFailed(String error) {
    return '保存できませんでした：$error';
  }

  @override
  String bookRejectedBody(String outcome) {
    return '記録は追加されませんでした（理由：$outcome）。';
  }

  @override
  String get bookEditTitle => '記録を編集';

  @override
  String get bookEdited => '変更を保存しました。';

  @override
  String get bookEditUnsupportedTitle => 'この記録は編集できません';

  @override
  String get bookEditUnsupportedMixed =>
      '複数の支払方法で払った記録です。このような記録の編集にはまだ対応していません。削除して入力し直してください。';

  @override
  String get bookEditUnsupportedForeign =>
      '外貨の記録です。このような記録の編集にはまだ対応していません。削除して入力し直してください。';

  @override
  String get bookPaymentMixed => '複数';

  @override
  String bookNotConverted(String amounts) {
    return 'ほかに $amounts（円に換算していません）';
  }

  @override
  String get dupMenuItem => '重複を探す';

  @override
  String get dupTitle => '重複を探す';

  @override
  String get dupUnavailable => '重複を探すのは、家計簿の更新が終わってから使えます。何も変更していません。';

  @override
  String dupLoadFailed(String error) {
    return '重複を探せませんでした：$error';
  }

  @override
  String get dupNone => '重複は見つかりませんでした。';

  @override
  String get dupExactTitle => 'まったく同じレシート';

  @override
  String get dupExactHint => '同じレシートが2回以上保存されています。';

  @override
  String dupSavedTimes(int n) {
    return '$n回保存';
  }

  @override
  String dupRemoveExtra(int n) {
    return '余分な$n件を削除（最初の1件を残す）…';
  }

  @override
  String get dupExactSheetTitle => '余分な重複を削除しますか？';

  @override
  String get dupKeepsEarliest => '各レシートの最初に保存した1件は家計簿に残ります。次を削除します：';

  @override
  String get dupSameSheetTitle => '同じレシートとして、ほかを削除しますか？';

  @override
  String dupKeeps(String entry) {
    return '家計簿に残す：$entry。次を削除します：';
  }

  @override
  String dupLeaving(String amount) {
    return '合計から −$amount';
  }

  @override
  String dupRemoveN(int n) {
    return '$n件を削除';
  }

  @override
  String dupRemoved(int n) {
    return '$n件を削除しました。';
  }

  @override
  String get dupContentTitle => '内容が同じ';

  @override
  String get dupContentHint => '店名・日付・合計・品目が同じで、写真が異なるレシートです。';

  @override
  String dupReceiptN(int n) {
    return 'レシート$n';
  }

  @override
  String get dupMatch => '一致';

  @override
  String get dupSame => '同じ';

  @override
  String get dupDiffers => '異なる';

  @override
  String get dupFieldItems => '品目';

  @override
  String get dupFieldPhoto => '写真';

  @override
  String get dupActionSame => '同じレシート';

  @override
  String get dupActionSeparate => '別々の買い物';

  @override
  String get dupActionLater => 'あとで';

  @override
  String dupSameLeaves(String amount) {
    return '同じレシートなら：合計から −$amount';
  }

  @override
  String get dupSeparateDone => '別々の買い物として記録しました。今後は表示しません。';

  @override
  String get dupLaterDone => '次回まで表示しません。';

  @override
  String get bookItemsTitle => '品目';

  @override
  String get bookItemsHint => '品目をタップすると、別の分類に移せます。変わるのはこのレシートだけです。';

  @override
  String bookItemMoveTitle(String name, String amount) {
    return '$name（$amount）の移動先:';
  }

  @override
  String bookItemMoved(String amount, String from, String to) {
    return '$amount: $from → $to';
  }

  @override
  String get bookItemUnchanged => '変更はありません。';

  @override
  String get bookItemMoveUndone => '品目を元の分類に戻しました。';

  @override
  String get bookChangedInBook => '帳簿で変更';

  @override
  String get budgetsTitle => '予算設定';

  @override
  String get budgetsEdit => '予算設定';

  @override
  String get budgetsSettingsSubtitle => 'カテゴリごとの月の予算';

  @override
  String get budgetsTotal => '月の予算の合計';

  @override
  String get budgetsFixedNote => '固定費はここには出ません。「集計 → 固定費」で設定します。';

  @override
  String get budgetsNone => '予算なし';

  @override
  String budgetsClearFor(String name) {
    return '$nameの予算をクリア';
  }

  @override
  String get budgetsSaved => '予算を保存しました。';

  @override
  String get budgetsLoadFailed => '予算を読み込めませんでした。';

  @override
  String get budgetsNoCategories => '予算を設定できるカテゴリがまだありません。';

  @override
  String get budgetsDiscardTitle => '変更を破棄しますか？';

  @override
  String get budgetsDiscardBody => '入力した予算はまだ保存されていません。';

  @override
  String get budgetsKeepEditing => '編集を続ける';

  @override
  String get budgetsDiscard => '破棄';

  @override
  String budgetsGroupOther(String name) {
    return '$name（その他）';
  }

  @override
  String get catTitle => 'カテゴリ';

  @override
  String get catSettingsSubtitle => 'カテゴリの追加・名前の変更・削除';

  @override
  String get catIntro => 'カテゴリをタップすると、名前の変更・削除ができます。';

  @override
  String get catYours => 'カテゴリ';

  @override
  String get catFixedNote => '固定費は「集計 → 固定費」で設定します。ここでは予算を設定しません。';

  @override
  String get catLoadFailed => 'カテゴリを読み込めませんでした。';

  @override
  String get catAdd => 'カテゴリを追加';

  @override
  String get catAddTitle => '新しいカテゴリ';

  @override
  String get catName => '名前';

  @override
  String get catGroup => 'グループ';

  @override
  String get catGroupNone => 'グループなし';

  @override
  String get catAddConfirm => '追加';

  @override
  String catAdded(String name) {
    return '$nameを追加しました。';
  }

  @override
  String get catErrName => '名前を入力してください。';

  @override
  String get catErrSameName => '同じ名前のカテゴリがすでにあります。';

  @override
  String get catAddRefused => 'このカテゴリを追加できませんでした。もう一度お試しください。';

  @override
  String get catRename => '名前を変更';

  @override
  String catRenameTitle(String name) {
    return '$nameの名前を変更';
  }

  @override
  String get catRenameConfirm => '保存';

  @override
  String catRenamed(String name) {
    return '$nameに変更しました。';
  }

  @override
  String get catDelete => '削除';

  @override
  String catDeleteTitle(String name) {
    return '$nameを削除しますか？';
  }

  @override
  String get catDeleteMoveTo => '記録の移動先';

  @override
  String get catDeleteCounting => '記録を数えています…';

  @override
  String catDeleteCount(int count, String target) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count件の記録が$targetに移ります。',
      zero: 'このカテゴリの記録はありません。',
    );
    return '$_temp0';
  }

  @override
  String get catDeleteRules => 'ルールは移動先のカテゴリに振り分けるようになり、予算は削除されます。';

  @override
  String get catDeleteConfirm => '削除';

  @override
  String catDeleted(int count, String name) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$nameを削除しました。$count件の記録を移動しました。',
      zero: '$nameを削除しました。',
    );
    return '$_temp0';
  }

  @override
  String get catNoTarget => '記録の移動先が必要です。先に別のカテゴリを追加してください。';

  @override
  String get catBudgetNone => '予算なし';

  @override
  String get catRules => 'ルール';

  @override
  String get catRulesSubtitle => '「いつもこれはこのカテゴリに」のルールを見る・削除する';

  @override
  String get catClose => '閉じる';

  @override
  String get catFailed => 'うまくいきませんでした。何も変更していません。';

  @override
  String get catUndo => '元に戻す';

  @override
  String get catUndone => '元に戻しました。';

  @override
  String get catUndoFailed => '元に戻せませんでした。';

  @override
  String budgetSheetTitle(String name) {
    return '$nameの予算';
  }

  @override
  String budgetFrom(String month) {
    return '$monthから適用します。それより前の月の予算は変わりません。';
  }

  @override
  String get budgetAmount => '月の予算';

  @override
  String get budgetSave => '保存';

  @override
  String get budgetClear => 'クリア';

  @override
  String get budgetClose => '閉じる';

  @override
  String get budgetErrAmount => '金額を入力してください。予算なしにするには「クリア」をタップします。';

  @override
  String get budgetSaved => '予算を保存しました。';

  @override
  String get budgetCleared => '予算をクリアしました。';

  @override
  String get budgetFixed => 'これは固定費です。「集計 → 固定費」で設定してください。';

  @override
  String get budgetCantClear => '予算のクリアはまだできません。予算はそのままです。';

  @override
  String get budgetSet => '— 設定';

  @override
  String get budgetEmpty => '予算はまだありません。カテゴリごとに月の予算を設定すると、残りがわかります。';

  @override
  String get budgetEmptyButton => '予算を設定';

  @override
  String get chatTitle => 'チャット';

  @override
  String get chatEmpty => '家計簿について聞いてください。\n例：「今月の食費はいくら？」';

  @override
  String get chatInputHint => 'メッセージ';

  @override
  String get chatAnswerHint => '質問に答えてください';

  @override
  String get chatSend => '送信';

  @override
  String get chatStop => '停止';

  @override
  String chatThinking(int seconds) {
    return '考え中… $seconds秒';
  }

  @override
  String get chatWorking => '処理中…';

  @override
  String get chatStopped => '停止しました。';

  @override
  String get chatConfirm => '確定';

  @override
  String get chatCancel => 'キャンセル';

  @override
  String get chatConfirmHint => '「確定」を押すまで何も変更されません。';

  @override
  String get chatAwaitingConfirm => '先にカードの「確定」か「キャンセル」を押してください。';

  @override
  String get chatStateDone => '保存しました';

  @override
  String get chatStateLookedUp => '集計しました';

  @override
  String get chatStateApplying => '保存中…';

  @override
  String get chatStateDeclined => 'キャンセルしました。変更はありません。';

  @override
  String chatStateFailed(String detail) {
    return '実行できませんでした：$detail';
  }

  @override
  String get chatToolPeriod => '集計を調べる';

  @override
  String get chatToolAppStatus => 'アプリの状況を確認';

  @override
  String get chatFieldProcessing => '読み取り中';

  @override
  String get chatFieldWaitingReview => '確認待ち';

  @override
  String get chatFieldSavedToday => '今日の保存';

  @override
  String get chatToolManual => '支出を手入力';

  @override
  String get chatToolRuleAdd => '分類ルールを追加';

  @override
  String get chatToolRuleRemove => '分類ルールを削除';

  @override
  String chatToolOther(String name) {
    return '操作：$name';
  }

  @override
  String get chatFieldPeriod => '期間';

  @override
  String get chatFieldTotal => '合計';

  @override
  String get chatFieldDate => '日付';

  @override
  String get chatFieldAmount => '金額';

  @override
  String get chatFieldCategory => '費目';

  @override
  String get chatFieldStore => '店舗';

  @override
  String get chatFieldPayment => '支払方法';

  @override
  String get chatFieldNote => 'メモ';

  @override
  String get chatFieldRule => 'ルール';

  @override
  String get chatFieldWhy => '理由';

  @override
  String get chatFieldNewCategory => '新しい費目';

  @override
  String chatPeriodRange(String from, String to) {
    return '$from〜$to';
  }

  @override
  String get chatPastNone => '過去の記録は変わりません。今後のレシートに適用されます。';

  @override
  String chatPastApply(int count) {
    return '過去の買い物も分類し直す（$count件）';
  }

  @override
  String get chatPastApplyHint => 'オフ：新しいレシートだけに適用します。';

  @override
  String get chatPayCash => '現金';

  @override
  String get chatPayCard => 'クレジットカード';

  @override
  String get chatPayQr => 'QR決済';

  @override
  String get chatPayEmoney => '電子マネー';

  @override
  String get chatPossibleDuplicate =>
      'すでに記録されている支出と重複している可能性があります。記録画面で確認してください。';

  @override
  String chatNotAvailable(String detail) {
    return 'チャットを使えません：$detail';
  }

  @override
  String get chatNoEngine => 'モデルの実行環境が動いていません';

  @override
  String get chatModelError => 'モデルが応答できませんでした。もう一度お試しください。';

  @override
  String get chatParseError => 'モデルの返事を読み取れませんでした。言い方を変えてもう一度どうぞ。';

  @override
  String get chatRawJson => '生のJSON';

  @override
  String chatDevStats(
    int tokens,
    String tps,
    int prompt,
    int cached,
    String restored,
  ) {
    return '$tokensトークン · $tps tok/s · プロンプト $prompt · キャッシュ $cached · 状態復元: $restored';
  }

  @override
  String chatLoadingModel(int seconds) {
    return 'モデルを読み込み中… $seconds秒';
  }

  @override
  String get chatGettingReady => 'チャットの準備中…';

  @override
  String get chatNoModel => 'モデルのファイルがまだこの端末にありません。置き場所は「設定」タブを見てください。';

  @override
  String chatDevProfile(String sample, String decode) {
    return 'サンプリング $sample% · デコード $decode%';
  }

  @override
  String get chatTitleExperimental => 'チャット（試験版）';

  @override
  String get chatEmptyExperimental =>
      '試験版：家計簿について質問したり、支出を記録したり、今後の分類ルールを変えたりできます。アシスタントは合計を調べて変更を提案しますが、「確定」を押すまで何も保存されません。間違えることもあります。';

  @override
  String get chatStatusPending => 'まだ保存されていません — 上で確定してください';

  @override
  String get chatStatusSaved => '保存しました';

  @override
  String get chatStatusCancelled => 'キャンセルしました';

  @override
  String get chatStatusNotSaved => '保存されていません';

  @override
  String chatNeedDetail(String detail) {
    return 'もう少し詳しく教えてください：$detail';
  }

  @override
  String get chatProblemAmount => '金額（円）';

  @override
  String get chatProblemCategory => 'どの費目か';

  @override
  String get chatProblemDate => '日付';

  @override
  String get chatProblemPeriod => '期間（例：今月）';

  @override
  String get chatProblemMonth => '何月か';

  @override
  String get chatProblemYear => '何年か';

  @override
  String get chatProblemCondition => 'どの品目・お店のことか';

  @override
  String get chatProblemRuleOp => 'ルールを追加するか削除するか';

  @override
  String get chatProblemPayment => '支払方法';

  @override
  String get chatProblemOther => '何をしたいか';

  @override
  String get chatListSeparator => '、';

  @override
  String get chatPossibleDuplicateCounted =>
      '記録しました。家計簿にある買い物と重なっているかもしれません。家計簿の「重複を探す」で整理できます。';

  @override
  String get chatFieldPast => '過去の買い物';

  @override
  String chatFitCategories(int count) {
    return 'チャットを開始できません：チャットで扱うにはカテゴリが多すぎます（$count個）。レシートの読み取りはこれまでどおり使えます。';
  }

  @override
  String get chatFitMessage => 'このメッセージはチャットには長すぎます。短くして送ってください。';

  @override
  String get chatExperimental => '試験版';

  @override
  String get chatExplainPurpose =>
      'AIモデルは、このiPhoneの中でレシートを読み取り、あなたの記録についての質問に答えます。データがiPhoneの外に出ることはありません。';

  @override
  String chatExplainSize(String size) {
    return 'AIモデルのサイズは$sizeです。ダウンロードにはWi-Fiをおすすめします。';
  }

  @override
  String get chatExperimentalNote =>
      'チャットは試験版です。あなた自身の記録についての質問にだけ答え、お金・税金・法律の助言はしません。答えが間違っていることがあるので、金額は家計簿で確かめてください。';

  @override
  String get correctionTitle => '修正して保存';

  @override
  String get correctionMerchant => '店名';

  @override
  String get correctionDate => '日付（YYYY-MM-DD）';

  @override
  String get correctionTotal => '合計（円）';

  @override
  String get correctionRegistration => '登録番号（T＋13桁）';

  @override
  String get correctionCategory => '費目';

  @override
  String get correctionPayment => '支払方法';

  @override
  String correctionItems(int count) {
    return '品目（$count）';
  }

  @override
  String get correctionItemName => '品名';

  @override
  String get correctionItemYen => '円';

  @override
  String get correctionItemTax => '%';

  @override
  String get correctionAddItem => '品目を追加';

  @override
  String get correctionSave => '保存';

  @override
  String get correctionDiscard => '破棄';

  @override
  String get correctionErrWholeYen => '円単位の金額を入力してください';

  @override
  String get correctionErrDate => '日付をYYYY-MM-DDで入力してください';

  @override
  String get correctionErrRegistration => 'T＋13桁、または空欄';

  @override
  String get correctionErrYen => '金額';

  @override
  String get correctionErrPercent => '%';

  @override
  String get correctionErrRequired => '必須です';

  @override
  String get correctionErrComposing => '入力を確定してください';

  @override
  String get correctionFixFields => '印の付いた項目を直してください';

  @override
  String get correctionNotSavedTitle => '家計簿に保存されませんでした';

  @override
  String correctionNotSavedBody(String detail) {
    return '家計簿が開いていません（$detail）。';
  }

  @override
  String get correctionSaveFailedTitle => '家計簿に保存できませんでした';

  @override
  String get correctionSavedTitle => '保存しました';

  @override
  String correctionSavedBody(String shop, String total, String date) {
    return '家計簿に追加しました: $date $shop $total';
  }

  @override
  String get correctionDupTitle => '重複の可能性';

  @override
  String correctionDupBody(
    String shop,
    String total,
    String date,
    String oldShop,
    String oldTotal,
    String oldDate,
  ) {
    return '$date $shop $total は、以前の買い物と同じかもしれません:\n$oldDate $oldShop $oldTotal\n\n選ぶまでは保留（集計に含めない）にします。';
  }

  @override
  String get correctionDupDrop => '取り消す';

  @override
  String get correctionDupKeep => '残す';

  @override
  String get correctionKeptTitle => '残しました';

  @override
  String get correctionKeptBody => '重複の可能性ありとして家計簿に追加しました。';

  @override
  String get correctionDroppedTitle => '取り消しました';

  @override
  String get correctionDroppedBody => '家計簿には追加しませんでした。';

  @override
  String get correctionDecisionFailedTitle => '選択を保存できませんでした';

  @override
  String correctionDecisionFailedBody(String detail) {
    return 'このレシートは保留のままです（集計に含めません）。あとで家計簿の画面で選んでください。\n$detail';
  }

  @override
  String correctionOutcomeTitle(String outcome) {
    return '家計簿: $outcome';
  }

  @override
  String get errBookAnswer => '家計簿の読み取りで問題が起きました。何も変更していません。';

  @override
  String get errReasonBookAnswer => '家計簿の読み取りで問題が起きました。何も変更していません。';

  @override
  String get errReasonStorage => '端末の空き容量が足りません。';

  @override
  String get errReasonFile => 'ファイルを読み込めないか、保存できませんでした。';

  @override
  String get errReasonUnexpected => '問題が起きました。もう一度お試しください。';

  @override
  String get errReasonBookNotUpdated => '家計簿の更新がまだ終わっていません。何も変更していません。';

  @override
  String get exchangeExport => '書き出す';

  @override
  String get exchangeImport => '読み込む';

  @override
  String get exchangeHint => '保存先は「ファイル」で選びます。アップロードはしません';

  @override
  String get exchangeExportTitle => '家計簿を書き出す';

  @override
  String get exchangeKindBook => '家計簿と設定（.chobo.zip）';

  @override
  String get exchangeKindBookHint => 'このアプリで読み込み直せます。中の表は表計算アプリで開けます。';

  @override
  String get exchangeKindCsv => '表だけ（.csv）';

  @override
  String get exchangeKindCsvHint => '表計算アプリ用です。このアプリには読み込めません。';

  @override
  String get exchangeWithPassword => 'パスワードを付ける';

  @override
  String get exchangePasswordNote => 'パスワード付きのファイルはこのアプリでしか開けません。';

  @override
  String get exchangeContinue => '次へ';

  @override
  String get exchangeSetPasswordTitle => 'パスワードを決める';

  @override
  String get exchangePassword => 'パスワード';

  @override
  String get exchangePasswordAgain => 'パスワード（もう一度）';

  @override
  String get exchangeShowPassword => 'パスワードを表示';

  @override
  String get exchangeHidePassword => 'パスワードを隠す';

  @override
  String exchangeTooShort(int n) {
    return '$n文字以上にしてください。';
  }

  @override
  String get exchangeMismatch => '2つのパスワードが違います。';

  @override
  String get exchangeStrengthFair => '強さ：ふつう。長いほど強くなります。';

  @override
  String get exchangeStrengthGood => '強さ：よい。';

  @override
  String get exchangeStrengthStrong => '強さ：とても強い。';

  @override
  String get exchangeForgetTitle => 'パスワードを控えてください';

  @override
  String get exchangeForgetBody =>
      'このパスワードを忘れると、だれもこのファイルを開けません。あなたも、このアプリも、ほかのだれもです。復元も再設定もできません。';

  @override
  String get exchangeForgetOk => 'わかりました。保存する';

  @override
  String exchangeSaved(String name) {
    return '$name：保存しました';
  }

  @override
  String get exchangeOpenPasswordTitle => 'このファイルにはパスワードがあります';

  @override
  String get exchangeWrongPassword => 'パスワードが違うか、ファイルが壊れています。もう一度入力してください。';

  @override
  String get exchangeOpen => '開く';

  @override
  String get exchangeNotABook => 'このアプリの家計簿ファイルではありません。';

  @override
  String get exchangeNewer => '新しいバージョンのアプリで作られたファイルです。アプリを更新してから読み込んでください。';

  @override
  String get exchangeDamaged => 'ファイルが壊れているため読み込めません。';

  @override
  String get exchangeProtectedUnsupported =>
      'パスワード付きのファイルです。このバージョンのアプリではまだ開けません。';

  @override
  String get exchangeEmptyPassword => 'パスワードを入力してください。';

  @override
  String get exchangeInvalidPassword => 'このパスワードには使えない文字が含まれています。もう一度入力してください。';

  @override
  String get exchangeNoMemory =>
      'パスワードの処理に必要なメモリが足りません。ほかのアプリを閉じてから、もう一度お試しください。';

  @override
  String get exchangeFileAccess => '一時ファイルを読み書きできませんでした。空き容量を確かめて、もう一度お試しください。';

  @override
  String get exchangeContainerFailed => 'パスワードの処理を完了できませんでした。もう一度お試しください。';

  @override
  String exchangeFailed(String detail) {
    return '完了できませんでした：$detail';
  }

  @override
  String get exchangeNoBook => '家計簿が開いていません。';

  @override
  String get exchangePreviewTitle => '読み込む前の確認';

  @override
  String exchangePreviewFile(String date, String version) {
    return '$date 作成のファイル（アプリ バージョン $version）';
  }

  @override
  String exchangePreviewRows(int n) {
    return '追加する行：$n';
  }

  @override
  String exchangePreviewDates(String from, String to) {
    return '期間：$from〜$to';
  }

  @override
  String exchangePreviewTotal(String amount) {
    return '合計：$amount';
  }

  @override
  String exchangePreviewDuplicates(int n) {
    return 'ファイル内で重複の可能性ありの行：$n行';
  }

  @override
  String exchangePreviewHeld(int n) {
    return '保留する行（不明なカテゴリや支払方法）：$n';
  }

  @override
  String get exchangePreviewSameFile => 'このファイルはこの家計簿に読み込み済みです。行は追加されません。';

  @override
  String exchangePreviewSettings(
    int categories,
    int rules,
    int budgets,
    int methods,
    int fixed,
  ) {
    return '追加・更新する設定：カテゴリ$categories、ルール$rules、予算$budgets、支払方法$methods、固定費$fixed。';
  }

  @override
  String exchangePreviewForeign(String currency, String amount) {
    return 'ほかに $currency $amount（円に換算していません）';
  }

  @override
  String get exchangePreviewKeeps => 'この家計簿から消えるものはありません。';

  @override
  String exchangePreviewNoDetails(int n) {
    return '$n件は詳細なしで復元されます。';
  }

  @override
  String get exchangePreviewRephoto => '復元後にもう一度撮影したレシートは、重複として認識されません。';

  @override
  String get exchangeNoPhotos => 'レシートの写真はファイルに含まれません。';

  @override
  String get exchangeConfirm => '読み込む';

  @override
  String exchangeImported(int n) {
    return '$n行を読み込みました。';
  }

  @override
  String get exchangeUndo => '元に戻す';

  @override
  String get exchangeUndone => '読み込みを元に戻しました。';

  @override
  String get exchangeReceiptText => 'レシートから読み取った文字';

  @override
  String get exchangeTextMasked => '個人の番号を隠す';

  @override
  String get exchangeTextMaskedHint => 'カード番号や電話番号などの数字を隠します。';

  @override
  String get exchangeTextFull => 'すべて入れる';

  @override
  String get exchangeTextFullHint => '読み取ったとおりです。カード番号や電話番号も入ります。';

  @override
  String get exchangeTextNone => '入れない';

  @override
  String get exchangeTextNoneHint => '読み取った文字は入れません。買い物の記録はいつもどおり書き出します。';

  @override
  String get exchangePreviewMarkedHint =>
      'これらは印が付いたまま戻ります。家計簿で1件ずつ決められます。ほかの行はすべて追加されます。';

  @override
  String exchangeNotImported(int n) {
    return '$n件は読み込みませんでした。';
  }

  @override
  String get exchangeNotImportedTitle => '読み込みが終わりました';

  @override
  String get exchangeNotImportedRest => 'ファイルのほかの内容はすべて読み込みました。';

  @override
  String get exchangeNotImportedShow => '一覧を見る';

  @override
  String get exchangeNotImportedOk => 'OK';

  @override
  String get exchangeNotImportedListTitle => '読み込まなかった項目';

  @override
  String get exchangeNotImportedListHint =>
      'ファイルのこれらの項目は読み込みませんでした。ほかはすべて家計簿に入っています。必要なら手で追加できます。';

  @override
  String exchangeNotImportedLine(int line) {
    return '表の$line行目';
  }

  @override
  String exchangeNotImportedPending(int n) {
    return '未計上の項目（$n件目）';
  }

  @override
  String exchangeNotImportedHeld(int n) {
    return '重複の可能性がある項目（$n件目）';
  }

  @override
  String get exchangeNotImportedEntry => 'ファイルの項目';

  @override
  String get exchangeWhyDate => '日付が読めません。';

  @override
  String get exchangeWhyAmount => '金額が読めません。';

  @override
  String get exchangeWhyCurrency => 'この家計簿にない通貨です。';

  @override
  String get exchangeWhyPayment => '支払いの内訳が読めないか、金額と合いません。';

  @override
  String get exchangeWhyDamaged => 'ファイルのこの部分が壊れています。';

  @override
  String get exchangeWhyDoesNotFit => 'この家計簿に合いません（分類・支払方法・固定費・金額・レート）。';

  @override
  String get exchangeWhyOther => '読めませんでした。';

  @override
  String exchangePreviewNotImported(int n) {
    return '$n件は読み込みません。';
  }

  @override
  String exchangeNotImportedDetails(int n) {
    return '$n件の買い物は、レシートの明細なしで読み込みました。';
  }

  @override
  String get exchangeNotImportedListHintPreview =>
      'ファイルのこれらの項目は読み込みません。ほかはすべて読み込みます。必要なら後で手で追加できます。';

  @override
  String exchangeNotImportedLines(int n) {
    return '行の詳細（$n件目）';
  }

  @override
  String exchangeNotImportedArtifact(int n) {
    return 'レシートの明細（$n件目）';
  }

  @override
  String exchangeNotImportedSection(String section) {
    String _temp0 = intl.Intl.selectLogic(section, {
      'pending': '未計上の項目すべて',
      'held': '重複の可能性がある項目すべて',
      'artifacts': 'レシートの明細すべて',
      'lines': '行の詳細すべて',
      'other': 'ファイルの一部',
    });
    return '$_temp0';
  }

  @override
  String get exchangeWhyClaim => '「請求」の欄が読めません。';

  @override
  String get exchangeWhyMissingLine => '表にこの行がありません（ファイルが途中で切れているか、編集されています）。';

  @override
  String get exchangeWhyEntryDamaged => 'この項目は壊れているか、足りないところがあります。';

  @override
  String get exchangeWhyNotPlaced => 'この家計簿に保存できませんでした。';

  @override
  String get exchangeWhyDuplicate => 'ファイルに2回入っています。1つ目を使いました。';

  @override
  String get exchangeWhyDetails => '買い物は読み込みましたが、レシートの明細は合わないため入れていません。';

  @override
  String get exchangePreviewRefusedNotUpdated =>
      '家計簿の更新がまだ終わっていないため、このファイルはまだ読み込めません。何も保存していません。';

  @override
  String get exchangePreviewRefusedLines =>
      '読み取れない行があるため、このファイルは読み込めません。何も保存していません。';

  @override
  String get exchangePreviewRefusedAgain => 'このファイルは今は読み込めません。何も保存していません。';

  @override
  String get exchangePreviewRefused => 'このファイルはこの家計簿に読み込めません。何も保存していません。';

  @override
  String get exchangePreviewClose => '閉じる';

  @override
  String exchangeSetCategoriesAdded(int n, String names) {
    return '分類を$n件追加します：$names';
  }

  @override
  String exchangeSetCategoryDeleted(String name) {
    return '分類「$name」を削除します（ファイルで削除されていて、この家計簿では使われていません）。';
  }

  @override
  String exchangeSetCategoryDeletedTo(String name, String target) {
    return '分類「$name」を削除します（ファイルで削除されていて、この家計簿では使われていません）。ファイルのその分類の記録は「$target」に入ります。';
  }

  @override
  String exchangeSetDeleteKeptInUse(String name) {
    return '分類「$name」はファイルでは削除されていますが、この家計簿で使われているため残します。';
  }

  @override
  String exchangeSetDeleteKeptNoTarget(String name, String target) {
    return '分類「$name」はファイルでは削除されていますが、移し先の「$target」がこの家計簿にないため残します。';
  }

  @override
  String exchangeSetDeleteNotInBook(String name) {
    return '分類「$name」はファイルで削除されていますが、この家計簿にはありません。';
  }

  @override
  String exchangeSetDeleteKept(String name) {
    return '分類「$name」はファイルでは削除されていますが、この家計簿では残します。';
  }

  @override
  String exchangeSetRowsRefiled(int n) {
    return 'この家計簿にある記録$n件の分類が変わります。';
  }

  @override
  String exchangeSetBudgetsAdded(int n) {
    return '予算を$n件追加します';
  }

  @override
  String exchangeSetBudgetsReplaced(int n) {
    return '予算を$n件置き換えます';
  }

  @override
  String exchangeSetBudgetsRemoved(int n) {
    return '予算を$n件削除します';
  }

  @override
  String exchangeSetPaymentMethodsAdded(int n) {
    return '支払い方法を$n件追加します';
  }

  @override
  String exchangeSetFixedItemsAdded(int n) {
    return '固定費を$n件追加します';
  }

  @override
  String exchangeSetRulesAdded(int n) {
    return 'ルールを$n件追加します';
  }

  @override
  String exchangeRefusedTooLarge(String file) {
    return '「$file」は大きすぎるか複雑すぎるため、読み込めません。何も変更していません。';
  }

  @override
  String exchangeRefusedDamaged(String file) {
    return '「$file」は壊れているため、読み込めません。何も変更していません。';
  }

  @override
  String exchangeRefusedNewer(String file) {
    return '「$file」は新しいバージョンのアプリで作られたファイルです。アプリを更新してから読み込んでください。何も変更していません。';
  }

  @override
  String exchangeRefusedNotABook(String file) {
    return '「$file」はこのアプリの家計簿ファイルではありません。何も変更していません。';
  }

  @override
  String get exchangeExportTooLarge =>
      'この家計簿は大きすぎるため、1つのファイルに保存できません。何も保存していません。';

  @override
  String get exchangePreviewRefusedTooLarge =>
      'このファイルは大きすぎるか複雑すぎるため、読み込めません。何も保存していません。';

  @override
  String get exchangeBigTitle => '大きな家計簿です';

  @override
  String get exchangeBigBody => 'この家計簿は大きいため、このバージョンでは1つのファイルから読み戻せない場合があります。';

  @override
  String get exchangeExportAnyway => 'このまま書き出す';

  @override
  String get exchangeBigPeriodHint => '1年・半年・1か月ごとに、別のファイルに保存することもできます。';

  @override
  String get exchangeBigFileBody => 'このファイルは大きいため、このバージョンでは一度に読み戻せない場合があります。';

  @override
  String get exchangeExportPeriod => '期間を選んで書き出す…';

  @override
  String get exchangeChoosePeriod => 'どの期間を書き出しますか？';

  @override
  String exchangePeriodYear(String year) {
    return '$year年';
  }

  @override
  String exchangePeriodFirstHalf(String year) {
    return '$year年1〜6月';
  }

  @override
  String exchangePeriodSecondHalf(String year) {
    return '$year年7〜12月';
  }

  @override
  String exchangePeriodItem(String period, int n) {
    return '$period：$n件';
  }

  @override
  String get exchangeMonthTooLarge => 'この月は記録が多いため、このバージョンでは1つのファイルに書き出せません。';

  @override
  String get exchangeTooLargeForOneFile =>
      'このファイルは大きいため、一度に読み込めません。年ごとに書き出してから読み込んでください。';

  @override
  String get modelSwitchTitle => 'このiPhoneでAIモデルを使う';

  @override
  String modelSizeFree(String size, String free) {
    return 'モデル $size · この端末の空き $free';
  }

  @override
  String modelSizeFreeUnknown(String size) {
    return 'モデル $size · 空き容量は不明';
  }

  @override
  String get modelStateOn => 'オン · 読み込み済み';

  @override
  String modelStateLoading(String secs) {
    return 'オン · 読み込み中… $secs 秒';
  }

  @override
  String get modelStateOnNotLoaded => 'オン · まだ読み込んでいません';

  @override
  String get modelStateOff => 'オフ · ファイルは端末に残っています';

  @override
  String get modelStateMissing => 'まだこの端末にありません';

  @override
  String get modelOffNote =>
      'AIはオフです。スキャンは写真の文字を読み取り、足りない所は自分で入力します。チャットにはモデルが必要です。';

  @override
  String get modelMissingNote =>
      'モデルがなくても、スキャンは写真の文字を読み取り、足りない所は自分で入力します。チャットにはモデルが必要です。';

  @override
  String get modelGet => 'モデルを入れる';

  @override
  String get modelCheckAgain => 'もう一度確認';

  @override
  String get modelCheckAgainHint =>
      '「もう一度確認」は、モデルファイルがこの端末にあるかを確かめ直します。コピーした後などに使います。';

  @override
  String modelDeleteButton(String size) {
    return 'モデルファイルを削除（$size 空きます）';
  }

  @override
  String get modelDeleteTitle => 'モデルファイルを削除しますか？';

  @override
  String modelDeleteBody(String model, String size) {
    return 'この端末から次のものを削除します：\n• AIモデル（$model、$size）\n• そのチェックサムのファイル\n• 学習済み追加モデル（ある場合）\n• 保存したプロンプト状態\n\nレシート、その写真、家計簿はそのまま残ります。\n\nAIをまた使うには、モデル（$size）をもう一度入れる必要があります：Macからケーブルでコピーするか、「ファイルからモデルを読み込む」を使います。';
  }

  @override
  String get modelDeleteConfirm => 'モデルファイルを削除';

  @override
  String modelDeleted(String size) {
    return 'モデルファイルを削除しました。$size 空きました。';
  }

  @override
  String modelAdapterButton(String size) {
    return '学習済み追加モデルを削除（$size）';
  }

  @override
  String get modelAdapterTitle => '学習済み追加モデルを削除しますか？';

  @override
  String modelAdapterBody(String size) {
    return 'adapter.gguf（$size）をこの端末から削除します。基本のモデルは残り、そのままレシートを読み取ります。次の読み込みではモデルファイルをもう一度確認します（一度だけ少し時間がかかります）。\n\n追加モデルを戻すには、Macからケーブルでコピーします。';
  }

  @override
  String get modelAdapterConfirm => '削除';

  @override
  String get modelAdapterRemoved => '学習済み追加モデルを削除しました。';

  @override
  String get modelGetTitle => 'モデルを入れる';

  @override
  String modelGetIntro(String file, String size) {
    return 'AIモデルは1つのファイルです：$file（$size）。この端末の中だけで使い、どこにも送りません。';
  }

  @override
  String get modelCableTitle => 'Macからケーブルで（今はこの方法）';

  @override
  String get modelCableBody =>
      '今はモデルをMacからケーブルでコピーします：このiPhoneをつなぎ、アプリを一度開いてから、Macで tools/push-model.sh を実行します。そのあと「もう一度確認」を押してください。';

  @override
  String get modelFilesTitle => '「ファイル」から読み込む';

  @override
  String get modelFilesBody =>
      'モデルのファイルがこのiPhoneの「ファイル」アプリにあれば、読み込めます。コピーの間は、一時的に端末に2つ分あります。';

  @override
  String get modelImport => 'ファイルからモデルを読み込む';

  @override
  String modelImportProgress(String done, String total) {
    return 'コピー中… $done / $total';
  }

  @override
  String get modelImportCancel => '中止';

  @override
  String get modelImportDone => 'モデルを読み込み、確認しました。今、読み込んでいます。';

  @override
  String get modelImportNotGguf => 'これはモデルのファイル（GGUF）ではありません。何もコピーしていません。';

  @override
  String get modelImportWrong => 'このアプリが使うモデルではありません（チェックサムが違います）。コピーは削除しました。';

  @override
  String get modelImportNoSpace =>
      'コピーの途中で端末の空き容量がなくなりました。途中までのコピーは削除しました。ほかは何も変わっていません。';

  @override
  String modelImportFailed(String detail) {
    return '読み込みに失敗しました：$detail';
  }

  @override
  String get modelImportCancelled => '読み込みを中止しました。途中までのコピーは削除しました。';

  @override
  String get spaceTightTitle => '空き容量が少なめです';

  @override
  String spaceTightBody(String free, String need, String left) {
    return '空きは $free です。モデルには $need 必要なので、残りは約 $left になります。空きがほとんどないと端末が遅くなることがあります。';
  }

  @override
  String get spaceContinue => '続ける';

  @override
  String get spaceNotNow => '今はしない';

  @override
  String get spaceShortTitle => '空き容量が足りません';

  @override
  String spaceShortBody(String free, String need, String toFree) {
    return '空きは $free、モデルには $need 必要です。少なくとも $toFree 空けてから（設定 › 一般 › iPhoneストレージ）、もう一度お試しください。';
  }

  @override
  String get modelDeviceTooSmall =>
      'AIでの読み取りには、メモリが6GB以上のiPhoneが必要です。入力は手動でできます。';

  @override
  String get modelLoadFailed => 'このiPhoneではAIモデルを起動できませんでした。入力は手動でできます。';

  @override
  String get modelTryAgain => 'もう一度試す';

  @override
  String get scanNoAiOff => 'AIはオフです。写真の文字は読み取ります。足りない所は入力してください。';

  @override
  String get scanNoAiMissing => 'モデルはまだこの端末にありません。写真の文字は読み取ります。足りない所は入力してください。';

  @override
  String get scanStageNoAi => '入力してください';

  @override
  String get reviewNoAi => '日付と登録番号は見つかった場合だけ入っています。残りを入力してください。';

  @override
  String get chatNeedsModel => 'チャットにはAIモデルが必要です。オフになっているか、まだこの端末にありません。';

  @override
  String get chatOpenModelSettings => 'AIモデルの設定';

  @override
  String get scanDelete => '削除';

  @override
  String get scanDeleteTitle => 'このスキャンを削除しますか？';

  @override
  String get scanDeleteBody => '写真、そこから読み取った文字、結果をこの端末から削除します。写真の削除は元に戻せません。';

  @override
  String scanDeleteLinked(String store, String amount, String date) {
    return '家計簿に保存済みです：$store $amount（$date）。';
  }

  @override
  String get scanDeleteAlsoRow => '家計簿からも削除する';

  @override
  String get scanDeleteAlsoRowNote => '家計簿の削除は直後なら元に戻せます。';

  @override
  String get scanDeleted => 'スキャンを削除しました。';

  @override
  String get scanDeletedWithRow => 'スキャンを削除し、家計簿からも削除しました。';

  @override
  String get scanDeleteBusy => 'このレシートはまだ処理中です。';

  @override
  String get scanUndoneRow => '家計簿の記録を元に戻しました。写真は削除されたままです。';

  @override
  String get bookEditDeleteTitle => 'この記録を削除しますか？';

  @override
  String get bookEditDeleteBody => '家計簿から削除します。直後なら元に戻せます。';

  @override
  String get scanStageTooLong => '長すぎます・確認してください';

  @override
  String get reviewTooLong => 'レシートが長すぎて全部は読めませんでした。確認して入力してください。';

  @override
  String nameCategory(String id) {
    String _temp0 = intl.Intl.selectLogic(id, {
      'food': '食費',
      'treats': '嗜好品',
      'dining_out': '外食費',
      'daily_goods': '日用雑貨',
      'hobbies': '趣味娯楽',
      'beauty': '美容理容',
      'clothing': '被服費',
      'leisure': 'レジャー',
      'medical': '医療費',
      'social': '交際費',
      'transport': '交通費',
      'children': '子供',
      'fixed_costs': '固定費',
      'housing': '住居費',
      'utilities': '光熱費',
      'communication': '通信費',
      'insurance': '保険',
      'taxes_pension': '税金・年金',
      'other': 'その他',
    });
    return '$_temp0';
  }

  @override
  String namePayment(String id) {
    String _temp0 = intl.Intl.selectLogic(id, {
      'cash': '現金',
      'card': 'クレジットカード',
      'qr': 'QR決済',
      'emoney': '電子マネー',
      'other': 'その他',
    });
    return '$_temp0';
  }

  @override
  String nameItemType(String type) {
    String _temp0 = intl.Intl.selectLogic(type, {
      'non_alcoholic': 'ノンアルコール飲料',
      'cooking_alcohol': '料理用の酒類',
      'alcohol': '酒類',
      'tobacco': 'たばこ',
      'medicine': '医薬品',
      'baby': 'ベビー用品',
      'coffee': 'コーヒー',
      'sweets_snacks': '菓子・スナック',
      'other': '$type',
    });
    return '$_temp0';
  }

  @override
  String nameShopType(String type) {
    String _temp0 = intl.Intl.selectLogic(type, {
      'children_shop': '子供用品店',
      'convenience': 'コンビニ',
      'restaurant_cafe': '飲食店・カフェ',
      'bakery': 'パン屋・ドーナツ',
      'fuel_station': 'ガソリンスタンド',
      'parking': '駐車場',
      'taxi': 'タクシー',
      'rail_bus_air': '鉄道・バス',
      'toll_road': '有料道路',
      'post_office': '郵便局',
      'bookshop': '書店',
      'hundred_yen': '100円ショップ',
      'home_center': 'ホームセンター',
      'electronics': '家電量販店',
      'stationery': '文具店',
      'clothing': '衣料品店',
      'leisure': 'レジャー施設',
      'hobby_venue': '娯楽施設',
      'hotel': 'ホテル・旅館',
      'personal_care': '病院・薬局・整体',
      'beauty_salon': '美容院・理容',
      'government_fee': '役所・手数料',
      'drugstore': 'ドラッグストア',
      'supermarket': 'スーパー',
      'department_store': '百貨店・量販店',
      'car_bicycle_shop': '車・自転車',
      'liquor_shop': '酒店',
      'food_shop': '食料品店',
      'sweets_gift': '菓子・土産',
      'other': '$type',
    });
    return '$_temp0';
  }

  @override
  String ruleCondItemWord(String word) {
    return '品名に「$word」';
  }

  @override
  String ruleCondItemType(String type) {
    return '品目「$type」';
  }

  @override
  String ruleCondShop(String shop) {
    return '店「$shop」';
  }

  @override
  String ruleCondShopType(String type) {
    return '店の種類「$type」';
  }

  @override
  String ruleCondTaxRate(String rate) {
    return '税率$rate%';
  }

  @override
  String ruleCondAmountRange(String min, String max) {
    return '合計$min〜$max';
  }

  @override
  String ruleCondAmountMin(String min) {
    return '合計$min以上';
  }

  @override
  String ruleCondAmountMax(String max) {
    return '合計$max以下';
  }

  @override
  String get ruleCondJoin => '・';

  @override
  String get ruleScopeFromNow => '今後';

  @override
  String ruleScopeFrom(String date) {
    return '$date以降';
  }

  @override
  String ruleScopeWithPast(String scope) {
    return '$scope・過去の分も';
  }

  @override
  String ruleSentence(String conditions, String category, String scope) {
    return '$conditions → $category（$scope）';
  }

  @override
  String get onboardingSkip => 'スキップ';

  @override
  String get onboardingNext => '次へ';

  @override
  String get onboardingStart => 'はじめる';

  @override
  String onboardingStep(int n, int total) {
    return '$n / $total';
  }

  @override
  String get onboardingWelcomeLine => 'レシートを撮るだけの家計簿';

  @override
  String get onboardingStaysTitle => 'すべてこのiPhoneの中に';

  @override
  String onboardingStaysBody(String app) {
    return 'レシート・写真・家計簿は、このiPhoneの中だけに保存されます。$appはどこにも送らず、アカウントもありません。';
  }

  @override
  String get onboardingModelTitle => 'レシートを自動で記入';

  @override
  String get onboardingModelBody =>
      '写真からお店・品目・合計を読み取って、代わりに記入します。このiPhoneの中だけで行います。';

  @override
  String get onboardingModelOptional =>
      'これは任意です。なくても写真の文字は読み取るので、足りない所だけ入力します。';

  @override
  String onboardingModelSize(String size) {
    return 'サイズ：$size';
  }

  @override
  String get onboardingModelReady => 'このiPhoneで使えます。';

  @override
  String get onboardingModelLater => 'あとで設定から入れることもできます。';

  @override
  String get onboardingModelSettings => 'モデルの設定を開く';

  @override
  String get onboardingModelImport => 'ファイルから読み込む';

  @override
  String get onboardingDownload => 'ダウンロード';

  @override
  String onboardingDownloadWifi(String size) {
    return 'Wi-Fiでどうぞ：ダウンロードは$sizeです。';
  }

  @override
  String get onboardingDownloadNotAvailable =>
      'このビルドではダウンロードできません。代わりに「ファイル」から読み込めます。';

  @override
  String get onboardingDownloadNoSpace => 'このiPhoneの空き容量がモデルには足りません。';

  @override
  String onboardingDownloadFailed(String detail) {
    return 'ダウンロードが止まりました：$detail';
  }

  @override
  String onboardingDownloadProgress(String done, String total) {
    return '$done / $total';
  }

  @override
  String get onboardingPause => '一時停止';

  @override
  String get onboardingResume => '再開';

  @override
  String get onboardingCancel => 'キャンセル';

  @override
  String get aboutTitle => 'このアプリについて';

  @override
  String get aboutIntro => 'はじめての案内';

  @override
  String get aboutIntroSubtitle => '最初の画面をもう一度見る';

  @override
  String get aboutLicenses => 'ライセンス';

  @override
  String get aboutLicensesSubtitle => 'オープンソースソフトウェアとAIモデル';

  @override
  String get modelBundledTitle => 'AIモデル（アプリに内蔵）';

  @override
  String modelBundledIncluded(String size) {
    return 'アプリに含まれています · $size';
  }

  @override
  String get modelBundledMissing => 'アプリに含まれるAIモデルが見つかりません。アプリを入れ直すと元に戻ります。';

  @override
  String modelDeleteBodyStore(String model, String size) {
    return 'この端末から次を削除します：\n• AIモデル（$model、$size）\n• そのチェックサムファイル\n• 保存したプロンプトの状態\n\nレシート・写真・家計簿は残ります。\n\nAIをまた使うには、「ファイルからモデルを読み込む」でモデル（$size）をもう一度読み込みます。';
  }

  @override
  String get packsTitle => 'AIモデル';

  @override
  String packsNotDownloaded(String size) {
    return 'AIで読み取るには、AIモデル（$size）をダウンロードします。Wi-Fiでのダウンロードをおすすめします。その間も手入力、家計簿、集計、書き出しは使えます。';
  }

  @override
  String get packsDownload => 'ダウンロード';

  @override
  String get packsDownloadingStarting => 'AIモデルをダウンロードしています…';

  @override
  String get packsPaused => 'ダウンロードは一時停止中です。通信できるようになると、iOSが続きを行います。';

  @override
  String get packsVerifying => 'AIモデルを確認しています…';

  @override
  String get packsFailed => 'AIモデルをダウンロードできませんでした。';

  @override
  String get packsVerifyFailed =>
      'ダウンロードしたAIモデルが正しくありません。削除してもう一度ダウンロードしてください。';

  @override
  String get packsTryAgain => 'もう一度試す';

  @override
  String get packsDeleteAndRetry => '削除して再ダウンロード';

  @override
  String packsErrorDetail(String error) {
    return '詳細: $error';
  }

  @override
  String get packsReady => 'AIでの読み取りが使えるようになりました。';

  @override
  String get packsReadyOk => 'OK';

  @override
  String packsSaved(String size) {
    return 'このiPhoneに保存済み · $size';
  }

  @override
  String get packsDelete => 'AIモデルを削除';

  @override
  String packsDeleteBody(String size) {
    return '$sizeが空きます。もう一度使うにはダウンロード（$size）が必要です。';
  }

  @override
  String get packsDeleted => 'AIモデルを削除しました。';

  @override
  String get packsAfterSubscribe => 'AIモデルは購読後にダウンロードできます。';

  @override
  String get packsNotify => 'ダウンロードが終わったら通知する';

  @override
  String get packsNotifySubtitle => 'オンにしない限りオフです。オンにするとiOSが通知の許可を確認します。';

  @override
  String get packsNotifyDenied => 'iOSの「設定」アプリで、このアプリの通知がオフになっています。';

  @override
  String get packsDiagTitle => 'パック診断';

  @override
  String get packsDiagCopy => '診断をコピー';

  @override
  String get packsDiagCopied => '診断をコピーしました。';

  @override
  String packsBeforeSubscribe(String size) {
    return 'AIでレシートを読み取るには、購読後にAIモデル（約$size、Wi-Fi推奨）をダウンロードします。手入力はダウンロードなしで使えます。';
  }

  @override
  String get packsNoNetwork => 'インターネットに接続できません。Wi-Fiなどに接続してから、もう一度お試しください。';

  @override
  String get packsInterrupted => 'ダウンロードが途中で止まりました。もう一度お試しください。';

  @override
  String packsNoSpace(String need, String free, String more) {
    return '空き容量が足りません。AIモデルには約$needの空きが必要で、いまの空きは$freeです。あと約$moreを空けてから、もう一度お試しください。';
  }

  @override
  String get packsNoSpaceSystem =>
      'AIモデルを保存する空き容量が足りません。このiPhoneの空きを増やしてから、もう一度お試しください。';

  @override
  String get packsUnavailable =>
      'このバージョンのアプリでは、AIモデルを利用できません。アプリを最新版に更新してください。';

  @override
  String get packsCancelled => 'ダウンロードはキャンセルされました。';

  @override
  String packsUsage(String size) {
    return 'このiPhone上のAIモデルのファイル: $size';
  }

  @override
  String packsProgressSize(String done) {
    return '$done ダウンロード済み';
  }

  @override
  String get packsKeepOpen =>
      'ダウンロードが終わるまで、アプリを開いたままにしてください。途中でアプリを離れると、最初からやり直しになることがあります。';

  @override
  String get packsRestarting => '最初からもう一度ダウンロードしています…';

  @override
  String get packsUnfinished => 'ダウンロードが完了していません。';

  @override
  String get receiptDrawnLabel => '写真ではなく、読み取った文字から描いた図です';

  @override
  String get receiptViewText => '読み取った文字';

  @override
  String get receiptViewPhoto => '写真';

  @override
  String get receiptLegendPrice => '金額';

  @override
  String get receiptLegendName => '品名';

  @override
  String get receiptLegendMarked => '要確認';

  @override
  String get receiptLegendRemoved => '削除した品目';

  @override
  String get receiptLabelTotal => '合計';

  @override
  String get receiptLabelDate => '日付';

  @override
  String get receiptLabelShop => '店名';

  @override
  String receiptTappedLine(int n, String text) {
    return '$n行目: $text';
  }

  @override
  String get receiptTapHint => '行をタップすると全文を表示し、その品目へ移動します。';

  @override
  String get receiptNoLines => 'このレシートからは文字を読み取れませんでした。';

  @override
  String get receiptDeletePhoto => '写真を削除';

  @override
  String get receiptDeletePhotoTitle => 'この写真を削除しますか？';

  @override
  String get receiptDeletePhotoBody =>
      '写真をこの端末から削除します。読み取った文字・読み取り結果・家計簿の記録は残り、レシートは読み取った文字から描いた図で表示されます。元に戻せません。';

  @override
  String get receiptPhotoDeleted => '写真を削除しました。レシートは読み取った文字から表示します。';

  @override
  String get receiptTitle => 'レシート';

  @override
  String get receiptPanelShow => 'レシートを表示';

  @override
  String get receiptPanelHide => 'レシートを閉じる';

  @override
  String get errReasonPhotoGone => '写真がこの端末に残っていないため、読み取れません。もう一度撮るか選んでください。';

  @override
  String get recordTapToChange => '行をタップして修正';

  @override
  String get recordNothingToCheck => '確認する所はありません';

  @override
  String get recordBannerDate => '日付を確認してください';

  @override
  String get recordBannerTotal => '合計を確認してください';

  @override
  String get recordBannerShop => '店名を確認してください';

  @override
  String recordBannerItems(int count) {
    return '$count件の品目を確認してください';
  }

  @override
  String get recordBannerItemsAll => '品目を確認してください';

  @override
  String get recordBannerRegistration => '登録番号を確認してください';

  @override
  String get recordCheckDate => '日付を確認';

  @override
  String get recordCheckTotal => '合計を確認';

  @override
  String get recordCheckShop => '店名を確認';

  @override
  String recordCheckItem(String name) {
    return '$nameを確認';
  }

  @override
  String get recordCheckItems => '品目を確認';

  @override
  String get recordCheckRegistration => '登録番号を確認';

  @override
  String get recordFillIn => '日付と登録番号は、見つかった所だけ入っています。店名と合計を入力してください。';

  @override
  String get recordFillShop => '店名を入力';

  @override
  String get recordChecked => '確認したこと';

  @override
  String get checkOkSchemaValid => 'レシートを決まった形で読み取りました。';

  @override
  String get checkOkItemsSumToSubtotals => '品目の金額が小計・合計と合います。';

  @override
  String get checkOkTaxConsistent => '消費税額が8%・10%の税率と合います。';

  @override
  String get checkOkPartsSumToTotal => '小計・消費税・値引きを足すと合計になります。';

  @override
  String get checkOkDatePlausible => '日付は未来でも古すぎもしません。';

  @override
  String get checkOkRegistrationFormat => '登録番号は「T＋13桁」の形か、印字されていません。';

  @override
  String get checkOkItemsPlausible => '品目は品目として読めています。';

  @override
  String get checkOkValuesPrinted => '合計・小計・消費税・値引きはレシートに印字されています。';

  @override
  String get checkOkAdjustmentsValid => '値引きや調整の内容は自然です。';

  @override
  String get checkOkTaxNullAllowed => '印字された消費税額はすべて読み取りました。';

  @override
  String get checkOkNoReviewReason => '税の表示はふつうの形です。';

  @override
  String get checkOkValuesOnLines => '合計と税額は、それぞれの行に見つかりました。';

  @override
  String checkOkOther(String name) {
    return '確認項目に合いました（$name）。';
  }

  @override
  String recordSumHolds(String sum) {
    return '品目の合計 $sum は印字と合います。';
  }

  @override
  String recordSumOff(String sum, String target) {
    return '品目の合計 $sum が、レシートの $target と合いません。';
  }

  @override
  String get recordNotFoundMark => 'レシートに見つかりません';

  @override
  String get recordTotal => '合計';

  @override
  String get recordShopEnter => '店名：タップして入力';

  @override
  String get recordTotalEnter => '合計：タップして入力';

  @override
  String get recordDateEnter => '日付：タップして入力';

  @override
  String recordSplitChip(int count) {
    return '$countつの費目に分割';
  }

  @override
  String recordSplitSaved(int count) {
    return '費目ごとに$count件の記録として保存します';
  }

  @override
  String get recordUnmatched => '品目に対応なし';

  @override
  String recordUnmatchedNote(String category) {
    return '$categoryに含めています';
  }

  @override
  String get recordMore => 'その他';

  @override
  String get recordClose => '閉じる';

  @override
  String get recordDiscardScan => 'このスキャンを破棄';

  @override
  String get recordRetakePhoto => '撮り直す';

  @override
  String get recordRegistration => '登録番号';

  @override
  String get recordTaxNone => '税の行は読み取れませんでした。';

  @override
  String get recordWholeReceipt => '全体を見る';

  @override
  String get recordDate => '日付';

  @override
  String recordItemOf(int count, int n) {
    return '品目 $n/$count';
  }

  @override
  String get recordPrevious => '前の確認';

  @override
  String get recordNext => '次の確認';

  @override
  String get recordPrice => '金額（円）';

  @override
  String get recordCalendar => 'カレンダー';

  @override
  String get recordOtherDate => '別の日付';

  @override
  String get recordDateQuestion => '買った日はどれですか？';

  @override
  String recordDatePrinted(String text) {
    return '「$text」と印字';
  }

  @override
  String get recordDateOtherReading => 'もう一方の読み取り';

  @override
  String get recordDateNow => '今の入力';

  @override
  String recordChoiceFixes(String amount, int count, String target) {
    return '$amount：これで$count品目の合計が $target になります';
  }

  @override
  String recordChoiceOver(String amount, String diff) {
    return '$amount：読み取りのまま。品目の合計が $diff 多くなります';
  }

  @override
  String recordChoiceUnder(String amount, String diff) {
    return '$amount：読み取りのまま。品目の合計が $diff 少なくなります';
  }

  @override
  String recordChoiceRemove(String target) {
    return 'この品目を外す：品目の合計が $target になります';
  }

  @override
  String get recordOrTypeIt => 'または入力：';

  @override
  String get recordEntryActions => '記録';

  @override
  String get recordRateNone => 'なし';

  @override
  String recordCheckedOthers(int count) {
    return 'ほか$count項目は確認済み ✓';
  }

  @override
  String get checkLineItems => '品目の合計が合っています';

  @override
  String get checkLineItemsNo => '品目の合計が合っていません';

  @override
  String get checkLineTax => '消費税が合っています';

  @override
  String get checkLineTaxNo => '消費税が税率と合いません';

  @override
  String get checkLineTotal => '合計が合っています';

  @override
  String get checkLineTotalNo => '合計が合っていません';

  @override
  String get checkLineDate => '日付が読み取れました';

  @override
  String get checkLineDateNo => '日付を確認してください';

  @override
  String get checkLineRegistration => '登録番号を読み取りました';

  @override
  String get checkLineRegistrationNo => '登録番号の形が違います';

  @override
  String get checkLinePricesOnLines => 'すべての価格が品名と同じ行にあります';

  @override
  String checkLinePricesSome(int n, int total) {
    return '$total件中$n件の価格が品名と同じ行にあります';
  }

  @override
  String get checkLineReaderAgrees => '2回目の読み取りと一致しました';

  @override
  String checkLineReaderDiffers(int n) {
    return '2回目の読み取りで$nか所が違いました';
  }

  @override
  String checkLineDates(int n) {
    return '日付が$nつ印字されています。購入日を使いました';
  }

  @override
  String get resultTitle => 'レシート';

  @override
  String get resultShop => '店名';

  @override
  String get resultDate => '日付';

  @override
  String get resultTotal => '合計';

  @override
  String get resultItems => '品目';

  @override
  String get resultNoItems => '品目は読み取れませんでした。';

  @override
  String get resultAdjustments => '値引き・調整';

  @override
  String get resultNotRead => '読み取れず';

  @override
  String get resultLooksGood => '問題なさそうです';

  @override
  String get resultLooksGoodBody => 'このレシートの金額は整合しています。';

  @override
  String get resultPleaseCheck => '確認してください';

  @override
  String get resultPleaseCheckBody => 'このレシートには確認が必要な点があります:';

  @override
  String get resultCouldNotRead => 'このレシートは読み取れませんでした。';

  @override
  String get resultCorrect => '修正して保存';

  @override
  String get resultSaveAsIs => 'このまま保存';

  @override
  String get resultDeveloper => '開発者向け情報';

  @override
  String get resultRawJson => '結果JSON';

  @override
  String resultBeforeBookStart(String date) {
    return 'この日付は家計簿の開始日（$date）より前のため、集計には含まれません。';
  }

  @override
  String get resultCheckSchemaValid => 'レシートを決まった形で読み取れませんでした。';

  @override
  String get resultCheckItemsSumToSubtotals => '品目の金額が小計・合計と合いません。';

  @override
  String get resultCheckTaxConsistent => '消費税額が8%・10%の税率と合いません。';

  @override
  String get resultCheckPartsSumToTotal => '小計・消費税・値引きを足しても合計になりません。';

  @override
  String get resultCheckDatePlausible => '日付が不自然です（未来の日付、または古すぎる日付）。';

  @override
  String get resultCheckRegistrationFormat => '登録番号が「T＋13桁」の形ではありません。';

  @override
  String get resultCheckItemsPlausible =>
      '品目が不自然です（品目がない、または数量の行を品目として読んでいます）。';

  @override
  String get resultCheckValuesPrinted => '合計・小計・消費税・値引きの一部がレシートに見当たりません。';

  @override
  String get resultCheckAdjustmentsValid => '値引きや調整の内容が不自然です。';

  @override
  String get resultCheckTaxNullAllowed => 'レシートに印字された消費税額が読み取れていません。';

  @override
  String get resultCheckNoReviewReason => 'このレシートは税の表示が特殊なため、目で確認が必要です。';

  @override
  String get resultCheckValuesOnLines => '合計や税額がレシートの該当する行に見つかりません。';

  @override
  String resultCheckOther(String name) {
    return '確認項目に合いませんでした（$name）。';
  }

  @override
  String get resultReviewNonTaxable => '非課税の品目が含まれています。';

  @override
  String get resultReviewMixed => '税込と税抜の価格が混在しています。';

  @override
  String get resultReasonInvalidJson => '読み取り結果を解釈できませんでした。';

  @override
  String get resultReasonNotAnObject => '読み取り結果がレシートの形ではありませんでした。';

  @override
  String get resultReasonDateFlagged => '日付を確実に読み取れませんでした。';

  @override
  String get resultHistoryNote =>
      '以前に読み取ったレシートです。読み取った時のまま表示しています。ここでは読み取り直しや保存はしません。';

  @override
  String get resultSaved => '家計簿に保存済み';

  @override
  String get resultSavedBody => 'このレシートは保存済みです。変更するときは家計簿から開いてください。';

  @override
  String get reviewTitle => '確認';

  @override
  String get reviewLooksRight => '問題なさそうです';

  @override
  String reviewPleaseCheck(String what) {
    return '確認してください：$what';
  }

  @override
  String get reviewTotalMissing => '合計金額が読み取れませんでした。';

  @override
  String get reviewDateMissing => '日付が読み取れませんでした。';

  @override
  String get reviewShopMissing => '店名が読み取れませんでした。';

  @override
  String get reviewDetails => '詳細';

  @override
  String get reviewTax => '税';

  @override
  String reviewTaxOnly(String rate, String tax) {
    return '$rate%　税 $tax';
  }

  @override
  String reviewTaxLine(String rate, String subtotal, String tax) {
    return '$rate%：$subtotal（税 $tax）';
  }

  @override
  String get reviewRetake => '撮り直す';

  @override
  String get reviewNotSavedTitle => '保存しませんでした';

  @override
  String get reviewNotSavedBody => '家計簿には追加されていません。';

  @override
  String get notReceiptTitle => 'レシートではないようです';

  @override
  String notReceiptBody(String why) {
    return '読み取りませんでした：$why。撮り直すか、手入力してください。';
  }

  @override
  String get notReceiptTooFewLines => '文字がほとんど見つかりません';

  @override
  String get notReceiptNoAmount => '金額が見つかりません';

  @override
  String get notReceiptNoTotal => '合計が見つかりません';

  @override
  String get notReceiptManual => '手入力する';

  @override
  String get notReceiptNoBook => '家計簿が開いていません。';

  @override
  String get reviewSplitTitle => 'カテゴリ別に分割';

  @override
  String get reviewSplitNote => 'カテゴリごとに1行ずつ保存します。いちばん大きい部分がメインのカテゴリです。';

  @override
  String get reviewItemCategory => 'この品目のカテゴリ';

  @override
  String get reviewSuggested => 'おすすめ';

  @override
  String reviewSplitUnallocated(String amount, String category) {
    return '$amount は品目に対応せず、$categoryに含めています';
  }

  @override
  String get reviewSplitRefused => 'このレシートはカテゴリ別に分割できないため、メインのカテゴリで1行として保存します。';

  @override
  String reviewRuleOffer(String item, String category) {
    return '「$item」をいつも$categoryにしますか？';
  }

  @override
  String get reviewRuleTitle => '次回から';

  @override
  String reviewRuleOnlyAt(String shop) {
    return '$shopでだけ';
  }

  @override
  String reviewRulePast(int count) {
    return '過去の買い物も変更する（$count件）';
  }

  @override
  String get reviewRulePastHint => 'オフ：新しいレシートだけに適用します。';

  @override
  String get reviewRulePastNone => '過去の購入は変わりません。';

  @override
  String reviewRuleProblem(String problem) {
    return 'このルールは追加できません：$problem';
  }

  @override
  String get reviewRuleNeedsCategory => 'このカテゴリは家計簿にありません';

  @override
  String get reviewRuleConfirm => '確定';

  @override
  String reviewRuleSaved(String item, String category) {
    return 'これから「$item」は$categoryになります。';
  }

  @override
  String reviewRuleSavedPast(int count) {
    return 'ルールを追加し、過去の$count件を変更しました。';
  }

  @override
  String reviewRuleFailed(String error) {
    return 'ルールは追加されませんでした：$error';
  }

  @override
  String reviewSplitRateAssumed(String item, int rate) {
    return '$item: 税率の記載なし。このレシート唯一の税率 $rate% とみなしました';
  }

  @override
  String reviewSplitRateUnknown(String items) {
    return '$items は税率を読み取れなかったため、金額で按分しました';
  }

  @override
  String get reviewDateWeekday => '印字された曜日がこの日付と合いません。';

  @override
  String get reviewDateAfterScan => 'この日付は写真を撮った日より後です。';

  @override
  String reviewDateTooOld(int days) {
    return 'この日付は写真より$days日以上前です。';
  }

  @override
  String get reviewDateEngines => '読み取りが2通りあります：日付が違います。';

  @override
  String get reviewDateAmbiguous => '日付が複数の読み方にとれます。';

  @override
  String get reviewDateConflict => 'レシートに違う日付があります。';

  @override
  String get reviewDateNone => 'レシートに日付が見つかりませんでした。';

  @override
  String get reviewDateNoYear => 'レシートに年が印字されていません。';

  @override
  String reviewUseDate(String date) {
    return '$date にする';
  }

  @override
  String get reviewSuspectQtyToken => '価格ではなく数量の印のようです。';

  @override
  String get reviewSuspectAltQuantity => '読み取りが2通りあります：ここは価格ではなく数量の印かもしれません。';

  @override
  String get reviewSuspectAltDifferent => '読み取りが2通りあります：ここの数字が違います。';

  @override
  String get reviewSuspectNoPriceFormat => 'ほかの価格と違い、¥やカンマなしで印字されています。';

  @override
  String reviewSuspectReused(int printed, int used) {
    return 'この価格は$printed回しか印字されていないのに、$used回使われています。';
  }

  @override
  String get reviewSuspectNotPrinted => 'レシートに見つかりません。';

  @override
  String get reviewSuspectSummaryLine => '商品ではなく、小計・合計・税・値引き・支払いの行のようです。';

  @override
  String get reviewSuspectFixesSum => 'これを除くと、商品の合計が印字の金額と合います。';

  @override
  String reviewSuspectOther(String code) {
    return 'チェックで印が付きました（$code）。';
  }

  @override
  String reviewRemoveMarked(int count) {
    return '印の付いた$count件を外す…';
  }

  @override
  String get reviewRemoveMarkedTitle => 'これらの商品を外しますか？';

  @override
  String get reviewRemoveMarkedBody => '合計は印字のままです。元に戻せます。';

  @override
  String reviewRemoveMarkedSum(String before, String after) {
    return '商品の合計 $before → $after';
  }

  @override
  String reviewRemoveMarkedTotal(String amount) {
    return '印字の合計：$amount';
  }

  @override
  String reviewRemoveMarkedSubtotal(String amount) {
    return '印字の小計：$amount';
  }

  @override
  String reviewRemoveMarkedConfirm(int count) {
    return '$count件を外す';
  }

  @override
  String reviewItemsRemoved(int count) {
    return '$count件を外しました。';
  }

  @override
  String get reviewItemsUndo => '元に戻す';

  @override
  String get reviewShowOnReceipt => 'レシートで見る';

  @override
  String get reviewSourceTitle => 'この商品を読み取った場所';

  @override
  String get reviewSourcePrice => '価格';

  @override
  String get reviewSourceName => '名前';

  @override
  String get reviewSourceNoPhoto => '写真はこの端末に残していません。読み取った行：';

  @override
  String reviewSourceLine(String label, String text) {
    return '$label：$text';
  }

  @override
  String get reviewSourceClose => '閉じる';

  @override
  String get reviewItemDelete => 'この商品を外す';

  @override
  String ruleLeftAsFiled(int count) {
    return 'ご自身で分類した$count件の買い物は、そのままにしました。';
  }

  @override
  String ruleLeftImported(int count) {
    return '読み込んだ$count件の買い物は、そのままにしました。';
  }

  @override
  String ruleLeftMigrated(int count) {
    return '家計簿の更新前からの$count件の買い物は、そのままにしました。';
  }

  @override
  String ruleLeftOther(int count) {
    return 'ほかの$count件の買い物は、そのままにしました。';
  }

  @override
  String ruleStaysUser(int count) {
    return 'ご自身で分類した$count件の買い物はそのままです。';
  }

  @override
  String ruleStaysImported(int count) {
    return '読み込んだ$count件の買い物はそのままです。';
  }

  @override
  String ruleStaysMigrated(int count) {
    return '家計簿の更新前からの$count件の買い物はそのままです。';
  }

  @override
  String ruleStaysSplit(int count) {
    return '分類ごとに分けた$count枚のレシートはそのままです。';
  }

  @override
  String ruleLeftSplit(int count) {
    return '分類ごとに分けた$count枚のレシートは、そのままにしました。';
  }

  @override
  String get scanTitle => 'レシートを読み取る';

  @override
  String get scanChoosePhotos => '写真を選ぶ';

  @override
  String get scanTakePhoto => '写真を撮る';

  @override
  String get scanTakeAnotherTitle => 'もう1枚撮りますか？';

  @override
  String scanTakeAnotherBody(int count) {
    return '$count枚撮りました。続けて撮るか、読み取りを始めてください。';
  }

  @override
  String get scanTakeAnotherYes => 'もう1枚撮る';

  @override
  String get scanTakeAnotherNo => '読み取りを始める';

  @override
  String get scanStageQueued => '待機中';

  @override
  String get scanStagePreparing => '準備中';

  @override
  String get scanStageReading => '文字認識 (1/3)';

  @override
  String get scanStageUnderstanding => '読み取り (2/3)';

  @override
  String get scanStageChecking => '確認 (3/3)';

  @override
  String get scanStageAccept => '問題なさそうです';

  @override
  String get scanStageAsk => '確認してください';

  @override
  String get scanStageError => '読み取れませんでした';

  @override
  String get scanStageCancelled => '中止しました';

  @override
  String scanElapsed(String seconds) {
    return '$seconds秒';
  }

  @override
  String get scanCancel => '中止';

  @override
  String scanProgress(int done, int total) {
    return '$total件中$done件目';
  }

  @override
  String get scanNotReadyOcr => '文字の読み取りが使えません。';

  @override
  String get scanNotReadyCore => 'レシートの読み取り機能が使えません。';

  @override
  String get scanModelMissing => 'モデルファイルがありません。設定をご覧ください。';

  @override
  String scanModelFailed(String detail) {
    return 'モデルを読み込めませんでした: $detail';
  }

  @override
  String scanPickFailed(String detail) {
    return '写真を開けませんでした: $detail';
  }

  @override
  String get scanEmpty => 'まだレシートがありません。レシートを撮影するか、撮影済みの写真を選んでください。';

  @override
  String get scanResults => 'レシート';

  @override
  String get scanUnknownShop => '店名不明';

  @override
  String get scanOpen => '開く';

  @override
  String get scanModelLoading => 'モデルを読み込み中…';

  @override
  String get scanOpenSettings => '設定を開く';

  @override
  String get scanInterruptedTitle => '未完了のレシート — もう一度読み取りますか？';

  @override
  String scanInterruptedBody(String app, String name) {
    return 'このレシート（$name）の読み取り中に$appが終了しました。';
  }

  @override
  String get scanProcessAgain => '読み取る';

  @override
  String get scanDismiss => 'やめる';

  @override
  String get scanPausedNote => '画面が消えている間は止まっていたため、時間がかかりました';

  @override
  String get scanHistory => '以前のレシート';

  @override
  String scanHistoryProcessed(String date) {
    return '$date に読み取り';
  }

  @override
  String get scanStageNotReceipt => 'レシートではありません';

  @override
  String get scanRetry => 'もう一度処理';

  @override
  String get scanDiscardItem => '破棄';

  @override
  String scanProcessing(int count) {
    return '処理中（$count）';
  }

  @override
  String scanToReview(int count) {
    return '確認待ち（$count）';
  }

  @override
  String get scanQueuedNote => '撮影を続けられます。順番に読み取ります。';

  @override
  String get scanWaitingForChat => 'チャットの応答が終わるのを待っています…';

  @override
  String scanApproveGreen(int count) {
    return '緑を承認（$count）';
  }

  @override
  String scanApproveAll(int count) {
    return 'すべて承認（$count）';
  }

  @override
  String get scanApproveAllTitle => 'すべて承認しますか？';

  @override
  String scanApproveAllBody(int count) {
    return 'このうち $count 件は金額が未確認です。読み取ったとおりに保存します。';
  }

  @override
  String get scanApproveConfirm => '承認';

  @override
  String get scanApproveCancel => 'キャンセル';

  @override
  String scanApprovedSaved(int count) {
    return '$count 件を保存しました';
  }

  @override
  String get scanApproveUndo => '元に戻す';

  @override
  String get scanApproveUndone => '保存を取り消しました';

  @override
  String get scanCategory => 'カテゴリ';

  @override
  String get scanApproveNoBook => '家計簿が開いていません。';

  @override
  String get settingsTitle => '設定';

  @override
  String get settingsModel => 'モデル';

  @override
  String settingsModelPresent(String size) {
    return 'モデルファイルあり（$size）';
  }

  @override
  String get settingsModelMissing => 'モデルファイルがありません';

  @override
  String settingsModelWhere(String file, String path) {
    return '$file を次の場所に置いてください:\n$path';
  }

  @override
  String get settingsModelLoaded => '読み込み済み';

  @override
  String get settingsModelNotLoaded => '未読み込み';

  @override
  String get settingsModelLoading => '読み込み中…';

  @override
  String get settingsLoad => 'モデルを読み込む';

  @override
  String get settingsRecheck => '再確認';

  @override
  String settingsLoadFailed(String detail) {
    return 'モデルを読み込めませんでした: $detail';
  }

  @override
  String get settingsData => 'データ';

  @override
  String get settingsExport => 'データセットをこのiPhoneにファイルとして保存';

  @override
  String settingsExported(String path, String size) {
    return 'このiPhoneに保存しました: $path（$size）';
  }

  @override
  String settingsFailed(String detail) {
    return '失敗しました: $detail';
  }

  @override
  String get settingsBookUnavailable => '家計簿が開いていません。';

  @override
  String get settingsResetBook => '家計簿をリセット';

  @override
  String get settingsResetBookTitle => '家計簿をリセットしますか？';

  @override
  String get settingsResetBookBody =>
      '家計簿を開けませんでした。リセットすると book.sqlite（テストデータ）を削除します。book/ 内のバックアップは残ります。';

  @override
  String get settingsDeveloper => '開発者モード';

  @override
  String get settingsDeveloperSubtitle => '処理時間・メモリ・生データを表示します';

  @override
  String get settingsDevSection => '開発者設定';

  @override
  String get settingsGpuMetal => 'グラフィックチップを使う（Metal）';

  @override
  String get settingsGpuGeneric => 'GPUオフロード（この端末では無視されます）';

  @override
  String get settingsAppliesNextLoad => '次にモデルを読み込むときから反映されます。';

  @override
  String get settingsGpuLayers => 'n_gpu_layers（詳細）';

  @override
  String get settingsThreads => 'n_threads';

  @override
  String get settingsCtx => 'n_ctx';

  @override
  String get settingsSave => '設定を保存';

  @override
  String get settingsSaved => '設定を保存しました';

  @override
  String get settingsErrInteger => '整数を入力してください';

  @override
  String get settingsErrPositive => '正の整数を入力してください';

  @override
  String get settingsErrComposing => '入力を確定してください';

  @override
  String get settingsFixFields => '印の付いた項目を直してください';

  @override
  String get settingsMemory => 'メモリ';

  @override
  String get settingsLoadInfo => 'モデル読み込み';

  @override
  String get settingsSha => 'モデルsha256';

  @override
  String get settingsCore => 'コア';

  @override
  String get settingsOcr => '文字読み取り（OCR）';

  @override
  String get settingsBook => '家計簿';

  @override
  String get settingsMemoryWarnings => 'メモリ警告';

  @override
  String get settingsAppearance => '言語と表示';

  @override
  String get settingsLanguage => '言語';

  @override
  String get settingsSystem => '端末の設定';

  @override
  String get settingsLangJa => '日本語';

  @override
  String get settingsLangEn => 'English';

  @override
  String get settingsTheme => 'テーマ';

  @override
  String get settingsThemeLight => 'ライト';

  @override
  String get settingsThemeDark => 'ダーク';

  @override
  String get settingsWorking => '処理中…';

  @override
  String get settingsWipe => 'すべてのレシートとデータを削除';

  @override
  String get settingsWipeBlocked => 'レシートの読み取り中は使えません。';

  @override
  String get settingsWipeTitle => 'レシートとデータを削除しますか？';

  @override
  String get settingsWipeWill => '削除されるもの:';

  @override
  String settingsWipeFolders(int count) {
    return 'レシートのフォルダ $count 件（画像を含む）';
  }

  @override
  String get settingsWipeStats => 'stats.json（空で作り直します）';

  @override
  String settingsWipeBookRows(int count) {
    return '家計簿（$count 行）';
  }

  @override
  String get settingsWipeBookClosed => '家計簿（開いていません）';

  @override
  String settingsWipeBackups(int count) {
    return 'book/ 内の家計簿バックアップ $count 件';
  }

  @override
  String settingsWipeBookPhotos(int count) {
    return '家計簿のレシート写真 $count 枚';
  }

  @override
  String settingsWipeQueue(int count) {
    return '未完了のレシート $count 件';
  }

  @override
  String get settingsWipeKeeps =>
      '残るもの: モデルファイル、保存済みのプロンプト状態（models/states）、settings.json。';

  @override
  String get settingsWipeDataset => 'レシートのフォルダ（データセット）';

  @override
  String get settingsWipeBook => '家計簿';

  @override
  String get settingsWipeExportFirst => '先にコピーを保存';

  @override
  String settingsWipeExported(String files) {
    return '書き出しました: $files';
  }

  @override
  String get settingsWipeContinue => '削除…';

  @override
  String get settingsWipeConfirm => '削除する';

  @override
  String get settingsWipeConfirmHint => '「削除する」を押すと確定します。元に戻せません。';

  @override
  String settingsWipeDone(int count) {
    return '完了: レシート $count 件';
  }

  @override
  String get settingsExtractFormat => '抽出の出力形式';

  @override
  String get settingsExtractFormatAuto => '自動';

  @override
  String settingsExtractFormatNow(String format) {
    return '自動: アダプターが読み込まれていれば bare、なければ fenced。次のレシート: $format';
  }

  @override
  String get settingsStaysOnPhone => 'このiPhoneの中だけに保存されます。アップロードはしません。';

  @override
  String get settingsOcrJoinRows => 'OCR: 行ごとに結合（試験的）';

  @override
  String get settingsOcrJoinRowsSubtitle =>
      'OCR の同じ行の文字列を 1 行にまとめてモデルに渡します。次のレシートから。';

  @override
  String get settingsPhotos => 'レシートの写真';

  @override
  String get settingsKeepPhotos => 'レシートの写真を残す';

  @override
  String get settingsKeepPhotosOn => '新しく読み取ったレシートの写真をこの端末に残します。';

  @override
  String get settingsKeepPhotosOff =>
      '新しいレシートは読み取った文字だけを残します。オフにしても、残っている写真は削除されません。削除は下の「写真をすべて削除」から行います。';

  @override
  String settingsPhotosUsed(int count, String size) {
    return 'この端末の写真: $count枚（$size）';
  }

  @override
  String get settingsDeletePhotos => '写真をすべて削除（家計簿は残す）';

  @override
  String settingsDeletePhotosTitle(int count) {
    return '$count枚の写真をすべて削除しますか？';
  }

  @override
  String settingsDeletePhotosBody(String size) {
    return '$sizeが空きます。読み取った記録・文字と家計簿は残り、レシートは読み取った文字から描いた図で表示されます。元に戻せません。';
  }

  @override
  String get settingsDeletePhotosConfirm => '写真を削除';

  @override
  String settingsDeletePhotosDone(int count) {
    return '$count枚の写真を削除しました。家計簿は変わりません。';
  }

  @override
  String get settingsDeletePhotosNone => 'この端末に残っている写真はありません。';

  @override
  String get settingsCategories => 'カテゴリと予算';

  @override
  String get settingsRules => 'ルール';

  @override
  String get settingsRulesSubtitle => '「いつもこれはこのカテゴリに」のルールを見る・削除する';

  @override
  String get rulesTitle => 'ルール';

  @override
  String get rulesIntro => '新しい買い物はこのルールで振り分けます。ルールを削除しても、家計簿にある買い物は変わりません。';

  @override
  String get rulesKindItem => '品目のルール';

  @override
  String get rulesKindShop => 'お店のルール';

  @override
  String rulesOnlyAt(String shop) {
    return '$shopでだけ';
  }

  @override
  String get rulesEmpty => 'ルールはまだありません';

  @override
  String get rulesEmptyHint =>
      '確認画面で品目のカテゴリを変えると、いつもそのカテゴリにするか聞かれます。答えたルールがここに出ます。';

  @override
  String get rulesDelete => 'ルールを削除';

  @override
  String get rulesDeleteTitle => 'このルールを削除しますか？';

  @override
  String get rulesDeleteBody => 'これからの買い物はこのルールで振り分けません。家計簿にある買い物のカテゴリは変わりません。';

  @override
  String get rulesDeleteConfirm => '削除';

  @override
  String get rulesDeleted => 'ルールを削除しました。';

  @override
  String get rulesDeleteFailed => 'ルールを削除できませんでした。';

  @override
  String get rulesLoadFailed => 'ルールを読み込めませんでした。';

  @override
  String get settingsOfferItemRules => '品目の分類を変えたときにルールを提案する';

  @override
  String get settingsOfferItemRulesSubtitle => 'オフのときは、そのレシートだけが変わります。';

  @override
  String get shellTabScan => '読み取り';

  @override
  String get shellTabBook => '家計簿';

  @override
  String get shellTabSummary => '集計';

  @override
  String get shellTabChat => 'チャット';

  @override
  String get shellTabSettings => '設定';

  @override
  String get shellOk => 'OK';

  @override
  String get shellCancel => 'キャンセル';

  @override
  String shellBookOldSchema(String file) {
    return '家計簿は古いバージョンのものでした。$file として保存し、新しい家計簿を始めました。';
  }

  @override
  String get shellGpuFallback => 'グラフィックチップが使えないため、CPUを使っています';

  @override
  String get keyboardDone => '完了';

  @override
  String get keyboardHide => 'キーボードを閉じる';

  @override
  String get shellBookMigrated => '家計簿を新しい形式に更新しました。古い家計簿のコピーをこの端末に残してあります。';

  @override
  String get shellBookUpdating => '家計簿を更新しています…';

  @override
  String get shellBookUpdatingHint => 'アプリの更新後に一度だけ行います。終わると家計簿・集計・読み取りが使えます。';

  @override
  String shellBookUpdatingPercent(int percent) {
    return '$percent% 完了';
  }

  @override
  String shellBookUpdateFailed(String file) {
    return '家計簿を更新できませんでした。家計簿は元のまま残してあります。更新前のコピーは $file として保存されています。';
  }

  @override
  String get shellBookUpdateFailedNoCopy => '家計簿を更新できませんでした。家計簿は元のまま残してあります。';

  @override
  String get shellStorageFull =>
      '端末の空き容量が足りないため、保存できませんでした。空き容量を増やしてから、もう一度お試しください。';

  @override
  String shellBookUpdatingStep(int from, int to) {
    return 'バージョン$fromから$toに更新しています。';
  }

  @override
  String get shellNewerBook =>
      'この家計簿は新しいバージョンのアプリで作られています。アプリを更新してください。データはそのままです。';

  @override
  String get subscribeTitle => 'サブスクリプション';

  @override
  String get subscribeBenefit =>
      'アプリのすべてが使えます。iPhoneの中のAIでレシートを読み取り、家計簿をつけて見られ、チャット（試験版）も使えます。';

  @override
  String get subscribeBenefitNoAi =>
      'このiPhoneではAIによる読み取りは使えません。サブスクリプションでは、手入力で家計簿をつけて見られます。';

  @override
  String get subscribeKeepData =>
      'サブスクリプションがなくても、データはこのiPhoneに残り、「設定」から書き出せます。';

  @override
  String subscribePriceLine(String price, String period) {
    return '$periodごとに$price';
  }

  @override
  String subscribePeriodDay(int count) {
    return '$count日';
  }

  @override
  String subscribePeriodWeek(int count) {
    return '$count週間';
  }

  @override
  String subscribePeriodMonth(int count) {
    return '$countか月';
  }

  @override
  String subscribePeriodYear(int count) {
    return '$count年';
  }

  @override
  String subscribeRenewal(String period) {
    return '解約しない限り、$periodごとに自動で更新されます。解約は、iPhoneの「設定」>［ご自分の名前］>「サブスクリプション」からいつでもできます。';
  }

  @override
  String get subscribeButton => '登録する';

  @override
  String get subscribeRestore => '購入を復元';

  @override
  String get subscribeTerms => '利用規約';

  @override
  String get subscribePrivacy => 'プライバシーポリシー';

  @override
  String get subscribeEula => '使用許諾契約（EULA）';

  @override
  String get subscribeSettingsLink => '設定とエクスポート';

  @override
  String get subscribeChecking => 'サブスクリプションを確認しています…';

  @override
  String get subscribeCouldNotCheck => 'サブスクリプションを確認できませんでした。';

  @override
  String get subscribeTryAgain => 'もう一度試す';

  @override
  String get subscribePending => '承認を待っています。';

  @override
  String get subscribeNotAvailable => '現在、サブスクリプションを利用できません。';

  @override
  String get subscribeOffline => 'App Storeに接続できませんでした。通信状態を確かめて、もう一度お試しください。';

  @override
  String get subscribeFailed => '購入を完了できませんでした。もう一度お試しください。';

  @override
  String get subscribeRestoreNone => 'このApple Accountには、サブスクリプションが見つかりませんでした。';

  @override
  String get subscribeRestoreFailed => '購入を復元できませんでした。もう一度お試しください。';

  @override
  String get subscribeExpired => 'サブスクリプションの期間が終了しました。データはこのiPhoneに残っています。';

  @override
  String get subscribeRevoked => 'サブスクリプションは無効になりました。データはこのiPhoneに残っています。';

  @override
  String get subscribeBillingRetry =>
      'Appleがサブスクリプションを更新できませんでした。「設定」>［ご自分の名前］>「サブスクリプション」で、お支払い情報をご確認ください。';

  @override
  String get subscribeActive => '有効';

  @override
  String get subscribeActiveGrace => '有効です。Appleがお支払いを再試行しています。';

  @override
  String get subscribeInactive => '有効なサブスクリプションはありません';

  @override
  String get summaryTitle => '集計';

  @override
  String get summaryKindMonth => '月';

  @override
  String get summaryKindQuarter => '四半期';

  @override
  String get summaryKindYtd => '年初来';

  @override
  String get summaryKindYear => '年';

  @override
  String summaryPeriodQuarter(String year, int n) {
    return '$year年 第$n四半期';
  }

  @override
  String summaryPeriodYear(String year) {
    return '$year年';
  }

  @override
  String summaryPeriodYtd(String year) {
    return '$year年 年初来';
  }

  @override
  String get summaryPrev => '前の期間';

  @override
  String get summaryNext => '次の期間';

  @override
  String get summaryEmptyNoBook => '家計簿がまだ開かれていません。';

  @override
  String get summaryNoData => 'この期間の記録はありません。';

  @override
  String get summaryLoadError => '集計を読み込めませんでした。';

  @override
  String get summaryRetry => '再試行';

  @override
  String get summaryLabelTotal => '合計';

  @override
  String get summaryLabelRefunds => '返金';

  @override
  String get summaryLabelPending => '保留中';

  @override
  String get summaryLabelRows => '件数';

  @override
  String get summaryLabelShop => '店';

  @override
  String get summaryLabelAmount => '金額';

  @override
  String get summaryLabelGroups => 'グループ';

  @override
  String get summaryDonutOther => 'その他';

  @override
  String get summaryBlockCategory => 'カテゴリ別';

  @override
  String get summaryBlockBudget => '予算と実績';

  @override
  String get summaryBlockPayment => '支払方法別';

  @override
  String get summaryBlockSource => '入力元別';

  @override
  String get summaryBlockTrend => '月ごとの推移';

  @override
  String get summaryBlockShops => 'よく行った店';

  @override
  String summaryOverBy(String amount) {
    return '$amount 超過';
  }

  @override
  String summaryUnsupported(String type) {
    return '未対応のブロックです: $type';
  }

  @override
  String summaryMonthN(int n) {
    return '$n月';
  }

  @override
  String get summarySourceReceipt => 'レシート';

  @override
  String get summarySourceManual => '手入力';

  @override
  String get summarySourceImport => '取り込み';

  @override
  String get summarySourceFixed => '固定費';

  @override
  String get summaryPagesLabel => '集計のページ';

  @override
  String get summaryPageBudget => '予算';

  @override
  String get summaryPageFixed => '固定費';

  @override
  String get summaryPagePayment => '支払方法';

  @override
  String get summaryPageCharts => 'グラフ';

  @override
  String get summaryBlockVariable => 'やりくり費';

  @override
  String get summaryLabelVariableTotal => '合計';

  @override
  String get summaryBlockSpending => '支出計';

  @override
  String get summaryBlockFixed => '固定費';

  @override
  String get summaryBlockForeign => '外貨の固定費';

  @override
  String get summaryLabelSubtotal => '小計';

  @override
  String get summaryLabelCategory => '費目';

  @override
  String get summaryLabelBudget => '予算';

  @override
  String get summaryLabelActual => '実績';

  @override
  String get summaryLabelRemaining => '残り';

  @override
  String get summaryLabelItem => '項目';

  @override
  String get summaryLabelPaymentMethod => '支払方法';

  @override
  String get summaryNoFixed => '固定費はまだありません。';

  @override
  String get fixedAdd => '固定費を追加';

  @override
  String get fixedManage => '固定費を編集';

  @override
  String get fixedListTitle => '固定費';

  @override
  String get fixedNewTitle => '固定費を追加';

  @override
  String get fixedEditTitle => '固定費を編集';

  @override
  String get fixedLabel => '名前';

  @override
  String get fixedAmount => '毎月の金額';

  @override
  String get fixedCurrency => '通貨';

  @override
  String get fixedDay => '支払日（毎月）';

  @override
  String get fixedCategory => '費目';

  @override
  String get fixedPayment => '支払方法';

  @override
  String get fixedFrom => '開始月';

  @override
  String get fixedTo => '終了月';

  @override
  String get fixedHasEnd => '終了月を決める';

  @override
  String get fixedSave => '保存';

  @override
  String get fixedCancel => 'キャンセル';

  @override
  String get fixedDelete => '削除';

  @override
  String get fixedEdit => '編集';

  @override
  String get fixedPrevMonth => '前の月';

  @override
  String get fixedNextMonth => '次の月';

  @override
  String fixedDeleteTitle(String label) {
    return '「$label」を削除しますか？';
  }

  @override
  String get fixedDeleteBody => '毎月の予算から外れます。';

  @override
  String get fixedInUse =>
      'この固定費には家計簿の記録があるため削除できません。終了月を設定するか、先にその記録を削除してください。';

  @override
  String get fixedOverlap =>
      'この費目には予算も設定されています。支出計の予算に二重に数えられるので、固定費には専用の費目を使ってください。';

  @override
  String get fixedErrLabel => '名前を入力してください。';

  @override
  String get fixedErrAmount => '金額を入力してください。';

  @override
  String get fixedErrDay => '1〜31の日を入力してください。';

  @override
  String get fixedErrTo => '終了月は開始月より前にできません。';

  @override
  String get fixedErrChoose => '選んでください。';

  @override
  String fixedSaveError(String detail) {
    return '保存できませんでした：$detail';
  }

  @override
  String get fixedLoadError => '固定費を読み込めませんでした。';

  @override
  String fixedRowSummary(String amount, int day, String from, String to) {
    return '$amount・毎月$day日・$from〜$to';
  }

  @override
  String get fixedOpenEnded => '終了なし';
}
