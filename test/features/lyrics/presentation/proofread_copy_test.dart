import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/lyrics/presentation/lyric_review_strings.dart';
import 'package:lyric_forge_ktv/features/lyrics/presentation/proofread_copy.dart';

final RegExp _cjk = RegExp(r'[\u4e00-\u9fff]');

void main() {
  test('Chinese is the default language', () {
    for (final key in ProofreadCopyKey.values) {
      expect(proofreadCopy(key), proofreadCopyZh[key]);
    }
  });

  test('Chinese copy is the existing LyricReviewStrings text', () {
    expect(
      proofreadCopy(ProofreadCopyKey.auditionPlayTooltip),
      LyricReviewStrings.auditionPlayTooltip,
    );
    expect(
      proofreadCopy(ProofreadCopyKey.auditionPauseTooltip),
      LyricReviewStrings.auditionPauseTooltip,
    );
    expect(
      proofreadCopy(ProofreadCopyKey.auditionInvalidStart),
      LyricReviewStrings.auditionInvalidStart,
    );
    expect(
      proofreadCopy(ProofreadCopyKey.auditionErrorPrefix),
      LyricReviewStrings.auditionErrorPrefix,
    );
    expect(
      proofreadCopy(ProofreadCopyKey.droppedReferenceItemReason),
      LyricReviewStrings.droppedReferenceItemReason,
    );
  });

  test('every key has an English entry without Chinese characters', () {
    for (final key in ProofreadCopyKey.values) {
      final value = proofreadCopyEn[key];
      expect(value, isNotNull, reason: '$key has no English entry');
      expect(value!.trim(), isNotEmpty, reason: '$key is blank');
      expect(_cjk.hasMatch(value), isFalse, reason: '$key contains CJK text');
    }
  });

  test('English is returned only when selected', () {
    for (final key in ProofreadCopyKey.values) {
      expect(
        proofreadCopy(key, language: ProofreadCopyLanguage.en),
        proofreadCopyEn[key],
      );
    }
  });

  test('a missing English entry falls back to Chinese', () {
    for (final key in ProofreadCopyKey.values) {
      expect(
        proofreadCopyLookup(
          key,
          ProofreadCopyLanguage.en,
          english: const {},
        ),
        proofreadCopyZh[key],
      );
    }
  });

  test('a blank English entry falls back to Chinese', () {
    expect(
      proofreadCopyLookup(
        ProofreadCopyKey.auditionPlayTooltip,
        ProofreadCopyLanguage.en,
        english: const {ProofreadCopyKey.auditionPlayTooltip: ''},
      ),
      LyricReviewStrings.auditionPlayTooltip,
    );
  });
}
