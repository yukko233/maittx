import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:maittx/services/maimai/chart_engine/chart_ab_loop.dart';
import 'package:maittx/services/maimai/simai_chart_parser.dart';
import 'package:maittx/widgets/cached_chart_layer.dart';

/// LXNS 风格的谱面密度时间轴。
///
/// 颜色和 500ms 分桶与 LXNS 的 ChartDensityTimeline 保持一致；时间轴本身
/// 同时承担概览、播放头显示、A-B 循环区间标注和拖动定位四个职责。
class ChartPreviewTimeline extends StatefulWidget {
  final SimaiChart chart;
  final ValueListenable<double> position;
  final ValueChanged<double> onSeek;
  final VoidCallback? onSeekStart;
  final VoidCallback? onSeekEnd;
  final ChartAbLoopState abLoop;
  final double height;

  const ChartPreviewTimeline({
    super.key,
    required this.chart,
    required this.position,
    required this.onSeek,
    this.onSeekStart,
    this.onSeekEnd,
    this.abLoop = ChartAbLoopState.off,
    this.height = 64,
  });

  @override
  State<ChartPreviewTimeline> createState() => _ChartPreviewTimelineState();
}

class _ChartPreviewTimelineState extends State<ChartPreviewTimeline> {
  bool _isScrubbing = false;

  SimaiChart get chart => widget.chart;

  double _positionForWidth(double dx, double width) {
    if (width <= 0 || chart.duration <= 0) return 0;
    return (dx / width).clamp(0.0, 1.0).toDouble() * chart.duration;
  }

  void _startScrub(double dx, double width) {
    if (!_isScrubbing) {
      setState(() => _isScrubbing = true);
    }
    widget.onSeekStart?.call();
    widget.onSeek(_positionForWidth(dx, width));
  }

  void _updateScrub(double dx, double width) {
    widget.onSeek(_positionForWidth(dx, width));
  }

  void _endScrub() {
    if (_isScrubbing) {
      setState(() => _isScrubbing = false);
    }
    widget.onSeekEnd?.call();
  }

