import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:image/image.dart' as img;
import 'package:maittx/models/song.dart';
import 'package:maittx/services/song/cover_index_service.dart';
import 'package:maittx/services/song/cover_vector_store.dart';
import 'package:maittx/services/song/photo_song_ocr_matcher.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// 拍照搜歌结果命中来源。
enum PhotoMatchSource {
  both,
  cover,
  ocr,
}

/// 融合后的单条拍照搜歌候选结果。
class PhotoSongSearchCandidate {
  final Song song;

  /// 融合综合置信度，范围 [0.0, 1.0]。
  final double combinedScore;

  /// 封面视觉余弦相似度（未命中时为 null）。
  final double? coverSimilarity;

  /// OCR 模糊匹配得分（未命中时为 null）。
  final double? ocrScore;

  /// OCR 命中的具体文本。
  final String? ocrMatchedText;

  /// 命中来源类型。
  final PhotoMatchSource source;

  /// 是否同时命中了 BPM。
  final bool bpmMatched;

  const PhotoSongSearchCandidate({
    required this.song,
    required this.combinedScore,
    this.coverSimilarity,
    this.ocrScore,
    this.ocrMatchedText,
    required this.source,
    this.bpmMatched = false,
  });
}

/// 拍照搜歌完整返回结果。
class PhotoSongSearchResult {
  final List<PhotoSongSearchCandidate> candidates;
  final List<String> ocrLines;
  final int? detectedBpm;
  final String suggestedQuery;
  final bool usedCoverSearch;
  final Duration elapsed;

  const PhotoSongSearchResult({
    required this.candidates,
    required this.ocrLines,
    required this.detectedBpm,
    required this.suggestedQuery,
    required this.usedCoverSearch,
    required this.elapsed,
  });
}

/// 拍照搜歌双路融合服务（ML Kit 离线日文 OCR + MobileNetV3-Large 封面视觉向量检索）。
class PhotoSongSearchService {
  PhotoSongSearchService._();
  static final PhotoSongSearchService instance = PhotoSongSearchService._();

  static const MethodChannel _iosVisionChannel =
      MethodChannel('yunanexus.maittx/ios_vision_ocr');

  TextRecognizer? _textRecognizer;

  TextRecognizer _getTextRecognizer() {
    _textRecognizer ??= TextRecognizer(script: TextRecognitionScript.japanese);
    return _textRecognizer!;
  }

  /// 对单张查询图执行双路融合搜歌。
  ///
  /// 若提供了独立的 [coverImageFile]（例如从双区取景框上半部精确裁出的纯曲绘），
  /// 封面视觉路将优先使用该纯净曲绘，彻底消除选曲卡片边框与文字栏干扰。
  Future<PhotoSongSearchResult> searchByImage({
    required File imageFile,
    File? coverImageFile,
    required List<Song> songs,
    Map<String, List<String>> customAliasesBySongId = const {},
    bool enableCoverSearch = true,
    int maxResults = 10,
  }) async {
    final stopwatch = Stopwatch()..start();

    // 并行执行 OCR 路（整张卡片）与封面视觉路（纯净曲绘）
    final ocrFuture = _runOcrPath(
      imageFile: imageFile,
      songs: songs,
      customAliasesBySongId: customAliasesBySongId,
    );

    final coverFuture = enableCoverSearch
        ? _runCoverPath(coverImageFile ?? imageFile)
        : Future<List<CoverVectorMatch>>.value(const []);

    final results = await Future.wait<Object>([ocrFuture, coverFuture]);
    final ocrOutcome = results[0] as OcrSearchOutcome;
    final coverMatches = results[1] as List<CoverVectorMatch>;

    final fused = fuseResults(
      songs: songs,
      ocrOutcome: ocrOutcome,
      coverMatches: coverMatches,
      maxResults: maxResults,
    );

    stopwatch.stop();
    debugPrint(
      '拍照搜歌完成: 耗时=${stopwatch.elapsedMilliseconds}ms, '
      'OCR行=${ocrOutcome.cleanedLines.length}, '
      '封面命中=${coverMatches.length}, 融合结果=${fused.length}',
    );

    return PhotoSongSearchResult(
      candidates: fused,
      ocrLines: ocrOutcome.cleanedLines,
      detectedBpm: ocrOutcome.detectedBpm,
      suggestedQuery: ocrOutcome.suggestedQuery,
      usedCoverSearch: enableCoverSearch && coverMatches.isNotEmpty,
      elapsed: stopwatch.elapsed,
    );
  }

