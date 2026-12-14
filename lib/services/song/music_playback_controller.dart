import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/services/cache/cache_manager.dart';
import 'package:maittx/services/song/full_audio_source_service.dart';
import 'package:maittx/services/song/lyrics_service.dart';
import 'package:maittx/services/song/song_parser_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 当前曲目实际生效的音源状态信息（供 UI 展示音源标签并严格决定是否显示歌词）。
@immutable
class ActiveTrackSourceInfo {
  final String songId;
  final AudioTrackKind kind;
  final String providerLabel;
  final bool isResolving;
  final bool fullVersionUnavailable;
  final String? neteaseSongId;
  final String? inlineLrc;
  final String? resolvedTitle;
  final Duration? resolvedDuration;

  const ActiveTrackSourceInfo({
    required this.songId,
    required this.kind,
    required this.providerLabel,
    this.isResolving = false,
    this.fullVersionUnavailable = false,
    this.neteaseSongId,
    this.inlineLrc,
    this.resolvedTitle,
    this.resolvedDuration,
  });

  /// 只有真正使用完整版音源时才允许显示歌词（落雪舞萌原版一律不显示歌词）。
  bool get supportsLyrics => kind == AudioTrackKind.full;

  factory ActiveTrackSourceInfo.maimaiCut(
    String songId, {
    bool isResolving = false,
    bool fullVersionUnavailable = false,
  }) {
    return ActiveTrackSourceInfo(
      songId: songId,
      kind: AudioTrackKind.maimaiCut,
      providerLabel: '舞萌原版',
      isResolving: isResolving,
      fullVersionUnavailable: fullVersionUnavailable,
    );
  }

  factory ActiveTrackSourceInfo.fromFull(
    String songId,
    ResolvedFullAudioTrack track,
  ) {
    return ActiveTrackSourceInfo(
      songId: songId,
      kind: AudioTrackKind.full,
      providerLabel: track.providerLabel,
      neteaseSongId: track.neteaseSongId,
      inlineLrc: track.inlineLrc,
      resolvedTitle: track.title,
      resolvedDuration: track.duration,
    );
  }
}

/// 主流音乐软件标准的四态播放模式。
enum PlaybackPlayMode {
  repeatAll,
  shuffle,
  repeatOne,
  sequence,
}

/// 睡眠定时关闭选项。
enum SleepTimerMode {
  off,
  minutes15,
  minutes30,
  minutes45,
  minutes60,
  afterCurrentTrack,
}

class SleepTimerState {
  final SleepTimerMode mode;
  final Duration? remaining;

  const SleepTimerState({required this.mode, this.remaining});

  static const SleepTimerState off = SleepTimerState(mode: SleepTimerMode.off);

  bool get isActive => mode != SleepTimerMode.off;

  String get shortLabel {
    switch (mode) {
      case SleepTimerMode.off:
        return '定时';
      case SleepTimerMode.afterCurrentTrack:
        return '播完本曲';
      case SleepTimerMode.minutes15:
      case SleepTimerMode.minutes30:
      case SleepTimerMode.minutes45:
      case SleepTimerMode.minutes60:
        final rem = remaining;
        if (rem == null) return '定时';
        final minutes = rem.inMinutes;
        final seconds = rem.inSeconds % 60;
        return '$minutes:${seconds.toString().padLeft(2, '0')}';
    }
  }
}

class MusicPlaybackController {
  MusicPlaybackController._() {
    _initListeners();
    unawaited(_restorePersistedPreferences());
  }

  static final MusicPlaybackController instance = MusicPlaybackController._();

  static const String _prefLastSongIdKey = 'music_last_played_song_id';
  static const String _prefPlayModeKey = 'music_play_mode';
  static const String _prefSpeedKey = 'music_playback_speed';
  static const String _prefPreferFullVersionKey = 'music_prefer_full_version';

  final AudioPlayer _player = AudioPlayer();

  /// 原始歌单顺序（用于切出随机模式时无损还原）。
  List<Song> _originalQueue = [];

  /// 当前听歌页实际装载在播放器上的线性队列（随机模式下为确定的洗牌序列，
  /// 即使进入详情页/谱面预览也不会被清空）。
  List<Song> _queue = [];
  ConcatenatingAudioSource? _audioSource;
  bool _queueActiveOnPlayer = false;
  String? _lastQueueSongId;
  String _queueSourceLabel = '全部歌曲';
  String? _previewMusicUrl;

  /// 真实播放过的历史歌曲 ID 栈（随机模式下点“上一首”严格回退刚才听过的歌）。
  final List<String> _playHistory = <String>[];
  String? _activeHistorySongId;
  bool _navigatingBackHistory = false;

  /// 严格串行化对 ConcatenatingAudioSource 的修改，彻底杜绝并发 insert/removeAt 导致索引错位。
  Future<void> _slotMutationChain = Future<void>.value();

  /// 代际令牌，防止并发异步切歌/建队互相覆盖。
  int _operationEpoch = 0;

  /// 热替换当前槽位护栏，避免临时 insert+seek+remove 误触发切歌事件。
  bool _mutatingCurrentSlot = false;

  /// 防止同一首歌连续错误回退死循环。
  bool _fallingBackFromError = false;

  /// 已触发过后台缓存的 URL，避免重复请求。
  final Set<String> _cachingUrls = <String>{};

  /// 已缓存映射记录，用于快速判断。
  final Set<String> _localSourceIndicesKey = <String>{};

  /// 当前队列中已实际升级为完整版的槽位映射（song.id -> ResolvedFullAudioTrack）。
  final Map<String, ResolvedFullAudioTrack> _upgradedFullTracks =
      <String, ResolvedFullAudioTrack>{};

  /// 用户手动切回舞萌原版或完整版播报异常的曲目集合。
  final Set<String> _forcedMaimaiCutSongIds = <String>{};

  bool _prefsRestored = false;
  bool _preferFullVersion = true;
  PlaybackPlayMode _playMode = PlaybackPlayMode.repeatAll;
  double _playbackSpeed = 1.0;

  final ValueNotifier<int> stateRevision = ValueNotifier<int>(0);
  final ValueNotifier<SleepTimerState> sleepTimerState =
      ValueNotifier<SleepTimerState>(SleepTimerState.off);
  final ValueNotifier<ActiveTrackSourceInfo?> activeTrackSource =
      ValueNotifier<ActiveTrackSourceInfo?>(null);
  final StreamController<String> _noticeController =
      StreamController<String>.broadcast();

  Timer? _sleepTimer;
  DateTime? _sleepTimerDeadline;
  int? _stopAfterTrackIndex;
  StreamSubscription<int?>? _indexSub;
  StreamSubscription<PlaybackEvent>? _eventSub;
  StreamSubscription<ProcessingState>? _processingSub;

  AudioPlayer get player => _player;

  /// 当前主队列（只读视图）。
  List<Song> get playlist => List.unmodifiable(_queue);

  /// 兼容旧逻辑：仅当播放器当前装载的就是主队列时返回真实在播曲目。
  /// 优先按底层正在播放的 MediaItem.id 强绑定查找，物理杜绝“放 A 显示 B”。
  Song? get currentSong {
    if (!_queueActiveOnPlayer) return null;
    final tag = _player.sequenceState?.currentSource?.tag;
    if (tag is MediaItem && tag.id.isNotEmpty) {
      for (final song in _queue) {
        if (song.id == tag.id) return song;
      }
    }
    final index = _player.currentIndex;
    if (index == null || index < 0 || index >= _queue.length) return null;
    return _queue[index];
  }

  /// 供听歌页 UI 展示的当前曲目（即便刚从详情页试听返回，也保留听歌页上次的曲目）。
  Song? get displaySong {
    final active = currentSong;
    if (active != null) return active;
    if (_queue.isEmpty) return null;
    if (_lastQueueSongId != null) {
      for (final song in _queue) {
        if (song.id == _lastQueueSongId) return song;
      }
    }
    return _queue.first;
  }

