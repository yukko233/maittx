import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:maittx/models/song.dart';
import 'package:maittx/services/cache/cache_manager.dart';
import 'package:maittx/services/song/cover_vector_store.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

/// 封面缓存与向量索引覆盖情况。
class CoverIndexCoverage {
  final int totalUniqueCovers;
  final int cachedCovers;
  final int indexedCovers;

  const CoverIndexCoverage({
    required this.totalUniqueCovers,
    required this.cachedCovers,
    required this.indexedCovers,
  });

  int get missingCacheCount =>
      math.max(0, totalUniqueCovers - cachedCovers);
  int get missingIndexCount =>
      math.max(0, totalUniqueCovers - indexedCovers);

  /// 封面索引是否已覆盖绝大多数曲库（允许极少数无效封面 URL 失败）。
  bool get isReady =>
      totalUniqueCovers > 0 && indexedCovers >= (totalUniqueCovers * 0.95).floor();
}

enum CoverIndexBuildStage {
  cachingCovers,
  extractingFeatures,
  completed,
  cancelled,
}

class CoverIndexBuildProgress {
  final CoverIndexBuildStage stage;
  final int current;
  final int total;
  final int failed;
  final String message;

  const CoverIndexBuildProgress({
    required this.stage,
    required this.current,
    required this.total,
    this.failed = 0,
    required this.message,
  });

  double get ratio => total <= 0 ? 0.0 : (current / total).clamp(0.0, 1.0);
}

/// 端侧封面视觉特征提取与本地向量索引服务（MobileNetV3-Large TFLite）。
class CoverIndexService {
  CoverIndexService._();
  static final CoverIndexService instance = CoverIndexService._();

  static const String modelAssetPath =
      'assets/models/mobilenet_v3_large_embedder.tflite';
  // v2: 修正 MobileNetV3-Large 官方归一化参数 (mean=0, std=255 -> [0, 1])
  static const int _modelVersion = 2;
  static const String _indexFileName = 'cover_vector_index_v2.bin';

  final CoverVectorIndexStore _store =
      CoverVectorIndexStore(modelVersion: _modelVersion);

  Interpreter? _interpreter;
  int _inputHeight = 224;
  int _inputWidth = 224;
  int _outputDim = 1280;
  Float32List? _reusableInputBuffer;
  Float32List? _reusableOutputBuffer;
  bool _indexLoaded = false;
  bool _cancelRequested = false;

  Future<File> _getIndexFile() async {
    final dir = await getApplicationSupportDirectory();
    return File(p.join(dir.path, _indexFileName));
  }

  /// 确保已从磁盘加载本地向量索引。
  Future<void> ensureIndexLoaded() async {
    if (_indexLoaded) return;
    final file = await _getIndexFile();
    await _store.loadFromFile(file);
    _indexLoaded = true;
    debugPrint(
      '封面向量索引加载完成: ${_store.length} 条, 维度=${_store.embeddingDim}',
    );
  }

  /// 确保 TFLite 模型已初始化。
  Future<void> ensureModelLoaded() async {
    if (_interpreter != null) return;
    final threadCount = Platform.isIOS ? 2 : 4;
    final options = InterpreterOptions()..threads = threadCount;
    final interpreter = await Interpreter.fromAsset(
      modelAssetPath,
      options: options,
    );
    final inputShape = interpreter.getInputTensor(0).shape;
    final outputShape = interpreter.getOutputTensor(0).shape;

    if (inputShape.length >= 4) {
      _inputHeight = inputShape[1];
      _inputWidth = inputShape[2];
    }
    _outputDim = outputShape.fold<int>(1, (acc, v) => acc * v);
    _reusableInputBuffer = Float32List(_inputWidth * _inputHeight * 3);
    _reusableOutputBuffer = Float32List(_outputDim);
    _interpreter = interpreter;

    debugPrint(
      'MobileNetV3-Large 视觉模型已加载: input=$inputShape, output=$outputShape (dim=$_outputDim, threads=$threadCount)',
    );
  }

  void cancelBuild() {
    _cancelRequested = true;
    CustomCacheManager.cancelCaching();
  }

