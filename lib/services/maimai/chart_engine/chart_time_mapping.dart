/// The chart's timestamp-to-song timestamp relationship.
///
/// All stored values are integer microseconds so transport changes never
/// accumulate the rounding error of repeatedly converting through doubles.
class ChartTimeMapping {
  const ChartTimeMapping({
    required this.first,
    required this.leadIn,
    required this.musicOffset,
  });

  final Duration first;
  final Duration leadIn;
  final Duration musicOffset;

  Duration musicTimeAt(Duration chartTime) =>
      chartTime + first - leadIn - musicOffset;

  Duration chartTimeAt(Duration musicTime) =>
      musicTime - first + leadIn + musicOffset;

  Duration musicSourceTimeAt(Duration chartTime) {
    final musicTime = musicTimeAt(chartTime);
    return musicTime.isNegative ? Duration.zero : musicTime;
  }

  static Duration fromSeconds(double seconds) => Duration(
    microseconds: (seconds * Duration.microsecondsPerSecond).round(),
  );
}

/// A constant-speed portion of the chart clock, anchored to SoLoud engine
/// time. The engine and output playhead are in the same sample clock domain.
class ChartClockSegment {
  const ChartClockSegment({
    required this.engineTime,
    required this.chartTime,
    required this.speed,
  });

  final Duration engineTime;
  final Duration chartTime;
  final double speed;

  Duration chartTimeAt(Duration engineTime) {
    final elapsedUs =
        engineTime.inMicroseconds - this.engineTime.inMicroseconds;
    return Duration(
      microseconds: chartTime.inMicroseconds + (elapsedUs * speed).round(),
    );
  }

  Duration engineTimeAt(Duration chartTime) {
    final elapsedUs = chartTime.inMicroseconds - this.chartTime.inMicroseconds;
    return Duration(
      microseconds: engineTime.inMicroseconds + (elapsedUs / speed).round(),
    );
  }
}

/// Piecewise mapping from the audio engine's absolute time to chart time.
class ChartPlaybackClock {
  final List<ChartClockSegment> _segments = [];

  List<ChartClockSegment> get segments => List.unmodifiable(_segments);

  bool get isStarted => _segments.isNotEmpty;

  void start({
    required Duration engineTime,
    required Duration chartTime,
    required double speed,
  }) {
    _segments
      ..clear()
      ..add(
        ChartClockSegment(
          engineTime: engineTime,
          chartTime: chartTime,
          speed: _validSpeed(speed),
        ),
      );
  }

  Duration positionAt(Duration engineTime) {
    if (_segments.isEmpty) return Duration.zero;
    var segment = _segments.first;
    for (final candidate in _segments) {
      if (candidate.engineTime > engineTime) break;
      segment = candidate;
    }
    return segment.chartTimeAt(engineTime);
  }

  /// Holds the requested chart position until the scheduled audio anchor
  /// reaches the output device's playhead.
  Duration positionAtOutput(
    Duration outputPlayhead, {
    required Duration anchor,
    required Duration positionAtAnchor,
  }) => outputPlayhead < anchor ? positionAtAnchor : positionAt(outputPlayhead);

  Duration engineTimeAt(Duration chartTime) {
    if (_segments.isEmpty) return Duration.zero;
    var segment = _segments.first;
    for (var index = 1; index < _segments.length; index++) {
      final candidate = _segments[index];
      if (candidate.chartTime > chartTime) break;
      segment = candidate;
    }
    return segment.engineTimeAt(chartTime);
  }

  /// Establishes a new speed segment without inheriting floating-point drift.
  void setSpeedAt(Duration engineTime, double speed) {
    final chartTime = positionAt(engineTime);
    _segments.removeWhere((segment) => segment.engineTime >= engineTime);
    _segments.add(
      ChartClockSegment(
        engineTime: engineTime,
        chartTime: chartTime,
        speed: _validSpeed(speed),
      ),
    );
  }

  void clear() => _segments.clear();

  static double _validSpeed(double speed) =>
      speed.isFinite && speed > 0 ? speed : 1;
}

/// 单调锁相视觉时钟：在 SoLoud 离散音频回调周期（如 5.33ms / 10.67ms / 21.33ms）
/// 与高刷新率屏幕（如 120Hz = 8.33ms）之间做帧间匀速插值与相位软锁定。
///
/// - 硬件音频播放头（`rawOutputPlayhead`）未跳变（锯齿平顶）时，严格按高精度墙钟
///   `dtWall * speed` 匀速推进，彻底消除 120Hz 下的拍频顿挫；
/// - 每次观测到硬件播放头步进时，以温和比例吸收相位误差，长期零漂移锁定音频；
/// - 偏差超过硬同步阈值（45ms）时立即对齐，保证 seek、切后台恢复等场景瞬时准确。
class ChartVisualClockSmoother {
  static const int _hardSyncThresholdUs = 45000;
  static const int _maxWallStepUs = 100000;
  static const double _phaseLockGain = 0.18;
  static const double _maxCorrectionRatio = 0.25;

  bool _initialized = false;
  int _lastWallUs = 0;
  int _lastRawOutputUs = 0;
  int _visualUs = 0;

  void reset() {
    _initialized = false;
    _lastWallUs = 0;
    _lastRawOutputUs = 0;
    _visualUs = 0;
  }

  Duration sample({
    required Duration audioChartTime,
    required Duration rawOutputPlayhead,
    required int wallTimeUs,
    required double speed,
  }) {
    final audioUs = audioChartTime.inMicroseconds;
    final rawUs = rawOutputPlayhead.inMicroseconds;
    final validSpeed = speed.isFinite && speed > 0 ? speed : 1.0;

    if (!_initialized) {
      _initialized = true;
      _lastWallUs = wallTimeUs;
      _lastRawOutputUs = rawUs;
      _visualUs = audioUs;
      return Duration(microseconds: _visualUs);
    }

    final dtWallUs = (wallTimeUs - _lastWallUs).clamp(0, _maxWallStepUs);
    _lastWallUs = wallTimeUs;

    final stepUs = (dtWallUs * validSpeed).round();
    final predictedUs = _visualUs + stepUs;
    final errorUs = audioUs - predictedUs;

    if (errorUs.abs() > _hardSyncThresholdUs) {
      _lastRawOutputUs = rawUs;
      _visualUs = audioUs;
      return Duration(microseconds: _visualUs);
    }

    if (rawUs != _lastRawOutputUs) {
      _lastRawOutputUs = rawUs;
      final maxDelta = (stepUs * _maxCorrectionRatio).round();
      final rawCorrection = (errorUs * _phaseLockGain).round();
      final clampedCorrection = maxDelta > 0
          ? rawCorrection.clamp(-maxDelta, maxDelta)
          : 0;
      final candidate = predictedUs + clampedCorrection;
      _visualUs = candidate < _visualUs ? _visualUs : candidate;
    } else {
      _visualUs = predictedUs;
    }

    return Duration(microseconds: _visualUs);
  }
}
