import 'package:flutter_test/flutter_test.dart';
import 'package:lyric_forge_ktv/features/transcription/domain/models/stereo_downmix.dart';

void main() {
  const policy = StereoDownmixPolicy();

  StereoChannelStats stats({
    double rmsLeft = 0.4,
    double rmsRight = 0.4,
    double midRms = 0.35,
    double energyRms = 0.4,
    double correlation = 0.5,
  }) => StereoChannelStats(
    rmsLeft: rmsLeft,
    rmsRight: rmsRight,
    midRms: midRms,
    energyRms: energyRms,
    correlation: correlation,
  );

  group('StereoDownmixPolicy.decide', () {
    test('correlated stereo keeps the production average', () {
      final decision = policy.decide(stats());
      expect(decision.mode, StereoDownmixMode.average);
      expect(decision.reason, 'correlated_stereo');
    });

    test('anti-phase channels fall back to the louder channel', () {
      final decision = policy.decide(
        stats(
          rmsLeft: 0.41,
          rmsRight: 0.41,
          midRms: 0.0,
          energyRms: 0.41,
          correlation: -1,
        ),
      );
      expect(decision.mode, StereoDownmixMode.left);
      expect(decision.reason, 'phase_cancellation');
    });

    test('the louder channel wins the fallback, deterministically', () {
      final right = policy.decide(
        stats(
          rmsLeft: 0.2,
          rmsRight: 0.5,
          midRms: 0.01,
          energyRms: 0.38,
          correlation: -1,
        ),
      );
      expect(right.mode, StereoDownmixMode.right);

      // An exact tie goes left: reproducible runs matter more than a coin.
      final tie = policy.decide(
        stats(
          rmsLeft: 0.5,
          rmsRight: 0.5,
          midRms: 0.0,
          energyRms: 0.5,
          correlation: -1,
        ),
      );
      expect(tie.mode, StereoDownmixMode.left);
    });

    test('mid retention below the floor triggers the fallback', () {
      // Correlation above the limit is not enough: heavy cancellation in the
      // measured retention still means the average destroys content.
      final decision = policy.decide(
        stats(midRms: 0.1, energyRms: 0.4, correlation: -0.2),
      );
      expect(decision.mode, StereoDownmixMode.left);
      expect(decision.reason, 'phase_cancellation');
    });

    test('the boundary values keep the average', () {
      // Exactly at both thresholds: no cancellation claim.
      final atBoundary = policy.decide(
        stats(midRms: 0.2, energyRms: 0.4, correlation: -0.29),
      );
      expect(atBoundary.mode, StereoDownmixMode.average);
    });

    test('silent input keeps the average', () {
      final decision = policy.decide(
        stats(
          rmsLeft: 0,
          rmsRight: 0,
          midRms: 0,
          energyRms: 0,
          correlation: -1,
        ),
      );
      expect(decision.mode, StereoDownmixMode.average);
      expect(decision.reason, 'silent_input');
    });

    test('non-finite measurements keep the average and say why', () {
      final decision = policy.decide(stats(correlation: double.nan));
      expect(decision.mode, StereoDownmixMode.average);
      expect(decision.reason, 'invalid_stats');
    });

    test('mono statistics always keep the average', () {
      final decision = policy.decide(StereoChannelStats.mono(0.5));
      expect(decision.mode, StereoDownmixMode.average);
      expect(decision.reason, 'correlated_stereo');
    });
  });

  group('StereoDownmixDecision', () {
    test('notProbed keeps the average without claiming evidence', () {
      const decision = StereoDownmixDecision.notProbed();
      expect(decision.mode, StereoDownmixMode.average);
      expect(decision.reason, 'not_probed');
      expect(decision.stats, isNull);
      expect(decision.toJson().keys, isNot(contains('stats')));
    });

    test('json carries the measured evidence', () {
      final decision = policy.decide(stats());
      final json = decision.toJson();
      expect(json['mode'], 'average');
      expect(json['stats'], isA<Map<String, Object?>>());
    });
  });

  group('StereoChannelStats', () {
    test('mid retention is the surviving fraction of channel energy', () {
      const equal = StereoChannelStats(
        rmsLeft: 0.4,
        rmsRight: 0.4,
        midRms: 0.2,
        energyRms: 0.4,
        correlation: -1,
      );
      expect(equal.midRetention, closeTo(0.5, 1e-9));
    });

    test('zero energy means nothing to preserve', () {
      const silent = StereoChannelStats(
        rmsLeft: 0,
        rmsRight: 0,
        midRms: 0,
        energyRms: 0,
        correlation: 1,
      );
      expect(silent.midRetention, 1);
    });
  });
}