  /// 提取去重后的唯一封面 URL 列表。
  List<String> _uniqueCoverUrls(List<Song> songs) {
    final seen = <String>{};
    final urls = <String>[];
    for (final song in songs) {
      final url = song.imageUrl.trim();
      if (url.isNotEmpty && seen.add(url)) {
        urls.add(url);
      }
    }
    return urls;
  }

  /// 统计当前曲库的封面缓存与向量索引覆盖率（分批并发查询，全部已索引时零 I/O 秒返回）。
  Future<CoverIndexCoverage> inspectCoverage(List<Song> songs) async {
    await ensureIndexLoaded();
    final uniqueUrls = _uniqueCoverUrls(songs);
    int indexed = 0;
    final List<String> unindexedUrls = [];

    for (final url in uniqueUrls) {
      if (_store.containsUrl(url)) {
        indexed++;
      } else {
        unindexedUrls.add(url);
      }
    }

    int cached = indexed;
    if (unindexedUrls.isNotEmpty) {
      const int batchSize = 24;
      for (int i = 0; i < unindexedUrls.length; i += batchSize) {
        final end = math.min(i + batchSize, unindexedUrls.length);
        final batch = unindexedUrls.sublist(i, end);
        final results = await Future.wait<bool>(
          batch.map(CustomCacheManager.isImageCached),
        );
        for (final hit in results) {
          if (hit) cached++;
        }
      }
    }

    return CoverIndexCoverage(
      totalUniqueCovers: uniqueUrls.length,
      cachedCovers: cached,
      indexedCovers: indexed,
    );
  }

