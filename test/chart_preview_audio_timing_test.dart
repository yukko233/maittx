import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/services/maimai/chart_engine/chart_answer_event.dart';
import 'package:maittx/services/maimai/chart_engine/chart_answer_sounds.dart';
import 'package:maittx/services/maimai/chart_engine/chart_preview_audio_controller.dart';
import 'package:maittx/services/maimai/chart_engine/chart_sfx_track_renderer.dart';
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
      expect(events[3].sounds, {ChartAnswerSound.answerTick});
    });

    test('MajdataPlay 音符音效映射：EX Hold、Break 星头、无头滑条、Touch 烟花与绝赞滑条收尾', () {
      const source = r'''
&bpm=120
&inote_5=(120){4}1hx[4:1],C1f,1b-5[4:1],1!-5[4:1],3>7[4:1]b,
''';
      final chart = SimaiChartParser().parse(source, 5);
      final events = const ChartAnswerEventBuilder().build(chart);

      // 2.0s: 1hx[4:1] 头应触发 EX 判定音（非普通 tap），2.5s 尾只触发 answerTick
      final holdHead = events.firstWhere(
        (e) => e.time == const Duration(milliseconds: 2000),
      );
      expect(holdHead.sounds, contains(ChartAnswerSound.ex));
      expect(holdHead.sounds, isNot(contains(ChartAnswerSound.tap)));

      // 2.5s: C1f（烟花 Touch）+ 1hx 尾 -> touch + hanabi + answerTick，不含 tap
      final touchEv = events.firstWhere(
        (e) => e.time == const Duration(milliseconds: 2500),
      );
      expect(
        touchEv.sounds,
        containsAll({
          ChartAnswerSound.touch,
          ChartAnswerSound.hanabi,
          ChartAnswerSound.answerTick,
        }),
      );
      expect(touchEv.sounds, isNot(contains(ChartAnswerSound.tap)));

      // 3.0s: 1b-5[4:1] Break 星头 -> breakTap + breakNote + answerTick
      final breakStar = events.firstWhere(
        (e) => e.time == const Duration(milliseconds: 3000),
      );
      expect(
        breakStar.sounds,
        containsAll({
          ChartAnswerSound.breakTap,
          ChartAnswerSound.breakNote,
          ChartAnswerSound.answerTick,
        }),
      );

      // 4.0s: 1!-5[4:1] 无头滑条在 3.5s 无星头音，但在 4.0s 仍触发 slide 行进音
      final headlessWhoosh = events.firstWhere(
        (e) => e.time == const Duration(milliseconds: 4000),
      );
      expect(headlessWhoosh.sounds, contains(ChartAnswerSound.slide));

      // 3>7[4:1]b：4.5s 起步只触发 breakSlide（不叠加普通 slide），5.0s 收尾触发 breakSlideEnd + breakNote
      final breakSlideStart = events.firstWhere(
        (e) => e.time == const Duration(milliseconds: 4500),
      );
      expect(breakSlideStart.sounds, {ChartAnswerSound.breakSlide});
      final breakSlideFinish = events.firstWhere(
        (e) => e.time == const Duration(milliseconds: 5000),
      );
      expect(
        breakSlideFinish.sounds,
        {ChartAnswerSound.breakSlideEnd, ChartAnswerSound.breakNote},
      );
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

    test('连续短间隔重叠滑条保留各自完整行进音事件且不按密集间距截断', () {
      const source = r'''
&bpm=180
&inote_5=(180){8}3-7[8:1],7x<5-1>3[2:1],
''';
      final chart = SimaiChartParser().parse(source, 5);
      final events = const ChartAnswerEventBuilder().build(chart);
      final whooshIndexes = <int>[
        for (var i = 0; i < events.length; i++)
          if (events[i].kinds.contains(ChartAnswerEventKind.slideWhoosh)) i,
      ];

      expect(whooshIndexes, hasLength(2));
      final first = events[whooshIndexes[0]];
      final second = events[whooshIndexes[1]];
      final gapMs = (second.time - first.time).inMicroseconds / 1000.0;
      expect(gapMs, closeTo(166.67, 0.2));
      expect(first.sounds, contains(ChartAnswerSound.slide));
      expect(second.sounds, contains(ChartAnswerSound.slide));
      expect(
        ChartAnswerSchedule.tailLimit(
          events: events,
          index: whooshIndexes[0],
          speed: 1,
        ),
        isNull,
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
      // 低倍速 + 负正解音偏移：前瞻窗口按实际发声时刻（event.time + offsetMs）
      // 判定上界，避免 0.25x 且 offset=-150ms 时因 event.time > horizon 全段漏音。
      expect(
        ChartAnswerSchedule.selectIndexes(
          events: [_event(1200), _event(1280), _event(1500)],
          chartPosition: const Duration(milliseconds: 1000),
          throughChartPosition: const Duration(milliseconds: 1125),
          offsetMs: -150,
          alreadyScheduled: const {},
          maxVoices: 16,
        ),
        [0],
      );
      // 极短间距（如 1ms Simai 反引号）保留最小有效尾音时长，避免把起音瞬态截哑。
      expect(
        ChartAnswerSchedule.tailLimit(
          events: [_event(1000), _event(1001)],
          index: 0,
          speed: 1,
        ),
        ChartAnswerSchedule.minTailDuration,
      );
    });

    test('已打包的正解音素材的瞬态位置与运行时正解音排程约定一致', () async {
      final paths = [
        for (final sound in ChartAnswerSounds.tap) sound.asset,
        ChartAnswerSounds.breakTapAsset,
        for (final sound in ChartAnswerSounds.breaks) sound.asset,
        for (final sound in ChartAnswerSounds.ex) sound.asset,
        for (final sound in ChartAnswerSounds.slide) sound.asset,
        ChartAnswerSounds.breakSlideAsset,
        ChartAnswerSounds.breakSlideEndAsset,
        ChartAnswerSounds.touchAsset,
        ChartAnswerSounds.hanabiAsset,
        ChartAnswerSounds.touchHoldRiserAsset,
        ChartAnswerSounds.answerTickAsset,
      ];
      expect(paths.length, 11);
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

  group('ChartSfxTrackRenderer 流式混音器', () {
    test('能正确解码内置 WAV 素材并输出 48kHz 立体声 PCM', () async {
      for (final path in [
        ChartAnswerSounds.answerTickAsset,
        ChartAnswerSounds.slide.first.asset,
        ChartAnswerSounds.touchAsset,
        ChartAnswerSounds.breakSlideAsset,
      ]) {
        final data = await rootBundle.load(path);
        final pcm = ChartSfxPcm.decodeWav(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
        expect(pcm, isNotNull, reason: '$path 解码失败');
        expect(pcm!.sampleRate, ChartSfxTrackRenderer.defaultSampleRate);
        expect(pcm.frameCount, greaterThan(0));
      }
    });

    test('连续 167ms 重叠滑条在切换边界平滑淡出且无硬截断与削波', () {
      // 模拟恒定 0.8 直流电平的持续滑条素材，验证 167ms 重触发时不会出现 0.8->0 的硬跳变
      const clipFrames = 24000; // 500ms @ 48kHz
      final dcSamples = Float32List(clipFrames * 2);
      for (var i = 0; i < dcSamples.length; i++) {
        dcSamples[i] = 0.8;
      }
      final slidePcm = ChartSfxPcm(samples: dcSamples, sampleRate: 48000);

      final events = [
        ChartAnswerEvent(
          time: const Duration(milliseconds: 100),
          kinds: const {ChartAnswerEventKind.slideWhoosh},
        ),
        ChartAnswerEvent(
          time: const Duration(milliseconds: 267),
          kinds: const {ChartAnswerEventKind.slideWhoosh},
        ),
      ];
      final renderer = ChartSfxTrackRenderer(
        events: events,
        clips: {ChartAnswerSound.slide: slidePcm},
        startChartTime: Duration.zero,
        speed: 1.0,
        answerOffsetMs: 0,
      );

      final out = Float32List(48000 * 2); // 1s
      renderer.renderF32(0, 48000, out);

      // 第二个滑条触发点（267ms = 12816 帧）后 15ms（720 帧）内逐步回落至单条音量 0.8，
      // 不会叠加翻倍到 1.6，也不会突然跌到 0。
      final boundaryFrame = (0.267 * 48000).round();
      final peak = out.fold<double>(0, (m, v) => v.abs() > m ? v.abs() : m);
      expect(peak, lessThanOrEqualTo(0.98));
      // 切点前稳定在 0.8
      expect(out[(boundaryFrame - 10) * 2], closeTo(0.8, 0.01));
      // 15ms 淡出结束后（+800 帧）恢复为单条滑条电平 0.8（第一条已完全淡出）
      expect(out[(boundaryFrame + 800) * 2], closeTo(0.8, 0.01));
    });

    test('多音轨高能和弦经软限幅不超出 [-0.98, 0.98]', () {
      final loud = ChartSfxPcm(
        samples: Float32List.fromList(List<double>.filled(2000, 0.9)),
        sampleRate: 48000,
      );
      final events = [
        ChartAnswerEvent(
          time: Duration.zero,
          kinds: const {
            ChartAnswerEventKind.tap,
            ChartAnswerEventKind.exTap,
            ChartAnswerEventKind.breakNote,
            ChartAnswerEventKind.slideWhoosh,
            ChartAnswerEventKind.hanabi,
          },
        ),
      ];
      final renderer = ChartSfxTrackRenderer(
        events: events,
        clips: {
          for (final sound in ChartAnswerSound.values) sound: loud,
        },
        startChartTime: Duration.zero,
        speed: 1.0,
        answerOffsetMs: 0,
      );
      final out = Float32List(2000);
      renderer.renderF32(0, 1000, out);
      for (final sample in out) {
        expect(sample.abs(), lessThan(0.98));
      }
      expect(out[0], greaterThan(0.90));
    });

    test('0.5x 变速时起音对齐输出时间轴且素材保持 1.0x 原速长度', () {
      const clipFrames = 480; // 10ms @ 48kHz
      final pulse = ChartSfxPcm(
        samples: Float32List.fromList(List<double>.filled(clipFrames * 2, 0.5)),
        sampleRate: 48000,
      );
      final renderer = ChartSfxTrackRenderer(
        events: [_event(200)], // 谱面 200ms -> 0.5x 输出 400ms (19200 帧)
        clips: {ChartAnswerSound.tap: pulse},
        startChartTime: Duration.zero,
        speed: 0.5,
        answerOffsetMs: 0,
      );
      final out = Float32List(24000 * 2); // 500ms
      renderer.renderF32(0, 24000, out);
      expect(out[19199 * 2], 0.0);
      expect(out[19200 * 2], closeTo(0.5, 0.001));
      expect(out[(19200 + clipFrames - 1) * 2], closeTo(0.5, 0.001));
      expect(out[(19200 + clipFrames) * 2], 0.0);
    });

    test('TouchHold 上升音在持续区间内播放并在松手后 15ms 淡出', () {
      final riser = ChartSfxPcm(
        samples: Float32List.fromList(List<double>.filled(4800 * 2, 0.4)),
        sampleRate: 48000,
      );
      final renderer = ChartSfxTrackRenderer(
        events: const [],
        touchHoldSpans: const [
          ChartTouchHoldSpan(
            start: Duration(milliseconds: 100),
            end: Duration(milliseconds: 300),
          ),
        ],
        clips: {ChartAnswerSound.touchHoldRiser: riser},
        startChartTime: Duration.zero,
        speed: 1.0,
        answerOffsetMs: 0,
      );
      final out = Float32List(20000 * 2);
      renderer.renderF32(0, 20000, out);
      expect(out[4799 * 2], 0.0); // < 100ms
      expect(out[4800 * 2], closeTo(0.4, 0.001)); // 100ms
      expect(out[14399 * 2], closeTo(0.4, 0.001)); // 300ms
      expect(out[(14400 + 360) * 2], closeTo(0.2, 0.02)); // 淡出中点
      expect(out[(14400 + 720) * 2], 0.0); // 15ms 淡出结束
    });

    test('正解音轨与击打音轨独立混音并支持各自偏移', () {
      const source = r'''
&bpm=120
&inote_5=(120){4}1h[4:1],3-7[4:1],
''';
      final chart = SimaiChartParser().parse(source, 5);
      final events = const ChartAnswerEventBuilder().build(chart);
      final answerClip = ChartSfxPcm(
        sampleRate: 48000,
        samples: Float32List.fromList(List<double>.filled(240 * 2, 0.3)),
      );
      final tapClip = ChartSfxPcm(
        sampleRate: 48000,
        samples: Float32List.fromList(List<double>.filled(240 * 2, 0.5)),
      );
      final slideClip = ChartSfxPcm(
        sampleRate: 48000,
        samples: Float32List.fromList(List<double>.filled(240 * 2, 0.25)),
      );

      // 正解音轨（判定/滑条/触摸）不含 answerTick，偏移 -25ms；
      // 击打音轨（节拍引导滴答）仅含 answerTick，偏移 +50ms。
      // 事件时刻（leadIn=2.0s）：
      // - 2.0s: 1h[4:1] 头（tap + answerTick）
      // - 2.5s: 1h[4:1] 尾（answerTick）+ 3-7 星头（tap + answerTick）
      // - 3.0s: 3-7 滑条起步（纯 slide，不含 answerTick）
      final guideOnly = ChartSfxTrackRenderer(
        events: events,
        touchHoldSpans: const [],
        clips: {ChartAnswerSound.answerTick: answerClip},
        startChartTime: const Duration(milliseconds: 1900),
        speed: 1.0,
        answerOffsetMs: 50,
      );
      final answerJudgeOnly = ChartSfxTrackRenderer(
        events: events,
        touchHoldSpans: const [],
        clips: {
          ChartAnswerSound.tap: tapClip,
          ChartAnswerSound.slide: slideClip,
        },
        startChartTime: const Duration(milliseconds: 1900),
        speed: 1.0,
        answerOffsetMs: -25,
      );

      // 渲染 1.9s..3.2s（1.3s = 62400 帧）
      const totalFrames = 62400;
      final guideBuf = Float32List(totalFrames * 2);
      final answerJudgeBuf = Float32List(totalFrames * 2);
      guideOnly.renderF32(0, totalFrames, guideBuf);
      answerJudgeOnly.renderF32(0, totalFrames, answerJudgeBuf);

      // 1h 头在 2.0s：
      // - guideOnly（击打引导音）在 2.05s（距 1.9s = 150ms = 7200 帧）出声，0.3；
      // - answerJudgeOnly（正解判定音）在 1.975s（距 1.9s = 75ms = 3600 帧）出声，0.5。
      expect(guideBuf[3600 * 2], 0.0);
      expect(guideBuf[7200 * 2], closeTo(0.3, 0.001));
      expect(answerJudgeBuf[3600 * 2], closeTo(0.5, 0.001));
      expect(answerJudgeBuf[7200 * 2], 0.0);

      // 3-7 滑条起步在 3.0s（纯 slide）：
      // - guideOnly（击打引导音）在 3.05s（距 1.9s = 1150ms = 55200 帧）完全静音；
      // - answerJudgeOnly（正解判定音）在 2.975s（距 1.9s = 1075ms = 51600 帧）出声 0.25。
      expect(guideBuf[55200 * 2], 0.0);
      expect(answerJudgeBuf[51600 * 2], closeTo(0.25, 0.001));
    });

    test('判定分类音量独立缩放并支持单路静音', () {
      final clip = ChartSfxPcm(
        sampleRate: 48000,
        samples: Float32List.fromList(List<double>.filled(240 * 2, 0.5)),
      );
      final events = [
        ChartAnswerEvent(
          time: Duration.zero,
          kinds: const {
            ChartAnswerEventKind.tap,
            ChartAnswerEventKind.breakNote,
          },
        ),
      ];
      const volumes = ChartSfxVolumes(tapHold: 0.4, breakSe: 0.0);
      final renderer = ChartSfxTrackRenderer(
        events: events,
        clips: {
          ChartAnswerSound.tap: clip,
          ChartAnswerSound.breakTap: clip,
          ChartAnswerSound.breakNote: clip,
        },
        soundGains: volumes.toSoundGains(),
        startChartTime: Duration.zero,
        speed: 1.0,
        answerOffsetMs: 0,
      );
      final out = Float32List(240 * 2);
      renderer.renderF32(0, 240, out);
      expect(out[0], closeTo(0.2, 0.001));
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
