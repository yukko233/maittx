import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/services/maimai/chart_engine/chart_answer_event.dart';
import 'package:maittx/services/maimai/chart_engine/chart_answer_sounds.dart';
import 'package:maittx/services/maimai/chart_engine/chart_preview_audio_controller.dart';
import 'package:maittx/services/maimai/chart_engine/chart_time_mapping.dart';
import 'package:maittx/services/maimai/simai_chart_parser.dart';

void main() {
  test('切换音色时保留已过判定点的延迟音，不重复已混音的提前音', () {
    final queue = ChartAnswerQueue()
      ..record(0, const Duration(milliseconds: 850))
      ..record(1, const Duration(milliseconds: 1100));
    const now = Duration(milliseconds: 1020);
    final replacing = queue.cancelPending(now);
    expect(
      ChartAnswerSchedule.selectIndexes(
        events: [_event(950), _event(1000), _event(1200)],
        chartPosition: now,
        throughChartPosition: const Duration(milliseconds: 1500),
        offsetMs: 100,
        alreadyScheduled: queue.scheduled,
        replacing: replacing,
        maxVoices: 8,
      ),
      [1, 2],
    );
  });

  test('live edits only replace hits beyond the mixer cursor', () {
    final queue = ChartAnswerQueue()
      ..record(0, const Duration(milliseconds: 800))
      ..record(1, const Duration(milliseconds: 900))
      ..record(2, const Duration(milliseconds: 1000));
    expect(queue.cancelPending(const Duration(milliseconds: 900)), {2});
    expect(queue.scheduled, {0, 1});
    queue.record(2, const Duration(milliseconds: 950));
    queue.advance(const Duration(milliseconds: 960));
    expect(queue.cancelPending(const Duration(milliseconds: 970)), isEmpty);
    expect(queue.scheduled, {0, 1, 2});
    queue.clear();
    expect(queue.scheduled, isEmpty);
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  group('谱面与音乐时间轴', () {
    test('双向映射保留 first、lead-in、偏移、负音乐时间和尾段', () {
      const mapping = ChartTimeMapping(
        first: Duration(milliseconds: 1500),
        leadIn: Duration(seconds: 2),
        musicOffset: Duration(milliseconds: 100),
      );

      expect(
        mapping.musicTimeAt(Duration.zero),
        const Duration(milliseconds: -600),
      );
      expect(mapping.musicSourceTimeAt(Duration.zero), Duration.zero);
      final chartTime = Duration(milliseconds: 3276543);
      expect(mapping.chartTimeAt(mapping.musicTimeAt(chartTime)), chartTime);
      expect(
        mapping.musicTimeAt(const Duration(seconds: 120)),
        const Duration(milliseconds: 119400),
      );
    });

    test('输出播放头到达锚点前冻结画面，包含 200ms 设备延迟', () {
      final anchor = const Duration(seconds: 10);
      final target = const Duration(seconds: 3, milliseconds: 250);
      final clock = ChartPlaybackClock()
        ..start(engineTime: anchor, chartTime: target, speed: 1);

      expect(
        clock.positionAtOutput(
          anchor - const Duration(milliseconds: 200),
          anchor: anchor,
          positionAtAnchor: target,
        ),
        target,
      );
      expect(
        clock.positionAtOutput(
          anchor + const Duration(milliseconds: 200),
          anchor: anchor,
          positionAtAnchor: target,
        ),
        target + const Duration(milliseconds: 200),
      );
    });

    test('0.1、0.5、1 倍速分段及十分钟映射不累计漂移', () {
      final clock = ChartPlaybackClock()
        ..start(
          engineTime: Duration.zero,
          chartTime: Duration.zero,
          speed: 0.1,
        );
      expect(
        clock.positionAt(const Duration(seconds: 10)),
        const Duration(seconds: 1),
      );
      clock.setSpeedAt(const Duration(seconds: 10), 0.5);
      expect(
        clock.positionAt(const Duration(seconds: 12)),
        const Duration(seconds: 2),
      );
      clock.setSpeedAt(const Duration(seconds: 12), 1);
      expect(
        clock.positionAt(const Duration(seconds: 22)),
        const Duration(seconds: 12),
      );
      expect(
        clock.engineTimeAt(const Duration(seconds: 12)),
        const Duration(seconds: 22),
      );

      for (final speed in [0.1, 0.5, 1.0, 1.25, 1.5]) {
        final longClock = ChartPlaybackClock()
          ..start(
            engineTime: const Duration(seconds: 123),
            chartTime: const Duration(seconds: 7),
            speed: speed,
          );
        final engineTime = const Duration(seconds: 723);
        final chartTime = longClock.positionAt(engineTime);
        expect(
          (longClock.engineTimeAt(chartTime) - engineTime).inMicroseconds.abs(),
          lessThanOrEqualTo(1),
        );
      }
      expect(ChartPreviewAudioController.minPlaybackSpeed, 0.1);
      expect(ChartPreviewAudioController.maxPlaybackSpeed, 1.5);
      expect(ChartPreviewAudioController.answerPlaybackScale, 1.0);
    });

    test('锁相视觉时钟消除音频阶梯拍频抖动且长期零漂移', () {
      final smoother = ChartVisualClockSmoother();
      const frameUs = 8333; // 120Hz
      const audioPeriodUs = 10667; // 512 frames @ 48kHz

      var prev = Duration.zero;
      var maxStepJitterUs = 0;
      for (var i = 0; i < 240; i++) {
        final wallUs = i * frameUs;
        // 模拟 SoLoud 仅按 audioPeriodUs 阶梯前进的播放头
        final steppedAudioUs = (wallUs ~/ audioPeriodUs) * audioPeriodUs;
        final pos = smoother.sample(
          audioChartTime: Duration(microseconds: steppedAudioUs),
          rawOutputPlayhead: Duration(microseconds: steppedAudioUs),
          wallTimeUs: wallUs,
          speed: 1.0,
        );
        if (i > 0) {
          final step = pos.inMicroseconds - prev.inMicroseconds;
          expect(step, greaterThanOrEqualTo(0));
          final jitter = (step - frameUs).abs();
          if (jitter > maxStepJitterUs) maxStepJitterUs = jitter;
        }
        prev = pos;
      }
      // 每帧抖动远小于阶梯周期（10.67ms），肉眼完全不可察觉
      expect(maxStepJitterUs, lessThan(2200));
      // 2 秒后仍紧密锁定在硬件音频播放头附近
      final finalWallUs = 239 * frameUs;
      final finalAudioUs = (finalWallUs ~/ audioPeriodUs) * audioPeriodUs;
      expect((prev.inMicroseconds - finalAudioUs).abs(), lessThan(12000));

      // 超过 45ms 的大跳变（如 seek）立即硬同步
      final jumped = smoother.sample(
        audioChartTime: const Duration(seconds: 10),
        rawOutputPlayhead: const Duration(seconds: 10),
        wallTimeUs: finalWallUs + frameUs,
        speed: 1.0,
      );
      expect(jumped, const Duration(seconds: 10));
    });
  });

  group('正解音事件与排程', () {
    test('同刻双押、多押及混合类型合并为单一事件，Hold 尾音保留', () {
      final chart = SimaiChart(
        title: '',
        artist: '',
        designer: '',
        bpm: 120,
        firstSeconds: 0,
        duration: 8,
        inoteNumber: 5,
        leadInSeconds: 0,
        notes: [
          _note(SimaiNoteKind.tap, 1),
          _note(SimaiNoteKind.breakNote, 1),
          _note(SimaiNoteKind.hold, 1, duration: 2),
          _note(SimaiNoteKind.touch, 1),
          _note(SimaiNoteKind.touchHold, 1, duration: 3),
          _note(SimaiNoteKind.slide, 1, isStar: true),
          _note(SimaiNoteKind.slide, 1, isStar: false, headlessMode: 'pop'),
          _note(SimaiNoteKind.tap, 1.001),
          _note(SimaiNoteKind.tap, 3),
        ],
      );
      final events = const ChartAnswerEventBuilder().build(chart);

      expect(events, hasLength(4));
      expect(events.first.sounds, contains(ChartAnswerSound.answerTick));
      expect(events.first.sounds, contains(ChartAnswerSound.tap));
      expect(events.first.sounds, contains(ChartAnswerSound.breakNote));
      expect(
        events[0].kinds,
        containsAll({
          ChartAnswerEventKind.tap,
          ChartAnswerEventKind.breakNote,
          ChartAnswerEventKind.holdHead,
          ChartAnswerEventKind.touch,
          ChartAnswerEventKind.touchHoldHead,
          ChartAnswerEventKind.slideHead,
        }),
      );
      expect(events[1].time - events[0].time, const Duration(milliseconds: 1));
      expect(events[2].kinds, contains(ChartAnswerEventKind.holdTail));
      expect(events[2].kinds, contains(ChartAnswerEventKind.tap));
      expect(events[3].kinds, contains(ChartAnswerEventKind.touchHoldTail));
    });

    test('Simai 反引号延迟仍是独立的 1ms 事件', () {
      const source = r'''
&bpm=120
&inote_5=(120){4}1`2,
''';
      final chart = SimaiChartParser().parse(source, 5);
      final events = const ChartAnswerEventBuilder().build(chart);

      expect(events, hasLength(2));
      expect(events[1].time - events[0].time, const Duration(milliseconds: 1));
    });

    test('滑条行进音在星星开始移动时起步并按路径时长收尾', () {
      const source = r'''
&bpm=120
&inote_5=(120){4}1-5[4:2],3>5[4:1]*>7[4:1]b,
''';
      final chart = SimaiChartParser().parse(source, 5);
      final events = const ChartAnswerEventBuilder().build(chart);

      // leadIn 2s（120bpm 下 240/bpm），普通 slide 在 2.0s 击星、默认等待
      // 1 拍(0.5s)后 2.5s 起步行进 2 拍至 3.5s。
      final whooshes = events
          .where((e) => e.kinds.contains(ChartAnswerEventKind.slideWhoosh))
          .toList();
      expect(whooshes, hasLength(2));
      expect(whooshes.first.time, const Duration(milliseconds: 2500));
      expect(whooshes.first.end, const Duration(milliseconds: 3500));
      expect(whooshes.first.sounds, contains(ChartAnswerSound.slide));
      expect(
        whooshes.first.kinds,
        isNot(contains(ChartAnswerEventKind.breakSlideWhoosh)),
      );

      // 多路径 slide：3>5 与 3>7b 同在 2.5s 击星、3.0s 起步各行进 1 拍；
      // 普通与 break 行进音合并为一个事件但保留独立的音效类别。
      final merged = whooshes.last;
      expect(merged.time, const Duration(milliseconds: 3000));
      expect(merged.end, const Duration(milliseconds: 3500));
      expect(merged.sounds, contains(ChartAnswerSound.slide));
      expect(merged.kinds, contains(ChartAnswerEventKind.breakSlideWhoosh));
      expect(merged.sounds, contains(ChartAnswerSound.breakSlide));
      // 纯行进音事件不含官方引导滴答；含星头/音符的混合事件才有。
      expect(merged.sounds, isNot(contains(ChartAnswerSound.answerTick)));
      expect(
        whooshes.first.sounds,
        contains(ChartAnswerSound.answerTick),
      );
    });

    test('资源瞬态时刻、用户偏移、前瞻去重、voice 上限和密集尾音截断', () {
      final events = [_event(1000), _event(1020), _event(1060), _event(2500)];
      expect(
        ChartAnswerSchedule.sourceStartTime(events.first, 0),
        const Duration(seconds: 1),
      );
      expect(
        ChartAnswerSchedule.sourceStartTime(events.first, 25),
        const Duration(milliseconds: 1025),
      );
      expect(
        ChartAnswerSchedule.sourceStartTime(events.first, -25),
        const Duration(milliseconds: 975),
      );
      expect(
        ChartAnswerSchedule.isAheadOfOutput(
          const Duration(milliseconds: 110),
          const Duration(milliseconds: 100),
        ),
        isTrue,
      );
      expect(
        ChartAnswerSchedule.isAheadOfOutput(
          const Duration(milliseconds: 90),
          const Duration(milliseconds: 100),
        ),
        isFalse,
      );
      expect(
        ChartAnswerSchedule.selectIndexes(
          events: events,
          chartPosition: Duration.zero,
          throughChartPosition: const Duration(seconds: 2),
          offsetMs: 0,
          alreadyScheduled: const {0},
          maxVoices: 2,
        ),
        [1, 2],
      );
      expect(
        ChartAnswerSchedule.tailLimit(events: events, index: 0, speed: 1),
        const Duration(milliseconds: 20),
      );
      expect(
        ChartAnswerSchedule.tailLimit(events: events, index: 0, speed: 0.5),
        const Duration(milliseconds: 40),
      );
      expect(
        ChartAnswerSchedule.tailLimit(events: events, index: 2, speed: 1),
        isNull,
      );
      expect(
        ChartAnswerSchedule.selectIndexes(
          events: events,
          chartPosition: const Duration(milliseconds: 1020),
          throughChartPosition: const Duration(seconds: 3),
          offsetMs: -100,
          alreadyScheduled: const {},
          maxVoices: 96,
        ),
        [3],
      );
      expect(
        ChartAnswerSchedule.selectIndexes(
          events: events,
          chartPosition: const Duration(milliseconds: 1020),
          throughChartPosition: const Duration(seconds: 3),
          offsetMs: 100,
          alreadyScheduled: const {},
          maxVoices: 96,
        ),
        [2, 3],
      );
    });

    test('已打包的正解音素材的瞬态位置与运行时正解音排程约定一致', () async {
      final paths = [
        for (final sound in ChartAnswerSounds.tap) sound.asset,
        for (final sound in ChartAnswerSounds.breaks) sound.asset,
        for (final sound in ChartAnswerSounds.ex) sound.asset,
        for (final sound in ChartAnswerSounds.slide) sound.asset,
        ChartAnswerSounds.breakSlideAsset,
        ChartAnswerSounds.answerTickAsset,
      ];
      expect(paths.length, 6);
      for (final path in paths) {
        final asset = await rootBundle.load(path);
        final firstTransientMs = _firstTransientMs(asset);
        expect(
          firstTransientMs,
          lessThan(40),
          reason: '$path 的首个瞬态必须位于音频头部（无 50ms 前导静音）',
        );
      }
    });
  });
}

double _firstTransientMs(ByteData asset) {
  final bytes = asset.buffer.asUint8List(
    asset.offsetInBytes,
    asset.lengthInBytes,
  );
  final data = ByteData.sublistView(bytes);
  var offset = 12;
  var channels = 0;
  var sampleRate = 0;
  var bitsPerSample = 0;
  var pcmOffset = -1;
  var pcmLength = 0;
  while (offset + 8 <= bytes.length) {
    final chunkId = String.fromCharCodes(bytes.sublist(offset, offset + 4));
    final chunkLength = data.getUint32(offset + 4, Endian.little);
    final chunkData = offset + 8;
    if (chunkId == 'fmt ') {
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

  if (pcmOffset < 0 || bitsPerSample != 16) return double.infinity;
  final frameBytes = channels * (bitsPerSample ~/ 8);
  var firstNonZeroByte = -1;
  for (
    var sample = pcmOffset;
    sample + 1 < pcmOffset + pcmLength;
    sample += 2
  ) {
    if (data.getInt16(sample, Endian.little) != 0) {
      firstNonZeroByte = sample - pcmOffset;
      break;
    }
  }
  if (firstNonZeroByte < 0) return double.infinity;
  return firstNonZeroByte / frameBytes / sampleRate * 1000;
}

SimaiChartNote _note(
  SimaiNoteKind kind,
  double time, {
  double duration = 0,
  bool isStar = false,
  String? headlessMode,
}) => SimaiChartNote(
  kind: kind,
  time: time,
  duration: duration,
  isStar: isStar,
  headlessMode: headlessMode,
);

ChartAnswerEvent _event(int milliseconds) => ChartAnswerEvent(
  time: Duration(milliseconds: milliseconds),
  kinds: const {ChartAnswerEventKind.tap},
);
