import 'dart:math' as math;
import 'dart:typed_data';

import 'package:maittx/services/maimai/chart_engine/chart_answer_event.dart';

/// 8-channel category volume levels for chart preview SFX mixing
/// (`answer`, `tapHold`, `breakSe`, `slide`, `breakSlide`, `ex`, `touch`,
/// `touchHold`). Each value is normalized to `[0.0, 1.0]`.
class ChartSfxVolumes {
  const ChartSfxVolumes({
    this.answer = 1.0,
    this.tapHold = 1.0,
    this.breakSe = 1.0,
    this.slide = 1.0,
    this.breakSlide = 1.0,
    this.ex = 1.0,
    this.touch = 1.0,
    this.touchHold = 1.0,
  });

  final double answer;
  final double tapHold;
  final double breakSe;
  final double slide;
  final double breakSlide;
  final double ex;
  final double touch;
  final double touchHold;

  double gainFor(ChartAnswerSound sound) => switch (sound) {
    ChartAnswerSound.answerTick => answer,
    ChartAnswerSound.tap => tapHold,
    ChartAnswerSound.breakTap || ChartAnswerSound.breakNote => breakSe,
    ChartAnswerSound.slide => slide,
    ChartAnswerSound.breakSlide || ChartAnswerSound.breakSlideEnd => breakSlide,
    ChartAnswerSound.ex => ex,
    ChartAnswerSound.touch || ChartAnswerSound.touchHoldRiser => touch,
    ChartAnswerSound.hanabi => touchHold,
  };

  Map<ChartAnswerSound, double> toSoundGains() => {
    for (final sound in ChartAnswerSound.values) sound: gainFor(sound),
  };

  ChartSfxVolumes copyWith({
    double? answer,
    double? tapHold,
    double? breakSe,
    double? slide,
    double? breakSlide,
    double? ex,
    double? touch,
    double? touchHold,
  }) => ChartSfxVolumes(
    answer: _clamp(answer ?? this.answer),
    tapHold: _clamp(tapHold ?? this.tapHold),
    breakSe: _clamp(breakSe ?? this.breakSe),
    slide: _clamp(slide ?? this.slide),
    breakSlide: _clamp(breakSlide ?? this.breakSlide),
    ex: _clamp(ex ?? this.ex),
    touch: _clamp(touch ?? this.touch),
    touchHold: _clamp(touchHold ?? this.touchHold),
  );

  static double _clamp(double value) =>
      (value.isFinite ? value : 1.0).clamp(0.0, 1.0).toDouble();

  @override
  bool operator ==(Object other) =>
      other is ChartSfxVolumes &&
      (other.answer - answer).abs() < 1e-6 &&
      (other.tapHold - tapHold).abs() < 1e-6 &&
      (other.breakSe - breakSe).abs() < 1e-6 &&
      (other.slide - slide).abs() < 1e-6 &&
      (other.breakSlide - breakSlide).abs() < 1e-6 &&
      (other.ex - ex).abs() < 1e-6 &&
      (other.touch - touch).abs() < 1e-6 &&
      (other.touchHold - touchHold).abs() < 1e-6;

  @override
  int get hashCode => Object.hash(
    answer,
    tapHold,
    breakSe,
    slide,
    breakSlide,
    ex,
    touch,
    touchHold,
  );
}

/// Decoded interleaved stereo float32 PCM clip at [sampleRate] Hz.
class ChartSfxPcm {
  const ChartSfxPcm({required this.samples, required this.sampleRate});

  /// Stereo interleaved samples (`L0, R0, L1, R1, ...`) in `[-1.0, 1.0]`.
  final Float32List samples;
  final int sampleRate;

  int get frameCount => samples.length >> 1;

