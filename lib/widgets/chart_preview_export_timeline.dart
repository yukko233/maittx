import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:maittx/services/maimai/simai_chart_parser.dart';

/// GIF 导出时 LXNS 风格的放大密度轴。
///
/// 选区、两端手柄和空白区域视口都在同一条时间轴上操作；时间单位使用
/// chart 的秒数，避免在变速谱面上引入第二套时间转换。
class ChartPreviewExportTimeline extends StatefulWidget {
  final SimaiChart chart;
  final ValueListenable<double> position;
  final RangeValues range;
  final double windowStart;
  final double windowDuration;
  final ValueChanged<RangeValues> onRangeChanged;
  final ValueChanged<double>? onPreview;
  final ValueChanged<double>? onViewportPan;

  const ChartPreviewExportTimeline({
    super.key,
    required this.chart,
    required this.position,
    required this.range,
    required this.windowStart,
    required this.windowDuration,
    required this.onRangeChanged,
    this.onPreview,
    this.onViewportPan,
  });

  @override
  State<ChartPreviewExportTimeline> createState() =>
      _ChartPreviewExportTimelineState();
}

/// 在全曲密度概览上叠加 LXNS 的 GIF 选区遮罩和播放头。
class ChartPreviewOverviewSelection extends StatelessWidget {
  final SimaiChart chart;
  final ValueListenable<double> position;
  final RangeValues range;

  const ChartPreviewOverviewSelection({
    super.key,
    required this.chart,
    required this.position,
    required this.range,
  });

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _ChartPreviewOverviewSelectionPainter(
        chart: chart,
        position: position,
        range: range,
      ),
    );
  }
}

enum _ExportDragMode { start, end, selection, viewport }

class _ChartPreviewExportTimelineState
    extends State<ChartPreviewExportTimeline> {
  static const _minimumRange = 0.5;
  static const _maximumRange = 15.0;

  _ExportDragMode? _dragMode;
  double _downX = 0;
  RangeValues _downRange = const RangeValues(0, 0);

  double _timeAt(double x, double width) {
    if (width <= 0 || widget.windowDuration <= 0) return widget.windowStart;
    return widget.windowStart +
        (x.clamp(0.0, width) / width) * widget.windowDuration;
  }

  double _xAt(double time, double width) {
    if (widget.windowDuration <= 0) return 0;
    return ((time - widget.windowStart) / widget.windowDuration * width)
        .clamp(0.0, width)
        .toDouble();
  }

  void _startDrag(DragStartDetails details, double width) {
    final x = details.localPosition.dx.clamp(0.0, width).toDouble();
    final startX = _xAt(widget.range.start, width);
    final endX = _xAt(widget.range.end, width);
    const handleHitWidth = 18.0;
    _downX = x;
    _downRange = widget.range;
    if ((x - startX).abs() <= handleHitWidth) {
      _dragMode = _ExportDragMode.start;
    } else if ((x - endX).abs() <= handleHitWidth) {
      _dragMode = _ExportDragMode.end;
    } else if (x >= startX && x <= endX) {
      _dragMode = _ExportDragMode.selection;
    } else {
      _dragMode = _ExportDragMode.viewport;
    }
    if (_dragMode == _ExportDragMode.start) {
      widget.onPreview?.call(widget.range.start);
    } else if (_dragMode == _ExportDragMode.end) {
      widget.onPreview?.call(widget.range.end);
    }
  }

  void _updateDrag(DragUpdateDetails details, double width) {
    final mode = _dragMode;
    if (mode == null || width <= 0 || widget.windowDuration <= 0) return;
    final delta = details.localPosition.dx - _downX;
    final deltaSeconds = delta / width * widget.windowDuration;
    final total = widget.chart.duration;

    switch (mode) {
      case _ExportDragMode.start:
        final start = (_downRange.start + deltaSeconds).clamp(
          0.0,
          _downRange.end - _minimumRange,
        );
        final next = RangeValues(start.toDouble(), _downRange.end);
        widget.onRangeChanged(next);
        widget.onPreview?.call(next.start);
      case _ExportDragMode.end:
        final end = (_downRange.end + deltaSeconds).clamp(
          _downRange.start + _minimumRange,
          math.min(total, _downRange.start + _maximumRange),
        );
        final next = RangeValues(_downRange.start, end.toDouble());
        widget.onRangeChanged(next);
        widget.onPreview?.call(next.end);
      case _ExportDragMode.selection:
        final length = _downRange.end - _downRange.start;
        final start = (_downRange.start + deltaSeconds).clamp(
          0.0,
          math.max(0.0, total - length),
        );
        final next = RangeValues(start.toDouble(), start + length);
        widget.onRangeChanged(next);
        widget.onPreview?.call(next.start);
      case _ExportDragMode.viewport:
        widget.onViewportPan?.call(-deltaSeconds);
        _downX = details.localPosition.dx;
    }
  }

  void _endDrag(DragEndDetails _) {
    _dragMode = null;
  }

  void _tap(TapUpDetails details, double width) {
    if (_dragMode != null) return;
    widget.onPreview?.call(_timeAt(details.localPosition.dx, width));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) => _tap(details, width),
          onPanStart: (details) => _startDrag(details, width),
          onPanUpdate: (details) => _updateDrag(details, width),
          onPanEnd: _endDrag,
          onPanCancel: () => _dragMode = null,
          child: CustomPaint(
            painter: _ChartPreviewExportTimelinePainter(
              chart: widget.chart,
              position: widget.position,
              range: widget.range,
              windowStart: widget.windowStart,
              windowDuration: widget.windowDuration,
            ),
            child: const SizedBox(height: 54, width: double.infinity),
          ),
        );
      },
    );
  }
}