  /// 当用户手动修改识别出的文字时，快速重新按文本模糊匹配。
  List<PhotoSongSearchCandidate> rematchByEditedText({
    required String text,
    required List<Song> songs,
    Map<String, List<String>> customAliasesBySongId = const {},
    int maxResults = 10,
  }) {
    final lines = text
        .split(RegExp(r'[\r\n]+'))
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .map((line) => OcrTextLine(text: line))
        .toList(growable: false);

    final outcome = PhotoSongOcrMatcher.matchSongs(
      lines: lines,
      songs: songs,
      customAliasesBySongId: customAliasesBySongId,
      maxResults: maxResults,
    );

    return fuseResults(
      songs: songs,
      ocrOutcome: outcome,
      coverMatches: const [],
      maxResults: maxResults,
    );
  }

  Future<OcrSearchOutcome> _runOcrPath({
    required File imageFile,
    required List<Song> songs,
    required Map<String, List<String>> customAliasesBySongId,
  }) async {
    if (Platform.isIOS) {
      final iosOutcome = await _runIosVisionOcr(
        imageFile: imageFile,
        songs: songs,
        customAliasesBySongId: customAliasesBySongId,
      );
      if (iosOutcome != null) {
        return iosOutcome;
      }
      debugPrint('iOS Vision OCR 不可用，尝试回退到 ML Kit');
    }

    try {
      final imageSize = await _readImageSize(imageFile);
      final inputImage = InputImage.fromFilePath(imageFile.path);
      final recognized = await _getTextRecognizer().processImage(inputImage);

      final List<OcrTextLine> lines = [];
      for (final block in recognized.blocks) {
        for (final line in block.lines) {
          lines.add(
            OcrTextLine(
              text: line.text,
              boundingBox: line.boundingBox,
              imageSize: imageSize,
            ),
          );
        }
      }

      return PhotoSongOcrMatcher.matchSongs(
        lines: lines,
        songs: songs,
        customAliasesBySongId: customAliasesBySongId,
        maxResults: 20,
      );
    } catch (e) {
      debugPrint('OCR 识别失败（将仅依赖封面视觉检索）: $e');
      return const OcrSearchOutcome(
        candidates: [],
        cleanedLines: [],
        detectedBpm: null,
        suggestedQuery: '',
      );
    }
  }

  Future<OcrSearchOutcome?> _runIosVisionOcr({
    required File imageFile,
    required List<Song> songs,
    required Map<String, List<String>> customAliasesBySongId,
  }) async {
    try {
      final response = await _iosVisionChannel.invokeMethod<Map<Object?, Object?>>(
        'recognizeText',
        {'path': imageFile.path},
      );
      if (response == null) return null;

      final width = (response['width'] as num?)?.toDouble() ?? 0.0;
      final height = (response['height'] as num?)?.toDouble() ?? 0.0;
      final ui.Size? imageSize =
          (width > 0 && height > 0) ? ui.Size(width, height) : null;

      final rawLines = response['lines'];
      final List<OcrTextLine> lines = [];
      if (rawLines is List) {
        for (final item in rawLines) {
          if (item is! Map) continue;
          final text = item['text']?.toString().trim() ?? '';
          if (text.isEmpty) continue;

          ui.Rect? box;
          if (imageSize != null) {
            final left = (item['left'] as num?)?.toDouble();
            final top = (item['top'] as num?)?.toDouble();
            final w = (item['width'] as num?)?.toDouble();
            final h = (item['height'] as num?)?.toDouble();
            if (left != null && top != null && w != null && h != null) {
              box = ui.Rect.fromLTWH(
                left * imageSize.width,
                top * imageSize.height,
                w * imageSize.width,
                h * imageSize.height,
              );
            }
          }

          lines.add(
            OcrTextLine(
              text: text,
              boundingBox: box,
              imageSize: imageSize,
            ),
          );
        }
      }

      return PhotoSongOcrMatcher.matchSongs(
        lines: lines,
        songs: songs,
        customAliasesBySongId: customAliasesBySongId,
        maxResults: 20,
      );
    } catch (e) {
      debugPrint('iOS Vision OCR 调用失败: $e');
      return null;
    }
  }

  Future<List<CoverVectorMatch>> _runCoverPath(File imageFile) async {
    try {
      return await CoverIndexService.instance.searchByImageFile(
        imageFile,
        topK: 20,
        minSimilarity: 0.22,
      );
    } catch (e) {
      debugPrint('封面视觉检索失败（将回退到 OCR 结果）: $e');
      return const [];
    }
  }