  /// Decodes a RIFF/WAVE file (8/16/24/32-bit PCM or 32-bit IEEE float) into
  /// interleaved stereo float32 PCM at [targetSampleRate] Hz.
  static ChartSfxPcm? decodeWav(
    Uint8List bytes, {
    int targetSampleRate = ChartSfxTrackRenderer.defaultSampleRate,
  }) {
    if (bytes.length < 44) return null;
    if (bytes[0] != 0x52 ||
        bytes[1] != 0x49 ||
        bytes[2] != 0x46 ||
        bytes[3] != 0x46 ||
        bytes[8] != 0x57 ||
        bytes[9] != 0x41 ||
        bytes[10] != 0x56 ||
        bytes[11] != 0x45) {
      return null;
    }

    final data = ByteData.sublistView(bytes);
    var offset = 12;
    var audioFormat = 0;
    var channels = 0;
    var sampleRate = 0;
    var bitsPerSample = 0;
    var pcmOffset = -1;
    var pcmLength = 0;

    while (offset + 8 <= bytes.length) {
      final chunkId = String.fromCharCodes(bytes.sublist(offset, offset + 4));
      final chunkLength = data.getUint32(offset + 4, Endian.little);
      final chunkData = offset + 8;
      if (chunkData + chunkLength > bytes.length) break;
      if (chunkId == 'fmt ' && chunkLength >= 16) {
        audioFormat = data.getUint16(chunkData, Endian.little);
        channels = data.getUint16(chunkData + 2, Endian.little);
        sampleRate = data.getUint32(chunkData + 4, Endian.little);
        bitsPerSample = data.getUint16(chunkData + 14, Endian.little);
      } else if (chunkId == 'data') {
        pcmOffset = chunkData;
        pcmLength = chunkLength;
        break;
      }
      offset = chunkData + chunkLength + (chunkLength.isOdd ? 1 : 0);
    }

    if (pcmOffset < 0 || channels <= 0 || sampleRate <= 0) return null;
    if (audioFormat != 1 && audioFormat != 3) return null;
    final bytesPerSample = bitsPerSample >> 3;
    if (bytesPerSample <= 0) return null;
    final frameBytes = channels * bytesPerSample;
    final srcFrames = pcmLength ~/ frameBytes;
    if (srcFrames <= 0) {
      return ChartSfxPcm(samples: Float32List(0), sampleRate: targetSampleRate);
    }

    double readSample(int bytePos) {
      if (audioFormat == 3 && bitsPerSample == 32) {
        return data.getFloat32(bytePos, Endian.little).clamp(-1.0, 1.0);
      }
      return switch (bitsPerSample) {
        8 => (bytes[bytePos] - 128) / 128.0,
        16 => data.getInt16(bytePos, Endian.little) / 32768.0,
        24 => _readInt24(bytes, bytePos) / 8388608.0,
        32 => data.getInt32(bytePos, Endian.little) / 2147483648.0,
        _ => 0.0,
      };
    }

    final stereo = Float32List(srcFrames * 2);
    for (var frame = 0; frame < srcFrames; frame++) {
      final base = pcmOffset + frame * frameBytes;
      final left = readSample(base);
      final right = channels >= 2 ? readSample(base + bytesPerSample) : left;
      final outIdx = frame << 1;
      stereo[outIdx] = left;
      stereo[outIdx + 1] = right;
    }

    if (sampleRate == targetSampleRate) {
      return ChartSfxPcm(samples: stereo, sampleRate: targetSampleRate);
    }

    final dstFrames = math.max(
      1,
      (srcFrames * targetSampleRate / sampleRate).round(),
    );
    final resampled = Float32List(dstFrames * 2);
    final ratio = sampleRate / targetSampleRate;
    for (var i = 0; i < dstFrames; i++) {
      final srcPos = i * ratio;
      final idx0 = srcPos.floor();
      final idx1 = math.min(idx0 + 1, srcFrames - 1);
      final frac = srcPos - idx0;
      final s0 = idx0 << 1;
      final s1 = idx1 << 1;
      final d = i << 1;
      resampled[d] = stereo[s0] + (stereo[s1] - stereo[s0]) * frac;
      resampled[d + 1] = stereo[s0 + 1] + (stereo[s1 + 1] - stereo[s0 + 1]) * frac;
    }
    return ChartSfxPcm(samples: resampled, sampleRate: targetSampleRate);
  }

