import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:maittx/services/song/music_playback_controller.dart';
import 'package:maittx/widgets/cached_cover_image.dart';
import 'package:maittx/widgets/music_equalizer_indicator.dart';

/// 弹出当前播放队列底部面板。
Future<void> showMusicQueueSheet(
  BuildContext context, {
  required MusicPlaybackController playback,
  bool darkSurface = false,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (context) => _MusicQueueSheet(
      playback: playback,
      darkSurface: darkSurface,
    ),
  );
}

class _MusicQueueSheet extends StatefulWidget {
  final MusicPlaybackController playback;
  final bool darkSurface;

  const _MusicQueueSheet({
    required this.playback,
    required this.darkSurface,
  });

  @override
  State<_MusicQueueSheet> createState() => _MusicQueueSheetState();
}

class _MusicQueueSheetState extends State<_MusicQueueSheet> {
  static const double _itemExtent = 64.0;
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToCurrent(animate: false);
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToCurrent({bool animate = true}) {
    if (!_scrollController.hasClients) return;
    final currentIdx = widget.playback.displayIndex;
    if (currentIdx == null) return;
    final viewport = _scrollController.position.viewportDimension;
    final target = (currentIdx * _itemExtent - viewport * 0.3).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    if (animate) {
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    } else {
      _scrollController.jumpTo(target);
    }
  }

  IconData _playModeIcon(PlaybackPlayMode mode) {
    switch (mode) {
      case PlaybackPlayMode.repeatAll:
        return Icons.repeat_rounded;
      case PlaybackPlayMode.shuffle:
        return Icons.shuffle_rounded;
      case PlaybackPlayMode.repeatOne:
        return Icons.repeat_one_rounded;
      case PlaybackPlayMode.sequence:
        return Icons.playlist_play_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = widget.darkSurface || theme.brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF171A23) : theme.colorScheme.surface;
    final titleColor = isDark ? Colors.white : theme.colorScheme.onSurface;
    final subColor = isDark
        ? Colors.white.withValues(alpha: 0.62)
        : theme.colorScheme.onSurfaceVariant;
    final accentColor = isDark
        ? const Color(0xFF8AB4FF)
        : theme.colorScheme.primary;
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : theme.colorScheme.outlineVariant.withValues(alpha: 0.5);

    final maxHeight = MediaQuery.sizeOf(context).height * 0.72;

    return Container(
      height: maxHeight,
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: ValueListenableBuilder<int>(
        valueListenable: widget.playback.stateRevision,
        builder: (context, _, __) {
          final queue = widget.playback.playlist;
          final currentIndex = widget.playback.displayIndex;
          final mode = widget.playback.playMode;

          return Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: subColor.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                '当前播放队列',
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                  color: titleColor,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '(${queue.length})',
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: subColor,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.playback.queueSourceLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 12, color: subColor),
                          ),
                        ],
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        widget.playback.cyclePlayMode();
                      },
                      style: TextButton.styleFrom(
                        foregroundColor: titleColor,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                      ),
                      icon: Icon(_playModeIcon(mode), size: 18),
                      label: Text(
                        MusicPlaybackController.playModeLabel(mode),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    if (currentIndex != null)
                      IconButton(
                        tooltip: '定位当前歌曲',
                        onPressed: () => _scrollToCurrent(animate: true),
                        icon: Icon(
                          Icons.my_location_rounded,
                          size: 20,
                          color: subColor,
                        ),
                      ),
                  ],
                ),
              ),
              Divider(height: 1, color: dividerColor),
              Expanded(
                child: queue.isEmpty
                    ? Center(
                        child: Text(
                          '播放队列为空',
                          style: TextStyle(color: subColor),
                        ),
                      )
                    : StreamBuilder<bool>(
                        stream: widget.playback.playingStream,
                        initialData: widget.playback.isPlaying,
                        builder: (context, playSnap) {
                          final isPlaying =
                              widget.playback.isQueueLoadedOnPlayer &&
                              (playSnap.data ?? false);
                          return ListView.builder(
                            controller: _scrollController,
                            itemCount: queue.length,
                            itemExtent: _itemExtent,
                            padding: const EdgeInsets.symmetric(vertical: 6),
                            itemBuilder: (context, index) {
                              final song = queue[index];
                              final isCurrent = index == currentIndex;
                              return Material(
                                color: isCurrent
                                    ? accentColor.withValues(alpha: 0.12)
                                    : Colors.transparent,
                                child: InkWell(
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    widget.playback.playSongAt(
                                      index,
                                      autoPlay: true,
                                    );
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 16,
                                      vertical: 8,
                                    ),
                                    child: Row(
                                      children: [
                                        Stack(
                                          alignment: Alignment.center,
                                          children: [
                                            ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              child: CachedCoverImage(
                                                imageUrl: song.imageUrl,
                                                width: 44,
                                                height: 44,
                                                memCacheWidth: 96,
                                                memCacheHeight: 96,
                                                fit: BoxFit.cover,
                                                errorWidget: Container(
                                                  width: 44,
                                                  height: 44,
                                                  color: subColor.withValues(
                                                    alpha: 0.18,
                                                  ),
                                                  child: Icon(
                                                    Icons.music_note_rounded,
                                                    color: subColor,
                                                    size: 20,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            if (isCurrent)
                                              Container(
                                                width: 44,
                                                height: 44,
                                                decoration: BoxDecoration(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.45),
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                ),
                                                alignment: Alignment.center,
                                                child: MusicEqualizerIndicator(
                                                  isPlaying: isPlaying,
                                                  color: Colors.white,
                                                  size: 16,
                                                ),
                                              ),
                                          ],
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            mainAxisAlignment:
                                                MainAxisAlignment.center,
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                song.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: isCurrent
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                                  color: isCurrent
                                                      ? accentColor
                                                      : titleColor,
                                                ),
                                              ),
                                              const SizedBox(height: 2),
                                              Text(
                                                song.artist,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: subColor,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        IconButton(
                                          tooltip: '移出队列',
                                          onPressed: () {
                                            HapticFeedback.lightImpact();
                                            widget.playback.removeFromQueue(
                                              index,
                                            );
                                          },
                                          icon: Icon(
                                            Icons.close_rounded,
                                            size: 18,
                                            color: subColor.withValues(
                                              alpha: 0.7,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}
