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

  /// Normal slide travel whoosh (`slide.wav`), starts when the star begins
  /// moving along the path (MajdataPlay `SlideBase.PlaySFX`).
  slideWhoosh,

  /// Break-slide travel start (`slide_break_start.wav`), starts when the star
  /// begins moving along a break slide path (`NoteAudioManager.PlaySlideSound(true)`).
  breakSlideWhoosh,

  /// Break-slide completion judgement (`slide_break_slide.wav` + `break.wav`),
  /// fires at the end of a break slide path (`NoteAudioManager.PlayBreakSlideEndSound`).
  breakSlideEnd,

  /// Touch / TouchHold firework effect (`touch_hanabi.wav`).
  hanabi,
}

/// MajdataPlay judgement & guide sounds backing chart preview playback.
enum ChartAnswerSound {
  /// `tap_perfect.wav` (Tap / Hold head / TouchHold head / Star head).
  tap,

  /// `tap_ex.wav` (EX Tap / EX Hold head / EX Star head).
  ex,

  /// `break_tap.wav` (Break judgement strike paired with [breakNote]).
  breakTap,

  /// `break.wav` (Break Perfect sparkle & Break Slide completion sparkle).
  breakNote,

  /// `slide.wav` (normal slide travel sound).
  slide,

  /// `slide_break_start.wav` (break slide travel start sound).
  breakSlide,

  /// `slide_break_slide.wav` (break slide completion sound).
  breakSlideEnd,

  /// `touch.wav` (normal Touch judgement sound).
  touch,

  /// `touch_hanabi.wav` (Touch / TouchHold firework effect).
  hanabi,

  /// `touch_Hold_riser.wav` (sustained riser while a TouchHold is held).
  touchHoldRiser,

  /// `answer.wav` (MajdataPlay answer guide tick at note judgment times).
  answerTick,
}

/// Active interval of a TouchHold note on the chart timeline, driving
/// MajdataPlay's `touch_Hold_riser.wav` sound.
class ChartTouchHoldSpan {
  const ChartTouchHoldSpan({required this.start, required this.end});

  final Duration start;
  final Duration end;
}

/// All answer-sound causes at the same microsecond that share one output
/// sound form one output channel onset; distinct sounds overlap freely,
/// mirroring MajdataPlay's `NoteAudioManager`.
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
  /// for instantaneous judgement ticks.
  final Duration end;
  final Set<ChartAnswerEventKind> kinds;
  final Set<ChartAnswerSound> sounds;

  /// Event kinds that do not emit the guide tick (`answer.wav`), matching
  /// MajdataPlay `NoteAudioManager.GenerateLegacyAnswerSchedule` (slides and
  /// secondary effects never trigger `answer.wav` by themselves).
  static const Set<ChartAnswerEventKind> _nonAnswerKinds = {
    ChartAnswerEventKind.slideWhoosh,
    ChartAnswerEventKind.breakSlideWhoosh,
    ChartAnswerEventKind.breakSlideEnd,
    ChartAnswerEventKind.hanabi,
  };

  /// Sound(s) each note kind contributes, matching MajdataPlay's
  /// `NoteAudioManager` / `TapDrop` / `HoldDrop` / `TouchDrop` / `SlideBase`:
  /// - Break tap/star/hold/touch plays `break_tap.wav` + `break.wav`.
  /// - EX tap/star/hold plays only `tap_ex.wav`.
  /// - Hold / TouchHold tails emit only `answer.wav` (no tap sound on release).
  /// - Normal Touch plays `touch.wav` (plus `touch_hanabi.wav` if firework).
  /// - Normal Slide plays `slide.wav` at travel start; Break Slide plays
  ///   `slide_break_start.wav` at travel start and `slide_break_slide.wav` +
  ///   `break.wav` at travel end.
  static const Map<ChartAnswerEventKind, Set<ChartAnswerSound>> _soundsOfKind =
      {
        ChartAnswerEventKind.tap: {ChartAnswerSound.tap},
        ChartAnswerEventKind.exTap: {ChartAnswerSound.ex},
        ChartAnswerEventKind.breakNote: {
          ChartAnswerSound.breakTap,
          ChartAnswerSound.breakNote,
        },
        ChartAnswerEventKind.holdHead: {ChartAnswerSound.tap},
        ChartAnswerEventKind.holdTail: {},
        ChartAnswerEventKind.touch: {ChartAnswerSound.touch},
        ChartAnswerEventKind.touchHoldHead: {ChartAnswerSound.tap},
        ChartAnswerEventKind.touchHoldTail: {},
        ChartAnswerEventKind.slideHead: {ChartAnswerSound.tap},
        ChartAnswerEventKind.slideWhoosh: {ChartAnswerSound.slide},
        ChartAnswerEventKind.breakSlideWhoosh: {ChartAnswerSound.breakSlide},
        ChartAnswerEventKind.breakSlideEnd: {
          ChartAnswerSound.breakSlideEnd,
          ChartAnswerSound.breakNote,
        },
        ChartAnswerEventKind.hanabi: {ChartAnswerSound.hanabi},
      };

  static Set<ChartAnswerSound> _soundsFor(Set<ChartAnswerEventKind> kinds) {
    final result = <ChartAnswerSound>{
      for (final kind in kinds) ..._soundsOfKind[kind]!,
    };
    if (kinds.any((kind) => !_nonAnswerKinds.contains(kind))) {
      result.add(ChartAnswerSound.answerTick);
    }
    return result;
  }
}

