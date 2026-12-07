import 'proofread_review_proposal.dart';

/// Proposal indices offered by the one-tap "select green timings" action.
///
/// This only lists candidates; it never writes anything. The dialog adds these
/// indices to the explicit timing selection, and the apply button still
/// performs the write. Nothing is pre-selected by default.
///
/// A row is a candidate only when all of these hold:
/// - timing selection is allowed (audio verified and the dialog is not failed);
/// - the row is green, so its text already matches the reference;
/// - the row exists in the draft (inserted rows keep a per-row choice);
/// - the proposed text equals the aligned reference text exactly;
/// - the aligned start is at or after the original global offset.
///
/// Amber and locked rows are never candidates.
Set<int> greenReferenceTimingCandidates(
  Iterable<LyricProofreadReviewItem> items, {
  required bool timingSelectable,
  required Duration originalGlobalOffset,
}) {
  if (!timingSelectable) return <int>{};
  return {
    for (final item in items)
      if (_isGreenTimingCandidate(item, originalGlobalOffset))
        item.proposalIndex,
  };
}

bool _isGreenTimingCandidate(
  LyricProofreadReviewItem item,
  Duration originalGlobalOffset,
) {
  final evidence = item.referenceTimingEvidence;
  if (evidence == null) return false;
  if (item.verdict != LyricProofreadReviewVerdict.green) return false;
  if (item.sourceIndex == null) return false;
  if (item.proposedLine.text != evidence.referenceText) return false;
  return evidence.start >= originalGlobalOffset;
}
