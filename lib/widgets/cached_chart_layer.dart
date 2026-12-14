import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Rasterizes a static chart layer at the display's native resolution.
/// RepaintBoundary caches a display list, but Impeller still encodes its
/// individual bars/paths on every animation frame. This reduces it to one image.
class CachedChartLayer extends StatefulWidget {
  final CustomPainter painter;

  const CachedChartLayer({super.key, required this.painter});

  @override
  State<CachedChartLayer> createState() => _CachedChartLayerState();
}

class _CachedChartLayerState extends State<CachedChartLayer> {
  ui.Image? _image;
  Size? _size;
  double? _pixelRatio;
  int _generation = 0;

  @override
  void didUpdateWidget(CachedChartLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.painter.runtimeType != oldWidget.painter.runtimeType ||
        widget.painter.shouldRepaint(oldWidget.painter)) {
      _invalidate();
    }
  }

  void _invalidate() {
    _generation++;
    _size = null;
    _image?.dispose();
    _image = null;
  }

  Future<void> _rasterize(Size size, double pixelRatio) async {
    final generation = ++_generation;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(pixelRatio);
    widget.painter.paint(canvas, size);
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(
        (size.width * pixelRatio).ceil(),
        (size.height * pixelRatio).ceil(),
      );
      if (!mounted || generation != _generation) {
        image.dispose();
        return;
      }
      setState(() {
        _image?.dispose();
        _image = image;
      });
    } catch (error) {
      // Keep the original painter if offscreen rendering is unavailable.
      debugPrint('谱面静态图层缓存失败: $error');
    } finally {
      picture.dispose();
    }
  }

  @override
  void dispose() {
    _invalidate();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (!size.isEmpty &&
            size.isFinite &&
            (size != _size || pixelRatio != _pixelRatio)) {
          _size = size;
          _pixelRatio = pixelRatio;
          _rasterize(size, pixelRatio);
        }
        return RepaintBoundary(
          child:
              _image == null
                  ? CustomPaint(painter: widget.painter, size: size)
                  : RawImage(
                    image: _image,
                    scale: pixelRatio,
                    fit: BoxFit.none,
                    alignment: Alignment.topLeft,
                    filterQuality: FilterQuality.none,
                  ),
        );
      },
    );
  }
}
