import 'dart:async';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:just_audio/just_audio.dart';
import 'package:maittx/models/lyrics.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/page/responsive_layout.dart';
import 'package:maittx/page/song_detail_page.dart';
import 'package:maittx/services/song/cover_palette_service.dart';
import 'package:maittx/services/song/full_audio_source_service.dart';
import 'package:maittx/services/song/lyrics_service.dart';
import 'package:maittx/services/song/music_playback_controller.dart';
import 'package:maittx/services/storage/favorite_service.dart';
import 'package:maittx/widgets/cached_cover_image.dart';
import 'package:maittx/widgets/music_audio_source_sheet.dart';
import 'package:maittx/widgets/music_lyrics_view.dart';
import 'package:maittx/widgets/music_queue_sheet.dart';

/// 以真全屏沉浸式路由打开播放器（覆盖 AppBar 与 BottomNavigationBar），
/// 支持跟手下拉关闭与系统返回键关闭。
Future<void> showFullScreenMusicPlayer(
  BuildContext context, {
  required MusicPlaybackController playback,
  VoidCallback? onFavoriteChanged,
  void Function(Song song)? onLocateInList,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return Navigator.of(context, rootNavigator: true).push<void>(
    PageRouteBuilder<void>(
      opaque: false,
      barrierDismissible: false,
      transitionDuration: const Duration(milliseconds: 340),
      reverseTransitionDuration: const Duration(milliseconds: 280),
      pageBuilder: (routeContext, animation, secondaryAnimation) {
        return _DraggableFullScreenPlayerHost(
          playback: playback,
          onFavoriteChanged: onFavoriteChanged,
          onLocateInList: onLocateInList,
        );
      },
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        final scrimOpacity = (curved.value * 0.52).clamp(0.0, 0.52);
        return Stack(
          children: [
            IgnorePointer(
              child: ColoredBox(
                color: Colors.black.withValues(alpha: scrimOpacity),
                child: const SizedBox.expand(),
              ),
            ),
            SlideTransition(
              position: Tween<Offset>(
                begin: const Offset(0, 1),
                end: Offset.zero,
              ).animate(curved),
              child: child,
            ),
          ],
        );
      },
    ),
  );
}

class _DraggableFullScreenPlayerHost extends StatefulWidget {
  final MusicPlaybackController playback;
  final VoidCallback? onFavoriteChanged;
  final void Function(Song song)? onLocateInList;

  const _DraggableFullScreenPlayerHost({
    required this.playback,
    this.onFavoriteChanged,
    this.onLocateInList,
  });

  @override
  State<_DraggableFullScreenPlayerHost> createState() =>
      _DraggableFullScreenPlayerHostState();
}

