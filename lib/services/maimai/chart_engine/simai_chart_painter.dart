import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:maittx/services/maimai/chart_engine/slide_area_steps.dart';
import 'package:maittx/services/maimai/chart_engine/slide_bars.dart';
import 'package:maittx/services/maimai/simai_chart_parser.dart';

class SimaiChartBackgroundPainter extends CustomPainter {
  final String judgmentLineDesign;
  final String mirrorMode;
  final bool showBackgroundMedia;
  final ui.Image? sensorImage;

  const SimaiChartBackgroundPainter({
    required this.judgmentLineDesign,
    required this.mirrorMode,
    required this.showBackgroundMedia,
    required this.sensorImage,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..color = showBackgroundMedia ? const Color(0x99000000) : Colors.black,
    );
    if (showBackgroundMedia) {
      // 背景媒体层本身不再做 ClipOval。圆外遮罩位于静态背景 RepaintBoundary
      // 中，只在设置/尺寸变化时绘制一次，避免每个视频帧都触发裁剪合成。
      final videoBounds = Offset.zero & size;
      final outsideVideoCircle = Path.combine(
        PathOperation.difference,
        Path()..addRect(videoBounds),
        Path()..addOval(videoBounds),
      );
      canvas.drawPath(outsideVideoCircle, Paint()..color = Colors.black);
    }
    final center = size.center(Offset.zero);
    final radius = math.min(size.width, size.height) * 0.45;
    if (judgmentLineDesign == 'sensor' && sensorImage != null) {
      final source = Rect.fromLTWH(
        0,
        0,
        sensorImage!.width.toDouble(),
        sensorImage!.height.toDouble(),
      );
      final logicalSize = radius / 0.45;
      final target = Rect.fromCenter(
        center: center + const Offset(0, 8),
        width: logicalSize - 10,
        height: logicalSize - 10,
      );
      canvas.drawImageRect(sensorImage!, source, target, Paint());
    }
    if (judgmentLineDesign == 'simple' || judgmentLineDesign == 'sensor') {
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = radius * (3 / 300)
          ..color = Colors.white,
      );
    }
    if (judgmentLineDesign == 'blind') return;
    for (var lane = 1; lane <= 8; lane++) {
      final mirroredLane = switch (mirrorMode) {
        'horizontal' => 9 - lane,
        'vertical' => const <int>[0, 4, 3, 2, 1, 8, 7, 6, 5][lane],
        'rotate180' => ((lane + 3) % 8) + 1,
        _ => lane,
      };
      final angle =
          -math.pi / 2 + math.pi / 8 + (mirroredLane - 1) * math.pi / 4;
      final point = center + Offset(math.cos(angle), math.sin(angle)) * radius;
      canvas.drawCircle(
        point,
        radius * (9 / 300),
        Paint()..color = Colors.white,
      );
    }
  }

  @override
  bool shouldRepaint(covariant SimaiChartBackgroundPainter oldDelegate) =>
      oldDelegate.judgmentLineDesign != judgmentLineDesign ||
      oldDelegate.mirrorMode != mirrorMode ||
      oldDelegate.showBackgroundMedia != showBackgroundMedia ||
      oldDelegate.sensorImage != sensorImage;
}

class SimaiChartHudPainter extends CustomPainter {
  final SimaiChart chart;
  final ValueListenable<double> position;
  final bool isPlaying;
  final double playbackSpeed;

  final _HudTextCache _bpmCache = _HudTextCache();
  final _HudTextCache _beatCache = _HudTextCache();
  final _HudTextCache _comboCache = _HudTextCache();

  SimaiChartHudPainter({
    required this.chart,
    required this.position,
    required this.isPlaying,
    required this.playbackSpeed,
  }) : super(repaint: position);

  @override
  void paint(Canvas canvas, Size size) {
    final radius = math.min(size.width, size.height) * 0.45;
    final now = position.value;
    final scale = radius / 300;
    final large = math.max(10.0, 22 * scale);
    final small = math.max(8.0, 16 * scale);
    final padding = math.max(8.0, 20 * scale);
    final gap = math.max(2.0, 4 * scale);

    void drawText(
      _HudTextCache cache,
      String value,
      Offset offset, {
      required double fontSize,
      required Color color,
      required TextAlign align,
      bool bold = true,
    }) {
      final painter = cache.layout(
        value: value,
        fontSize: fontSize,
        color: color,
        align: align,
        bold: bold,
        shadowOffset: scale * 2,
      );
      final x = align == TextAlign.right
          ? offset.dx - painter.width
          : offset.dx;
      painter.paint(canvas, Offset(x, offset.dy));
    }

    final currentBpm = chart.bpmAt(now);
    drawText(
      _bpmCache,
      'BPM: ${currentBpm.floor()}',
      Offset(padding, padding),
      fontSize: large,
      color: _bpmColor(now, currentBpm),
      align: TextAlign.left,
    );
    final beat = chart.beatAt(now);
    final measure = beat ~/ 4;
    final beatInMeasure = beat - measure * 4;
    final beatNumber = beatInMeasure.floor() + 1;
    final fraction = ((beatInMeasure - beatInMeasure.floor()) * 100)
        .floor()
        .toString()
        .padLeft(2, '0');
    drawText(
      _beatCache,
      '$measure:$beatNumber.$fraction [1/${chart.divisorAt(now).round()}]',
      Offset(padding, padding + large + gap),
      fontSize: small,
      color: const Color(0xFF94A3B8),
      align: TextAlign.left,
    );
    drawText(
      _comboCache,
      '连击: ${chart.completedNoteCountAt(now)} / ${chart.noteCount}',
      Offset(size.width - padding, padding),
      fontSize: large,
      color: Colors.white,
      align: TextAlign.right,
    );
  }

  Color _bpmColor(double now, double currentBpm) {
    if (!isPlaying) return Colors.white;
    SimaiBpmEvent? changed;
    var previousBpm = chart.bpm;
    var changedFrom = chart.bpm;
    for (final event in chart.bpmEvents) {
      if (event.beat <= 0) continue;
      final eventSeconds = chart.secondsAtBeat(event.beat);
      if (eventSeconds > now) break;
      if (event.bpm != previousBpm) {
        changed = event;
        changedFrom = previousBpm;
      }
      previousBpm = event.bpm;
    }
    if (changed == null || changed.bpm != currentBpm) return Colors.white;
    final eventSeconds = chart.secondsAtBeat(changed.beat);
    final wallSeconds = (now - eventSeconds) / math.max(playbackSpeed, 0.01);
    final progress = ((wallSeconds - 0.05) / 0.45).clamp(0.0, 1.0);
    final flash = changed.bpm > changedFrom ? Colors.red : Colors.green;
    return Color.lerp(flash, Colors.white, progress.toDouble()) ?? Colors.white;
  }

  @override
  bool shouldRepaint(covariant SimaiChartHudPainter oldDelegate) =>
      oldDelegate.chart != chart ||
      oldDelegate.isPlaying != isPlaying ||
      oldDelegate.playbackSpeed != playbackSpeed;
}

class _HudTextCache {
  String? _value;
  double? _fontSize;
  Color? _color;
  TextAlign? _align;
  bool? _bold;
  double? _shadowOffset;
  TextPainter? _painter;

  TextPainter layout({
    required String value,
    required double fontSize,
    required Color color,
    required TextAlign align,
    required bool bold,
    required double shadowOffset,
  }) {
    final existing = _painter;
    if (existing != null &&
        _value == value &&
        _fontSize == fontSize &&
        _color == color &&
        _align == align &&
        _bold == bold &&
        _shadowOffset == shadowOffset) {
      return existing;
    }
    _value = value;
    _fontSize = fontSize;
    _color = color;
    _align = align;
    _bold = bold;
    _shadowOffset = shadowOffset;
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: bold ? FontWeight.bold : FontWeight.normal,
          shadows: [
            Shadow(
              color: const Color(0xBF000000),
              offset: Offset(shadowOffset, shadowOffset),
            ),
          ],
        ),
      ),
      textDirection: TextDirection.ltr,
      textAlign: align,
    )..layout();
    _painter = painter;
    return painter;
  }
}

class _SlideArcLutPoint {
  final Offset point;
  final double distance;

  const _SlideArcLutPoint(this.point, this.distance);
}

class _SlideSegmentLut {
  final List<_SlideArcLutPoint> points;
  final Offset center;
  final double radius;
  final String mirrorMode;

  const _SlideSegmentLut(
    this.points,
    this.center,
    this.radius,
    this.mirrorMode,
  );

  double get length => points.isEmpty ? 0 : points.last.distance;
}

class _SlidePathMetrics {
  final List<_SlideSegmentLut> luts;
  final List<double> lengths;
  final List<double> starts;
  final List<double> ends;
  final double totalLength;

  const _SlidePathMetrics(
    this.luts,
    this.lengths,
    this.starts,
    this.ends,
    this.totalLength,
  );
}

class _ApproachGroup {
  final int key;
  final double time;
  final int firstIndex;
  int lastIndex;

  _ApproachGroup(this.key, this.time, this.firstIndex) : lastIndex = firstIndex;
}

class _SlideArrowGeometry {
  final Path path;
  final Path leftHalf;
  final Path shadowPath;
  final List<Offset> pathPoints;
  final List<Offset> leftHalfPoints;
  final List<Offset> shadowPoints;

  const _SlideArrowGeometry(
    this.path,
    this.leftHalf,
    this.shadowPath,
    this.pathPoints,
    this.leftHalfPoints,
    this.shadowPoints,
  );
}

class _StarPathGeometry {
  final Path outer;
  final Path inner;
  final Path ring;
  final Path exRing;
  final Path splitFillRing;

  const _StarPathGeometry(
    this.outer,
    this.inner,
    this.ring,
    this.exRing,
    this.splitFillRing,
  );
}

class _TouchTemplate {
  final List<Path> outerPieces;
  final List<Path> innerPieces;
  final List<Path> outlinePieces;
  final List<Offset> localTips;
  final List<Offset> localLefts;
  final List<Offset> localRights;
  final double cornerRadius;

  const _TouchTemplate(
    this.outerPieces,
    this.innerPieces,
    this.outlinePieces,
    this.localTips,
    this.localLefts,
    this.localRights,
    this.cornerRadius,
  );
}

class _TouchPaints {
  final Paint black;
  final Paint white;
  final Paint? solidFill;
  final List<Paint>? holdFills;
  final Paint innerFill;
  final Paint centerBlack;
  final Paint centerFill;
  final Paint centerWhite;

  const _TouchPaints(
    this.black,
    this.white,
    this.solidFill,
    this.holdFills,
    this.innerFill,
    this.centerBlack,
    this.centerFill,
    this.centerWhite,
  );
}

/// 持久化谱面渲染缓存：由页面 State 长期持有，避免每次 setState 重建
/// [SimaiChartPainter] 时清空滑条 LUT、路径、打击事件和接近组缓存导致掉帧。
class SimaiChartRenderCache {
  SimaiChart? _boundChart;
  String? _boundMirrorMode;
  int _chartBindCount = 0;
  int _mirrorResetCount = 0;

  final Map<SimaiSlideSegment, _SlideSegmentLut> _slideLutCache = {};
  final Map<
    SimaiSlideSegment,
    ({
      List<({Offset point, double angle})> chain,
      Offset center,
      double radius,
      String mirrorMode,
    })
  >
  _slideChainCache = {};
  final Map<SimaiChartNote, List<List<SimaiSlideSegment>>> _slidePathsCache =
      {};
  final Map<SimaiChartNote, List<int>> _slidePathIndexesCache = {};
  final Map<List<SimaiSlideSegment>, _SlidePathMetrics> _slideMetricsCache = {};
  final Map<
    List<SimaiSlideSegment>,
    ({
      List<double> distances,
      List<double> angles,
      double total,
      Offset center,
      double radius,
      String mirrorMode,
    })
  >
  _slideTangentCache = {};
  final Map<(int, Color, Color), List<(Path, Paint)>> _tapSectorCache = {};
  final Map<bool, Path> _tapExRingCache = {};
  final Map<(bool, double), _TouchTemplate> _touchTemplateCache = {};
  final Map<int, Path> _touchHitSparklePaths = {};
  final Map<(int, int), Paint> _touchHitSparklePaints = {};
  final Map<
    SimaiSlideSegment,
    ({(Offset, double, int, bool, bool) key, List<Path> paths})
  >
  _slideBatchCache = {};
  List<({SimaiChartNote note, double time, bool star})>? _hitEventsCache;
  List<double>? _hitEventTimesCache;
  List<({SimaiChartNote note, double time})>? _touchHoldReleaseCache;
  List<double>? _touchHoldReleaseTimesCache;
  List<SimaiChartNote>? _touchHitNotesCache;
  List<double>? _touchHitTimesCache;
  List<SimaiChartNote>? _rippleNotesCache;
  double? _maxRippleDurationCache;
  List<({SimaiChartNote note, double time})>? _fireworkCache;
  List<double>? _fireworkTimesCache;
  List<SimaiChartNote>? _touchRenderNotesCache;
  List<SimaiChartNote>? _touchRenderNotesSource;
  List<double>? _touchRenderEndPrefixCache;
  List<_ApproachGroup>? _approachGroupsCache;
  _SlideArrowGeometry? _slideArrowGeometryCache;
  _StarPathGeometry? _starPathGeometryCache;
  _StarPathGeometry? _highlightExStarPathGeometryCache;
  double? _minNoteHiSpeedCache;
  List<double>? _visibleEndPrefix;
  List<SimaiChartNote>? _visibleEndPrefixNotes;

  int get chartBindCount => _chartBindCount;
  int get mirrorResetCount => _mirrorResetCount;
  int get slideLutEntries => _slideLutCache.length;
  bool isBoundTo(SimaiChart chart) => identical(_boundChart, chart);

  /// 将缓存绑定到当前谱面与镜像模式，仅对受影响的子集执行定向失效。
  void bind(SimaiChart chart, String mirrorMode) {
    if (!identical(_boundChart, chart)) {
      _boundChart = chart;
      _boundMirrorMode = mirrorMode;
      _chartBindCount++;
      _clearChartScopedCaches();
      return;
    }
    if (_boundMirrorMode != mirrorMode) {
      _boundMirrorMode = mirrorMode;
      _mirrorResetCount++;
      _clearMirrorScopedCaches();
    }
  }

  void _clearMirrorScopedCaches() {
    _slideLutCache.clear();
    _slideChainCache.clear();
    _slideMetricsCache.clear();
    _slideTangentCache.clear();
    _slideBatchCache.clear();
  }

  void _clearChartScopedCaches() {
    _clearMirrorScopedCaches();
    _slidePathsCache.clear();
    _slidePathIndexesCache.clear();
    _touchTemplateCache.clear();
    _hitEventsCache = null;
    _hitEventTimesCache = null;
    _touchHoldReleaseCache = null;
    _touchHoldReleaseTimesCache = null;
    _touchHitNotesCache = null;
    _touchHitTimesCache = null;
    _rippleNotesCache = null;
    _maxRippleDurationCache = null;
    _fireworkCache = null;
    _fireworkTimesCache = null;
    _touchRenderNotesCache = null;
    _touchRenderNotesSource = null;
    _touchRenderEndPrefixCache = null;
    _approachGroupsCache = null;
    _minNoteHiSpeedCache = null;
    _visibleEndPrefix = null;
    _visibleEndPrefixNotes = null;
  }

  void clear() {
    _boundChart = null;
    _boundMirrorMode = null;
    _clearChartScopedCaches();
    _tapSectorCache.clear();
    _tapExRingCache.clear();
    _touchHitSparklePaths.clear();
    _touchHitSparklePaints.clear();
    _slideArrowGeometryCache = null;
    _starPathGeometryCache = null;
    _highlightExStarPathGeometryCache = null;
  }
}

class SimaiChartPainter extends CustomPainter {
  final SimaiChart chart;
  final ValueListenable<double> position;
  final bool isPlaying;
  final double hiSpeed;
  final double? touchSpeed;
  final double playbackSpeed;
  final bool alwaysKeepHiSpeed;
  final String mirrorMode;
  final String judgmentLineDesign;
  final bool slideRotation;
  final bool pinkSlideStart;
  final bool highlightExNotes;
  final bool normalColorBreakSlide;
  final bool ddrColorMode;
  final bool ddrColorExtended;
  final bool showFireworks;
  final bool showHitEffect;
  final bool showBackgroundVideo;
  final ui.Image? sensorImage;
  final SimaiChartRenderCache _cache;

  Map<SimaiSlideSegment, _SlideSegmentLut> get _slideLutCache =>
      _cache._slideLutCache;
  Map<
    SimaiSlideSegment,
    ({
      List<({Offset point, double angle})> chain,
      Offset center,
      double radius,
      String mirrorMode,
    })
  >
  get _slideChainCache => _cache._slideChainCache;
  Map<SimaiChartNote, List<List<SimaiSlideSegment>>> get _slidePathsCache =>
      _cache._slidePathsCache;
  Map<SimaiChartNote, List<int>> get _slidePathIndexesCache =>
      _cache._slidePathIndexesCache;
  Map<List<SimaiSlideSegment>, _SlidePathMetrics> get _slideMetricsCache =>
      _cache._slideMetricsCache;
  Map<(int, Color, Color), List<(Path, Paint)>> get _tapSectorCache =>
      _cache._tapSectorCache;
  Map<bool, Path> get _tapExRingCache => _cache._tapExRingCache;
  Map<(bool, double), _TouchTemplate> get _touchTemplateCache =>
      _cache._touchTemplateCache;
  Map<
    SimaiSlideSegment,
    ({(Offset, double, int, bool, bool) key, List<Path> paths})
  >
  get _slideBatchCache => _cache._slideBatchCache;
  List<({SimaiChartNote note, double time, bool star})>? get _hitEventsCache =>
      _cache._hitEventsCache;
  set _hitEventsCache(
    List<({SimaiChartNote note, double time, bool star})>? value,
  ) => _cache._hitEventsCache = value;
  List<double>? get _hitEventTimesCache => _cache._hitEventTimesCache;
  set _hitEventTimesCache(List<double>? value) =>
      _cache._hitEventTimesCache = value;
  List<({SimaiChartNote note, double time})>? get _touchHoldReleaseCache =>
      _cache._touchHoldReleaseCache;
  set _touchHoldReleaseCache(
    List<({SimaiChartNote note, double time})>? value,
  ) => _cache._touchHoldReleaseCache = value;
  List<double>? get _touchHoldReleaseTimesCache =>
      _cache._touchHoldReleaseTimesCache;
  set _touchHoldReleaseTimesCache(List<double>? value) =>
      _cache._touchHoldReleaseTimesCache = value;
  List<SimaiChartNote>? get _touchHitNotesCache => _cache._touchHitNotesCache;
  set _touchHitNotesCache(List<SimaiChartNote>? value) =>
      _cache._touchHitNotesCache = value;
  List<double>? get _touchHitTimesCache => _cache._touchHitTimesCache;
  set _touchHitTimesCache(List<double>? value) =>
      _cache._touchHitTimesCache = value;
  List<SimaiChartNote>? get _rippleNotesCache => _cache._rippleNotesCache;
  set _rippleNotesCache(List<SimaiChartNote>? value) =>
      _cache._rippleNotesCache = value;
  double? get _maxRippleDurationCache => _cache._maxRippleDurationCache;
  set _maxRippleDurationCache(double? value) =>
      _cache._maxRippleDurationCache = value;
  List<({SimaiChartNote note, double time})>? get _fireworkCache =>
      _cache._fireworkCache;
  set _fireworkCache(List<({SimaiChartNote note, double time})>? value) =>
      _cache._fireworkCache = value;
  List<double>? get _fireworkTimesCache => _cache._fireworkTimesCache;
  set _fireworkTimesCache(List<double>? value) =>
      _cache._fireworkTimesCache = value;
  List<SimaiChartNote>? get _touchRenderNotesCache =>
      _cache._touchRenderNotesCache;
  set _touchRenderNotesCache(List<SimaiChartNote>? value) =>
      _cache._touchRenderNotesCache = value;
  List<SimaiChartNote>? get _touchRenderNotesSource =>
      _cache._touchRenderNotesSource;
  set _touchRenderNotesSource(List<SimaiChartNote>? value) =>
      _cache._touchRenderNotesSource = value;
  List<double>? get _touchRenderEndPrefixCache =>
      _cache._touchRenderEndPrefixCache;
  set _touchRenderEndPrefixCache(List<double>? value) =>
      _cache._touchRenderEndPrefixCache = value;
  List<_ApproachGroup>? get _approachGroupsCache => _cache._approachGroupsCache;
  set _approachGroupsCache(List<_ApproachGroup>? value) =>
      _cache._approachGroupsCache = value;
  _SlideArrowGeometry? get _slideArrowGeometryCache =>
      _cache._slideArrowGeometryCache;
  set _slideArrowGeometryCache(_SlideArrowGeometry? value) =>
      _cache._slideArrowGeometryCache = value;
  _StarPathGeometry? get _starPathGeometryCache => _cache._starPathGeometryCache;
  set _starPathGeometryCache(_StarPathGeometry? value) =>
      _cache._starPathGeometryCache = value;
  _StarPathGeometry? get _highlightExStarPathGeometryCache =>
      _cache._highlightExStarPathGeometryCache;
  set _highlightExStarPathGeometryCache(_StarPathGeometry? value) =>
      _cache._highlightExStarPathGeometryCache = value;
  double? get _minNoteHiSpeedCache => _cache._minNoteHiSpeedCache;
  set _minNoteHiSpeedCache(double? value) => _cache._minNoteHiSpeedCache = value;
  List<double>? get _visibleEndPrefix => _cache._visibleEndPrefix;
  set _visibleEndPrefix(List<double>? value) => _cache._visibleEndPrefix = value;
  List<SimaiChartNote>? get _visibleEndPrefixNotes =>
      _cache._visibleEndPrefixNotes;
  set _visibleEndPrefixNotes(List<SimaiChartNote>? value) =>
      _cache._visibleEndPrefixNotes = value;

