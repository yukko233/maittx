import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 正在播放状态的三柱律动音浪指示器。
/// 仅在 `isPlaying == true` 时运行动画，暂停时静止以节省电量和 CPU。
class MusicEqualizerIndicator extends StatefulWidget {
  final bool isPlaying;
  final Color color;
  final double size;

  const MusicEqualizerIndicator({
    super.key,
    required this.isPlaying,
    required this.color,
    this.size = 18,
  });

  @override
  State<MusicEqualizerIndicator> createState() =>
      _MusicEqualizerIndicatorState();
}

class _MusicEqualizerIndicatorState extends State<MusicEqualizerIndicator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    if (widget.isPlaying) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant MusicEqualizerIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isPlaying != oldWidget.isPlaying) {
      if (widget.isPlaying) {
        _controller.repeat();
      } else {
        _controller.stop();
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double _barHeightFraction(double phase, int index) {
    if (!widget.isPlaying) {
      return switch (index) {
        0 => 0.36,
        1 => 0.62,
        _ => 0.44,
      };
    }
    final offset = index * (math.pi * 0.68);
    final wave = (math.sin(phase * 2 * math.pi + offset) + 1.0) / 2.0;
    final secondary = (math.cos(phase * 4 * math.pi + index * 1.1) + 1.0) / 2.0;
    return (0.24 + (wave * 0.58 + secondary * 0.18)).clamp(0.22, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final barWidth = (widget.size * 0.18).clamp(2.2, 4.0);
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: List.generate(3, (index) {
              final height =
                  widget.size * _barHeightFraction(_controller.value, index);
              return Container(
                width: barWidth,
                height: height,
                decoration: BoxDecoration(
                  color: widget.color,
                  borderRadius: BorderRadius.circular(barWidth),
                ),
              );
            }),
          );
        },
      ),
    );
  }
}
