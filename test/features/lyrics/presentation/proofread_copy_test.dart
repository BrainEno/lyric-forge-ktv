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

  test('no English entry ships until it is reviewed (D-081)', () {
    expect(proofreadCopyEn, isEmpty);
  });

  test('English falls back to Chinese while no entry is reviewed', () {
    for (final key in ProofreadCopyKey.values) {
      expect(
        proofreadCopy(key, language: ProofreadCopyLanguage.en),
        proofreadCopyZh[key],
      );
    }
  });

  test('English entries, when present, contain no Chinese characters', () {
    for (final entry in proofreadCopyEn.entries) {
      expect(
        _cjk.hasMatch(entry.value),
        isFalse,
        reason: '${entry.key} contains CJK text',
      );
    }
  });

  test('English is returned only when selected and present', () {
    for (final key in ProofreadCopyKey.values) {
      expect(
        proofreadCopyLookup(
          key,
          ProofreadCopyLanguage.en,
          english: {key: 'Reviewed text'},
        ),
        'Reviewed text',
      );
      expect(
        proofreadCopyLookup(
          key,
          ProofreadCopyLanguage.zhCn,
          english: {key: 'Reviewed text'},
        ),
        proofreadCopyZh[key],
      );
    }
  });

  test('a missing English entry falls back to Chinese', () {
    for (final key in ProofreadCopyKey.values) {
      expect(
        proofreadCopyLookup(key, ProofreadCopyLanguage.en, english: const {}),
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