  /// 首次准备或增量更新：
  /// 1. 复用 CustomCacheManager.precacheSongCovers 补齐未缓存封面；
  /// 2. 对尚未建立特征向量的封面增量提取向量并断点落盘。
  Future<CoverIndexCoverage> prepareIndexForSongs(
    List<Song> songs, {
    required void Function(CoverIndexBuildProgress progress) onProgress,
  }) async {
    _cancelRequested = false;
    await ensureIndexLoaded();

    final uniqueUrls = _uniqueCoverUrls(songs);
    if (uniqueUrls.isEmpty) {
      return const CoverIndexCoverage(
        totalUniqueCovers: 0,
        cachedCovers: 0,
        indexedCovers: 0,
      );
    }

    // 阶段 1：找出既无索引也无本地缓存的歌曲，调用现有预缓存器补齐
    final List<Song> songsNeedingCache = [];
    final Set<String> queuedUrls = {};
    for (final song in songs) {
      final url = song.imageUrl.trim();
      if (url.isEmpty || _store.containsUrl(url) || !queuedUrls.add(url)) {
        continue;
      }
      if (!await CustomCacheManager.isImageCached(url)) {
        songsNeedingCache.add(song);
      }
    }

    if (songsNeedingCache.isNotEmpty && !_cancelRequested) {
      onProgress(
        CoverIndexBuildProgress(
          stage: CoverIndexBuildStage.cachingCovers,
          current: 0,
          total: songsNeedingCache.length,
          message: '正在缓存歌曲封面 (0/${songsNeedingCache.length})...',
        ),
      );

      final cacheCompleter = Completer<void>();
      unawaited(
        CustomCacheManager.precacheSongCovers(
          songsNeedingCache,
          concurrentTasks: 8,
          maxRetries: 2,
          onProgress: (current, total, skipped, failed) {
            if (_cancelRequested) return;
            onProgress(
              CoverIndexBuildProgress(
                stage: CoverIndexBuildStage.cachingCovers,
                current: current,
                total: total,
                failed: failed,
                message: '正在缓存歌曲封面 ($current/$total)...',
              ),
            );
          },
          onComplete: (_) {
            if (!cacheCompleter.isCompleted) cacheCompleter.complete();
          },
          onError: (err) {
            debugPrint('封面预缓存报错: $err');
            if (!cacheCompleter.isCompleted) cacheCompleter.complete();
          },
        ),
      );
      await cacheCompleter.future;
    }

    if (_cancelRequested) {
      onProgress(
        const CoverIndexBuildProgress(
          stage: CoverIndexBuildStage.cancelled,
          current: 0,
          total: 0,
          message: '已取消封面索引准备',
        ),
      );
      return inspectCoverage(songs);
    }

    // 阶段 2：对未建索引的唯一封面提取 MobileNetV3-Large 特征向量
    final missingIndexUrls =
        uniqueUrls.where((u) => !_store.containsUrl(u)).toList(growable: false);

    if (missingIndexUrls.isNotEmpty) {
      await ensureModelLoaded();
      final indexFile = await _getIndexFile();
      int processed = 0;
      int failed = 0;
      int unsavedCount = 0;

      onProgress(
        CoverIndexBuildProgress(
          stage: CoverIndexBuildStage.extractingFeatures,
          current: 0,
          total: missingIndexUrls.length,
          message: '正在提取封面视觉特征 (0/${missingIndexUrls.length})...',
        ),
      );

      for (final url in missingIndexUrls) {
        if (_cancelRequested) break;
        processed++;

        try {
          final file = await CustomCacheManager.getCachedImageFile(url);
          if (file != null) {
            final bytes = await file.readAsBytes();
            final vec = await _extractVectorFromEncodedImage(bytes);
            if (vec != null) {
              _store.putVector(url, vec);
              unsavedCount++;
            } else {
              failed++;
            }
          } else {
            failed++;
          }
        } catch (e) {
          failed++;
          debugPrint('提取封面特征失败 ($url): $e');
        }

        // 每 30 张断点落盘一次，防止中途中断丢失进度
        if (unsavedCount >= 30) {
          await _store.saveToFile(indexFile);
          unsavedCount = 0;
        }

        if (processed % 5 == 0 || processed == missingIndexUrls.length) {
          onProgress(
            CoverIndexBuildProgress(
              stage: CoverIndexBuildStage.extractingFeatures,
              current: processed,
              total: missingIndexUrls.length,
              failed: failed,
              message:
                  '正在提取封面视觉特征 ($processed/${missingIndexUrls.length})...',
            ),
          );
        }
        // 每处理一张让出事件循环，保持进度条与暂停按钮 60fps 丝滑响应
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }

      if (unsavedCount > 0) {
        await _store.saveToFile(indexFile);
      }
    }

    final coverage = await inspectCoverage(songs);
    onProgress(
      CoverIndexBuildProgress(
        stage: _cancelRequested
            ? CoverIndexBuildStage.cancelled
            : CoverIndexBuildStage.completed,
        current: coverage.indexedCovers,
        total: coverage.totalUniqueCovers,
        message: _cancelRequested
            ? '已暂停，已保存 ${coverage.indexedCovers} 张封面特征'
            : '封面特征库准备就绪（共 ${coverage.indexedCovers} 张）',
      ),
    );
    return coverage;
  }

  /// 对用户拍摄/裁剪后的图片执行多视角封面向量检索。
  ///
  /// 针对舞萌 DX 选曲卡片（上半部分是正方形曲绘、下半部分是歌名/曲师/BPM），
  /// 若用户框选的是竖长卡片（宽高比 < 0.80），会自动额外截取上半部分正方形封面区
  /// 参与检索，避免歌名条和卡片底框拉低视觉相似度。
  Future<List<CoverVectorMatch>> searchByImageFile(
    File imageFile, {
    int topK = 15,
    double minSimilarity = 0.28,
  }) async {
    await ensureIndexLoaded();
    if (_store.isEmpty) return const [];

    await ensureModelLoaded();
    final bytes = await imageFile.readAsBytes();
    final queries = await _extractMultiViewQueryVectors(bytes);
    if (queries.isEmpty) return const [];

    return _store.searchTopK(
      queries,
      topK: topK,
      minSimilarity: minSimilarity,
    );
  }