class _ChartPreviewExportTimelinePainter extends CustomPainter {
  final SimaiChart chart;
  final ValueListenable<double> position;
  final RangeValues range;
  final double windowStart;
  final double windowDuration;

  static const _background = Color(0xFF151722);
  static const _grid = Color(0x442F3546);
  static const _muted = Color(0xFF94A3B8);
  static const _selection = Color(0x3321B6D7);
  static const _handle = Color(0xFF67E8F9);
  static const _colors = <Color>[
    Color(0xFFFFD700),
    Color(0xFFFF8C00),
    Color(0xFF00CED1),
    Color(0xFF0080FF),
    Color(0xFFFF69B4),
  ];

  const _ChartPreviewExportTimelinePainter({
    required this.chart,
    required this.position,
    required this.range,
    required this.windowStart,
    required this.windowDuration,
  }) : super(repaint: position);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || windowDuration <= 0) return;
    final rect = Offset.zero & size;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(4)),
      Paint()..color = _background,
    );

    const top = 17.0;
    const bottom = 49.0;
    _drawTimeGrid(canvas, size, top, bottom);
    _drawDensity(canvas, size, top, bottom);

    final startX = _xAt(range.start, size.width);
    final endX = _xAt(range.end, size.width);
    canvas.drawRect(
      Rect.fromLTRB(0, 0, startX, size.height),
      Paint()..color = Colors.black.withValues(alpha: 0.48),
    );
    canvas.drawRect(
      Rect.fromLTRB(endX, 0, size.width, size.height),
      Paint()..color = Colors.black.withValues(alpha: 0.48),
    );
    canvas.drawRect(
      Rect.fromLTRB(startX, 0, endX, size.height),
      Paint()..color = _selection,
    );
    _drawHandle(canvas, startX, size.height);
    _drawHandle(canvas, endX, size.height);

    final playheadX = _xAt(position.value, size.width);
    canvas.drawLine(
      Offset(playheadX, 0),
      Offset(playheadX, size.height),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.9)
        ..strokeWidth = 2,
    );
    _drawLabel(canvas, _formatTime(windowStart), const Offset(4, 2));
    final endLabel = _formatTime(windowStart + windowDuration);
    final endPainter = _textPainter(endLabel);
    endPainter.paint(canvas, Offset(size.width - endPainter.width - 4, 2));
    final duration = range.end - range.start;
    final selectionLabel = _textPainter('${duration.toStringAsFixed(1)}s');
    selectionLabel.paint(
      canvas,
      Offset(
        ((startX + endX - selectionLabel.width) / 2)
            .clamp(4.0, math.max(4.0, size.width - selectionLabel.width - 4))
            .toDouble(),
        2,
      ),
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, const Radius.circular(4)),
      Paint()
        ..color = Colors.white12
        ..style = PaintingStyle.stroke,
    );
  }

  double _xAt(double time, double width) =>
      ((time - windowStart) / windowDuration * width)
          .clamp(0.0, width)
          .toDouble();

  void _drawHandle(Canvas canvas, double x, double height) {
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, height),
      Paint()
        ..color = _handle
        ..strokeWidth = 2.5,
    );
    canvas.drawCircle(Offset(x, 12), 4, Paint()..color = _handle);
  }

  void _drawDensity(Canvas canvas, Size size, double top, double bottom) {
    const bucketDuration = 0.5;
    final first = (windowStart / bucketDuration).floor();
    final count = math.max(1, (windowDuration / bucketDuration).ceil());
    final buckets = List<List<int>>.generate(count, (_) => [0, 0, 0, 0, 0]);
    for (final note in chart.notes) {
      if (note.time < windowStart || note.time > windowStart + windowDuration) {
        continue;
      }
      final index = ((note.time / bucketDuration).floor() - first).clamp(
        0,
        count - 1,
      );
      final value = buckets[index];
      final colorIndex = switch (note.kind) {
        SimaiNoteKind.tap => note.isBreak ? 4 : 0,
        SimaiNoteKind.breakNote => 4,
        SimaiNoteKind.hold => 1,
        SimaiNoteKind.slide => 2,
        SimaiNoteKind.touch || SimaiNoteKind.touchHold => 3,
      };
      value[colorIndex]++;
    }
    final maxCount = buckets.fold<int>(
      1,
      (maxValue, value) => math.max(maxValue, value.reduce((a, b) => a + b)),
    );
    final barWidth = size.width / count;
    for (var index = 0; index < buckets.length; index++) {
      final values = buckets[index];
      final total = values.reduce((a, b) => a + b);
      if (total == 0) continue;
      var y = bottom;
      for (var colorIndex = 0; colorIndex < values.length; colorIndex++) {
        final value = values[colorIndex];
        if (value == 0) continue;
        final height = (bottom - top) * value / maxCount;
        canvas.drawRect(
          Rect.fromLTWH(
            index * barWidth + 0.5,
            y - height,
            math.max(1.0, barWidth - 0.75),
            height,
          ),
          Paint()..color = _colors[colorIndex],
        );
        y -= height;
      }
    }
  }

  void _drawTimeGrid(Canvas canvas, Size size, double top, double bottom) {
    final interval =
        windowDuration <= 20
            ? 5.0
            : windowDuration <= 45
            ? 10.0
            : 15.0;
    final paint =
        Paint()
          ..color = _grid
          ..strokeWidth = 1;
    for (
      var value = (windowStart / interval).ceil() * interval;
      value <= windowStart + windowDuration;
      value += interval
    ) {
      final x = _xAt(value, size.width);
      canvas.drawLine(Offset(x, top), Offset(x, bottom), paint);
    }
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

  void _drawLabel(Canvas canvas, String text, Offset offset) {
    _textPainter(text).paint(canvas, offset);
  }

  String _formatTime(double value) {
    final seconds = math.max(0, value).floor();
    return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  }

  @override
  bool shouldRepaint(
    covariant _ChartPreviewExportTimelinePainter oldDelegate,
  ) =>
      oldDelegate.chart != chart ||
      oldDelegate.position != position ||
      oldDelegate.range != range ||
      oldDelegate.windowStart != windowStart ||
      oldDelegate.windowDuration != windowDuration;
}

