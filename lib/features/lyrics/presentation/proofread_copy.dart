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

/// Draft English copy. It must be reviewed by a native speaker before English
/// is enabled by default (D-081).
const Map<ProofreadCopyKey, String> proofreadCopyEn = {
  ProofreadCopyKey.auditionPlayTooltip: 'Play or resume this line',
  ProofreadCopyKey.auditionPauseTooltip: 'Pause this line',
  ProofreadCopyKey.auditionInvalidStart:
      'This line has an invalid start or end time and cannot be previewed.',
  ProofreadCopyKey.auditionErrorPrefix: 'Cannot preview the current line: ',
  ProofreadCopyKey.droppedReferenceItemReason:
      'No reliable reference match; excluded by default, tick to restore.',
};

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
