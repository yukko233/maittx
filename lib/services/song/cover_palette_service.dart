import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:maittx/services/cache/cache_manager.dart';

/// 从歌曲封面提取的沉浸式播放器调色板。
@immutable
class CoverPalette {
  final Color backgroundTop;
  final Color backgroundMiddle;
  final Color backgroundBottom;
  final Color glowColor;
  final Color accentColor;
  final Color miniTint;

  const CoverPalette({
    required this.backgroundTop,
    required this.backgroundMiddle,
    required this.backgroundBottom,
    required this.glowColor,
    required this.accentColor,
    required this.miniTint,
  });

  static const CoverPalette fallback = CoverPalette(
    backgroundTop: Color(0xFF1D2436),
    backgroundMiddle: Color(0xFF131826),
    backgroundBottom: Color(0xFF0A0D14),
    glowColor: Color(0xFF4F7CFF),
    accentColor: Color(0xFF7FA6FF),
    miniTint: Color(0xFF3A66D6),
  );

  /// 根据基色生成高对比度深色沉浸调色板，确保白色前景文本与图标始终清晰。
  factory CoverPalette.fromSeed(Color seed, {Color? secondary}) {
    final hsl = HSLColor.fromColor(seed);
    final secondaryHsl = secondary != null
        ? HSLColor.fromColor(secondary)
        : HSLColor.fromAHSL(
            1.0,
            (hsl.hue + 28) % 360,
            (hsl.saturation * 0.85).clamp(0.25, 0.78),
            hsl.lightness,
          );

    final top = HSLColor.fromAHSL(
      1.0,
      hsl.hue,
      hsl.saturation.clamp(0.22, 0.62),
      0.20,
    ).toColor();

    final middle = HSLColor.fromAHSL(
      1.0,
      secondaryHsl.hue,
      secondaryHsl.saturation.clamp(0.18, 0.50),
      0.12,
    ).toColor();

    final bottom = HSLColor.fromAHSL(
      1.0,
      hsl.hue,
      hsl.saturation.clamp(0.14, 0.36),
      0.06,
    ).toColor();

    final glow = HSLColor.fromAHSL(
      1.0,
      hsl.hue,
      hsl.saturation.clamp(0.40, 0.85),
      0.52,
    ).toColor();

    final accent = HSLColor.fromAHSL(
      1.0,
      hsl.hue,
      hsl.saturation.clamp(0.45, 0.88),
      0.68,
    ).toColor();

    final miniTint = HSLColor.fromAHSL(
      1.0,
      hsl.hue,
      hsl.saturation.clamp(0.35, 0.72),
      0.46,
    ).toColor();

    return CoverPalette(
      backgroundTop: top,
      backgroundMiddle: middle,
      backgroundBottom: bottom,
      glowColor: glow,
      accentColor: accent,
      miniTint: miniTint,
    );
  }
}

/// 轻量封面取色服务：后台 Isolate 采样 + 内存 LRU 缓存。
class CoverPaletteService {
  CoverPaletteService._();

  static final CoverPaletteService instance = CoverPaletteService._();

  static const int _maxCacheEntries = 200;
  final Map<String, CoverPalette> _cache = <String, CoverPalette>{};
  final Map<String, Future<CoverPalette>> _inFlight =
      <String, Future<CoverPalette>>{};

  /// 同步查看缓存（未命中返回 null）。
  CoverPalette? peek(String imageUrl) => _cache[imageUrl];

  /// 异步提取指定封面 URL 的调色板（命中缓存立即返回）。
  Future<CoverPalette> getPalette(String imageUrl) {
    if (imageUrl.isEmpty || kIsWeb) {
      return Future<CoverPalette>.value(CoverPalette.fallback);
    }
    final cached = _cache[imageUrl];
    if (cached != null) {
      return Future<CoverPalette>.value(cached);
    }
    final existing = _inFlight[imageUrl];
    if (existing != null) {
      return existing;
    }

    final future = _computePalette(imageUrl).whenComplete(() {
      _inFlight.remove(imageUrl);
    });
    _inFlight[imageUrl] = future;
    return future;
  }

