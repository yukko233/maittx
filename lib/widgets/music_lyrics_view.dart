import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:maittx/models/lyrics.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/services/song/lyrics_service.dart';
import 'package:maittx/services/song/music_playback_controller.dart';

/// 沉浸式全屏歌词视图（仅在完整版音源播放时展示，共用动态封面取色背景）。
///
/// 支持：
/// - 上下柔光羽化渐隐 + 当前行纯白放大居中平滑滚动
/// - 平时直接单击歌词区域回到封面；上下滑动歌词触发中线时间寻句并支持点击跳转
/// - 原文 / 中文翻译双语一键切换
/// - 轻量 ±0.5s 偏移微调（用于个别音源前奏偏移时快速对齐）
/// - 多源候选切换（网易云主源 + LRCLIB 备选）、手动导入 LRC、标记纯音乐
class MusicLyricsView extends StatefulWidget {
  final Song song;
  final MusicPlaybackController playback;
  final LyricsDocument? document;
  final bool loading;
  final Color accentColor;
  final bool showTranslation;
  final ValueChanged<bool> onToggleTranslation;
  final ValueChanged<LyricsDocument?> onDocumentUpdated;
  final VoidCallback onTapBlankToReturn;

  const MusicLyricsView({
    super.key,
    required this.song,
    required this.playback,
    required this.document,
    required this.loading,
    required this.accentColor,
    required this.showTranslation,
    required this.onToggleTranslation,
    required this.onDocumentUpdated,
    required this.onTapBlankToReturn,
  });

  @override
  State<MusicLyricsView> createState() => _MusicLyricsViewState();
}

class _MusicLyricsViewState extends State<MusicLyricsView> {
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _viewportKey = GlobalKey();
  List<GlobalKey> _lineKeys = <GlobalKey>[];

  int _lastScrolledLine = -1;
  int _focusedSeekLine = -1;
  bool _userDragging = false;
  bool _showOffsetBar = false;
  Timer? _resumeAutoScrollTimer;

  @override
  void initState() {
    super.initState();
    _rebuildLineKeys();
  }

