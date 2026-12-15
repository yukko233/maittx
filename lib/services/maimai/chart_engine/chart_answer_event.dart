import 'package:maittx/services/maimai/simai_chart_parser.dart';

enum ChartAnswerEventKind {
  tap,
  exTap,
  breakNote,
  holdHead,
  holdTail,
  touch,
  touchHoldHead,
  touchHoldTail,
  slideHead,

  /// Slide travel whoosh (スライド判定サウンド), starts when the star begins
  /// moving along the path.
  slideWhoosh,

  /// Break-slide travel whoosh (`SE_GAME_BREAKSLIDE`), single official sound.
  breakSlideWhoosh,
}

/// Official maimai DX judgement sounds backing the chart-preview answer
/// ticks. Extracted from Mai2Cue.acb (`SE_GAME_*` cues), see
/// D:\maimaireverse\README.md.
enum ChartAnswerSound {
  /// `SE_GAME_PERFECT` family; the tap success sound has 8 selectable
  /// variants (game option タップ成功音 Se1..Se8), chosen by the user.
  /// Touch notes play this too (正解音), per preview convention.
  tap,
  ex,
  breakNote,

  /// `SE_GAME_SLIDE_0000NN` family; 31 selectable variants
  /// (game option スライド判定サウンド).
  slide,

  /// `SE_GAME_BREAKSLIDE`; only one official variant exists.
  breakSlide,

  /// Official answer/guide tick (`SE_GAME_ANSWER`): the game plays it at
  /// every note's true timing when the answer-sound option is enabled
  /// (GameCtrl -> GameSingleCueCtrl.AnsSE), on top of the judgement sounds.
  answerTick,
}

/// All answer-sound causes at the same microsecond that share one output
/// sound form one output voice; distinct sounds stay separate voices,
/// matching the game playing one judgement SE per note.
class ChartAnswerEvent {
  ChartAnswerEvent({
    required this.time,
    required Set<ChartAnswerEventKind> kinds,
    Duration? end,
  }) : kinds = Set.unmodifiable(kinds),
       end = end ?? time,
       sounds = Set.unmodifiable(_soundsFor(kinds));

  final Duration time;

  /// Chart-time of the travel whoosh's path end; always the same as [time]
  /// for instantaneous judgement ticks. Whooshes play the full official clip
  /// (PlayGameSingleSe semantics) — this field only documents the path span.
  final Duration end;
  final Set<ChartAnswerEventKind> kinds;
  final Set<ChartAnswerSound> sounds;

  static const Set<ChartAnswerEventKind> _whooshKinds = {
    ChartAnswerEventKind.slideWhoosh,
    ChartAnswerEventKind.breakSlideWhoosh,
  };

  /// Sound(s) each note kind contributes, mirroring the game's
  /// GameSingleCueCtrl.PlayJudgeSe dispatch:
  /// - EX notes play only the EX judgement SE (never the tap success SE).
  /// - Touch notes are judged with the tap success SE (正解音).
  /// - A break slide plays SE_GAME_BREAKSLIDE and the selected slide whoosh
  ///   together (GameSingleCueCtrl lines "BreakSlideTouchSE" branch).
  static const Map<ChartAnswerEventKind, Set<ChartAnswerSound>> _soundsOfKind =
      {
        ChartAnswerEventKind.tap: {ChartAnswerSound.tap},
        ChartAnswerEventKind.exTap: {ChartAnswerSound.ex},
        ChartAnswerEventKind.breakNote: {ChartAnswerSound.breakNote},
        ChartAnswerEventKind.holdHead: {ChartAnswerSound.tap},
        ChartAnswerEventKind.holdTail: {ChartAnswerSound.tap},
        ChartAnswerEventKind.touch: {ChartAnswerSound.tap},
        ChartAnswerEventKind.touchHoldHead: {ChartAnswerSound.tap},
        ChartAnswerEventKind.touchHoldTail: {ChartAnswerSound.tap},
        ChartAnswerEventKind.slideHead: {ChartAnswerSound.tap},
        ChartAnswerEventKind.slideWhoosh: {ChartAnswerSound.slide},
        ChartAnswerEventKind.breakSlideWhoosh: {
          ChartAnswerSound.breakSlide,
          ChartAnswerSound.slide,
        },
      };

  static Set<ChartAnswerSound> _soundsFor(Set<ChartAnswerEventKind> kinds) {
    final result = <ChartAnswerSound>{
      for (final kind in kinds) ..._soundsOfKind[kind]!,
    };
    // The official answer tick (SE_GAME_ANSWER) fires at the true timing of
    // every note that is judgeable; pure slide-trail notes are excluded
    // (GameCtrl only reserves AnsSE for !note.type.isAllSlide()).
    if (kinds.any((kind) => !_whooshKinds.contains(kind))) {
      result.add(ChartAnswerSound.answerTick);
    }
    return result;
  }
}

class ChartAnswerEventBuilder {
  const ChartAnswerEventBuilder();

