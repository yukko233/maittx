enum PreviewAudioPhase {
  loading,
  paused,
  starting,
  playing,
  visualOnly,
  failed,
  disposed,
}

enum PreviewClockSource { outputPlayhead, visualOnlyWallClock, frozen }

class PreviewAudioFrame {
  const PreviewAudioFrame({
    required this.chartPosition,
    required this.phase,
    required this.clockSource,
    required this.outputLatency,
    required this.musicEnded,
  });

  final Duration chartPosition;
  final PreviewAudioPhase phase;
  final PreviewClockSource clockSource;
  final Duration outputLatency;
  final bool musicEnded;
}
