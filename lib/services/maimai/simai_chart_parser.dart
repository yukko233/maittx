enum SimaiNoteKind { tap, breakNote, hold, slide, touch, touchHold }

class SimaiBpmEvent {
  final double beat;
  final double bpm;

  const SimaiBpmEvent({required this.beat, required this.bpm});
}

class SimaiDivisorEvent {
  final double beat;
  final double divisor;

  const SimaiDivisorEvent({required this.beat, required this.divisor});
}

class SimaiSlideSegment {
  final String type;
  final int start;
  final int end;
  final int? middle;

  const SimaiSlideSegment({
    required this.type,
    required this.start,
    required this.end,
    this.middle,
  });
}

class SimaiChartNote {
  final SimaiNoteKind kind;
  final double time;

  /// 音符在 Simai 时间轴上的拍号，用于 DDR 节拍配色。
  final double timing;
  final double duration;
  final double delay;
  final int? lane;
  final String? touchPosition;
  final bool isBreak;
  final bool isEx;
  final bool isStar;
  final bool isSpinningStar;
  final String? headlessMode;
  final bool slideHeadAsTap;
  final bool hasFirework;
  final bool isSimultaneous;
  final bool hasSimultaneousSlide;
  final double hiSpeed;
  final List<SimaiSlideSegment> slideSegments;
  final List<List<SimaiSlideSegment>> slidePaths;
  final List<double> slideDelays;
  final List<double> slideDurations;
  final List<bool> slideBreaks;

  const SimaiChartNote({
    required this.kind,
    required this.time,
    this.timing = 0,
    this.duration = 0,
    this.delay = 0,
    this.lane,
    this.touchPosition,
    this.isBreak = false,
    this.isEx = false,
    this.isStar = false,
    this.isSpinningStar = false,
    this.headlessMode,
    this.slideHeadAsTap = false,
    this.hasFirework = false,
    this.isSimultaneous = false,
    this.hasSimultaneousSlide = false,
    this.hiSpeed = 1,
    this.slideSegments = const [],
    this.slidePaths = const [],
    this.slideDelays = const [],
    this.slideDurations = const [],
    this.slideBreaks = const [],
  });

  double get endTime {
    if (slidePaths.isEmpty) return time + delay + duration;
    var latest = time;
    for (var index = 0; index < slidePaths.length; index++) {
      final pathDelay = index < slideDelays.length ? slideDelays[index] : delay;
      final pathDuration =
          index < slideDurations.length ? slideDurations[index] : duration;
      latest =
          latest > time + pathDelay + pathDuration
              ? latest
              : time + pathDelay + pathDuration;
    }
    return latest;
  }
}

class SimaiChartNoteCounts {
  final int tap;
  final int hold;
  final int slide;
  final int touch;
  final int breakProtected;
  final int breakUnprotected;

  const SimaiChartNoteCounts({
    required this.tap,
    required this.hold,
    required this.slide,
    required this.touch,
    required this.breakProtected,
    required this.breakUnprotected,
  });

  int get breakNote => breakProtected + breakUnprotected;

  int get all => tap + hold + slide + touch + breakNote;
}

class _SimaiChartNoteCompletionTimes {
  final List<double> tap;
  final List<double> hold;
  final List<double> slide;
  final List<double> touch;
  final List<double> breakProtected;
  final List<double> breakUnprotected;

  const _SimaiChartNoteCompletionTimes({
    required this.tap,
    required this.hold,
    required this.slide,
    required this.touch,
    required this.breakProtected,
    required this.breakUnprotected,
  });
}

class SimaiChart {
  final String title;
  final String artist;
  final String designer;
  final double bpm;
  final double firstSeconds;
  final double duration;
  final int inoteNumber;
  final double leadInSeconds;
  final List<SimaiChartNote> notes;
  final List<SimaiBpmEvent> bpmEvents;
  final List<SimaiDivisorEvent> divisorEvents;

  late final List<SimaiBpmEvent> _sortedBpmEvents = [...bpmEvents]
    ..sort((a, b) => a.beat.compareTo(b.beat));
  late final List<SimaiDivisorEvent> _sortedDivisorEvents = [...divisorEvents]
    ..sort((a, b) => a.beat.compareTo(b.beat));
  late final List<({double beat, double seconds, double bpm})> _bpmTimeline =
      _buildBpmTimeline();
  late final List<double> _completedNoteTimes = _buildCompletedNoteTimes();
  late final List<double> _completedBreakTimes = _buildCompletedBreakTimes();
  late final List<double> _completedBreakWithoutExTimes =
      _buildCompletedBreakWithoutExTimes();
  late final int _cachedNoteCount = _calculateNoteCount();
  late final int _cachedBreakCount = _calculateBreakCount();
  late final SimaiChartNoteCounts noteCounts = _calculateNoteCounts();
  late final _SimaiChartNoteCompletionTimes _completedNoteTypeTimes =
      _buildCompletedNoteTypeTimes();