  Future<List<Float32List>> _extractMultiViewQueryVectors(
    Uint8List encodedBytes,
  ) async {
    final List<Float32List> vectors = [];

    // 视角 1：整图直接缩放（原生解码快速路径，适用于用户已精准对准 1:1 封面）
    final fullVec = await _extractVectorFromEncodedImage(encodedBytes);
    if (fullVec != null) {
      vectors.add(fullVec);
    }

    // 视角 2/3：将图像解码、去摩尔纹平滑、自动对比度拉伸、中心裁剪及张量归一化
    // 全部移入后台 Isolate 执行，避免阻塞主线程造成识别加载动画卡顿。
    try {
      final preparedInputs = await compute(
        _prepareQueryInputsInIsolate,
        _QueryPrepArgs(
          encodedBytes: encodedBytes,
          inputWidth: _inputWidth,
          inputHeight: _inputHeight,
        ),
      );
      for (final input in preparedInputs) {
        vectors.add(_runInferenceFromFloatInput(input));
      }
    } catch (e) {
      debugPrint('后台多视角封面增强失败（已回退整图特征）: $e');
    }

    return vectors;
  }

  /// 使用 Flutter 原生图像解码器直接缩放到 224x224 并推理（建库极速路径）。
  Future<Float32List?> _extractVectorFromEncodedImage(
    Uint8List encodedBytes,
  ) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      codec = await ui.instantiateImageCodec(
        encodedBytes,
        targetWidth: _inputWidth,
        targetHeight: _inputHeight,
      );
      final frame = await codec.getNextFrame();
      image = frame.image;
      final byteData = await image.toByteData(
        format: ui.ImageByteFormat.rawRgba,
      );
      if (byteData == null) return null;

      final rgba = byteData.buffer.asUint8List(
        byteData.offsetInBytes,
        byteData.lengthInBytes,
      );
      return _runInferenceFromRgba(rgba);
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  Float32List _runInferenceFromRgba(Uint8List rgba) {
    final pixelCount = _inputWidth * _inputHeight;
    final input = _reusableInputBuffer ??= Float32List(pixelCount * 3);
    int src = 0;
    int dst = 0;
    for (int i = 0; i < pixelCount; i++) {
      input[dst++] = rgba[src] / 255.0;
      input[dst++] = rgba[src + 1] / 255.0;
      input[dst++] = rgba[src + 2] / 255.0;
      src += 4;
    }
    return _runInferenceFromFloatInput(input);
  }

  Float32List _runInferenceFromFloatInput(Float32List input) {
    final interpreter = _interpreter;
    if (interpreter == null) {
      throw StateError('TFLite 模型尚未加载');
    }
    final expectedLen = _inputWidth * _inputHeight * 3;
    if (input.length != expectedLen) {
      throw StateError(
        'TFLite 输入张量长度不匹配: expected=$expectedLen, actual=${input.length}',
      );
    }
    final output = _reusableOutputBuffer ??= Float32List(_outputDim);
    interpreter.run(
      input.buffer.asUint8List(input.offsetInBytes, input.lengthInBytes),
      output.buffer.asUint8List(output.offsetInBytes, output.lengthInBytes),
    );
    return Float32List.fromList(output);
  }

  /// 清理本地向量索引文件（可供设置页或重建索引调用）。
  Future<void> clearIndex() async {
    _store.clear();
    final file = await _getIndexFile();
    if (await file.exists()) {
      await file.delete();
    }
  }
}

class _QueryPrepArgs {
  final Uint8List encodedBytes;
  final int inputWidth;
  final int inputHeight;

  const _QueryPrepArgs({
    required this.encodedBytes,
    required this.inputWidth,
    required this.inputHeight,
  });
}