  @override
  void didUpdateWidget(covariant MusicLyricsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.song.id != widget.song.id ||
        oldWidget.document?.lines.length != widget.document?.lines.length) {
      _rebuildLineKeys();
      _lastScrolledLine = -1;
      _focusedSeekLine = -1;
      _userDragging = false;
      _resumeAutoScrollTimer?.cancel();
      if (oldWidget.song.id != widget.song.id) {
        _showOffsetBar = false;
        if (_scrollController.hasClients) {
          _scrollController.jumpTo(0);
        }
      }
    }
  }

  @override
  void dispose() {
    _resumeAutoScrollTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _rebuildLineKeys() {
    final count = widget.document?.lines.length ?? 0;
    _lineKeys = List<GlobalKey>.generate(count, (_) => GlobalKey());
  }

  void _onUserScrollActivity({bool fromDrag = false}) {
    final doc = widget.document;
    if (doc == null || !doc.hasLyrics) return;

    final shouldEnterSeek = fromDrag || _userDragging;
    if (!shouldEnterSeek) return;

    final wasDragging = _userDragging;
    _userDragging = true;
    final closest = _computeCenterLineIndex();

    if (!wasDragging || (closest >= 0 && closest != _focusedSeekLine)) {
      if (wasDragging && closest >= 0 && closest != _focusedSeekLine) {
        HapticFeedback.selectionClick();
      }
      setState(() {
        if (closest >= 0) {
          _focusedSeekLine = closest;
        }
      });
    }

    _resumeAutoScrollTimer?.cancel();
    _resumeAutoScrollTimer = Timer(const Duration(milliseconds: 3500), () {
      if (!mounted) return;
      setState(() {
        _userDragging = false;
        _focusedSeekLine = -1;
        _lastScrolledLine = -1;
      });
    });
  }

  int _computeCenterLineIndex() {
    final viewportBox =
        _viewportKey.currentContext?.findRenderObject() as RenderBox?;
    if (viewportBox == null || !viewportBox.hasSize) return -1;
    final viewportOrigin = viewportBox.localToGlobal(Offset.zero);
    final centerY = viewportOrigin.dy + viewportBox.size.height * 0.5;

    int bestIdx = -1;
    double bestDist = double.infinity;
    for (int i = 0; i < _lineKeys.length; i++) {
      final box = _lineKeys[i].currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final lineTop = box.localToGlobal(Offset.zero).dy;
      final lineCenterY = lineTop + box.size.height * 0.5;
      final dist = (lineCenterY - centerY).abs();
      if (dist < bestDist) {
        bestDist = dist;
        bestIdx = i;
      }
    }
    return bestIdx;
  }

  String _formatTimestamp(Duration? d) {
    if (d == null) return '00:00';
    final totalSec = d.inSeconds.clamp(0, 359999);
    final min = totalSec ~/ 60;
    final sec = totalSec % 60;
    return '${min.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
  }

  void _scrollToLineIfNeeded(int activeLine, {bool force = false}) {
    final doc = widget.document;
    if (doc == null || !doc.isSynced) return;
    if (_userDragging && !force) return;
    if (activeLine < 0 || activeLine >= _lineKeys.length) return;
    if (!force && activeLine == _lastScrolledLine) return;

    _lastScrolledLine = activeLine;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || activeLine >= _lineKeys.length) return;
      final ctx = _lineKeys[activeLine].currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.38,
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutCubic,
      );
    });
  }

  Future<void> _adjustGlobalOffset(int deltaMs) async {
    final doc = widget.document;
    if (doc == null || !doc.isSynced) return;
    HapticFeedback.selectionClick();
    final updated = doc.copyWith(globalOffsetMs: doc.globalOffsetMs + deltaMs);
    await LyricsService.instance.saveDocument(updated);
    widget.onDocumentUpdated(updated);
  }

  Future<void> _resetOffset() async {
    final doc = widget.document;
    if (doc == null) return;
    HapticFeedback.lightImpact();
    final updated = doc.copyWith(globalOffsetMs: 0, anchors: const []);
    await LyricsService.instance.saveDocument(updated);
    widget.onDocumentUpdated(updated);
    Fluttertoast.showToast(msg: '已重置歌词偏移');
  }

  Future<void> _seekToLine(int index) async {
    final doc = widget.document;
    if (doc == null || !doc.isSynced) return;
    if (index < 0 || index >= doc.lines.length) return;
    final ts = doc.effectiveTimestampFor(index);
    if (ts == null) return;

    HapticFeedback.lightImpact();
    _resumeAutoScrollTimer?.cancel();
    setState(() {
      _userDragging = false;
      _focusedSeekLine = -1;
    });
    await widget.playback.seek(ts);
    if (!widget.playback.isPlaying) {
      await widget.playback.togglePlayPause();
    }
    _scrollToLineIfNeeded(index, force: true);
  }

  Future<void> _handleLineTap(int index) async {
    final doc = widget.document;
    // 平时直接单击歌词回到封面；只有上下滑动进入寻句态后，点击才触发跳转
    if (!_userDragging || doc == null || !doc.isSynced) {
      widget.onTapBlankToReturn();
      return;
    }
    await _seekToLine(index);
  }

  Future<void> _openCandidateSearchSheet() async {
    final trackDuration = widget.playback.isQueueLoadedOnPlayer
        ? widget.playback.player.duration
        : null;
    final result = await showModalBottomSheet<LyricsDocument?>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => _LyricsSearchSheet(
        song: widget.song,
        trackDuration: trackDuration,
        accentColor: widget.accentColor,
      ),
    );
    if (result != null && mounted) {
      widget.onDocumentUpdated(result);
    }
  }

  Future<void> _openImportLrcDialog() async {
    final controller = TextEditingController(
      text: widget.document?.rawLrc ?? '',
    );
    final imported = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: const Color(0xFF191D29),
          title: const Text(
            '导入自定义 LRC / 文本歌词',
            style: TextStyle(color: Colors.white, fontSize: 17),
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: TextField(
              controller: controller,
              maxLines: 10,
              minLines: 6,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: InputDecoration(
                hintText: '粘贴标准 LRC 时间轴歌词或纯文本歌词...',
                hintStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.40),
                ),
                filled: true,
                fillColor: Colors.white.withValues(alpha: 0.06),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              style: TextButton.styleFrom(foregroundColor: Colors.white70),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.of(dialogContext).pop(controller.text.trim());
              },
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF4F7CFF),
                foregroundColor: Colors.white,
              ),
              child: const Text('保存应用'),
            ),
          ],
        );
      },
    );
    controller.dispose();

    if (imported == null || imported.isEmpty || !mounted) return;
    final doc = await LyricsService.instance.importCustomLrc(
      widget.song,
      rawLrc: imported,
    );
    widget.onDocumentUpdated(doc);
    Fluttertoast.showToast(msg: '已保存自定义歌词');
  }

  Future<void> _markInstrumental() async {
    final doc = await LyricsService.instance.markAsInstrumental(widget.song);
    widget.onDocumentUpdated(doc);
    Fluttertoast.showToast(msg: '已标记为纯音乐');
  }

  String _formatOffsetSeconds(int offsetMs) {
    if (offsetMs == 0) return '0.0s';
    final sec = offsetMs / 1000.0;
    final sign = sec > 0 ? '+' : '';
    return '$sign${sec.toStringAsFixed(1)}s';
  }

  Widget _buildOffsetPanel(LyricsDocument doc) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.34),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Row(
        children: [
          _MiniOffsetBtn(
            label: '-0.5s',
            onTap: () => _adjustGlobalOffset(-500),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '时间偏移 ${_formatOffsetSeconds(doc.globalOffsetMs)}',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12,
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 6),
          _MiniOffsetBtn(
            label: '+0.5s',
            onTap: () => _adjustGlobalOffset(500),
          ),
          const SizedBox(width: 6),
          _MiniOffsetBtn(label: '重置', onTap: _resetOffset),
        ],
      ),
    );
  }

  Widget _buildBottomToolbar(LyricsDocument? doc) {
    final hasTranslation = doc?.hasTranslation ?? false;
    final canOffset = doc != null && doc.isSynced && doc.hasLyrics;
    final hasOffset = (doc?.globalOffsetMs ?? 0) != 0;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
      child: Row(
        children: [
          if (hasTranslation) ...[
            _LyricChipAction(
              label: '译',
              highlighted: widget.showTranslation,
              accentColor: widget.accentColor,
              onTap: () {
                HapticFeedback.selectionClick();
                widget.onToggleTranslation(!widget.showTranslation);
              },
            ),
            const SizedBox(width: 8),
          ],
          if (canOffset)
            _LyricChipAction(
              icon: Icons.tune_rounded,
              label: hasOffset ? _formatOffsetSeconds(doc.globalOffsetMs) : '微调',
              highlighted: _showOffsetBar || hasOffset,
              accentColor: widget.accentColor,
              onTap: () {
                HapticFeedback.selectionClick();
                setState(() => _showOffsetBar = !_showOffsetBar);
              },
            ),
          const Spacer(),
          if (doc != null && doc.source.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Text(
                doc.source,
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.white.withValues(alpha: 0.45),
                ),
              ),
            ),
          _LyricChipAction(
            icon: Icons.swap_horiz_rounded,
            label: '换歌词',
            highlighted: false,
            accentColor: widget.accentColor,
            onTap: _openCandidateSearchSheet,
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyOrLoadingState() {
    if (widget.loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                color: widget.accentColor,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              '正在加载完整版歌词...',
              style: TextStyle(
                fontSize: 14,
                color: Colors.white.withValues(alpha: 0.70),
              ),
            ),
          ],
        ),
      );
    }

    final doc = widget.document;
    if (doc != null && doc.isInstrumental) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.piano_rounded,
                size: 42,
                color: Colors.white.withValues(alpha: 0.50),
              ),
              const SizedBox(height: 12),
              const Text(
                '纯音乐，请欣赏',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                children: [
                  _LyricChipAction(
                    icon: Icons.search_rounded,
                    label: '手动搜索',
                    highlighted: false,
                    accentColor: widget.accentColor,
                    onTap: _openCandidateSearchSheet,
                  ),
                  _LyricChipAction(
                    icon: Icons.edit_note_rounded,
                    label: '导入 LRC',
                    highlighted: false,
                    accentColor: widget.accentColor,
                    onTap: _openImportLrcDialog,
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lyrics_outlined,
              size: 42,
              color: Colors.white.withValues(alpha: 0.45),
            ),
            const SizedBox(height: 12),
            Text(
              '暂未匹配到歌词',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: Colors.white.withValues(alpha: 0.82),
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                _LyricChipAction(
                  icon: Icons.search_rounded,
                  label: '手动搜索',
                  highlighted: true,
                  accentColor: widget.accentColor,
                  onTap: _openCandidateSearchSheet,
                ),
                _LyricChipAction(
                  icon: Icons.edit_note_rounded,
                  label: '导入 LRC',
                  highlighted: false,
                  accentColor: widget.accentColor,
                  onTap: _openImportLrcDialog,
                ),
                _LyricChipAction(
                  icon: Icons.piano_rounded,
                  label: '标记纯音乐',
                  highlighted: false,
                  accentColor: widget.accentColor,
                  onTap: _markInstrumental,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final doc = widget.document;
    final activeOnPlayer = widget.playback.isQueueLoadedOnPlayer;

    return Column(
      children: [
        Expanded(
          child: (widget.loading || doc == null || !doc.hasLyrics)
              ? GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onTap: widget.onTapBlankToReturn,
                  child: _buildEmptyOrLoadingState(),
                )
              : StreamBuilder<Duration>(
                  stream: widget.playback.positionStream,
                  initialData: activeOnPlayer
                      ? widget.playback.player.position
                      : Duration.zero,
                  builder: (context, posSnap) {
                    final position = activeOnPlayer
                        ? (posSnap.data ?? Duration.zero)
                        : Duration.zero;
                    final activeIndex = doc.isSynced
                        ? doc.activeLineIndexAt(position)
                        : -1;
                    _scrollToLineIfNeeded(activeIndex);

                    return LayoutBuilder(
                      builder: (context, constraints) {
                        final edgePadding = (constraints.maxHeight * 0.44)
                            .clamp(48.0, 220.0);
                        final showSeekOverlay = _userDragging && doc.isSynced;
                        final seekLineIdx =
                            (_focusedSeekLine >= 0 &&
                                _focusedSeekLine < doc.lines.length)
                            ? _focusedSeekLine
                            : (activeIndex >= 0 ? activeIndex : 0);
                        final seekTimestamp = doc.effectiveTimestampFor(
                          seekLineIdx,
                        );

                        return Stack(
                          key: _viewportKey,
                          alignment: Alignment.center,
                          children: [
                            NotificationListener<ScrollNotification>(
                              onNotification: (notification) {
                                if (notification is ScrollStartNotification &&
                                    notification.dragDetails != null) {
                                  _onUserScrollActivity(fromDrag: true);
                                } else if (notification
                                    is ScrollUpdateNotification) {
                                  _onUserScrollActivity(
                                    fromDrag: notification.dragDetails != null,
                                  );
                                }
                                return false;
                              },
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onTap: showSeekOverlay
                                    ? null
                                    : widget.onTapBlankToReturn,
                                child: ShaderMask(
                                  shaderCallback: (rect) {
                                    return const LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      stops: [0.0, 0.11, 0.87, 1.0],
                                      colors: [
                                        Colors.transparent,
                                        Colors.white,
                                        Colors.white,
                                        Colors.transparent,
                                      ],
                                    ).createShader(rect);
                                  },
                                  blendMode: BlendMode.dstIn,
                                  child: SingleChildScrollView(
                                    controller: _scrollController,
                                    physics: const AlwaysScrollableScrollPhysics(
                                      parent: BouncingScrollPhysics(),
                                    ),
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 22,
                                      vertical: edgePadding,
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: List.generate(doc.lines.length, (
                                        index,
                                      ) {
                                        final line = doc.lines[index];
                                        final isActive = index == activeIndex;
                                        final isSeekFocused =
                                            showSeekOverlay &&
                                            index == seekLineIdx;
                                        final showTrans =
                                            widget.showTranslation &&
                                            line.translation != null &&
                                            line.translation!
                                                .trim()
                                                .isNotEmpty;

                                        return GestureDetector(
                                          key: index < _lineKeys.length
                                              ? _lineKeys[index]
                                              : null,
                                          behavior: HitTestBehavior.opaque,
                                          onTap: () => _handleLineTap(index),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 4,
                                              vertical: 8,
                                            ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                AnimatedDefaultTextStyle(
                                                  duration: const Duration(
                                                    milliseconds: 220,
                                                  ),
                                                  curve: Curves.easeOutCubic,
                                                  style: TextStyle(
                                                    fontSize: isActive
                                                        ? 20
                                                        : (isSeekFocused
                                                              ? 17.5
                                                              : 16),
                                                    height: 1.38,
                                                    fontWeight:
                                                        (isActive ||
                                                            isSeekFocused)
                                                        ? FontWeight.w800
                                                        : FontWeight.w500,
                                                    color: isActive
                                                        ? Colors.white
                                                        : isSeekFocused
                                                        ? Colors.white
                                                              .withValues(
                                                                alpha: 0.92,
                                                              )
                                                        : Colors.white
                                                              .withValues(
                                                                alpha:
                                                                    !doc.isSynced
                                                                    ? 0.84
                                                                    : 0.42,
                                                              ),
                                                  ),
                                                  child: Text(line.text),
                                                ),
                                                if (showTrans) ...[
                                                  const SizedBox(height: 3),
                                                  AnimatedDefaultTextStyle(
                                                    duration: const Duration(
                                                      milliseconds: 220,
                                                    ),
                                                    style: TextStyle(
                                                      fontSize: isActive
                                                          ? 13.5
                                                          : 12.5,
                                                      height: 1.35,
                                                      fontWeight: isActive
                                                          ? FontWeight.w500
                                                          : FontWeight.w400,
                                                      color: isActive
                                                          ? Colors.white
                                                                .withValues(
                                                                  alpha: 0.84,
                                                                )
                                                          : isSeekFocused
                                                          ? Colors.white
                                                                .withValues(
                                                                  alpha: 0.70,
                                                                )
                                                          : Colors.white
                                                                .withValues(
                                                                  alpha:
                                                                      !doc.isSynced
                                                                      ? 0.60
                                                                      : 0.30,
                                                                ),
                                                    ),
                                                    child: Text(
                                                      line.translation!,
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        );
                                      }),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            // 上下滑动寻句时浮现中线时间指示条与一键播放跳转按钮
                            IgnorePointer(
                              ignoring: !showSeekOverlay,
                              child: AnimatedOpacity(
                                opacity: showSeekOverlay ? 1.0 : 0.0,
                                duration: const Duration(milliseconds: 180),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                  ),
                                  child: Row(
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 3,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.black.withValues(
                                            alpha: 0.45,
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                        ),
                                        child: Text(
                                          _formatTimestamp(seekTimestamp),
                                          style: const TextStyle(
                                            fontSize: 11.5,
                                            color: Colors.white,
                                            fontWeight: FontWeight.w600,
                                            fontFeatures: [
                                              FontFeature.tabularFigures(),
                                            ],
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: Container(
                                          height: 1,
                                          margin: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                          ),
                                          decoration: BoxDecoration(
                                            gradient: LinearGradient(
                                              colors: [
                                                Colors.white.withValues(
                                                  alpha: 0.32,
                                                ),
                                                Colors.white.withValues(
                                                  alpha: 0.10,
                                                ),
                                                Colors.white.withValues(
                                                  alpha: 0.32,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      Material(
                                        color: const Color(0xFF4F7CFF),
                                        shape: const CircleBorder(),
                                        child: InkWell(
                                          customBorder: const CircleBorder(),
                                          onTap: () => _seekToLine(seekLineIdx),
                                          child: const Padding(
                                            padding: EdgeInsets.all(6),
                                            child: Icon(
                                              Icons.play_arrow_rounded,
                                              size: 18,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    );
                  },
                ),
        ),
        if (_showOffsetBar && doc != null && doc.isSynced)
          _buildOffsetPanel(doc),
        _buildBottomToolbar(doc),
      ],
    );
  }
}

class _LyricChipAction extends StatelessWidget {
  final IconData? icon;
  final String label;
  final bool highlighted;
  final Color accentColor;
  final VoidCallback onTap;

  const _LyricChipAction({
    this.icon,
    required this.label,
    required this.highlighted,
    required this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = highlighted ? accentColor : Colors.white.withValues(alpha: 0.78);
    return Material(
      color: highlighted
          ? accentColor.withValues(alpha: 0.18)
          : Colors.white.withValues(alpha: 0.09),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 14, color: fg),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: highlighted ? FontWeight.w700 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MiniOffsetBtn extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _MiniOffsetBtn({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.10),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              color: Colors.white.withValues(alpha: 0.88),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

/// 歌词候选检索与管理弹窗（网易云主源 + LRCLIB 备选 + 自定义导入/纯音乐标记）。
class _LyricsSearchSheet extends StatefulWidget {
  final Song song;
  final Duration? trackDuration;
  final Color accentColor;

  const _LyricsSearchSheet({
    required this.song,
    required this.trackDuration,
    required this.accentColor,
  });

  @override
  State<_LyricsSearchSheet> createState() => _LyricsSearchSheetState();
}

class _LyricsSearchSheetState extends State<_LyricsSearchSheet> {
  late final TextEditingController _queryController;
  List<LyricsCandidate> _candidates = const [];
  bool _searching = true;
  bool _applying = false;
  bool _includeLrclib = false;

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(text: widget.song.title);
    _runSearch();
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    setState(() {
      _searching = true;
    });
    final list = await LyricsService.instance.searchCandidates(
      widget.song,
      customQuery: _queryController.text.trim(),
      trackDuration: widget.trackDuration,
      includeLrclibFallback: _includeLrclib,
    );
    if (!mounted) return;
    setState(() {
      _candidates = list;
      _searching = false;
    });
  }

  String _formatDuration(Duration? d) {
    if (d == null || d <= Duration.zero) return '--:--';
    final min = d.inMinutes;
    final sec = d.inSeconds % 60;
    return '$min:${sec.toString().padLeft(2, '0')}';
  }

  Future<void> _selectCandidate(LyricsCandidate candidate) async {
    if (_applying) return;
    setState(() => _applying = true);
    final doc = await LyricsService.instance.applyCandidate(
      widget.song,
      candidate,
    );
    if (!mounted) return;
    setState(() => _applying = false);
    if (doc == null) {
      Fluttertoast.showToast(msg: '该版本暂无可用歌词，请尝试其他候选');
      return;
    }
    Fluttertoast.showToast(msg: '已切换歌词：${candidate.title}');
    Navigator.of(context).pop(doc);
  }

  Future<void> _importFromClipboardOrInput() async {
    final clip = await Clipboard.getData(Clipboard.kTextPlain);
    if (!mounted) return;
    final controller = TextEditingController(text: clip?.text ?? '');
    final text = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF191D29),
        title: const Text(
          '导入自定义 LRC',
          style: TextStyle(color: Colors.white, fontSize: 17),
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: TextField(
            controller: controller,
            maxLines: 9,
            minLines: 5,
            style: const TextStyle(color: Colors.white, fontSize: 13),
            decoration: InputDecoration(
              hintText: '粘贴 LRC 或纯文本歌词...',
              hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.40)),
              filled: true,
              fillColor: Colors.white.withValues(alpha: 0.06),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            style: TextButton.styleFrom(foregroundColor: Colors.white70),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF4F7CFF),
              foregroundColor: Colors.white,
            ),
            child: const Text('应用'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (text == null || text.isEmpty || !mounted) return;
    final doc = await LyricsService.instance.importCustomLrc(
      widget.song,
      rawLrc: text,
    );
    if (!mounted) return;
    Fluttertoast.showToast(msg: '已导入自定义歌词');
    Navigator.of(context).pop(doc);
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.78;
    final trackDurText = _formatDuration(widget.trackDuration);

    return Theme(
      data: ThemeData.dark(useMaterial3: true).copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4F7CFF),
          brightness: Brightness.dark,
        ),
      ),
      child: Container(
        height: maxHeight,
        decoration: const BoxDecoration(
        color: Color(0xFF171A23),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          const SizedBox(height: 10),
          Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '切换 / 搜索歌词',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '当前音频时长 $trackDurText',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Colors.white.withValues(alpha: 0.56),
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: _importFromClipboardOrInput,
                  style: TextButton.styleFrom(
                    foregroundColor: widget.accentColor,
                  ),
                  child: const Text('导入 LRC'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _queryController,
                    style: const TextStyle(color: Colors.white, fontSize: 13.5),
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _runSearch(),
                    decoration: InputDecoration(
                      hintText: '输入歌名或歌手重新搜索',
                      hintStyle: TextStyle(
                        color: Colors.white.withValues(alpha: 0.42),
                        fontSize: 13,
                      ),
                      prefixIcon: const Icon(
                        Icons.search_rounded,
                        size: 18,
                        color: Colors.white60,
                      ),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.08),
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: _searching ? null : _runSearch,
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFF4F7CFF),
                    foregroundColor: Colors.white,
                    disabledBackgroundColor: Colors.white12,
                    disabledForegroundColor: Colors.white54,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(20),
                    ),
                  ),
                  child: const Text('搜索'),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
            child: Row(
              children: [
                Material(
                  color: _includeLrclib
                      ? const Color(0xFF4F7CFF)
                      : const Color(0xFF262B3B),
                  borderRadius: BorderRadius.circular(999),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () {
                      setState(() => _includeLrclib = !_includeLrclib);
                      _runSearch();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: _includeLrclib
                              ? const Color(0xFF8AB4FF)
                              : Colors.white.withValues(alpha: 0.16),
                        ),
                      ),
                      child: Text(
                        _includeLrclib ? '✓ 包含 LRCLIB 备选源' : '包含 LRCLIB 备选源',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: _includeLrclib
                              ? Colors.white
                              : Colors.white.withValues(alpha: 0.85),
                          fontWeight: _includeLrclib
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ),
                const Spacer(),
                TextButton.icon(
                  onPressed: () async {
                    final doc = await LyricsService.instance.markAsInstrumental(
                      widget.song,
                    );
                    if (!context.mounted) return;
                    Fluttertoast.showToast(msg: '已标记为纯音乐');
                    Navigator.of(context).pop(doc);
                  },
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white60,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: const Icon(Icons.piano_rounded, size: 15),
                  label: const Text('标记纯音乐', style: TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
          Expanded(
            child: _searching || _applying
                ? Center(
                    child: CircularProgressIndicator(color: widget.accentColor),
                  )
                : _candidates.isEmpty
                ? Center(
                    child: Text(
                      '未搜索到候选歌词，可调整关键词或勾选 LRCLIB 备选源',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.56),
                        fontSize: 13,
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    itemCount: _candidates.length,
                    separatorBuilder: (_, __) => Divider(
                      height: 1,
                      indent: 18,
                      endIndent: 18,
                      color: Colors.white.withValues(alpha: 0.06),
                    ),
                    itemBuilder: (context, index) {
                      final c = _candidates[index];
                      final isDurationClose =
                          widget.trackDuration != null &&
                          c.duration != null &&
                          (widget.trackDuration!.inSeconds -
                                      c.duration!.inSeconds)
                                  .abs() <=
                              8;

                      return ListTile(
                        dense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 2,
                        ),
                        title: Text(
                          c.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          '${c.artist}${c.album.isNotEmpty ? ' · ${c.album}' : ''}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.58),
                            fontSize: 12,
                          ),
                        ),
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (isDurationClose)
                                  Container(
                                    margin: const EdgeInsets.only(right: 5),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: widget.accentColor.withValues(
                                        alpha: 0.22,
                                      ),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      '时长相近',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: widget.accentColor,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                Text(
                                  _formatDuration(c.duration),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.white70,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              c.sourceLabel,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: Colors.white.withValues(alpha: 0.45),
                              ),
                            ),
                          ],
                        ),
                        onTap: () => _selectCandidate(c),
                      );
                    },
                  ),
          ),
        ],
      ),
    ),
    );
  }
}