  SimaiChart({
    required this.title,
    required this.artist,
    required this.designer,
    required this.bpm,
    required this.firstSeconds,
    required this.duration,
    required this.inoteNumber,
    required this.leadInSeconds,
    required this.notes,
    this.bpmEvents = const [],
    this.divisorEvents = const [],
  });

  /// A normal slide contains both a star head and a slide judgment.
  int get noteCount => _cachedNoteCount;

  int get breakCount => _cachedBreakCount;

  int get breakCountWithoutEx => _completedBreakWithoutExTimes.length;

  /// LXNS 的连击 HUD 按判定完成时刻递增：Hold/Touch Hold 记在尾部，
  /// Slide 则分别记录可见头部和每条路径的尾部。
  int completedNoteCountAt(double chartSeconds) {
    return _upperBound(_completedNoteTimes, chartSeconds);
  }

  int completedBreakCountAt(double chartSeconds) {
    return _upperBound(_completedBreakTimes, chartSeconds);
  }

  int completedBreakCountWithoutExAt(double chartSeconds) =>
      _upperBound(_completedBreakWithoutExTimes, chartSeconds);

  SimaiChartNoteCounts completedNoteCountsAt(double chartSeconds) {
    return SimaiChartNoteCounts(
      tap: _upperBound(_completedNoteTypeTimes.tap, chartSeconds),
      hold: _upperBound(_completedNoteTypeTimes.hold, chartSeconds),
      slide: _upperBound(_completedNoteTypeTimes.slide, chartSeconds),
      touch: _upperBound(_completedNoteTypeTimes.touch, chartSeconds),
      breakProtected: _upperBound(
        _completedNoteTypeTimes.breakProtected,
        chartSeconds,
      ),
      breakUnprotected: _upperBound(
        _completedNoteTypeTimes.breakUnprotected,
        chartSeconds,
      ),
    );
  }

  double bpmAt(double chartSeconds) {
    final timeline = _bpmTimeline;
    if (timeline.isEmpty) return bpm;
    final beat = beatAt(chartSeconds);
    var low = 0;
    var high = timeline.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (timeline[mid].beat <= beat) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low == 0 ? bpm : timeline[low - 1].bpm;
  }

  double beatAt(double chartSeconds) {
    if (chartSeconds <= 0) return 0;
    final timeline = _bpmTimeline;
    if (timeline.isEmpty) return chartSeconds * bpm / 60;
    var low = 0;
    var high = timeline.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (timeline[mid].seconds < chartSeconds) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    if (low == 0) {
      return chartSeconds * bpm / 60;
    }
    final event = timeline[low - 1];
    return event.beat + (chartSeconds - event.seconds) * event.bpm / 60;
  }

  double secondsAtBeat(double targetBeat) {
    if (targetBeat <= 0) return 0;
    final timeline = _bpmTimeline;
    if (timeline.isEmpty) return targetBeat * 60 / bpm;
    var low = 0;
    var high = timeline.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (timeline[mid].beat < targetBeat) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    if (low == 0) {
      return targetBeat * 60 / bpm;
    }
    final event = timeline[low - 1];
    return event.seconds + (targetBeat - event.beat) * 60 / event.bpm;
  }

  double divisorAt(double chartSeconds) {
    final events = _sortedDivisorEvents;
    if (events.isEmpty) return 4.0;
    final beat = beatAt(chartSeconds);
    var low = 0;
    var high = events.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (events[mid].beat <= beat) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low == 0 ? 4.0 : events[low - 1].divisor;
  }

  List<({double beat, double seconds, double bpm})> _buildBpmTimeline() {
    final timeline = <({double beat, double seconds, double bpm})>[];
    var beat = 0.0;
    var seconds = 0.0;
    var currentBpm = bpm;
    for (final event in _sortedBpmEvents) {
      if (event.beat > beat) {
        seconds += (event.beat - beat) * 60 / currentBpm;
        beat = event.beat;
      }
      currentBpm = event.bpm;
      timeline.add((beat: beat, seconds: seconds, bpm: currentBpm));
    }
    return timeline;
  }

  List<double> _buildCompletedNoteTimes() {
    final times = <double>[];
    for (final note in notes) {
      switch (note.kind) {
        case SimaiNoteKind.tap:
        case SimaiNoteKind.breakNote:
        case SimaiNoteKind.touch:
          times.add(note.time);
        case SimaiNoteKind.hold:
        case SimaiNoteKind.touchHold:
          times.add(note.time + note.duration);
        case SimaiNoteKind.slide:
          if (note.headlessMode == null) times.add(note.time);
          final pathCount =
              note.slidePaths.isEmpty ? 1 : note.slidePaths.length;
          for (var index = 0; index < pathCount; index++) {
            final delay =
                index < note.slideDelays.length
                    ? note.slideDelays[index]
                    : note.delay;
            final duration =
                index < note.slideDurations.length
                    ? note.slideDurations[index]
                    : note.duration;
            times.add(note.time + delay + duration);
          }
      }
    }
    times.sort();
    return times;
  }