  SimaiChartPainter({
    required this.chart,
    required this.position,
    SimaiChartRenderCache? renderCache,
    this.isPlaying = false,
    this.hiSpeed = 1,
    this.touchSpeed,
    this.playbackSpeed = 1,
    this.alwaysKeepHiSpeed = false,
    this.mirrorMode = 'none',
    this.judgmentLineDesign = 'simple',
    this.slideRotation = false,
    this.pinkSlideStart = false,
    this.highlightExNotes = false,
    this.normalColorBreakSlide = false,
    this.ddrColorMode = false,
    this.ddrColorExtended = false,
    this.showFireworks = true,
    this.showHitEffect = true,
    this.showBackgroundVideo = false,
    this.sensorImage,
  }) : _cache = renderCache ?? SimaiChartRenderCache(),
       super(repaint: position);

  @override
  void paint(Canvas canvas, Size size) {
    _cache.bind(chart, mirrorMode);
    _paintFrame(canvas, size);
  }

  void _paintFrame(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    // LXNS uses a square logical canvas and keeps the judgement ring at 45% of
    // its side.  Keeping that ratio also makes the note sizes line up with the
    // engine's 300-unit design constants.
    final radius = math.min(size.width, size.height) * 0.45;
    final now = position.value;
    final lookAhead = _lookAheadTime();
    final endTime = now + lookAhead;
    final end = _upperBound(chart.notes, endTime);
    final start = _visibleStartIndex(now, end);
    final touchWindow = _touchRenderWindow(now, endTime);
    final touchNotes = _touchRenderNotes;

    // LXNS clips notes and hit effects to the inner edge of the square canvas.
    canvas.save();
    // Keep the original antialiased edge, including clipped hit-effect glow.
    final clipDiameter = math.min(size.width, size.height);
    final clipRect = Rect.fromCenter(
      center: center,
      width: clipDiameter,
      height: clipDiameter,
    );
    canvas.clipRRect(
      RRect.fromRectAndRadius(clipRect, Radius.circular(clipDiameter * 0.5)),
      doAntiAlias: true,
    );
    _drawFireworks(canvas, center, radius, now, start, endTime);
    for (var index = end - 1; index >= start; index--) {
      final note = chart.notes[index];
      if (note.kind == SimaiNoteKind.slide) {
        _drawSlide(canvas, center, radius, note, now, drawApproachArc: false);
      }
    }
    // LXNS renders the moving slide stars below all approach indicators.
    for (var index = end - 1; index >= start; index--) {
      final note = chart.notes[index];
      if (note.kind == SimaiNoteKind.slide) {
        _drawSlideHead(
          canvas,
          center,
          radius,
          note,
          now,
          drawStart: false,
          drawTracing: true,
        );
      }
    }
    // LXNS 先按时间正序绘制 Hold/Slide 接近弧和同拍连接线。
    _drawApproachIndicators(canvas, center, radius, now, start, endTime);

    // TAP 接近弧属于 layeredHeads，单独按 LXNS 的反序绘制。
    for (var index = end - 1; index >= start; index--) {
      final note = chart.notes[index];
      if (note.kind != SimaiNoteKind.tap &&
          note.kind != SimaiNoteKind.breakNote) {
        continue;
      }
      _drawApproachForNote(canvas, center, radius, note, now);
    }
    final visibleTouchCounts = <String, int>{};
    final touchTailWindow = _touchTailWindow;
    for (var index = touchWindow.start; index < touchWindow.end; index++) {
      final note = touchNotes[index];
      // LXNS uses normal TOUCH notes (not touch-hold starts) to decide how
      // many sensor borders are visible at one position.
      final timeDiff = note.time - now;
      if (note.kind == SimaiNoteKind.touch &&
          timeDiff <= _approachTime(note) &&
          timeDiff >= -touchTailWindow) {
        final key = note.touchPosition ?? 'C';
        visibleTouchCounts[key] = (visibleTouchCounts[key] ?? 0) + 1;
      }
    }
    for (var index = end - 1; index >= start; index--) {
      final note = chart.notes[index];
      if (note.kind != SimaiNoteKind.slide &&
          note.kind != SimaiNoteKind.touch &&
          note.kind != SimaiNoteKind.touchHold) {
        _drawNote(canvas, center, radius, note, now);
      } else if (note.kind == SimaiNoteKind.slide) {
        _drawSlideHead(
          canvas,
          center,
          radius,
          note,
          now,
          drawStart: true,
          drawTracing: false,
        );
      }
    }
    // LXNS puts sensor borders above button notes and below touch sprites.
    // The count comes only from normal touches, but the border itself is
    // rendered once per visible Touch/Touch Hold in reverse note order.  This
    // preserves the source renderer's per-note color and antialiasing order
    // when different timestamps overlap at one sensor.
    for (var index = touchWindow.end - 1; index >= touchWindow.start; index--) {
      final note = touchNotes[index];
      final touchPosition = note.touchPosition ?? 'C';
      _drawTouchBorder(
        canvas,
        _touchPoint(touchPosition, center, radius),
        radius,
        visibleTouchCounts[touchPosition] ?? 0,
        note.isSimultaneous,
      );
    }
    for (var index = touchWindow.end - 1; index >= touchWindow.start; index--) {
      _drawNote(
        canvas,
        center,
        radius,
        touchNotes[index],
        now,
      );
    }
    _drawHitEffects(canvas, center, radius, now, start, endTime);
    canvas.restore();
  }

  void _drawApproachIndicators(
    Canvas canvas,
    Offset center,
    double radius,
    double now,
    int start,
    double endTime,
  ) {
    final groups = _approachGroups;
    final end = _upperBound(chart.notes, endTime);
    var groupStart = 0;
    var low = 0;
    var high = groups.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (groups[middle].lastIndex < start) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    groupStart = low;
    for (
      var groupIndex = groupStart;
      groupIndex < groups.length;
      groupIndex++
    ) {
      final group = groups[groupIndex];
      if (group.time > endTime) break;
      final points = <({int lane, Offset point})>[];
      final firstIndex = math.max(start, group.firstIndex);
      final lastIndex = math.min(end - 1, group.lastIndex);
      for (var noteIndex = firstIndex; noteIndex <= lastIndex; noteIndex++) {
        final note = chart.notes[noteIndex];
        if ((note.kind != SimaiNoteKind.hold &&
                note.kind != SimaiNoteKind.slide) ||
            (note.kind == SimaiNoteKind.slide && note.headlessMode != null) ||
            note.lane == null) {
          continue;
        }
        if (note.time <= now) continue;
        final position = _calculateNotePosition(center, radius, note, now);
        if (!position.visible) continue;
        final color = note.isBreak
            ? const Color(0xFFFF8C00)
            // 分歧/同起点多路径只会让滑条轨迹和移动星头变金色；
            // 起始接近弧是否为金色仍只看同拍判定音符数量。
            : note.isSimultaneous
            ? const Color(0xFFFFD700)
            : note.kind == SimaiNoteKind.slide && note.slideHeadAsTap
            ? const Color(0xFFFF69B4)
            : const Color(0xFF01FBFD);
        _drawApproachArc(
          canvas,
          center,
          radius,
          note.lane!,
          position.point,
          color,
        );
        points.add((lane: note.lane!, point: position.point));
      }
      if (points.length < 2) continue;
      for (var first = 0; first < points.length; first++) {
        for (var second = first + 1; second < points.length; second++) {
          _drawSimultaneousConnector(
            canvas,
            center,
            radius,
            (points[first].point - center).distance,
            points[first].lane,
            points[second].lane,
          );
        }
      }
    }
  }

  List<_ApproachGroup> get _approachGroups {
    final cached = _approachGroupsCache;
    if (cached != null) return cached;
    final groups = <_ApproachGroup>[];
    int? previousKey;
    for (var index = 0; index < chart.notes.length; index++) {
      final note = chart.notes[index];
      if ((note.kind != SimaiNoteKind.hold &&
              note.kind != SimaiNoteKind.slide) ||
          (note.kind == SimaiNoteKind.slide && note.headlessMode != null) ||
          note.lane == null) {
        continue;
      }
      // LXNS 以 timingMs.toFixed(3) 分组，即保留到微秒精度。
      final key = (note.time * 1000000).round();
      if (previousKey == key && groups.isNotEmpty) {
        groups.last.lastIndex = index;
      } else {
        groups.add(_ApproachGroup(key, note.time, index));
        previousKey = key;
      }
    }
    _approachGroupsCache = groups;
    return groups;
  }

  void _drawFireworks(
    Canvas canvas,
    Offset center,
    double radius,
    double now,
    int start,
    double endTime,
  ) {
    if (!showFireworks) return;
    final events = _fireworkEvents;
    final eventIndex = _upperBoundTimes(_fireworkTimes, now) - 1;
    if (eventIndex < 0) return;
    final event = events[eventIndex];
    final latest = event.note;
    final latestTime = event.time;
    final age = _animationSeconds(now - latestTime);
    if (age < 0 || age > 1.333) return;
    _drawTouchFirework(
      canvas,
      _touchPoint(latest.touchPosition ?? 'C', center, radius),
      radius,
      latestTime,
      now,
    );
  }

  /// LXNS 将命中特效作为独立的最上层绘制，避免被后续 note 盖住。
  void _drawHitEffects(
    Canvas canvas,
    Offset center,
    double radius,
    double now,
    int start,
    double endTime,
  ) {
    if (!showHitEffect) return;
    _drawHoldPressEffects(canvas, center, radius, now, start, endTime);
    // LXNS 的最上层特效顺序固定为：按压波纹、Touch Hold 释放、
    // 普通 Touch 命中、按钮命中。分开绘制，避免同拍重叠时层级相反。
    _drawTouchHoldReleaseEffects(canvas, center, radius, now, endTime);
    _drawTouchHitEffects(canvas, center, radius, now);
    final hitEvents = _hitEvents;
    final hitTimes = _hitEventTimes;
    final currentEnd = _upperBoundTimes(hitTimes, now);
    final effectStart = _lowerBoundTimes(
      hitTimes,
      now - 0.45 * _animationTimeScale,
    );
    if (effectStart >= currentEnd) return;
    final latestButtonHit = <int, double>{};

    // 同一按钮后到的命中特效会让先前特效退场，只扫描活跃特效窗口即可。
    for (var index = effectStart; index < currentEnd; index++) {
      final event = hitEvents[index];
      // 未来的事件不能提前盖掉当前正在播放的特效。LXNS 只会用已经
      // 判定的 note 更新 lastHitTimingByPos。
      final lane = event.note.lane;
      if (lane == null) continue;
      final previous = latestButtonHit[lane];
      if (previous == null || event.time > previous) {
        latestButtonHit[lane] = event.time;
      }
    }

    for (var index = effectStart; index < currentEnd; index++) {
      final event = hitEvents[index];
      final lane = event.note.lane;
      if (lane != null && latestButtonHit[lane]! > event.time) {
        continue;
      }

      final point = _lanePoint(event.note.lane ?? 1, center, radius);
      final angle = _laneAngle(event.note.lane ?? 1);
      final age = _animationSeconds(now - event.time);
      _drawHitEffect(
        canvas,
        point,
        radius,
        const Color(0xFFF5EA72),
        event.star,
        -age,
        angle: angle,
      );
    }
  }

  void _drawTouchHoldReleaseEffects(
    Canvas canvas,
    Offset center,
    double radius,
    double now,
    double endTime,
  ) {
    final events = _touchHoldReleaseEvents;
    final times = _touchHoldReleaseTimes;
    final first = _lowerBoundTimes(times, now - 0.45 * _animationTimeScale);
    final last = _upperBoundTimes(times, now);
    for (var index = first; index < last; index++) {
      final event = events[index];
      final note = event.note;
      final age = _animationSeconds(now - event.time);
      final point = _touchPoint(note.touchPosition ?? 'C', center, radius);
      _drawHitEffect(
        canvas,
        point,
        radius,
        const Color(0xFFF5EA72),
        false,
        -age,
        angle: _touchHoldReleaseAngle(note.touchPosition ?? 'C', center, point),
      );
    }
  }

  void _drawHoldPressEffects(
    Canvas canvas,
    Offset center,
    double radius,
    double now,
    int start,
    double endTime,
  ) {
    const cycle = 16 / 60;
    const lifetime = 11 / 60;
    const attack = 1 / 60;
    const emitOffsets = <double>[0, 4 / 60, 8 / 60];
    final rippleNotes = <({Offset point, double startTime, double endTime})>[];
    // Hold 起点可能早于普通 note 的 12 秒可见窗口，但只要尾部尚未到达，
    // LXNS 仍会继续播放按压波纹，因此这里不能从 start 粗筛开始扫描。
    // LXNS 先画按钮 Hold，再画 Touch Hold；同拍重叠时后者在上层。
    final notes = _rippleNotes;
    final first = _lowerBoundNoteTimes(
      notes,
      now - (_maxRippleDurationCache ?? 0),
    );
    final last = _upperBoundNoteTimes(notes, now);
    for (var index = first; index < last; index++) {
      final note = notes[index];
      final finish = note.time + note.duration;
      if (now >= finish) continue;
      final point = note.kind == SimaiNoteKind.hold
          ? _lanePoint(note.lane ?? 1, center, radius)
          : _touchPoint(note.touchPosition ?? 'C', center, radius);
      rippleNotes.add((point: point, startTime: note.time, endTime: finish));
    }
    if (rippleNotes.isEmpty) return;

    ({Offset point, double radius, double alpha})? strongestWave;
    for (final note in rippleNotes) {
      final elapsed = _animationSeconds(now - note.startTime);
      final firstCycle = ((elapsed - lifetime) / cycle).floor();
      final lastCycle = (elapsed / cycle).floor();
      for (
        var currentCycle = firstCycle;
        currentCycle <= lastCycle;
        currentCycle++
      ) {
        for (final offset in emitOffsets) {
          final age = elapsed - (currentCycle * cycle + offset);
          if (age < 0 || age >= lifetime) continue;
          final waveRadius = (0.1355 + 0.735 * age) * radius;
          final alpha = math.min(1.0, (lifetime - age) / (lifetime - attack));
          if (waveRadius >= 0.75 && alpha > 0.02) {
            final candidate = (
              point: note.point,
              radius: waveRadius,
              alpha: alpha,
            );
            final previous = strongestWave;
            if (previous == null ||
                candidate.alpha > previous.alpha ||
                (candidate.alpha == previous.alpha &&
                    candidate.radius > previous.radius)) {
              strongestWave = candidate;
            }
          }
        }
      }
    }
    final wave = strongestWave;
    if (wave != null) {
      _drawHoldRipple(canvas, wave.point, wave.radius, wave.alpha);
    }
  }

  void _drawHoldRipple(
    Canvas canvas,
    Offset point,
    double peakRadius,
    double alpha,
  ) {
    final inner = peakRadius * 0.8;
    final outer = peakRadius * 1.2;
    if (outer - inner < 0.5 || alpha <= 0.02) return;
    final width = outer - inner;
    final centerRadius = (inner + outer) / 2;
    canvas.drawCircle(
      point,
      centerRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..color = Color.fromRGBO(255, 214, 92, alpha * 0.5),
    );
    canvas.drawCircle(
      point,
      centerRadius,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = width * 0.32
        ..color = Color.fromRGBO(255, 246, 186, alpha * 0.72),
    );
  }

  void _drawTouchHitEffects(
    Canvas canvas,
    Offset center,
    double radius,
    double now,
  ) {
    const life = 0.5;
    final windowStart = now - life * _animationTimeScale;
    final latestByPosition = <String, double>{};
    final notes = _touchHitNotes;
    final times = _touchHitTimes;
    final first = _lowerBoundTimes(times, windowStart);
    final last = _upperBoundTimes(times, now);
    // 与 LXNS 的独立 touch 命中特效窗口一致，不依赖 note 的当前可见索引。
    for (var index = first; index < last; index++) {
      final note = notes[index];
      final position = note.touchPosition ?? 'C';
      final previous = latestByPosition[position];
      if (previous == null || note.time > previous) {
        latestByPosition[position] = note.time;
      }
    }

    if (latestByPosition.isEmpty) return;
    canvas.save();
    for (var index = first; index < last; index++) {
      final note = notes[index];
      final position = note.touchPosition ?? 'C';
      if (latestByPosition[position] != note.time) continue;
      final age = _animationSeconds(now - note.time);
      if (age < 0 || age >= life) continue;
      final point = _touchPoint(position, center, radius);
      _drawTouchHitRing(canvas, point, radius, age);
      final seed = _touchHitSeed(note);
      _drawTouchHitStarBurst(
        canvas,
        point,
        radius,
        age,
        seed,
        8,
        0.5 * 70,
        0.3 * 70,
        0,
        0,
      );
      _drawTouchHitStarBurst(
        canvas,
        point,
        radius,
        age,
        seed ^ 0x85EBCA77,
        8,
        0.6 * 70,
        0.6 * 70,
        10 * 70,
        2 * 70,
      );
    }
    canvas.restore();
  }

  int _touchHitSeed(SimaiChartNote note) {
    // LXNS 以 timingMs * 1000（微秒）作为粒子随机种子。这里的
    // note.time 是秒，因此需要乘 1,000,000 才能得到相同形态。
    var seed = (note.time * 1000000).round();
    final position = note.touchPosition ?? 'C';
    for (var index = 0; index < position.length; index++) {
      seed =
          (seed ^ (position.codeUnitAt(index) * (index + 1) * 73856093)) &
          0xFFFFFFFF;
    }
    return seed;
  }

  double _touchHitHash(int seed) {
    var value = (seed * 1664525 + 1013904223) & 0xFFFFFFFF;
    value = (value ^ (value >> 16)) & 0xFFFFFFFF;
    return value / 4294967296.0;
  }

