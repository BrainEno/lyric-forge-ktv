/// Stereo-to-mono downmix policy for the audio handed to local ASR engines.
///
/// FFmpeg's default `-ac 1` averages the channels: `mid = (L + R) / 2`. That
/// preserves a centred lead vocal and cancels wide instruments, which is what
/// ASR wants — but when the two channels are out of phase the average cancels
/// the *content itself*. Measured on synthetic fixtures (see
/// `docs/asr_root_cause_investigation.md`): anti-phase stereo decodes to
/// exactly digital silence through the production arguments while each
/// channel alone still carries the vocal at full level.
///
/// [StereoDownmixPolicy] only deviates from the average when the measurement
/// shows that cancellation; otherwise the production arguments stay byte for
/// byte what they were, so this layer is a guarded fallback, not a new
/// default. The decision is data, not a guess: callers persist it so a run
/// can be explained and reproduced, and a pinned [StereoDownmixMode] restores
/// the old behaviour at any time.
library;

/// How the two channels of a stereo input are turned into the mono signal
/// every ASR engine reads.
enum StereoDownmixMode {
  /// `(L + R) / 2`, FFmpeg's default `-ac 1` (unchanged production path).
  average,

  /// Left channel only (`pan=mono|c0=1.0*c0`).
  left,

  /// Right channel only (`pan=mono|c0=1.0*c1`).
  right,
}

/// Measured loudness and phase relationship of a decoded stereo (or mono)
/// signal. All levels are linear RMS on a 0–1 full-scale range.
class StereoChannelStats {
  const StereoChannelStats({
    required this.rmsLeft,
    required this.rmsRight,
    required this.midRms,
    required this.energyRms,
    required this.correlation,
  });

  /// For mono input every field is derived from the one channel: left == right
  /// == mid == energy and [correlation] is 1, which always keeps
  /// [StereoDownmixMode.average].
  factory StereoChannelStats.mono(double rms) => StereoChannelStats(
    rmsLeft: rms,
    rmsRight: rms,
    midRms: rms,
    energyRms: rms,
    correlation: 1,
  );

  final double rmsLeft;
  final double rmsRight;

  /// RMS of `(L + R) / 2`: what the production downmix feeds to ASR.
  final double midRms;

  /// `sqrt((rmsLeft² + rmsRight²) / 2)`: how much signal the channels hold
  /// independently of their phase relationship.
  final double energyRms;

  /// Pearson correlation between the channels, −1 to 1. Defined as 1 when a
  /// channel has no variance (silence is not evidence of cancellation).
  final double correlation;

  /// Fraction of the channel energy that survives the average downmix, 0–1.
  /// For equally loud channels this is `sqrt((1 + correlation) / 2)`.
  double get midRetention =>
      energyRms <= 0 ? 1.0 : (midRms / energyRms).clamp(0.0, 1.0).toDouble();

  bool get isFinite =>
      rmsLeft.isFinite &&
      rmsRight.isFinite &&
      midRms.isFinite &&
      energyRms.isFinite &&
      correlation.isFinite;

  Map<String, Object?> toJson() => {
    'rmsLeft': _round(rmsLeft),
    'rmsRight': _round(rmsRight),
    'midRms': _round(midRms),
    'energyRms': _round(energyRms),
    'correlation': _round(correlation),
    'midRetention': _round(midRetention),
  };
}

/// What the normalization step will do and why, in machine-readable form.
class StereoDownmixDecision {
  const StereoDownmixDecision({
    required this.mode,
    required this.reason,
    this.stats,
  });

  /// No probe ran (no probe configured, or the probe could not measure the
  /// input): keep the production average without claiming evidence.
  const StereoDownmixDecision.notProbed()
    : mode = StereoDownmixMode.average,
      reason = 'not_probed',
      stats = null;

  final StereoDownmixMode mode;

  /// Stable reason code: `correlated_stereo`, `phase_cancellation`,
  /// `silent_input`, `invalid_stats`, `probe_failed` or `not_probed`.
  final String reason;

  /// The measurement behind [mode], when one was taken.
  final StereoChannelStats? stats;

  Map<String, Object?> toJson() => {
    'mode': mode.name,
    'reason': reason,
    if (stats != null) 'stats': stats!.toJson(),
  };
}

/// Decides [StereoDownmixMode] from measured channel statistics.
class StereoDownmixPolicy {
  const StereoDownmixPolicy();

  /// Pearson correlation at or below which the channels cancel each other
  /// badly enough that the average cannot be trusted. Normal music sits far
  /// above this (centred vocals measure +0.4 and up in the fixture suite);
  /// −0.3 is roughly the point where the average loses half of the signal.
  static const double phaseCancellationCorrelation = -0.30;

  /// Minimum fraction of channel energy the average must preserve. 0.50 is
  /// the equal-loudness correlation of −0.5, measured on the fixture suite as
  /// the boundary where the downmix destroys more than it isolates.
  static const double midRetentionFloor = 0.50;

  /// Below this energy RMS the input is effectively silence; every mode is
  /// equivalent and the unchanged default is kept.
  static const double silentEnergyRms = 0.00001;

  /// Turns [stats] into a decision. Never throws: invalid measurements keep
  /// the production average and say so in the reason.
  StereoDownmixDecision decide(StereoChannelStats stats) {
    if (!stats.isFinite) {
      return const StereoDownmixDecision(
        mode: StereoDownmixMode.average,
        reason: 'invalid_stats',
      );
    }
    if (stats.energyRms < silentEnergyRms) {
      return const StereoDownmixDecision(
        mode: StereoDownmixMode.average,
        reason: 'silent_input',
      );
    }
    final cancels =
        stats.correlation <= phaseCancellationCorrelation ||
        stats.midRetention < midRetentionFloor;
    if (!cancels) {
      return StereoDownmixDecision(
        mode: StereoDownmixMode.average,
        reason: 'correlated_stereo',
        stats: stats,
      );
    }
    // Both channels carry equal-energy mirrored content; keeping the louder
    // one preserves the signal the average would destroy. Ties go left so the
    // choice is deterministic and reproducible.
    final mode = stats.rmsRight > stats.rmsLeft
        ? StereoDownmixMode.right
        : StereoDownmixMode.left;
    return StereoDownmixDecision(
      mode: mode,
      reason: 'phase_cancellation',
      stats: stats,
    );
  }
}

double _round(double value) => double.parse(value.toStringAsFixed(6));