  List<double> _buildCompletedBreakTimes() {
    final times = <double>[];
    for (final note in notes) {
      if (note.isBreak) times.add(note.time);
      if (note.kind != SimaiNoteKind.slide) continue;
      final pathCount = note.slidePaths.isEmpty ? 1 : note.slidePaths.length;
      for (var index = 0; index < pathCount; index++) {
        if (index >= note.slideBreaks.length || !note.slideBreaks[index]) {
          continue;
        }
        final delay =
            index < note.slideDelays.length
                ? note.slideDelays[index]
                : note.delay;
        final duration =
            index < note.slideDurations.length
                ? note.slideDurations[index]
                : note.duration;
        times.add(note.time + delay + duration);
      }
    }
    times.sort();
    return times;
  }

  List<double> _buildCompletedBreakWithoutExTimes() {
    final times = [
      for (final note in notes)
        if (note.isBreak && !note.isEx) note.time,
    ];
    times.sort();
    return times;
  }

  int _calculateNoteCount() {
    var count = 0;
    for (final note in notes) {
      count +=
          note.kind == SimaiNoteKind.slide
              ? (note.isStar
                  ? 1 + (note.slidePaths.isEmpty ? 1 : note.slidePaths.length)
                  : (note.slidePaths.isEmpty ? 1 : note.slidePaths.length))
              : 1;
    }
    return count;
  }

  int _calculateBreakCount() {
    var count = 0;
    for (final note in notes) {
      count += note.isBreak ? 1 : 0;
      if (note.kind == SimaiNoteKind.slide) {
        count += note.slideBreaks.where((isBreak) => isBreak).length;
      }
    }
    return count;
  }

  SimaiChartNoteCounts _calculateNoteCounts() {
    var tap = 0;
    var hold = 0;
    var slide = 0;
    var touch = 0;
    var breakProtected = 0;
    var breakUnprotected = 0;

    void addBreak(bool protected) {
      if (protected) {
        breakProtected++;
      } else {
        breakUnprotected++;
      }
    }

    for (final note in notes) {
      switch (note.kind) {
        case SimaiNoteKind.tap:
          if (note.isBreak) {
            addBreak(note.isEx);
          } else {
            tap++;
          }
        case SimaiNoteKind.breakNote:
          addBreak(note.isEx);
        case SimaiNoteKind.hold:
          if (note.isBreak) {
            addBreak(note.isEx);
          } else {
            hold++;
          }
        case SimaiNoteKind.touchHold:
          hold++;
        case SimaiNoteKind.touch:
          touch++;
        case SimaiNoteKind.slide:
          if (note.isStar) {
            if (note.isBreak) {
              addBreak(note.isEx);
            } else {
              tap++;
            }
          }
          final pathCount =
              note.slidePaths.isEmpty ? 1 : note.slidePaths.length;
          for (var index = 0; index < pathCount; index++) {
            final isBreak =
                index < note.slideBreaks.length && note.slideBreaks[index];
            if (isBreak) {
              addBreak(note.isEx);
            } else {
              slide++;
            }
          }
      }
    }

    return SimaiChartNoteCounts(
      tap: tap,
      hold: hold,
      slide: slide,
      touch: touch,
      breakProtected: breakProtected,
      breakUnprotected: breakUnprotected,
    );
  }

  _SimaiChartNoteCompletionTimes _buildCompletedNoteTypeTimes() {
    final tap = <double>[];
    final hold = <double>[];
    final slide = <double>[];
    final touch = <double>[];
    final breakProtected = <double>[];
    final breakUnprotected = <double>[];

    List<double> breakTimes(bool protected) {
      return protected ? breakProtected : breakUnprotected;
    }

    for (final note in notes) {
      switch (note.kind) {
        case SimaiNoteKind.tap:
          (note.isBreak ? breakTimes(note.isEx) : tap).add(note.time);
        case SimaiNoteKind.breakNote:
          breakTimes(note.isEx).add(note.time);
        case SimaiNoteKind.hold:
          (note.isBreak ? breakTimes(note.isEx) : hold).add(
            note.time + note.duration,
          );
        case SimaiNoteKind.touchHold:
          hold.add(note.time + note.duration);
        case SimaiNoteKind.touch:
          touch.add(note.time);
        case SimaiNoteKind.slide:
          if (note.isStar) {
            (note.isBreak ? breakTimes(note.isEx) : tap).add(note.time);
          }
          final pathCount =
              note.slidePaths.isEmpty ? 1 : note.slidePaths.length;
          for (var index = 0; index < pathCount; index++) {
            final delay =
                index < note.slideDelays.length
                    ? note.slideDelays[index]
                    : note.delay;
            final duration =
                index < note.slideDurations.length
                    ? note.slideDurations[index]
                    : note.duration;
            final isBreak =
                index < note.slideBreaks.length && note.slideBreaks[index];
            (isBreak ? breakTimes(note.isEx) : slide).add(
              note.time + delay + duration,
            );
          }
      }
    }

    for (final times in [
      tap,
      hold,
      slide,
      touch,
      breakProtected,
      breakUnprotected,
    ]) {
      times.sort();
    }
    return _SimaiChartNoteCompletionTimes(
      tap: tap,
      hold: hold,
      slide: slide,
      touch: touch,
      breakProtected: breakProtected,
      breakUnprotected: breakUnprotected,
    );
  }