  Future<ui.Size?> _readImageSize(File file) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      final bytes = await file.readAsBytes();
      codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      image = frame.image;
      return ui.Size(image.width.toDouble(), image.height.toDouble());
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  /// 判断实时扫一扫模式下，单帧结果是否达到“自动锁定并弹出结果”的高置信度阈值。
  static bool isHighConfidenceAutoMatch(PhotoSongSearchCandidate candidate) {
    switch (candidate.source) {
      case PhotoMatchSource.both:
        return candidate.combinedScore >= 0.72;
      case PhotoMatchSource.ocr:
        return candidate.combinedScore >= 0.80;
      case PhotoMatchSource.cover:
        return candidate.combinedScore >= 0.74;
    }
  }

  /// 一次性在后台 Isolate 中对相机抓拍原图做解码、方向校正，并同时裁出：
  /// 1. 选曲卡片图（给 OCR 识别歌名/曲师/BPM）；
  /// 2. 上半部 1:1 纯曲绘（给封面视觉模型）。
  /// 相比两次独立裁剪，只需解码旋转原图一次，耗时直接减半。
  Future<({File? cardFile, File? coverFile})> cropScanCardAndCover({
    required File sourceFile,
    required ui.Rect cardNormalizedRect,
    required ui.Rect coverNormalizedRect,
    int cardMaxSide = 960,
    int coverMaxSide = 512,
  }) async {
    try {
      final bytes = await sourceFile.readAsBytes();
      final result = await compute(
        _cropDualRegionsInIsolate,
        _DualCropIsolateArgs(
          bytes: bytes,
          cardLeft: cardNormalizedRect.left,
          cardTop: cardNormalizedRect.top,
          cardWidth: cardNormalizedRect.width,
          cardHeight: cardNormalizedRect.height,
          cardMaxSide: cardMaxSide,
          coverLeft: coverNormalizedRect.left,
          coverTop: coverNormalizedRect.top,
          coverWidth: coverNormalizedRect.width,
          coverHeight: coverNormalizedRect.height,
          coverMaxSide: coverMaxSide,
        ),
      );
      if (result == null) {
        return (cardFile: null, coverFile: null);
      }

      final tempDir = await getTemporaryDirectory();
      final ts = DateTime.now().millisecondsSinceEpoch;
      File? cardFile;
      File? coverFile;

      if (result.cardJpg != null) {
        cardFile = File(p.join(tempDir.path, 'scan_card_$ts.jpg'));
        await cardFile.writeAsBytes(result.cardJpg!);
      }
      if (result.coverJpg != null) {
        coverFile = File(p.join(tempDir.path, 'scan_cover_$ts.jpg'));
        await coverFile.writeAsBytes(result.coverJpg!);
      }
      return (cardFile: cardFile, coverFile: coverFile);
    } catch (e) {
      debugPrint('双区裁剪扫码帧失败: $e');
      return (cardFile: null, coverFile: null);
    }
  }

  /// 将屏幕上的归一化取景框坐标，按相机预览的居中铺满缩放比例，
  /// 精确反算为原始竖拍照片上的归一化裁剪坐标，避免 20:9 屏幕与 4:3 照片比例错位。
  static ui.Rect mapScreenRectToPhotoRect({
    required ui.Rect screenNormalizedRect,
    required ui.Size screenSize,
    required ui.Size? cameraPreviewSize,
  }) {
    if (cameraPreviewSize == null ||
        screenSize.width <= 0 ||
        screenSize.height <= 0 ||
        cameraPreviewSize.width <= 0 ||
        cameraPreviewSize.height <= 0) {
      return screenNormalizedRect;
    }

    // CameraPreview 在竖屏下短边为宽、长边为高
    final photoShort = math.min(cameraPreviewSize.width, cameraPreviewSize.height);
    final photoLong = math.max(cameraPreviewSize.width, cameraPreviewSize.height);
    final photoAspect =
        screenSize.height >= screenSize.width ? photoShort / photoLong : photoLong / photoShort;
    final screenAspect = screenSize.width / screenSize.height;

    if (photoAspect > screenAspect) {
      // 照片比屏幕更宽（常见 4:3 照片铺满 20:9 手机屏）：左右被裁掉
      final visibleW = (screenAspect / photoAspect).clamp(0.05, 1.0);
      final offsetX = (1.0 - visibleW) / 2.0;
      return ui.Rect.fromLTWH(
        (offsetX + screenNormalizedRect.left * visibleW).clamp(0.0, 1.0),
        screenNormalizedRect.top.clamp(0.0, 1.0),
        (screenNormalizedRect.width * visibleW).clamp(0.01, 1.0),
        screenNormalizedRect.height.clamp(0.01, 1.0),
      );
    } else if (photoAspect < screenAspect) {
      // 照片比屏幕更窄：上下被裁掉
      final visibleH = (photoAspect / screenAspect).clamp(0.05, 1.0);
      final offsetY = (1.0 - visibleH) / 2.0;
      return ui.Rect.fromLTWH(
        screenNormalizedRect.left.clamp(0.0, 1.0),
        (offsetY + screenNormalizedRect.top * visibleH).clamp(0.0, 1.0),
        screenNormalizedRect.width.clamp(0.01, 1.0),
        (screenNormalizedRect.height * visibleH).clamp(0.01, 1.0),
      );
    }
    return screenNormalizedRect;
  }

