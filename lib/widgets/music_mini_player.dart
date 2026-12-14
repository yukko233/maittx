import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/services/song/cover_palette_service.dart';
import 'package:maittx/services/song/music_playback_controller.dart';
import 'package:maittx/widgets/cached_cover_image.dart';
import 'package:maittx/widgets/music_queue_sheet.dart';

/// 悬浮胶囊迷你播放条：
/// - 顶部内置细进度条
/// - 支持左右滑动快速切歌（带轻微跟手位移反馈）
/// - 支持点击或向上滑动展开沉浸式全屏播放器
/// - 播放按钮内置加载/缓冲指示器
class MusicMiniPlayer extends StatefulWidget {
  final MusicPlaybackController playback;
  final VoidCallback onExpand;

  const MusicMiniPlayer({
    super.key,
    required this.playback,
    required this.onExpand,
  });

  @override
  State<MusicMiniPlayer> createState() => _MusicMiniPlayerState();
}

class _MusicMiniPlayerState extends State<MusicMiniPlayer> {
  String? _paletteUrl;
  CoverPalette _palette = CoverPalette.fallback;
  double _horizontalDragOffset = 0.0;
  double _verticalDragDelta = 0.0;

  void _syncPaletteForSong(Song? song) {
    final url = song?.imageUrl ?? '';
    if (url == _paletteUrl) return;
    _paletteUrl = url;
    if (url.isEmpty) {
      _palette = CoverPalette.fallback;
      return;
    }
    final cached = CoverPaletteService.instance.peek(url);
    if (cached != null) {
      _palette = cached;
      return;
    }
    CoverPaletteService.instance.getPalette(url).then((result) {
      if (!mounted || _paletteUrl != url) return;
      setState(() {
        _palette = result;
      });
    });
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details) {
    setState(() {
      _horizontalDragOffset = (_horizontalDragOffset + details.delta.dx).clamp(
        -56.0,
        56.0,
      );
    });
  }