  static int _upperBound(List<double> values, double target) {
    var low = 0;
    var high = values.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (values[middle] <= target) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }
}

class SimaiParseException implements Exception {
  final String message;

  const SimaiParseException(this.message);

  @override
  String toString() => message;
}

/// Parses the timing and the commonly used Simai note syntax into immutable
/// objects. Painting never reads or parses the source text again.
class SimaiChartParser {
  static final RegExp _slidePattern = RegExp(
    r'^([1-8])([bx?!@]*)([-><\^vpqszVw*].*)$',
    caseSensitive: false,
  );

  SimaiChart parse(String source, int inoteNumber) {
    final text = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final metadata = _readMetadata(text);
    final body = _readInote(text, inoteNumber);
    final firstBodyBpm = RegExp(r'^\s*\(([\d.]+)\)').firstMatch(body);
    final inlineBpm = RegExp(r'\(([\d.]+)\)').firstMatch(body);
    final initialBpm =
        double.tryParse(firstBodyBpm?.group(1) ?? '') ??
        double.tryParse(metadata['bpm'] ?? '') ??
        double.tryParse(inlineBpm?.group(1) ?? '');
    if (initialBpm == null || initialBpm <= 0) {
      throw const SimaiParseException('谱面缺少有效的 BPM');
    }

    final notes = <SimaiChartNote>[];
    final bpmEvents = <SimaiBpmEvent>[const SimaiBpmEvent(beat: 0, bpm: 120)];
    final divisorEvents = <SimaiDivisorEvent>[
      const SimaiDivisorEvent(beat: 0, divisor: 4),
    ];
    var bpm = initialBpm;
    var divisor = 4.0;
    var hiSpeed = 1.0;
    var time = 0.0;
    var beat = 0.0;
    bpmEvents[0] = SimaiBpmEvent(beat: 0, bpm: initialBpm);
    var position = 0;
    final bpmDirective = RegExp(r'\(([\d.]+)\)');
    final divisorDirective = RegExp(r'\{([\d.]+)\}');
    final speedDirective = RegExp(
      r'<HS\*([-+]?\d*\.?\d+)>',
      caseSensitive: false,
    );

    while (position < body.length) {
      while (position < body.length && _isWhitespace(body[position])) {
        position++;
      }
      if (position >= body.length) break;

      final slot = StringBuffer();
      while (position < body.length && body[position] != ',') {
        final character = body[position];
        final bpmMatch =
            character == '('
                ? bpmDirective.matchAsPrefix(body, position)
                : null;
        if (bpmMatch != null) {
          final value = double.tryParse(bpmMatch.group(1)!);
          if (value != null && value > 0) {
            bpm = value;
            final event = SimaiBpmEvent(beat: beat + 4, bpm: bpm);
            if (bpmEvents.isEmpty || bpmEvents.last.beat != event.beat) {
              bpmEvents.add(event);
            } else {
              bpmEvents[bpmEvents.length - 1] = event;
            }
          }
          position += bpmMatch.group(0)!.length;
          continue;
        }
        final divisorMatch =
            character == '{'
                ? divisorDirective.matchAsPrefix(body, position)
                : null;
        if (divisorMatch != null) {
          final value = double.tryParse(divisorMatch.group(1)!);
          if (value != null && value > 0) {
            divisor = value;
            final event = SimaiDivisorEvent(beat: beat + 4, divisor: divisor);
            if (divisorEvents.isEmpty ||
                divisorEvents.last.beat != event.beat) {
              divisorEvents.add(event);
            } else {
              divisorEvents[divisorEvents.length - 1] = event;
            }
          }
          position += divisorMatch.group(0)!.length;
          continue;
        }
        final speedMatch =
            character == '<'
                ? speedDirective.matchAsPrefix(body, position)
                : null;
        if (speedMatch != null) {
          hiSpeed = double.tryParse(speedMatch.group(1)!) ?? hiSpeed;
          position += speedMatch.group(0)!.length;
          continue;
        }
        if (!_isWhitespace(body[position])) slot.write(body[position]);
        position++;
      }

      final content = slot.toString().trim();
      if (content.isNotEmpty && content.toUpperCase() != 'E') {
        final groups = _splitNotes(content);
        // LXNS calculates simultaneity from the parsed judgment notes rather
        // than from the number of slash-separated source groups. A group
        // containing only BREAK notes is not simultaneous, while a BREAK
        // together with a normal judgment is.
        final parsedGroups =
            groups
                .map(
                  (group) => _parseNote(
                    group.text,
                    time,
                    bpm,
                    hiSpeed,
                    false,
                    false,
                    group.delayed,
                    timing: beat,
                  ),
                )
                .toList();
        final parsedNotes = <SimaiChartNote>[];
        for (var index = 0; index < parsedGroups.length; index++) {
          if (!groups[index].delayed) {
            parsedNotes.addAll(parsedGroups[index]);
          }
        }
        final tapCount =
            parsedNotes
                .where((note) => note.kind != SimaiNoteKind.breakNote)
                .length;
        final breakCount =
            parsedNotes
                .where(
                  (note) =>
                      note.kind == SimaiNoteKind.breakNote ||
                      ((note.kind == SimaiNoteKind.hold ||
                              note.kind == SimaiNoteKind.slide) &&
                          note.isBreak),
                )
                .length;
        final simultaneous =
            tapCount >= 2 || (breakCount >= 1 && tapCount >= 1);
        final hasSimultaneousSlide =
            parsedGroups.asMap().entries.where((entry) {
              if (groups[entry.key].delayed) return false;
              final notes = entry.value;
              return notes.any((note) => note.kind == SimaiNoteKind.slide);
            }).length >=
            2;
        for (final group in groups) {
          notes.addAll(
            _parseNote(
              group.text,
              time,
              bpm,
              hiSpeed,
              !group.delayed && simultaneous,
              !group.delayed && hasSimultaneousSlide,
              group.delayed,
              timing: beat,
            ),
          );
        }
      }

      final safeDivisor = divisor > 0 ? divisor : 4;
      final beatIncrement = 4 / safeDivisor;
      beat += beatIncrement;
      time += (60 / bpm) * beatIncrement;
      if (position < body.length && body[position] == ',') position++;
    }

    notes.sort((a, b) => a.time.compareTo(b.time));
    final leadInSeconds = 240 / initialBpm;
    final shiftedNotes =
        notes
            .map(
              (note) => SimaiChartNote(
                kind: note.kind,
                time: note.time + leadInSeconds,
                timing: note.timing,
                duration: note.duration,
                delay: note.delay,
                lane: note.lane,
                touchPosition: note.touchPosition,
                isBreak: note.isBreak,
                isEx: note.isEx,
                isStar: note.isStar,
                isSpinningStar: note.isSpinningStar,
                headlessMode: note.headlessMode,
                slideHeadAsTap: note.slideHeadAsTap,
                hasFirework: note.hasFirework,
                isSimultaneous: note.isSimultaneous,
                hasSimultaneousSlide: note.hasSimultaneousSlide,
                hiSpeed: note.hiSpeed,
                slideSegments: note.slideSegments,
                slidePaths: note.slidePaths,
                slideDelays: note.slideDelays,
                slideDurations: note.slideDurations,
                slideBreaks: note.slideBreaks,
              ),
            )
            .toList();
    var duration = time + leadInSeconds;
    for (final note in shiftedNotes) {
      if (note.endTime + 1 > duration) duration = note.endTime + 1;
    }

    return SimaiChart(
      title: metadata['title'] ?? '',
      artist: metadata['artist'] ?? '',
      designer: metadata['des_$inoteNumber'] ?? metadata['des'] ?? '',
      bpm: initialBpm,
      firstSeconds: double.tryParse(metadata['first'] ?? '') ?? 0,
      duration: duration,
      inoteNumber: inoteNumber,
      leadInSeconds: leadInSeconds,
      notes: List.unmodifiable(shiftedNotes),
      bpmEvents: List.unmodifiable(bpmEvents),
      divisorEvents: List.unmodifiable(divisorEvents),
    );
  }

