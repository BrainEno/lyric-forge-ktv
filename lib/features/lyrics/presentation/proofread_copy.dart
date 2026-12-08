import 'lyric_review_strings.dart';

/// Languages for proofreading UI copy (D-081). Chinese is the default; English
/// is used only when the app explicitly selects it.
enum ProofreadCopyLanguage { zhCn, en }

/// Batch 1 of D-081: the proofreading-facing entries of [LyricReviewStrings].
/// Call sites still read [LyricReviewStrings] directly until later batches.
enum ProofreadCopyKey {
  auditionPlayTooltip,
  auditionPauseTooltip,
  auditionInvalidStart,
  auditionErrorPrefix,
  droppedReferenceItemReason,
}

/// Chinese copy is read from [LyricReviewStrings] so the two cannot drift.
const Map<ProofreadCopyKey, String> proofreadCopyZh = {
  ProofreadCopyKey.auditionPlayTooltip: LyricReviewStrings.auditionPlayTooltip,
  ProofreadCopyKey.auditionPauseTooltip:
      LyricReviewStrings.auditionPauseTooltip,
  ProofreadCopyKey.auditionInvalidStart:
      LyricReviewStrings.auditionInvalidStart,
  ProofreadCopyKey.auditionErrorPrefix: LyricReviewStrings.auditionErrorPrefix,
  ProofreadCopyKey.droppedReferenceItemReason:
      LyricReviewStrings.droppedReferenceItemReason,
};

/// English copy. Empty on purpose: lyric presentation may not contain
/// English-only user-facing sentences (the #442 language contract test), so
/// draft English entries were removed. Entries return only once localization
/// resources exist and the copy is reviewed (D-081).
const Map<ProofreadCopyKey, String> proofreadCopyEn = {};

/// Returns the copy for [key] in [language], using Chinese by default.
String proofreadCopy(
  ProofreadCopyKey key, {
  ProofreadCopyLanguage language = ProofreadCopyLanguage.zhCn,
}) {
  return proofreadCopyLookup(key, language, english: proofreadCopyEn);
}

/// Looks up [key]. English falls back to Chinese when its entry is missing or
/// empty, so an unfinished translation never shows an empty label.
String proofreadCopyLookup(
  ProofreadCopyKey key,
  ProofreadCopyLanguage language, {
  required Map<ProofreadCopyKey, String> english,
}) {
  if (language == ProofreadCopyLanguage.en) {
    final value = english[key];
    if (value != null && value.isNotEmpty) return value;
  }
  return proofreadCopyZh[key]!;
}