  /// 供听歌页 UI 使用的当前队列索引（与 currentSong 强一致）。
  int? get displayIndex {
    final song = displaySong;
    if (song != null) {
      final found = _queue.indexWhere((item) => item.id == song.id);
      if (found >= 0) return found;
    }
    if (_queueActiveOnPlayer) {
      final index = _player.currentIndex;
      if (index != null && index >= 0 && index < _queue.length) {
        return index;
      }
    }
    return null;
  }

  String get queueSourceLabel => _queueSourceLabel;
  bool get isQueueLoadedOnPlayer => _queueActiveOnPlayer;
  bool get preferFullVersion => _preferFullVersion;
  PlaybackPlayMode get playMode => _playMode;
  double get playbackSpeed => _playbackSpeed;

  /// 当前展示曲目的音源信息（若尚未初始化，按落雪舞萌原版占位返回）。
  ActiveTrackSourceInfo? get currentTrackSourceInfo {
    final song = displaySong;
    if (song == null) return null;
    final current = activeTrackSource.value;
    if (current != null && current.songId == song.id) {
      return current;
    }
    final upgraded = _upgradedFullTracks[song.id];
    if (upgraded != null) {
      return ActiveTrackSourceInfo.fromFull(song.id, upgraded);
    }
    return ActiveTrackSourceInfo.maimaiCut(song.id);
  }

  Stream<bool> get playingStream => _player.playingStream;
  Stream<int?> get currentIndexStream => _player.currentIndexStream;
  Stream<Duration> get positionStream => _player.positionStream;
  Stream<Duration?> get durationStream => _player.durationStream;
  Stream<Duration> get bufferedPositionStream => _player.bufferedPositionStream;
  Stream<PlayerState> get playerStateStream => _player.playerStateStream;
  Stream<ProcessingState> get processingStateStream =>
      _player.processingStateStream;
  Stream<double> get speedStream => _player.speedStream;
  Stream<String> get noticeStream => _noticeController.stream;

  bool get isPlaying => _queueActiveOnPlayer && _player.playing;
  int? get currentIndex => _queueActiveOnPlayer ? displayIndex : null;
  LoopMode get loopMode => _player.loopMode;

  /// 对外反映逻辑随机状态（底层 ExoPlayer 始终保持线性播放，避免后台 ShuffleOrder 错乱）。
  bool get shuffleEnabled => _playMode == PlaybackPlayMode.shuffle;
  String? get previewMusicUrl => _previewMusicUrl;

  /// 生成确定的 Fisher-Yates 洗牌队列；若指定 anchorSongId，则将其固定在队首。
  static List<Song> buildShuffledQueue(
    List<Song> original, {
    String? anchorSongId,
    Random? random,
  }) {
    if (original.length <= 1) return List<Song>.from(original);
    final rng = random ?? Random();
    final copy = List<Song>.from(original);

    Song? anchor;
    if (anchorSongId != null) {
      final idx = copy.indexWhere((s) => s.id == anchorSongId);
      if (idx >= 0) {
        anchor = copy.removeAt(idx);
      }
    }

    for (int i = copy.length - 1; i > 0; i--) {
      final j = rng.nextInt(i + 1);
      final tmp = copy[i];
      copy[i] = copy[j];
      copy[j] = tmp;
    }

    if (anchor != null) {
      copy.insert(0, anchor);
    }
    return copy;
  }

  void _recordSongTransition(String newSongId) {
    if (_activeHistorySongId != null && _activeHistorySongId != newSongId) {
      if (!_navigatingBackHistory) {
        if (_playHistory.isEmpty || _playHistory.last != _activeHistorySongId) {
          _playHistory.add(_activeHistorySongId!);
          if (_playHistory.length > 200) {
            _playHistory.removeAt(0);
          }
        }
      }
      _navigatingBackHistory = false;
    }
    _activeHistorySongId = newSongId;
  }

  int? _popPreviousHistoryIndex(String? currentSongId) {
    while (_playHistory.isNotEmpty) {
      final candidateId = _playHistory.removeLast();
      if (candidateId == currentSongId) continue;
      final idx = _queue.indexWhere((item) => item.id == candidateId);
      if (idx >= 0) return idx;
    }
    return null;
  }

  /// 将对 `_audioSource` 的变更操作严格串行化排队执行。
  Future<T> _enqueueSlotMutation<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _slotMutationChain = _slotMutationChain.then((_) async {
      try {
        final result = await action();
        completer.complete(result);
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  void _notifyChanged() {
    stateRevision.value++;
  }

  void _emitNotice(String message) {
    if (!_noticeController.isClosed) {
      _noticeController.add(message);
    }
  }

  void _initListeners() {
    _indexSub = _player.currentIndexStream.listen((index) {
      if (!_queueActiveOnPlayer || _mutatingCurrentSlot) return;
      final song = currentSong;
      if (song == null) {
        _notifyChanged();
        return;
      }
      final actualIndex = _queue.indexWhere((item) => item.id == song.id);
      if (actualIndex < 0) {
        _notifyChanged();
        return;
      }

      _lastQueueSongId = song.id;
      _recordSongTransition(song.id);
      unawaited(_saveLastPlayedSongId(song.id));

      // “播完当前曲目后停止”定时器触发检查
      if (sleepTimerState.value.mode == SleepTimerMode.afterCurrentTrack &&
          _stopAfterTrackIndex != null &&
          actualIndex != _stopAfterTrackIndex) {
        _stopAfterTrackIndex = null;
        sleepTimerState.value = SleepTimerState.off;
        unawaited(_player.pause());
        _emitNotice('已播完本曲，定时停止播放');
      }

      // 更新当前曲目音源状态；若开启优先完整版且当前槽位还是舞萌原版，则后台按需升级
      final upgraded = _upgradedFullTracks[song.id];
      if (upgraded != null && !upgraded.isExpired) {
        activeTrackSource.value = ActiveTrackSourceInfo.fromFull(
          song.id,
          upgraded,
        );
      } else {
        final shouldTryFull =
            _preferFullVersion && !_forcedMaimaiCutSongIds.contains(song.id);
        activeTrackSource.value = ActiveTrackSourceInfo.maimaiCut(
          song.id,
          isResolving: shouldTryFull,
        );
        if (shouldTryFull) {
          unawaited(_upgradeTrackIfStillActive(song));
        }
      }

      // 自动静默缓存当前曲与下一曲（落雪原版兜底），并提前预解析下一首完整版
      _cacheSongInBackground(song);
      final nextIdx = _resolveNextIndex(fromIndex: actualIndex, wrap: true);
      if (nextIdx != null &&
          nextIdx != actualIndex &&
          nextIdx < _queue.length) {
        final nextSong = _queue[nextIdx];
        _cacheSongInBackground(nextSong);
        if (_preferFullVersion &&
            !_forcedMaimaiCutSongIds.contains(nextSong.id)) {
          unawaited(_preResolveQueueSlotToFull(nextSong));
        }
      }

      _notifyChanged();
    });

    _processingSub = _player.processingStateStream.listen((state) {
      if (!_queueActiveOnPlayer || _mutatingCurrentSlot) return;
      if (state == ProcessingState.completed &&
          sleepTimerState.value.mode == SleepTimerMode.afterCurrentTrack) {
        _stopAfterTrackIndex = null;
        sleepTimerState.value = SleepTimerState.off;
        unawaited(_player.pause());
        _emitNotice('已播完本曲，定时停止播放');
      }
      _notifyChanged();
    });

    _eventSub = _player.playbackEventStream.listen(
      (_) {},
      onError: (Object error, StackTrace stackTrace) {
        debugPrint('音乐播放器异常: $error');
        if (!_queueActiveOnPlayer) return;
        unawaited(_handlePlaybackErrorFallback());
      },
    );
  }

  Future<void> _handlePlaybackErrorFallback() async {
    if (_fallingBackFromError) return;
    final song = currentSong;
    if (song == null) {
      _emitNotice('音频加载失败，请检查网络或切换其他歌曲');
      return;
    }
    final currentSource = activeTrackSource.value;
    if (currentSource != null &&
        currentSource.songId == song.id &&
        currentSource.kind == AudioTrackKind.full) {
      _fallingBackFromError = true;
      try {
        _forcedMaimaiCutSongIds.add(song.id);
        _upgradedFullTracks.remove(song.id);
        unawaited(FullAudioSourceService.instance.invalidateForSong(song));
        final maimaiSource = await _buildMaimaiAudioSource(
          song,
          checkLocalCache: true,
        );
        await _replaceQueueSlot(
          song,
          maimaiSource,
          autoPlayIfCurrent: true,
        );
        activeTrackSource.value = ActiveTrackSourceInfo.maimaiCut(
          song.id,
          fullVersionUnavailable: true,
        );
        _emitNotice('完整版音频暂不可用，已自动切回舞萌原版');
        _notifyChanged();
      } catch (e) {
        debugPrint('回退舞萌原版失败: $e');
        _emitNotice('音频加载失败，请稍后重试');
      } finally {
        _fallingBackFromError = false;
      }
      return;
    }

    _emitNotice('音频加载失败，请检查网络或切换其他歌曲');
  }

  Future<void> _restorePersistedPreferences() async {
    if (_prefsRestored) return;
    _prefsRestored = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _lastQueueSongId ??= prefs.getString(_prefLastSongIdKey);

      final savedModeName = prefs.getString(_prefPlayModeKey);
      if (savedModeName != null) {
        for (final mode in PlaybackPlayMode.values) {
          if (mode.name == savedModeName) {
            _playMode = mode;
            break;
          }
        }
      }

      final savedSpeed = prefs.getDouble(_prefSpeedKey);
      if (savedSpeed != null && savedSpeed >= 0.5 && savedSpeed <= 2.0) {
        _playbackSpeed = savedSpeed;
      }

      _preferFullVersion = prefs.getBool(_prefPreferFullVersionKey) ?? true;

      await _applyLoopModeOnly(_playMode);
      await _player.setSpeed(_playbackSpeed);
      _notifyChanged();
    } catch (e) {
      debugPrint('恢复播放器偏好失败: $e');
    }
  }

  Future<void> _saveLastPlayedSongId(String songId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefLastSongIdKey, songId);
    } catch (e) {
      debugPrint('保存最后播放歌曲ID失败: $e');
    }
  }