  Map<String, String> _readMetadata(String text) {
    final result = <String, String>{};
    for (final line in text.split('\n')) {
      final match = RegExp(r'^\s*&([^=]+)=(.*)$').firstMatch(line);
      if (match == null || match.group(1)!.toLowerCase().startsWith('inote_')) {
        continue;
      }
      result[match.group(1)!.trim().toLowerCase()] = match.group(2)!.trim();
    }
    return result;
  }

  String _readInote(String text, int inoteNumber) {
    final marker = 'inote_$inoteNumber';
    final result = StringBuffer();
    var collecting = false;
    for (final line in text.split('\n')) {
      final metadata = RegExp(r'^\s*&([^=]+)=(.*)$').firstMatch(line);
      if (metadata != null) {
        final key = metadata.group(1)!.trim().toLowerCase();
        if (key == marker) {
          collecting = true;
          result.writeln(metadata.group(2));
          continue;
        }
        if (collecting) break;
      } else if (collecting) {
        result.writeln(line);
      }
    }
    if (!collecting) {
      // LXNS also accepts legacy single-difficulty Simai files without an
      // &inote_N marker. In that format metadata stays metadata and every
      // other line is the chart body.
      for (final line in text.split('\n')) {
        if (!line.trimLeft().startsWith('&')) result.writeln(line);
      }
    }
    if (result.toString().trim().isEmpty) {
      throw SimaiParseException('找不到 &inote_$inoteNumber= 的谱面内容');
    }
    return result.toString();
  }