  void _onHorizontalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final offset = _horizontalDragOffset;
    setState(() {
      _horizontalDragOffset = 0.0;
    });
    if (widget.playback.displaySong == null) return;
    if (offset < -32 || velocity < -360) {
      HapticFeedback.lightImpact();
      widget.playback.playNext();
    } else if (offset > 32 || velocity > 360) {
      HapticFeedback.lightImpact();
      widget.playback.playPrevious(forcePreviousTrack: true);
    }
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    _verticalDragDelta += details.delta.dy;
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final delta = _verticalDragDelta;
    _verticalDragDelta = 0.0;
    if (widget.playback.displaySong == null) return;
    if (velocity < -200 || delta < -28) {
      widget.onExpand();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return ValueListenableBuilder<int>(
      valueListenable: widget.playback.stateRevision,
      builder: (context, _, __) {
        final song = widget.playback.displaySong;
        _syncPaletteForSong(song);

        final baseBg = isDark
            ? Color.alphaBlend(
                _palette.miniTint.withValues(alpha: 0.24),
                const Color(0xFF1B1E28),
              )
            : Color.alphaBlend(
                _palette.miniTint.withValues(alpha: 0.10),
                theme.colorScheme.surface,
              );

        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
            child: GestureDetector(
              onVerticalDragUpdate: _onVerticalDragUpdate,
              onVerticalDragEnd: _onVerticalDragEnd,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOutCubic,
                decoration: BoxDecoration(
                  color: baseBg,
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: _palette.miniTint.withValues(
                      alpha: isDark ? 0.26 : 0.16,
                    ),
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(
                        alpha: isDark ? 0.35 : 0.10,
                      ),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _MiniProgressLine(
                      playback: widget.playback,
                      color: _palette.miniTint,
                    ),
                    Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: song == null ? null : widget.onExpand,
                        child: SizedBox(
                          height: 60,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 10, right: 6),
                            child: Row(
                              children: [
                                Expanded(
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onHorizontalDragUpdate:
                                        _onHorizontalDragUpdate,
                                    onHorizontalDragEnd: _onHorizontalDragEnd,
                                    onHorizontalDragCancel: () {
                                      setState(() {
                                        _horizontalDragOffset = 0.0;
                                      });
                                    },
                                    child: AnimatedContainer(
                                      duration: _horizontalDragOffset == 0
                                          ? const Duration(milliseconds: 220)
                                          : Duration.zero,
                                      curve: Curves.easeOutCubic,
                                      transform: Matrix4.translationValues(
                                        _horizontalDragOffset * 0.45,
                                        0,
                                        0,
                                      ),
                                      child: Row(
                                        children: [
                                          _MiniCover(song: song),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: song == null
                                                ? Text(
                                                    '点击任意歌曲开始听歌',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 14,
                                                      color: theme.colorScheme
                                                          .onSurfaceVariant,
                                                    ),
                                                  )
                                                : AnimatedSwitcher(
                                                    duration: const Duration(
                                                      milliseconds: 240,
                                                    ),
                                                    switchInCurve:
                                                        Curves.easeOutCubic,
                                                    layoutBuilder:
                                                        (
                                                          currentChild,
                                                          previousChildren,
                                                        ) => Stack(
                                                          alignment: Alignment
                                                              .centerLeft,
                                                          children: [
                                                            ...previousChildren,
                                                            if (currentChild !=
                                                                null)
                                                              currentChild,
                                                          ],
                                                        ),
                                                    child: Column(
                                                      key: ValueKey(song.id),
                                                      mainAxisAlignment:
                                                          MainAxisAlignment
                                                              .center,
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Text(
                                                          song.title,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style:
                                                              const TextStyle(
                                                                fontSize: 14,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                              ),
                                                        ),
                                                        const SizedBox(
                                                          height: 1,
                                                        ),
                                                        Text(
                                                          song.artist,
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontSize: 12,
                                                            color: theme
                                                                .colorScheme
                                                                .onSurfaceVariant,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                                _MiniPlayPauseButton(
                                  playback: widget.playback,
                                  accentColor: _palette.miniTint,
                                  enabled: song != null,
                                ),
                                IconButton(
                                  tooltip: '播放队列',
                                  onPressed: song == null
                                      ? null
                                      : () {
                                          showMusicQueueSheet(
                                            context,
                                            playback: widget.playback,
                                          );
                                        },
                                  icon: const Icon(
                                    Icons.queue_music_rounded,
                                    size: 22,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _MiniCover extends StatelessWidget {
  final Song? song;

  const _MiniCover({required this.song});

  @override
  Widget build(BuildContext context) {
    final currentSong = song;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 260),
        child: currentSong == null
            ? Container(
                key: const ValueKey('empty-cover'),
                width: 42,
                height: 42,
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                child: const Icon(Icons.music_note_rounded, size: 20),
              )
            : CachedCoverImage(
                key: ValueKey(currentSong.imageUrl),
                imageUrl: currentSong.imageUrl,
                width: 42,
                height: 42,
                memCacheWidth: 100,
                memCacheHeight: 100,
                fit: BoxFit.cover,
              ),
      ),
    );
  }
}

class _MiniPlayPauseButton extends StatelessWidget {
  final MusicPlaybackController playback;
  final Color accentColor;
  final bool enabled;

  const _MiniPlayPauseButton({
    required this.playback,
    required this.accentColor,
    required this.enabled,
  });

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<PlayerState>(
      stream: playback.playerStateStream,
      initialData: playback.player.playerState,
      builder: (context, snapshot) {
        final state = snapshot.data;
        final active = playback.isQueueLoadedOnPlayer;
        final processing = state?.processingState ?? ProcessingState.idle;
        final isLoading =
            active &&
            (processing == ProcessingState.loading ||
                processing == ProcessingState.buffering);
        final isPlaying =
            active &&
            (state?.playing ?? false) &&
            processing != ProcessingState.completed;

        return IconButton(
          tooltip: isPlaying ? '暂停' : '播放',
          onPressed: !enabled
              ? null
              : () {
                  HapticFeedback.lightImpact();
                  playback.togglePlayPause();
                },
          icon: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: enabled
                  ? accentColor.withValues(alpha: 0.14)
                  : Colors.transparent,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: isLoading
                ? SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: accentColor,
                    ),
                  )
                : Icon(
                    isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    size: 24,
                    color: enabled ? accentColor : null,
                  ),
          ),
        );
      },
    );
  }
}

class _MiniProgressLine extends StatelessWidget {
  final MusicPlaybackController playback;
  final Color color;

  const _MiniProgressLine({required this.playback, required this.color});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Duration>(
      stream: playback.positionStream,
      initialData: playback.isQueueLoadedOnPlayer
          ? playback.player.position
          : Duration.zero,
      builder: (context, posSnap) {
        return StreamBuilder<Duration?>(
          stream: playback.durationStream,
          initialData: playback.isQueueLoadedOnPlayer
              ? playback.player.duration
              : Duration.zero,
          builder: (context, durSnap) {
            final pos = playback.isQueueLoadedOnPlayer
                ? (posSnap.data ?? Duration.zero)
                : Duration.zero;
            final dur = playback.isQueueLoadedOnPlayer
                ? (durSnap.data ?? Duration.zero)
                : Duration.zero;
            final fraction = dur.inMilliseconds > 0
                ? (pos.inMilliseconds / dur.inMilliseconds).clamp(0.0, 1.0)
                : 0.0;
            return SizedBox(
              height: 2.5,
              width: double.infinity,
              child: LinearProgressIndicator(
                value: fraction,
                backgroundColor: color.withValues(alpha: 0.12),
                valueColor: AlwaysStoppedAnimation<Color>(color),
                minHeight: 2.5,
              ),
            );
          },
        );
      },
    );
  }
}