  Future<void> _savePlayMode(PlaybackPlayMode mode) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefPlayModeKey, mode.name);
    } catch (e) {
      debugPrint('保存播放模式失败: $e');
    }
  }

  Future<void> _savePlaybackSpeed(double speed) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setDouble(_prefSpeedKey, speed);
    } catch (e) {
      debugPrint('保存播放倍速失败: $e');
    }
  }

  /// 按归一化后的音乐 URL 对曲库去重（合并同曲 SD / DX 的搜索别名，优先保留收藏曲目）。
  static List<Song> deduplicateSongsByMusicUrl(
    List<Song> songs, {
    Set<String> favoriteIds = const {},
  }) {
    final Map<String, Song> byUrl = <String, Song>{};
    final List<String> orderedUrls = <String>[];

    for (final song in songs) {
      final url = SongParserService.buildMusicUrl(song.id, song.gameVersion);
      final existing = byUrl[url];
      if (existing == null) {
        byUrl[url] = song.copyWith(
          isFavorite: song.isFavorite || favoriteIds.contains(song.id),
        );
        orderedUrls.add(url);
        continue;
      }

      // 合并别名去重
      final mergedAliases = <String>{...existing.alias, ...song.alias}.toList();
      final currentFav = song.isFavorite || favoriteIds.contains(song.id);
      final existingFav = existing.isFavorite || favoriteIds.contains(existing.id);

      // 如果新条目已收藏而旧条目未收藏，优先保留新条目作为代表（保留收藏ID对应关系）
      if (currentFav && !existingFav) {
        byUrl[url] = song.copyWith(alias: mergedAliases, isFavorite: true);
      } else {
        byUrl[url] = existing.copyWith(
          alias: mergedAliases,
          isFavorite: existingFav || currentFav,
        );
      }
    }

    return [for (final url in orderedUrls) byUrl[url]!];
  }

  /// 直接用 URI 播放单曲（不走 Song 对象/playlist，用于详情页预览）
  Future<void> playUri(
    Uri uri, {
    String? title,
    String? artist,
    Uri? artUri,
    String? musicUrl,
  }) async {
    final prepared = await preparePreview(
      uri,
      title: title,
      artist: artist,
      artUri: artUri,
      musicUrl: musicUrl,
    );
    if (!prepared) return;
    await _player.play();
  }

  /// 加载详情/谱面预览音频但不立即播放。
  ///
  /// 注意：不再清空 `_queue`，只将 `_queueActiveOnPlayer` 置为 false，
  /// 返回听歌页后可自动无缝恢复原播放队列。
  Future<bool> preparePreview(
    Uri uri, {
    String? title,
    String? artist,
    Uri? artUri,
    String? musicUrl,
  }) async {
    final epoch = ++_operationEpoch;
    _queueActiveOnPlayer = false;
    _previewMusicUrl = musicUrl;
    _notifyChanged();
    try {
      await _player.setSpeed(1.0);
      await _player.setAudioSource(
        AudioSource.uri(
          uri,
          tag: MediaItem(
            id: uri.toString(),
            title: title ?? '',
            artist: artist ?? '',
            artUri: artUri,
          ),
        ),
      );
      if (epoch != _operationEpoch) return false;
      return true;
    } on PlayerInterruptedException {
      return false;
    } catch (e) {
      debugPrint('加载预览音频失败: $e');
      rethrow;
    }
  }

  /// 谱面预览占用播放器，只暂停并记录标记，保留用户队列。
  Future<void> claimChartPreview(String musicUrl) async {
    _previewMusicUrl = musicUrl;
    await _player.stop();
    _notifyChanged();
  }

  void clearChartPreview(String musicUrl) {
    if (_previewMusicUrl == musicUrl) {
      _previewMusicUrl = null;
      _notifyChanged();
    }
  }

  /// 清除预览播放状态（详情页退出时调用）。
  void clearPreview() {
    _previewMusicUrl = null;
    _notifyChanged();
  }

  bool _sameSongIdSequence(List<Song> a, List<Song> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
    }
    return true;
  }

  Future<AudioSource> _buildMaimaiAudioSource(
    Song song, {
    required bool checkLocalCache,
  }) async {
    final musicUrl = SongParserService.buildMusicUrl(song.id, song.gameVersion);
    Uri sourceUri = Uri.parse(musicUrl);

    if (checkLocalCache && !kIsWeb) {
      try {
        final cachedFile = await CustomCacheManager.getCachedMusicFile(
          musicUrl,
        );
        if (cachedFile != null) {
          sourceUri = cachedFile.uri;
          _localSourceIndicesKey.add(song.id);
        } else {
          _cacheSongInBackground(song);
        }
      } catch (e) {
        debugPrint('读取本地音乐缓存失败: $musicUrl, 错误: $e');
      }
    }

    return AudioSource.uri(
      sourceUri,
      tag: MediaItem(
        id: song.id,
        title: song.title,
        artist: song.artist,
        artUri: song.imageUrl.isNotEmpty ? Uri.parse(song.imageUrl) : null,
      ),
    );
  }

  AudioSource _buildFullAudioSource(Song song, ResolvedFullAudioTrack track) {
    return AudioSource.uri(
      track.uri,
      headers: track.headers.isEmpty ? null : track.headers,
      tag: MediaItem(
        id: song.id,
        title: song.title,
        artist: song.artist,
        artUri: song.imageUrl.isNotEmpty ? Uri.parse(song.imageUrl) : null,
      ),
    );
  }

  /// 严格串行、按 song.id 校验后热替换队列中的某个槽位，
  /// 采用“先插后切再删 + 异常回滚”，彻底杜绝并发修改导致的索引错位。
  Future<bool> _replaceQueueSlot(
    Song expectedSong,
    AudioSource newSource, {
    required bool autoPlayIfCurrent,
  }) {
    return _enqueueSlotMutation<bool>(() async {
      final source = _audioSource;
      if (!_queueActiveOnPlayer || source == null) return false;
      if (source.length != _queue.length) {
        debugPrint(
          '检测到音频源长度(${source.length})与队列长度(${_queue.length})不一致，跳过槽位替换',
        );
        return false;
      }

      final actualIndex = _queue.indexWhere(
        (item) => item.id == expectedSong.id,
      );
      if (actualIndex < 0 || actualIndex >= source.length) return false;

      final existingChild = source.children[actualIndex];
      if (existingChild is UriAudioSource &&
          existingChild.tag is MediaItem &&
          (existingChild.tag as MediaItem).id != expectedSong.id) {
        debugPrint(
          '槽位校验不匹配: 预期 ${expectedSong.id}, 实际 ${(existingChild.tag as MediaItem).id}',
        );
        return false;
      }

      final isCurrent = _player.currentIndex == actualIndex;
      if (!isCurrent) {
        await source.insert(actualIndex + 1, newSource);
        try {
          await source.removeAt(actualIndex);
        } catch (_) {
          // 防止中途异常造成重复槽位
          if (source.length > _queue.length) {
            await source.removeAt(actualIndex + 1);
          }
          rethrow;
        }
        return true;
      }

      _mutatingCurrentSlot = true;
      bool inserted = false;
      try {
        await source.insert(actualIndex + 1, newSource);
        inserted = true;
        await _player.seek(Duration.zero, index: actualIndex + 1);
        await source.removeAt(actualIndex);
        inserted = false;
        if (autoPlayIfCurrent) {
          await _player.play();
        }
        return true;
      } catch (e) {
        if (inserted && source.length > _queue.length) {
          try {
            await source.removeAt(actualIndex + 1);
          } catch (_) {}
        }
        rethrow;
      } finally {
        _mutatingCurrentSlot = false;
      }
    });
  }

  /// 后台解析并升级当前曲目为完整版（仅当用户尚未切走时生效）。
  Future<void> _upgradeTrackIfStillActive(Song song) async {
    final epoch = _operationEpoch;
    final resolved = await FullAudioSourceService.instance.resolveFullAudio(
      song,
    );
    if (epoch != _operationEpoch || !_queueActiveOnPlayer) return;
    if (currentSong?.id != song.id) return;
    if (!_preferFullVersion || _forcedMaimaiCutSongIds.contains(song.id)) {
      return;
    }

    if (resolved == null) {
      activeTrackSource.value = ActiveTrackSourceInfo.maimaiCut(
        song.id,
        fullVersionUnavailable: true,
      );
      _notifyChanged();
      return;
    }

    try {
      final wasPlaying = _player.playing;
      final fullSource = _buildFullAudioSource(song, resolved);
      _upgradedFullTracks[song.id] = resolved;
      final replaced = await _replaceQueueSlot(
        song,
        fullSource,
        autoPlayIfCurrent: wasPlaying,
      );
      if (!replaced || epoch != _operationEpoch) return;
      activeTrackSource.value = ActiveTrackSourceInfo.fromFull(
        song.id,
        resolved,
      );
      _notifyChanged();
    } on PlayerInterruptedException {
      // 用户快速切歌中断，忽略
    } catch (e) {
      debugPrint('升级完整版音频失败(${song.title})，保持舞萌原版: $e');
      _upgradedFullTracks.remove(song.id);
      _forcedMaimaiCutSongIds.add(song.id);
      activeTrackSource.value = ActiveTrackSourceInfo.maimaiCut(
        song.id,
        fullVersionUnavailable: true,
      );
      _notifyChanged();
    }
  }

  /// 后台提前预解析下一首曲目的完整版，使其自然切歌（含后台播放）时直接秒开完整版。
  Future<void> _preResolveQueueSlotToFull(Song song) async {
    if (_audioSource == null) return;
    final existing = _upgradedFullTracks[song.id];
    if (existing != null && !existing.isExpired) return;

    final resolved = await FullAudioSourceService.instance.resolveFullAudio(
      song,
    );
    if (resolved == null || !_queueActiveOnPlayer || _audioSource == null) {
      return;
    }
    if (currentSong?.id == song.id) return; // 避免和当前正在播放的升级冲突
    if (!_preferFullVersion || _forcedMaimaiCutSongIds.contains(song.id)) {
      return;
    }

    try {
      final fullSource = _buildFullAudioSource(song, resolved);
      _upgradedFullTracks[song.id] = resolved;
      await _replaceQueueSlot(song, fullSource, autoPlayIfCurrent: false);
    } catch (e) {
      _upgradedFullTracks.remove(song.id);
      debugPrint('预解析下一首完整版失败(${song.title}): $e');
    }
  }

  /// 全局切换默认音源偏好（优先完整版 / 仅使用落雪舞萌原版），并立即应用于当前曲目。
  Future<void> setPreferFullVersion(bool prefer) async {
    _preferFullVersion = prefer;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefPreferFullVersionKey, prefer);
    } catch (e) {
      debugPrint('保存音源偏好失败: $e');
    }

    final song = displaySong;
    if (song != null) {
      if (prefer) {
        await switchCurrentTrackToFull();
      } else {
        await switchCurrentTrackToMaimaiCut();
      }
    } else {
      _notifyChanged();
    }
  }

  /// 切换网易云自动匹配的版本偏好（完整版 / Game Ver），清除已预解析缓存并按需刷新当前曲目。
  Future<void> setNeteaseVersionPreference(
    NeteaseVersionPreference preference,
  ) async {
    await FullAudioSourceService.instance.setVersionPreference(preference);
    _upgradedFullTracks.clear();

    final song = displaySong;
    final shouldRefreshCurrent =
        song != null &&
        !_forcedMaimaiCutSongIds.contains(song.id) &&
        (_preferFullVersion ||
            currentTrackSourceInfo?.kind == AudioTrackKind.full);

    if (shouldRefreshCurrent) {
      await LyricsService.instance.clearCachedLyrics(song);
      await FullAudioSourceService.instance.invalidateForSong(song);
      await switchCurrentTrackToFull(forceRefresh: true);
    } else {
      _notifyChanged();
    }
  }

  /// 将当前曲目切换为完整版（可指定搜索候选，也可自动解析；找不到时自动保持舞萌原版并提示）。
  Future<bool> switchCurrentTrackToFull({
    FullAudioCandidate? candidate,
    bool forceRefresh = false,
  }) async {
    final song = displaySong;
    final idx = displayIndex;
    if (song == null || idx == null) return false;

    final ok = await _ensureQueueLoaded();
    if (!ok || _audioSource == null) return false;

    _forcedMaimaiCutSongIds.remove(song.id);
    activeTrackSource.value = ActiveTrackSourceInfo.maimaiCut(
      song.id,
      isResolving: true,
    );
    _notifyChanged();

    final epoch = ++_operationEpoch;
    final ResolvedFullAudioTrack? resolved = candidate != null
        ? await FullAudioSourceService.instance.applyCandidate(song, candidate)
        : await FullAudioSourceService.instance.resolveFullAudio(
            song,
            forceRefresh: forceRefresh,
          );

    if (epoch != _operationEpoch) return false;

    if (resolved == null) {
      activeTrackSource.value = ActiveTrackSourceInfo.maimaiCut(
        song.id,
        fullVersionUnavailable: true,
      );
      _emitNotice('暂未找到可用完整版，继续播放舞萌原版');
      _notifyChanged();
      return false;
    }

    try {
      final fullSource = _buildFullAudioSource(song, resolved);
      _upgradedFullTracks[song.id] = resolved;
      await _replaceQueueSlot(song, fullSource, autoPlayIfCurrent: true);
      if (epoch != _operationEpoch) return false;
      activeTrackSource.value = ActiveTrackSourceInfo.fromFull(
        song.id,
        resolved,
      );
      _emitNotice('已切换为${resolved.providerLabel}');
      _notifyChanged();
      return true;
    } catch (e) {
      debugPrint('切换完整版播放失败: $e');
      _upgradedFullTracks.remove(song.id);
      activeTrackSource.value = ActiveTrackSourceInfo.maimaiCut(
        song.id,
        fullVersionUnavailable: true,
      );
      _emitNotice('完整版音源加载失败，已保持舞萌原版');
      _notifyChanged();
      return false;
    }
  }

  /// 将当前曲目切换为落雪舞萌原版（切换后将自动隐藏歌词）。
  Future<void> switchCurrentTrackToMaimaiCut() async {
    final song = displaySong;
    final idx = displayIndex;
    if (song == null || idx == null) return;

    final ok = await _ensureQueueLoaded();
    if (!ok || _audioSource == null) return;

    _forcedMaimaiCutSongIds.add(song.id);
    _upgradedFullTracks.remove(song.id);

    final epoch = ++_operationEpoch;
    try {
      final wasPlaying = _player.playing;
      final maimaiSource = await _buildMaimaiAudioSource(
        song,
        checkLocalCache: true,
      );
      if (epoch != _operationEpoch) return;
      await _replaceQueueSlot(
        song,
        maimaiSource,
        autoPlayIfCurrent: wasPlaying,
      );
      activeTrackSource.value = ActiveTrackSourceInfo.maimaiCut(song.id);
      _emitNotice('已切换为舞萌原版');
      _notifyChanged();
    } catch (e) {
      debugPrint('切换舞萌原版失败: $e');
      _emitNotice('切换失败，请重试');
    }
  }

  /// 设置听歌页播放队列；若原始歌单未变化且已装载在播放器上，则复用现有队列避免打断和丢失洗牌顺序。
  Future<void> setPlaylist(
    List<Song> songs, {
    String? keepCurrentSongId,
    String? sourceLabel,
    bool autoPlay = false,
  }) async {
    await _restorePersistedPreferences();
    if (sourceLabel != null) {
      _queueSourceLabel = sourceLabel;
    }

    if (songs.isEmpty) {
      _operationEpoch++;
      _originalQueue = [];
      _queue = [];
      _playHistory.clear();
      _activeHistorySongId = null;
      _audioSource = null;
      _queueActiveOnPlayer = false;
      _previewMusicUrl = null;
      _upgradedFullTracks.clear();
      activeTrackSource.value = null;
      await _player.stop();
      _notifyChanged();
      return;
    }

    final targetSongId = keepCurrentSongId ?? displaySong?.id ?? _lastQueueSongId;

    // 原始歌单相同且已经挂载在播放器上：复用现有线性/洗牌队列，避免卡顿和丢失洗牌顺序
    if (_queueActiveOnPlayer &&
        _audioSource != null &&
        _sameSongIdSequence(_originalQueue, songs)) {
      _originalQueue = List<Song>.from(songs);
      if (keepCurrentSongId != null) {
        final idxInQueue = _queue.indexWhere(
          (song) => song.id == keepCurrentSongId,
        );
        if (idxInQueue >= 0 && currentSong?.id != keepCurrentSongId) {
          await playSongAt(idxInQueue, autoPlay: autoPlay);
          return;
        }
      }
      if (autoPlay && !_player.playing) {
        await togglePlayPause();
      } else {
        _notifyChanged();
      }
      return;
    }

    final epoch = ++_operationEpoch;
    final originalCopy = List<Song>.from(songs);
    final effectiveQueue = _playMode == PlaybackPlayMode.shuffle
        ? buildShuffledQueue(originalCopy, anchorSongId: targetSongId)
        : List<Song>.from(originalCopy);

    int initialIndex = 0;
    if (targetSongId != null) {
      final foundIndex = effectiveQueue.indexWhere(
        (song) => song.id == targetSongId,
      );
      if (foundIndex >= 0) {
        initialIndex = foundIndex;
      }
    }

    _originalQueue = originalCopy;
    _queue = effectiveQueue;
    _playHistory.clear();
    _activeHistorySongId = effectiveQueue[initialIndex].id;
    _lastQueueSongId = effectiveQueue[initialIndex].id;
    _previewMusicUrl = null;
    _localSourceIndicesKey.clear();
    _upgradedFullTracks.clear();

    final initialSong = effectiveQueue[initialIndex];
    ResolvedFullAudioTrack? initialFull;
    if (_preferFullVersion &&
        !_forcedMaimaiCutSongIds.contains(initialSong.id)) {
      if (autoPlay) {
        activeTrackSource.value = ActiveTrackSourceInfo.maimaiCut(
          initialSong.id,
          isResolving: true,
        );
        _notifyChanged();
        initialFull = await FullAudioSourceService.instance.resolveFullAudio(
          initialSong,
        );
        if (epoch != _operationEpoch) return;
      } else {
        initialFull = FullAudioSourceService.instance.peekValid(initialSong);
      }
    }

    try {
      final List<AudioSource> sources = <AudioSource>[];
      for (int i = 0; i < effectiveQueue.length; i++) {
        if (epoch != _operationEpoch) return;
        if (i == initialIndex && initialFull != null) {
          _upgradedFullTracks[initialSong.id] = initialFull;
          sources.add(_buildFullAudioSource(initialSong, initialFull));
        } else {
          sources.add(
            await _buildMaimaiAudioSource(
              effectiveQueue[i],
              checkLocalCache: i == initialIndex,
            ),
          );
        }
      }

      if (epoch != _operationEpoch) return;

      final concatenating = ConcatenatingAudioSource(children: sources);
      _audioSource = concatenating;
      _queueActiveOnPlayer = true;

      if (initialFull != null) {
        activeTrackSource.value = ActiveTrackSourceInfo.fromFull(
          initialSong.id,
          initialFull,
        );
      } else {
        activeTrackSource.value = ActiveTrackSourceInfo.maimaiCut(
          initialSong.id,
          fullVersionUnavailable: autoPlay && _preferFullVersion,
        );
      }

      await _player.setAudioSource(
        concatenating,
        initialIndex: initialIndex,
        initialPosition: Duration.zero,
      );
      if (epoch != _operationEpoch) return;

      await _applyLoopModeOnly(_playMode);
      await _player.setSpeed(_playbackSpeed);
      unawaited(_saveLastPlayedSongId(initialSong.id));

      if (autoPlay) {
        await _player.play();
      }

      // 提前预解析下一首完整版，确保后台自然播完自动切下一首时无缝命中
      final nextIdx = _resolveNextIndex(fromIndex: initialIndex, wrap: true);
      if (nextIdx != null &&
          nextIdx != initialIndex &&
          nextIdx < effectiveQueue.length &&
          _preferFullVersion &&
          !_forcedMaimaiCutSongIds.contains(effectiveQueue[nextIdx].id)) {
        unawaited(_preResolveQueueSlotToFull(effectiveQueue[nextIdx]));
      }

      _notifyChanged();
    } on PlayerInterruptedException {
      // 用户快速切换曲目导致前一次加载被中断，属正常行为
    } catch (e) {
      debugPrint('设置播放队列失败: $e');
      if (epoch == _operationEpoch) {
        // 如果完整版装载失败，尝试降级回舞萌原版
        if (initialFull != null) {
          _forcedMaimaiCutSongIds.add(initialSong.id);
          _upgradedFullTracks.remove(initialSong.id);
          unawaited(
            FullAudioSourceService.instance.invalidateForSong(initialSong),
          );
          await setPlaylist(
            songs,
            keepCurrentSongId: initialSong.id,
            sourceLabel: sourceLabel,
            autoPlay: autoPlay,
          );
          return;
        }
        _emitNotice('加载音频失败，请稍后重试');
        _notifyChanged();
      }
    }
  }

  /// 确保听歌页队列已挂载到底层播放器（用于从详情页/谱面预览返回后自动恢复）。
  Future<bool> _ensureQueueLoaded({bool autoPlay = false}) async {
    if (_queueActiveOnPlayer && _audioSource != null) {
      return true;
    }
    if (_originalQueue.isEmpty && _queue.isEmpty) return false;
    await setPlaylist(
      _originalQueue.isNotEmpty ? _originalQueue : _queue,
      keepCurrentSongId: _lastQueueSongId,
      sourceLabel: _queueSourceLabel,
      autoPlay: autoPlay,
    );
    return _queueActiveOnPlayer;
  }

  /// 在当前上下文列表中播放指定歌曲：
  /// - 如果歌曲已在当前上下文列表内，复用或切换到该上下文列表；
  /// - 如果是搜索状态下点歌，传入完整上下文列表 `contextSongs` 避免把队列截断成 1 首歌。
  Future<void> playSongFromContext({
    required Song song,
    required List<Song> contextSongs,
    String? sourceLabel,
  }) async {
    if (contextSongs.isEmpty) return;

    final inContext = contextSongs.indexWhere((item) => item.id == song.id);
    if (inContext < 0) {
      await playOrInsertSong(song);
      return;
    }

    if (_queueActiveOnPlayer &&
        _audioSource != null &&
        _sameSongIdSequence(_originalQueue, contextSongs)) {
      if (sourceLabel != null) {
        _queueSourceLabel = sourceLabel;
      }
      final idxInActiveQueue = _queue.indexWhere((item) => item.id == song.id);
      if (idxInActiveQueue >= 0) {
        await playSongAt(idxInActiveQueue, autoPlay: true);
        return;
      }
    }

    await setPlaylist(
      contextSongs,
      keepCurrentSongId: song.id,
      sourceLabel: sourceLabel,
      autoPlay: true,
    );
  }

  /// 如果歌曲已在队列中则直接跳转播放，否则插入当前播放曲目之后并立即播放。
  Future<void> playOrInsertSong(Song song) async {
    final existing = _queue.indexWhere((item) => item.id == song.id);
    if (existing >= 0) {
      await playSongAt(existing, autoPlay: true);
      return;
    }
    if (_queue.isEmpty) {
      await setPlaylist([song], keepCurrentSongId: song.id, autoPlay: true);
      return;
    }
    final ok = await _ensureQueueLoaded();
    if (!ok || _audioSource == null) return;
    final source = await _buildMaimaiAudioSource(song, checkLocalCache: true);
    final insertIndex = await _enqueueSlotMutation<int>(() async {
      final current = displayIndex ?? 0;
      final idx = (current + 1).clamp(0, _queue.length);
      _queue.insert(idx, song);
      if (!_originalQueue.any((item) => item.id == song.id)) {
        _originalQueue.add(song);
      }
      await _audioSource!.insert(idx, source);
      return idx;
    });
    await playSongAt(insertIndex, autoPlay: true);
  }

  /// 将歌曲安排为“下一首播放”（若已在队列中则移动到当前曲目下一位）。
  Future<void> addNextInQueue(Song song) async {
    if (_queue.isEmpty) {
      await setPlaylist([song], keepCurrentSongId: song.id, autoPlay: true);
      return;
    }

    final ok = await _ensureQueueLoaded();
    if (!ok || _audioSource == null) return;

    final current = displayIndex ?? 0;
    final existing = _queue.indexWhere((item) => item.id == song.id);
    if (existing == current) {
      _emitNotice('当前正在播放这首歌');
      return;
    }

    final builtSource = existing >= 0
        ? null
        : await _buildMaimaiAudioSource(song, checkLocalCache: true);

    await _enqueueSlotMutation<void>(() async {
      if (_audioSource == null) return;
      final cur = displayIndex ?? 0;
      final curExisting = _queue.indexWhere((item) => item.id == song.id);
      if (curExisting == cur) return;
      final targetIndex = (cur + 1).clamp(0, _queue.length);
      if (curExisting >= 0) {
        final adjustedTarget = curExisting < targetIndex
            ? targetIndex - 1
            : targetIndex;
        if (curExisting != adjustedTarget) {
          final item = _queue.removeAt(curExisting);
          _queue.insert(adjustedTarget, item);
          await _audioSource!.move(curExisting, adjustedTarget);
        }
      } else if (builtSource != null) {
        _queue.insert(targetIndex, song);
        if (!_originalQueue.any((item) => item.id == song.id)) {
          _originalQueue.add(song);
        }
        await _audioSource!.insert(targetIndex, builtSource);
      }
    });
    _emitNotice('已添加到下一首播放');
    _notifyChanged();
  }

  /// 从当前播放队列中移除指定位置的歌曲。
  Future<void> removeFromQueue(int index) async {
    if (index < 0 || index >= _queue.length) return;
    if (_queue.length == 1) {
      await setPlaylist(const []);
      return;
    }

    final ok = await _ensureQueueLoaded();
    if (!ok || _audioSource == null) return;

    await _enqueueSlotMutation<void>(() async {
      if (_audioSource == null || index < 0 || index >= _queue.length) return;
      final removed = _queue[index];
      final wasCurrent = currentSong?.id == removed.id;
      final wasPlaying = _player.playing;
      _queue.removeAt(index);
      _originalQueue.removeWhere((item) => item.id == removed.id);
      _playHistory.removeWhere((id) => id == removed.id);
      await _audioSource!.removeAt(index);

      if (wasCurrent && _queue.isNotEmpty) {
        final nextIndex = index.clamp(0, _queue.length - 1);
        _lastQueueSongId = _queue[nextIndex].id;
        if (wasPlaying) {
          await _player.play();
        }
      }
    });
    _notifyChanged();
  }

  /// 同步单首歌曲的收藏状态（不重建音频源）。
  void updateSongFavoriteStatus(String songId, bool isFavorite) {
    bool changed = false;
    for (int i = 0; i < _queue.length; i++) {
      if (_queue[i].id == songId && _queue[i].isFavorite != isFavorite) {
        _queue[i] = _queue[i].copyWith(isFavorite: isFavorite);
        changed = true;
      }
    }
    for (int i = 0; i < _originalQueue.length; i++) {
      if (_originalQueue[i].id == songId &&
          _originalQueue[i].isFavorite != isFavorite) {
        _originalQueue[i] = _originalQueue[i].copyWith(isFavorite: isFavorite);
      }
    }
    if (changed) {
      _notifyChanged();
    }
  }

  /// 一键随机播放指定歌单。
  Future<void> shufflePlayAll(
    List<Song> songs, {
    String? sourceLabel,
  }) async {
    if (songs.isEmpty) return;
    await setPlayMode(PlaybackPlayMode.shuffle, silent: true);
    final randomIndex = DateTime.now().microsecondsSinceEpoch % songs.length;
    await setPlaylist(
      songs,
      keepCurrentSongId: songs[randomIndex].id,
      sourceLabel: sourceLabel,
      autoPlay: true,
    );
  }

  Future<void> playSongAt(int index, {bool autoPlay = true}) async {
    if (_queue.isEmpty) return;
    if (index < 0 || index >= _queue.length) return;

    final ok = await _ensureQueueLoaded();
    if (!ok) return;

    final epoch = ++_operationEpoch;
    final targetSong = _queue[index];
    _lastQueueSongId = targetSong.id;

    try {
      final shouldUseFull =
          _preferFullVersion &&
          !_forcedMaimaiCutSongIds.contains(targetSong.id);

      ResolvedFullAudioTrack? fullTrack = _upgradedFullTracks[targetSong.id];
      if (fullTrack != null && fullTrack.isExpired) {
        fullTrack = null;
        _upgradedFullTracks.remove(targetSong.id);
      }

      if (shouldUseFull && fullTrack == null) {
        activeTrackSource.value = ActiveTrackSourceInfo.maimaiCut(
          targetSong.id,
          isResolving: true,
        );
        _notifyChanged();
        fullTrack = await FullAudioSourceService.instance.resolveFullAudio(
          targetSong,
        );
        if (epoch != _operationEpoch) return;
        if (fullTrack != null && _audioSource != null) {
          _upgradedFullTracks[targetSong.id] = fullTrack;
          final fullSource = _buildFullAudioSource(targetSong, fullTrack);
          await _replaceQueueSlot(
            targetSong,
            fullSource,
            autoPlayIfCurrent: false,
          );
        }
      } else if (!shouldUseFull &&
          _upgradedFullTracks.containsKey(targetSong.id) &&
          _audioSource != null) {
        _upgradedFullTracks.remove(targetSong.id);
        final maimaiSource = await _buildMaimaiAudioSource(
          targetSong,
          checkLocalCache: true,
        );
        if (epoch != _operationEpoch) return;
        await _replaceQueueSlot(
          targetSong,
          maimaiSource,
          autoPlayIfCurrent: false,
        );
      }

      // 若最终使用落雪舞萌原版，尝试命中本地音乐缓存文件
      if (fullTrack == null &&
          !kIsWeb &&
          _audioSource != null &&
          !_localSourceIndicesKey.contains(targetSong.id) &&
          currentSong?.id != targetSong.id) {
        final musicUrl = SongParserService.buildMusicUrl(
          targetSong.id,
          targetSong.gameVersion,
        );
        final cached = await CustomCacheManager.getCachedMusicFile(musicUrl);
        if (epoch != _operationEpoch) return;
        if (cached != null) {
          _localSourceIndicesKey.add(targetSong.id);
          final localSource = AudioSource.uri(
            cached.uri,
            tag: MediaItem(
              id: targetSong.id,
              title: targetSong.title,
              artist: targetSong.artist,
              artUri: targetSong.imageUrl.isNotEmpty
                  ? Uri.parse(targetSong.imageUrl)
                  : null,
            ),
          );
          await _replaceQueueSlot(
            targetSong,
            localSource,
            autoPlayIfCurrent: false,
          );
        }
      }

      if (epoch != _operationEpoch) return;

      final liveIndex = _queue.indexWhere((item) => item.id == targetSong.id);
      if (liveIndex < 0) return;

      if (fullTrack != null) {
        activeTrackSource.value = ActiveTrackSourceInfo.fromFull(
          targetSong.id,
          fullTrack,
        );
      } else {
        activeTrackSource.value = ActiveTrackSourceInfo.maimaiCut(
          targetSong.id,
          fullVersionUnavailable: shouldUseFull,
        );
      }

      await _player.seek(Duration.zero, index: liveIndex);
      if (epoch != _operationEpoch) return;
      _recordSongTransition(targetSong.id);
      unawaited(_saveLastPlayedSongId(targetSong.id));
      _cacheSongInBackground(targetSong);
      if (autoPlay) {
        await _player.play();
      }
      _notifyChanged();
    } on PlayerInterruptedException {
      // 快速连点切歌时的正常中断
    } catch (e) {
      debugPrint('切换歌曲失败: $e');
      if (_upgradedFullTracks.containsKey(targetSong.id)) {
        _upgradedFullTracks.remove(targetSong.id);
        _forcedMaimaiCutSongIds.add(targetSong.id);
        unawaited(
          FullAudioSourceService.instance.invalidateForSong(targetSong),
        );
        await playSongAt(index, autoPlay: autoPlay);
        return;
      }
      _emitNotice('切换歌曲失败，请重试');
    }
  }

  Future<void> togglePlayPause() async {
    if (!_queueActiveOnPlayer) {
      await _ensureQueueLoaded(autoPlay: true);
      return;
    }
    if (_queue.isEmpty) return;

    try {
      if (_player.processingState == ProcessingState.completed) {
        await _player.seek(Duration.zero);
        await _player.play();
        _notifyChanged();
        return;
      }

      if (_player.playing) {
        await _player.pause();
      } else {
        await _player.play();
      }
      _notifyChanged();
    } catch (e) {
      debugPrint('切换播放/暂停失败: $e');
      _emitNotice('播放操作失败，请重试');
    }
  }

  Future<void> seek(Duration position) async {
    if (!_queueActiveOnPlayer) {
      final ok = await _ensureQueueLoaded();
      if (!ok) return;
    }
    final duration = _player.duration;
    final clamped = duration != null && duration > Duration.zero
        ? Duration(
            milliseconds: position.inMilliseconds.clamp(
              0,
              duration.inMilliseconds,
            ),
          )
        : (position < Duration.zero ? Duration.zero : position);
    await _player.seek(clamped);
  }

  /// 计算下一首索引（底层队列已线性化，独立于 LoopMode.one）。
  int? _resolveNextIndex({int? fromIndex, required bool wrap}) {
    if (_queue.isEmpty) return null;
    final current = fromIndex ?? displayIndex ?? 0;
    if (current + 1 < _queue.length) return current + 1;
    return wrap ? 0 : null;
  }

  /// 计算上一首索引（底层队列已线性化，独立于 LoopMode.one）。
  int? _resolvePreviousIndex({int? fromIndex, required bool wrap}) {
    if (_queue.isEmpty) return null;
    final current = fromIndex ?? displayIndex ?? 0;
    if (current - 1 >= 0) return current - 1;
    return wrap ? _queue.length - 1 : null;
  }

  /// 供纯逻辑测试与 UI 预判下一首/上一首。
  Song? peekNextSong() {
    final idx = _resolveNextIndex(wrap: true);
    if (idx == null || idx < 0 || idx >= _queue.length) return null;
    return _queue[idx];
  }

  Song? peekPreviousSong() {
    if (_playMode == PlaybackPlayMode.shuffle && _playHistory.isNotEmpty) {
      final currentId = displaySong?.id;
      for (int i = _playHistory.length - 1; i >= 0; i--) {
        final id = _playHistory[i];
        if (id == currentId) continue;
        final found = _queue.indexWhere((s) => s.id == id);
        if (found >= 0) return _queue[found];
      }
    }
    final idx = _resolvePreviousIndex(wrap: true);
    if (idx == null || idx < 0 || idx >= _queue.length) return null;
    return _queue[idx];
  }

  Future<void> playNext() async {
    if (_queue.isEmpty) return;
    final ok = await _ensureQueueLoaded();
    if (!ok) return;

    final nextIndex = _resolveNextIndex(wrap: true);
    if (nextIndex == null) return;
    await playSongAt(nextIndex, autoPlay: true);
  }

  /// 主流音乐软件逻辑：当前播放超过 3 秒点“上一首”回到本曲开头，3 秒内切上一首。
  /// 随机模式下优先按真实播放历史栈回退刚才听过的上一首歌，绝不再随机跳新歌。
  Future<void> playPrevious({bool forcePreviousTrack = false}) async {
    if (_queue.isEmpty) return;
    final ok = await _ensureQueueLoaded();
    if (!ok) return;

    if (!forcePreviousTrack && _player.position > const Duration(seconds: 3)) {
      await _player.seek(Duration.zero);
      if (!_player.playing) {
        await _player.play();
      }
      _notifyChanged();
      return;
    }

    int? prevIndex;
    if (_playMode == PlaybackPlayMode.shuffle) {
      prevIndex = _popPreviousHistoryIndex(displaySong?.id);
    }
    prevIndex ??= _resolvePreviousIndex(wrap: true);
    if (prevIndex == null) return;

    _navigatingBackHistory = true;
    try {
      await playSongAt(prevIndex, autoPlay: true);
    } finally {
      _navigatingBackHistory = false;
    }
  }

  /// 仅设置底层循环模式，底层 ExoPlayer 始终保持线性（shuffleModeEnabled = false），
  /// 由 Dart 侧确定的 `_queue` 承载随机序列，彻底避免后台 ShuffleOrder 错乱与通知栏错位。
  Future<void> _applyLoopModeOnly(PlaybackPlayMode mode) async {
    await _player.setShuffleModeEnabled(false);
    switch (mode) {
      case PlaybackPlayMode.repeatAll:
      case PlaybackPlayMode.shuffle:
        await _player.setLoopMode(LoopMode.all);
      case PlaybackPlayMode.repeatOne:
        await _player.setLoopMode(LoopMode.one);
      case PlaybackPlayMode.sequence:
        await _player.setLoopMode(LoopMode.off);
    }
  }

  /// 零断音原地重排正在播放的队列（切入随机洗牌或切回原始顺序时，当前播放曲目毫秒不断音）。
  Future<void> _reorderLiveQueueInPlace({required bool shuffle}) async {
    if (!_queueActiveOnPlayer || _audioSource == null || _queue.length <= 1) {
      return;
    }
    final activeSong = currentSong ?? displaySong;
    if (activeSong == null) return;

    final baseOriginal = _originalQueue.isNotEmpty
        ? _originalQueue
        : List<Song>.from(_queue);
    final newQueue = shuffle
        ? buildShuffledQueue(baseOriginal, anchorSongId: activeSong.id)
        : List<Song>.from(baseOriginal);

    final targetActivePos = newQueue.indexWhere((s) => s.id == activeSong.id);
    if (targetActivePos < 0) return;

    // 预先在锁外构造其余槽位的 AudioSource（已升级且未过期的完整版自动沿用）
    Future<AudioSource> buildSourceFor(Song s) async {
      final upgraded = _upgradedFullTracks[s.id];
      if (upgraded != null && !upgraded.isExpired) {
        return _buildFullAudioSource(s, upgraded);
      }
      return _buildMaimaiAudioSource(s, checkLocalCache: false);
    }

    final beforeSources = <AudioSource>[];
    for (int i = 0; i < targetActivePos; i++) {
      beforeSources.add(await buildSourceFor(newQueue[i]));
    }
    final afterSources = <AudioSource>[];
    for (int i = targetActivePos + 1; i < newQueue.length; i++) {
      afterSources.add(await buildSourceFor(newQueue[i]));
    }

    await _enqueueSlotMutation<void>(() async {
      final source = _audioSource;
      if (!_queueActiveOnPlayer || source == null) return;
      final curIdx = _player.currentIndex;
      if (curIdx == null || curIdx < 0 || curIdx >= source.length) return;

      _mutatingCurrentSlot = true;
      try {
        // 保留当前正在播放的槽位不动，3 次 O(1) 批量增删完成原地重排，零断音
        if (curIdx + 1 < source.length) {
          await source.removeRange(curIdx + 1, source.length);
        }
        if (curIdx > 0) {
          await source.removeRange(0, curIdx);
        }
        if (beforeSources.isNotEmpty) {
          await source.insertAll(0, beforeSources);
        }
        if (afterSources.isNotEmpty) {
          await source.addAll(afterSources);
        }
        _queue = newQueue;
      } finally {
        _mutatingCurrentSlot = false;
      }
    });

    // 重排后立刻后台预解析新的下一首完整版
    final nextIdx = _resolveNextIndex(fromIndex: targetActivePos, wrap: true);
    if (nextIdx != null &&
        nextIdx != targetActivePos &&
        nextIdx < _queue.length &&
        _preferFullVersion &&
        !_forcedMaimaiCutSongIds.contains(_queue[nextIdx].id)) {
      unawaited(_preResolveQueueSlotToFull(_queue[nextIdx]));
    }
  }

  Future<void> setPlayMode(
    PlaybackPlayMode mode, {
    bool silent = false,
  }) async {
    final wasShuffle = _playMode == PlaybackPlayMode.shuffle;
    final willShuffle = mode == PlaybackPlayMode.shuffle;
    _playMode = mode;

    await _applyLoopModeOnly(mode);
    if (wasShuffle != willShuffle) {
      await _reorderLiveQueueInPlace(shuffle: willShuffle);
    }

    unawaited(_savePlayMode(mode));
    if (!silent) {
      _emitNotice(playModeLabel(mode));
    }
    _notifyChanged();
  }

  Future<void> cyclePlayMode() async {
    final values = PlaybackPlayMode.values;
    final next = values[(values.indexOf(_playMode) + 1) % values.length];
    await setPlayMode(next);
  }

  static String playModeLabel(PlaybackPlayMode mode) {
    switch (mode) {
      case PlaybackPlayMode.repeatAll:
        return '列表循环';
      case PlaybackPlayMode.shuffle:
        return '随机播放';
      case PlaybackPlayMode.repeatOne:
        return '单曲循环';
      case PlaybackPlayMode.sequence:
        return '顺序播放';
    }
  }

  Future<void> cycleLoopMode() async {
    if (_player.loopMode == LoopMode.off) {
      await setPlayMode(PlaybackPlayMode.repeatAll);
    } else if (_player.loopMode == LoopMode.all) {
      await setPlayMode(PlaybackPlayMode.repeatOne);
    } else {
      await setPlayMode(PlaybackPlayMode.sequence);
    }
  }

  Future<void> toggleShuffleMode() async {
    if (shuffleEnabled) {
      await setPlayMode(PlaybackPlayMode.repeatAll);
    } else {
      await setPlayMode(PlaybackPlayMode.shuffle);
    }
  }

  Future<void> setPlaybackSpeed(double speed) async {
    final clamped = speed.clamp(0.5, 2.0);
    _playbackSpeed = clamped;
    if (_queueActiveOnPlayer) {
      await _player.setSpeed(clamped);
    }
    unawaited(_savePlaybackSpeed(clamped));
    _emitNotice('播放速度 ${clamped.toStringAsFixed(clamped == clamped.truncateToDouble() ? 1 : 2)}x');
    _notifyChanged();
  }

  void setSleepTimer(SleepTimerMode mode) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepTimerDeadline = null;
    _stopAfterTrackIndex = null;

    if (mode == SleepTimerMode.off) {
      sleepTimerState.value = SleepTimerState.off;
      _emitNotice('已关闭睡眠定时');
      _notifyChanged();
      return;
    }

    if (mode == SleepTimerMode.afterCurrentTrack) {
      _stopAfterTrackIndex = _player.currentIndex ?? displayIndex;
      sleepTimerState.value = const SleepTimerState(
        mode: SleepTimerMode.afterCurrentTrack,
      );
      _emitNotice('将在播完当前歌曲后停止');
      _notifyChanged();
      return;
    }

    final minutes = switch (mode) {
      SleepTimerMode.minutes15 => 15,
      SleepTimerMode.minutes30 => 30,
      SleepTimerMode.minutes45 => 45,
      SleepTimerMode.minutes60 => 60,
      _ => 0,
    };
    final duration = Duration(minutes: minutes);
    _sleepTimerDeadline = DateTime.now().add(duration);
    sleepTimerState.value = SleepTimerState(mode: mode, remaining: duration);
    _emitNotice('已设置 $minutes 分钟后定时关闭');

    _sleepTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final deadline = _sleepTimerDeadline;
      if (deadline == null) return;
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        _sleepTimer?.cancel();
        _sleepTimer = null;
        _sleepTimerDeadline = null;
        sleepTimerState.value = SleepTimerState.off;
        unawaited(_player.pause());
        _emitNotice('睡眠定时已到，已暂停播放');
        _notifyChanged();
        return;
      }
      sleepTimerState.value = SleepTimerState(mode: mode, remaining: remaining);
    });
    _notifyChanged();
  }

  void _cacheSongInBackground(Song song) {
    if (kIsWeb) return;
    final musicUrl = SongParserService.buildMusicUrl(song.id, song.gameVersion);
    if (musicUrl.isEmpty || _cachingUrls.contains(musicUrl)) return;
    _cachingUrls.add(musicUrl);
    CustomCacheManager.getMusicFile(musicUrl)
        .then((_) {})
        .catchError((Object e) {
          _cachingUrls.remove(musicUrl);
          debugPrint('后台缓存音乐失败: $musicUrl, 错误: $e');
        });
  }

  @visibleForTesting
  void seedQueueForTest(
    List<Song> songs, {
    String? currentSongId,
    String sourceLabel = '全部歌曲',
    ActiveTrackSourceInfo? trackSource,
    PlaybackPlayMode? playMode,
  }) {
    _originalQueue = List<Song>.from(songs);
    _queue = List<Song>.from(songs);
    _playHistory.clear();
    _lastQueueSongId =
        currentSongId ?? (songs.isNotEmpty ? songs.first.id : null);
    _activeHistorySongId = _lastQueueSongId;
    _queueSourceLabel = sourceLabel;
    _queueActiveOnPlayer = false;
    if (playMode != null) {
      _playMode = playMode;
    }
    _upgradedFullTracks.clear();
    _forcedMaimaiCutSongIds.clear();
    activeTrackSource.value =
        trackSource ??
        (_lastQueueSongId != null
            ? ActiveTrackSourceInfo.maimaiCut(_lastQueueSongId!)
            : null);
    _notifyChanged();
  }

  @visibleForTesting
  void simulateTrackTransitionForTest(String newSongId) {
    _lastQueueSongId = newSongId;
    _recordSongTransition(newSongId);
    _notifyChanged();
  }

  @visibleForTesting
  String? popPreviousHistorySongIdForTest() {
    final idx = _popPreviousHistoryIndex(displaySong?.id);
    if (idx == null || idx < 0 || idx >= _queue.length) return null;
    _navigatingBackHistory = true;
    final song = _queue[idx];
    _lastQueueSongId = song.id;
    _recordSongTransition(song.id);
    return song.id;
  }

  @visibleForTesting
  void disposeListenersForTest() {
    _sleepTimer?.cancel();
    _indexSub?.cancel();
    _eventSub?.cancel();
    _processingSub?.cancel();
  }
}
