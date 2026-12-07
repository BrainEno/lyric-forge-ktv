import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/lyrics/domain/models/reference_lyric_input.dart';
import 'package:lyric_forge_ktv/features/lyrics/domain/models/reference_lyric_line.dart';
import 'package:lyric_forge_ktv/features/lyrics/domain/proofreading/forced_alignment_proofread_service.dart';
import 'package:lyric_forge_ktv/features/lyrics/domain/proofreading/proofread_review_proposal.dart';
import 'package:lyric_forge_ktv/features/lyrics/domain/proofreading/reference_forced_alignment_planner.dart';
import 'package:lyric_forge_ktv/features/lyrics/domain/proofreading/reference_timing_batch_selection.dart';
import 'package:lyric_forge_ktv/features/project/domain/models/lyric_document.dart';

void main() {
  final planner = const ReferenceForcedAlignmentPlanner();
  final input = planner
      .prepare(
        const ReferenceLyricInput(
          lines: [ReferenceLyricLine(text: 'reference')],
          timed: false,
          format: 'txt',
        ),
      )
      .prepared!;
  // Start at 1 s: the offset cases below use 0 s and 2 s around it.
  final evidence = planner
      .plan(
        reference: input,
        spans: const [
          ForcedAlignedSpan(
            text: 'reference',
            start: Duration(seconds: 1),
            end: Duration(seconds: 2),
          ),
        ],
        audioDuration: const Duration(seconds: 5),
      )
      .proposals
      .single;

  const proposed = LyricLine(
    id: 'a',
    text: 'reference',
    startTime: Duration.zero,
    endTime: Duration(milliseconds: 500),
  );

  LyricProofreadReviewItem item({
    int proposalIndex = 0,
    int? sourceIndex = 0,
    LyricProofreadReviewVerdict verdict = LyricProofreadReviewVerdict.green,
    LyricLine line = proposed,
    ReferenceForcedTimingProposal? timing,
  }) {
    return LyricProofreadReviewItem(
      proposalIndex: proposalIndex,
      sourceIndex: sourceIndex,
      originalLine: sourceIndex == null ? null : line,
      proposedLine: line,
      verdict: verdict,
      referenceTimingEvidence: timing ?? evidence,
    );
  }

  Set<int> candidates(
    List<LyricProofreadReviewItem> items, {
    bool timingSelectable = true,
    Duration offset = Duration.zero,
  }) {
    return greenReferenceTimingCandidates(
      items,
      timingSelectable: timingSelectable,
      originalGlobalOffset: offset,
    );
  }

  test('a green row with matching text and timing is a candidate', () {
    expect(candidates([item()]), {0});
  });

  test('amber rows are never candidates', () {
    expect(
      candidates([item(verdict: LyricProofreadReviewVerdict.amber)]),
      isEmpty,
    );
  });

  test('locked rows are never candidates', () {
    expect(
      candidates([item(verdict: LyricProofreadReviewVerdict.locked)]),
      isEmpty,
    );
  });

  test('inserted rows keep an explicit per-row choice', () {
    expect(candidates([item(sourceIndex: null)]), isEmpty);
  });

  test('rows without reference timing evidence are skipped', () {
    final withoutEvidence = LyricProofreadReviewItem(
      proposalIndex: 0,
      sourceIndex: 0,
      originalLine: proposed,
      proposedLine: proposed,
      verdict: LyricProofreadReviewVerdict.green,
    );
    expect(candidates([withoutEvidence]), isEmpty);
  });

  test('text that differs from the aligned reference is not a candidate', () {
    const edited = LyricLine(
      id: 'a',
      text: 'reference edited',
      startTime: Duration.zero,
      endTime: Duration(milliseconds: 500),
    );
    expect(candidates([item(line: edited)]), isEmpty);
  });

  test('timing before the original offset is not a candidate', () {
    expect(candidates([item()], offset: const Duration(seconds: 2)), isEmpty);
  });

  test('nothing is a candidate when timing selection is not allowed', () {
    expect(candidates([item()], timingSelectable: false), isEmpty);
  });

  test('only the qualifying rows are returned from a mixed list', () {
    final items = [
      item(proposalIndex: 0),
      item(proposalIndex: 1, verdict: LyricProofreadReviewVerdict.amber),
      item(proposalIndex: 2, sourceIndex: null),
      item(proposalIndex: 3),
    ];
    expect(candidates(items), {0, 3});
  });
}