  /// 将封面余弦相似度平滑映射到 [0.0, 1.0]，兼顾拍屏摩尔纹/泛白场景（真实匹配通常在 0.35~0.75）。
  static double normalizeCoverSimilarity(double similarity) {
    return ((similarity - 0.22) / 0.52).clamp(0.0, 1.0);
  }

  /// 纯 Dart 双路结果融合排序（便于单元测试验证）。
  static List<PhotoSongSearchCandidate> fuseResults({
    required List<Song> songs,
    required OcrSearchOutcome ocrOutcome,
    required List<CoverVectorMatch> coverMatches,
    int maxResults = 10,
  }) {
    final ocrBySongId = <String, OcrMatchCandidate>{
      for (final c in ocrOutcome.candidates) c.song.id: c,
    };

    final coverByUrl = <String, double>{
      for (final m in coverMatches) m.imageUrl: m.similarity,
    };

    final List<PhotoSongSearchCandidate> fused = [];

    for (final song in songs) {
      final ocr = ocrBySongId[song.id];
      final coverSim = coverByUrl[song.imageUrl.trim()];
      if (ocr == null && coverSim == null) continue;

      final coverNorm =
          coverSim != null ? normalizeCoverSimilarity(coverSim) : null;
      final bool hasStrongCover = coverSim != null && coverSim >= 0.45;
      final bool isTitleOrAliasOcr =
          ocr != null &&
          (ocr.matchedField == 'title' || ocr.matchedField == 'alias');
      final bool bpmMatched = ocr?.bpmMatched ??
          (ocrOutcome.detectedBpm != null &&
              _matchesBpm(song.bpm, ocrOutcome.detectedBpm!));

      double combined;
      PhotoMatchSource source;

      if (isTitleOrAliasOcr && hasStrongCover && coverNorm != null) {
        // 真正的双路命中：歌名/别名命中 + 封面达到有效相似度阈值
        combined = (ocr.score * 0.58 + coverNorm * 0.42 + 0.12).clamp(0.0, 1.0);
        source = PhotoMatchSource.both;
      } else if (isTitleOrAliasOcr) {
        // 歌名/别名精准命中本身已是强证据，不再强行乘 0.90 压低；
        // 若同时有曲师或 BPM 确认，直接给足高置信度。
        double score = ocr.score * 0.94;
        if (ocr.artistConfirmed) score += 0.04;
        if (bpmMatched) score += 0.04;
        if (coverNorm != null && coverNorm > 0) {
          score += coverNorm * 0.04;
        }
        combined = score.clamp(0.0, 0.99);
        source = PhotoMatchSource.ocr;
      } else if (coverNorm != null && coverNorm > 0) {
        // 仅封面命中（或封面 + 仅曲师名命中）：
        // 曲师名在舞萌里对应大量同曲师歌曲，只做轻度辅助加分，不升级为“双命中”。
        double score = coverNorm * 0.84;
        if (ocr != null && ocr.matchedField == 'artist') {
          score += (ocr.score * 0.08).clamp(0.0, 0.06);
        }
        if (bpmMatched) {
          score += 0.07;
        }
        combined = score.clamp(0.0, 0.92);
        source = PhotoMatchSource.cover;
      } else if (ocr != null) {
        // 仅曲师名命中（无有效封面匹配）：
        // 注意 ocr.score 在 PhotoSongOcrMatcher 中已乘过 0.72 权重，此处不再二次打折。
        // 若同时精准命中 BPM（例如特殊符号歌名「∀」无法 OCR，但「曲师 + BPM」高度唯一定位），
        // 给予显著加成以确保排在噪点封面之前。
        double score = ocr.score;
        if (bpmMatched) {
          score = (score + 0.16).clamp(0.0, 0.90);
        }
        combined = score.clamp(0.0, 0.90);
        source = PhotoMatchSource.ocr;
      } else {
        continue;
      }

      final minCombined = ocrOutcome.candidates.isEmpty ? 0.12 : 0.20;
      if (combined < minCombined) continue;

      fused.add(
        PhotoSongSearchCandidate(
          song: song,
          combinedScore: combined,
          coverSimilarity: coverSim,
          ocrScore: ocr?.score,
          ocrMatchedText: ocr?.matchedText,
          source: source,
          bpmMatched: bpmMatched,
        ),
      );
    }

    fused.sort((a, b) => b.combinedScore.compareTo(a.combinedScore));
    if (fused.length > maxResults) {
      return fused.sublist(0, maxResults);
    }
    return fused;
  }