  List<ChartAnswerEvent> build(SimaiChart chart) {
    final events = <int, Set<ChartAnswerEventKind>>{};
    final whooshEnds = <int, int>{};

    void add(double seconds, ChartAnswerEventKind kind) {
      if (!seconds.isFinite) return;
      final microseconds = (seconds * Duration.microsecondsPerSecond).round();
      events
          .putIfAbsent(microseconds, () => <ChartAnswerEventKind>{})
          .add(kind);
    }

    // A travel whoosh fades at the end of the slide path instead of being a
    // tick; remember the longest travel end per timestamp.
    void addTravel(double startSeconds, double endSeconds, bool isBreak) {
      if (!startSeconds.isFinite) return;
      final start = (startSeconds * Duration.microsecondsPerSecond).round();
      final end = endSeconds.isFinite
          ? (endSeconds * Duration.microsecondsPerSecond).round()
          : start;
      add(
        startSeconds,
        isBreak
            ? ChartAnswerEventKind.breakSlideWhoosh
            : ChartAnswerEventKind.slideWhoosh,
      );
      final previous = whooshEnds[start];
      if (previous == null || end > previous) whooshEnds[start] = end;
    }

    for (final note in chart.notes) {
      switch (note.kind) {
        case SimaiNoteKind.tap:
          add(
            note.time,
            note.isEx ? ChartAnswerEventKind.exTap : ChartAnswerEventKind.tap,
          );
        case SimaiNoteKind.breakNote:
          add(note.time, ChartAnswerEventKind.breakNote);
        case SimaiNoteKind.hold:
          add(note.time, ChartAnswerEventKind.holdHead);
          add(note.time + note.duration, ChartAnswerEventKind.holdTail);
        case SimaiNoteKind.touch:
          add(note.time, ChartAnswerEventKind.touch);
        case SimaiNoteKind.touchHold:
          add(note.time, ChartAnswerEventKind.touchHoldHead);
          add(note.time + note.duration, ChartAnswerEventKind.touchHoldTail);
        case SimaiNoteKind.slide:
          if (note.headlessMode == null && note.isStar) {
            add(
              note.time,
              note.isEx
                  ? ChartAnswerEventKind.exTap
                  : ChartAnswerEventKind.slideHead,
            );
            final pathCount = note.slidePaths.isEmpty
                ? 1
                : note.slidePaths.length;
            for (var pathIndex = 0; pathIndex < pathCount; pathIndex++) {
              final delay = pathIndex < note.slideDelays.length
                  ? note.slideDelays[pathIndex]
                  : note.delay;
              final duration = pathIndex < note.slideDurations.length
                  ? note.slideDurations[pathIndex]
                  : note.duration;
              final isBreak = pathIndex < note.slideBreaks.length
                  ? note.slideBreaks[pathIndex]
                  : note.isBreak;
              addTravel(note.time + delay, note.time + delay + duration, isBreak);
            }
          }
      }
    }

    final times = events.keys.toList()..sort();
    return List.unmodifiable(
      times.map(
        (microseconds) => ChartAnswerEvent(
          time: Duration(microseconds: microseconds),
          kinds: events[microseconds]!,
          end: whooshEnds.containsKey(microseconds)
              ? Duration(microseconds: whooshEnds[microseconds]!)
              : null,
        ),
      ),
    );
  }
}

/// Engine timestamps are fixed at enqueue time. Changing offset or speed
/// must not move an already mixed hit back into the pending queue.
class ChartAnswerQueue {
  final Set<int> scheduled = {};
  final Map<int, Duration> _pending = {};

  void record(int index, Duration engineTime) {
    scheduled.add(index);
    _pending[index] = engineTime;
  }

  void advance(Duration mixerTime) {
    _pending.removeWhere((_, at) => at <= mixerTime);
  }

  Set<int> cancelPending(Duration mixerTime) {
    advance(mixerTime);
    final cancelled = _pending.keys.toSet();
    scheduled.removeAll(cancelled);
    _pending.clear();
    return cancelled;
  }

  void clear() {
    scheduled.clear();
    _pending.clear();
  }
}

class ChartAnswerSchedule {
  const ChartAnswerSchedule._();

  // The official clips under assets/chart/answer/ start on their first
  // transient; schedule it on the judgment timestamp exactly.
  static const Duration sourceLead = Duration.zero;
  static const Duration denseGap = Duration(milliseconds: 40);

  static Duration sourceStartTime(ChartAnswerEvent event, int offsetMs) =>
      event.time - sourceLead + Duration(milliseconds: offsetMs);

  /// Render-ahead can put the mixer clock ahead of the samples reaching the
  /// device. An event is late only after the output playhead has passed it.
  static bool isAheadOfOutput(Duration scheduledAt, Duration outputPlayhead) =>
      scheduledAt > outputPlayhead;

  static Duration? tailLimit({
    required List<ChartAnswerEvent> events,
    required int index,
    required double speed,
  }) {
    if (index + 1 >= events.length) return null;
    final gap = events[index + 1].time - events[index].time;
    if (gap <= Duration.zero || gap >= denseGap) return null;
    final validSpeed = speed.isFinite && speed > 0 ? speed : 1;
    return Duration(microseconds: (gap.inMicroseconds / validSpeed).round());
  }

  static List<int> selectIndexes({
    required List<ChartAnswerEvent> events,
    required Duration chartPosition,
    required Duration throughChartPosition,
    required int offsetMs,
    required Set<int> alreadyScheduled,
    Set<int> replacing = const {},
    required int maxVoices,
  }) {
    if (maxVoices <= 0 || throughChartPosition <= chartPosition) {
      return const [];
    }
    final result = <int>[];
    for (var index = 0; index < events.length; index++) {
      final event = events[index];
      if (event.time > throughChartPosition) break;
      if (alreadyScheduled.contains(index)) continue;
      // A delayed hit can still be pending after its judgment time. Only
      // requeue such hits during a live edit, never when seeking past them.
      if (event.time <= chartPosition && !replacing.contains(index)) continue;
      if (sourceStartTime(event, offsetMs) <= chartPosition) continue;
      result.add(index);
      if (result.length == maxVoices) break;
    }
    return result;
  }
}
