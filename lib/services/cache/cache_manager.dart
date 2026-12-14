import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'dart:async';
import 'dart:io';
import 'package:flutter/painting.dart';
import 'package:maittx/models/song.dart';
import 'dart:math';
import 'package:flutter/foundation.dart';

import 'package:path_provider/path_provider.dart';
import 'package:file/local.dart';
import 'package:path/path.dart' as p;
import 'package:file/file.dart' as f;

class PersistentCacheInfoRepository extends CacheObjectProvider {
  PersistentCacheInfoRepository({required String databaseName})
    : _legacyRepository = JsonCacheInfoRepository(databaseName: databaseName),
      super(databaseName: databaseName);

  final JsonCacheInfoRepository _legacyRepository;
  Future<void>? _migration;

  @override
  Future<bool> open() async {
    final opened = await super.open();
    _migration ??= _migrateLegacyRepository();
    await _migration;
    return opened;
  }

  Future<void> _migrateLegacyRepository() async {
    try {
      await migrateFrom(_legacyRepository);
    } catch (error, stackTrace) {
      debugPrint('迁移缓存索引到 SQLite 失败: $error');
      debugPrintStack(stackTrace: stackTrace);
    }
  }

  @override
  Future<List<CacheObject>> getObjectsOverCapacity(int capacity) async {
    return const [];
  }

  @override
  Future<List<CacheObject>> getOldObjects(Duration maxAge) async {
    return const [];
  }
}

// 自定义的、使用持久化存储的文件系统
class PermanentCacheFileSystem implements FileSystem {
  final String _cacheKey;
  f.Directory? _directory;

  PermanentCacheFileSystem(this._cacheKey);

  @override
  Future<f.File> createFile(String name) async {
    final baseDir = await getDirectory();
    return baseDir.childFile(name);
  }

  Future<f.Directory> getDirectory() async {
    if (_directory == null) {
      final ioBaseDir = await getApplicationSupportDirectory();
      final path = p.join(ioBaseDir.path, _cacheKey);
      const fs = LocalFileSystem();
      _directory = fs.directory(path);
    }
    // 如果目录不存在，则创建它
    if (!await _directory!.exists()) {
      await _directory!.create(recursive: true);
    }
    return _directory!;
  }
}

// 缓存结果类，包含成功和失败的歌曲
class CacheResult {
  final int total; // 总数
  final int skipped; // 已缓存跳过的数量
  final int succeeded; // 成功数量
  final List<Song> failed; // 失败的歌曲列表

  CacheResult({
    required this.total,
    required this.skipped,
    required this.succeeded,
    required this.failed,
  });
}

// CustomSharedCacheManager 类已不再需要，将被删除

class CustomCacheManager {
  static const key = 'songCoverCache';
  static const musicKey = 'musicCache';

  // 标准缓存管理器 - 用于主动缓存策略
  static final CacheManager instance = CacheManager(
    Config(
      key,
      stalePeriod: const Duration(days: 365), // 延长过期时间
      maxNrOfCacheObjects: 2000,
      repo: PersistentCacheInfoRepository(databaseName: key),
      fileService: HttpFileService(),
      fileSystem: PermanentCacheFileSystem(key), // 使用自定义的持久化文件系统
    ),
  );

  // 音乐缓存管理器
  static final CacheManager musicInstance = CacheManager(
    Config(
      musicKey,
      stalePeriod: const Duration(days: 365),
      maxNrOfCacheObjects: 500,
      repo: PersistentCacheInfoRepository(databaseName: musicKey),
      fileService: HttpFileService(),
      fileSystem: PermanentCacheFileSystem(musicKey),
    ),
  );

  // 懒加载缓存管理器 - 直接使用主实例，避免多实例冲突
  static final CacheManager lazyInstance = instance;

  // 清除所有缓存
  static Future<void> clearCache() async {
    await instance.emptyCache();
    await musicInstance.emptyCache();
  }

  static Future<void> clearMusicCache() async {
    await musicInstance.emptyCache();
  }

  static Future<f.File> getMusicFile(String url) async {
    return musicInstance.getSingleFile(url);
  }

  /// 查询音乐缓存文件（不触发下载），未缓存返回 null
  static Future<File?> getCachedMusicFile(String url) async {
    if (url.isEmpty) return null;
    final fileInfo = await musicInstance.getFileFromCache(url);
    if (fileInfo == null) return null;
    final file = fileInfo.file;
    if (await file.exists()) return file;
    return null;
  }

  // 预缓存控制器，用于取消缓存操作
  static CacheController? _cacheController;

  // 取消当前的缓存操作
  static void cancelCaching() {
    _cacheController?.cancel();
    _cacheController = null;
  }

  // 检查是否正在缓存
  static bool get isCaching => _cacheController != null;

  // 检查URL是否已缓存
  static Future<bool> isImageCached(String url) async {
    try {
      final fileInfo = await instance.getFileFromCache(url);
      return fileInfo != null; // 如果文件信息不为null，表示已缓存
    } catch (e) {
      return false; // 发生错误，视为未缓存
    }
  }