  static bool _matchesBpm(String? songBpm, int targetBpm) {
    if (songBpm == null || songBpm.trim().isEmpty) return false;
    final direct = int.tryParse(songBpm.trim());
    if (direct != null) return (direct - targetBpm).abs() <= 1;
    for (final m in RegExp(r'\d+').allMatches(songBpm)) {
      final v = int.tryParse(m.group(0)!);
      if (v != null && (v - targetBpm).abs() <= 1) return true;
    }
    return false;
  }

  Future<void> dispose() async {
    await _textRecognizer?.close();
    _textRecognizer = null;
  }
}

class _DualCropIsolateArgs {
  final Uint8List bytes;
  final double cardLeft;
  final double cardTop;
  final double cardWidth;
  final double cardHeight;
  final int cardMaxSide;
  final double coverLeft;
  final double coverTop;
  final double coverWidth;
  final double coverHeight;
  final int coverMaxSide;

  const _DualCropIsolateArgs({
    required this.bytes,
    required this.cardLeft,
    required this.cardTop,
    required this.cardWidth,
    required this.cardHeight,
    required this.cardMaxSide,
    required this.coverLeft,
    required this.coverTop,
    required this.coverWidth,
    required this.coverHeight,
    required this.coverMaxSide,
  });
}

class _DualCropIsolateResult {
  final Uint8List? cardJpg;
  final Uint8List? coverJpg;

  const _DualCropIsolateResult({
    this.cardJpg,
    this.coverJpg,
  });
}

Uint8List _cropSingleRegion(
  img.Image oriented,
  double normLeft,
  double normTop,
  double normWidth,
  double normHeight,
  int maxSide,
  int quality,
) {
  final w = oriented.width;
  final h = oriented.height;
  final left = (w * normLeft).round().clamp(0, w - 1);
  final top = (h * normTop).round().clamp(0, h - 1);
  final cropW = (w * normWidth).round().clamp(1, w - left);
  final cropH = (h * normHeight).round().clamp(1, h - top);

  img.Image cropped = img.copyCrop(
    oriented,
    x: left,
    y: top,
    width: cropW,
    height: cropH,
  );

  final longest = math.max(cropped.width, cropped.height);
  if (longest > maxSide) {
    final scale = maxSide / longest;
    cropped = img.copyResize(
      cropped,
      width: (cropped.width * scale).round(),
      height: (cropped.height * scale).round(),
      interpolation: img.Interpolation.linear,
    );
  }

  return Uint8List.fromList(img.encodeJpg(cropped, quality: quality));
}

_DualCropIsolateResult? _cropDualRegionsInIsolate(_DualCropIsolateArgs args) {
  final rawDecoded = img.decodeImage(args.bytes);
  if (rawDecoded == null) return null;

  final oriented = img.bakeOrientation(rawDecoded);
  if (oriented.width <= 0 || oriented.height <= 0) return null;

  final cardJpg = _cropSingleRegion(
    oriented,
    args.cardLeft,
    args.cardTop,
    args.cardWidth,
    args.cardHeight,
    args.cardMaxSide,
    86,
  );
  final coverJpg = _cropSingleRegion(
    oriented,
    args.coverLeft,
    args.coverTop,
    args.coverWidth,
    args.coverHeight,
    args.coverMaxSide,
    88,
  );

  return _DualCropIsolateResult(cardJpg: cardJpg, coverJpg: coverJpg);
}
