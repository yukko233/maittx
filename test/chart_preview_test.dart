import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/services/maimai/chart_engine/chart_ab_loop.dart';
import 'package:maittx/services/maimai/chart_engine/chart_gif_exporter.dart';
import 'package:maittx/services/maimai/chart_engine/simai_chart_painter.dart';
import 'package:maittx/services/maimai/chart_engine/slide_area_steps.dart';
import 'package:maittx/services/maimai/chart_preview_service.dart';
import 'package:maittx/services/maimai/simai_chart_parser.dart';

void main() {
  group('谱面预览请求', () {
    test('标准、DX 和宴谱使用正确的 chartId', () {
      expect(
        ChartPreviewRequest.fromSong(
          _song('834', 'DX2024', '舞萌', 'SD'),
          _difficulty('Master', 'SD'),
        ).chartId,
        834,
      );
      expect(
        ChartPreviewRequest.fromSong(
          _song('10834', 'DX2024', '舞萌', 'DX'),
          _difficulty('Master', 'DX'),
        ).chartId,
        10834,
      );
      final utage1p = ChartPreviewRequest.fromSong(
        _song('100998', 'DX2026', '宴会场', 'DX'),
        _difficulty('1P', 'DX'),
      );
      expect(utage1p.chartId, 100998);
      expect(utage1p.difficulty, 0);
      expect(utage1p.inoteNumber, 2);
      final utage2p = ChartPreviewRequest.fromSong(
        _song('100998', 'DX2026', '宴会场', 'DX'),
        _difficulty('2P', 'DX'),
      );
      expect(utage2p.chartId, 100998);
      expect(utage2p.difficulty, 1);
      // LXNS 宴会场 2P 谱面段号为 inote_102（不是普通谱的 difficulty + 2）
      expect(utage2p.inoteNumber, 102);
    });

    test('普通难度按标签而不是页面索引映射', () {
      final request = ChartPreviewRequest.fromSong(
        _song('11811', 'DX2026', '舞萌', 'DX'),
        _difficulty('Re:Master', 'DX'),
      );
      expect(request.chartId, 11811);
      expect(request.difficulty, 4);
      expect(request.inoteNumber, 6);
    });

    test('宴会场 1P/2P 分别解析 &inote_2 与 &inote_102 段', () {
      const source = r'''
&title=[宴]测试
&lv_2=13?
&des_2=谱师1P
&inote_2=
(180){4}1,2,3,4,
E

&lv_102=13+?
&des_102=谱师2P
&inote_102=
(180){4}5,6,7,8,
E
''';
      final oneP = SimaiChartParser().parse(source, 2);
      expect(oneP.inoteNumber, 2);
      expect(oneP.designer, '谱师1P');
      expect(oneP.notes.map((note) => note.lane).toList(), [1, 2, 3, 4]);
      final twoP = SimaiChartParser().parse(source, 102);
      expect(twoP.inoteNumber, 102);
      expect(twoP.designer, '谱师2P');
      expect(twoP.notes.map((note) => note.lane).toList(), [5, 6, 7, 8]);
    });
  });

  test('Simai 解析 BPM、分拍、Hold、Touch 和 Slide', () {
    const source = r'''
&title=测试歌曲
&artist=测试
&bpm=120
&first=1.5
&des_5=谱师
&inote_5=
(120){4}1,
2h[4:2],
A1f,
1-5[4:1],
E
''';
    final chart = SimaiChartParser().parse(source, 5);

    expect(chart.title, '测试歌曲');
    expect(chart.designer, '谱师');
    expect(chart.firstSeconds, 1.5);
    expect(chart.leadInSeconds, 2);
    expect(chart.notes, hasLength(4));
    expect(chart.notes[0].time, 2);
    expect(chart.notes[1].kind, SimaiNoteKind.hold);
    expect(chart.notes[1].duration, 1);
    expect(chart.notes[2].kind, SimaiNoteKind.touch);
    expect(chart.notes[3].kind, SimaiNoteKind.slide);
    expect(chart.notes[3].time, 3.5);
    expect(chart.notes[3].delay, 0.5);
    expect(chart.notes[3].duration, 0.5);
    expect(chart.notes[3].slideSegments.single.end, 5);
    expect(chart.noteCount, 5);
    expect(chart.noteCounts.tap, 2);
    expect(chart.noteCounts.hold, 1);
    expect(chart.noteCounts.slide, 1);
    expect(chart.noteCounts.touch, 1);
    expect(chart.noteCounts.breakNote, 0);
    expect(chart.noteCounts.all, chart.noteCount);
  });

  test('Simai 解析会按 BPM 事件积分时间轴', () {
    const source = '''
&bpm=120
&inote_5=
1,
(240)2,
{8}3,
''';
    final chart = SimaiChartParser().parse(source, 5);

    expect(chart.notes[0].time, 2);
    expect(chart.notes[1].time, 2.5);
    expect(chart.notes[2].time, 2.75);
    expect(chart.bpmAt(2.49), 120);
    expect(chart.bpmAt(2.5), 240);
    expect(chart.beatAt(2.75), closeTo(6, 0.0001));
    expect(chart.divisorAt(2.75), 8);
  });

  test('Simai 会保留星形 TAP 状态并标记同时触摸', () {
    const source = r'''
&bpm=120
&inote_5=
1$$,
A1/A2,
A9,
''';
    final chart = SimaiChartParser().parse(source, 5);

    expect(chart.notes, hasLength(3));
    expect(chart.notes[0].isStar, isTrue);
    expect(chart.notes[0].isSpinningStar, isTrue);
    expect(chart.notes[1].kind, SimaiNoteKind.touch);
    expect(chart.notes[1].isSimultaneous, isTrue);
    expect(chart.notes[2].touchPosition, 'A2');
  });

  test('Simai 只有带时长的 h 才是 Touch Hold，并忽略非法按钮', () {
    const source = r'''
&bpm=120
&inote_5=
A1h,A2h[4:1],9,
''';
    final chart = SimaiChartParser().parse(source, 5);

    expect(chart.notes, hasLength(2));
    expect(chart.notes[0].kind, SimaiNoteKind.touch);
    expect(chart.notes[1].kind, SimaiNoteKind.touchHold);
  });

  test('Simai 分歧滑保留多条路径并按路径计数', () {
    const source = r'''
&bpm=120
&inote_5=
1-2[8:1]*-3[8:1],
''';
    final chart = SimaiChartParser().parse(source, 5);

    expect(chart.notes, hasLength(1));
    expect(chart.notes.single.slidePaths, hasLength(2));
    expect(chart.noteCount, 3);
  });

  test('Simai 分离 Slide 起始 BREAK 与路径 BREAK', () {
    const source = r'''
&bpm=120
&inote_5=
2bqq7[2:1],
2qq7b[2:1],
2bqq7[2:1]b,
''';
    final chart = SimaiChartParser().parse(source, 5);

    expect(chart.notes, hasLength(3));
    expect(chart.notes[0].isBreak, isTrue);
    expect(chart.notes[0].slideBreaks, [isFalse]);
    expect(chart.notes[1].isBreak, isFalse);
    expect(chart.notes[1].slideBreaks, [isTrue]);
    expect(chart.notes[2].isBreak, isTrue);
    expect(chart.notes[2].slideBreaks, [isTrue]);
  });

  test('HUD 按 LXNS 的真实完成时刻累计连击和 BREAK', () {
    const segment = SimaiSlideSegment(type: '-', start: 1, end: 5);
    final chart = SimaiChart(
      title: '',
      artist: '',
      designer: '',
      bpm: 120,
      firstSeconds: 0,
      duration: 10,
      inoteNumber: 5,
      leadInSeconds: 0,
      notes: [
        SimaiChartNote(kind: SimaiNoteKind.tap, time: 1),
        SimaiChartNote(kind: SimaiNoteKind.hold, time: 2, duration: 1),
        SimaiChartNote(
          kind: SimaiNoteKind.slide,
          time: 4,
          delay: 0.5,
          duration: 1,
          lane: 1,
          isBreak: true,
          isStar: true,
          slideSegments: [segment],
          slidePaths: [
            [segment],
            [segment],
          ],
          slideDelays: [0.5, 0.5],
          slideDurations: [1, 2],
          slideBreaks: [false, true],
        ),
        SimaiChartNote(
          kind: SimaiNoteKind.touchHold,
          time: 5,
          duration: 1,
          touchPosition: 'C',
        ),
      ],
    );

    expect(chart.noteCount, 6);
    expect(chart.noteCounts.tap, 1);
    expect(chart.noteCounts.hold, 2);
    expect(chart.noteCounts.slide, 1);
    expect(chart.noteCounts.touch, 0);
    expect(chart.noteCounts.breakNote, 2);
    expect(chart.noteCounts.all, chart.noteCount);
    final completedAtSixSeconds = chart.completedNoteCountsAt(6);
    expect(completedAtSixSeconds.tap, 1);
    expect(completedAtSixSeconds.hold, 2);
    expect(completedAtSixSeconds.slide, 1);
    expect(completedAtSixSeconds.touch, 0);
    expect(completedAtSixSeconds.breakNote, 1);
    expect(completedAtSixSeconds.all, 5);
    expect(completedAtSixSeconds.all, chart.completedNoteCountAt(6));
    expect(chart.completedNoteCountAt(2.5), 1);
    expect(chart.completedNoteCountAt(3), 2);
    expect(chart.completedNoteCountAt(4), 3);
    expect(chart.completedNoteCountAt(5.5), 4);
    expect(chart.completedNoteCountAt(6), 5);
    expect(chart.completedNoteCountAt(6.5), 6);
    expect(chart.breakCount, 2);
    expect(chart.completedBreakCountAt(4), 1);
    expect(chart.completedBreakCountAt(6.5), 2);
    expect(chart.breakCountWithoutEx, 1);
    expect(chart.completedBreakCountWithoutExAt(4), 1);
  });

  test('BREAK 统计区分有保护和无保护', () {
    final chart = SimaiChart(
      title: '',
      artist: '',
      designer: '',
      bpm: 120,
      firstSeconds: 0,
      duration: 3,
      inoteNumber: 5,
      leadInSeconds: 0,
      notes: const [
        SimaiChartNote(
          kind: SimaiNoteKind.breakNote,
          time: 1,
          isBreak: true,
          isEx: true,
        ),
        SimaiChartNote(
          kind: SimaiNoteKind.breakNote,
          time: 2,
          isBreak: true,
        ),
      ],
    );

    expect(chart.noteCounts.breakProtected, 1);
    expect(chart.noteCounts.breakUnprotected, 1);
    expect(chart.noteCounts.breakNote, 2);
    expect(chart.completedNoteCountsAt(1.5).breakProtected, 1);
    expect(chart.completedNoteCountsAt(1.5).breakUnprotected, 0);
  });

  test('Simai 非标准 V 滑按 LXNS 拆成两段直线', () {
    const source = r'''
&bpm=120
&inote_5=
1V56[4:1],
''';
    final chart = SimaiChartParser().parse(source, 5);
    final segments = chart.notes.single.slideSegments;

    expect(segments.map((segment) => segment.type), ['-', '-']);
    expect(segments.map((segment) => segment.start), [1, 5]);
    expect(segments.map((segment) => segment.end), [5, 6]);
  });

  test('Simai 复杂滑条按 LXNS 忽略 V 节拍并固定一拍延迟', () {
    const source = r'''
&bpm=120
&inote_5=
1-4[8:5]V25[4:2]-6[8:7],
''';
    final chart = SimaiChartParser().parse(source, 5);
    final slide = chart.notes.single;

    expect(slide.delay, closeTo(0.5, 0.0001));
    // 2.5 + 1 + 3.5 beats at 120 BPM = 3.5 seconds.
    expect(slide.duration, closeTo(3.5, 0.0001));
  });

  test('Simai 无头 Slide 不生成起始星且延迟音符不参与同时判定', () {
    const source = r'''
&bpm=120
&inote_5=
1?-5[4:1],
1!-5[4:1],
1/`2,
''';
    final chart = SimaiChartParser().parse(source, 5);
    final slides = chart.notes.where(
      (note) => note.kind == SimaiNoteKind.slide,
    );

    expect(slides, hasLength(2));
    expect(slides.every((note) => !note.isStar), isTrue);
    expect(slides.first.headlessMode, 'fade');
    expect(slides.last.headlessMode, 'pop');

    final delayedGroup = chart.notes.where((note) => note.time > 2.9);
    expect(delayedGroup, hasLength(2));
    expect(delayedGroup.every((note) => !note.isSimultaneous), isTrue);
  });

  test('Simai 区分同时音符与同时 Slide', () {
    const source = r'''
&bpm=120
&inote_5=
2bqq7[2:1]/6hb[4:11],
1-5[4:1]/3-7[4:1],
''';
    final chart = SimaiChartParser().parse(source, 5);
    final firstSlide = chart.notes.firstWhere(
      (note) => note.kind == SimaiNoteKind.slide,
    );
    final laterSlides =
        chart.notes
            .where(
              (note) =>
                  note.kind == SimaiNoteKind.slide &&
                  note.time > firstSlide.time,
            )
            .toList();

    expect(firstSlide.isSimultaneous, isTrue);
    expect(firstSlide.hasSimultaneousSlide, isFalse);
    expect(laterSlides, hasLength(2));
    expect(laterSlides.every((note) => note.hasSimultaneousSlide), isTrue);
  });

  test('Simai 同时判定遵循 BREAK 与普通判定的组合规则', () {
    const source = r'''
&bpm=120
&inote_5=
1b/2b,
1b/2,
''';
    final chart = SimaiChartParser().parse(source, 5);

    final breakOnly = chart.notes.take(2).toList();
    final breakWithTap = chart.notes.skip(2).take(2).toList();

    expect(breakOnly, hasLength(2));
    expect(breakOnly.every((note) => !note.isSimultaneous), isTrue);
    expect(breakWithTap, hasLength(2));
    expect(breakWithTap.every((note) => note.isSimultaneous), isTrue);
  });

  test('Slide 镜像键与 LXNS 一致', () {
    expect(mirrorSlideKey(1), 1);
    expect(mirrorSlideKey(2), 8);
    expect(mirrorSlideKey(6), 4);
    expect(mirrorSlideKey(8), 2);
  });

  test('Simai 兼容没有 inote 标记的旧版单难度文件', () {
    const source = '''
&title=旧版谱面
&bpm=120
1,2,
''';
    final chart = SimaiChartParser().parse(source, 5);
    expect(chart.title, '旧版谱面');
    expect(chart.notes, hasLength(2));
  });

  group('A-B 区间循环状态机', () {
    test('支持未设 -> 设 A -> 设 B -> 清除三态流转与边界判定', () {
      var state = ChartAbLoopState.off;
      expect(state.hasStart, isFalse);
      expect(state.isActive, isFalse);
      expect(state.shouldWrap(5.0), isFalse);

      state = state.toggleAt(4.0, 20.0);
      expect(state.hasStart, isTrue);
      expect(state.isPendingEnd, isTrue);
      expect(state.start, 4.0);
      expect(state.end, isNull);

      state = state.toggleAt(9.5, 20.0);
      expect(state.isActive, isTrue);
      expect(state.start, 4.0);
      expect(state.end, 9.5);
      expect(state.shouldWrap(9.4), isFalse);
      expect(state.shouldWrap(9.49), isTrue);
      expect(state.toRangeValues(), const RangeValues(4.0, 9.5));

      state = state.toggleAt(6.0, 20.0);
      expect(state, ChartAbLoopState.off);
    });

    test('B 点早于 A 点时自动交换，两点过近时自动补足最小区间', () {
      final afterA = ChartAbLoopState.off.toggleAt(10.0, 20.0);
      final reversed = afterA.toggleAt(6.0, 20.0);
      expect(reversed.isActive, isTrue);
      expect(reversed.start, 6.0);
      expect(reversed.end, 10.0);

      final tooClose = afterA.toggleAt(10.1, 20.0);
      expect(tooClose.isActive, isTrue);
      expect(tooClose.start, 10.0);
      expect(tooClose.end, 12.0);
    });
  });

  group('SimaiChartRenderCache 持久化渲染缓存', () {
    test('跨 Painter 重建复用几何缓存，仅在镜像或谱面变更时失效', () {
      const source = r'''
&bpm=120
&inote_5=
(120){4}1-5[4:1],2-6[4:1],
''';
      final chartA = SimaiChartParser().parse(source, 5);
      final chartB = SimaiChartParser().parse(source, 5);
      final cache = SimaiChartRenderCache();
      final pos = ValueNotifier<double>(2.2);
      addTearDown(pos.dispose);

      void paintOnce(SimaiChart chart, String mirrorMode) {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        final painter = SimaiChartPainter(
          chart: chart,
          position: pos,
          isPlaying: true,
          hiSpeed: 6,
          playbackSpeed: 1,
          alwaysKeepHiSpeed: false,
          mirrorMode: mirrorMode,
          judgmentLineDesign: 'simple',
          slideRotation: false,
          pinkSlideStart: false,
          highlightExNotes: false,
          normalColorBreakSlide: false,
          ddrColorMode: false,
          ddrColorExtended: false,
          showFireworks: true,
          showHitEffect: true,
          renderCache: cache,
        );
        painter.paint(canvas, const Size(400, 400));
        recorder.endRecording().dispose();
      }

      paintOnce(chartA, 'none');
      expect(cache.chartBindCount, 1);
      expect(cache.mirrorResetCount, 0);
      expect(cache.isBoundTo(chartA), isTrue);

      // 相同谱面与镜像重建 Painter 时不重绑、不清空
      paintOnce(chartA, 'none');
      expect(cache.chartBindCount, 1);
      expect(cache.mirrorResetCount, 0);

      // 仅切换镜像时只重置镜像相关缓存
      paintOnce(chartA, 'horizontal');
      expect(cache.chartBindCount, 1);
      expect(cache.mirrorResetCount, 1);
      expect(cache.isBoundTo(chartA), isTrue);

      // 切换谱面对象时触发完整重绑
      paintOnce(chartB, 'horizontal');
      expect(cache.chartBindCount, 2);
    });

    test('开启保持谱面流速时，音符现实飞行时长与动画时间尺度保持一致', () {
      const source = r'''
&bpm=120
&inote_5=
(120){4}1,
''';
      final chart = SimaiChartParser().parse(source, 5);
      final note = chart.notes.single;
      final pos = ValueNotifier<double>(0);
      addTearDown(pos.dispose);

      SimaiChartPainter createPainter({
        required double speed,
        required bool keepHiSpeed,
      }) => SimaiChartPainter(
        chart: chart,
        position: pos,
        hiSpeed: 6.0,
        playbackSpeed: speed,
        alwaysKeepHiSpeed: keepHiSpeed,
      );

      final base = createPainter(speed: 1.0, keepHiSpeed: true);
      final slowKeep = createPainter(speed: 0.5, keepHiSpeed: true);
      final fastKeep = createPainter(speed: 1.5, keepHiSpeed: true);
      final slowNormal = createPainter(speed: 0.5, keepHiSpeed: false);

      // 开启保持流速时：不同倍速下音符现实飞行耗时（approachTime / speed）恒定相等
      final baseWallApproach = base.approachTimeFor(note) / 1.0;
      expect(
        slowKeep.approachTimeFor(note) / 0.5,
        closeTo(baseWallApproach, 1e-6),
      );
      expect(
        fastKeep.approachTimeFor(note) / 1.5,
        closeTo(baseWallApproach, 1e-6),
      );
      // 动画时间尺度与倍速严格一致，保证打击/烟花/粒子/波纹/淡入与音符同速
      expect(slowKeep.animationTimeScale, closeTo(0.5, 1e-6));
      expect(fastKeep.animationTimeScale, closeTo(1.5, 1e-6));
      // 关闭保持流速时：动画时间尺度保持 1.0（随谱面倍速自然缩放）
      expect(slowNormal.animationTimeScale, closeTo(1.0, 1e-6));
    });

    test('touchSpeed 独立控制 Touch 与 TouchHold 流速且不影响 Tap', () {
      const source = '''
&inote_5=
(120){4}1,A1,Ch[4:1],
''';
      final chart = SimaiChartParser().parse(source, 5);
      final tap = chart.notes[0];
      final touch = chart.notes[1];
      final touchHold = chart.notes[2];
      final pos = ValueNotifier<double>(0);
      addTearDown(pos.dispose);

      final defaultPainter = SimaiChartPainter(
        chart: chart,
        position: pos,
        hiSpeed: 6.0,
      );
      final fastTouchPainter = SimaiChartPainter(
        chart: chart,
        position: pos,
        hiSpeed: 6.0,
        touchSpeed: 9.0,
      );
      final slowTouchPainter = SimaiChartPainter(
        chart: chart,
        position: pos,
        hiSpeed: 6.0,
        touchSpeed: 3.0,
      );

      // Tap 流速仅由 hiSpeed 决定
      expect(
        fastTouchPainter.approachTimeFor(tap),
        closeTo(defaultPainter.approachTimeFor(tap), 1e-6),
      );
      expect(
        slowTouchPainter.approachTimeFor(tap),
        closeTo(defaultPainter.approachTimeFor(tap), 1e-6),
      );

      // Touch 与 TouchHold 随 touchSpeed 增大而缩短接近时间
      expect(
        fastTouchPainter.approachTimeFor(touch),
        lessThan(defaultPainter.approachTimeFor(touch)),
      );
      expect(
        slowTouchPainter.approachTimeFor(touch),
        greaterThan(defaultPainter.approachTimeFor(touch)),
      );
      expect(
        fastTouchPainter.approachTimeFor(touchHold),
        closeTo(fastTouchPainter.approachTimeFor(touch), 1e-6),
      );
      expect(fastTouchPainter.shouldRepaint(defaultPainter), isTrue);
    });
  });

  group('ChartGifExporter rawRgba 编码', () {
    test('将原始 RGBA 帧编码为合法 GIF 字节流', () {
      final frameA = ChartRawRgbaFrame(
        width: 4,
        height: 4,
        rgbaBytes: Uint8List.fromList(
          List<int>.generate(4 * 4 * 4, (i) => i % 4 == 3 ? 255 : 180),
        ),
      );
      final frameB = ChartRawRgbaFrame(
        width: 4,
        height: 4,
        rgbaBytes: Uint8List.fromList(
          List<int>.generate(4 * 4 * 4, (i) => i % 4 == 3 ? 255 : 40),
        ),
      );
      final gifBytes = ChartGifExporter.encodeFramesSync(
        frames: [frameA, frameB],
        frameDurationMs: 50,
      );
      expect(gifBytes, isNotNull);
      expect(gifBytes!.length, greaterThan(20));
      expect(String.fromCharCodes(gifBytes.sublist(0, 3)), 'GIF');
    });
  });
}

Song _song(String id, String version, String category, String type) => Song(
  id: id,
  title: '测试',
  artist: '',
  imageUrl: '',
  category: category,
  gameVersion: version,
  difficulties: [_difficulty('Master', type)],
  chartType: type,
  alias: const [],
);

Difficulty _difficulty(String label, String type) =>
    Difficulty(label: label, value: 13, color: Colors.purple, type: type);