  double _touchHitHermite(
    List<(double, double, double, double)> keys,
    double value,
  ) {
    if (value <= keys.first.$1) return keys.first.$2;
    if (value >= keys.last.$1) return keys.last.$2;
    for (var index = 0; index < keys.length - 1; index++) {
      final first = keys[index];
      final second = keys[index + 1];
      if (value < first.$1 || value > second.$1) continue;
      final span = second.$1 - first.$1;
      final u = (value - first.$1) / span;
      final u2 = u * u;
      final u3 = u2 * u;
      return (2 * u3 - 3 * u2 + 1) * first.$2 +
          (u3 - 2 * u2 + u) * first.$4 * span +
          (-2 * u3 + 3 * u2) * second.$2 +
          (u3 - u2) * second.$3 * span;
    }
    return keys.last.$2;
  }

  double _touchHitLinear(List<(double, double)> keys, double value) {
    if (value <= keys.first.$1) return keys.first.$2;
    if (value >= keys.last.$1) return keys.last.$2;
    for (var index = 0; index < keys.length - 1; index++) {
      final first = keys[index];
      final second = keys[index + 1];
      if (value < first.$1 || value > second.$1) continue;
      final fraction = (value - first.$1) / (second.$1 - first.$1);
      return first.$2 + (second.$2 - first.$2) * fraction;
    }
    return keys.last.$2;
  }

  void _drawTouchHitRing(
    Canvas canvas,
    Offset point,
    double radius,
    double age,
  ) {
    const sizeKeys = <(double, double, double, double)>[
      (0, 0, 10.02783, 10.02783),
      (0.0734887, 0.482223, 2.93804, 2.93804),
      (0.3209003, 0.834577, 0.592962, 0.592962),
      (1, 1, 0.180534, 0.180534),
    ];
    const alphaKeys = <(double, double)>[
      (0, 1),
      (5484 / 65535, 1),
      (18591 / 65535, 0.141176),
      (31029 / 65535, 0.031373),
      (45607 / 65535, 0),
      (1, 0),
    ];
    const profile = <double>[
      0.666,
      0.667,
      0.671,
      0.679,
      0.685,
      0.693,
      0.7,
      0.709,
      0.718,
      0.727,
      0.736,
      0.744,
      0.753,
      0.763,
      0.772,
      0.781,
      0.791,
      0.8,
      0.809,
      0.818,
      0.826,
      0.835,
      0.843,
      0.851,
      0.858,
      0.866,
      0.872,
      0.879,
      0.887,
      0.896,
      0.905,
      0.913,
      0.922,
      0.93,
      0.938,
      0.946,
      0.953,
      0.959,
      0.964,
      0.969,
      0.974,
      0.977,
      0.981,
      0.984,
      0.986,
      0.987,
      0.989,
      0.993,
      0.998,
      1,
      0.896,
      0.584,
      0.374,
      0.248,
      0.155,
      0.087,
      0.038,
      0.008,
      0.002,
      0,
      0,
      0,
    ];
    final lifeProgress = (age / 0.5).clamp(0.0, 1.0);
    final size = math.max(0.0, _touchHitHermite(sizeKeys, lifeProgress));
    final diameter = math.min(540.0, 2.5 * 70 * size);
    final ringRadius = diameter * (radius / 480) / 2;
    if (ringRadius < 0.5) return;
    final alpha = _touchHitLinear(alphaKeys, lifeProgress);
    if (alpha <= 0.01) return;
    // The source effect is a stack of 48 annular paths. Its alpha only varies
    // radially, so the same profile can be rendered by one plus-blended shader
    // without changing the sampled curve or the visible glow.
    final colors = <Color>[];
    final stops = <double>[];
    for (var index = 0; index < 48; index++) {
      final start = 0.96 * index / 48;
      final end = 0.96 * (index + 1) / 48;
      final sample = ((start + end) / 2 * (profile.length - 1));
      final base = sample.floor();
      final fraction = sample - base;
      final profileValue =
          profile[base] +
          (profile[math.min(base + 1, profile.length - 1)] - profile[base]) *
              fraction;
      final color = const Color(
        0xFFFFFF00,
      ).withValues(alpha: profileValue * alpha);
      colors.add(color);
      stops.add(start);
      colors.add(color);
      stops.add(end);
    }
    colors.add(Colors.transparent);
    stops.add(1);
    canvas.drawCircle(
      point,
      ringRadius,
      Paint()..shader = ui.Gradient.radial(point, ringRadius, colors, stops),
    );
  }

  void _drawTouchHitStarBurst(
    Canvas canvas,
    Offset point,
    double radius,
    double age,
    int seed,
    int count,
    double shapeRadius,
    double startSize,
    double startSpeed,
    double clampSpeed,
  ) {
    const sizeKeys = <(double, double, double, double)>[
      (0, 0.755245, 2.38315, 2.38315),
      (0.127286, 1, 0.061337, 0.061337),
      (0.272332, 0.892134, -0.927502, -0.927502),
      (0.540943, 0.811183, -0.114026, -0.114026),
      (1, 0, 0.036313, 0.036313),
    ];
    const clampKeys = <(double, double, double, double)>[
      (0, 1, -2.726415, -2.726415),
      (1, 0, 0, 0),
    ];
    final lifeProgress = (age / 0.5).clamp(0.0, 1.0);
    final sizeMultiplier = math.max(
      0.0,
      _touchHitHermite(sizeKeys, lifeProgress),
    );
    if (sizeMultiplier <= 0.02) return;
    final alpha = math.min(1.0, sizeMultiplier * 1.05);
    final steps = math.max(6, (age * 60).ceil());
    final dt = age / steps;
    var speed = startSpeed;
    var travel = 0.0;
    for (var index = 0; index < steps; index++) {
      final lifeAtStep = math.min(1.0, ((index + 0.5) * dt) / 0.5);
      final maxSpeed = math.max(
        0.0,
        _touchHitHermite(clampKeys, lifeAtStep) * clampSpeed,
      );
      if (speed > maxSpeed) speed = maxSpeed;
      travel += speed * dt;
    }
    final unit = radius / 480;
    for (var index = 0; index < count; index++) {
      final h1 = _touchHitHash(seed + index * 4 + 1);
      final h2 = _touchHitHash(seed + index * 4 + 2);
      final h3 = _touchHitHash(seed + index * 4 + 3);
      final h4 = _touchHitHash(seed + index * 4 + 4);
      final angle = h1 * math.pi * 2;
      final distance = shapeRadius + travel;
      final particle =
          point + Offset(math.cos(angle), math.sin(angle)) * distance * unit;
      final particleSize = startSize * sizeMultiplier * (0.9 + 0.2 * h2) * unit;
      final outerRadius = particleSize * 0.55;
      if (outerRadius < 0.5) continue;
      final frame = math.min(3, (h4 * 4).floor());
      _drawTouchHitStarFrame(
        canvas,
        particle,
        outerRadius,
        h3 * math.pi * 2,
        alpha,
        frame,
      );
    }
  }

  Path _touchHitSparklePath(double tipRadius, double waistRadius) {
    final path = Path();
    for (var index = 0; index < 4; index++) {
      final tipAngle = index * math.pi / 2 - math.pi / 2;
      final waistAngle = tipAngle + math.pi / 4;
      final nextTipAngle = tipAngle + math.pi / 2;
      final tip = Offset(
        math.cos(tipAngle) * tipRadius,
        math.sin(tipAngle) * tipRadius,
      );
      final waist = Offset(
        math.cos(waistAngle) * waistRadius,
        math.sin(waistAngle) * waistRadius,
      );
      final nextTip = Offset(
        math.cos(nextTipAngle) * tipRadius,
        math.sin(nextTipAngle) * tipRadius,
      );
      if (index == 0) {
        path.moveTo(tip.dx, tip.dy);
      } else {
        path.lineTo(tip.dx, tip.dy);
      }
      path.quadraticBezierTo(waist.dx, waist.dy, nextTip.dx, nextTip.dy);
    }
    path.close();
    return path;
  }