  List<_NoteGroup> _splitNotes(String content) {
    final result = <_NoteGroup>[];
    final current = StringBuffer();
    var depth = 0;
    var delayed = false;
    void flush() {
      final value = current.toString().trim();
      if (value.isNotEmpty) result.add(_NoteGroup(value, delayed));
      current.clear();
      delayed = false;
    }

    for (var index = 0; index < content.length; index++) {
      final char = content[index];
      if (char == '[') depth++;
      if (char == ']') depth--;
      if (depth == 0 && (char == '/' || char == '`')) {
        flush();
        delayed = char == '`';
      } else {
        current.write(char);
      }
    }
    flush();
    return result;
  }

  List<SimaiChartNote> _parseNote(
    String source,
    double time,
    double bpm,
    double hiSpeed,
    bool simultaneous,
    bool simultaneousSlide,
    bool delayed, {
    double? timing,
  }) {
    final noteTime = time + (delayed ? 0.001 : 0);
    final hold = RegExp(
      r'^(\d)[hbx]{1,3}\[(?:([\d.]+):([\d.]+)|#([\d.]+))\][bx]*$',
      caseSensitive: false,
    ).firstMatch(source);
    if (hold != null) {
      final lane = int.parse(hold.group(1)!);
      if (lane < 1 || lane > 8) return const [];
      return [
        SimaiChartNote(
          kind: SimaiNoteKind.hold,
          time: noteTime,
          timing: timing ?? 0,
          duration: _duration(hold.group(2), hold.group(3), hold.group(4), bpm),
          lane: lane,
          isBreak: source.toLowerCase().contains('b'),
          isEx: source.toLowerCase().contains('x'),
          isSimultaneous: simultaneous,
          hiSpeed: hiSpeed,
        ),
      ];
    }

    final touch = RegExp(
      r'^([ABCDE])(\d*)([hbfx]*)(?:\[(?:([\d.]+):([\d.]+)|#([\d.]+))\])?$',
      caseSensitive: false,
    ).firstMatch(source);
    if (touch != null) {
      final region = touch.group(1)!.toUpperCase();
      final number = touch.group(2)!;
      final modifiers = touch.group(3)!.toLowerCase();
      final position = '$region$number';
      final isHold = modifiers.contains('h');
      final hasDuration = touch.group(4) != null || touch.group(6) != null;
      final isTouchHold = isHold && hasDuration;
      final sensor = int.tryParse(number);
      final isValidTouch =
          region == 'C'
              ? number.isEmpty || number == '1' || number == '2'
              : (region == 'A' ||
                      region == 'B' ||
                      region == 'D' ||
                      region == 'E') &&
                  sensor != null &&
                  sensor >= 1 &&
                  sensor <= 8;
      if (!isValidTouch) return const [];
      return [
        SimaiChartNote(
          kind: isTouchHold ? SimaiNoteKind.touchHold : SimaiNoteKind.touch,
          time: noteTime,
          timing: timing ?? 0,
          duration:
              isTouchHold
                  ? _duration(
                    touch.group(4),
                    touch.group(5),
                    touch.group(6),
                    bpm,
                  )
                  : 0,
          touchPosition: position,
          isEx: modifiers.contains('x'),
          hasFirework: modifiers.contains('f'),
          isSimultaneous: simultaneous,
          hiSpeed: hiSpeed,
        ),
      ];
    }

    final slideMatch = _slidePattern.firstMatch(source);
    if (slideMatch != null) {
      final start = int.parse(slideMatch.group(1)!);
      final startModifiers = slideMatch.group(2)!.toLowerCase();
      final slideNotation = slideMatch.group(3)!;
      final paths = <List<SimaiSlideSegment>>[];
      final delays = <double>[];
      final durations = <double>[];
      final breaks = <bool>[];
      for (final pathSource in slideNotation.split('*')) {
        final timing = _slideTiming(pathSource, bpm);
        final segments = _slideSegments(start, pathSource);
        if (segments.isEmpty) continue;
        paths.add(List.unmodifiable(segments));
        delays.add(timing.delay);
        durations.add(timing.duration);
        breaks.add(
          RegExp(
                r'[-><\^vpqszVw]\d*b',
                caseSensitive: false,
              ).hasMatch(pathSource) ||
              RegExp(r'\]b', caseSensitive: false).hasMatch(pathSource),
        );
      }
      if (paths.isEmpty) return const [];
      return [
        SimaiChartNote(
          kind: SimaiNoteKind.slide,
          time: noteTime,
          timing: timing ?? 0,
          delay: delays.first,
          duration: durations.first,
          lane: start,
          // A modifier before the first path symbol belongs to the start
          // note.  Path BREAKs are tracked independently in slideBreaks.
          isBreak: startModifiers.contains('b'),
          isEx: source.toLowerCase().contains('x'),
          isStar:
              !startModifiers.contains('!') && !startModifiers.contains('?'),
          isSpinningStar: false,
          headlessMode:
              startModifiers.contains('!')
                  ? 'pop'
                  : startModifiers.contains('?')
                  ? 'fade'
                  : null,
          slideHeadAsTap:
              !startModifiers.contains('!') &&
              !startModifiers.contains('?') &&
              startModifiers.contains('@'),
          isSimultaneous: simultaneous,
          hasSimultaneousSlide: simultaneousSlide,
          hiSpeed: hiSpeed,
          slideSegments: paths.first,
          slidePaths: List.unmodifiable(paths),
          slideDelays: List.unmodifiable(delays),
          slideDurations: List.unmodifiable(durations),
          slideBreaks: List.unmodifiable(breaks),
        ),
      ];
    }

    if (RegExp(r'^[1-8]+$').hasMatch(source) && source.length > 1) {
      return source
          .split('')
          .map(
            (lane) => SimaiChartNote(
              kind: SimaiNoteKind.tap,
              time: noteTime,
              timing: timing ?? 0,
              lane: int.parse(lane),
              isSimultaneous: true,
              hiSpeed: hiSpeed,
            ),
          )
          .toList();
    }

    final tap = RegExp(
      r'^(\d)([bx$]*)$',
      caseSensitive: false,
    ).firstMatch(source);
    if (tap != null) {
      final modifiers = tap.group(2)!.toLowerCase();
      final starCount = modifiers.split(r'$').length - 1;
      final lane = int.parse(tap.group(1)!);
      if (lane < 1 || lane > 8) return const [];
      return [
        SimaiChartNote(
          kind:
              modifiers.contains('b')
                  ? SimaiNoteKind.breakNote
                  : SimaiNoteKind.tap,
          time: noteTime,
          timing: timing ?? 0,
          lane: lane,
          isBreak: modifiers.contains('b'),
          isEx: modifiers.contains('x'),
          isStar: starCount > 0,
          isSpinningStar: starCount >= 2,
          isSimultaneous: simultaneous,
          hiSpeed: hiSpeed,
        ),
      ];
    }
    return const [];
  }

