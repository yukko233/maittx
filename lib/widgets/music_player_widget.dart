import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'dart:async';
import 'package:maittx/services/song/music_playback_controller.dart';
import 'package:maittx/services/song/song_parser_service.dart';
import 'package:maittx/services/cache/cache_manager.dart';

class MusicPlayerWidget extends StatefulWidget {
  final String musicUrl;
  final String songTitle;
  final String songArtist;
  final String? artworkUrl;

  const MusicPlayerWidget({
    super.key,
    required this.musicUrl,
    required this.songTitle,
    required this.songArtist,
    this.artworkUrl,
  });

  /// 停止所有预览播放（由听歌页调用以接管播放器）
  static Future<void> stopPreviewPlayback() async {
    await MusicPlaybackController.instance.player.stop();
  }

  @override
  State<MusicPlayerWidget> createState() => _MusicPlayerWidgetState();
}

class _MusicPlayerWidgetState extends State<MusicPlayerWidget>
    with SingleTickerProviderStateMixin {
  AudioPlayer get _player => MusicPlaybackController.instance.player;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<PlayerState>? _playerStateSub;
  StreamSubscription<ProcessingState>? _processingStateSub;
  bool _isPlaying = false;
  Duration _duration = Duration.zero;
  Duration _position = Duration.zero;
  bool _uiSyncEnabled = false;
  String? _loadedMusicUrl;

  AnimationController? _progressAnimController;
  double _animatedProgress = 0.0;
  bool _isDragging = false;
  bool _seekingAfterDrag = false;

  double _getProgressRatio() {
    if (_duration.inMilliseconds <= 0) return 0.0;
    return (_position.inMilliseconds / _duration.inMilliseconds).clamp(
      0.0,
      1.0,
    );
  }

  void _updateProgress(double newProgress, {bool animate = true}) {
    if (!mounted || _progressAnimController == null) return;
    newProgress = newProgress.clamp(0.0, 1.0);
    if (animate) {
      _progressAnimController!.animateTo(newProgress);
    } else {
      _progressAnimController!.value = newProgress;
      _animatedProgress = newProgress;
    }
  }

  void _handleSeek(double localX, double areaWidth) {
    final double ratio = (localX / areaWidth).clamp(0.0, 1.0);
    _updateProgress(ratio, animate: false);
    if (_duration.inMilliseconds > 0) {
      setState(() {
        _position = Duration(
          milliseconds: (ratio * _duration.inMilliseconds).round(),
        );
      });
      _player.seek(
        Duration(milliseconds: (ratio * _duration.inMilliseconds).round()),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    _progressAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    )..addListener(() {
      if (mounted) {
        setState(() {
          _animatedProgress = _progressAnimController!.value;
        });
      }
    });
    _setupSubscriptions();
    _isPlaying = false;
    _duration = Duration.zero;
    _position = Duration.zero;

    // 检查播放器是否已经在播放当前歌曲，如果是则同步状态
    _syncWithCurrentPlayback();
  }

  /// 判断播放器当前是否正在播放本widget对应的歌曲
  bool _isCurrentPlaybackForThisSong() {
    final controller = MusicPlaybackController.instance;
    // 预览模式（playUri）：检查 previewMusicUrl 是否匹配
    if (controller.previewMusicUrl != null) {
      return controller.previewMusicUrl == widget.musicUrl;
    }
    // 列表模式（setPlaylist）：检查当前播放歌曲的 musicUrl 是否匹配
    final song = controller.currentSong;
    if (song != null) {
      final songMusicUrl = SongParserService.buildMusicUrl(
        song.id,
        song.gameVersion,
      );
      return songMusicUrl == widget.musicUrl;
    }
    return false;
  }

  /// 检查播放器当前是否已加载本widget对应的歌曲，如果是则同步UI状态
  void _syncWithCurrentPlayback() {
    if (!_isCurrentPlaybackForThisSong()) return;

    final currentPlayer = MusicPlaybackController.instance.player;
    final currentDuration = currentPlayer.duration;
    if (currentDuration != null && currentDuration.inMilliseconds > 0) {
      _uiSyncEnabled = true;
      _isPlaying = currentPlayer.playing;
      _duration = currentDuration;
      _position = currentPlayer.position;
      _loadedMusicUrl = widget.musicUrl;
      _updateProgress(_getProgressRatio(), animate: false);
    }
  }

  void _setupSubscriptions() {
    _durationSub?.cancel();
    _positionSub?.cancel();
    _playerStateSub?.cancel();
    _processingStateSub?.cancel();

    // 监听播放完成
    _processingStateSub = _player.processingStateStream.listen((state) {
      if (!mounted || !_uiSyncEnabled) return;
      if (state == ProcessingState.completed) {
        setState(() {
          _isPlaying = false;
          _position = Duration.zero;
        });
        _updateProgress(0.0, animate: false);
      }
    });

    _durationSub = _player.durationStream.listen(
      (duration) {
        if (mounted && _uiSyncEnabled) {
          setState(() => _duration = duration ?? Duration.zero);
        }
      },
      onError: (_) {
        if (mounted && _uiSyncEnabled) {
          setState(() => _duration = Duration.zero);
        }
      },
    );

    _positionSub = _player.positionStream.listen(
      (position) {
        if (!mounted) return;
        try {
          if (!_uiSyncEnabled) return;
          if (_isDragging || _seekingAfterDrag) return;
          _position = position;
          _updateProgress(_getProgressRatio());
        } catch (_) {}
      },
      onError: (_) {
        if (!mounted) return;
        try {
          if (_uiSyncEnabled && !_isDragging && !_seekingAfterDrag) {
            setState(() => _position = Duration.zero);
            _updateProgress(0.0);
          }
        } catch (_) {}
      },
    );

    // 响应式监听播放状态：当播放源切换时自动检测是否匹配当前歌曲
    _playerStateSub = _player.playerStateStream.listen(
      (playerState) {
        if (!mounted) return;
        final shouldSync = _isCurrentPlaybackForThisSong();
        if (shouldSync != _uiSyncEnabled) {
          _uiSyncEnabled = shouldSync;
          if (shouldSync) {
            // 刚匹配到当前歌曲，同步播放器状态
            setState(() {
              _isPlaying = playerState.playing;
              _duration = _player.duration ?? Duration.zero;
              _position = _player.position;
              _loadedMusicUrl = widget.musicUrl;
            });
            _updateProgress(_getProgressRatio());
          } else {
            // 不再匹配，重置UI
            setState(() {
              _isPlaying = false;
              _duration = Duration.zero;
              _position = Duration.zero;
              _loadedMusicUrl = null;
            });
            _updateProgress(0.0);
          }
        } else if (_uiSyncEnabled) {
          setState(() => _isPlaying = playerState.playing);
        }
      },
      onError: (_) {
        if (mounted) {
          setState(() {
            _isPlaying = false;
            if (_uiSyncEnabled && !_isCurrentPlaybackForThisSong()) {
              _uiSyncEnabled = false;
              _duration = Duration.zero;
              _position = Duration.zero;
              _loadedMusicUrl = null;
            }
          });
        }
      },
    );
  }

  Future<void> _togglePlayPause() async {
    // 正在播放同一首歌 → 暂停
    if (_player.playing && _loadedMusicUrl == widget.musicUrl) {
      try {
        await _player.pause();
      } catch (e) {
        debugPrint('暂停失败: $e');
      }
      return;
    }

    // 已加载同一首歌但暂停中 → 恢复播放
    if (_loadedMusicUrl == widget.musicUrl && !_player.playing) {
      try {
        await _player.play();
      } catch (e) {
        debugPrint('恢复播放失败: $e');
      }
      return;
    }

    try {
      // 优先本地缓存
      final cachedFile = await CustomCacheManager.getCachedMusicFile(
        widget.musicUrl,
      );
      final sourceUri =
          cachedFile != null ? cachedFile.uri : Uri.parse(widget.musicUrl);

      await MusicPlaybackController.instance.playUri(
        sourceUri,
        title: widget.songTitle,
        artist: widget.songArtist,
        artUri:
            (widget.artworkUrl != null && widget.artworkUrl!.isNotEmpty)
                ? Uri.parse(widget.artworkUrl!)
                : null,
        musicUrl: widget.musicUrl,
      );
      _loadedMusicUrl = widget.musicUrl;
      _uiSyncEnabled = true;
      // 直接从播放器同步状态，避免等stream导致进度显示延迟
      if (mounted) {
        setState(() {
          _isPlaying = _player.playing;
          _duration = _player.duration ?? Duration.zero;
          _position = _player.position;
        });
        _updateProgress(_getProgressRatio());
      }

      // 后台缓存（捕获异常避免404等网络错误导致闪退）
      if (cachedFile == null) {
        CustomCacheManager.getMusicFile(
          widget.musicUrl,
        ).then((_) {}).catchError((e) {
          debugPrint('后台缓存音乐失败: ${widget.musicUrl}, 错误: $e');
        });
      }
    } catch (e) {
      _uiSyncEnabled = false;
      _loadedMusicUrl = null;
      if (mounted) setState(() => _isPlaying = false);
      Fluttertoast.showToast(msg: '播放失败: $e');
      debugPrint('音乐播放错误: $e');
    }
  }

  String _formatDuration(Duration duration) {
    final minutes = duration.inMinutes;
    final seconds = duration.inSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  void dispose() {
    // 先取消所有stream订阅，防止回调中操作已销毁的state
    _durationSub?.cancel();
    _positionSub?.cancel();
    _playerStateSub?.cancel();
    _processingStateSub?.cancel();
    _progressAnimController?.dispose();
    // 退出详情页时，如果正在播放本widget对应的预览歌曲，则停止播放并清除预览状态
    final controller = MusicPlaybackController.instance;
    if (controller.previewMusicUrl == widget.musicUrl) {
      controller.player.stop();
      controller.clearPreview();
    }
    _uiSyncEnabled = false;
    _isPlaying = false;
    _duration = Duration.zero;
    _position = Duration.zero;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        children: [
          GestureDetector(
            onTap: _togglePlayPause,
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                shape: BoxShape.circle,
              ),
              child: Icon(
                _isPlaying ? Icons.pause : Icons.play_arrow,
                color: Colors.white,
                size: 14,
              ),
            ),
          ),
          const SizedBox(width: 6.0),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final double areaWidth = constraints.maxWidth;
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown:
                      _uiSyncEnabled
                          ? (details) =>
                              _handleSeek(details.localPosition.dx, areaWidth)
                          : null,
                  onHorizontalDragStart:
                      _uiSyncEnabled ? (_) => _isDragging = true : null,
                  onHorizontalDragUpdate:
                      _uiSyncEnabled
                          ? (details) =>
                              _handleSeek(details.localPosition.dx, areaWidth)
                          : null,
                  onHorizontalDragEnd:
                      _isDragging
                          ? (_) {
                            _isDragging = false;
                            _seekingAfterDrag = true;
                            Future.delayed(
                              const Duration(milliseconds: 300),
                              () {
                                if (mounted) _seekingAfterDrag = false;
                              },
                            );
                          }
                          : null,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        height: 20.0,
                        child: Center(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: SizedBox(
                              height: 6,
                              child: Stack(
                                children: [
                                  Container(
                                    color:
                                        theme
                                            .colorScheme
                                            .surfaceContainerHighest,
                                  ),
                                  if (_animatedProgress > 0)
                                    Container(
                                      width:
                                          areaWidth *
                                          _animatedProgress.clamp(0.0, 1.0),
                                      decoration: BoxDecoration(
                                        color: theme.colorScheme.primary,
                                        borderRadius: BorderRadius.circular(3),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 2.0),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2.0),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              _formatDuration(_position),
                              style: const TextStyle(
                                fontSize: 9,
                                color: Colors.grey,
                              ),
                            ),
                            Text(
                              _formatDuration(_duration),
                              style: const TextStyle(
                                fontSize: 9,
                                color: Colors.grey,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