class ChartAnswerEventBuilder {
  const ChartAnswerEventBuilder();

  /// Minimum hold duration (1 frame at 60 Hz) required to emit a release
  /// answer tick, matching MajdataPlay `NoteAudioManager.cs:534`.
  static const double minHoldTailSeconds = 1.0 / 60.0;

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
      if (isBreak && endSeconds.isFinite) {
        add(endSeconds, ChartAnswerEventKind.breakSlideEnd);
      }
    }

    for (final note in chart.notes) {
      switch (note.kind) {
        case SimaiNoteKind.tap:
          add(
            note.time,
            note.isBreak
                ? ChartAnswerEventKind.breakNote
                : note.isEx
                ? ChartAnswerEventKind.exTap
                : ChartAnswerEventKind.tap,
          );
        case SimaiNoteKind.breakNote:
          add(note.time, ChartAnswerEventKind.breakNote);
        case SimaiNoteKind.hold:
          add(
            note.time,
            note.isBreak
                ? ChartAnswerEventKind.breakNote
                : note.isEx
                ? ChartAnswerEventKind.exTap
                : ChartAnswerEventKind.holdHead,
          );
          if (note.duration >= minHoldTailSeconds) {
            add(note.time + note.duration, ChartAnswerEventKind.holdTail);
          }
        case SimaiNoteKind.touch:
          add(
            note.time,
            note.isBreak
                ? ChartAnswerEventKind.breakNote
                : ChartAnswerEventKind.touch,
          );
          if (note.hasFirework) {
            add(note.time, ChartAnswerEventKind.hanabi);
          }
        case SimaiNoteKind.touchHold:
          add(
            note.time,
            note.isBreak
                ? ChartAnswerEventKind.breakNote
                : note.isEx
                ? ChartAnswerEventKind.exTap
                : ChartAnswerEventKind.touchHoldHead,
          );
          if (note.duration >= minHoldTailSeconds) {
            add(note.time + note.duration, ChartAnswerEventKind.touchHoldTail);
            if (note.hasFirework) {
              add(note.time + note.duration, ChartAnswerEventKind.hanabi);
            }
          } else if (note.hasFirework) {
            add(note.time, ChartAnswerEventKind.hanabi);
          }
        case SimaiNoteKind.slide:
          if (note.headlessMode == null && note.isStar) {
            add(
              note.time,
              note.isBreak
                  ? ChartAnswerEventKind.breakNote
                  : note.isEx
                  ? ChartAnswerEventKind.exTap
                  : ChartAnswerEventKind.slideHead,
            );
          }
          if (note.slidePaths.isNotEmpty || note.duration > 0) {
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
              addTravel(
                note.time + delay,
                note.time + delay + duration,
                isBreak,
              );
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

  /// Collects and merges active TouchHold intervals for `touch_Hold_riser.wav`,
  /// matching MajdataPlay's single-riser gating in `NoteAudioManager.OnLateUpdate`.
  List<ChartTouchHoldSpan> buildTouchHoldSpans(SimaiChart chart) {
    final raw = <ChartTouchHoldSpan>[];
    for (final note in chart.notes) {
      if (note.kind != SimaiNoteKind.touchHold) continue;
      if (!note.time.isFinite || !note.duration.isFinite) continue;
      if (note.duration < minHoldTailSeconds) continue;
      final startUs = (note.time * Duration.microsecondsPerSecond).round();
      final endUs =
          ((note.time + note.duration) * Duration.microsecondsPerSecond)
              .round();
      if (endUs <= startUs) continue;
      raw.add(
        ChartTouchHoldSpan(
          start: Duration(microseconds: startUs),
          end: Duration(microseconds: endUs),
        ),
      );
    }
    if (raw.length <= 1) return List.unmodifiable(raw);
    raw.sort((a, b) => a.start.compareTo(b.start));
    final merged = <ChartTouchHoldSpan>[raw.first];
    for (var i = 1; i < raw.length; i++) {
      final prev = merged.last;
      final cur = raw[i];
      if (cur.start <= prev.end) {
        if (cur.end > prev.end) {
          merged[merged.length - 1] = ChartTouchHoldSpan(
            start: prev.start,
            end: cur.end,
          );
        }
      } else {
        merged.add(cur);
      }
    }
    return List.unmodifiable(merged);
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
  static const Duration minTailDuration = Duration(milliseconds: 12);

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
    final raw = Duration(microseconds: (gap.inMicroseconds / validSpeed).round());
    return raw < minTailDuration ? minTailDuration : raw;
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
    var low = 0;
    var high = events.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (sourceStartTime(events[mid], offsetMs) <= chartPosition) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    for (var index = low; index < events.length; index++) {
      final event = events[index];
      final playAt = sourceStartTime(event, offsetMs);
      if (playAt > throughChartPosition) break;
      if (alreadyScheduled.contains(index)) continue;
      // A delayed hit can still be pending after its judgment time. Only
      // requeue such hits during a live edit, never when seeking past them.
      if (event.time <= chartPosition && !replacing.contains(index)) continue;
      if (playAt <= chartPosition) continue;
      result.add(index);
      if (result.length == maxVoices) break;
    }
    return result;
  }
}