class _DraggableFullScreenPlayerHostState
    extends State<_DraggableFullScreenPlayerHost>
    with SingleTickerProviderStateMixin {
  late final AnimationController _snapController;
  Animation<double>? _snapAnimation;
  double _dragOffset = 0.0;
  bool _isDragging = false;
  bool _closing = false;
  bool _showingLyrics = false;

  @override
  void initState() {
    super.initState();
    _snapController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 240),
        )..addListener(() {
          if (_snapAnimation != null) {
            setState(() {
              _dragOffset = _snapAnimation!.value;
            });
          }
        });
  }

  @override
  void dispose() {
    _snapController.dispose();
    super.dispose();
  }

  void _close() {
    if (_closing || !mounted) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  void _handleVerticalDragStart(DragStartDetails details) {
    if (_closing) return;
    _snapController.stop();
    _isDragging = true;
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    if (!_isDragging || _closing) return;
    final next = (_dragOffset + details.delta.dy).clamp(0.0, double.infinity);
    if (next != _dragOffset) {
      setState(() {
        _dragOffset = next;
      });
    }
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    if (!_isDragging || _closing) return;
    _isDragging = false;
    final viewportHeight = MediaQuery.sizeOf(context).height;
    final velocity = details.primaryVelocity ?? 0.0;

    if (_dragOffset > viewportHeight * 0.20 || velocity > 560) {
      _close();
      return;
    }

    _snapAnimation = Tween<double>(begin: _dragOffset, end: 0.0).animate(
      CurvedAnimation(parent: _snapController, curve: Curves.easeOutCubic),
    );
    _snapController.forward(from: 0.0);
  }

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    final progress = (_dragOffset / (screenHeight * 0.7)).clamp(0.0, 1.0);
    final cornerRadius = (progress * 28.0).clamp(0.0, 28.0);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        // 歌词模式下禁止外层抢占全屏垂直拖动，改为仅顶部栏下拉关闭，保证歌词列表顺滑滚动
        onVerticalDragStart: _showingLyrics ? null : _handleVerticalDragStart,
        onVerticalDragUpdate: _showingLyrics ? null : _handleVerticalDragUpdate,
        onVerticalDragEnd: _showingLyrics ? null : _handleVerticalDragEnd,
        onVerticalDragCancel: _showingLyrics
            ? null
            : () {
                if (_isDragging) {
                  _handleVerticalDragEnd(DragEndDetails());
                }
              },
        child: Transform.translate(
          offset: Offset(0, _dragOffset),
          child: ClipRRect(
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(cornerRadius),
            ),
            child: Material(
              color: const Color(0xFF0A0D14),
              child: MusicPlayerPanel(
                playback: widget.playback,
                isFullScreen: true,
                onCollapse: _close,
                onHeaderDragStart: _handleVerticalDragStart,
                onHeaderDragUpdate: _handleVerticalDragUpdate,
                onHeaderDragEnd: _handleVerticalDragEnd,
                onLyricsViewChanged: (showing) {
                  if (_showingLyrics != showing) {
                    setState(() => _showingLyrics = showing);
                  }
                },
                onFavoriteChanged: widget.onFavoriteChanged,
                onLocateInList: widget.onLocateInList == null
                    ? null
                    : (song) {
                        _close();
                        widget.onLocateInList!(song);
                      },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 沉浸式播放器面板：同时用于移动端全屏播放页与平板/桌面右侧常驻播放面板。
class MusicPlayerPanel extends StatefulWidget {
  final MusicPlaybackController playback;
  final VoidCallback? onCollapse;
  final bool isFullScreen;
  final VoidCallback? onFavoriteChanged;
  final void Function(Song song)? onLocateInList;
  final GestureDragStartCallback? onHeaderDragStart;
  final GestureDragUpdateCallback? onHeaderDragUpdate;
  final GestureDragEndCallback? onHeaderDragEnd;
  final ValueChanged<bool>? onLyricsViewChanged;

  const MusicPlayerPanel({
    super.key,
    required this.playback,
    this.onCollapse,
    this.isFullScreen = false,
    this.onFavoriteChanged,
    this.onLocateInList,
    this.onHeaderDragStart,
    this.onHeaderDragUpdate,
    this.onHeaderDragEnd,
    this.onLyricsViewChanged,
  });

  /// 计算切歌时的封面滑动方向（1 = 从右向左，-1 = 从左向右）。
  /// 手动触发切歌（如点击上一曲/下一曲或左右滑封面）始终按操作方向执行，
  /// 使上一曲动画与下一曲相反；随机播放模式下自动切歌或点歌不按索引排序，一律固定为 1。
  @visibleForTesting
  static int resolveCoverSlideDirection({
    required bool isShuffleMode,
    required int? previousIndex,
    required int? currentIndex,
    required int queueLength,
    int? manualDirection,
    int fallbackDirection = 1,
  }) {
    if (manualDirection != null) {
      return manualDirection;
    }
    if (isShuffleMode) {
      return 1;
    }
    if (previousIndex != null &&
        currentIndex != null &&
        previousIndex != currentIndex) {
      if (queueLength > 2 &&
          previousIndex == queueLength - 1 &&
          currentIndex == 0) {
        return 1;
      }
      if (queueLength > 2 &&
          previousIndex == 0 &&
          currentIndex == queueLength - 1) {
        return -1;
      }
      return currentIndex > previousIndex ? 1 : -1;
    }
    return fallbackDirection;
  }

  @override
  State<MusicPlayerPanel> createState() => _MusicPlayerPanelState();
}

class _MusicPlayerPanelState extends State<MusicPlayerPanel>
    with TickerProviderStateMixin {
  final FavoriteService _favoriteService = FavoriteService();

  String? _paletteUrl;
  CoverPalette _palette = CoverPalette.fallback;
  Set<String> _favoriteIds = <String>{};

  /// 用于封面切歌动画方向（1 = 从右向左，-1 = 从左向右）。
  int _coverSlideDirection = 1;
  int? _pendingManualDirection;
  DateTime? _pendingManualDirectionAt;
  String? _lastSongId;
  int? _lastSongIndex;

  /// 封面左右拖拽切歌偏移。
  double _coverDragDx = 0.0;

  /// 歌词状态
  bool _showingLyrics = false;
  bool _showTranslation = true;
  String? _lyricsSongKey;
  LyricsDocument? _lyricsDoc;
  bool _lyricsLoading = false;

  late final AnimationController _favBounceController;
  late final Animation<double> _favBounceScale;

  @override
  void initState() {
    super.initState();
    _favBounceController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 340),
    );
    _favBounceScale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween(begin: 1.0, end: 1.32).chain(
          CurveTween(curve: Curves.easeOut),
        ),
        weight: 45,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 1.32, end: 0.92).chain(
          CurveTween(curve: Curves.easeInOut),
        ),
        weight: 28,
      ),
      TweenSequenceItem(
        tween: Tween(begin: 0.92, end: 1.0).chain(
          CurveTween(curve: Curves.easeOut),
        ),
        weight: 27,
      ),
    ]).animate(_favBounceController);

    _loadFavorites();
    _loadTranslationPref();
  }

  Future<void> _loadTranslationPref() async {
    final pref = await LyricsService.instance.getShowTranslationPreference();
    if (!mounted) return;
    setState(() {
      _showTranslation = pref;
    });
  }

  void _setShowingLyrics(bool show) {
    if (_showingLyrics == show) return;
    HapticFeedback.selectionClick();
    setState(() {
      _showingLyrics = show;
    });
    widget.onLyricsViewChanged?.call(show);
  }

  void _syncLyrics(Song? song, ActiveTrackSourceInfo? sourceInfo) {
    // 严格规则：只要当前使用的是落雪舞萌原版音源，一律不显示也不拉取歌词
    final allowed = song != null && (sourceInfo?.supportsLyrics ?? false);
    if (!allowed) {
      _lyricsSongKey = null;
      _lyricsDoc = null;
      _lyricsLoading = false;
      if (_showingLyrics) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_showingLyrics) return;
          setState(() => _showingLyrics = false);
          widget.onLyricsViewChanged?.call(false);
        });
      }
      return;
    }

    final reqKey =
        '${LyricsService.songKeyFor(song)}:${sourceInfo!.providerLabel}:${sourceInfo.neteaseSongId ?? ''}';
    if (reqKey == _lyricsSongKey) return;
    _lyricsSongKey = reqKey;

    final cached = LyricsService.instance.peekCached(song);
    if (cached != null) {
      _lyricsDoc = cached;
      _lyricsLoading = false;
      return;
    }

    _lyricsDoc = null;
    _lyricsLoading = true;
    final trackDuration =
        sourceInfo.resolvedDuration ??
        (widget.playback.isQueueLoadedOnPlayer
            ? widget.playback.player.duration
            : null);
    LyricsService.instance
        .getLyrics(
          song,
          trackDuration: trackDuration,
          preferredNeteaseId: sourceInfo.neteaseSongId,
          inlineLrc: sourceInfo.inlineLrc,
        )
        .then((doc) {
          if (!mounted || _lyricsSongKey != reqKey) return;
          setState(() {
            _lyricsDoc = doc;
            _lyricsLoading = false;
          });
        })
        .catchError((Object e) {
          debugPrint('加载歌词失败: $e');
          if (!mounted || _lyricsSongKey != reqKey) return;
          setState(() {
            _lyricsLoading = false;
          });
        });
  }

  @override
  void dispose() {
    _favBounceController.dispose();
    super.dispose();
  }

  Future<void> _loadFavorites() async {
    try {
      final favs = await _favoriteService.getFavorites();
      if (!mounted) return;
      setState(() {
        _favoriteIds = favs.toSet();
      });
    } catch (e) {
      debugPrint('加载收藏列表失败: $e');
    }
  }

  void _syncPalette(Song? song) {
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

  bool get _isShuffleMode =>
      widget.playback.playMode == PlaybackPlayMode.shuffle ||
      widget.playback.shuffleEnabled;

  void _markManualSlideDirection(int direction) {
    _pendingManualDirection = direction;
    _pendingManualDirectionAt = DateTime.now();
  }

  void _trackSlideDirection(Song? song, int? index) {
    if (song == null) return;
    if (_lastSongId != null && _lastSongId != song.id) {
      final hasFreshManualDirection = _pendingManualDirection != null &&
          _pendingManualDirectionAt != null &&
          DateTime.now().difference(_pendingManualDirectionAt!) <=
              const Duration(milliseconds: 2500);
      _coverSlideDirection = MusicPlayerPanel.resolveCoverSlideDirection(
        isShuffleMode: _isShuffleMode,
        previousIndex: _lastSongIndex,
        currentIndex: index,
        queueLength: widget.playback.playlist.length,
        manualDirection: hasFreshManualDirection
            ? _pendingManualDirection
            : null,
        fallbackDirection: _coverSlideDirection,
      );
      _pendingManualDirection = null;
      _pendingManualDirectionAt = null;
    }
    _lastSongId = song.id;
    _lastSongIndex = index;
  }

  bool _isFavorite(Song song) =>
      _favoriteIds.contains(song.id) || song.isFavorite;

  Future<void> _toggleFavorite(Song song) async {
    HapticFeedback.lightImpact();
    _favBounceController.forward(from: 0.0);
    final currentlyFav = _isFavorite(song);
    final nextFav = !currentlyFav;

    setState(() {
      if (nextFav) {
        _favoriteIds.add(song.id);
      } else {
        _favoriteIds.remove(song.id);
      }
    });

    if (nextFav) {
      await _favoriteService.addFavorite(song.id);
    } else {
      await _favoriteService.removeFavorite(song.id);
    }
    widget.playback.updateSongFavoriteStatus(song.id, nextFav);
    widget.onFavoriteChanged?.call();

    Fluttertoast.showToast(
      msg: nextFav ? '已加入我的收藏' : '已取消收藏',
      toastLength: Toast.LENGTH_SHORT,
    );
  }

  void _openSongDetail(Song song) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => SongDetailPage(song: song)),
    );
  }

  Future<void> _showSpeedPicker() async {
    const speeds = <double>[0.75, 0.85, 1.0, 1.15, 1.25, 1.5];
    final current = widget.playback.playbackSpeed;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF171A23),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  '播放倍速',
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: speeds.map((speed) {
                    final selected = (current - speed).abs() < 0.01;
                    final label =
                        '${speed.toStringAsFixed(speed == speed.truncateToDouble() ? 1 : 2)}x';
                    return Material(
                      color: selected
                          ? const Color(0xFF4F7CFF)
                          : const Color(0xFF262B3B),
                      borderRadius: BorderRadius.circular(12),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () {
                          HapticFeedback.selectionClick();
                          widget.playback.setPlaybackSpeed(speed);
                          Navigator.of(sheetContext).pop();
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: selected
                                  ? const Color(0xFF8AB4FF)
                                  : Colors.white.withValues(alpha: 0.16),
                            ),
                          ),
                          child: Text(
                            label,
                            style: TextStyle(
                              fontSize: 13.5,
                              color: selected
                                  ? Colors.white
                                  : Colors.white.withValues(alpha: 0.88),
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _showSleepTimerPicker() async {
    const options = <(SleepTimerMode, String)>[
      (SleepTimerMode.off, '关闭定时'),
      (SleepTimerMode.afterCurrentTrack, '播完当前歌曲后停止'),
      (SleepTimerMode.minutes15, '15 分钟后停止'),
      (SleepTimerMode.minutes30, '30 分钟后停止'),
      (SleepTimerMode.minutes45, '45 分钟后停止'),
      (SleepTimerMode.minutes60, '60 分钟后停止'),
    ];
    final currentMode = widget.playback.sleepTimerState.value.mode;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF171A23),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 14),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    child: Text(
                      '睡眠定时关闭',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                for (final (mode, label) in options)
                  ListTile(
                    dense: true,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    title: Text(
                      label,
                      style: TextStyle(
                        color: currentMode == mode
                            ? _palette.accentColor
                            : Colors.white,
                        fontWeight: currentMode == mode
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                    ),
                    trailing: currentMode == mode
                        ? Icon(Icons.check_rounded, color: _palette.accentColor)
                        : null,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      widget.playback.setSleepTimer(mode);
                      Navigator.of(sheetContext).pop();
                    },
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showMoreMenu(Song song) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: const Color(0xFF171A23),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 10),
                ListTile(
                  leading: const Icon(
                    Icons.info_outline_rounded,
                    color: Colors.white,
                  ),
                  title: const Text(
                    '查看歌曲与谱面详情',
                    style: TextStyle(color: Colors.white),
                  ),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    _openSongDetail(song);
                  },
                ),
                if (widget.onLocateInList != null)
                  ListTile(
                    leading: const Icon(
                      Icons.my_location_rounded,
                      color: Colors.white,
                    ),
                    title: const Text(
                      '在歌曲列表中定位',
                      style: TextStyle(color: Colors.white),
                    ),
                    onTap: () {
                      Navigator.of(sheetContext).pop();
                      widget.onLocateInList!(song);
                    },
                  ),
                ListTile(
                  leading: const Icon(
                    Icons.copy_rounded,
                    color: Colors.white,
                  ),
                  title: const Text(
                    '复制歌名与艺术家',
                    style: TextStyle(color: Colors.white),
                  ),
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    Clipboard.setData(
                      ClipboardData(text: '${song.title} - ${song.artist}'),
                    );
                    Fluttertoast.showToast(msg: '已复制到剪贴板');
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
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

  Widget _buildAmbientBackground(Song? song) {
    return Stack(
      fit: StackFit.expand,
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 560),
          curve: Curves.easeOutCubic,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0.0, 0.52, 1.0],
              colors: [
                _palette.backgroundTop,
                _palette.backgroundMiddle,
                _palette.backgroundBottom,
              ],
            ),
          ),
        ),
        if (song != null && song.imageUrl.isNotEmpty)
          IgnorePointer(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 520),
              child: Opacity(
                key: ValueKey('bg-${song.imageUrl}'),
                opacity: 0.24,
                child: ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 46, sigmaY: 46),
                  child: Transform.scale(
                    scale: 1.25,
                    child: CachedCoverImage(
                      imageUrl: song.imageUrl,
                      width: double.infinity,
                      height: double.infinity,
                      memCacheWidth: 160,
                      memCacheHeight: 160,
                      fit: BoxFit.cover,
                      placeholder: const SizedBox.shrink(),
                      errorWidget: const SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        IgnorePointer(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 560),
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.0, -0.32),
                radius: 0.92,
                colors: [
                  _palette.glowColor.withValues(alpha: 0.26),
                  Colors.transparent,
                ],
              ),
            ),
          ),
        ),
        IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.45, 1.0],
                colors: [
                  Colors.black.withValues(alpha: 0.14),
                  Colors.black.withValues(alpha: 0.24),
                  Colors.black.withValues(alpha: 0.58),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHeader(Song song, {required bool lyricsAllowed}) {
    final queueCount = widget.playback.playlist.length;
    final currentIndex = widget.playback.displayIndex;
    final subtitle = currentIndex != null && queueCount > 0
        ? '${widget.playback.queueSourceLabel} · ${currentIndex + 1}/$queueCount'
        : widget.playback.queueSourceLabel;

    final headerContent = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.onCollapse != null)
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 4),
            child: Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.28),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Row(
            children: [
              if (widget.onCollapse != null)
                IconButton(
                  tooltip: '收起播放器',
                  onPressed: widget.onCollapse,
                  icon: const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    color: Colors.white,
                    size: 30,
                  ),
                )
              else
                const SizedBox(width: 44),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (lyricsAllowed)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _setShowingLyrics(false),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              child: AnimatedDefaultTextStyle(
                                duration: const Duration(milliseconds: 200),
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: !_showingLyrics
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: !_showingLyrics
                                      ? Colors.white
                                      : Colors.white.withValues(alpha: 0.48),
                                ),
                                child: const Text('封面'),
                              ),
                            ),
                          ),
                          Container(
                            width: 1,
                            height: 11,
                            color: Colors.white.withValues(alpha: 0.24),
                          ),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _setShowingLyrics(true),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              child: AnimatedDefaultTextStyle(
                                duration: const Duration(milliseconds: 200),
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: _showingLyrics
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  color: _showingLyrics
                                      ? Colors.white
                                      : Colors.white.withValues(alpha: 0.48),
                                ),
                                child: const Text('歌词'),
                              ),
                            ),
                          ),
                        ],
                      )
                    else
                      Text(
                        '正在播放',
                        style: TextStyle(
                          fontSize: 11.5,
                          letterSpacing: 0.8,
                          color: Colors.white.withValues(alpha: 0.68),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Colors.white.withValues(alpha: 0.62),
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '更多操作',
                onPressed: () => _showMoreMenu(song),
                icon: const Icon(
                  Icons.more_horiz_rounded,
                  color: Colors.white,
                  size: 24,
                ),
              ),
            ],
          ),
        ),
      ],
    );

    if (widget.onHeaderDragStart != null && _showingLyrics && lyricsAllowed) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: widget.onHeaderDragStart,
        onVerticalDragUpdate: widget.onHeaderDragUpdate,
        onVerticalDragEnd: widget.onHeaderDragEnd,
        child: headerContent,
      );
    }
    return headerContent;
  }

  Widget _buildCoverStage(
    Song song,
    double coverSize, {
    required bool lyricsAllowed,
  }) {
    return StreamBuilder<PlayerState>(
      stream: widget.playback.playerStateStream,
      initialData: widget.playback.player.playerState,
      builder: (context, snapshot) {
        final state = snapshot.data;
        final isPlaying =
            widget.playback.isQueueLoadedOnPlayer &&
            (state?.playing ?? false) &&
            state?.processingState != ProcessingState.completed;

        final dragOpacity = (1.0 - (_coverDragDx.abs() / 260.0)).clamp(
          0.55,
          1.0,
        );

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: lyricsAllowed ? () => _setShowingLyrics(true) : null,
          onHorizontalDragUpdate: (details) {
            setState(() {
              _coverDragDx = (_coverDragDx + details.delta.dx).clamp(
                -140.0,
                140.0,
              );
            });
          },
          onHorizontalDragEnd: (details) {
            final velocity = details.primaryVelocity ?? 0.0;
            final dx = _coverDragDx;
            setState(() {
              _coverDragDx = 0.0;
            });
            if (dx < -54 || velocity < -420) {
              _markManualSlideDirection(1);
              HapticFeedback.lightImpact();
              widget.playback.playNext();
            } else if (dx > 54 || velocity > 420) {
              _markManualSlideDirection(-1);
              HapticFeedback.lightImpact();
              widget.playback.playPrevious(forcePreviousTrack: true);
            }
          },
          onHorizontalDragCancel: () {
            setState(() {
              _coverDragDx = 0.0;
            });
          },
          child: SizedBox(
            height: coverSize + 18,
            child: Center(
              child: AnimatedContainer(
                duration: _coverDragDx == 0
                    ? const Duration(milliseconds: 280)
                    : Duration.zero,
                curve: Curves.easeOutCubic,
                transform: Matrix4.translationValues(_coverDragDx * 0.72, 0, 0),
                child: Opacity(
                  opacity: dragOpacity,
                  child: AnimatedScale(
                    scale: isPlaying ? 1.0 : 0.89,
                    duration: const Duration(milliseconds: 420),
                    curve: Curves.easeOutCubic,
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 460),
                      curve: Curves.easeOutCubic,
                      width: coverSize,
                      height: coverSize,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(22),
                        boxShadow: [
                          BoxShadow(
                            color: _palette.glowColor.withValues(
                              alpha: isPlaying ? 0.36 : 0.14,
                            ),
                            blurRadius: isPlaying ? 38 : 20,
                            spreadRadius: isPlaying ? -4 : -8,
                            offset: Offset(0, isPlaying ? 18 : 10),
                          ),
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.45),
                            blurRadius: 24,
                            offset: const Offset(0, 12),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(22),
                        child: AnimatedSwitcher(
                          duration: const Duration(milliseconds: 340),
                          switchInCurve: Curves.easeOutCubic,
                          switchOutCurve: Curves.easeInCubic,
                          transitionBuilder: (child, animation) {
                            final isIncoming =
                                child.key == ValueKey('cover-${song.id}');
                            final beginX = isIncoming
                                ? _coverSlideDirection * 0.16
                                : -_coverSlideDirection * 0.16;
                            return FadeTransition(
                              opacity: animation,
                              child: SlideTransition(
                                position: Tween<Offset>(
                                  begin: Offset(beginX, 0),
                                  end: Offset.zero,
                                ).animate(animation),
                                child: child,
                              ),
                            );
                          },
                          child: CachedCoverImage(
                            key: ValueKey('cover-${song.id}'),
                            imageUrl: song.imageUrl,
                            width: coverSize,
                            height: coverSize,
                            fit: BoxFit.cover,
                            errorWidget: Container(
                              width: coverSize,
                              height: coverSize,
                              color: Colors.white.withValues(alpha: 0.10),
                              child: const Icon(
                                Icons.music_note_rounded,
                                size: 64,
                                color: Colors.white54,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSongMetaRow(Song song) {
    final favored = _isFavorite(song);
    final tags = <String>[
      if (song.category.isNotEmpty) song.category,
      if (song.bpm != null && song.bpm!.isNotEmpty) 'BPM ${song.bpm}',
      if (song.gameVersion.isNotEmpty) song.gameVersion,
    ];

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 260),
            layoutBuilder: (currentChild, previousChildren) => Stack(
              alignment: Alignment.centerLeft,
              children: [
                ...previousChildren,
                if (currentChild != null) currentChild,
              ],
            ),
            child: Column(
              key: ValueKey('meta-${song.id}'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _MarqueeText(
                  key: ValueKey('title-${song.id}'),
                  text: song.title,
                  style: const TextStyle(
                    fontSize: 22,
                    height: 1.2,
                    fontWeight: FontWeight.w800,
                    color: Colors.white,
                    letterSpacing: -0.2,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  song.artist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    color: Colors.white.withValues(alpha: 0.72),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (tags.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (int i = 0; i < tags.length; i++) ...[
                          if (i > 0) const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              tags[i],
                              maxLines: 1,
                              softWrap: false,
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.white.withValues(alpha: 0.76),
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        ScaleTransition(
          scale: _favBounceScale,
          child: IconButton(
            tooltip: favored ? '取消收藏' : '收藏歌曲',
            onPressed: () => _toggleFavorite(song),
            iconSize: 28,
            icon: Icon(
              favored ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              color: favored
                  ? const Color(0xFFFF5E7E)
                  : Colors.white.withValues(alpha: 0.80),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTransportControls() {
    final mode = widget.playback.playMode;
    final isModeHighlighted = mode != PlaybackPlayMode.sequence;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        IconButton(
          tooltip: MusicPlaybackController.playModeLabel(mode),
          onPressed: () {
            HapticFeedback.selectionClick();
            widget.playback.cyclePlayMode();
          },
          icon: Icon(
            _playModeIcon(mode),
            size: 24,
            color: isModeHighlighted
                ? _palette.accentColor
                : Colors.white.withValues(alpha: 0.65),
          ),
        ),
        IconButton(
          tooltip: '上一首',
          onPressed: () {
            _markManualSlideDirection(-1);
            HapticFeedback.lightImpact();
            widget.playback.playPrevious();
          },
          iconSize: 38,
          icon: const Icon(Icons.skip_previous_rounded, color: Colors.white),
        ),
        _PrimaryPlayPauseButton(
          playback: widget.playback,
          accentColor: _palette.accentColor,
        ),
        IconButton(
          tooltip: '下一首',
          onPressed: () {
            _markManualSlideDirection(1);
            HapticFeedback.lightImpact();
            widget.playback.playNext();
          },
          iconSize: 38,
          icon: const Icon(Icons.skip_next_rounded, color: Colors.white),
        ),
        IconButton(
          tooltip: '播放队列',
          onPressed: () {
            showMusicQueueSheet(
              context,
              playback: widget.playback,
              darkSurface: true,
            );
          },
          icon: Icon(
            Icons.queue_music_rounded,
            size: 24,
            color: Colors.white.withValues(alpha: 0.85),
          ),
        ),
      ],
    );
  }

  Widget _buildMiniLyricPreview() {
    final doc = _lyricsDoc;
    if (doc == null || !doc.hasLyrics || !doc.isSynced || doc.freeScrollPreferred) {
      return const SizedBox.shrink();
    }
    final active = widget.playback.isQueueLoadedOnPlayer;

    return StreamBuilder<Duration>(
      stream: widget.playback.positionStream,
      initialData: active ? widget.playback.player.position : Duration.zero,
      builder: (context, posSnap) {
        final pos = active ? (posSnap.data ?? Duration.zero) : Duration.zero;
        final idx = doc.activeLineIndexAt(pos);
        final line = idx >= 0 && idx < doc.lines.length
            ? doc.lines[idx]
            : doc.lines.first;
        final trans = _showTranslation ? line.translation : null;

        return Padding(
          padding: const EdgeInsets.only(top: 10),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _setShowingLyrics(true),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              layoutBuilder: (currentChild, previousChildren) => Stack(
                alignment: Alignment.centerLeft,
                children: [
                  ...previousChildren,
                  if (currentChild != null) currentChild,
                ],
              ),
              child: Column(
                key: ValueKey('mini-lyric-${line.text}-$trans'),
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    line.text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: Colors.white.withValues(alpha: 0.86),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  if (trans != null && trans.trim().isNotEmpty)
                    Text(
                      trans.trim(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Colors.white.withValues(alpha: 0.56),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildLyricsCompactHeader(Song song) {
    final favored = _isFavorite(song);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 2, 10, 6),
      child: Row(
        children: [
          GestureDetector(
            onTap: () => _setShowingLyrics(false),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: CachedCoverImage(
                imageUrl: song.imageUrl,
                width: 40,
                height: 40,
                memCacheWidth: 96,
                memCacheHeight: 96,
                fit: BoxFit.cover,
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _setShowingLyrics(false),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _MarqueeText(
                    key: ValueKey('lyrics-title-${song.id}'),
                    text: song.title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    song.artist,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      color: Colors.white.withValues(alpha: 0.68),
                    ),
                  ),
                ],
              ),
            ),
          ),
          ScaleTransition(
            scale: _favBounceScale,
            child: IconButton(
              tooltip: favored ? '取消收藏' : '收藏歌曲',
              onPressed: () => _toggleFavorite(song),
              iconSize: 22,
              icon: Icon(
                favored
                    ? Icons.favorite_rounded
                    : Icons.favorite_border_rounded,
                color: favored
                    ? const Color(0xFFFF5E7E)
                    : Colors.white.withValues(alpha: 0.78),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildUtilityBar(
    Song song, {
    required ActiveTrackSourceInfo? sourceInfo,
  }) {
    final speed = widget.playback.playbackSpeed;
    final isCustomSpeed = (speed - 1.0).abs() >= 0.01;
    final speedLabel = isCustomSpeed
        ? '${speed.toStringAsFixed(speed == speed.truncateToDouble() ? 1 : 2)}x'
        : '倍速';

    final isFull = sourceInfo?.kind == AudioTrackKind.full;
    final isResolving = sourceInfo?.isResolving ?? false;
    final sourceLabel = isResolving
        ? '匹配完整版...'
        : (isFull ? (sourceInfo?.providerLabel ?? '完整版') : '舞萌原版');

    return ValueListenableBuilder<SleepTimerState>(
      valueListenable: widget.playback.sleepTimerState,
      builder: (context, timerState, _) {
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: _UtilityPillButton(
                icon: isFull
                    ? Icons.high_quality_rounded
                    : Icons.swap_horiz_rounded,
                label: sourceLabel,
                highlighted: isFull || isResolving,
                accentColor: _palette.accentColor,
                onTap: () {
                  HapticFeedback.selectionClick();
                  showMusicAudioSourceSheet(
                    context,
                    song: song,
                    playback: widget.playback,
                    accentColor: _palette.accentColor,
                  );
                },
              ),
            ),
            const SizedBox(width: 6),
            _UtilityPillButton(
              icon: Icons.speed_rounded,
              label: speedLabel,
              highlighted: isCustomSpeed,
              accentColor: _palette.accentColor,
              onTap: _showSpeedPicker,
            ),
            const SizedBox(width: 6),
            _UtilityPillButton(
              icon: timerState.isActive
                  ? Icons.bedtime_rounded
                  : Icons.bedtime_outlined,
              label: timerState.shortLabel,
              highlighted: timerState.isActive,
              accentColor: _palette.accentColor,
              onTap: _showSleepTimerPicker,
            ),
            const SizedBox(width: 6),
            _UtilityPillButton(
              icon: Icons.library_music_outlined,
              label: '谱面',
              highlighted: false,
              accentColor: _palette.accentColor,
              onTap: () => _openSongDetail(song),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: widget.playback.stateRevision,
      builder: (context, _, __) {
        return ValueListenableBuilder<ActiveTrackSourceInfo?>(
          valueListenable: widget.playback.activeTrackSource,
          builder: (context, _, ___) {
            final song = widget.playback.displaySong;
            final index = widget.playback.displayIndex;
            final sourceInfo = widget.playback.currentTrackSourceInfo;
            final lyricsAllowed = sourceInfo?.supportsLyrics ?? false;
            final effectiveShowingLyrics = lyricsAllowed && _showingLyrics;

            _syncPalette(song);
            _syncLyrics(song, sourceInfo);
            _trackSlideDirection(song, index);

            return Stack(
              fit: StackFit.expand,
              children: [
                _buildAmbientBackground(song),
                SafeArea(
                  top: widget.isFullScreen,
                  bottom: widget.isFullScreen,
                  child: song == null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.headphones_rounded,
                                size: 56,
                                color: Colors.white.withValues(alpha: 0.45),
                              ),
                              const SizedBox(height: 14),
                              Text(
                                '当前没有正在播放的歌曲',
                                style: TextStyle(
                                  fontSize: 15,
                                  color: Colors.white.withValues(alpha: 0.72),
                                ),
                              ),
                            ],
                          ),
                        )
                      : LayoutBuilder(
                          builder: (context, constraints) {
                            final availableW = constraints.maxWidth;
                            final availableH = constraints.maxHeight;
                            final compact = availableH < 560;
                            final horizontalPadding = (availableW * 0.068)
                                .clamp(18.0, 30.0);
                            final coverSize = math
                                .min(
                                  availableW - horizontalPadding * 2 - 12,
                                  (availableH * (compact ? 0.30 : 0.36)).clamp(
                                    136.0,
                                    312.0,
                                  ),
                                )
                                .clamp(120.0, 312.0);

                            final coverBody = Padding(
                              padding: EdgeInsets.fromLTRB(
                                horizontalPadding,
                                0,
                                horizontalPadding,
                                compact ? 12 : 18,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                mainAxisSize: compact
                                    ? MainAxisSize.min
                                    : MainAxisSize.max,
                                children: [
                                  if (!compact) const Spacer(flex: 2),
                                  _buildCoverStage(
                                    song,
                                    coverSize,
                                    lyricsAllowed: lyricsAllowed,
                                  ),
                                  if (!compact)
                                    const Spacer(flex: 2)
                                  else
                                    const SizedBox(height: 14),
                                  _buildSongMetaRow(song),
                                  if (!compact && lyricsAllowed)
                                    _buildMiniLyricPreview(),
                                  SizedBox(height: compact ? 14 : 18),
                                  _SeekProgressBar(
                                    playback: widget.playback,
                                    accentColor: _palette.accentColor,
                                  ),
                                  SizedBox(height: compact ? 8 : 14),
                                  _buildTransportControls(),
                                  SizedBox(height: compact ? 10 : 16),
                                  _buildUtilityBar(
                                    song,
                                    sourceInfo: sourceInfo,
                                  ),
                                  if (!compact) const Spacer(flex: 1),
                                ],
                              ),
                            );

                            final lyricsBody = Column(
                              children: [
                                _buildLyricsCompactHeader(song),
                                Expanded(
                                  child: MusicLyricsView(
                                    song: song,
                                    playback: widget.playback,
                                    document: _lyricsDoc,
                                    loading: _lyricsLoading,
                                    accentColor: _palette.accentColor,
                                    showTranslation: _showTranslation,
                                    onToggleTranslation: (show) {
                                      setState(() => _showTranslation = show);
                                      LyricsService.instance
                                          .setShowTranslationPreference(show);
                                    },
                                    onDocumentUpdated: (doc) {
                                      setState(() {
                                        _lyricsDoc = doc;
                                        _lyricsLoading = false;
                                      });
                                    },
                                    onTapBlankToReturn: () =>
                                        _setShowingLyrics(false),
                                  ),
                                ),
                                Padding(
                                  padding: EdgeInsets.fromLTRB(
                                    horizontalPadding,
                                    4,
                                    horizontalPadding,
                                    compact ? 8 : 14,
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      _SeekProgressBar(
                                        playback: widget.playback,
                                        accentColor: _palette.accentColor,
                                      ),
                                      const SizedBox(height: 6),
                                      _buildTransportControls(),
                                    ],
                                  ),
                                ),
                              ],
                            );

                            return Column(
                              children: [
                                _buildHeader(
                                  song,
                                  lyricsAllowed: lyricsAllowed,
                                ),
                                Expanded(
                                  child: AnimatedSwitcher(
                                    duration: const Duration(milliseconds: 280),
                                    switchInCurve: Curves.easeOutCubic,
                                    switchOutCurve: Curves.easeInCubic,
                                    child: effectiveShowingLyrics
                                        ? KeyedSubtree(
                                            key: const ValueKey('lyrics-pane'),
                                            child: lyricsBody,
                                          )
                                        : KeyedSubtree(
                                            key: const ValueKey('cover-pane'),
                                            child: compact
                                                ? SingleChildScrollView(
                                                    child: coverBody,
                                                  )
                                                : coverBody,
                                          ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _PrimaryPlayPauseButton extends StatefulWidget {
  final MusicPlaybackController playback;
  final Color accentColor;

  const _PrimaryPlayPauseButton({
    required this.playback,
    required this.accentColor,
  });

  @override
  State<_PrimaryPlayPauseButton> createState() =>
      _PrimaryPlayPauseButtonState();
}

class _PrimaryPlayPauseButtonState extends State<_PrimaryPlayPauseButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<PlayerState>(
      stream: widget.playback.playerStateStream,
      initialData: widget.playback.player.playerState,
      builder: (context, snapshot) {
        final state = snapshot.data;
        final active = widget.playback.isQueueLoadedOnPlayer;
        final processing = state?.processingState ?? ProcessingState.idle;
        final isLoading =
            active &&
            (processing == ProcessingState.loading ||
                processing == ProcessingState.buffering);
        final isPlaying =
            active &&
            (state?.playing ?? false) &&
            processing != ProcessingState.completed;

        return GestureDetector(
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: () {
            HapticFeedback.mediumImpact();
            widget.playback.togglePlayPause();
          },
          child: AnimatedScale(
            scale: _pressed ? 0.91 : 1.0,
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOut,
            child: Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: widget.accentColor.withValues(alpha: 0.35),
                    blurRadius: 22,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: isLoading
                  ? const SizedBox(
                      width: 28,
                      height: 28,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.8,
                        color: Color(0xFF141824),
                      ),
                    )
                  : AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      transitionBuilder: (child, animation) => ScaleTransition(
                        scale: animation,
                        child: FadeTransition(opacity: animation, child: child),
                      ),
                      child: Icon(
                        isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        key: ValueKey(isPlaying),
                        size: 38,
                        color: const Color(0xFF141824),
                      ),
                    ),
            ),
          ),
        );
      },
    );
  }
}

/// 毫秒级高精度进度条（含已缓冲轨道 + 无抖动三段式拖拽）。
class _SeekProgressBar extends StatefulWidget {
  final MusicPlaybackController playback;
  final Color accentColor;

  const _SeekProgressBar({
    required this.playback,
    required this.accentColor,
  });

  @override
  State<_SeekProgressBar> createState() => _SeekProgressBarState();
}

class _SeekProgressBarState extends State<_SeekProgressBar> {
  bool _isDragging = false;
  double _dragMs = 0.0;
  bool _postSeekHold = false;
  Timer? _postSeekTimer;

  @override
  void dispose() {
    _postSeekTimer?.cancel();
    super.dispose();
  }

  String _formatDuration(Duration duration) {
    final totalSeconds = duration.inSeconds.clamp(0, 359999);
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  void _beginDrag(double targetMs) {
    _postSeekTimer?.cancel();
    _postSeekHold = false;
    setState(() {
      _isDragging = true;
      _dragMs = targetMs;
    });
    HapticFeedback.selectionClick();
  }

  void _updateDrag(double targetMs) {
    setState(() {
      _dragMs = targetMs;
    });
  }

  Future<void> _commitSeek(double targetMs) async {
    setState(() {
      _isDragging = false;
      _postSeekHold = true;
      _dragMs = targetMs;
    });
    _postSeekTimer?.cancel();
    _postSeekTimer = Timer(const Duration(milliseconds: 220), () {
      if (mounted) {
        setState(() {
          _postSeekHold = false;
        });
      }
    });
    await widget.playback.seek(Duration(milliseconds: targetMs.round()));
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.playback.isQueueLoadedOnPlayer;

    return StreamBuilder<Duration?>(
      stream: widget.playback.durationStream,
      initialData: active ? widget.playback.player.duration : Duration.zero,
      builder: (context, durSnap) {
        final duration = active
            ? (durSnap.data ?? Duration.zero)
            : Duration.zero;
        final totalMs = duration.inMilliseconds.toDouble();

        return StreamBuilder<Duration>(
          stream: widget.playback.bufferedPositionStream,
          initialData: active
              ? widget.playback.player.bufferedPosition
              : Duration.zero,
          builder: (context, bufSnap) {
            final buffered = active
                ? (bufSnap.data ?? Duration.zero)
                : Duration.zero;

            return StreamBuilder<Duration>(
              stream: widget.playback.positionStream,
              initialData: active
                  ? widget.playback.player.position
                  : Duration.zero,
              builder: (context, posSnap) {
                final livePos = active
                    ? (posSnap.data ?? Duration.zero)
                    : Duration.zero;
                final currentMs = (_isDragging || _postSeekHold)
                    ? _dragMs.clamp(0.0, totalMs > 0 ? totalMs : 0.0)
                    : livePos.inMilliseconds.toDouble().clamp(
                        0.0,
                        totalMs > 0 ? totalMs : 0.0,
                      );

                final displayPos = Duration(milliseconds: currentMs.round());
                final progress = totalMs > 0
                    ? (currentMs / totalMs).clamp(0.0, 1.0)
                    : 0.0;
                final bufferedFraction = totalMs > 0
                    ? (buffered.inMilliseconds / totalMs).clamp(0.0, 1.0)
                    : 0.0;

                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final trackWidth = constraints.maxWidth;
                        double dxToMs(double dx) {
                          if (trackWidth <= 0 || totalMs <= 0) return 0.0;
                          return ((dx / trackWidth).clamp(0.0, 1.0)) * totalMs;
                        }

                        final trackHeight = _isDragging ? 6.0 : 4.0;
                        final thumbRadius = _isDragging ? 7.5 : 5.5;

                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTapDown: totalMs > 0
                              ? (details) {
                                  final ms = dxToMs(details.localPosition.dx);
                                  HapticFeedback.selectionClick();
                                  _commitSeek(ms);
                                }
                              : null,
                          onHorizontalDragStart: totalMs > 0
                              ? (details) =>
                                    _beginDrag(dxToMs(details.localPosition.dx))
                              : null,
                          onHorizontalDragUpdate: totalMs > 0
                              ? (details) => _updateDrag(
                                  dxToMs(details.localPosition.dx),
                                )
                              : null,
                          onHorizontalDragEnd: totalMs > 0
                              ? (_) => _commitSeek(_dragMs)
                              : null,
                          onHorizontalDragCancel: () {
                            if (_isDragging) {
                              setState(() => _isDragging = false);
                            }
                          },
                          child: SizedBox(
                            height: 28,
                            child: Stack(
                              alignment: Alignment.centerLeft,
                              clipBehavior: Clip.none,
                              children: [
                                // 底轨
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 140),
                                  height: trackHeight,
                                  width: trackWidth,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                                // 已缓冲轨
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 140),
                                  height: trackHeight,
                                  width: trackWidth * bufferedFraction,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.30),
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                ),
                                // 已播放轨
                                AnimatedContainer(
                                  duration: const Duration(milliseconds: 140),
                                  height: trackHeight,
                                  width: trackWidth * progress,
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(999),
                                    boxShadow: _isDragging
                                        ? [
                                            BoxShadow(
                                              color: widget.accentColor
                                                  .withValues(alpha: 0.6),
                                              blurRadius: 8,
                                            ),
                                          ]
                                        : null,
                                  ),
                                ),
                                // 滑块圆点
                                Positioned(
                                  left: (trackWidth * progress - thumbRadius)
                                      .clamp(
                                        0.0,
                                        math.max(
                                          0.0,
                                          trackWidth - thumbRadius * 2,
                                        ),
                                      ),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 140),
                                    width: thumbRadius * 2,
                                    height: thumbRadius * 2,
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      shape: BoxShape.circle,
                                      boxShadow: [
                                        BoxShadow(
                                          color: Colors.black.withValues(
                                            alpha: 0.35,
                                          ),
                                          blurRadius: 6,
                                          offset: const Offset(0, 2),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 2),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _formatDuration(displayPos),
                          style: TextStyle(
                            fontSize: 12,
                            color: _isDragging
                                ? Colors.white
                                : Colors.white.withValues(alpha: 0.64),
                            fontWeight: _isDragging
                                ? FontWeight.w600
                                : FontWeight.w400,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        Text(
                          _formatDuration(duration),
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.white.withValues(alpha: 0.64),
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }
}

/// 单行歌名跑马灯：未溢出时保持静止单行显示，超出可用宽度后平滑循环滚动并带边缘渐隐。
class _MarqueeText extends StatefulWidget {
  static const double _gap = 44.0;
  static const double _velocity = 34.0;
  static const Duration _pauseDuration = Duration(milliseconds: 1400);

  final String text;
  final TextStyle style;

  const _MarqueeText({super.key, required this.text, required this.style});

  @override
  State<_MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<_MarqueeText>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _isAnimating = false;
  int _configuredTotalMs = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this);
  }

  @override
  void didUpdateWidget(covariant _MarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text || oldWidget.style != widget.style) {
      _controller.stop();
      _controller.value = 0.0;
      _isAnimating = false;
      _configuredTotalMs = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _syncAnimation(bool shouldScroll, int totalMs) {
    if (!shouldScroll) {
      if (_isAnimating || _controller.isAnimating || _controller.value != 0.0) {
        _isAnimating = false;
        _configuredTotalMs = 0;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _controller.stop();
          _controller.value = 0.0;
        });
      }
      return;
    }

    if (_isAnimating && _configuredTotalMs == totalMs) return;
    _isAnimating = true;
    _configuredTotalMs = totalMs;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isAnimating) return;
      _controller.duration = Duration(milliseconds: totalMs);
      _controller.repeat();
    });
  }

  @override
  Widget build(BuildContext context) {
    final textDirection = Directionality.of(context);
    final textScaler = MediaQuery.textScalerOf(context);
    final resolvedStyle = DefaultTextStyle.of(
      context,
    ).style.merge(widget.style);

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.maxWidth;
        if (!maxWidth.isFinite || maxWidth <= 0) {
          _syncAnimation(false, 0);
          return Text(
            widget.text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: widget.style,
          );
        }

        final painter = TextPainter(
          text: TextSpan(text: widget.text, style: resolvedStyle),
          maxLines: 1,
          textDirection: textDirection,
          textScaler: textScaler,
        )..layout();
        final textWidth = painter.width;
        final lineHeight = painter.height;
        painter.dispose();

        final shouldScroll = textWidth > maxWidth + 0.5;
        if (!shouldScroll) {
          _syncAnimation(false, 0);
          return Text(
            widget.text,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.clip,
            style: widget.style,
          );
        }

        final travelDistance = textWidth + _MarqueeText._gap;
        final pauseMs = _MarqueeText._pauseDuration.inMilliseconds;
        final scrollMs = (travelDistance / _MarqueeText._velocity * 1000)
            .round()
            .clamp(1600, 30000);
        final totalMs = pauseMs + scrollMs;
        final pauseFraction = pauseMs / totalMs;
        _syncAnimation(true, totalMs);

        final fadeFraction = (14.0 / maxWidth).clamp(0.03, 0.12);

        return SizedBox(
          width: maxWidth,
          height: lineHeight,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, child) {
              final v = _controller.value;
              final progress = v <= pauseFraction
                  ? 0.0
                  : ((v - pauseFraction) / (1.0 - pauseFraction)).clamp(
                      0.0,
                      1.0,
                    );
              final offset = progress * travelDistance;
              final showLeftFade = offset > 1.0;

              return ShaderMask(
                shaderCallback: (bounds) => LinearGradient(
                  colors: [
                    showLeftFade ? Colors.transparent : Colors.white,
                    Colors.white,
                    Colors.white,
                    Colors.transparent,
                  ],
                  stops: [
                    0.0,
                    showLeftFade ? fadeFraction : 0.0,
                    1.0 - fadeFraction,
                    1.0,
                  ],
                ).createShader(bounds),
                blendMode: BlendMode.dstIn,
                child: ClipRect(
                  child: OverflowBox(
                    alignment: Alignment.centerLeft,
                    minWidth: 0,
                    maxWidth: double.infinity,
                    minHeight: lineHeight,
                    maxHeight: lineHeight,
                    child: Transform.translate(
                      offset: Offset(-offset, 0),
                      child: child,
                    ),
                  ),
                ),
              );
            },
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.text,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.visible,
                  style: widget.style,
                ),
                const SizedBox(width: _MarqueeText._gap),
                ExcludeSemantics(
                  child: Text(
                    widget.text,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                    style: widget.style,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _UtilityPillButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool highlighted;
  final Color accentColor;
  final VoidCallback onTap;

  const _UtilityPillButton({
    required this.icon,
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
          ? accentColor.withValues(alpha: 0.16)
          : Colors.white.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: highlighted ? FontWeight.w700 : FontWeight.w500,
                    color: fg,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 独立路由入口，保持对外兼容性。
class MusicPlayerPage extends StatelessWidget {
  const MusicPlayerPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0D14),
      body: ResponsivePageFrame(
        maxWidth: 720,
        child: MusicPlayerPanel(
          playback: MusicPlaybackController.instance,
          isFullScreen: true,
          onCollapse: () => Navigator.of(context).maybePop(),
        ),
      ),
    );
  }
}