  double _duration(
    String? divisor,
    String? beats,
    String? seconds,
    double bpm,
  ) {
    if (seconds != null) return double.parse(seconds);
    if (divisor == null || beats == null) return 0;
    return (240 / bpm) * double.parse(beats) / double.parse(divisor);
  }

  _SlideTiming _slideTiming(String source, double bpm) {
    final brackets = RegExp(r'\[([^\]]+)\]').allMatches(source).toList();
    if (brackets.isEmpty) return _SlideTiming(60 / bpm, 60 / bpm);

    // LXNS treats a path containing multiple timing markers as a complex
    // slide.  Its delay is always one beat; the V segment parser also uses
    // one beat (or two half-beats for a non-standard V) and consumes its
    // bracket without applying that value to the V itself.
    if (brackets.length > 1) {
      return _SlideTiming(60 / bpm, _complexSlideDuration(source, bpm));
    }

    var delay = 60 / bpm;
    var duration = 0.0;
    for (var index = 0; index < brackets.length; index++) {
      final value = brackets[index].group(1)!;
      final seconds = RegExp(r'^([\d.]+)##([\d.]+)$').firstMatch(value);
      final secondsOnly = RegExp(r'^#([\d.]+)$').firstMatch(value);
      final beats = RegExp(
        r'^(?:([\d.]+)#)?([\d.]+):([\d.]+)(?:##([\d.]+))?$',
      ).firstMatch(value);
      if (seconds != null) {
        if (index == 0) delay = double.parse(seconds.group(1)!);
        duration += double.parse(seconds.group(2)!);
      } else if (secondsOnly != null) {
        duration += double.parse(secondsOnly.group(1)!);
      } else if (beats != null) {
        if (index == 0 && beats.group(1) != null) {
          delay = 60 / double.parse(beats.group(1)!);
        }
        duration +=
            beats.group(4) != null
                ? double.parse(beats.group(4)!)
                : (240 / bpm) *
                    double.parse(beats.group(3)!) /
                    double.parse(beats.group(2)!);
      }
    }
    return _SlideTiming(delay, duration > 0 ? duration : 60 / bpm);
  }