  static Future<File?> getCachedImageFile(String url) async {
    if (url.isEmpty) return null;
    final fileInfo = await instance.getFileFromCache(url);
    if (fileInfo == null) return null;
    final file = fileInfo.file;
    if (await file.exists()) {
      return file;
    }
    return null;
  }

  static Future<ImageProvider> getCoverImageProvider(String url) async {
    final localFile = await getCachedImageFile(url);
    if (localFile != null) {
      return FileImage(localFile);
    }
    return CachedNetworkImageProvider(url, cacheManager: instance);
  }

  // 预缓存所有歌曲封面 - 支持多线程和失败重试，跳过已缓存的图片
  static Future<CacheResult> precacheSongCovers(
    List<Song> songs, {
    required Function(int current, int total, int skipped, int failed)
    onProgress,
    required Function(CacheResult result) onComplete,
    required Function(String error) onError,
    int concurrentTasks = 5, // 并发任务数，默认5个
    int maxRetries = 3, // 最大重试次数，默认3次
    bool skipCached = true, // 是否跳过已缓存的图片
  }) async {
    // 如果已经有缓存任务在进行，先取消它
    cancelCaching();

    // 创建新的缓存控制器
    final controller = CacheController();
    _cacheController = controller;

    final int total = songs.length;
    int completed = 0;
    int skipped = 0;
    int succeeded = 0;
    List<Song> failedSongs = [];

    // 创建一个进度更新的计时器，减少UI更新频率
    Timer? progressTimer;

    try {
      progressTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (!controller.isCancelled) {
          onProgress(completed, total, skipped, failedSongs.length);
        }
      });

      // 使用 Future.wait 并发执行多个任务
      final chunks = _chunkList(songs, concurrentTasks);

      for (final chunk in chunks) {
        // 如果已取消，中断循环
        if (controller.isCancelled) break;

        // 并发处理每个分块中的歌曲
        await Future.wait(
          chunk.map((song) async {
            // 如果已取消，不处理此歌曲
            if (controller.isCancelled) return;

            if (song.imageUrl.isEmpty) {
              completed++;
              return;
            }

            // 检查图片是否已缓存
            if (skipCached) {
              bool isCached = await isImageCached(song.imageUrl);
              if (isCached) {
                completed++;
                skipped++;
                return;
              }
            }

            // 尝试缓存，最多重试maxRetries次
            bool success = false;
            int attempts = 0;

            while (!success &&
                attempts < maxRetries &&
                !controller.isCancelled) {
              attempts++;
              try {
                // 添加随机延迟，避免同时请求过多
                if (attempts > 1) {
                  final delay = Random().nextInt(1000) + 500;
                  await Future.delayed(Duration(milliseconds: delay));
                  // 延迟后再次检查是否已取消
                  if (controller.isCancelled) return;
                }

                // 使用标准缓存管理器下载并缓存图片
                await instance.getSingleFile(song.imageUrl);
                success = true;
                succeeded++;
              } catch (e) {
                debugPrint(
                  '缓存歌曲封面失败 (尝试 $attempts/$maxRetries): ${song.id} - ${song.title}, 错误: $e',
                );

                // 如果已经到达最大重试次数，则计入失败
                if (attempts >= maxRetries) {
                  failedSongs.add(song);
                  debugPrint('放弃缓存歌曲: ${song.id} - ${song.title}，已达到最大重试次数');
                }
              }
            }

            // 无论成功还是失败，都计入已完成
            completed++;
          }),
        );
      }

      // 取消进度更新计时器
      progressTimer.cancel();

      // 创建缓存结果对象
      final result = CacheResult(
        total: total,
        skipped: skipped,
        succeeded: succeeded,
        failed: failedSongs,
      );

      // 如果没有取消，确保最后一次更新进度并调用完成回调
      if (!controller.isCancelled) {
        onProgress(completed, total, skipped, failedSongs.length);
        onComplete(result);
        debugPrint(
          '封面缓存完成，共 $total 首歌曲，已缓存跳过: $skipped，成功: $succeeded，失败: ${failedSongs.length}',
        );
      }

      return result;
    } catch (e) {
      // 只有在未取消的情况下才调用错误回调
      if (!controller.isCancelled) {
        onError('缓存过程中发生错误: $e');
        debugPrint('缓存过程中发生错误: $e');
      }

      // 返回当前状态的结果
      return CacheResult(
        total: total,
        skipped: skipped,
        succeeded: succeeded,
        failed: failedSongs,
      );
    } finally {
      // 确保计时器被取消
      if (progressTimer != null) {
        progressTimer.cancel();
      }

      // 如果这是当前的控制器，则清除它
      if (_cacheController == controller) {
        _cacheController = null;
      }
    }
  }

  // 辅助方法：将列表分成多个小块，用于并发处理
  static List<List<T>> _chunkList<T>(List<T> list, int chunkSize) {
    final List<List<T>> chunks = [];
    for (int i = 0; i < list.length; i += chunkSize) {
      final end = (i + chunkSize < list.length) ? i + chunkSize : list.length;
      chunks.add(list.sublist(i, end));
    }
    return chunks;
  }
}

// 缓存控制器类，用于控制缓存操作
class CacheController {
  bool _isCancelled = false;

  bool get isCancelled => _isCancelled;

  void cancel() {
    _isCancelled = true;
  }
}