class _ChartPreviewOverviewSelectionPainter extends CustomPainter {
  final SimaiChart chart;
  final ValueListenable<double> position;
  final RangeValues range;

  const _ChartPreviewOverviewSelectionPainter({
    required this.chart,
    required this.position,
    required this.range,
  }) : super(repaint: position);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0 || chart.duration <= 0) return;
    final startX =
        (range.start / chart.duration * size.width)
            .clamp(0.0, size.width)
            .toDouble();
    final endX =
        (range.end / chart.duration * size.width)
            .clamp(0.0, size.width)
            .toDouble();
    final shade = Paint()..color = Colors.black.withValues(alpha: 0.5);
    canvas.drawRect(Rect.fromLTRB(0, 0, startX, size.height), shade);
    canvas.drawRect(Rect.fromLTRB(endX, 0, size.width, size.height), shade);
    canvas.drawRect(
      Rect.fromLTRB(startX, 0, endX, size.height),
      Paint()..color = const Color(0x3321B6D7),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTRB(startX, 0, endX, size.height),
        const Radius.circular(3),
      ),
      Paint()
        ..color = const Color(0xFF67E8F9)
        ..style = PaintingStyle.stroke,
    );

    final playheadX =
        (position.value / chart.duration * size.width)
            .clamp(0.0, size.width)
            .toDouble();
    canvas.drawLine(
      Offset(playheadX, 0),
      Offset(playheadX, size.height),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.9)
        ..strokeWidth = 2,
    );
    final measure = (chart.beatAt(position.value) / 4).floor();
    final label = TextPainter(
      text: TextSpan(
        text: '$measure',
        style: const TextStyle(
          color: Color(0xFF111827),
          fontSize: 9,
          fontWeight: FontWeight.bold,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final labelX =
        (playheadX - label.width / 2)
            .clamp(0.0, math.max(0.0, size.width - label.width))
            .toDouble();
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          labelX - 4,
          math.max(0.0, size.height - 20),
          label.width + 8,
          label.height + 4,
        ),
        const Radius.circular(3),
      ),
      Paint()..color = Colors.white,
    );
    label.paint(canvas, Offset(labelX, math.max(0.0, size.height - 18)));
  }

  @override
  bool shouldRepaint(
    covariant _ChartPreviewOverviewSelectionPainter oldDelegate,
  ) =>
      oldDelegate.chart != chart ||
      oldDelegate.position != position ||
      oldDelegate.range != range;
}