  static int _readInt24(Uint8List bytes, int offset) {
    final value =
        bytes[offset] | (bytes[offset + 1] << 8) | (bytes[offset + 2] << 16);
    return (value & 0x800000) != 0 ? value | ~0xFFFFFF : value;
  }
}

/// Pure-Dart sample-accurate streaming SFX mixer modeled directly on
/// TeamMajdata/MajdataPlay's `AnswerTrackRenderer` + `NoteAudioManager`:
///
/// - Each [ChartAnswerSound] owns an independent single-channel stream where a
///   subsequent onset restarts that channel while distinct sound kinds overlap
///   freely.
/// - Unlike a raw 0-sample channel reset (which clicks on high-energy sustained
///   clips such as `slide.wav` when cut at 167ms), interrupted voices apply a
///   short linear de-click fade-out (`4ms` percussive / `15ms` sustained).
/// - Master output applies a transparent soft-knee limiter above `0.80` so
///   dense multi-sound chords never hard-clip.
class ChartSfxTrackRenderer {
  ChartSfxTrackRenderer({
    required List<ChartAnswerEvent> events,
    required Map<ChartAnswerSound, ChartSfxPcm> clips,
    Map<ChartAnswerSound, double> soundGains = const {},
    List<ChartTouchHoldSpan> touchHoldSpans = const [],
    required this.startChartTime,
    required double speed,
    required this.answerOffsetMs,
    this.sampleRate = defaultSampleRate,
  }) : speed = speed.isFinite && speed > 0 ? speed : 1.0,
       _streams = _buildStreams(
         events: events,
         clips: clips,
         soundGains: soundGains,
         startChartTime: startChartTime,
         speed: speed.isFinite && speed > 0 ? speed : 1.0,
         answerOffsetMs: answerOffsetMs,
         sampleRate: sampleRate,
       ),
       _riserStream = _buildRiserStream(
         spans: touchHoldSpans,
         clip: clips[ChartAnswerSound.touchHoldRiser],
         gain: soundGains[ChartAnswerSound.touchHoldRiser] ?? 1.0,
         startChartTime: startChartTime,
         speed: speed.isFinite && speed > 0 ? speed : 1.0,
         answerOffsetMs: answerOffsetMs,
         sampleRate: sampleRate,
       );

  static const int defaultSampleRate = 48000;

  /// Minimum spacing for `answer.wav` events on the chart timeline (1 frame at
  /// 60 Hz), matching MajdataPlay `NoteAudioManager.cs:592`.
  static const int _answerMergeGapUs = 16667;

  /// De-click linear fade-out applied when a same-channel onset interrupts a
  /// previous voice: 4ms for percussive ticks/taps, 15ms for sustained slides,
  /// breaks, fireworks, and TouchHold risers.
  static const double _percussiveFadeSeconds = 0.004;
  static const double _sustainedFadeSeconds = 0.015;

  static const Set<ChartAnswerSound> _sustainedSounds = {
    ChartAnswerSound.slide,
    ChartAnswerSound.breakSlide,
    ChartAnswerSound.breakSlideEnd,
    ChartAnswerSound.breakNote,
    ChartAnswerSound.hanabi,
  };

  final Duration startChartTime;
  final double speed;
  final int answerOffsetMs;
  final int sampleRate;
  final List<_SfxKindStream> _streams;
  final _RiserSpanStream? _riserStream;

  bool get isEmpty => _streams.isEmpty && _riserStream == null;

