import '../../../project/domain/models/lyric_document.dart';

/// A cheap, explainable sanity check on a finished transcript.
///
/// The Roadhouse Blues failure produced a one-line draft that looked like a
/// subtitle credit instead of lyrics. That draft was saved without any signal
/// that something upstream (bad stem, wrong language, cancelled channels)
/// had gone wrong. This assessment never edits or drops lines: it only
/// labels a suspect draft so the editor, the run report and diagnostics can
/// say "check the audio chain" instead of presenting garbage as success.
class TranscriptSanity {
  const TranscriptSanity();

  /// Metadata key of the assessment inside a draft's metadata.
  static const String metadataKey = 'transcriptSanity';

  /// Audio under this length cannot judge sparseness: short clips and single
  /// spans legitimately have one or two lines.
  static const Duration minimumJudgedDuration = Duration(seconds: 90);

  /// One lyric line per this much audio at the very least. Real songs land
  /// around one line per 4–10 s; 45 s per line is far below any song and
  /// still leaves spoken-word intros alone.
  static const Duration sparseLineInterval = Duration(seconds: 45);

  /// Text patterns of credits, watermarks and subtitle stamps — the content
  /// Whisper emits when it has nothing musical to listen to.
  static final RegExp creditLikePattern = RegExp(
    r'(©|℗|\d{4}\s*(subtitles?|lyrics?)|'
    r'subtitles?\s*(by|from)|lyrics?\s+by|transcri(bed|ption)\s+by|'
    r'字幕|版权|压制|作词[:：]|作曲[:：]|编曲[:：]|'
    r'www\.|https?:)',
    caseSensitive: false,
  );

  TranscriptSanityAssessment assess({
    required List<LyricLine> lines,
    required Duration? audioDuration,
  }) {
    final textRunes = lines.fold<int>(
      0,
      (sum, line) => sum + line.text.trim().runes.length,
    );
    final duration = audioDuration;

    // Sparseness is only meaningful for full songs; promote the duration
    // inside the branch instead of asserting on it.
    final bool sparseLines;
    final bool sparseText;
    if (duration != null && duration >= minimumJudgedDuration) {
      final expectedLines = duration.inSeconds ~/ sparseLineInterval.inSeconds;
      sparseLines = lines.length < expectedLines;
      sparseText = textRunes < 20;
    } else {
      sparseLines = false;
      sparseText = false;
    }

    final creditLike =
        lines.isNotEmpty &&
        lines.length <= 2 &&
        lines.every((line) => creditLikePattern.hasMatch(line.text.trim()));

    return TranscriptSanityAssessment(
      lineCount: lines.length,
      textRunes: textRunes,
      audioDuration: duration,
      sparseLines: sparseLines,
      sparseText: sparseText,
      creditLikeOnly: creditLike,
    );
  }
}

/// The measured facts and flags of one [TranscriptSanity.assess] run.
class TranscriptSanityAssessment {
  const TranscriptSanityAssessment({
    required this.lineCount,
    required this.textRunes,
    required this.audioDuration,
    required this.sparseLines,
    required this.sparseText,
    required this.creditLikeOnly,
  });

  final int lineCount;
  final int textRunes;
  final Duration? audioDuration;

  /// Far fewer lines than the audio can hold.
  final bool sparseLines;

  /// Almost no sung characters for the audio's length.
  final bool sparseText;

  /// Every line looks like a credit or subtitle stamp, not like lyrics.
  final bool creditLikeOnly;

  /// Whether a human should look at the audio chain before trusting this.
  bool get suspect => sparseLines || sparseText || creditLikeOnly;

  Map<String, Object?> toJson() => {
    'lineCount': lineCount,
    'textRunes': textRunes,
    if (audioDuration != null) 'audioDurationMs': audioDuration!.inMilliseconds,
    'sparseLines': sparseLines,
    'sparseText': sparseText,
    'creditLikeOnly': creditLikeOnly,
    'suspect': suspect,
  };
}
