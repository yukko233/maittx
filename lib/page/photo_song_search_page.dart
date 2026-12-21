import 'dart:async';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/page/song_detail_page.dart';
import 'package:maittx/services/song/cover_index_service.dart';
import 'package:maittx/services/song/photo_song_search_service.dart';
import 'package:maittx/widgets/cached_cover_image.dart';
import 'package:permission_handler/permission_handler.dart';

/// 拍照 / 识图搜歌页面：
/// - 进入页面直接启动全屏内置摄像头预览（不跳转系统相机）；
/// - 将舞萌选曲卡片或曲绘对准取景框后，点击快门按钮立即裁剪并执行封面向量 + OCR 双路识别；
/// - 支持相册选图、手电筒以及封面特征库一键缓存建库。
class PhotoSongSearchPage extends StatefulWidget {
  final List<Song> songs;
  final Map<String, List<String>> customAliasesBySongId;

  const PhotoSongSearchPage({
    super.key,
    required this.songs,
    this.customAliasesBySongId = const {},
  });

  @override
  State<PhotoSongSearchPage> createState() => _PhotoSongSearchPageState();
}

class _PhotoSongSearchPageState extends State<PhotoSongSearchPage>
    with WidgetsBindingObserver {
  final ImagePicker _imagePicker = ImagePicker();

  CameraController? _cameraController;
  bool _cameraInitializing = true;
  String? _cameraError;
  bool _torchOn = false;

  CoverIndexCoverage? _coverage;
  bool _isBuildingIndex = false;
  CoverIndexBuildProgress? _buildProgress;

  bool _isRecognizing = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadCoverage();
    _initCamera();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_isBuildingIndex) {
      CoverIndexService.instance.cancelBuild();
    }
    _cameraController?.dispose();
    super.dispose();
  }

  Future<void> _releaseCamera() async {
    final oldController = _cameraController;
    if (oldController == null) return;
    if (mounted) {
      setState(() {
        _cameraController = null;
        _torchOn = false;
      });
    } else {
      _cameraController = null;
      _torchOn = false;
    }
    try {
      await oldController.dispose();
    } catch (e) {
      debugPrint('释放相机失败: $e');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) {
      unawaited(_releaseCamera());
    } else if (state == AppLifecycleState.resumed) {
      if (mounted &&
          (ModalRoute.of(context)?.isCurrent ?? false) &&
          _cameraController == null &&
          !_cameraInitializing) {
        unawaited(_initCamera());
      }
    }
  }

  Future<void> _loadCoverage() async {
    try {
      final coverage =
          await CoverIndexService.instance.inspectCoverage(widget.songs);
      if (!mounted) return;
      setState(() => _coverage = coverage);
    } catch (e) {
      debugPrint('检查封面索引状态失败: $e');
    }
  }

  Future<void> _initCamera() async {
    if (!mounted) return;
    setState(() {
      _cameraInitializing = true;
      _cameraError = null;
    });

    try {
      final perm = await Permission.camera.request();
      if (!mounted) return;
      if (!perm.isGranted) {
        setState(() {
          _cameraInitializing = false;
          _cameraError = '未授予相机权限，无法启动拍照搜歌。您可在设置中开启权限，或点击左下角从相册选图。';
        });
        return;
      }

      final cameras = await availableCameras();
      if (!mounted) return;
      if (cameras.isEmpty) {
        setState(() {
          _cameraInitializing = false;
          _cameraError = '未检测到可用摄像头，请点击左下角从相册选图。';
        });
        return;
      }

      final backCamera = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );

      final controller = CameraController(
        backCamera,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: Platform.isIOS
            ? ImageFormatGroup.bgra8888
            : ImageFormatGroup.jpeg,
      );

      await controller.initialize();
      try {
        await controller.setFocusMode(FocusMode.auto);
        await controller.setFlashMode(FlashMode.off);
      } catch (_) {}

      if (!mounted) {
        await controller.dispose();
        return;
      }

      setState(() {
        _cameraController = controller;
        _cameraInitializing = false;
        _torchOn = false;
      });

      // 相机首帧就绪后后台预热视觉模型，缩短首次点击快门等待时间
      unawaited(
        CoverIndexService.instance.ensureModelLoaded().catchError((Object e) {
          debugPrint('后台预热封面视觉模型失败: $e');
        }),
      );
    } catch (e) {
      debugPrint('初始化相机失败: $e');
      if (!mounted) return;
      setState(() {
        _cameraInitializing = false;
        _cameraError = '相机初始化失败，请重试或点击左下角从相册选图。';
      });
    }
  }

  Future<void> _toggleTorch() async {
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;
    try {
      final next = !_torchOn;
      await controller.setFlashMode(next ? FlashMode.torch : FlashMode.off);
      if (!mounted) return;
      setState(() => _torchOn = next);
    } catch (e) {
      debugPrint('切换闪光灯失败: $e');
      Fluttertoast.showToast(msg: '当前设备不支持手电筒');
    }
  }

  /// 计算屏幕坐标系下的选曲卡片框与 1:1 纯曲绘内框（归一化到 [0, 1]）。
  (Rect cardScreenNorm, Rect coverScreenNorm) _computeScreenGuideNormRects(
    Size screenSize,
  ) {
    final w = screenSize.width;
    final h = screenSize.height;
    if (w <= 0 || h <= 0) {
      return (
        const Rect.fromLTWH(0.16, 0.18, 0.68, 0.48),
        const Rect.fromLTWH(0.19, 0.20, 0.62, 0.28),
      );
    }

    // 曲绘内框严格做成 1:1 真正方形（宽取屏幕宽的 62%）
    final coverSidePx = (w * 0.62).clamp(120.0, h * 0.42);
    final coverLeftPx = (w - coverSidePx) / 2.0;
    final coverTopPx = h * 0.19;

    // 外层选曲卡片框：在曲绘下方留出约 0.52 * coverSide 的空间覆盖难度/歌名/曲师/BPM
    final cardPadX = coverSidePx * 0.06;
    final cardTopPx = (coverTopPx - coverSidePx * 0.06).clamp(0.0, h);
    final cardHeightPx = (coverSidePx * 1.56).clamp(160.0, h - cardTopPx - 24);
    final cardLeftPx = (coverLeftPx - cardPadX).clamp(0.0, w);
    final cardWidthPx = (coverSidePx + cardPadX * 2).clamp(120.0, w - cardLeftPx);

    return (
      Rect.fromLTWH(
        cardLeftPx / w,
        cardTopPx / h,
        cardWidthPx / w,
        cardHeightPx / h,
      ),
      Rect.fromLTWH(
        coverLeftPx / w,
        coverTopPx / h,
        coverSidePx / w,
        coverSidePx / h,
      ),
    );
  }

  Future<void> _captureAndRecognize() async {
    final controller = _cameraController;
    if (controller == null ||
        !controller.value.isInitialized ||
        controller.value.isTakingPicture ||
        _isRecognizing ||
        _isBuildingIndex) {
      return;
    }

    HapticFeedback.lightImpact();
    setState(() => _isRecognizing = true);

    File? rawCaptureFile;
    File? cardCropFile;
    File? coverCropFile;
    bool sheetOwnsPreview = false;

    try {
      final screenSize = MediaQuery.sizeOf(context);
      final previewSize = controller.value.previewSize;
      final (cardScreenNorm, coverScreenNorm) =
          _computeScreenGuideNormRects(screenSize);

      // 将屏幕框精准反算到相机原始照片坐标系（修正 20:9 屏幕与 4:3 照片比例差）
      final cardPhotoNorm = PhotoSongSearchService.mapScreenRectToPhotoRect(
        screenNormalizedRect: cardScreenNorm,
        screenSize: screenSize,
        cameraPreviewSize: previewSize,
      );
      final coverPhotoNorm = PhotoSongSearchService.mapScreenRectToPhotoRect(
        screenNormalizedRect: coverScreenNorm,
        screenSize: screenSize,
        cameraPreviewSize: previewSize,
      );

      final xFile = await controller.takePicture();
      rawCaptureFile = File(xFile.path);
      if (!mounted) return;

      // 单次解码旋转原图，同时切出选曲卡片图（给 OCR）与上半部 1:1 纯曲绘（给封面视觉模型）
      final cropped = await PhotoSongSearchService.instance.cropScanCardAndCover(
        sourceFile: rawCaptureFile,
        cardNormalizedRect: cardPhotoNorm,
        coverNormalizedRect: coverPhotoNorm,
      );
      cardCropFile = cropped.cardFile;
      coverCropFile = cropped.coverFile;
      final targetFile = cardCropFile ?? rawCaptureFile;

      final enableCover = (_coverage?.indexedCovers ?? 0) > 0;
      final result = await PhotoSongSearchService.instance.searchByImage(
        imageFile: targetFile,
        coverImageFile: coverCropFile,
        songs: widget.songs,
        customAliasesBySongId: widget.customAliasesBySongId,
        enableCoverSearch: enableCover,
        maxResults: 10,
      );

      if (!mounted) return;
      setState(() => _isRecognizing = false);

      // 优先展示实际送给封面视觉模型的 1:1 曲绘缩略图，方便确认对准效果
      final previewForSheet = coverCropFile ?? targetFile;
      sheetOwnsPreview = true;
      await _openResultSheet(result: result, previewFile: previewForSheet);
    } catch (e) {
      debugPrint('拍照识别失败: $e');
      if (mounted) {
        setState(() => _isRecognizing = false);
        Fluttertoast.showToast(msg: '识别失败，请重试');
      }
    } finally {
      _deleteFileQuietly(rawCaptureFile);
      if (!sheetOwnsPreview) {
        _deleteFileQuietly(coverCropFile);
        _deleteFileQuietly(cardCropFile);
      } else {
        // 如果结果页展示的是 coverCropFile，释放 cardCropFile
        if (coverCropFile != null) {
          _deleteFileQuietly(cardCropFile);
        }
      }
    }
  }

  Future<void> _pickFromGallery() async {
    if (_isRecognizing || _isBuildingIndex) return;
    try {
      final picked = await _imagePicker.pickImage(
        source: ImageSource.gallery,
        maxWidth: 2048,
        maxHeight: 2048,
        imageQuality: 92,
      );
      if (picked == null || !mounted) return;

      final colorScheme = Theme.of(context).colorScheme;
      final cropped = await ImageCropper().cropImage(
        sourcePath: picked.path,
        compressFormat: ImageCompressFormat.jpg,
        compressQuality: 92,
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: '框选曲绘封面或整张选曲卡片',
            toolbarColor: colorScheme.primary,
            toolbarWidgetColor: colorScheme.onPrimary,
            activeControlsWidgetColor: colorScheme.primary,
            initAspectRatio: CropAspectRatioPreset.original,
            lockAspectRatio: false,
            aspectRatioPresets: const [
              CropAspectRatioPreset.original,
              CropAspectRatioPreset.square,
              CropAspectRatioPreset.ratio3x2,
              CropAspectRatioPreset.ratio4x3,
            ],
          ),
          IOSUiSettings(
            title: '框选曲绘封面或整张选曲卡片',
            doneButtonTitle: '完成',
            cancelButtonTitle: '取消',
            aspectRatioLockEnabled: false,
            aspectRatioPresets: const [
              CropAspectRatioPreset.original,
              CropAspectRatioPreset.square,
              CropAspectRatioPreset.ratio3x2,
              CropAspectRatioPreset.ratio4x3,
            ],
          ),
        ],
      );
      if (cropped == null || !mounted) return;

      setState(() => _isRecognizing = true);
      final file = File(cropped.path);
      final enableCover = (_coverage?.indexedCovers ?? 0) > 0;
      final result = await PhotoSongSearchService.instance.searchByImage(
        imageFile: file,
        songs: widget.songs,
        customAliasesBySongId: widget.customAliasesBySongId,
        enableCoverSearch: enableCover,
        maxResults: 10,
      );
      if (!mounted) return;
      setState(() => _isRecognizing = false);
      await _openResultSheet(result: result, previewFile: file);
    } catch (e) {
      debugPrint('相册选图识别失败: $e');
      if (mounted) {
        setState(() => _isRecognizing = false);
      }
      Fluttertoast.showToast(msg: '读取或识别图片失败');
    }
  }

  Future<void> _openResultSheet({
    required PhotoSongSearchResult result,
    required File previewFile,
  }) async {
    final editController = TextEditingController(text: result.suggestedQuery);
    List<PhotoSongSearchCandidate> candidates = result.candidates;

    final selectedTitle = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final theme = Theme.of(ctx);
            final colorScheme = theme.colorScheme;

            void rematch() {
              final text = editController.text.trim();
              if (text.isEmpty) {
                Fluttertoast.showToast(msg: '请输入歌名或曲师关键词');
                return;
              }
              final updated =
                  PhotoSongSearchService.instance.rematchByEditedText(
                text: text,
                songs: widget.songs,
                customAliasesBySongId: widget.customAliasesBySongId,
                maxResults: 10,
              );
              setSheetState(() => candidates = updated);
            }

            return DraggableScrollableSheet(
              expand: false,
              initialChildSize: 0.65,
              minChildSize: 0.42,
              maxChildSize: 0.92,
              builder: (_, scrollController) {
                return ListView(
                  controller: scrollController,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (previewFile.existsSync())
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: Image.file(
                              previewFile,
                              width: 64,
                              height: 64,
                              fit: BoxFit.cover,
                            ),
                          ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                children: [
                                  _buildTag(
                                    '耗时 ${result.elapsed.inMilliseconds}ms',
                                    colorScheme.secondaryContainer,
                                    colorScheme.onSecondaryContainer,
                                  ),
                                  if (result.usedCoverSearch)
                                    _buildTag(
                                      '封面+文字双路',
                                      colorScheme.primaryContainer,
                                      colorScheme.onPrimaryContainer,
                                    ),
                                  if (result.detectedBpm != null)
                                    _buildTag(
                                      'BPM ${result.detectedBpm}',
                                      colorScheme.tertiaryContainer,
                                      colorScheme.onTertiaryContainer,
                                    ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: editController,
                                      decoration: const InputDecoration(
                                        isDense: true,
                                        labelText: '识别文本（可微调重搜）',
                                        border: OutlineInputBorder(),
                                        contentPadding: EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 8,
                                        ),
                                      ),
                                      textInputAction: TextInputAction.search,
                                      onSubmitted: (_) => rematch(),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  IconButton.filledTonal(
                                    tooltip: '按修改后的文字重搜',
                                    onPressed: rematch,
                                    icon: const Icon(Icons.search),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    if (candidates.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 28),
                        child: Column(
                          children: [
                            Icon(
                              Icons.search_off,
                              size: 40,
                              color: colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(height: 8),
                            const Text('暂未匹配到高置信度歌曲'),
                            const SizedBox(height: 4),
                            Text(
                              '请对准歌曲封面或歌名栏重试，或在上方修改识别文本后重搜。',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      Text(
                        '匹配候选（共 ${candidates.length} 首）',
                        style: theme.textTheme.titleSmall,
                      ),
                      const SizedBox(height: 8),
                      ...candidates.map(
                        (c) => _buildCandidateTile(ctx, c, theme, colorScheme),
                      ),
                    ],
                  ],
                );
              },
            );
          },
        );
      },
    );

    editController.dispose();
    _deleteFileQuietly(previewFile);

    if (!mounted) return;
    if (selectedTitle != null && selectedTitle.isNotEmpty) {
      Navigator.of(context).pop(selectedTitle);
      return;
    }
    // 若在结果弹窗中打开过歌曲详情导致相机被释放，关闭弹窗回到拍照页后自动恢复预览
    if (_cameraController == null && !_cameraInitializing) {
      unawaited(_initCamera());
    }
  }

  Widget _buildCandidateTile(
    BuildContext sheetContext,
    PhotoSongSearchCandidate candidate,
    ThemeData theme,
    ColorScheme colorScheme,
  ) {
    final song = candidate.song;
    final percent = (candidate.combinedScore * 100).round().clamp(1, 100);
    final (sourceLabel, badgeBg, badgeFg) = switch (candidate.source) {
      PhotoMatchSource.both => (
        '封面+文字双命中',
        Colors.green.withValues(alpha: 0.16),
        Colors.green.shade800,
      ),
      PhotoMatchSource.cover => (
        '封面视觉命中',
        colorScheme.primaryContainer,
        colorScheme.onPrimaryContainer,
      ),
      PhotoMatchSource.ocr => (
        '文字识别命中',
        colorScheme.secondaryContainer,
        colorScheme.onSecondaryContainer,
      ),
    };

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () async {
          // 进入歌曲详情/谱面预览前彻底释放相机 Surface，避免 Android 高刷屏被锁 60Hz
          await _releaseCamera();
          if (!mounted) return;
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => SongDetailPage(song: song)),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: CachedCoverImage(
                  imageUrl: song.imageUrl,
                  width: 56,
                  height: 56,
                  fit: BoxFit.cover,
                  memCacheWidth: 160,
                  memCacheHeight: 160,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      song.artist,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        _buildTag(sourceLabel, badgeBg, badgeFg),
                        _buildTag(
                          '$percent%',
                          colorScheme.surfaceContainerHighest,
                          colorScheme.onSurface,
                        ),
                        if (song.chartType.isNotEmpty)
                          _buildTag(
                            song.chartType,
                            colorScheme.surfaceContainerHighest,
                            colorScheme.onSurfaceVariant,
                          ),
                        if (candidate.bpmMatched && song.bpm != null)
                          _buildTag(
                            'BPM ${song.bpm}',
                            colorScheme.tertiaryContainer,
                            colorScheme.onTertiaryContainer,
                          ),
                      ],
                    ),
                    if (song.difficulties.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 4,
                        runSpacing: 4,
                        children: [
                          for (final difficulty in song.difficulties)
                            _buildDifficultyTag(
                              song.difficultyDisplayValue(difficulty),
                              difficulty.color,
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: '填入搜索框',
                icon: const Icon(Icons.north_west, size: 18),
                onPressed: () => Navigator.of(sheetContext).pop(song.title),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openIndexManagerSheet() async {
    await showModalBottomSheet<void>(
      context: context,
      isDismissible: !_isBuildingIndex,
      enableDrag: !_isBuildingIndex,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setModalState) {
            final theme = Theme.of(ctx);
            final colorScheme = theme.colorScheme;
            final coverage = _coverage;

            Future<void> startBuild() async {
              if (_isBuildingIndex) return;
              setState(() => _isBuildingIndex = true);
              setModalState(() {
                _buildProgress = const CoverIndexBuildProgress(
                  stage: CoverIndexBuildStage.cachingCovers,
                  current: 0,
                  total: 0,
                  message: '正在准备缓存与特征库…',
                );
              });

              try {
                final updated =
                    await CoverIndexService.instance.prepareIndexForSongs(
                  widget.songs,
                  onProgress: (p) {
                    if (!mounted) return;
                    _buildProgress = p;
                    setModalState(() {});
                    setState(() {});
                  },
                );
                if (!mounted) return;
                setState(() {
                  _coverage = updated;
                  _isBuildingIndex = false;
                });
                setModalState(() {});
                if (_buildProgress?.stage == CoverIndexBuildStage.completed) {
                  Fluttertoast.showToast(msg: '封面特征库已就绪');
                }
              } catch (e) {
                debugPrint('构建封面特征库失败: $e');
                if (!mounted) return;
                setState(() => _isBuildingIndex = false);
                setModalState(() {});
                Fluttertoast.showToast(msg: '建立封面索引失败: $e');
              }
            }

            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('本地封面特征库', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(
                    '一次性缓存全部曲绘并建立本地视觉向量后，即使对着机台只拍纯封面或艺术字也能离线秒出结果；后续曲库更新仅自动增量处理新歌。',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 14),
                  if (coverage != null)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        '唯一曲绘总数：${coverage.totalUniqueCovers} 张\n'
                        '已缓存封面：${coverage.cachedCovers} 张（待缓存 ${coverage.missingCacheCount} 张）\n'
                        '已提取特征：${coverage.indexedCovers} 张（待提取 ${coverage.missingIndexCount} 张）',
                        style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
                      ),
                    ),
                  if (_isBuildingIndex && _buildProgress != null) ...[
                    const SizedBox(height: 14),
                    Text(
                      _buildProgress!.message,
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 8),
                    LinearProgressIndicator(
                      value: _buildProgress!.total > 0
                          ? _buildProgress!.ratio
                          : null,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      if (_isBuildingIndex)
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () {
                              CoverIndexService.instance.cancelBuild();
                            },
                            child: const Text('暂停（保留已建进度）'),
                          ),
                        )
                      else
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: startBuild,
                            icon: const Icon(Icons.cloud_download_outlined),
                            label: Text(
                              (coverage?.indexedCovers ?? 0) == 0
                                  ? '一键缓存并建库'
                                  : '增量更新封面库',
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  void _deleteFileQuietly(File? file) {
    if (file == null) return;
    try {
      if (file.existsSync()) {
        file.deleteSync();
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final coverage = _coverage;
    final needsIndex = coverage != null && !coverage.isReady;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // 1. 全屏相机预览或错误/加载占位
          _buildCameraLayer(),

          // 2. 静态取景框遮罩（零逐帧重绘，保证预览满帧流畅）
          if (_cameraController != null &&
              _cameraController!.value.isInitialized)
            _buildScannerOverlay(),

          // 3. 识别中轻量遮罩
          if (_isRecognizing)
            Container(
              color: Colors.black45,
              child: const Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: Colors.white),
                    SizedBox(height: 12),
                    Text(
                      '正在识别封面与歌名…',
                      style: TextStyle(color: Colors.white, fontSize: 14),
                    ),
                  ],
                ),
              ),
            ),

          // 4. 顶部栏与底部快门栏
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.arrow_back, color: Colors.white),
                      ),
                      const Text(
                        '拍照搜歌',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      InkWell(
                        borderRadius: BorderRadius.circular(20),
                        onTap: _openIndexManagerSheet,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: needsIndex
                                ? Colors.amber.withValues(alpha: 0.25)
                                : Colors.black54,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: needsIndex
                                  ? Colors.amberAccent
                                  : Colors.white24,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                needsIndex
                                    ? Icons.cloud_download_outlined
                                    : Icons.verified,
                                size: 15,
                                color: needsIndex
                                    ? Colors.amberAccent
                                    : Colors.lightGreenAccent,
                              ),
                              const SizedBox(width: 5),
                              Text(
                                coverage == null
                                    ? '封面库'
                                    : needsIndex
                                        ? '点击建库(${coverage.indexedCovers}/${coverage.totalUniqueCovers})'
                                        : '封面库就绪',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],
                  ),
                ),
                const Spacer(),

                Container(
                  margin: const EdgeInsets.symmetric(horizontal: 24),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Text(
                    '将选曲卡片或曲绘对准框内，点击下方按钮识别',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontSize: 12.5),
                  ),
                ),
                const SizedBox(height: 18),

                // 底部操作栏：相册 | 拍照识别快门 | 手电筒
                Padding(
                  padding: const EdgeInsets.only(
                    left: 32,
                    right: 32,
                    bottom: 24,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _buildRoundAction(
                        icon: Icons.photo_library_outlined,
                        label: '相册',
                        onTap: _pickFromGallery,
                      ),
                      GestureDetector(
                        onTap: _isRecognizing ? null : _captureAndRecognize,
                        child: Opacity(
                          opacity: _isRecognizing ? 0.5 : 1.0,
                          child: Container(
                            width: 72,
                            height: 72,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white,
                                width: 3.5,
                              ),
                            ),
                            padding: const EdgeInsets.all(5),
                            child: Container(
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: Colors.white,
                              ),
                              child: const Icon(
                                Icons.camera_alt,
                                color: Colors.black87,
                                size: 28,
                              ),
                            ),
                          ),
                        ),
                      ),
                      _buildRoundAction(
                        icon: _torchOn
                            ? Icons.flashlight_on
                            : Icons.flashlight_off_outlined,
                        label: _torchOn ? '关闭' : '手电筒',
                        active: _torchOn,
                        onTap: _toggleTorch,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCameraLayer() {
    if (_cameraInitializing) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: Colors.white),
            SizedBox(height: 12),
            Text('正在打开相机…', style: TextStyle(color: Colors.white70)),
          ],
        ),
      );
    }

    if (_cameraError != null ||
        _cameraController == null ||
        !_cameraController!.value.isInitialized) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.videocam_off, color: Colors.white54, size: 48),
              const SizedBox(height: 12),
              Text(
                _cameraError ?? '相机暂不可用',
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                children: [
                  OutlinedButton(
                    onPressed: _initCamera,
                    child: const Text('重试'),
                  ),
                  FilledButton(
                    onPressed: openAppSettings,
                    child: const Text('去设置开启权限'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final controller = _cameraController!;
    final size = MediaQuery.sizeOf(context);
    final previewSize = controller.value.previewSize;
    double scale = 1.0;
    if (previewSize != null && size.height > 0 && size.width > 0) {
      final previewAspect = previewSize.height / previewSize.width;
      final screenAspect = size.width / size.height;
      scale = previewAspect / screenAspect;
      if (scale < 1.0) scale = 1.0 / scale;
    }

    return ClipRect(
      child: Transform.scale(
        scale: scale,
        child: Center(child: CameraPreview(controller)),
      ),
    );
  }

  Widget _buildScannerOverlay() {
    return IgnorePointer(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = Size(constraints.maxWidth, constraints.maxHeight);
          final (cardNorm, coverNorm) = _computeScreenGuideNormRects(size);
          final scanRect = Rect.fromLTWH(
            cardNorm.left * size.width,
            cardNorm.top * size.height,
            cardNorm.width * size.width,
            cardNorm.height * size.height,
          );
          final coverRect = Rect.fromLTWH(
            coverNorm.left * size.width,
            coverNorm.top * size.height,
            coverNorm.width * size.width,
            coverNorm.height * size.height,
          );
          return CustomPaint(
            size: size,
            painter: _ScannerOverlayPainter(
              scanRect: scanRect,
              coverRect: coverRect,
            ),
          );
        },
      ),
    );
  }

  Widget _buildRoundAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool active = false,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: active ? Colors.amber : Colors.black54,
              border: Border.all(color: Colors.white30),
            ),
            child: Icon(
              icon,
              color: active ? Colors.black : Colors.white,
              size: 22,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildTag(String text, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: 11, color: fg, fontWeight: FontWeight.w500),
      ),
    );
  }

  Widget _buildDifficultyTag(String value, Color color) {
    final textColor =
        color.computeLuminance() > 0.5 ? Colors.black : Colors.white;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        value,
        style: TextStyle(
          fontSize: 11,
          color: textColor,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

class _ScannerOverlayPainter extends CustomPainter {
  final Rect scanRect;
  final Rect coverRect;

  const _ScannerOverlayPainter({
    required this.scanRect,
    required this.coverRect,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final fullRect = Offset.zero & size;
    final outerPath = Path()..addRect(fullRect);
    final holePath = Path()
      ..addRRect(RRect.fromRectAndRadius(scanRect, const Radius.circular(14)));
    final maskPath = Path.combine(PathOperation.difference, outerPath, holePath);

    canvas.drawPath(
      maskPath,
      Paint()..color = Colors.black.withValues(alpha: 0.52),
    );

    canvas.drawRRect(
      RRect.fromRectAndRadius(scanRect, const Radius.circular(14)),
      Paint()
        ..color = Colors.white30
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    // 上半部曲绘引导框（提示将正方形曲绘对齐此处）
    canvas.drawRRect(
      RRect.fromRectAndRadius(coverRect, const Radius.circular(8)),
      Paint()
        ..color = Colors.lightBlueAccent.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );

    final cornerPaint = Paint()
      ..color = Colors.lightBlueAccent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round;

    const len = 22.0;
    final l = scanRect.left;
    final t = scanRect.top;
    final r = scanRect.right;
    final b = scanRect.bottom;

    canvas.drawLine(Offset(l, t + len), Offset(l, t), cornerPaint);
    canvas.drawLine(Offset(l, t), Offset(l + len, t), cornerPaint);

    canvas.drawLine(Offset(r - len, t), Offset(r, t), cornerPaint);
    canvas.drawLine(Offset(r, t), Offset(r, t + len), cornerPaint);

    canvas.drawLine(Offset(l, b - len), Offset(l, b), cornerPaint);
    canvas.drawLine(Offset(l, b), Offset(l + len, b), cornerPaint);

    canvas.drawLine(Offset(r - len, b), Offset(r, b), cornerPaint);
    canvas.drawLine(Offset(r, b), Offset(r, b - len), cornerPaint);
  }

  @override
  bool shouldRepaint(covariant _ScannerOverlayPainter oldDelegate) {
    return oldDelegate.scanRect != scanRect ||
        oldDelegate.coverRect != coverRect;
  }
}