List<Float32List> _prepareQueryInputsInIsolate(_QueryPrepArgs args) {
  final decoded = img.decodeImage(args.encodedBytes);
  if (decoded == null || decoded.width <= 0 || decoded.height <= 0) {
    return const [];
  }

  final List<Float32List> inputs = [];
  final aspect = decoded.width / decoded.height;

  if (aspect < 0.82) {
    // 舞萌选曲卡片特征：封面通常位于卡片上半部
    final side = (decoded.width * 0.90).round().clamp(32, decoded.width);
    final x = ((decoded.width - side) / 2).round();
    final maxTop = math.max(0, decoded.height - side);
    final topY1 = (decoded.height * 0.08).round().clamp(0, maxTop);
    final crop1 = img.copyCrop(
      decoded,
      x: x,
      y: topY1,
      width: side,
      height: side,
    );
    inputs.add(_imageToNormalizedFloat32(crop1, args.inputWidth, args.inputHeight));
    final enhanced = _enhanceScreenPhotoInIsolate(
      crop1,
      args.inputWidth,
      args.inputHeight,
    );
    inputs.add(_imageToNormalizedFloat32(enhanced, args.inputWidth, args.inputHeight));
  } else {
    // 1:1 曲绘或宽图：
    // 视角 2：去拍屏摩尔纹平滑 + 自动对比度拉伸（改善屏幕泛白/偏色/竖纹干扰）
    final enhanced = _enhanceScreenPhotoInIsolate(
      decoded,
      args.inputWidth,
      args.inputHeight,
    );
    inputs.add(_imageToNormalizedFloat32(enhanced, args.inputWidth, args.inputHeight));

    // 视角 3：中心 86% 正方形裁剪（去除四边轻微留白或卡片外框边缘）
    final minSide = math.min(decoded.width, decoded.height);
    final tightSide = (minSide * 0.86).round().clamp(32, minSide);
    final tightX = ((decoded.width - tightSide) / 2).round();
    final tightY = ((decoded.height - tightSide) / 2).round();
    final tightCrop = img.copyCrop(
      enhanced,
      x: tightX,
      y: tightY,
      width: tightSide,
      height: tightSide,
    );
    inputs.add(_imageToNormalizedFloat32(tightCrop, args.inputWidth, args.inputHeight));
  }

  return inputs;
}

/// 针对手机拍屏照片做轻度去摩尔纹（先小幅降采样平滑）与自动色阶对比度拉伸，
/// 使泛白/偏灰的拍屏曲绘更接近原始数字封面的分布。
img.Image _enhanceScreenPhotoInIsolate(
  img.Image source,
  int inputWidth,
  int inputHeight,
) {
  final resized = img.copyResize(
    source,
    width: inputWidth,
    height: inputHeight,
    interpolation: img.Interpolation.average,
  );
  final smoothed = img.gaussianBlur(resized, radius: 1);

  int minR = 255, maxR = 0;
  int minG = 255, maxG = 0;
  int minB = 255, maxB = 0;
  for (int y = 0; y < smoothed.height; y += 2) {
    for (int x = 0; x < smoothed.width; x += 2) {
      final p = smoothed.getPixel(x, y);
      final r = p.r.toInt();
      final g = p.g.toInt();
      final b = p.b.toInt();
      if (r < minR) minR = r;
      if (r > maxR) maxR = r;
      if (g < minG) minG = g;
      if (g > maxG) maxG = g;
      if (b < minB) minB = b;
      if (b > maxB) maxB = b;
    }
  }

  final spanR = math.max(24, maxR - minR);
  final spanG = math.max(24, maxG - minG);
  final spanB = math.max(24, maxB - minB);

  for (int y = 0; y < smoothed.height; y++) {
    for (int x = 0; x < smoothed.width; x++) {
      final p = smoothed.getPixel(x, y);
      final nr = (((p.r - minR) * 255.0) / spanR).round().clamp(0, 255);
      final ng = (((p.g - minG) * 255.0) / spanG).round().clamp(0, 255);
      final nb = (((p.b - minB) * 255.0) / spanB).round().clamp(0, 255);
      smoothed.setPixelRgb(x, y, nr, ng, nb);
    }
  }
  return smoothed;
}

Float32List _imageToNormalizedFloat32(
  img.Image source,
  int inputWidth,
  int inputHeight,
) {
  final resized = (source.width == inputWidth && source.height == inputHeight)
      ? source
      : img.copyResize(
          source,
          width: inputWidth,
          height: inputHeight,
          interpolation: img.Interpolation.linear,
        );
  final input = Float32List(inputWidth * inputHeight * 3);
  int idx = 0;
  for (int y = 0; y < inputHeight; y++) {
    for (int x = 0; x < inputWidth; x++) {
      final pixel = resized.getPixel(x, y);
      input[idx++] = pixel.r.toDouble() / 255.0;
      input[idx++] = pixel.g.toDouble() / 255.0;
      input[idx++] = pixel.b.toDouble() / 255.0;
    }
  }
  return input;
}