  void _drawTouchHitStarFrame(
    Canvas canvas,
    Offset point,
    double outerRadius,
    double rotation,
    double alpha,
    int frame,
  ) {
    canvas.save();
    canvas.translate(point.dx, point.dy);
    canvas.rotate(rotation);
    const color = Color(0xFFFFFF00);
    if (frame == 3) {
      final path = _cache._touchHitSparklePaths.putIfAbsent(
        3,
        () => _touchHitSparklePath(1.0, 0.2),
      );
      final outerScale = outerRadius * 1.08;
      canvas.save();
      canvas.scale(outerScale);
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1, outerRadius * 0.13) / outerScale
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = color.withValues(alpha: alpha * 0.22),
      );
      canvas.restore();
      canvas.save();
      canvas.scale(outerRadius);
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(0.8, outerRadius * 0.055) / outerRadius
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round
          ..color = const Color(0xFFFFFFF0).withValues(alpha: alpha * 0.88),
      );
      canvas.restore();
    } else {
      final frameAlpha = frame == 2 ? alpha * 0.94 : alpha;
      final tipRadius =
          outerRadius *
          (frame == 0
              ? 1.08
              : frame == 2
              ? 0.94
              : 1.0);
      final waistRatio = frame == 0
          ? 0.23 / 1.08
          : frame == 2
          ? 0.19 / 0.94
          : 0.23;
      final unitPath = _cache._touchHitSparklePaths.putIfAbsent(
        frame,
        () => _touchHitSparklePath(1.0, waistRatio),
      );
      final alphaBucket = (frameAlpha * 50).round().clamp(0, 50);
      final paint = _cache._touchHitSparklePaints.putIfAbsent((
        frame,
        alphaBucket,
      ), () {
        final qAlpha = alphaBucket / 50.0;
        final stops = frame == 0
            ? const [0.0, 0.34, 0.72, 1.0]
            : const [0.0, 0.35, 0.82, 1.0];
        final colors = frame == 0
            ? [
                color.withValues(alpha: qAlpha * 0.03),
                color.withValues(alpha: qAlpha * 0.14),
                color.withValues(alpha: qAlpha * 0.82),
                color.withValues(alpha: 0),
              ]
            : [
                const Color(0xFFFFFFF0).withValues(alpha: qAlpha * 0.95),
                color.withValues(alpha: qAlpha * 0.95),
                color.withValues(alpha: qAlpha * 0.72),
                color.withValues(alpha: 0),
              ];
        return Paint()
          ..shader = ui.Gradient.radial(Offset.zero, 1.0, colors, stops);
      });
      canvas.scale(tipRadius);
      canvas.drawPath(unitPath, paint);
    }
    canvas.restore();
  }

  double _touchHoldReleaseAngle(String position, Offset center, Offset point) {
    if (position == 'C') return -math.pi / 6;
    final direction = center - point;
    return direction.distance == 0
        ? -math.pi / 6
        : math.atan2(direction.dy, direction.dx);
  }

  void _drawSimultaneousConnector(
    Canvas canvas,
    Offset center,
    double radius,
    double distance,
    int startLane,
    int endLane,
  ) {
    var laneDelta = _mirrorLane(endLane) - _mirrorLane(startLane);
    while (laneDelta > 4) {
      laneDelta -= 8;
    }
    while (laneDelta < -4) {
      laneDelta += 8;
    }
    final startAngle = _laneAngle(startLane);
    final endAngle = _laneAngle(endLane);
    final rect = Rect.fromCircle(center: center, radius: distance);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = radius * (2 / 300)
      ..color = const Color(0xFFFFD700).withValues(alpha: 0.7);
    if (laneDelta.abs() == 4) {
      canvas.drawCircle(center, distance, paint);
    } else if (laneDelta > 0) {
      canvas.drawArc(rect, startAngle, laneDelta * math.pi / 4, false, paint);
    } else {
      canvas.drawArc(rect, endAngle, -laneDelta * math.pi / 4, false, paint);
    }
  }

  void _drawTouchBorder(
    Canvas canvas,
    Offset point,
    double radius,
    int visibleTouchCount,
    bool isSimultaneous,
  ) {
    if (visibleTouchCount < 2) return;
    final boxSize = radius * (1 / 4.46) * 1.1 * 1.2;
    final cornerRadius = radius * (1 / 12.5);
    final color = isSimultaneous
        ? const Color(0xFFFFD700)
        : const Color(0xFF00FFFF);
    void drawBox(double size) {
      final half = size / 2;
      final left = point.dx - half;
      final top = point.dy - half;
      final gap = size * 0.3;
      final path = Path()
        ..moveTo(left + cornerRadius, top)
        ..lineTo(left + size / 2 - gap / 2, top)
        ..moveTo(left + size / 2 + gap / 2, top)
        ..lineTo(left + size - cornerRadius, top)
        ..arcToPoint(
          Offset(left + size, top + cornerRadius),
          radius: Radius.circular(cornerRadius),
        )
        ..lineTo(left + size, top + size / 2 - gap / 2)
        ..moveTo(left + size, top + size / 2 + gap / 2)
        ..lineTo(left + size, top + size - cornerRadius)
        ..arcToPoint(
          Offset(left + size - cornerRadius, top + size),
          radius: Radius.circular(cornerRadius),
        )
        ..lineTo(left + size / 2 + gap / 2, top + size)
        ..moveTo(left + size / 2 - gap / 2, top + size)
        ..lineTo(left + cornerRadius, top + size)
        ..arcToPoint(
          Offset(left, top + size - cornerRadius),
          radius: Radius.circular(cornerRadius),
        )
        ..lineTo(left, top + size / 2 + gap / 2)
        ..moveTo(left, top + size / 2 - gap / 2)
        ..lineTo(left, top + cornerRadius)
        ..arcToPoint(
          Offset(left + cornerRadius, top),
          radius: Radius.circular(cornerRadius),
        );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = radius * (3 / 300)
          ..color = color,
      );
    }

    if (visibleTouchCount >= 3) drawBox(boxSize * 1.2);
    drawBox(boxSize);
  }

  int _upperBound(List<SimaiChartNote> notes, double time) {
    var low = 0;
    var high = notes.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (notes[middle].time <= time) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  int _lowerBoundTimes(List<double> values, double target) {
    var low = 0;
    var high = values.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (values[middle] < target) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  int _upperBoundTimes(List<double> values, double target) {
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

  int _lowerBoundNoteTimes(List<SimaiChartNote> notes, double target) {
    var low = 0;
    var high = notes.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (notes[middle].time < target) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  int _upperBoundNoteTimes(List<SimaiChartNote> notes, double target) {
    var low = 0;
    var high = notes.length;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (notes[middle].time <= target) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  List<({SimaiChartNote note, double time, bool star})> get _hitEvents {
    final cached = _hitEventsCache;
    if (cached != null) return cached;
    final events = <({SimaiChartNote note, double time, bool star})>[];
    for (final note in chart.notes) {
      switch (note.kind) {
        case SimaiNoteKind.tap:
          events.add((note: note, time: note.time, star: note.isStar));
        case SimaiNoteKind.breakNote:
          events.add((note: note, time: note.time, star: true));
        case SimaiNoteKind.hold:
          events.add((
            note: note,
            time: note.time + note.duration,
            star: note.isBreak,
          ));
        case SimaiNoteKind.slide:
          if (note.headlessMode == null) {
            events.add((note: note, time: note.time, star: note.isBreak));
          }
        case SimaiNoteKind.touch:
        case SimaiNoteKind.touchHold:
          break;
      }
    }
    events.sort((first, second) => first.time.compareTo(second.time));
    _hitEventsCache = events;
    _hitEventTimesCache = [for (final event in events) event.time];
    return events;
  }

  List<double> get _hitEventTimes {
    _hitEvents;
    return _hitEventTimesCache!;
  }

  List<({SimaiChartNote note, double time})> get _touchHoldReleaseEvents {
    final cached = _touchHoldReleaseCache;
    if (cached != null) return cached;
    final events = <({SimaiChartNote note, double time})>[];
    for (final note in chart.notes) {
      if (note.kind == SimaiNoteKind.touchHold) {
        events.add((note: note, time: note.time + note.duration));
      }
    }
    events.sort((first, second) => first.time.compareTo(second.time));
    _touchHoldReleaseCache = events;
    _touchHoldReleaseTimesCache = [for (final event in events) event.time];
    return events;
  }

  List<double> get _touchHoldReleaseTimes {
    _touchHoldReleaseEvents;
    return _touchHoldReleaseTimesCache!;
  }

  List<SimaiChartNote> get _touchHitNotes {
    final cached = _touchHitNotesCache;
    if (cached != null) return cached;
    final notes = [
      for (final note in chart.notes)
        if (note.kind == SimaiNoteKind.touch) note,
    ];
    _touchHitNotesCache = notes;
    _touchHitTimesCache = [for (final note in notes) note.time];
    return notes;
  }

  List<double> get _touchHitTimes {
    _touchHitNotes;
    return _touchHitTimesCache!;
  }

  List<SimaiChartNote> get _rippleNotes {
    final cached = _rippleNotesCache;
    if (cached != null) return cached;
    final notes = [
      for (final note in chart.notes)
        if (note.kind == SimaiNoteKind.hold ||
            note.kind == SimaiNoteKind.touchHold)
          note,
    ];
    _rippleNotesCache = notes;
    _maxRippleDurationCache = notes.fold<double>(
      0,
      (maximum, note) => math.max(maximum, note.duration),
    );
    return notes;
  }

  List<({SimaiChartNote note, double time})> get _fireworkEvents {
    final cached = _fireworkCache;
    if (cached != null) return cached;
    final events = <({SimaiChartNote note, double time})>[];
    for (final note in chart.notes) {
      if (!note.hasFirework) continue;
      if (note.kind != SimaiNoteKind.touch &&
          note.kind != SimaiNoteKind.touchHold) {
        continue;
      }
      events.add((
        note: note,
        time: note.kind == SimaiNoteKind.touchHold
            ? note.time + note.duration
            : note.time,
      ));
    }
    events.sort((first, second) => first.time.compareTo(second.time));
    _fireworkCache = events;
    _fireworkTimesCache = [for (final event in events) event.time];
    return events;
  }

  List<double> get _fireworkTimes {
    _fireworkEvents;
    return _fireworkTimesCache!;
  }

  /// Maps display Hi-Speed (`1.0..10.0`) to note approach speed units (`200..1100`).
  static double _noteSpeedValue(double speed) =>
      ((speed + 1.0) * 100.0).clamp(100.0, 5000.0);

  /// Maps display Hi-Speed (`1.0..10.0`) to touch approach speed units (`175..900`).
  static double _touchSpeedValue(double speed) {
    final raw = speed >= 4.5
        ? (speed - 1.0) * 100.0
        : 175.0 + (speed - 1.0) * 50.0;
    return raw.clamp(100.0, 5000.0);
  }

  /// Speed-dependent timing adjustment in seconds for the scale-to-move handoff.
  static double _speedAdjustSeconds(double noteSpeedValue) {
    final ratio = noteSpeedValue / 150.0;
    return (ratio - 1.0) * (-0.5 / ratio) * 1.6 / 60.0;
  }

  double get _resolvedTouchSpeed => touchSpeed ?? hiSpeed;

  double _effectiveDisplayHiSpeed() => alwaysKeepHiSpeed
      ? hiSpeed / math.max(playbackSpeed, 0.01)
      : hiSpeed;

  double _effectiveDisplayTouchSpeed() => alwaysKeepHiSpeed
      ? _resolvedTouchSpeed / math.max(playbackSpeed, 0.01)
      : _resolvedTouchSpeed;

  double _lookAheadTime() {
    // Enlarge the coarse window only for <HS> multipliers below 1.
    final minNoteHiSpeed = _minNoteHiSpeedCache ??= chart.notes.fold<double>(
      1.0,
      (minimum, note) {
        final value = note.hiSpeed.abs();
        return value > 0 && value < minimum ? value : minimum;
      },
    );

    final displayNoteSpeed = _effectiveDisplayHiSpeed();
    final displayTouchSpeed = _effectiveDisplayTouchSpeed();
    final tapApproach =
        480.0 / (_noteSpeedValue(displayNoteSpeed) * minNoteHiSpeed);
    final touchApproach =
        300.0 / (_touchSpeedValue(displayTouchSpeed) * minNoteHiSpeed);
    return math.max(tapApproach, touchApproach) + 0.05;
  }

  int _visibleStartIndex(double now, int endExclusive) {
    if (_visibleEndPrefixNotes != chart.notes ||
        _visibleEndPrefix?.length != chart.notes.length) {
      final prefix = <double>[];
      var maxEnd = double.negativeInfinity;
      for (final note in chart.notes) {
        var end = note.time;
        switch (note.kind) {
          case SimaiNoteKind.hold:
            end = note.time + note.duration;
          case SimaiNoteKind.touchHold:
            end = note.time + note.duration;
          case SimaiNoteKind.slide:
            final pathCount = note.slidePaths.isEmpty
                ? 1
                : note.slidePaths.length;
            for (var index = 0; index < pathCount; index++) {
              final delay = _slideDelayFor(note, index);
              final duration = _slideDurationFor(note, index);
              end = math.max(end, note.time + delay + duration);
            }
          case SimaiNoteKind.tap:
          case SimaiNoteKind.breakNote:
          case SimaiNoteKind.touch:
            break;
        }
        maxEnd = math.max(maxEnd, end);
        prefix.add(maxEnd);
      }
      _visibleEndPrefix = prefix;
      _visibleEndPrefixNotes = chart.notes;
    }

    final prefix = _visibleEndPrefix!;
    final visibleThreshold = now - _touchTailWindow;
    var low = 0;
    var high = endExclusive.clamp(0, prefix.length);
    while (low < high) {
      final middle = (low + high) >> 1;
      if (prefix[middle] < visibleThreshold) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return low;
  }

  /// Mirrors LXNS's dedicated touch time-window index.  The general note
  /// window keeps old Holds and Slides alive, which is correct for those
  /// notes but must not make an expired Touch participate in border ordering.
  List<SimaiChartNote> get _touchRenderNotes {
    final cached = _touchRenderNotesCache;
    if (cached != null && _touchRenderNotesSource == chart.notes) {
      return cached;
    }

    final notes = <SimaiChartNote>[
      for (final note in chart.notes)
        if (note.kind == SimaiNoteKind.touch ||
            note.kind == SimaiNoteKind.touchHold)
          note,
    ];
    final endPrefix = <double>[];
    var maxEnd = double.negativeInfinity;
    for (final note in notes) {
      final visibleEnd =
          note.time +
          (note.kind == SimaiNoteKind.touchHold ? note.duration : 0);
      maxEnd = math.max(maxEnd, visibleEnd);
      endPrefix.add(maxEnd);
    }
    _touchRenderNotesSource = chart.notes;
    _touchRenderNotesCache = notes;
    _touchRenderEndPrefixCache = endPrefix;
    return notes;
  }

  ({int start, int end}) _touchRenderWindow(double now, double endTime) {
    final notes = _touchRenderNotes;
    final end = _upperBound(notes, endTime);
    final endPrefix = _touchRenderEndPrefixCache!;
    final visibleThreshold = now - _touchTailWindow;
    var low = 0;
    var high = end;
    while (low < high) {
      final middle = (low + high) >> 1;
      if (endPrefix[middle] < visibleThreshold) {
        low = middle + 1;
      } else {
        high = middle;
      }
    }
    return (start: low, end: end);
  }

  ({Offset point, double scale, bool visible}) _calculateNotePosition(
    Offset center,
    double radius,
    SimaiChartNote note,
    double now, {
    double? timing,
    bool holdWindow = true,
  }) {
    final lane = note.lane;
    if (lane == null) return (point: center, scale: 0, visible: false);
    final targetTime = timing ?? note.time;
    final timeDiff = targetTime - now;
    final approachTime = _approachTime(note);
    final visibleAfter = holdWindow && note.kind == SimaiNoteKind.hold
        ? note.duration
        : 0.0;
    if (timeDiff > approachTime || timeDiff < -visibleAfter) {
      return (point: center, scale: 0, visible: false);
    }

    final direction = note.hiSpeed < 0 ? -1.0 : 1.0;
    final noteSpeedValue =
        _noteSpeedValue(_effectiveDisplayHiSpeed()) *
        math.max(note.hiSpeed.abs(), 0.0001);
    final halfApproach = approachTime / 2;
    final speedAdjust = _speedAdjustSeconds(noteSpeedValue);
    final adjustedDiff = timeDiff - speedAdjust;
    late final double distance;
    late final double scale;
    if (adjustedDiff > halfApproach) {
      distance = radius * (1 + direction * (0.25 - 1));
      scale = 1 - (adjustedDiff - halfApproach) / halfApproach;
    } else if (timeDiff >= 0) {
      final ratio = noteSpeedValue / 150.0;
      final progress =
          1 - timeDiff / halfApproach - (1.0 / 120.0) * (ratio - 1.0);
      distance = radius * (1 + direction * (0.25 - 1 + 0.75 * progress));
      scale = 1;
    } else if (holdWindow && note.kind == SimaiNoteKind.hold) {
      distance = radius;
      scale = 1;
    } else {
      final fadeProgress = 1 + -timeDiff / halfApproach;
      distance = radius * (1 + direction * (0.25 - 1 + 0.75 * fadeProgress));
      scale = 1;
    }
    return (
      point: _lanePoint(lane, center, distance),
      scale: scale.clamp(0.0, 1.0),
      visible: true,
    );
  }

  void _drawNote(
    Canvas canvas,
    Offset center,
    double radius,
    SimaiChartNote note,
    double now,
  ) {
    if (note.kind == SimaiNoteKind.touch ||
        note.kind == SimaiNoteKind.touchHold) {
      _drawTouch(canvas, center, radius, note, now);
      return;
    }
    final lane = note.lane;
    if (lane == null) return;
    final until = note.time - now;
    if (until < 0 && note.kind != SimaiNoteKind.hold) {
      return;
    }
    final position = _calculateNotePosition(center, radius, note, now);
    if (!position.visible) {
      return;
    }
    final point = position.point;
    final color = note.isBreak
        ? const Color(0xFFFF8C00)
        : note.isSimultaneous
        ? const Color(0xFFFFD700)
        : const Color(0xFFFF69B4);

    if (note.kind == SimaiNoteKind.hold) {
      final endPosition = _calculateNotePosition(
        center,
        radius,
        note,
        now,
        timing: note.time + note.duration,
        holdWindow: false,
      );
      _drawHoldBody(
        canvas,
        point,
        endPosition.visible
            ? endPosition.point
            : _lanePoint(
                lane,
                center,
                radius * (note.hiSpeed < 0 ? 1.75 : 0.25),
              ),
        radius,
        color,
        note,
        startScale: position.scale,
        currentTime: now,
        endVisible: endPosition.visible,
      );
      return;
    }
    if (note.isStar) {
      final starColor =
          _ddrColor(note.timing) ??
          (note.isBreak
              ? const Color(0xFFFF8C00)
              : note.isSimultaneous
              ? const Color(0xFFFFED24)
              : pinkSlideStart
              ? const Color(0xFFFF69B4)
              : const Color(0xFF01FBFD));
      final rotation = note.isSpinningStar
          ? -_animationSeconds(now) * math.pi * 2
          : 0.0;
      _drawStar(
        canvas,
        point,
        radius * (1 / 12.5) * 1.15 * 1.25 * position.scale,
        starColor,
        note.isEx,
        rotation,
        1,
        radius,
        true,
        _starExColorForNote(note),
      );
    } else {
      _drawTap(canvas, point, radius, color, note, scale: position.scale);
    }
  }

  void _drawApproachForNote(
    Canvas canvas,
    Offset center,
    double radius,
    SimaiChartNote note,
    double now,
  ) {
    final lane = note.lane;
    if (lane == null) return;
    final until = note.time - now;
    if (until <= 0 || until >= _approachTime(note)) return;
    final position = _calculateNotePosition(center, radius, note, now);
    if (!position.visible) return;

    final color = note.isBreak
        ? const Color(0xFFFF8C00)
        : note.isSimultaneous
        ? const Color(0xFFFFD700)
        : note.isStar
        ? const Color(0xFF01FBFD)
        : const Color(0xFFFF69B4);
    _drawApproachArc(canvas, center, radius, lane, position.point, color);
  }

  void _drawSlideHead(
    Canvas canvas,
    Offset center,
    double radius,
    SimaiChartNote note,
    double now, {
    bool drawStart = true,
    bool drawTracing = true,
  }) {
    if (note.lane == null ||
        (note.headlessMode == null && !note.isStar) ||
        (note.headlessMode != null && now < note.time)) {
      return;
    }
    final paths = _slidePathsFor(note);
    final pathIndexes = _orderedSlidePathIndexes(note);
    final isSplit = _isSplitSlide(note);
    // LXNS 始终使用原始第一条路径计算判定前星头的自转；渲染顺序
    // （例如优先绘制 WiFi 路径）不能改变起始星头的朝向。
    final primarySegments = paths.first;
    final primaryDuration = _slideDurationFor(note, 0);
    for (var pathOrdinal = 0; pathOrdinal < pathIndexes.length; pathOrdinal++) {
      final pathIndex = pathIndexes[pathOrdinal];
      final segments = paths[pathIndex];
      final delay = _slideDelayFor(note, pathIndex);
      final duration = _slideDurationFor(note, pathIndex);
      final slideStart = note.time + delay;
      final slideEnd = slideStart + duration;
      if (now > slideEnd) {
        continue;
      }

      // LXNS 的起始星由独立的 layered head 绘制：同一条分歧滑只画一次，
      // 尺寸也与普通星头一致。无头滑在判定时刻前完全不显示。
      if (now <= note.time && note.headlessMode == null) {
        if (!drawStart) continue;
        if (pathOrdinal > 0) continue;
        final position = _calculateNotePosition(center, radius, note, now);
        if (!position.visible) continue;
        final rotation = slideRotation
            ? _slideStartRotation(
                note,
                now,
                center,
                radius,
                primarySegments,
                duration: primaryDuration,
              )
            : 0.0;
        final startColor =
            _ddrColor(note.timing) ??
            (note.isBreak
                ? const Color(0xFFFF8C00)
                : note.isSimultaneous
                ? const Color(0xFFFFED24)
                : pinkSlideStart
                ? const Color(0xFFFF69B4)
                : const Color(0xFF01FBFD));
        if (note.slideHeadAsTap) {
          _drawTap(
            canvas,
            position.point,
            radius,
            const Color(0xFFFF69B4),
            note,
            scale: position.scale,
          );
        } else if (isSplit) {
          _drawSplitStar(
            canvas,
            position.point,
            radius * (1 / 12.5) * 1.15 * 1.25 * position.scale,
            startColor,
            note.isEx,
            rotation,
            1,
            radius,
            exRingColor: _starExColorForNote(note),
          );
        } else {
          _drawStar(
            canvas,
            position.point,
            radius * (1 / 12.5) * 1.15 * 1.25 * position.scale,
            startColor,
            note.isEx,
            rotation,
            1,
            radius,
            true,
            _starExColorForNote(note),
          );
        }
        continue;
      }

      if (!drawTracing) continue;

      if (segments.isNotEmpty && segments.first.type == 'w') {
        _drawWifiSlideHeads(
          canvas,
          center,
          radius,
          note,
          now,
          segments: segments,
          delay: delay,
          duration: duration,
          isBreak: _slideBreakFor(note, pathIndex),
        );
        continue;
      }
      if (note.headlessMode == 'pop' && now < slideStart) continue;

      late final Offset point;
      late final double scale;
      late final double alpha;
      if (now < slideStart) {
        final waitProgress = ((now - note.time) / math.max(delay, 0.001)).clamp(
          0.0,
          1.0,
        );
        point = _lanePoint(note.lane!, center, radius);
        scale = 0.5 + 0.5 * waitProgress;
        alpha = waitProgress;
      } else {
        final progress = ((now - slideStart) / math.max(duration, 0.001)).clamp(
          0.0,
          1.0,
        );
        point = _slidePointAlongPath(note, progress, center, radius, segments);
        scale = 1;
        alpha = 1;
      }
      // LXNS 的 tracing star 不带 EX 外环；EX 外环只属于判定时刻前的
      // 起始星。否则滑动过程中会额外出现一圈不属于原实现的环。
      final isBreakHead = _slideBreakFor(note, pathIndex);
      final isSimultaneousHead = _isSimultaneousSlide(note);
      final starColor = isBreakHead && !normalColorBreakSlide
          ? const Color(0xFFFF8C00)
          : isSimultaneousHead
          ? const Color(0xFFFFED24)
          : pinkSlideStart
          ? const Color(0xFFFF69B4)
          : const Color(0xFF01FBFD);
      final rotation = !slideRotation
          ? 0.0
          : _slideTangentAtProgress(
                  note,
                  now < slideStart
                      ? 0
                      : ((now - slideStart) / math.max(duration, 0.001)).clamp(
                          0.0,
                          1.0,
                        ),
                  center,
                  radius,
                  segments,
                ) +
                math.pi / 2;
      // 分歧滑只有判定前的 layered head 是双星；开始滑动后，每条
      // 路径上的 tracing head 都与 LXNS 一样使用普通五角星。
      _drawStar(
        canvas,
        point,
        radius * (1.6 / 10.42) * scale,
        starColor,
        note.isEx,
        rotation,
        alpha,
        radius,
        false,
      );
    }
  }

  List<List<SimaiSlideSegment>> _slidePathsFor(SimaiChartNote note) =>
      _slidePathsCache[note] ??= (note.slidePaths.isEmpty
      ? [note.slideSegments]
      : note.slidePaths);

  List<int> _renderPathIndexes(SimaiChartNote note) {
    final paths = _slidePathsFor(note);
    final seen = <String>{};
    final indexes = <int>[];
    for (var index = 0; index < paths.length; index++) {
      final segments = paths[index];
      if (segments.isEmpty) continue;
      final key = [
        segments
            .map(
              (segment) =>
                  '${segment.type}:${segment.start}:${segment.end}:${segment.middle ?? ''}',
            )
            .join('+'),
        _slideDelayFor(note, index).toStringAsPrecision(12),
        _slideDurationFor(note, index).toStringAsPrecision(12),
        _slideBreakFor(note, index) ? '1' : '0',
      ].join('|');
      if (seen.add(key)) indexes.add(index);
    }
    return indexes.isEmpty ? [0] : indexes;
  }

  List<int> _orderedSlidePathIndexes(SimaiChartNote note) {
    final cached = _slidePathIndexesCache[note];
    if (cached != null) return cached;
    final paths = _slidePathsFor(note);
    final indexes = _renderPathIndexes(note);
    final ordered = [
      ...indexes.where(
        (index) => paths[index].isNotEmpty && paths[index].first.type == 'w',
      ),
      ...indexes.where(
        (index) => paths[index].isEmpty || paths[index].first.type != 'w',
      ),
    ];
    _slidePathIndexesCache[note] = ordered;
    return ordered;
  }

  bool _isSplitSlide(SimaiChartNote note) => note.slidePaths.length > 1;

  bool _isSimultaneousSlide(SimaiChartNote note) =>
      note.hasSimultaneousSlide || _isSplitSlide(note);

  double _slideDelayFor(SimaiChartNote note, int pathIndex) =>
      pathIndex < note.slideDelays.length
      ? note.slideDelays[pathIndex]
      : note.delay;

  double _slideDurationFor(SimaiChartNote note, int pathIndex) =>
      pathIndex < note.slideDurations.length
      ? note.slideDurations[pathIndex]
      : note.duration;

  bool _slideBreakFor(SimaiChartNote note, int pathIndex) =>
      pathIndex < note.slideBreaks.length
      ? note.slideBreaks[pathIndex]
      : note.isBreak;

  void _drawWifiSlideHeads(
    Canvas canvas,
    Offset center,
    double radius,
    SimaiChartNote note,
    double now, {
    List<SimaiSlideSegment>? segments,
    double? delay,
    double? duration,
    bool? isBreak,
  }) {
    final segment = (segments ?? note.slideSegments).first;
    final effectiveDelay = delay ?? note.delay;
    final effectiveDuration = duration ?? note.duration;
    final slideStart = note.time + effectiveDelay;
    if (now < note.time) return;
    final waiting = now < slideStart;
    if (waiting && note.headlessMode == 'pop') return;
    final progress = waiting
        ? 0.0
        : ((now - slideStart) / math.max(effectiveDuration, 0.001)).clamp(
            0.0,
            1.0,
          );
    final waitingProgress =
        ((now - note.time) / math.max(effectiveDelay, 0.001)).clamp(0.0, 1.0);
    final scale = waiting ? 0.5 + waitingProgress * 0.5 : 1.0;
    final alpha = waiting ? waitingProgress : 1.0;
    final end = segment.end;
    final ends = <int>[end, ((end + 6) % 8) + 1, (end % 8) + 1];
    final start = _lanePoint(segment.start, center, radius);
    for (final lane in ends) {
      final target = _lanePoint(lane, center, radius);
      final point = waiting ? start : Offset.lerp(start, target, progress)!;
      final angle = math.atan2(target.dy - start.dy, target.dx - start.dx);
      final isBreakHead = now < note.time ? note.isBreak : (isBreak ?? false);
      final isSimultaneousHead = now < note.time
          ? note.isSimultaneous
          : _isSimultaneousSlide(note);
      final color = isBreakHead && !normalColorBreakSlide
          ? const Color(0xFFFF8C00)
          : isSimultaneousHead
          ? const Color(0xFFFFED24)
          : pinkSlideStart
          ? const Color(0xFFFF69B4)
          : const Color(0xFF01FBFD);
      _drawStar(
        canvas,
        point,
        radius * (1.6 / 10.42) * scale,
        color,
        note.isEx,
        slideRotation ? angle + math.pi / 2 : 0.0,
        alpha,
        radius,
        false,
      );
    }
  }

  double _slideStartRotation(
    SimaiChartNote note,
    double now,
    Offset center,
    double radius,
    List<SimaiSlideSegment> segments, {
    double? duration,
  }) {
    final effectiveDuration = duration ?? note.duration;
    if (segments.isEmpty || effectiveDuration <= 0) return 0;
    final totalLength = segments.fold<double>(
      0,
      (sum, segment) => sum + _slideSegmentLength(segment, center, radius),
    );
    if (totalLength <= 0) return 0;

    // Same formula as LXNS SlideRenderer.calculateStarRotation: the start
    // star spins from the beginning of its visibility window, independent of
    // the slide's waiting delay.
    final normalizedLength = totalLength * (480 / math.max(radius, 0.001));
    final speedDegPerMs =
        (normalizedLength / math.pi / (effectiveDuration * 1000)) * 15 * 0.06;
    final speedDegPerMsCapped = math.min(speedDegPerMs, 1.08);
    final visibilityStart = note.time - _approachTime(note);
    if (now < visibilityStart) return 0;
    // Positive radians rotate clockwise in Flutter's Y-down Canvas.
    return speedDegPerMsCapped *
        math.pi /
        180 *
        (_animationSeconds(now - visibilityStart) * 1000);
  }

  void _drawTap(
    Canvas canvas,
    Offset point,
    double radius,
    Color color,
    SimaiChartNote note, {
    double scale = 1,
  }) {
    if (scale <= 0 || radius <= 0) return;
    // Keep paths and gradient shaders in a fixed 300-unit coordinate system.
    // Changing only the canvas transform avoids thousands of native weak
    // handles per second (and long GC finalizer pauses on Android).
    canvas.save();
    canvas.translate(point.dx, point.dy);
    canvas.scale(radius / 300 * scale);
    point = Offset.zero;
    const baseSize = 300 * (1 / 12.5) * 1.36;
    final innerRadius = baseSize * 0.65;
    final gradientColors = _noteGradientColors(note);
    final ddrColor = _ddrColor(note.timing);
    // LXNS 的普通 Tap 是按整张 2x sprite 缩放的，因此接近阶段的描边
    // 也随 noteScale 缩放；DDR 路径是实时矢量绘制，保留其固定描边宽度。
    final strokeWidth = ddrColor == null ? 2.0 : 2 / scale;

    if (note.isEx) {
      final exScale = highlightExNotes ? 1.2 : 1.0;
      final exOuter = baseSize * 1.19 * exScale;
      final exRing = _tapExRingCache.putIfAbsent(
        highlightExNotes,
        () => Path()
          ..fillType = PathFillType.evenOdd
          ..addOval(Rect.fromCircle(center: point, radius: exOuter))
          ..addOval(Rect.fromCircle(center: point, radius: baseSize)),
      );
      canvas.drawPath(
        exRing,
        Paint()
          ..color =
              (note.isBreak
                      ? const Color(0xFFFFC878)
                      : note.isSimultaneous
                      ? const Color(0xFFFFF596)
                      : const Color(0xFFFFB4D2))
                  .withValues(alpha: 0.8),
      );
    }

    final sectors = _tapSectorCache.putIfAbsent(
      (note.lane ?? 1, gradientColors.$1, gradientColors.$2),
      () {
        final lightColor = _mixColor(gradientColors.$1, Colors.white, 0.18);
        final angle = _laneAngle(note.lane ?? 1);
        final middleRadius = (innerRadius + baseSize) / 2;
        return List.generate(4, (sector) {
          final startAngle = angle + sector * math.pi / 2;
          final endAngle = startAngle + math.pi / 2;
          final gradient = ui.Gradient.linear(
            point +
                Offset(math.cos(startAngle), math.sin(startAngle)) *
                    middleRadius,
            point +
                Offset(math.cos(endAngle), math.sin(endAngle)) * middleRadius,
            <Color>[lightColor, gradientColors.$2],
            const <double>[0, 1],
          );
          final sectorPath = Path()
            ..addArc(
              Rect.fromCircle(center: point, radius: baseSize),
              startAngle,
              math.pi / 2,
            )
            ..arcTo(
              Rect.fromCircle(center: point, radius: innerRadius),
              endAngle,
              -math.pi / 2,
              false,
            )
            ..close();
          return (sectorPath, Paint()..shader = gradient);
        });
      },
    );
    for (final sector in sectors) {
      canvas.drawPath(sector.$1, sector.$2);
    }

    final blackBand = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = Colors.black;
    if (!note.isEx) {
      canvas.drawCircle(
        point,
        baseSize + strokeWidth / 2 + strokeWidth / 2,
        blackBand,
      );
    }
    final innerBlackRadius = innerRadius - strokeWidth;
    if (innerBlackRadius > 0) {
      canvas.drawCircle(point, innerBlackRadius, blackBand);
    }
    final white = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = Colors.white;
    canvas.drawCircle(point, baseSize, white);
    canvas.drawCircle(point, innerRadius, white);
    canvas.drawCircle(
      Offset.zero,
      baseSize * 0.15,
      Paint()
        ..color =
            ddrColor ??
            (note.isBreak
                ? const Color(0xFFFF8C00)
                : note.isSimultaneous
                ? const Color(0xFFFFD700)
                : color),
    );
    canvas.restore();
  }

  /// 开启「保持谱面流速」时，音符以原速现实时间接近判定线，所有视觉动画
  /// （打击特效、烟花、Touch 粒子、Touch 花瓣淡入与滞留、Hold 闪烁与波纹、
  /// 旋转星头）也按同一现实时间尺度推进，保证动画流速与谱面流速一致。
  double get animationTimeScale =>
      alwaysKeepHiSpeed ? math.max(playbackSpeed, 0.01) : 1.0;

  double get _animationTimeScale => animationTimeScale;

  double get _touchTailWindow => 0.05 * _animationTimeScale;

  double _animationSeconds(double chartDeltaSeconds) =>
      chartDeltaSeconds / _animationTimeScale;

  double approachTimeFor(SimaiChartNote note) => _approachTime(note);

  double _approachTime(SimaiChartNote note) {
    final noteMult = math.max(note.hiSpeed.abs(), 0.0001);
    if (note.kind == SimaiNoteKind.touch ||
        note.kind == SimaiNoteKind.touchHold) {
      return 300.0 /
          (_touchSpeedValue(_effectiveDisplayTouchSpeed()) * noteMult);
    }
    return 480.0 /
        (_noteSpeedValue(_effectiveDisplayHiSpeed()) * noteMult);
  }

  Color _mixColor(Color from, Color to, double amount) {
    return Color.fromARGB(
      255,
      (from.r * 255 + (to.r * 255 - from.r * 255) * amount).round(),
      (from.g * 255 + (to.g * 255 - from.g * 255) * amount).round(),
      (from.b * 255 + (to.b * 255 - from.b * 255) * amount).round(),
    );
  }

  Color? _ddrColor(double timing) {
    if (!ddrColorMode) return null;

    const epsilon = 0.001;
    final beatFraction = (timing % 1).abs();
    if (beatFraction < epsilon || beatFraction > 1 - epsilon) {
      return const Color(0xFFFF0000);
    }
    final halfFraction = (timing % 0.5).abs();
    if (halfFraction < epsilon || halfFraction > 0.499) {
      return const Color(0xFF0066FF);
    }
    final quarterFraction = (timing % 0.25).abs();
    if (quarterFraction < epsilon || quarterFraction > 0.249) {
      return const Color(0xFFFFFF00);
    }
    if (ddrColorExtended) {
      final eighthFraction = (timing % 0.125).abs();
      if (eighthFraction < epsilon || eighthFraction > 0.124) {
        return const Color(0xFFFF8800);
      }
      final sixthFraction = (timing % (1 / 6)).abs();
      if (sixthFraction < epsilon || sixthFraction > (1 / 6) - epsilon) {
        return const Color(0xFF00DDFF);
      }
    }
    return const Color(0xFF00FF00);
  }

  (Color, Color) _noteGradientColors(SimaiChartNote note) {
    final ddr = _ddrColor(note.timing);
    if (ddr != null) return (ddr, _mixColor(ddr, Colors.black, 0.25));
    if (note.isBreak) {
      return (const Color(0xFFFFB347), const Color(0xFFFF6600));
    }
    if (note.isSimultaneous) {
      return (const Color(0xFFFCB600), const Color(0xFFFFFE00));
    }
    return (const Color(0xFFFD197D), const Color(0xFFFF7DD5));
  }

  double _activeHoldBrightness(double elapsed) {
    if (elapsed < 0) return 1;
    const curve = <double>[
      0.714,
      0.51,
      0.286,
      0.095,
      0,
      0.01,
      0.095,
      0.293,
      0.552,
      0.762,
      0.917,
      0.976,
      1,
      0.995,
      0.969,
      0.917,
    ];
    // chart 的时间单位是秒；LXNS 的 HOLD_ACTIVE_CYCLE_MS 是毫秒，
    // 这里换算成 16 帧/60fps，不能直接把 266.67 当成秒。
    const cycle = 16 / 60;
    final position = (elapsed % cycle) / cycle * curve.length;
    final index = position.floor();
    final t = position - index;
    final a = curve[index % curve.length];
    final b = curve[(index + 1) % curve.length];
    return 0.82 + (a + (b - a) * t) * 0.18;
  }

  Color _scaleBrightness(Color color, double factor) => Color.fromARGB(
    255,
    (color.r * 255 * factor).round().clamp(0, 255),
    (color.g * 255 * factor).round().clamp(0, 255),
    (color.b * 255 * factor).round().clamp(0, 255),
  );

  double _laneAngle(int lane) =>
      -math.pi / 2 + math.pi / 8 + (_mirrorLane(lane) - 1) * math.pi / 4;

  void _drawHoldBody(
    Canvas canvas,
    Offset start,
    Offset end,
    double radius,
    Color color,
    SimaiChartNote note, {
    double startScale = 1,
    double currentTime = 0,
    bool endVisible = true,
  }) {
    final lane = note.lane;
    if (lane == null) return;
    final angle = _laneAngle(lane);
    final baseSize = radius * (1 / 12.5) * 1.5;
    final holdWidth = baseSize * startScale;
    final approachHalf = _approachTime(note) / 2;
    final timeDiff = note.time - currentTime;
    final endScale = timeDiff > approachHalf
        ? math.max(0, 1 - (timeDiff - approachHalf) / approachHalf)
        : 1.0;
    final endWidth = baseSize * endScale;

    Offset radial(double distance, double direction) =>
        Offset(math.cos(direction), math.sin(direction)) * distance;

    final startTip = start + radial(holdWidth, angle);
    final startLeft = start + radial(holdWidth, angle + math.pi / 3);
    final startRight = start + radial(holdWidth, angle - math.pi / 3);
    final endBack = end + radial(endWidth, angle + math.pi);
    final endBackLeft = end + radial(endWidth, angle + math.pi - math.pi / 3);
    final endBackRight = end + radial(endWidth, angle + math.pi + math.pi / 3);

    final innerRatio = 0.62;
    final innerStartTip = start + radial(holdWidth * innerRatio, angle);
    final innerStartLeft =
        start + radial(holdWidth * innerRatio, angle + math.pi / 3);
    final innerStartRight =
        start + radial(holdWidth * innerRatio, angle - math.pi / 3);
    final innerEndBack = end + radial(endWidth * innerRatio, angle + math.pi);
    final innerEndBackLeft =
        end + radial(endWidth * innerRatio, angle + math.pi - math.pi / 3);
    final innerEndBackRight =
        end + radial(endWidth * innerRatio, angle + math.pi + math.pi / 3);

    Path polygon({required bool inner}) {
      final tip = inner ? innerStartTip : startTip;
      final left = inner ? innerStartLeft : startLeft;
      final right = inner ? innerStartRight : startRight;
      final back = inner ? innerEndBack : endBack;
      final backLeft = inner ? innerEndBackLeft : endBackLeft;
      final backRight = inner ? innerEndBackRight : endBackRight;
      return Path()
        ..moveTo(tip.dx, tip.dy)
        ..lineTo(left.dx, left.dy)
        ..lineTo(backLeft.dx, backLeft.dy)
        ..lineTo(back.dx, back.dy)
        ..lineTo(backRight.dx, backRight.dy)
        ..lineTo(right.dx, right.dy)
        ..close();
    }

    final outerPath = polygon(inner: false);
    final innerPath = polygon(inner: true);
    final strokeWidth = radius * (2 / 300);
    final colors = _noteGradientColors(note);

    if (note.isEx) {
      final exScale = highlightExNotes ? 1.2 : 1.0;
      final exOuter = (startTip - start) * exScale + start;
      final exOuterLeft = (startLeft - start) * exScale + start;
      final exOuterRight = (startRight - start) * exScale + start;
      final exEnd = (endBack - end) * exScale + end;
      final exEndLeft = (endBackLeft - end) * exScale + end;
      final exEndRight = (endBackRight - end) * exScale + end;
      final exPath = Path()
        ..fillType = PathFillType.evenOdd
        ..moveTo(exOuter.dx, exOuter.dy)
        ..lineTo(exOuterLeft.dx, exOuterLeft.dy)
        ..lineTo(exEndLeft.dx, exEndLeft.dy)
        ..lineTo(exEnd.dx, exEnd.dy)
        ..lineTo(exEndRight.dx, exEndRight.dy)
        ..lineTo(exOuterRight.dx, exOuterRight.dy)
        ..close()
        ..moveTo(startTip.dx, startTip.dy)
        ..lineTo(startRight.dx, startRight.dy)
        ..lineTo(endBackRight.dx, endBackRight.dy)
        ..lineTo(endBack.dx, endBack.dy)
        ..lineTo(endBackLeft.dx, endBackLeft.dy)
        ..lineTo(startLeft.dx, startLeft.dy)
        ..close();
      canvas.drawPath(
        exPath,
        Paint()
          ..color =
              (note.isBreak
                      ? const Color(0xFFFFC878)
                      : note.isSimultaneous
                      ? const Color(0xFFFFF596)
                      : const Color(0xFFFFB4D2))
                  .withValues(alpha: 0.8),
      );
    }

    final isPressed =
        currentTime >= note.time && currentTime < note.time + note.duration;
    final brightness = isPressed
        ? _activeHoldBrightness(_animationSeconds(currentTime - note.time))
        : 1.0;
    Color tint(Color value) => _scaleBrightness(value, brightness);
    final black = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth * 3
      ..color = Colors.black;
    if (!note.isEx) canvas.drawPath(outerPath, black);
    canvas.drawPath(innerPath, black);

    final light = _mixColor(colors.$1, Colors.white, 0.18);
    final segments =
        <
          ({
            Offset outerStart,
            Offset outerEnd,
            Offset innerStart,
            Offset innerEnd,
          })
        >[
          (
            outerStart: startTip,
            outerEnd: startLeft,
            innerStart: innerStartTip,
            innerEnd: innerStartLeft,
          ),
          (
            outerStart: startLeft,
            outerEnd: endBackLeft,
            innerStart: innerStartLeft,
            innerEnd: innerEndBackLeft,
          ),
          (
            outerStart: endBackLeft,
            outerEnd: endBack,
            innerStart: innerEndBackLeft,
            innerEnd: innerEndBack,
          ),
          (
            outerStart: endBack,
            outerEnd: endBackRight,
            innerStart: innerEndBack,
            innerEnd: innerEndBackRight,
          ),
          (
            outerStart: endBackRight,
            outerEnd: startRight,
            innerStart: innerEndBackRight,
            innerEnd: innerStartRight,
          ),
          (
            outerStart: startRight,
            outerEnd: startTip,
            innerStart: innerStartRight,
            innerEnd: innerStartTip,
          ),
        ];
    for (final segment in segments) {
      final path = Path()
        ..moveTo(segment.outerStart.dx, segment.outerStart.dy)
        ..lineTo(segment.outerEnd.dx, segment.outerEnd.dy)
        ..lineTo(segment.innerEnd.dx, segment.innerEnd.dy)
        ..lineTo(segment.innerStart.dx, segment.innerStart.dy)
        ..close();
      final gradient = ui.Gradient.linear(
        segment.outerStart,
        segment.outerEnd,
        <Color>[tint(light), tint(colors.$2)],
      );
      canvas.drawPath(path, Paint()..shader = gradient);
    }
    final outline = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = tint(Colors.white);
    canvas.drawPath(outerPath, outline);
    canvas.drawPath(innerPath, outline);

    // LXNS adds a warm radial head glow while a hold is active.
    if (isPressed) {
      _drawActiveHeadGlow(canvas, start, radius, colors.$1);
    } else {
      canvas.drawCircle(
        start,
        holdWidth * 0.15,
        Paint()..color = tint(colors.$1),
      );
    }
    if (endVisible) {
      final endTimeDiff = note.time + note.duration - currentTime;
      if (endTimeDiff <= _approachTime(note) / 2) {
        canvas.drawCircle(
          end,
          endWidth * 0.15,
          Paint()..color = tint(colors.$1),
        );
      }
    }
  }

  void _drawActiveHeadGlow(
    Canvas canvas,
    Offset point,
    double radius,
    Color noteColor,
  ) {
    final outer = radius * 0.06;
    final red = noteColor.r * 255;
    final green = noteColor.g * 255;
    final blue = noteColor.b * 255;
    Color channel(double r, double g, double b, {double alpha = 1}) =>
        Color.fromARGB(
          (alpha * 255).round().clamp(0, 255).toInt(),
          (red * r).round().clamp(0, 255).toInt(),
          (green * g).round().clamp(0, 255).toInt(),
          (blue * b).round().clamp(0, 255).toInt(),
        );
    const ramp = <(double, double, double, double)>[
      (0, 0.99, 1.11, 1.29),
      (0.1, 0.99, 0.98, 1.04),
      (0.2, 0.99, 0.79, 0.72),
      (0.3, 0.98, 0.63, 0.62),
      (0.4, 0.93, 0.49, 0.62),
      (0.5, 0.76, 0.28, 0.43),
      (0.6, 0.54, 0.08, 0.13),
      (0.7, 0.41, 0.02, 0.05),
      (0.8, 0.3, 0.01, 0.04),
      (0.9, 0.24, 0.02, 0.05),
      (1, 0, 0, 0),
    ];
    final colors = <Color>[
      for (final entry in ramp)
        entry.$1 == 1
            ? Colors.transparent
            : channel(entry.$2, entry.$3, entry.$4),
    ];
    canvas.drawCircle(
      Offset.zero,
      outer,
      Paint()
        ..shader = ui.Gradient.radial(
          point,
          outer,
          colors,
          ramp.map((entry) => entry.$1).toList(),
        ),
    );
  }

  void _drawApproachArc(
    Canvas canvas,
    Offset center,
    double radius,
    int lane,
    Offset point,
    Color color,
  ) {
    final distance = (point - center).distance;
    final angle = _laneAngle(lane);
    final width = radius * (2 / 300);
    for (var i = 4; i >= 0; i--) {
      final alpha = i == 0 ? 0.4 : 0.4 * (1 - i / 5);
      final path = Path();
      final step = math.pi / 32;
      if (i == 0) {
        path.addArc(
          Rect.fromCircle(center: center, radius: distance),
          angle - math.pi / 8,
          math.pi / 4,
        );
      } else {
        final leftStart = angle - math.pi / 8 - i * step;
        path.addArc(
          Rect.fromCircle(center: center, radius: distance),
          leftStart,
          step,
        );
        final rightStart = angle + math.pi / 8 + (i - 1) * step;
        path.moveTo(
          center.dx + math.cos(rightStart) * distance,
          center.dy + math.sin(rightStart) * distance,
        );
        path.addArc(
          Rect.fromCircle(center: center, radius: distance),
          rightStart,
          step,
        );
      }
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = width
          ..color = color.withValues(alpha: alpha),
      );
    }
  }

  void _drawHitEffect(
    Canvas canvas,
    Offset point,
    double radius,
    Color color,
    bool star,
    double until, {
    double angle = 0,
  }) {
    final progress = ((-until) / 0.45).clamp(0.0, 1.0);
    final scale = 1 - 0.75 * math.pow(progress - 1, 2).toDouble();
    final alpha = 1 - 4 * math.pow(progress - 0.5, 2).toDouble();
    if (alpha <= 0 || scale <= 0) return;
    final subAngle = 1 - math.pow(progress - 1, 2).toDouble();
    final subRadius = math.max(0.0, 1 - (8 / 9) * progress * progress);
    final baseRadius = radius * (1 / 12.5) * 1.36 * 1.5;
    final mainRadius = baseRadius * scale;
    final smallRadius = mainRadius * 0.7;
    final bigRadius = mainRadius * 0.8;
    final offset = baseRadius * subRadius * 0.7;
    final path = Path();
    void addShape(Offset shapeCenter, double shapeRadius, double rotation) {
      if (star) {
        // LXNS starSubPath：5 个尖角，每个尖角后紧跟一个内凹点，
        // 而不是把 5 个外/内点直接首尾相连成退化五边形。
        var currentAngle = 3 * math.pi / 2 + rotation + math.pi;
        for (var i = 0; i < 5; i++) {
          final outer =
              shapeCenter +
              Offset(math.cos(currentAngle), math.sin(currentAngle)) *
                  shapeRadius;
          if (i == 0) {
            path.moveTo(outer.dx, outer.dy);
          } else {
            path.lineTo(outer.dx, outer.dy);
          }
          currentAngle += math.pi / 5;
          final inner =
              shapeCenter +
              Offset(math.cos(currentAngle), math.sin(currentAngle)) *
                  (shapeRadius * 0.5);
          path.lineTo(inner.dx, inner.dy);
          currentAngle += math.pi / 5;
        }
      } else {
        for (var i = 0; i < 6; i++) {
          final currentAngle = rotation + i * math.pi / 3;
          final target =
              shapeCenter +
              Offset(math.cos(currentAngle), math.sin(currentAngle)) *
                  shapeRadius;
          if (i == 0) {
            path.moveTo(target.dx, target.dy);
          } else {
            path.lineTo(target.dx, target.dy);
          }
        }
      }
      path.close();
    }

    addShape(point, mainRadius, angle);
    final sub1 = angle + math.pi / 6;
    final sub2 = angle - math.pi / 6;
    addShape(
      point +
          Offset(
                math.cos(sub1 + math.pi * subAngle),
                math.sin(sub1 + math.pi * subAngle) * 0.7,
              ) *
              offset,
      smallRadius,
      angle,
    );
    addShape(
      point +
          Offset(
                math.cos(sub1 + math.pi * (1 + subAngle)),
                math.sin(sub1 + math.pi * (1 + subAngle)),
              ) *
              offset,
      smallRadius,
      angle,
    );
    addShape(
      point +
          Offset(
                math.cos(sub2 - math.pi * subAngle),
                math.sin(sub2 - math.pi * subAngle),
              ) *
              offset,
      bigRadius,
      angle,
    );
    addShape(
      point +
          Offset(
                math.cos(sub2 + math.pi * (1 - subAngle)),
                math.sin(sub2 + math.pi * (1 - subAngle)),
              ) *
              offset,
      bigRadius,
      angle,
    );
    final baseStroke = radius * (2 / 300) * 2;
    final blurSigma = radius * (4 / 300) * subAngle * 0.7;
    if (blurSigma >= 0.5) {
      // 用加宽半透明外发光描边替代高开销 MaskFilter.blur，
      // 避免高密度纵连/交互段每帧触发数十次 GPU 高斯模糊离屏渲染。
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = baseStroke + blurSigma * 2.4
          ..strokeJoin = StrokeJoin.round
          ..color = color.withValues(alpha: (alpha * 0.30).clamp(0.0, 1.0)),
      );
    }
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = baseStroke
        ..strokeJoin = StrokeJoin.round
        ..color = color.withValues(alpha: alpha),
    );
  }

  void _drawTouch(
    Canvas canvas,
    Offset center,
    double radius,
    SimaiChartNote note,
    double now,
  ) {
    final until = note.time - now;
    final active = note.kind == SimaiNoteKind.touchHold && now > note.time;
    final approach = _approachTime(note);
    final tailWindow = _touchTailWindow;
    final visibilityWindow = note.kind == SimaiNoteKind.touchHold
        ? note.duration + tailWindow
        : tailWindow;
    if (until > approach || until < -visibilityWindow) return;
    var alpha = 1.0;
    if (until > approach * 0.95) {
      alpha = 1 - (until - approach * 0.95) / (approach * 0.05);
    }
    var petalAlpha = 1.0;
    if (until > 0 && until < approach) {
      final remaining = approach - until;
      final petalFade = math.min(0.15 * _animationTimeScale, approach * 0.5);
      if (petalFade > 0 && remaining < petalFade) {
        petalAlpha = remaining / petalFade;
      }
    }
    final progress = (1 - until / approach).clamp(0.0, 1.0);
    final point = _touchPoint(note.touchPosition ?? 'C', center, radius);
    final openDistance = radius * (1 / 6.25) * 1.1;
    final closedDistance = radius * (1 / 12.5) * 1.3;
    final isHold = note.kind == SimaiNoteKind.touchHold;
    final normalColors = note.isSimultaneous
        ? (const Color(0xFFFFFF00), const Color(0xFFFFD700))
        : (const Color(0xFF00FFFF), const Color(0xFF0080FF));
    final ddrColor = _ddrColor(note.timing);
    final strokeWidth = radius * (2 / 300);
    final template = _touchTemplateFor(
      radius: radius,
      isHold: isHold,
      closedDistance: closedDistance,
    );
    // Quartic touch petal closing curve.
    final p2 = progress * progress;
    final p3 = p2 * progress;
    final p4 = p3 * progress;
    final closingCurve =
        (3.5 * p4 - 3.75 * p3 + 1.45 * p2 - 0.05 * progress + 0.0005).clamp(
          0.0,
          1.0,
        );
    final petalDistance =
        openDistance - (openDistance - closedDistance) * closingCurve;
    final combinedAlpha = (alpha * petalAlpha).clamp(0.0, 1.0);
    final paints = _touchPaintsFor(
      strokeWidth: strokeWidth,
      isHold: isHold,
      normalStart: normalColors.$1,
      normalEnd: normalColors.$2,
      ddrColor: ddrColor,
      combinedAlpha: combinedAlpha,
      alpha: alpha,
      isSimultaneous: note.isSimultaneous,
    );
    canvas.save();
    if (active && note.duration > 0) {
      final elapsed = -until;
      final holdProgress = (elapsed / note.duration).clamp(0.0, 1.0);
      const progressScale = 1.35;
      final progressBandPad = strokeWidth;
      final progressRadius =
          closedDistance * progressScale * 1.8 + progressBandPad;
      final squareSize = closedDistance * progressScale * 1.5 + progressBandPad;
      final round = math.min(radius * (25 / 300), squareSize * 0.707);
      final offset = round * 0.707;
      final diamond = Path()
        ..moveTo(point.dx - offset, point.dy - squareSize + offset)
        ..quadraticBezierTo(
          point.dx,
          point.dy - squareSize,
          point.dx + offset,
          point.dy - squareSize + offset,
        )
        ..lineTo(point.dx + squareSize - offset, point.dy - offset)
        ..quadraticBezierTo(
          point.dx + squareSize,
          point.dy,
          point.dx + squareSize - offset,
          point.dy + offset,
        )
        ..lineTo(point.dx + offset, point.dy + squareSize - offset)
        ..quadraticBezierTo(
          point.dx,
          point.dy + squareSize,
          point.dx - offset,
          point.dy + squareSize - offset,
        )
        ..lineTo(point.dx - squareSize + offset, point.dy + offset)
        ..quadraticBezierTo(
          point.dx - squareSize,
          point.dy,
          point.dx - squareSize + offset,
          point.dy - offset,
        )
        ..close();
      canvas.save();
      canvas.clipPath(diamond);
      final progressWedge = Path()
        ..moveTo(point.dx, point.dy)
        ..arcTo(
          Rect.fromCircle(center: point, radius: progressRadius),
          -math.pi / 2,
          holdProgress * math.pi * 2,
          false,
        )
        ..close();
      canvas.clipPath(progressWedge);
      for (var i = 0; i < template.localTips.length; i++) {
        final petalCenter = _touchPetalOffsets(isHold, i) * petalDistance;
        Offset scaleOut(Offset localValue) {
          final vector = (petalCenter + localValue) * progressScale;
          final length = vector.distance;
          if (length == 0) return point;
          return point + vector * ((length + progressBandPad) / length);
        }

        // LXNS 的 Touch Hold 进度层使用尖角三角形；圆角只属于上层
        // 的花瓣本体。
        final tip = scaleOut(template.localTips[i]);
        final left = scaleOut(template.localLefts[i]);
        final right = scaleOut(template.localRights[i]);
        final path = Path()
          ..moveTo(tip.dx, tip.dy)
          ..lineTo(left.dx, left.dy)
          ..lineTo(right.dx, right.dy)
          ..close();
        canvas.drawPath(path, Paint()..color = _touchHoldColors[i]);
      }
      canvas.restore();
    }
    // 复用按 (isHold, radius) 预构造的 4 片花瓣局部 Path，每帧零 Path 分配，
    // 且保持每片花瓣独立绘制与精确渐变方向。
    canvas.translate(point.dx, point.dy);
    final normalGradientStart = normalColors.$1.withValues(alpha: combinedAlpha);
    final normalGradientEnd = normalColors.$2.withValues(alpha: combinedAlpha);

    for (var i = 0; i < 4; i++) {
      final petalCenter = _touchPetalOffsets(isHold, i) * petalDistance;
      canvas.save();
      canvas.translate(petalCenter.dx, petalCenter.dy);
      canvas.drawPath(template.outlinePieces[i], paints.black);
      canvas.restore();
    }

    for (var i = 0; i < 4; i++) {
      final petalCenter = _touchPetalOffsets(isHold, i) * petalDistance;
      canvas.save();
      canvas.translate(petalCenter.dx, petalCenter.dy);
      final Paint fillPaint;
      if (paints.solidFill != null) {
        fillPaint = paints.solidFill!;
      } else if (paints.holdFills != null) {
        fillPaint = paints.holdFills![i];
      } else {
        fillPaint = Paint()
          ..shader = ui.Gradient.linear(
            -petalCenter,
            template.localTips[i],
            <Color>[normalGradientStart, normalGradientEnd],
          );
      }
      canvas.drawPath(template.outerPieces[i], fillPaint);
      if (i < template.innerPieces.length) {
        canvas.drawPath(template.innerPieces[i], paints.innerFill);
      }
      canvas.restore();
    }

    for (var i = 0; i < 4; i++) {
      final petalCenter = _touchPetalOffsets(isHold, i) * petalDistance;
      canvas.save();
      canvas.translate(petalCenter.dx, petalCenter.dy);
      canvas.drawPath(template.outlinePieces[i], paints.white);
      canvas.restore();
    }
    final centerRadius = radius * (1 / 37.5) * 0.8;
    canvas.drawCircle(Offset.zero, centerRadius, paints.centerBlack);
    canvas.drawCircle(Offset.zero, centerRadius, paints.centerFill);
    canvas.drawCircle(Offset.zero, centerRadius, paints.centerWhite);
    canvas.restore();
  }

  static const _touchHoldColors = <Color>[
    Color(0xFFFF6B6B),
    Color(0xFFFFE66D),
    Color(0xFF2ECC71),
    Color(0xFF3498DB),
  ];

  static final List<Offset> _touchNormalPetalUnit = <Offset>[
    for (var i = 0; i < 4; i++)
      Offset(
        math.cos(
          <double>[
                -math.pi / 4,
                math.pi / 4,
                3 * math.pi / 4,
                -3 * math.pi / 4,
              ][i] -
              math.pi / 4,
        ),
        math.sin(
          <double>[
                -math.pi / 4,
                math.pi / 4,
                3 * math.pi / 4,
                -3 * math.pi / 4,
              ][i] -
              math.pi / 4,
        ),
      ),
  ];

  static final List<Offset> _touchHoldPetalUnit = <Offset>[
    for (final angle in <double>[
      -math.pi / 4,
      math.pi / 4,
      3 * math.pi / 4,
      -3 * math.pi / 4,
    ])
      Offset(math.cos(angle), math.sin(angle)),
  ];

  Offset _touchPetalOffsets(bool isHold, int index) =>
      isHold ? _touchHoldPetalUnit[index] : _touchNormalPetalUnit[index];

  _TouchPaints _touchPaintsFor({
    required double strokeWidth,
    required bool isHold,
    required Color normalStart,
    required Color normalEnd,
    required Color? ddrColor,
    required double combinedAlpha,
    required double alpha,
    required bool isSimultaneous,
  }) {
    final black = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth * 3
      ..color = Colors.black.withValues(alpha: combinedAlpha);
    final white = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = Colors.white.withValues(alpha: combinedAlpha);
    Paint? solidFill;
    List<Paint>? holdFills;
    if (ddrColor != null) {
      solidFill = Paint()..color = ddrColor.withValues(alpha: combinedAlpha);
    } else if (isHold) {
      holdFills = [
        for (var i = 0; i < 4; i++)
          Paint()..color = _touchHoldColors[i].withValues(alpha: combinedAlpha),
      ];
    }
    final innerFill = Paint()
      ..color = Colors.black.withValues(alpha: combinedAlpha);
    final centerBlack = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth * 3
      ..color = Colors.black.withValues(alpha: alpha);
    final centerFill = Paint()
      ..color =
          (isSimultaneous ? const Color(0xFFFFFF00) : const Color(0xFF00BFFF))
              .withValues(alpha: alpha);
    final centerWhite = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = Colors.white.withValues(alpha: alpha);
    return _TouchPaints(
      black,
      white,
      solidFill,
      holdFills,
      innerFill,
      centerBlack,
      centerFill,
      centerWhite,
    );
  }

  _TouchTemplate _touchTemplateFor({
    required double radius,
    required bool isHold,
    required double closedDistance,
  }) {
    final key = (isHold, radius);
    final cached = _touchTemplateCache[key];
    if (cached != null) return cached;

    final outerPieces = <Path>[];
    final innerPieces = <Path>[];
    final outlinePieces = <Path>[];
    final localTips = <Offset>[];
    final localLefts = <Offset>[];
    final localRights = <Offset>[];
    const petalAngles = <double>[
      -math.pi / 4,
      math.pi / 4,
      3 * math.pi / 4,
      -3 * math.pi / 4,
    ];
    final cornerRadius = radius * (8 / 300);

    for (var i = 0; i < 4; i++) {
      final angle = petalAngles[i] + (isHold ? 0 : -math.pi / 4);
      final tip =
          Offset(math.cos(angle + math.pi), math.sin(angle + math.pi)) *
          closedDistance;
      final left =
          Offset(math.cos(angle + math.pi / 2), math.sin(angle + math.pi / 2)) *
          closedDistance;
      final right =
          Offset(math.cos(angle - math.pi / 2), math.sin(angle - math.pi / 2)) *
          closedDistance;
      final outerPath = _roundedTrianglePath(tip, left, right, cornerRadius);
      outerPieces.add(outerPath);
      final outlinePath = Path()..addPath(outerPath, Offset.zero);
      if (!isHold) {
        final triangleCenter = (tip + left + right) / 3;
        final innerPath = _roundedTrianglePath(
          triangleCenter + (tip - triangleCenter) * 0.4,
          triangleCenter + (right - triangleCenter) * 0.4,
          triangleCenter + (left - triangleCenter) * 0.4,
          cornerRadius * 0.4,
        );
        innerPieces.add(innerPath);
        outlinePath.addPath(innerPath, Offset.zero);
      }
      outlinePieces.add(outlinePath);
      localTips.add(tip);
      localLefts.add(left);
      localRights.add(right);
    }
    final template = _TouchTemplate(
      outerPieces,
      innerPieces,
      outlinePieces,
      localTips,
      localLefts,
      localRights,
      cornerRadius,
    );
    _touchTemplateCache[key] = template;
    return template;
  }

  Path _roundedTrianglePath(
    Offset first,
    Offset second,
    Offset third,
    double cornerRadius,
  ) {
    final points = <Offset>[first, second, third];
    final path = Path();
    for (var index = 0; index < points.length; index++) {
      final corner = points[index];
      final previous = points[(index + 2) % 3];
      final next = points[(index + 1) % 3];
      final beforeVector = corner - previous;
      final afterVector = next - corner;
      final beforeLength = beforeVector.distance;
      final afterLength = afterVector.distance;
      if (beforeLength == 0 || afterLength == 0) continue;
      final size = math.min(
        cornerRadius,
        math.min(beforeLength / 2, afterLength / 2),
      );
      final before = corner - beforeVector / beforeLength * size;
      final after = corner + afterVector / afterLength * size;
      if (index == 0) {
        path.moveTo(before.dx, before.dy);
      } else {
        path.lineTo(before.dx, before.dy);
      }
      path.quadraticBezierTo(corner.dx, corner.dy, after.dx, after.dy);
    }
    path.close();
    return path;
  }

  void _drawTouchFirework(
    Canvas canvas,
    Offset point,
    double radius,
    double startTime,
    double now,
  ) {
    const durationMs = 1333.0;
    const holeStart = 0.6;
    const end = 1.1;
    const peak = 5.0;
    final age = _animationSeconds(now - startTime);
    if (age < 0 || age >= end || age >= durationMs / 1000) return;
    final seconds = age;
    final scale = seconds < 0.1
        ? 0.0
        : seconds < 0.5
        ? (1 - math.pow(1 - (seconds - 0.1) / 0.4, 3)) * peak
        : peak;
    final outerRadius = radius / 4.5 * scale;
    const colors = <Color>[
      Color(0xFFFFB3BA),
      Color(0xFFFFD0A8),
      Color(0xFFFFFAB8),
      Color(0xFFD8F0A8),
      Color(0xFFB8E0B0),
      Color(0xFFA8E0CC),
      Color(0xFFA8C8E8),
      Color(0xFFB8B0E8),
      Color(0xFFD0B0E8),
      Color(0xFFF0B0D8),
      Color(0xFFFFC9A8),
      Color(0xFFFFEFA8),
      Color(0xFFC8E8A8),
      Color(0xFFA8E0BC),
      Color(0xFFA8CCE8),
    ];
    final rotation = age / (durationMs / 1000) * (72 * math.pi / 180);
    final fading = seconds > holeStart;
    // 消散阶段原本用 saveLayer + dstOut 径向洞擦除烟花；因为烟花和洞都是
    // 以 point 为圆心的同心径向函数，直接将洞的保留系数 keep(r) 融入径向
    // 渐变 stops，即可 0 saveLayer、像素级等价地完成消散效果。
    var solidRadius = 0.0;
    var totalRadius = 0.0;
    var maskAlpha = 0.0;
    if (fading) {
      final holeSpan = end - holeStart;
      final linearProgress = ((seconds - holeStart) / holeSpan).clamp(0.0, 1.0);
      final eased = linearProgress * linearProgress * (3 - 2 * linearProgress);
      solidRadius = outerRadius * (0.05 + eased * 0.95);
      totalRadius = solidRadius + outerRadius * 0.5;
      maskAlpha = math.min(1.0, linearProgress / 0.2);
    }
    double fadeKeepAt(double dist) {
      if (!fading || totalRadius <= 0 || maskAlpha <= 0) return 1.0;
      if (dist <= solidRadius) return (1.0 - maskAlpha).clamp(0.0, 1.0);
      if (dist >= totalRadius) return 1.0;
      final t = (dist - solidRadius) / (totalRadius - solidRadius);
      return (1.0 - maskAlpha * (1.0 - t)).clamp(0.0, 1.0);
    }

    if (outerRadius > 0) {
      final halfWidth = math.pi / colors.length * 0.45;
      final List<double> stops;
      if (fading && maskAlpha > 0) {
        final s1 = (solidRadius / outerRadius).clamp(0.0, 1.0);
        final s2 = (totalRadius / outerRadius).clamp(0.0, 1.0);
        final rawStops = <double>[0.0, s1, s2, 0.9, 1.0]..sort();
        stops = <double>[];
        for (final s in rawStops) {
          if (stops.isEmpty || (s - stops.last) > 1e-4) stops.add(s);
        }
        if (stops.last < 1.0) stops.add(1.0);
      } else {
        stops = const <double>[0.0, 0.9, 1.0];
      }
      for (var index = 0; index < colors.length; index++) {
        final angle = index / colors.length * math.pi * 2 + rotation;
        final path = Path()
          ..moveTo(point.dx, point.dy)
          ..lineTo(
            point.dx + math.cos(angle - halfWidth) * outerRadius,
            point.dy + math.sin(angle - halfWidth) * outerRadius,
          )
          ..lineTo(
            point.dx + math.cos(angle + halfWidth) * outerRadius,
            point.dy + math.sin(angle + halfWidth) * outerRadius,
          )
          ..close();
        final color = colors[index];
        final gradColors = [
          for (final s in stops)
            color.withValues(
              alpha:
                  (s <= 0.9 ? 0.589 : 0.589 * ((1.0 - s) / 0.1).clamp(0.0, 1.0)) *
                  fadeKeepAt(s * outerRadius),
            ),
        ];
        canvas.drawPath(
          path,
          Paint()
            ..shader = ui.Gradient.radial(
              point,
              outerRadius,
              gradColors,
              stops,
            ),
        );
      }
    }

    final growTime = seconds - 0.1;
    if (growTime < 0) return;
    final baseRadius = radius / 4.5;
    final bigEnd = durationMs / 1000 - 0.1;
    final bigProgress = growTime < 0.06
        ? growTime / 0.06
        : (1 - (growTime - 0.06) / (bigEnd - 0.06)).clamp(0.0, 1.0);
    final bigRadius = baseRadius * 1.3 * bigProgress;
    final bigAlpha = growTime < 0.06
        ? 0.7 * math.min(1.0, growTime / 0.04)
        : 0.7 * bigProgress;
    if (bigRadius > 0 && bigAlpha > 0) {
      final keep0 = fadeKeepAt(0);
      final keepMid = fadeKeepAt(bigRadius * 0.5);
      if (keep0 > 0.005 || keepMid > 0.005) {
        canvas.drawCircle(
          point,
          bigRadius,
          Paint()
            ..blendMode = BlendMode.plus
            ..shader = ui.Gradient.radial(
              point,
              bigRadius,
              [
                const Color(0xFFFFEBC8).withValues(alpha: bigAlpha * keep0),
                const Color(0xFFFFD096).withValues(
                  alpha: bigAlpha * 0.5 * keepMid,
                ),
                const Color(0xFFFFB464).withValues(alpha: 0),
              ],
              const [0.0, 0.5, 1.0],
            ),
        );
      }
    }
    const smallGrow = 0.04;
    const smallDecayEnd = 0.55;
    final smallProgress = growTime < smallGrow
        ? growTime / smallGrow
        : growTime < smallDecayEnd
        ? 1 - (growTime - smallGrow) / (smallDecayEnd - smallGrow)
        : 0.0;
    final smallRadius = baseRadius * 0.55 * smallProgress.clamp(0.0, 1.0);
    final smallAlpha = growTime < smallGrow
        ? 0.6 * math.min(1.0, growTime / 0.02)
        : 0.6 * smallProgress.clamp(0.0, 1.0);
    if (smallRadius > 0 && smallAlpha > 0) {
      final keep0 = fadeKeepAt(0);
      if (keep0 > 0.005) {
        canvas.drawCircle(
          point,
          smallRadius,
          Paint()
            ..blendMode = BlendMode.plus
            ..shader = ui.Gradient.radial(point, smallRadius, [
              const Color(0xFFFFF5DC).withValues(alpha: smallAlpha * keep0),
              const Color(0xFFFFDCA0).withValues(alpha: 0),
            ]),
        );
      }
    }
  }

  void _drawSlide(
    Canvas canvas,
    Offset center,
    double radius,
    SimaiChartNote note,
    double now, {
    bool drawTracks = true,
    bool drawApproachArc = true,
  }) {
    // LXNS uses two different windows here:
    // - the track itself fades in during the last half of the approach time;
    // - the approach arc is already visible during the full approach time.
    // Keeping these separate is important because otherwise a slide has no
    // approach arc during the first half of its incoming motion.
    final approach = _approachTime(note) / 2;
    final visibilityStart = note.time - approach;
    final approachArcStart = note.time - _approachTime(note);
    final paths = _slidePathsFor(note);
    final pathIndexes = _orderedSlidePathIndexes(note);
    final approachColor = note.isBreak
        ? const Color(0xFFFF8C00)
        : note.isSimultaneous
        ? const Color(0xFFFFED24)
        : note.slideHeadAsTap
        ? const Color(0xFFFF69B4)
        : const Color(0xFF01FBFD);
    if (drawTracks) {
      for (final pathIndex in pathIndexes) {
        final segments = paths[pathIndex];
        final start = note.time + _slideDelayFor(note, pathIndex);
        final end = start + _slideDurationFor(note, pathIndex);
        if (now < visibilityStart || now > end) continue;
        final alpha = now < note.time
            ? ((now - visibilityStart) / math.max(approach, 0.001)).clamp(
                0.0,
                1.0,
              )
            : 1.0;
        final active = now < start
            ? 0.0
            : ((now - start) /
                      math.max(_slideDurationFor(note, pathIndex), 0.001))
                  .clamp(0.0, 1.0);
        final color = _slideBreakFor(note, pathIndex) && !normalColorBreakSlide
            ? const Color(0xFFFF8C00)
            : _isSimultaneousSlide(note)
            ? const Color(0xFFFFED24)
            : const Color(0xFF01FBFD);

        final metrics = _slidePathMetrics(segments, center, radius);
        // LXNS paints the first segment last so its junction arrow and nearby
        // geometry stay on top of the following segment.
        for (var index = segments.length - 1; index >= 0; index--) {
          final segment = segments[index];
          final segmentStart = metrics.starts[index];
          final segmentEnd = metrics.ends[index];
          final segmentProgress = segmentEnd <= segmentStart
              ? active
              : ((active - segmentStart) / (segmentEnd - segmentStart)).clamp(
                  0.0,
                  1.0,
                );
          _drawSlideSegment(
            canvas,
            center,
            radius,
            segment,
            segmentProgress,
            color,
            alpha: alpha,
            isBreak: _slideBreakFor(note, pathIndex) && !normalColorBreakSlide,
            isJunctionEnd: index < segments.length - 1,
          );
        }
      }
    }
    if (!drawApproachArc) return;
    if (now >= note.time ||
        now < approachArcStart ||
        note.lane == null ||
        note.headlessMode != null) {
      return;
    }

    // This intentionally does not depend on `visible`: before the track's
    // half-window begins, only this arc is rendered, matching LXNS's
    // renderApproachIndicators pass.
    if (note.lane != null && note.headlessMode == null) {
      // LXNS uses the same moving start position as the slide head for the
      // approach arc.  A fixed half-radius makes the arc visibly detach from
      // the head during the approach window.
      final position = _calculateNotePosition(center, radius, note, now);
      if (position.visible) {
        _drawApproachArc(
          canvas,
          center,
          radius,
          note.lane!,
          position.point,
          approachColor,
        );
      }
    }
  }

  List<Offset> _slidePathPoints(
    SimaiSlideSegment segment,
    Offset center,
    double radius,
  ) {
    final start = _lanePoint(segment.start, center, radius);
    final end = _lanePoint(segment.end, center, radius);
    final shape = _slideShape(segment);
    final bars = shape == null ? null : kSlideBars[shape.shape];
    if (shape == null || bars == null || bars.isEmpty) {
      return [start, end];
    }
    final chain = _slideBarChain(segment, shape, bars, center, radius);
    return [start, ...chain.map((bar) => bar.point), end];
  }

  double _slideSegmentLength(
    SimaiSlideSegment segment, [
    Offset center = Offset.zero,
    double radius = 1,
  ]) {
    return _slideSegmentLut(segment, center, radius).length;
  }

  _SlidePathMetrics _slidePathMetrics(
    List<SimaiSlideSegment> segments,
    Offset center,
    double radius,
  ) {
    final cached = _slideMetricsCache[segments];
    if (cached != null &&
        cached.luts.every(
          (lut) =>
              lut.center == center &&
              lut.radius == radius &&
              lut.mirrorMode == mirrorMode,
        )) {
      return cached;
    }
    final luts = [
      for (final segment in segments) _slideSegmentLut(segment, center, radius),
    ];
    final lengths = [for (final lut in luts) lut.length];
    final starts = List<double>.filled(segments.length, 0);
    final ends = List<double>.filled(segments.length, 1);
    final totalLength = lengths.fold<double>(0, (sum, value) => sum + value);
    var cumulative = 0.0;
    for (var index = 0; index < lengths.length; index++) {
      starts[index] = totalLength <= 0 ? 0.0 : cumulative / totalLength;
      cumulative += lengths[index];
      ends[index] = totalLength <= 0 ? 1.0 : cumulative / totalLength;
    }
    final metrics = _SlidePathMetrics(luts, lengths, starts, ends, totalLength);
    _slideMetricsCache[segments] = metrics;
    return metrics;
  }

  _SlideSegmentLut _slideSegmentLut(
    SimaiSlideSegment segment,
    Offset center,
    double radius,
  ) {
    final cached = _slideLutCache[segment];
    if (cached != null &&
        cached.center == center &&
        cached.radius == radius &&
        cached.mirrorMode == mirrorMode) {
      return cached;
    }

    // LXNS first treats the bars and both buttons as equally spaced path
    // anchors, then re-samples that path 64 times by arc length.  Keeping this
    // as the single source for slide motion prevents the star and track from
    // disagreeing at curves and segment junctions.
    const samples = 64;
    final pathPoints = _slidePathPoints(segment, center, radius);
    final points = <_SlideArcLutPoint>[];
    var previous = _slidePointAlongPathPoints(pathPoints, 0, center);
    var distance = 0.0;
    points.add(_SlideArcLutPoint(previous, distance));
    for (var index = 1; index <= samples; index++) {
      final current = _slidePointAlongPathPoints(
        pathPoints,
        index / samples,
        center,
      );
      distance += (current - previous).distance;
      points.add(_SlideArcLutPoint(current, distance));
      previous = current;
    }
    final lut = _SlideSegmentLut(points, center, radius, mirrorMode);
    _slideLutCache[segment] = lut;
    return lut;
  }

  Offset _slidePointAlongPathPoints(
    List<Offset> points,
    double progress,
    Offset center,
  ) {
    if (points.isEmpty) return center;
    if (points.length == 1) return points.first;
    final scaled = progress.clamp(0.0, 1.0) * (points.length - 1);
    final base = math.min(points.length - 2, scaled.floor());
    final fraction = scaled - base;
    return Offset.lerp(points[base], points[base + 1], fraction)!;
  }

  Offset _sampleSlideLut(_SlideSegmentLut lut, double distance) {
    if (lut.points.isEmpty) return Offset.zero;
    if (distance <= 0) return lut.points.first.point;
    if (distance >= lut.length) return lut.points.last.point;

    var low = 0;
    var high = lut.points.length - 1;
    while (high - low > 1) {
      final middle = (low + high) ~/ 2;
      if (lut.points[middle].distance <= distance) {
        low = middle;
      } else {
        high = middle;
      }
    }
    final before = lut.points[low];
    final after = lut.points[high];
    final span = after.distance - before.distance;
    final fraction = span <= 0 ? 0.0 : (distance - before.distance) / span;
    return Offset.lerp(before.point, after.point, fraction)!;
  }

  Offset _slidePointAlongPath(
    SimaiChartNote note,
    double progress,
    Offset center,
    double radius, [
    List<SimaiSlideSegment>? segments,
  ]) {
    final pathSegments = segments ?? note.slideSegments;
    if (pathSegments.isEmpty) {
      return _lanePoint(note.lane ?? 1, center, radius);
    }
    final metrics = _slidePathMetrics(pathSegments, center, radius);
    var distance = progress.clamp(0.0, 1.0) * metrics.totalLength;
    for (var index = 0; index < pathSegments.length; index++) {
      final length = metrics.lengths[index];
      if (index == pathSegments.length - 1 || distance <= length) {
        return _sampleSlideLut(
          metrics.luts[index],
          distance.clamp(0.0, length),
        );
      }
      distance -= length;
    }
    return _lanePoint(pathSegments.last.end, center, radius);
  }

  double _slideTangentAtProgress(
    SimaiChartNote note,
    double progress,
    Offset center,
    double radius, [
    List<SimaiSlideSegment>? segments,
  ]) {
    final pathSegments = segments ?? note.slideSegments;
    var cached = _cache._slideTangentCache[pathSegments];
    if (cached == null ||
        cached.center != center ||
        cached.radius != radius ||
        cached.mirrorMode != mirrorMode) {
      final distances = <double>[];
      final angles = <double>[];
      var total = 0.0;
      for (final segment in pathSegments) {
        Offset? previousPoint;
        final anchors = _slideTangentAnchors(segment, center, radius);
        for (final anchor in anchors) {
          if (previousPoint != null) {
            total += (anchor.point - previousPoint).distance;
          }
          distances.add(total);
          angles.add(anchor.angle);
          previousPoint = anchor.point;
        }
      }
      cached = (
        distances: distances,
        angles: angles,
        total: total,
        center: center,
        radius: radius,
        mirrorMode: mirrorMode,
      );
      _cache._slideTangentCache[pathSegments] = cached;
    }
    final angles = cached.angles;
    final distances = cached.distances;
    // LXNS 对没有合法 bar chain 的退化/非法段不推导直线切线，保持
    // 0 弧度兜底（调用方再统一加星头的 π/2 朝向）。
    if (angles.isEmpty) return 0;
    if (angles.length == 1) return angles.first;

    final target = progress.clamp(0.0, 1.0) * cached.total;
    var low = 0;
    var high = distances.length - 1;
    while (high - low > 1) {
      final mid = (low + high) >> 1;
      if (distances[mid] <= target) {
        low = mid;
      } else {
        high = mid;
      }
    }
    final span = distances[high] - distances[low];
    final fraction = span <= 0 ? 0.0 : (target - distances[low]) / span;
    return _lerpAngle(angles[low], angles[high], fraction);
  }

  List<({Offset point, double angle})> _slideTangentAnchors(
    SimaiSlideSegment segment,
    Offset center,
    double radius,
  ) {
    final start = _lanePoint(segment.start, center, radius);
    final end = _lanePoint(segment.end, center, radius);
    final shape = _slideShape(segment);
    final bars = shape == null ? null : kSlideBars[shape.shape];
    if (shape == null || bars == null || bars.isEmpty) {
      return const [];
    }
    final chain = _slideBarChain(segment, shape, bars, center, radius);
    return [
      (point: start, angle: chain.first.angle),
      ...chain,
      (point: end, angle: chain.last.angle),
    ];
  }

  void _drawSlideSegment(
    Canvas canvas,
    Offset center,
    double radius,
    SimaiSlideSegment segment,
    double progress,
    Color color, {
    double alpha = 1,
    bool isBreak = false,
    bool isJunctionEnd = false,
  }) {
    final shape = _slideShape(segment);
    final bars = shape == null ? null : kSlideBars[shape.shape];
    if (bars == null || bars.isEmpty) return;
    if (segment.type == 'w') {
      _drawWifiSlideBars(
        canvas,
        center,
        radius,
        segment,
        progress,
        color,
        alpha,
      );
      return;
    }
    final steps = kSlideAreaSteps[shape!.shape];
    final hidden = steps == null || steps.length < 2
        ? (progress * bars.length).floor()
        : steps[math.min(
            steps.length - 1,
            (progress * (steps.length - 1)).floor(),
          )];
    final chain = _slideBarChain(segment, shape, bars, center, radius);
    final drawColor = color.withValues(alpha: alpha);
    final batchKey = (center, radius, hidden, isBreak, isJunctionEnd);
    final cached = _slideBatchCache[segment];
    if (cached != null && cached.key == batchKey) {
      final paths = cached.paths;
      _drawSlideArrowPaths(
        canvas,
        paths[0],
        paths[1],
        paths[2],
        paths[3],
        drawColor,
        radius: radius,
        isBreak: isBreak,
      );
      return;
    }
    final shadow = Path();
    final fill = Path();
    final leftHalf = Path();
    final outline = Path();
    if (isJunctionEnd && chain.length >= 2 && hidden < chain.length) {
      final last = chain.last.point;
      final beforeLast = chain[chain.length - 2].point;
      final junction = last * 2 - beforeLast;
      if ((junction - center).distance <= radius) {
        final angle = segment.type == '-'
            ? math.atan2(last.dy - beforeLast.dy, last.dx - beforeLast.dx)
            : chain.last.angle;
        _appendSlideArrow(
          shadow,
          fill,
          leftHalf,
          outline,
          junction,
          angle,
          radius,
          isBreak,
        );
      }
    }
    for (var index = chain.length - 1; index >= hidden; index--) {
      final bar = chain[index];
      // LXNS 会用相邻投影点重新计算直线滑条的方向，避免沿用资源中
      // 带微小漂移的预置角度；曲线仍使用平滑后的 bar.angle。
      final angle = segment.type == '-'
          ? math.atan2(
              chain[math.min(chain.length - 1, index + 1)].point.dy -
                  chain[math.max(0, index - 1)].point.dy,
              chain[math.min(chain.length - 1, index + 1)].point.dx -
                  chain[math.max(0, index - 1)].point.dx,
            )
          : bar.angle;
      _appendSlideArrow(
        shadow,
        fill,
        leftHalf,
        outline,
        bar.point,
        angle,
        radius,
        isBreak,
      );
    }
    _slideBatchCache[segment] = (
      key: batchKey,
      paths: [shadow, fill, leftHalf, outline],
    );
    _drawSlideArrowPaths(
      canvas,
      shadow,
      fill,
      leftHalf,
      outline,
      drawColor,
      radius: radius,
      isBreak: isBreak,
    );
  }

  void _drawWifiSlideBars(
    Canvas canvas,
    Offset center,
    double radius,
    SimaiSlideSegment segment,
    double progress,
    Color color,
    double alpha,
  ) {
    final start = _lanePoint(segment.start, center, radius);
    final end = _lanePoint(segment.end, center, radius);
    final axis = end - start;
    final axisLength = axis.distance;
    if (axisLength <= 0) return;

    final ux = axis.dx / axisLength;
    final uy = axis.dy / axisLength;
    const cornerFractions = <double>[
      0,
      0.094,
      0.178,
      0.266,
      0.355,
      0.462,
      0.57,
      0.674,
      0.779,
      0.884,
      1,
    ];
    const areaSteps = <int>[0, 1, 4, 6, 11];
    var hiddenCount = 0;
    if (progress > 0) {
      final stepIndex = math.min(
        areaSteps.length - 1,
        (progress * (areaSteps.length - 1)).floor(),
      );
      hiddenCount = areaSteps[stepIndex] + 1;
    }

    const armHalfAngle = 67.4 * math.pi / 180;
    final cosA = math.cos(armHalfAngle);
    final sinA = math.sin(armHalfAngle);
    final dFirst = 0.075 * axisLength;
    final dLast = 0.975 * axisLength;
    final startExtra = radius * 0.075;
    final fan = Path();

    Offset world(Offset corner, double localX, double localY) =>
        corner + Offset(ux * localX - uy * localY, uy * localX + ux * localY);

    var hasChevron = false;
    void addChevron(Offset corner, Offset arm1, Offset arm2, double width) {
      final arm1Vector = arm1 - corner;
      final arm2Vector = arm2 - corner;
      final arm1Length = arm1Vector.distance;
      final arm2Length = arm2Vector.distance;
      if (arm1Length <= 0 || arm2Length <= 0) return;
      final cosine =
          ((arm1Vector.dx * arm2Vector.dx + arm1Vector.dy * arm2Vector.dy) /
                  (arm1Length * arm2Length))
              .clamp(-1.0, 1.0);
      final sinHalf = math.sqrt((1 - cosine) / 2);
      if (sinHalf <= 0.001) return;
      final axisProjection =
          -((arm1Vector.dx * ux + arm1Vector.dy * uy) / arm1Length);
      if (axisProjection <= 0) return;

      final outerDistance = arm1Length / axisProjection;
      final innerDistance = math.max(0.0, outerDistance - width / sinHalf);
      final innerScale = innerDistance / outerDistance;
      final pivot = corner - Offset(ux, uy) * outerDistance;
      final innerCorner = pivot + (corner - pivot) * innerScale;
      final innerArm1 = pivot + (arm1 - pivot) * innerScale;
      final innerArm2 = pivot + (arm2 - pivot) * innerScale;
      fan
        ..moveTo(arm1.dx, arm1.dy)
        ..lineTo(corner.dx, corner.dy)
        ..lineTo(arm2.dx, arm2.dy)
        ..lineTo(innerArm2.dx, innerArm2.dy)
        ..lineTo(innerCorner.dx, innerCorner.dy)
        ..lineTo(innerArm1.dx, innerArm1.dy)
        ..close();
      hasChevron = true;
    }

    for (var index = 10; index >= hiddenCount; index--) {
      final t = index / 10;
      final distance = dFirst + (dLast - dFirst) * cornerFractions[index];
      final corner = start + Offset(ux, uy) * distance;
      final armLength = cosA * distance + startExtra * (1 - t);
      final arm1 = world(corner, -armLength * cosA, armLength * sinA);
      final arm2 = world(corner, -armLength * cosA, -armLength * sinA);
      final width = radius * (19.2 / 300) * (0.7 + 0.3 * t);
      addChevron(corner, arm1, arm2, width);
    }
    if (!hasChevron) return;

    final shadowOffset = radius * (5 / 300);
    canvas.save();
    canvas.translate(-ux * shadowOffset, -uy * shadowOffset);
    canvas.drawPath(
      fan,
      Paint()..color = Colors.black.withValues(alpha: alpha * 0.2),
    );
    canvas.restore();
    canvas.drawPath(fan, Paint()..color = color.withValues(alpha: alpha * 0.5));
  }

  ({String shape, bool mirror})? _slideShape(SimaiSlideSegment segment) {
    final relative = ((segment.end - segment.start) % 8 + 8) % 8 + 1;
    final upper = <int>{1, 2, 7, 8}.contains(segment.start);
    switch (segment.type) {
      case '-':
        if (relative < 3 || relative > 7) return null;
        final normalized = relative > 5 ? 10 - relative : relative;
        return (shape: 'line$normalized', mirror: relative > 5);
      case '>':
        return (
          shape: 'circle${upper ? relative : mirrorSlideKey(relative)}',
          mirror: !upper,
        );
      case '<':
        return (
          shape: 'circle${!upper ? relative : mirrorSlideKey(relative)}',
          mirror: upper,
        );
      case '^':
        if (relative == 1 || relative == 5) return null;
        return (
          shape: 'circle${relative < 5 ? relative : mirrorSlideKey(relative)}',
          mirror: relative >= 5,
        );
      case 'v':
        if (relative == 5) return null;
        return (shape: 'v$relative', mirror: false);
      case 'pp':
        return (shape: 'ppqq$relative', mirror: false);
      case 'qq':
        return (shape: 'ppqq${mirrorSlideKey(relative)}', mirror: true);
      case 'p':
        return (shape: 'pq$relative', mirror: false);
      case 'q':
        return (shape: 'pq${mirrorSlideKey(relative)}', mirror: true);
      case 's':
        if (relative != 5) return null;
        return (shape: 's', mirror: false);
      case 'z':
        if (relative != 5) return null;
        return (shape: 's', mirror: true);
      case 'w':
        return (shape: 'wifi', mirror: false);
      case 'V':
        if (segment.middle == null) return null;
        final left = ((segment.start + 5) % 8) + 1;
        final right = ((segment.start + 1) % 8) + 1;
        if (segment.middle == left && relative >= 2 && relative <= 5) {
          return (shape: 'L$relative', mirror: false);
        }
        final mirrored = ((8 - (relative - 1)) % 8) + 1;
        if (segment.middle == right && mirrored >= 2 && mirrored <= 5) {
          return (shape: 'L$mirrored', mirror: true);
        }
        return null;
      default:
        return null;
    }
  }

  List<({Offset point, double angle})> _slideBarChain(
    SimaiSlideSegment segment,
    ({String shape, bool mirror}) shape,
    List<SvgSlideBar> bars,
    Offset center,
    double radius,
  ) {
    final cached = _slideChainCache[segment];
    if (cached != null &&
        cached.center == center &&
        cached.radius == radius &&
        cached.mirrorMode == mirrorMode) {
      return cached.chain;
    }
    final startRotation =
        (segment.start - (shape.mirror ? 0 : 1)) * math.pi / 4;
    final cosRotation = math.cos(startRotation);
    final sinRotation = math.sin(startRotation);
    final flipX = mirrorMode == 'horizontal' || mirrorMode == 'rotate180'
        ? -1.0
        : 1.0;
    final flipY = mirrorMode == 'vertical' || mirrorMode == 'rotate180'
        ? -1.0
        : 1.0;
    final isCircle = shape.shape.startsWith('circle');
    final isLine = shape.shape.startsWith('line');
    final lineFirstX = shape.mirror ? -bars.first.x : bars.first.x;
    final lineFirstY = bars.first.y;
    final lineDx = (shape.mirror ? -bars.last.x : bars.last.x) - lineFirstX;
    final lineDy = bars.last.y - lineFirstY;
    final lineLength = lineDx * lineDx + lineDy * lineDy;

    final chain = <({Offset point, double angle})>[];
    for (final bar in bars) {
      var x = shape.mirror ? -bar.x : bar.x;
      var y = bar.y;
      if (isCircle) {
        final barAngle = math.atan2(y, x);
        final snapped = (barAngle * 32 / math.pi).round() * math.pi / 32;
        x = math.cos(snapped);
        y = math.sin(snapped);
      } else if (isLine && lineLength > 0) {
        final t =
            ((x - lineFirstX) * lineDx + (y - lineFirstY) * lineDy) /
            lineLength;
        x = lineFirstX + t * lineDx;
        y = lineFirstY + t * lineDy;
      }
      final baked = (shape.mirror ? math.pi - bar.r : bar.r) + startRotation;
      chain.add((
        point:
            center +
            Offset(
              flipX * radius * (x * cosRotation - y * sinRotation),
              flipY * radius * (x * sinRotation + y * cosRotation),
            ),
        angle: math.atan2(flipY * math.sin(baked), flipX * math.cos(baked)),
      ));
    }

    if ((shape.shape.startsWith('pq') ||
            shape.shape.startsWith('ppqq') ||
            isCircle) &&
        chain.length >= 2) {
      final segmentAngles = <double>[];
      for (var i = 0; i < chain.length - 1; i++) {
        final delta = chain[i + 1].point - chain[i].point;
        segmentAngles.add(math.atan2(delta.dy, delta.dx));
      }
      segmentAngles.add(segmentAngles.last);
      var previous = segmentAngles.first;
      for (var i = 0; i < chain.length; i++) {
        final angle = i == 0
            ? segmentAngles.first
            : i == chain.length - 1
            ? segmentAngles.last
            : _lerpAngle(previous, segmentAngles[i], 0.5);
        chain[i] = (point: chain[i].point, angle: angle);
        previous = angle;
      }
    }
    _slideChainCache[segment] = (
      chain: chain,
      center: center,
      radius: radius,
      mirrorMode: mirrorMode,
    );
    return chain;
  }

  double _angleDelta(double from, double to) {
    var value = (to - from) % (math.pi * 2);
    if (value > math.pi) value -= math.pi * 2;
    if (value < -math.pi) value += math.pi * 2;
    return value;
  }

  double _lerpAngle(double from, double to, double amount) =>
      from + _angleDelta(from, to) * amount;

  void _appendSlideArrow(
    Path shadow,
    Path fill,
    Path leftHalf,
    Path outline,
    Offset point,
    double angle,
    double radius,
    bool isBreak,
  ) {
    final geometry = _slideArrowGeometry;
    final cosine = math.cos(angle);
    final sine = math.sin(angle);
    _appendTransformedPolygon(
      shadow,
      geometry.shadowPoints,
      point,
      radius,
      cosine,
      sine,
    );
    _appendTransformedPolygon(
      fill,
      geometry.pathPoints,
      point,
      radius,
      cosine,
      sine,
    );
    _appendTransformedPolygon(
      outline,
      geometry.pathPoints,
      point,
      radius,
      cosine,
      sine,
    );
    if (isBreak) {
      _appendTransformedPolygon(
        leftHalf,
        geometry.leftHalfPoints,
        point,
        radius,
        cosine,
        sine,
      );
    }
  }

  void _drawSlideArrowPaths(
    Canvas canvas,
    Path shadow,
    Path fill,
    Path leftHalf,
    Path outline,
    Color color, {
    required double radius,
    bool isBreak = false,
  }) {
    canvas.drawPath(
      shadow,
      Paint()..color = Colors.black.withValues(alpha: 0.4 * color.a),
    );
    canvas.drawPath(
      fill,
      Paint()
        ..color = isBreak
            ? const Color(0xFFFF9001).withValues(alpha: color.a)
            : color,
    );
    if (isBreak) {
      canvas.drawPath(
        leftHalf,
        Paint()..color = const Color(0xFFFFED24).withValues(alpha: color.a),
      );
    }
    canvas.drawPath(
      outline,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = radius * (2 / 300)
        ..strokeJoin = StrokeJoin.miter
        ..color = Colors.black.withValues(alpha: color.a),
    );
  }

  void _appendTransformedPolygon(
    Path target,
    List<Offset> points,
    Offset center,
    double radius,
    double cosine,
    double sine,
  ) {
    if (points.isEmpty) return;
    final first = points.first;
    target.moveTo(
      center.dx + radius * (first.dx * cosine - first.dy * sine),
      center.dy + radius * (first.dx * sine + first.dy * cosine),
    );
    for (var index = 1; index < points.length; index++) {
      final point = points[index];
      target.lineTo(
        center.dx + radius * (point.dx * cosine - point.dy * sine),
        center.dy + radius * (point.dx * sine + point.dy * cosine),
      );
    }
    target.close();
  }

  _SlideArrowGeometry get _slideArrowGeometry {
    final cached = _slideArrowGeometryCache;
    if (cached != null) return cached;

    const arrowHeight = 44.6 / 300;
    const arrowWidth = 12.2 / 300;
    const lineWidth = 16.6 / 300;
    const pad = 9.5 / 300;
    const shadowOffset = 5 / 300;
    // Build the same arrow once in a unit coordinate system. Canvas scaling
    // preserves the geometry while avoiding a Path allocation per arrow/frame.
    final x1 = Offset(pad - arrowWidth / 2, -arrowHeight / 2);
    final x2 = Offset(pad + arrowWidth / 2, 0);
    final x3 = Offset(pad - arrowWidth / 2, arrowHeight / 2);
    final bisector = _bisectorPoint(x1, x2, x3, lineWidth);
    if (bisector == null) {
      final empty = _SlideArrowGeometry(
        Path(),
        Path(),
        Path(),
        const [],
        const [],
        const [],
      );
      _slideArrowGeometryCache = empty;
      return empty;
    }
    final bx3 = bisector + x3 - x2;
    final bx1 = bisector + x1 - x2;
    final path = Path()
      ..moveTo(x2.dx, x2.dy)
      ..lineTo(x3.dx, x3.dy)
      ..lineTo(bx3.dx, bx3.dy)
      ..lineTo(bisector.dx, bisector.dy)
      ..lineTo(bx1.dx, bx1.dy)
      ..lineTo(x1.dx, x1.dy)
      ..close();
    final leftHalf = Path()
      ..moveTo(x2.dx, x2.dy)
      ..lineTo(bisector.dx, bisector.dy)
      ..lineTo(bx3.dx, bx3.dy)
      ..lineTo(x3.dx, x3.dy)
      ..close();
    final pathPoints = [x2, x3, bx3, bisector, bx1, x1];
    final leftHalfPoints = [x2, bisector, bx3, x3];
    final shadowPoints = [
      for (final point in pathPoints) point + const Offset(-shadowOffset, 0),
    ];
    final geometry = _SlideArrowGeometry(
      path,
      leftHalf,
      path.shift(const Offset(-shadowOffset, 0)),
      pathPoints,
      leftHalfPoints,
      shadowPoints,
    );
    _slideArrowGeometryCache = geometry;
    return geometry;
  }

  Offset? _bisectorPoint(
    Offset first,
    Offset corner,
    Offset third,
    double width,
  ) {
    final right = first - corner;
    final left = third - corner;
    final rightLength = right.distance;
    final leftLength = left.distance;
    if (rightLength == 0 || leftLength == 0) return null;
    final cosine =
        (right.dx * left.dx + right.dy * left.dy) / (rightLength * leftLength);
    final sinHalf = math.sqrt((1 - cosine.clamp(-1.0, 1.0)) / 2);
    if (sinHalf <= 0.001) return null;
    final midpoint =
        Offset((first.dx + third.dx) / 2, (first.dy + third.dy) / 2) - corner;
    final midpointLength = midpoint.distance;
    if (midpointLength == 0) return null;
    return corner + midpoint / midpointLength * (width / sinHalf);
  }

  Offset _lanePoint(int lane, Offset center, double radius) {
    final angle = _laneAngle(lane);
    return center + Offset(math.cos(angle), math.sin(angle)) * radius;
  }

  int _mirrorLane(int lane) {
    switch (mirrorMode) {
      case 'horizontal':
        return 9 - lane;
      case 'vertical':
        return const <int>[0, 4, 3, 2, 1, 8, 7, 6, 5][lane];
      case 'rotate180':
        return ((lane + 3) % 8) + 1;
      default:
        return lane;
    }
  }

  Offset _touchPoint(String position, Offset center, double radius) {
    if (position.isEmpty || position.startsWith('C')) return center;
    final region = position[0];
    final originalLane = int.tryParse(position.substring(1)) ?? 1;
    final lane = _mirrorSensor(region, originalLane);
    final factor = switch (region) {
      'A' => 0.854,
      'B' => 0.479,
      'D' => 0.854,
      'E' => 0.625,
      _ => 0.0,
    };
    if (factor == 0) return center;
    final angle = region == 'D' || region == 'E'
        ? -math.pi / 2 + (lane - 1) * math.pi / 4
        : -math.pi / 2 + math.pi / 8 + (lane - 1) * math.pi / 4;
    return center + Offset(math.cos(angle), math.sin(angle)) * radius * factor;
  }

  int _mirrorSensor(String region, int lane) {
    if (mirrorMode == 'none' || region == 'C') return lane;
    if (region == 'A' || region == 'B') return _mirrorLane(lane);
    switch (mirrorMode) {
      case 'horizontal':
        return const <int>[0, 1, 8, 7, 6, 5, 4, 3, 2][lane];
      case 'vertical':
        return const <int>[0, 5, 4, 3, 2, 1, 8, 7, 6][lane];
      case 'rotate180':
        return _mirrorLane(lane);
      default:
        return lane;
    }
  }

  _StarPathGeometry _buildStarPathGeometry(double exScale) {
    Path makeStar(double outerRadius, double innerRadius) {
      final path = Path();
      for (var point = 0; point < 10; point++) {
        final angle = point * math.pi / 5 - math.pi / 2;
        final target = Offset(
          math.cos(angle) * (point.isEven ? outerRadius : innerRadius),
          math.sin(angle) * (point.isEven ? outerRadius : innerRadius),
        );
        if (point == 0) {
          path.moveTo(target.dx, target.dy);
        } else {
          path.lineTo(target.dx, target.dy);
        }
      }
      return path..close();
    }

    Path makeRing(double outerRadius, double innerRadius) {
      final ring = Path()..fillType = PathFillType.evenOdd;
      ring.addPath(makeStar(outerRadius, outerRadius * 0.5), Offset.zero);
      ring.addPath(makeStar(innerRadius, innerRadius * 0.5), Offset.zero);
      return ring;
    }

    return _StarPathGeometry(
      makeStar(1, 0.5),
      makeStar(0.55, 0.275),
      makeRing(1, 0.55),
      makeRing(1.19 * exScale, 1),
      makeRing(1, 0.55),
    );
  }

  _StarPathGeometry get _starPathGeometry =>
      _starPathGeometryCache ??= _buildStarPathGeometry(1);

  _StarPathGeometry get _highlightExStarPathGeometry =>
      _highlightExStarPathGeometryCache ??= _buildStarPathGeometry(1.2);

  void _drawSplitStar(
    Canvas canvas,
    Offset center,
    double radius,
    Color color,
    bool isEx,
    double rotation,
    double opacity,
    double boardRadius, {
    bool drawExRing = true,
    Color? exRingColor,
  }) {
    final geometry = highlightExNotes
        ? _highlightExStarPathGeometry
        : _starPathGeometry;
    final strokeWidth = boardRadius * (2 / 300) / radius;
    canvas.save();
    canvas.translate(center.dx, center.dy);
    if (rotation != 0) canvas.rotate(rotation);
    canvas.scale(radius, radius);
    if (isEx && drawExRing) {
      final exColor = exRingColor ?? _starExColor(color);
      final paint = Paint()..color = exColor.withValues(alpha: opacity * 0.8);
      canvas.drawPath(geometry.exRing, paint);
      canvas.save();
      canvas.rotate(math.pi);
      canvas.drawPath(geometry.exRing, paint);
      canvas.restore();
    } else if (!isEx) {
      final black = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth * 3
        ..color = Colors.black.withValues(alpha: opacity);
      canvas.drawPath(geometry.outer, black);
      canvas.save();
      canvas.rotate(math.pi);
      canvas.drawPath(geometry.outer, black);
      canvas.restore();
    }

    // LXNS 的 split head 会依次 beginPath 两次后统一 fill，因此填充层
    // 实际只保留第二颗星；两颗星的黑/白轮廓仍都会绘制。
    final fill = Paint()..color = color.withValues(alpha: opacity);
    canvas.save();
    canvas.rotate(math.pi);
    canvas.drawPath(geometry.splitFillRing, fill);
    canvas.restore();

    final white = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = Colors.white.withValues(alpha: opacity);
    canvas.drawPath(geometry.outer, white);
    canvas.save();
    canvas.rotate(math.pi);
    canvas.drawPath(geometry.outer, white);
    canvas.restore();
    canvas.drawCircle(
      Offset.zero,
      0.15,
      Paint()..color = color.withValues(alpha: opacity),
    );
    canvas.restore();
  }

  Color _starExColor(Color color) {
    final baseColor = color.withAlpha(255);
    if (baseColor == const Color(0xFFFF8C00)) {
      return const Color(0xCCFFC878);
    }
    if (baseColor == const Color(0xFFFFED24)) {
      return const Color(0xCCFFF596);
    }
    if (baseColor == const Color(0xFFFF69B4)) {
      return const Color(0xCCFFB4D2);
    }
    return const Color(0xCC64E6E6);
  }

  Color _starExColorForNote(SimaiChartNote note) {
    if (note.isBreak) return const Color(0xCCFFC878);
    if (note.isSimultaneous) return const Color(0xCCFFF596);
    return pinkSlideStart ? const Color(0xCCFFB4D2) : const Color(0xCC64E6E6);
  }

  void _drawStar(
    Canvas canvas,
    Offset center,
    double radius,
    Color color, [
    bool isEx = false,
    double rotation = 0,
    double opacity = 1,
    double? strokeReference,
    bool drawExRing = true,
    Color? exRingColor,
  ]) {
    final geometry = highlightExNotes
        ? _highlightExStarPathGeometry
        : _starPathGeometry;
    final strokeWidth =
        (strokeReference ?? radius) * (2 / 300) / math.max(radius, 0.001);
    canvas.save();
    canvas.translate(center.dx, center.dy);
    if (rotation != 0) canvas.rotate(rotation);
    canvas.scale(radius, radius);
    if (isEx && drawExRing) {
      final baseColor = color.withAlpha(255);
      final exColor =
          exRingColor ??
          (baseColor == const Color(0xFFFF8C00)
              ? const Color(0xCCFFC878)
              : baseColor == const Color(0xFFFFED24)
              ? const Color(0xCCFFF596)
              : baseColor == const Color(0xFFFF69B4)
              ? const Color(0xCCFFB4D2)
              : const Color(0xCC64E6E6));
      canvas.drawPath(
        geometry.exRing,
        Paint()..color = exColor.withValues(alpha: opacity * 0.8),
      );
    }
    if (!isEx) {
      canvas.drawPath(
        geometry.outer,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth * 3
          ..color = Colors.black.withValues(alpha: opacity),
      );
    }
    canvas.drawPath(
      geometry.inner,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth * 3
        ..color = Colors.black.withValues(alpha: opacity),
    );
    canvas.drawPath(
      geometry.ring,
      Paint()..color = color.withValues(alpha: opacity),
    );
    final white = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = Colors.white.withValues(alpha: opacity);
    canvas.drawPath(geometry.outer, white);
    canvas.drawPath(geometry.inner, white);
    canvas.drawCircle(
      Offset.zero,
      0.15,
      Paint()..color = color.withValues(alpha: opacity),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant SimaiChartPainter oldDelegate) =>
      oldDelegate.chart != chart ||
      oldDelegate.isPlaying != isPlaying ||
      oldDelegate.hiSpeed != hiSpeed ||
      oldDelegate.touchSpeed != touchSpeed ||
      oldDelegate.playbackSpeed != playbackSpeed ||
      oldDelegate.alwaysKeepHiSpeed != alwaysKeepHiSpeed ||
      oldDelegate.mirrorMode != mirrorMode ||
      oldDelegate.judgmentLineDesign != judgmentLineDesign ||
      oldDelegate.slideRotation != slideRotation ||
      oldDelegate.pinkSlideStart != pinkSlideStart ||
      oldDelegate.highlightExNotes != highlightExNotes ||
      oldDelegate.normalColorBreakSlide != normalColorBreakSlide ||
      oldDelegate.ddrColorMode != ddrColorMode ||
      oldDelegate.ddrColorExtended != ddrColorExtended ||
      oldDelegate.showFireworks != showFireworks ||
      oldDelegate.showHitEffect != showHitEffect ||
      oldDelegate.showBackgroundVideo != showBackgroundVideo ||
      oldDelegate.sensorImage != sensorImage;
}