  double _complexSlideDuration(String source, double bpm) {
    var index = 0;
    var duration = 0.0;
    final defaultDuration = 60 / bpm;

    while (index < source.length) {
      final character = source[index];
      String? pathType;
      if (index + 1 < source.length &&
          source[index + 1] == character &&
          (character == 'p' || character == 'q')) {
        pathType = '$character$character';
        index += 2;
      } else if ('-><^vpqszVw'.contains(character)) {
        pathType = character;
        index++;
      } else {
        index++;
        continue;
      }

      var number = StringBuffer();
      while (index < source.length && _isDigit(source[index])) {
        number.write(source[index]);
        index++;
      }

      if (pathType == 'V') {
        // parseSlideSegmentsWithTiming skips the V bracket and assigns one
        // beat in total, including the non-standard two-half-segment case.
        if (index < source.length && source[index] == '[') {
          final end = source.indexOf(']', index);
          if (end != -1) index = end + 1;
        }
        if (number.length >= 2) duration += defaultDuration;
        continue;
      }

      while (index < source.length &&
          (source[index].toLowerCase() == 'b' ||
              source[index].toLowerCase() == 'x')) {
        index++;
      }

      var segmentDuration = defaultDuration;
      if (index < source.length && source[index] == '[') {
        final end = source.indexOf(']', index);
        if (end != -1) {
          final value = source.substring(index + 1, end);
          final seconds = RegExp(r'^([\d.]+)##([\d.]+)$').firstMatch(value);
          final secondsOnly = RegExp(r'^#([\d.]+)$').firstMatch(value);
          final beats = RegExp(
            r'^(?:([\d.]+)#)?([\d.]+):([\d.]+)(?:##([\d.]+))?$',
          ).firstMatch(value);
          if (seconds != null) {
            segmentDuration = double.parse(seconds.group(2)!);
          } else if (secondsOnly != null) {
            segmentDuration = double.parse(secondsOnly.group(1)!);
          } else if (beats != null) {
            segmentDuration =
                beats.group(4) != null
                    ? double.parse(beats.group(4)!)
                    : (240 / bpm) *
                        double.parse(beats.group(3)!) /
                        double.parse(beats.group(2)!);
          }
          index = end + 1;
          while (index < source.length &&
              (source[index].toLowerCase() == 'b' ||
                  source[index].toLowerCase() == 'x')) {
            index++;
          }
        }
      }

      if (number.isNotEmpty) duration += segmentDuration;
    }

    return duration > 0 ? duration : defaultDuration;
  }

  bool _isDigit(String value) =>
      value.codeUnitAt(0) >= 48 && value.codeUnitAt(0) <= 57;

  List<SimaiSlideSegment> _slideSegments(int start, String source) {
    final result = <SimaiSlideSegment>[];
    var current = start;
    final expression = RegExp(r'V([1-8])([1-8])|(pp|qq|[><\^vpsqzw-])([1-8])');
    for (final match in expression.allMatches(source)) {
      if (match.group(1) != null) {
        final middle = int.parse(match.group(1)!);
        final end = int.parse(match.group(2)!);
        // LXNS only keeps V when the middle button is one of the two
        // adjacent corners and the destination is on that same half.  Other
        // V notations are rendered as two half-length straight segments.
        final clockwiseDistance = ((end - current) % 8 + 8) % 8;
        final leftCorner = ((current + 5) % 8) + 1;
        final rightCorner = ((current + 1) % 8) + 1;
        final isStandard =
            (middle == leftCorner &&
                clockwiseDistance >= 1 &&
                clockwiseDistance <= 4) ||
            (middle == rightCorner &&
                ((8 - clockwiseDistance) % 8) >= 1 &&
                ((8 - clockwiseDistance) % 8) <= 4);
        if (isStandard) {
          result.add(
            SimaiSlideSegment(
              type: 'V',
              start: current,
              middle: middle,
              end: end,
            ),
          );
        } else {
          result.addAll([
            SimaiSlideSegment(type: '-', start: current, end: middle),
            SimaiSlideSegment(type: '-', start: middle, end: end),
          ]);
        }
        current = end;
      } else {
        final end = int.parse(match.group(4)!);
        result.add(
          SimaiSlideSegment(type: match.group(3)!, start: current, end: end),
        );
        current = end;
      }
    }
    return result;
  }

  bool _isWhitespace(String value) =>
      value == ' ' || value == '\t' || value == '\n';
}

class _NoteGroup {
  final String text;
  final bool delayed;

  const _NoteGroup(this.text, this.delayed);
}

class _SlideTiming {
  final double delay;
  final double duration;

  const _SlideTiming(this.delay, this.duration);
}
