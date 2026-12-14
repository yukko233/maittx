import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 谱面预览 A-B 区间循环状态机（纯数据不可变对象，便于 UI 展示与单元测试）。
@immutable
class ChartAbLoopState {
  static const double minSpanSeconds = 0.3;
  static const double defaultFallbackSpanSeconds = 2.0;

  final double? start;
  final double? end;

  const ChartAbLoopState({this.start, this.end});

  static const ChartAbLoopState off = ChartAbLoopState();

  bool get hasStart => start != null;
  bool get isPendingEnd => start != null && end == null;
  bool get isActive => start != null && end != null && end! > start!;

  String get shortLabel {
    if (isActive) return 'A↔B';
    if (isPendingEnd) return '设 B 点';
    return 'A-B';
  }

  /// 三态流转：未开启 -> 设 A 点 -> 设 B 点并启用循环 -> 清除循环。
  ChartAbLoopState toggleAt(double position, double chartDuration) {
    if (chartDuration <= minSpanSeconds) return off;
    final clampedPos = position.clamp(0.0, chartDuration).toDouble();

    if (!hasStart) {
      final maxStart = math.max(0.0, chartDuration - minSpanSeconds);
      return ChartAbLoopState(start: math.min(clampedPos, maxStart));
    }

    if (isPendingEnd) {
      final a = start!;
      if (clampedPos >= a + minSpanSeconds) {
        return ChartAbLoopState(start: a, end: clampedPos);
      }
      if (clampedPos <= a - minSpanSeconds) {
        return ChartAbLoopState(start: clampedPos, end: a);
      }
      final fallbackEnd = math.min(
        chartDuration,
        a + defaultFallbackSpanSeconds,
      );
      if (fallbackEnd - a >= minSpanSeconds) {
        return ChartAbLoopState(start: a, end: fallbackEnd);
      }
      final fallbackStart = math.max(
        0.0,
        chartDuration - defaultFallbackSpanSeconds,
      );
      return ChartAbLoopState(start: fallbackStart, end: chartDuration);
    }

    return off;
  }

  /// 当前播放头是否已到达循环终点 B，需要跳回 A 点。
  bool shouldWrap(double position) => isActive && position >= end! - 0.015;

  /// 将当前激活的 A-B 区间直接转换为 GIF 导出范围。
  RangeValues? toRangeValues() {
    if (!isActive) return null;
    return RangeValues(start!, end!);
  }

  @override
  bool operator ==(Object other) =>
      other is ChartAbLoopState && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);
}