  String _formatScrubLabel(double seconds) {
    final safeSeconds = math.max(0.0, seconds);
    final totalSeconds = safeSeconds.floor();
    final minutes = totalSeconds ~/ 60;
    final remainder = totalSeconds % 60;
    final tenths = ((safeSeconds - totalSeconds) * 10).floor();
    final measure = (chart.beatAt(safeSeconds) / 4).floor();
    return '$minutes:${remainder.toString().padLeft(2, '0')}.$tenths · 第 $measure 小节';
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (details) =>
              _startScrub(details.localPosition.dx, maxWidth),
          onTapUp: (_) => _endScrub(),
          onTapCancel: _endScrub,
          onPanStart: (details) =>
              _startScrub(details.localPosition.dx, maxWidth),
          onPanUpdate: (details) =>
              _updateScrub(details.localPosition.dx, maxWidth),
          onPanEnd: (_) => _endScrub(),
          onPanCancel: _endScrub,
          child: SizedBox(
            height: widget.height,
            width: double.infinity,
            child: Stack(
              fit: StackFit.expand,
              clipBehavior: Clip.none,
              children: [
                CachedChartLayer(
                  painter: _ChartPreviewTimelinePainter(chart: chart),
                ),
                RepaintBoundary(
                  child: CustomPaint(
                    painter: _ChartPreviewTimelinePlayheadPainter(
                      chart: chart,
                      position: widget.position,
                      isScrubbing: _isScrubbing,
                      abLoop: widget.abLoop,
                    ),
                  ),
                ),
                if (_isScrubbing && chart.duration > 0 && maxWidth > 0)
                  ValueListenableBuilder<double>(
                    valueListenable: widget.position,
                    builder: (context, pos, _) {
                      final ratio = (pos / chart.duration).clamp(0.0, 1.0);
                      const bubbleWidth = 118.0;
                      final left =
                          (ratio * maxWidth - bubbleWidth / 2)
                              .clamp(0.0, math.max(0.0, maxWidth - bubbleWidth))
                              .toDouble();
                      return Positioned(
                        top: 2,
                        left: left,
                        width: bubbleWidth,
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: const Color(0xEE1E293B),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: const Color(0xFF60A5FA),
                                width: 1,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              child: Text(
                                _formatScrubLabel(pos),
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _TimelineBucket {
  int tap = 0;
  int hold = 0;
  int slide = 0;
  int touch = 0;
  int breakNote = 0;

  int get total => tap + hold + slide + touch + breakNote;
}

class _ChartPreviewTimelinePainter extends CustomPainter {
  final SimaiChart chart;

  static const _background = Color(0xFF151722);
  static const _grid = Color(0x332F3546);
  static const _muted = Color(0xFF94A3B8);
  static const _playhead = Color(0xFF4D9BE8);
  static const _colors = <Color>[
    Color(0xFFFFD700), // tap
    Color(0xFFFF8C00), // hold
    Color(0xFF00CED1), // slide
    Color(0xFF0080FF), // touch
    Color(0xFFFF69B4), // break
  ];

  const _ChartPreviewTimelinePainter({required this.chart});

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || chart.duration <= 0) return;

    final background = Paint()..color = _background;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(4)),
      background,
    );

    const labelHeight = 16.0;
    const chartTop = 4.0;
    final chartBottom = size.height - labelHeight - 2;
    final chartHeight = math.max(1.0, chartBottom - chartTop);

    _drawTimeGrid(canvas, size, chartBottom, labelHeight);
    _drawMeasureGrid(canvas, size, chartTop, chartBottom);
    _drawDensity(canvas, size, chartTop, chartBottom, chartHeight);

    final border =
        Paint()
          ..color = Colors.white12
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1;
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(4)),
      border,
    );
  }

  void _drawDensity(
    Canvas canvas,
    Size size,
    double top,
    double bottom,
    double chartHeight,
  ) {
    // LXNS keeps a 500ms base bucket and only enlarges it when the available
    // width cannot display at least 2px per bucket.  Bucket positions are then
    // mapped from their real time range, so the last/first partial bucket is
    // not stretched to a full column.
    const baseBucketDuration = 0.5;
    final maxBuckets = math.max(1, (size.width / 2).floor()).toInt();
    final bucketDuration = math.max(
      baseBucketDuration,
      chart.duration / maxBuckets,
    );
    final bucketCount = math.max(
      1,
      (chart.duration / bucketDuration).floor() + 1,
    );
    final buckets = List.generate(bucketCount, (_) => _TimelineBucket());

    for (final note in chart.notes) {
      if (note.time < 0 || note.time > chart.duration) continue;
      final index = math.min(
        bucketCount - 1,
        math.max(0, (note.time / bucketDuration).floor()),
      );
      final bucket = buckets[index];
      if (note.isBreak) {
        bucket.breakNote++;
      } else {
        switch (note.kind) {
          case SimaiNoteKind.tap:
            bucket.tap++;
          case SimaiNoteKind.breakNote:
            bucket.breakNote++;
          case SimaiNoteKind.hold:
            bucket.hold++;
          case SimaiNoteKind.slide:
            bucket.slide++;
          case SimaiNoteKind.touch:
          case SimaiNoteKind.touchHold:
            bucket.touch++;
        }
      }
    }

    final maxCount = buckets.fold<int>(
      1,
      (maxValue, bucket) => math.max(maxValue, bucket.total),
    );
    final barPaint = Paint()..style = PaintingStyle.fill;

    for (var index = 0; index < buckets.length; index++) {
      final bucket = buckets[index];
      if (bucket.total == 0) continue;
      final bucketStart = index * bucketDuration;
      final bucketEnd = math.min(chart.duration, bucketStart + bucketDuration);
      if (bucketEnd <= bucketStart) continue;
      var y = bottom;
      final values = [
        bucket.tap,
        bucket.hold,
        bucket.slide,
        bucket.touch,
        bucket.breakNote,
      ];
      for (var colorIndex = 0; colorIndex < values.length; colorIndex++) {
        final count = values[colorIndex];
        if (count == 0) continue;
        final partHeight = chartHeight * count / maxCount;
        barPaint.color = _colors[colorIndex];
        canvas.drawRect(
          Rect.fromLTWH(
            bucketStart / chart.duration * size.width + 0.5,
            y - partHeight,
            math
                .max(
                  1.0,
                  (bucketEnd - bucketStart) / chart.duration * size.width -
                      0.75,
                )
                .toDouble(),
            partHeight,
          ),
          barPaint,
        );
        y -= partHeight;
      }
    }
  }

  void _drawMeasureGrid(Canvas canvas, Size size, double top, double bottom) {
    final maxMeasure = math.max(0, chart.beatAt(chart.duration) / 4).floor();
    if (maxMeasure == 0) return;
    final line =
        Paint()
          ..color = _grid
          ..strokeWidth = 1;
    final labelStep =
        maxMeasure > size.width / 28
            ? (maxMeasure / math.max(1, (size.width / 56).floor())).ceil()
            : 1;

    for (var measure = 0; measure <= maxMeasure; measure++) {
      final seconds = chart.secondsAtBeat(measure * 4);
      final x =
          (seconds / chart.duration).clamp(0.0, 1.0).toDouble() * size.width;
      if (measure % 5 == 0) {
        line.color = const Color(0x442F3546);
        line.strokeWidth = measure % 10 == 0 ? 1.4 : 1;
        canvas.drawLine(Offset(x, top), Offset(x, bottom), line);
      }
      if (measure % labelStep == 0 && x < size.width - 12) {
        _drawLabel(canvas, '$measure', Offset(x + 2, top + 1));
      }
    }
  }

  void _drawTimeGrid(
    Canvas canvas,
    Size size,
    double bottom,
    double labelHeight,
  ) {
    const intervals = [1000, 2000, 5000, 10000, 20000, 30000, 60000];
    final interval = intervals.firstWhere(
      (value) => size.width * value / (chart.duration * 1000) >= 52,
      orElse: () => intervals.last,
    );
    final line =
        Paint()
          ..color = _grid
          ..strokeWidth = 1;
    final showEndLabel = chart.duration > interval / 1000;
    final endPainter = showEndLabel
        ? _textPainter(_formatTime(chart.duration))
        : null;
    final maxMiddleLabelRight = endPainter != null
        ? size.width - endPainter.width - 8
        : size.width - 2;
    for (
      var milliseconds = interval;
      milliseconds < chart.duration * 1000;
      milliseconds += interval
    ) {
      final x = milliseconds / 1000 / chart.duration * size.width;
      canvas.drawLine(Offset(x, 0), Offset(x, bottom), line);
      final label = _textPainter(_formatTime(milliseconds / 1000));
      if (x + 2 + label.width <= maxMiddleLabelRight) {
        label.paint(canvas, Offset(x + 2, bottom + 1));
      }
    }
    _drawLabel(canvas, '0:00', Offset(2, bottom + 1));
    if (endPainter != null) {
      endPainter.paint(
        canvas,
        Offset(size.width - endPainter.width - 2, bottom + 1),
      );
    }
  }

  void _drawLabel(Canvas canvas, String text, Offset offset) {
    _textPainter(text).paint(canvas, offset);
  }

  TextPainter _textPainter(String text) => TextPainter(
    text: TextSpan(
      text: text,
      style: const TextStyle(
        color: _muted,
        fontSize: 9,
        fontWeight: FontWeight.w500,
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();

  String _formatTime(double seconds) {
    final totalSeconds = math.max(0, seconds).floor();
    final minutes = totalSeconds ~/ 60;
    final remainder = totalSeconds % 60;
    return '$minutes:${remainder.toString().padLeft(2, '0')}';
  }

  @override
  bool shouldRepaint(covariant _ChartPreviewTimelinePainter oldDelegate) =>
      oldDelegate.chart != chart;
}

class _ChartPreviewTimelinePlayheadPainter extends CustomPainter {
  final SimaiChart chart;
  final ValueListenable<double> position;
  final bool isScrubbing;
  final ChartAbLoopState abLoop;

  _ChartPreviewTimelinePlayheadPainter({
    required this.chart,
    required this.position,
    this.isScrubbing = false,
    this.abLoop = ChartAbLoopState.off,
  }) : super(repaint: position);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || chart.duration <= 0) return;
    final chartBottom = size.height - 18.0;

    // 绘制 A-B 循环练习区间高亮与端标
    if (abLoop.hasStart) {
      final startX =
          (abLoop.start! / chart.duration).clamp(0.0, 1.0) * size.width;
      const loopAccent = Color(0xFF34D399);
      if (abLoop.isActive) {
        final endX =
            (abLoop.end! / chart.duration).clamp(0.0, 1.0) * size.width;
        final rect = Rect.fromLTRB(
          math.min(startX, endX),
          0,
          math.max(startX, endX),
          chartBottom,
        );
        canvas.drawRect(
          rect,
          Paint()..color = loopAccent.withValues(alpha: 0.22),
        );
        final borderPaint = Paint()
          ..color = loopAccent
          ..strokeWidth = 1.6;
        canvas.drawLine(
          Offset(startX, 0),
          Offset(startX, chartBottom),
          borderPaint,
        );
        canvas.drawLine(
          Offset(endX, 0),
          Offset(endX, chartBottom),
          borderPaint,
        );
        _drawLoopTag(canvas, 'A', startX, size.width, loopAccent);
        _drawLoopTag(canvas, 'B', endX, size.width, loopAccent);
      } else {
        final markerPaint = Paint()
          ..color = const Color(0xFFFBBF24)
          ..strokeWidth = 1.8;
        canvas.drawLine(
          Offset(startX, 0),
          Offset(startX, chartBottom),
          markerPaint,
        );
        _drawLoopTag(canvas, 'A', startX, size.width, const Color(0xFFFBBF24));
      }
    }

    final progress = (position.value / chart.duration).clamp(0.0, 1.0);
    final x = progress * size.width;
    final color = isScrubbing
        ? const Color(0xFF93C5FD)
        : _ChartPreviewTimelinePainter._playhead;
    final line = Paint()
      ..color = color
      ..strokeWidth = isScrubbing ? 2.4 : 2.0
      ..style = PaintingStyle.stroke;
    canvas.drawLine(Offset(x, 0), Offset(x, chartBottom + 2), line);
    final fillPaint = Paint()..color = color;
    final topTriangle = Path()
      ..moveTo(x, 0)
      ..lineTo(x - 5, 6)
      ..lineTo(x + 5, 6)
      ..close();
    canvas.drawPath(topTriangle, fillPaint);
    canvas.drawCircle(
      Offset(x, chartBottom + 1),
      isScrubbing ? 4.2 : 3.2,
      fillPaint,
    );
  }

  void _drawLoopTag(
    Canvas canvas,
    String text,
    double x,
    double maxWidth,
    Color bgColor,
  ) {
    const tagSize = 13.0;
    final left = (x - tagSize / 2)
        .clamp(0.0, math.max(0.0, maxWidth - tagSize))
        .toDouble();
    final rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, 2, tagSize, tagSize),
      const Radius.circular(3),
    );
    canvas.drawRRect(rect, Paint()..color = bgColor);
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: const TextStyle(
          color: Color(0xFF0B1120),
          fontSize: 9,
          fontWeight: FontWeight.w800,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(
      canvas,
      Offset(left + (tagSize - tp.width) / 2, 2 + (tagSize - tp.height) / 2),
    );
    tp.dispose();
  }

  @override
  bool shouldRepaint(
    covariant _ChartPreviewTimelinePlayheadPainter oldDelegate,
  ) =>
      oldDelegate.chart != chart ||
      oldDelegate.position != position ||
      oldDelegate.isScrubbing != isScrubbing ||
      oldDelegate.abLoop != abLoop;
}