  /// Renders [frameCount] stereo interleaved float32 frames starting at
  /// [startFrame] into [destination] (whose length must be >= `frameCount * 2`).
  void renderF32(int startFrame, int frameCount, Float32List destination) {
    final sampleCount = frameCount << 1;
    assert(destination.length >= sampleCount);
    destination.fillRange(0, sampleCount, 0.0);
    if (frameCount <= 0 || isEmpty) return;

    var touched = false;
    for (var i = 0; i < _streams.length; i++) {
      if (_streams[i].mixInto(startFrame, frameCount, destination)) {
        touched = true;
      }
    }
    final riser = _riserStream;
    if (riser != null && riser.mixInto(startFrame, frameCount, destination)) {
      touched = true;
    }
    if (!touched) return;

    // Transparent soft-knee limiter above 0.80 -> asymptotic ceiling 0.98.
    const knee = 0.80;
    const headroom = 0.18;
    const invHeadroom = 1.0 / headroom;
    for (var i = 0; i < sampleCount; i++) {
      final x = destination[i];
      if (x > knee) {
        final excess = (x - knee) * invHeadroom;
        destination[i] = knee + headroom * (excess / (1.0 + excess));
      } else if (x < -knee) {
        final excess = (-x - knee) * invHeadroom;
        destination[i] = -(knee + headroom * (excess / (1.0 + excess)));
      }
    }
  }

  static List<_SfxKindStream> _buildStreams({
    required List<ChartAnswerEvent> events,
    required Map<ChartAnswerSound, ChartSfxPcm> clips,
    required Map<ChartAnswerSound, double> soundGains,
    required Duration startChartTime,
    required double speed,
    required int answerOffsetMs,
    required int sampleRate,
  }) {
    final byKind = <ChartAnswerSound, List<int>>{};
    final startUs = startChartTime.inMicroseconds;
    final offsetUs = answerOffsetMs * 1000;
    final usToOutputFrames = sampleRate / (Duration.microsecondsPerSecond * speed);

    var lastAnswerChartUs = -0x3FFFFFFFFFFFFFFF;

    for (var i = 0; i < events.length; i++) {
      final event = events[i];
      final sourceStartUs = event.time.inMicroseconds + offsetUs;
      final deltaUs = sourceStartUs - startUs;
      if (deltaUs < 0) continue;
      final outputFrame = (deltaUs * usToOutputFrames).round();
      if (outputFrame < 0) continue;

      for (final sound in event.sounds) {
        if (sound == ChartAnswerSound.touchHoldRiser) continue;
        final clip = clips[sound];
        if (clip == null || clip.frameCount <= 0) continue;
        final gain = (soundGains[sound] ?? 1.0).clamp(0.0, 1.0).toDouble();
        if (gain <= 0.0) continue;

        if (sound == ChartAnswerSound.answerTick) {
          if (sourceStartUs - lastAnswerChartUs < _answerMergeGapUs) {
            continue;
          }
          lastAnswerChartUs = sourceStartUs;
        }
        final list = byKind.putIfAbsent(sound, () => <int>[]);
        if (list.isEmpty || list.last != outputFrame) {
          list.add(outputFrame);
        }
      }
    }

    final result = <_SfxKindStream>[];
    byKind.forEach((sound, starts) {
      final clip = clips[sound]!;
      final gain = (soundGains[sound] ?? 1.0).clamp(0.0, 1.0).toDouble();
      final fadeSeconds = _sustainedSounds.contains(sound)
          ? _sustainedFadeSeconds
          : _percussiveFadeSeconds;
      final fadeFrames = math.max(1, (fadeSeconds * sampleRate).round());
      result.add(
        _SfxKindStream.create(
          starts: starts,
          clip: clip,
          fadeFrames: fadeFrames,
          gain: gain,
        ),
      );
    });
    return result;
  }