  Future<CoverPalette> _computePalette(String imageUrl) async {
    try {
      var file = await CustomCacheManager.getCachedImageFile(imageUrl);
      file ??= await CustomCacheManager.instance
          .getSingleFile(imageUrl)
          .timeout(const Duration(seconds: 4));

      final bytes = await file.readAsBytes();
      final extracted = await compute(_extractSeedColorsFromBytes, bytes);
      final palette = extracted == null
          ? CoverPalette.fallback
          : CoverPalette.fromSeed(
              Color(extracted.$1),
              secondary: extracted.$2 != null ? Color(extracted.$2!) : null,
            );
      _putCache(imageUrl, palette);
      return palette;
    } catch (e) {
      debugPrint('提取封面主色失败($imageUrl): $e');
      return CoverPalette.fallback;
    }
  }

  void _putCache(String key, CoverPalette value) {
    if (_cache.length >= _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = value;
  }
}

/// 在 Isolate 中解码并采样主色与次色（返回 ARGB int 元组）。
(int, int?)? _extractSeedColorsFromBytes(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;

  final resized = img.copyResize(
    decoded,
    width: 24,
    height: 24,
    interpolation: img.Interpolation.average,
  );

  // 12 个色相桶，累计加权 RGB
  final bucketWeight = List<double>.filled(12, 0);
  final bucketR = List<double>.filled(12, 0);
  final bucketG = List<double>.filled(12, 0);
  final bucketB = List<double>.filled(12, 0);

  double avgR = 0;
  double avgG = 0;
  double avgB = 0;
  int totalPixels = 0;

  for (int y = 0; y < resized.height; y++) {
    for (int x = 0; x < resized.width; x++) {
      final pixel = resized.getPixel(x, y);
      final r = pixel.r.toDouble();
      final g = pixel.g.toDouble();
      final b = pixel.b.toDouble();

      avgR += r;
      avgG += g;
      avgB += b;
      totalPixels++;

      final rf = r / 255.0;
      final gf = g / 255.0;
      final bf = b / 255.0;
      final maxC = math.max(rf, math.max(gf, bf));
      final minC = math.min(rf, math.min(gf, bf));
      final delta = maxC - minC;
      final lightness = (maxC + minC) / 2.0;

      // 跳过太暗、太亮或几乎无彩度的像素
      if (lightness < 0.12 || lightness > 0.90 || delta < 0.08) {
        continue;
      }

      final saturation = delta / (1.0 - (2.0 * lightness - 1.0).abs());
      double hue;
      if (maxC == rf) {
        hue = 60.0 * (((gf - bf) / delta) % 6.0);
      } else if (maxC == gf) {
        hue = 60.0 * (((bf - rf) / delta) + 2.0);
      } else {
        hue = 60.0 * (((rf - gf) / delta) + 4.0);
      }
      if (hue < 0) hue += 360.0;

      final bucket = (hue ~/ 30) % 12;
      final weight = (0.35 + saturation * 1.4) * (1.0 - (lightness - 0.5).abs());
      bucketWeight[bucket] += weight;
      bucketR[bucket] += r * weight;
      bucketG[bucket] += g * weight;
      bucketB[bucket] += b * weight;
    }
  }

  if (totalPixels == 0) return null;

  int primaryBucket = -1;
  int secondaryBucket = -1;
  for (int i = 0; i < 12; i++) {
    if (bucketWeight[i] <= 0) continue;
    if (primaryBucket == -1 || bucketWeight[i] > bucketWeight[primaryBucket]) {
      secondaryBucket = primaryBucket;
      primaryBucket = i;
    } else if (secondaryBucket == -1 ||
        bucketWeight[i] > bucketWeight[secondaryBucket]) {
      secondaryBucket = i;
    }
  }

  int packArgb(double r, double g, double b) {
    final ri = r.round().clamp(0, 255);
    final gi = g.round().clamp(0, 255);
    final bi = b.round().clamp(0, 255);
    return (0xFF << 24) | (ri << 16) | (gi << 8) | bi;
  }

  if (primaryBucket == -1) {
    return (
      packArgb(avgR / totalPixels, avgG / totalPixels, avgB / totalPixels),
      null,
    );
  }

  final w1 = bucketWeight[primaryBucket];
  final primary = packArgb(
    bucketR[primaryBucket] / w1,
    bucketG[primaryBucket] / w1,
    bucketB[primaryBucket] / w1,
  );

  int? secondary;
  if (secondaryBucket != -1 && bucketWeight[secondaryBucket] > 0) {
    final w2 = bucketWeight[secondaryBucket];
    secondary = packArgb(
      bucketR[secondaryBucket] / w2,
      bucketG[secondaryBucket] / w2,
      bucketB[secondaryBucket] / w2,
    );
  }

  return (primary, secondary);
}
