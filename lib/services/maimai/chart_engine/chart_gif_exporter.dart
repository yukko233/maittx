import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as gif_image;

/// GIF 导出清晰度与帧率预设。
enum ChartGifExportPreset {
  standard(label: '标准 20fps · 480p', fps: 20, maxWidth: 480),
  smooth(label: '流畅 24fps · 360p', fps: 24, maxWidth: 360),
  compact(label: '轻量 15fps · 320p', fps: 15, maxWidth: 320);

  final String label;
  final int fps;
  final double maxWidth;

  const ChartGifExportPreset({
    required this.label,
    required this.fps,
    required this.maxWidth,
  });

  double get frameDurationMs => 1000 / fps;
}

/// 可中途取消的导出令牌。
class ChartGifCancelToken {
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
  }
}

/// 导出中止异常（用于区分用户主动取消与真实错误）。
class ChartGifExportCancelled implements Exception {
  const ChartGifExportCancelled();
}

/// 一帧原始 RGBA 像素数据（跳过 PNG 编码与解码，大幅提速）。
class ChartRawRgbaFrame {
  final int width;
  final int height;
  final Uint8List rgbaBytes;

  const ChartRawRgbaFrame({
    required this.width,
    required this.height,
    required this.rgbaBytes,
  });
}

/// 后台 Isolate GIF 编码器：将原始 RGBA 帧序列量化编码为循环 GIF 字节流。
class ChartGifExporter {
  const ChartGifExporter._();

  /// 在后台 Isolate 中编码原始 RGBA 帧为 GIF，避免阻塞主 UI 线程。
  static Future<Uint8List> encodeFramesInBackground({
    required List<ChartRawRgbaFrame> frames,
    required double frameDurationMs,
    int samplingFactor = 10,
  }) async {
    if (frames.isEmpty) {
      throw StateError('没有可编码的 GIF 帧');
    }
    final payload = _GifEncodePayload(
      widths: [for (final f in frames) f.width],
      heights: [for (final f in frames) f.height],
      rgbaList: [for (final f in frames) f.rgbaBytes],
      durationCentiseconds: (frameDurationMs / 10).round().clamp(1, 600),
      samplingFactor: samplingFactor,
    );
    final bytes = await Isolate.run(() => _encodeSync(payload));
    if (bytes == null || bytes.isEmpty) {
      throw StateError('GIF 编码失败');
    }
    return bytes;
  }

  /// 同步编码入口（供后台 Isolate 与单元测试直接调用）。
  static Uint8List? encodeFramesSync({
    required List<ChartRawRgbaFrame> frames,
    required double frameDurationMs,
    int samplingFactor = 10,
  }) {
    if (frames.isEmpty) return null;
    final payload = _GifEncodePayload(
      widths: [for (final f in frames) f.width],
      heights: [for (final f in frames) f.height],
      rgbaList: [for (final f in frames) f.rgbaBytes],
      durationCentiseconds: (frameDurationMs / 10).round().clamp(1, 600),
      samplingFactor: samplingFactor,
    );
    return _encodeSync(payload);
  }

  static Uint8List? _encodeSync(_GifEncodePayload payload) {
    final encoder = gif_image.GifEncoder(
      repeat: 0,
      samplingFactor: payload.samplingFactor,
    );
    for (int i = 0; i < payload.rgbaList.length; i++) {
      final bytes = payload.rgbaList[i];
      final frame = gif_image.Image.fromBytes(
        width: payload.widths[i],
        height: payload.heights[i],
        bytes: bytes.buffer,
        bytesOffset: bytes.offsetInBytes,
        numChannels: 4,
        order: gif_image.ChannelOrder.rgba,
      );
      encoder.addFrame(frame, duration: payload.durationCentiseconds);
    }
    return encoder.finish();
  }
}

class _GifEncodePayload {
  final List<int> widths;
  final List<int> heights;
  final List<Uint8List> rgbaList;
  final int durationCentiseconds;
  final int samplingFactor;

  const _GifEncodePayload({
    required this.widths,
    required this.heights,
    required this.rgbaList,
    required this.durationCentiseconds,
    required this.samplingFactor,
  });
}