  static _RiserSpanStream? _buildRiserStream({
    required List<ChartTouchHoldSpan> spans,
    required ChartSfxPcm? clip,
    required double gain,
    required Duration startChartTime,
    required double speed,
    required int answerOffsetMs,
    required int sampleRate,
  }) {
    final clampedGain = gain.clamp(0.0, 1.0).toDouble();
    if (spans.isEmpty ||
        clip == null ||
        clip.frameCount <= 0 ||
        clampedGain <= 0.0) {
      return null;
    }
    final startUs = startChartTime.inMicroseconds;
    final offsetUs = answerOffsetMs * 1000;
    final usToOutputFrames = sampleRate / (Duration.microsecondsPerSecond * speed);
    final fadeFrames = math.max(1, (_sustainedFadeSeconds * sampleRate).round());

    final starts = <int>[];
    final clipOffsets = <int>[];
    final fadeStarts = <int>[];
    final ends = <int>[];
    var maxSpanFrames = 0;

    for (final span in spans) {
      final spanStartUs = span.start.inMicroseconds + offsetUs;
      final spanEndUs = span.end.inMicroseconds + offsetUs;
      if (spanEndUs <= startUs) continue;
      final rawStartFrame = ((spanStartUs - startUs) * usToOutputFrames).round();
      final endFrame = ((spanEndUs - startUs) * usToOutputFrames).round();
      if (endFrame <= 0) continue;

      final effectiveStart = math.max(0, rawStartFrame);
      final clipOffset = rawStartFrame < 0
          ? (-rawStartFrame) % clip.frameCount
          : 0;
      final fadeEnd = endFrame + fadeFrames;
      starts.add(effectiveStart);
      clipOffsets.add(clipOffset);
      fadeStarts.add(endFrame);
      ends.add(fadeEnd);
      final length = fadeEnd - effectiveStart;
      if (length > maxSpanFrames) maxSpanFrames = length;
    }

    if (starts.isEmpty) return null;
    return _RiserSpanStream(
      starts: Int64List.fromList(starts),
      clipOffsets: Int64List.fromList(clipOffsets),
      fadeStarts: Int64List.fromList(fadeStarts),
      ends: Int64List.fromList(ends),
      samples: clip.samples,
      clipFrames: clip.frameCount,
      maxSpanFrames: maxSpanFrames,
      gain: clampedGain,
    );
  }
}

class _SfxKindStream {
  _SfxKindStream({
    required this.starts,
    required this.fadeStarts,
    required this.ends,
    required this.samples,
    required this.clipFrames,
    required this.maxSpanFrames,
    required this.gain,
  });

  final Int64List starts;
  final Int64List fadeStarts;
  final Int64List ends;
  final Float32List samples;
  final int clipFrames;
  final int maxSpanFrames;
  final double gain;

  static _SfxKindStream create({
    required List<int> starts,
    required ChartSfxPcm clip,
    required int fadeFrames,
    required double gain,
  }) {
    final count = starts.length;
    final clipFrames = clip.frameCount;
    final startArr = Int64List(count);
    final fadeStartArr = Int64List(count);
    final endArr = Int64List(count);
    var maxSpan = 0;

    for (var i = 0; i < count; i++) {
      final start = starts[i];
      final clipEnd = start + clipFrames;
      int fadeStart = clipEnd;
      int end = clipEnd;
      if (i + 1 < count && starts[i + 1] < clipEnd) {
        fadeStart = starts[i + 1];
        end = math.min(clipEnd, fadeStart + fadeFrames);
      }
      startArr[i] = start;
      fadeStartArr[i] = fadeStart;
      endArr[i] = end;
      final span = end - start;
      if (span > maxSpan) maxSpan = span;
    }

    return _SfxKindStream(
      starts: startArr,
      fadeStarts: fadeStartArr,
      ends: endArr,
      samples: clip.samples,
      clipFrames: clipFrames,
      maxSpanFrames: maxSpan,
      gain: gain,
    );
  }

  bool mixInto(int chunkStart, int frameCount, Float32List out) {
    final count = starts.length;
    if (count == 0) return false;
    final chunkEnd = chunkStart + frameCount;
    final first = _lowerBound(chunkStart - maxSpanFrames);
    var mixed = false;

    for (var i = first; i < count; i++) {
      final start = starts[i];
      if (start >= chunkEnd) break;
      final end = ends[i];
      if (end <= chunkStart) continue;

      final fadeStart = fadeStarts[i];
      final lo = start > chunkStart ? start : chunkStart;
      final hi = end < chunkEnd ? end : chunkEnd;
      if (hi <= lo) continue;
      mixed = true;

      // Steady unity-gain region [lo, steadyEnd)
      final steadyEnd = hi < fadeStart ? hi : fadeStart;
      if (steadyEnd > lo) {
        var srcIdx = (lo - start) << 1;
        var dstIdx = (lo - chunkStart) << 1;
        final frames = steadyEnd - lo;
        final streamGain = gain;
        for (var f = 0; f < frames; f++) {
          out[dstIdx] += samples[srcIdx] * streamGain;
          out[dstIdx + 1] += samples[srcIdx + 1] * streamGain;
          srcIdx += 2;
          dstIdx += 2;
        }
      }

      // Smooth de-click fade-out region [fadeLo, hi)
      final fadeLo = lo > fadeStart ? lo : fadeStart;
      if (hi > fadeLo) {
        final fadeLen = end - fadeStart;
        final invFadeLen = fadeLen > 0 ? 1.0 / fadeLen : 0.0;
        var srcIdx = (fadeLo - start) << 1;
        var dstIdx = (fadeLo - chunkStart) << 1;
        final streamGain = gain;
        for (var frame = fadeLo; frame < hi; frame++) {
          final frameGain = (end - frame) * invFadeLen * streamGain;
          out[dstIdx] += samples[srcIdx] * frameGain;
          out[dstIdx + 1] += samples[srcIdx + 1] * frameGain;
          srcIdx += 2;
          dstIdx += 2;
        }
      }
    }
    return mixed;
  }

  int _lowerBound(int targetFrame) {
    var low = 0;
    var high = starts.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (starts[mid] < targetFrame) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }
}

class _RiserSpanStream {
  _RiserSpanStream({
    required this.starts,
    required this.clipOffsets,
    required this.fadeStarts,
    required this.ends,
    required this.samples,
    required this.clipFrames,
    required this.maxSpanFrames,
    required this.gain,
  });

  final Int64List starts;
  final Int64List clipOffsets;
  final Int64List fadeStarts;
  final Int64List ends;
  final Float32List samples;
  final int clipFrames;
  final int maxSpanFrames;
  final double gain;

  bool mixInto(int chunkStart, int frameCount, Float32List out) {
    final count = starts.length;
    if (count == 0 || clipFrames <= 0) return false;
    final chunkEnd = chunkStart + frameCount;
    var mixed = false;

    for (var i = 0; i < count; i++) {
      final start = starts[i];
      if (start >= chunkEnd) break;
      final end = ends[i];
      if (end <= chunkStart) continue;

      final lo = start > chunkStart ? start : chunkStart;
      final hi = end < chunkEnd ? end : chunkEnd;
      if (hi <= lo) continue;
      mixed = true;

      final fadeStart = fadeStarts[i];
      final fadeLen = end - fadeStart;
      final invFadeLen = fadeLen > 0 ? 1.0 / fadeLen : 0.0;
      final baseOffset = clipOffsets[i];

      var dstIdx = (lo - chunkStart) << 1;
      for (var frame = lo; frame < hi; frame++) {
        final srcFrame = (baseOffset + (frame - start)) % clipFrames;
        final srcIdx = srcFrame << 1;
        final frameGain =
            (frame >= fadeStart ? (end - frame) * invFadeLen : 1.0) * gain;
        out[dstIdx] += samples[srcIdx] * frameGain;
        out[dstIdx + 1] += samples[srcIdx + 1] * frameGain;
        dstIdx += 2;
      }
    }
    return mixed;
  }
}
