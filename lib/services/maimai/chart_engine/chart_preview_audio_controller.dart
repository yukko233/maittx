import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:maittx/services/cache/cache_manager.dart';
import 'package:maittx/services/maimai/chart_engine/chart_answer_event.dart';
import 'package:maittx/services/maimai/chart_engine/chart_answer_sounds.dart';
import 'package:maittx/services/maimai/chart_engine/chart_time_mapping.dart';
import 'package:maittx/services/maimai/chart_engine/preview_audio_frame.dart';
import 'package:maittx/services/maimai/simai_chart_parser.dart';
import 'package:maittx/services/song/music_playback_controller.dart';

/// Owns the output clock and every sound belonging to a chart-preview session.
///
/// Ordinary music playback remains on just_audio. This controller uses one
/// SoLoud mixer for preview music, answer sounds, and its inaudible clock voice.
class ChartPreviewAudioController {
  ChartPreviewAudioController({SoLoud? engine})
    : _engine = engine ?? SoLoud.instance;

  static const Duration _anchorLead = Duration(milliseconds: 50);
  static const Duration _fadeDuration = Duration(milliseconds: 15);
  static const Duration _lookAhead = Duration(milliseconds: 500);
  static const Duration _scheduleHeartbeat = Duration(milliseconds: 250);

  /// Pending scheduler budget. Long travel whooshes remain in the map while
  /// playing, so this must comfortably exceed a dense chart's per-window
  /// voice count (tap success + answer tick + whooshes).
  static const int _maxPendingAnswerVoices = 256;
  static const int _maxEngineVoices = 256;

  /// Conservative upper bound on any answer clip's duration at 1x speed
  /// (the longest official slide whoosh is 4.8s). If a scheduled voice is
  /// still alive past this window, SoLoud marked it INAUDIBLE and froze its
  /// offset; reaping it prevents the zombie buildup that eventually starves
  /// the mixer and corrupts resample buffers.
  static const Duration _maxClipLifespan = Duration(seconds: 6);

  /// Tap / BREAK / EX / SLIDE judgement sound index ranges (derived from
  /// [ChartAnswerSounds]).
  static const int minAnswerSoundType = 1;
  static int get maxAnswerSoundType => ChartAnswerSounds.tap.length;

  static const int minBreakSoundType = 1;
  static int get maxBreakSoundType => ChartAnswerSounds.breaks.length;

  static const int minExSoundType = 1;
  static int get maxExSoundType => ChartAnswerSounds.ex.length;

  static const int minSlideSoundType = 1;
  static int get maxSlideSoundType => ChartAnswerSounds.slide.length;

  static const double minPlaybackSpeed = 0.1;
  static const double maxPlaybackSpeed = 1.5;

  /// 正解音/判定音始终按原速（1.0x）播放，倍速设置仅作用于背景音乐与谱面推进。
  static const double answerPlaybackScale = 1.0;

  final SoLoud _engine;
  final ChartPlaybackClock _clock = ChartPlaybackClock();
  final ChartVisualClockSmoother _visualClockSmoother =
      ChartVisualClockSmoother();
  final Stopwatch _smoothWallWatch = Stopwatch();
  final ChartAnswerEventBuilder _eventBuilder = const ChartAnswerEventBuilder();
  final Stopwatch _visualWatch = Stopwatch();
  Duration _cachedOutputLatency = Duration.zero;
  /// Active scheduled voices; one event may own several voices because
  /// distinct note kinds play distinct answer sounds at the same timestamp.
  final Map<int, List<SoundHandle>> _answerHandles = {};
  final _answerQueue = ChartAnswerQueue();

  PreviewAudioPhase _phase = PreviewAudioPhase.loading;
  PreviewClockSource _clockSource = PreviewClockSource.frozen;
  AudioSource? _musicSource;
  final Map<int, AudioSource> _tapSources = {};
  final Map<int, AudioSource> _breakSources = {};
  final Map<int, AudioSource> _exSources = {};
  final Map<int, AudioSource> _slideSources = {};
  AudioSource? _breakSlideSource;
  AudioSource? _answerTickSource;

  /// Officially, judgement SEs played via SoundManager.PlayGameSingleSe
  /// (BREAK/EX/SLIDE/BREAKSLIDE) own a per-purpose channel: starting a new
  /// one stops the previous at the new event's engine timestamp. Tap success
  /// and the answer tick use PlayGameSE and freely overlap instead.
  final Map<ChartAnswerSound, SoundHandle> _channelHandles = {};
  final Map<ChartAnswerSound, Duration> _channelTimes = {};

  /// Dense-gap tail trimming only exists to keep freely-overlapping voices
  /// (tap success / answer tick) from smearing; channel-owned sounds replace
  /// each other exactly like the game does.
  static const Set<ChartAnswerSound> _channelSounds = {
    ChartAnswerSound.ex,
    ChartAnswerSound.breakNote,
    ChartAnswerSound.slide,
    ChartAnswerSound.breakSlide,
  };
  SoundHandle? _musicHandle;
  SoundHandle? _clockHandle;
  Timer? _answerTimer;
  StreamSubscription<AudioDeviceStartFailure>? _deviceFailureSubscription;
  Future<void>? _prepareTask;
  List<ChartAnswerEvent> _events = const [];
  ChartTimeMapping? _mapping;
  Duration _musicLength = Duration.zero;
  Duration _pausedPosition = Duration.zero;
  Duration _visualStartPosition = Duration.zero;
  Duration _startAnchor = Duration.zero;
  double _speed = 1;
  int _musicOffsetMs = 0;
  int _answerOffsetMs = 0;
  double _musicVolume = 0.8;
  double _answerVolume = 0.5;
  bool _answerEnabled = false;
  int _answerSoundType = minAnswerSoundType;
  int _breakSoundType = minBreakSoundType;
  int _exSoundType = minExSoundType;
  int _slideSoundType = minSlideSoundType;
  bool _audioAvailable = false;
  String? _webMusicUrl;
  Timer? _webMusicStartTimer;
  bool _musicEnded = false;
  bool _disposed = false;
  int _generation = 0;
  Object? _lastError;

  PreviewAudioPhase get phase => _phase;
  bool get audioAvailable => _audioAvailable;
  bool get answerAvailable =>
      _tapSources.isNotEmpty ||
      _breakSources.isNotEmpty ||
      _exSources.isNotEmpty ||
      _slideSources.isNotEmpty ||
      _breakSlideSource != null ||
      _answerTickSource != null;
  int get answerSoundType => _answerSoundType;
  int get breakSoundType => _breakSoundType;
  int get exSoundType => _exSoundType;
  int get slideSoundType => _slideSoundType;
  Object? get lastError => _lastError;

  AudioSource? _sourceFor(ChartAnswerSound sound) => switch (sound) {
    ChartAnswerSound.tap =>
      _tapSources[_answerSoundType] ?? _tapSources.values.firstOrNull,
    ChartAnswerSound.ex =>
      _exSources[_exSoundType] ?? _exSources.values.firstOrNull,
    ChartAnswerSound.breakNote =>
      _breakSources[_breakSoundType] ?? _breakSources.values.firstOrNull,
    ChartAnswerSound.slide =>
      _slideSources[_slideSoundType] ?? _slideSources.values.firstOrNull,
    ChartAnswerSound.breakSlide => _breakSlideSource,
    ChartAnswerSound.answerTick => _answerTickSource,
  };

  Future<void> prepare({
    required String musicUrl,
    required SimaiChart chart,
    required ChartTimeMapping mapping,
    required double speed,
    required int musicOffsetMs,
    required int answerOffsetMs,
    required double musicVolume,
    required double answerVolume,
    required bool answerEnabled,
    int answerSoundType = minAnswerSoundType,
    int breakSoundType = minBreakSoundType,
    int exSoundType = minExSoundType,
    int slideSoundType = minSlideSoundType,
  }) {
    final generation = ++_generation;
    _disposed = false;
    _phase = PreviewAudioPhase.loading;
    _clockSource = PreviewClockSource.frozen;
    _lastError = null;
    _mapping = mapping;
    _events = _eventBuilder.build(chart);
    _speed = _clampSpeed(speed);
    _musicOffsetMs = musicOffsetMs;
    _answerOffsetMs = answerOffsetMs;
    _musicVolume = _clampVolume(musicVolume);
    _answerVolume = _clampVolume(answerVolume);
    _answerEnabled = answerEnabled;
    _answerSoundType = answerSoundType.clamp(
      minAnswerSoundType,
      maxAnswerSoundType,
    );
    _breakSoundType = breakSoundType.clamp(minBreakSoundType, maxBreakSoundType);
    _exSoundType = exSoundType.clamp(minExSoundType, maxExSoundType);
    _slideSoundType = slideSoundType.clamp(
      minSlideSoundType,
      maxSlideSoundType,
    );
    final task = _prepare(generation, musicUrl);
    _prepareTask = task;
    return task.whenComplete(() {
      if (identical(_prepareTask, task)) _prepareTask = null;
    });
  }

  Future<void> _prepare(int generation, String musicUrl) async {
    AudioSource? music;
    final answers = <AudioSource>[];
    try {
      await MusicPlaybackController.instance.claimChartPreview(musicUrl);
      if (!_isCurrent(generation)) return;

      // flutter_soloud has no Web engine. Use the application's just_audio
      // player for the music while the preview keeps its wall-clock timeline.
      // This avoids invoking SoLoud's native JS bindings on Chrome.
      if (kIsWeb) {
        _webMusicUrl = musicUrl;
        _audioAvailable = true;
        _phase = PreviewAudioPhase.paused;
        _clockSource = PreviewClockSource.frozen;
        return;
      }

      if (!await _initializeEngine()) {
        _audioAvailable = false;
        _phase = PreviewAudioPhase.visualOnly;
        _lastError = StateError('音频设备无法启动');
        return;
      }
      _deviceFailureSubscription ??= _engine.audioDeviceStartFailures.listen((
        _,
      ) {
        if (_disposed) return;
        _lastError = StateError('音频输出设备意外停止');
        _fallbackToVisualOnly();
      });

      if (kIsWeb) {
        // On Web the browser owns the file system. loadUrl fetches the complete
        // response and hands its bytes to loadMem in memory mode.
        music = await _engine.loadUrl(musicUrl, mode: LoadMode.memory);
      } else {
        final cachedFile = await CustomCacheManager.getMusicFile(musicUrl);
        if (!_isCurrent(generation)) return;
        music = await _engine.loadFile(cachedFile.path, mode: LoadMode.memory);
      }
      if (!_isCurrent(generation)) {
        await _disposeSource(music);
        return;
      }

      Set<String>? availableAssets;
      try {
        final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
        availableAssets = manifest.listAssets().toSet();
      } catch (_) {
        availableAssets = null;
      }

      final taps = <int, AudioSource>{};
      for (final sound in ChartAnswerSounds.tap) {
        final source = await _loadAnswerAsset(
          sound.asset,
          availableAssets: availableAssets,
        );
        if (source != null) {
          taps[sound.type] = source;
          answers.add(source);
        }
      }
      final breaks = <int, AudioSource>{};
      for (final sound in ChartAnswerSounds.breaks) {
        final source = await _loadAnswerAsset(
          sound.asset,
          availableAssets: availableAssets,
        );
        if (source != null) {
          breaks[sound.type] = source;
          answers.add(source);
        }
      }
      final exclips = <int, AudioSource>{};
      for (final sound in ChartAnswerSounds.ex) {
        final source = await _loadAnswerAsset(
          sound.asset,
          availableAssets: availableAssets,
        );
        if (source != null) {
          exclips[sound.type] = source;
          answers.add(source);
        }
      }
      final slides = <int, AudioSource>{};
      for (final sound in ChartAnswerSounds.slide) {
        final source = await _loadAnswerAsset(
          sound.asset,
          availableAssets: availableAssets,
        );
        if (source != null) {
          slides[sound.type] = source;
          answers.add(source);
        }
      }
      final breakSlide = await _loadAnswerAsset(
        ChartAnswerSounds.breakSlideAsset,
        availableAssets: availableAssets,
      );
      if (breakSlide != null) answers.add(breakSlide);
      final answerTick = await _loadAnswerAsset(
        ChartAnswerSounds.answerTickAsset,
        availableAssets: availableAssets,
      );
      if (answerTick != null) answers.add(answerTick);
      if (!_isCurrent(generation)) {
        await _disposeSource(music);
        for (final source in answers) {
          await _disposeSource(source);
        }
        return;
      }

      _musicSource = music;
      _tapSources
        ..clear()
        ..addAll(taps);
      _breakSources
        ..clear()
        ..addAll(breaks);
      _exSources
        ..clear()
        ..addAll(exclips);
      _slideSources
        ..clear()
        ..addAll(slides);
      _breakSlideSource = breakSlide;
      _answerTickSource = answerTick;
      answers.clear();
      _musicLength = _engine.getLength(music);
      _audioAvailable = true;
      _phase = PreviewAudioPhase.paused;
      _clockSource = PreviewClockSource.frozen;
    } catch (error, stackTrace) {
      if (music != null && !identical(music, _musicSource)) {
        await _disposeSource(music);
      }
      for (final source in answers) {
        await _disposeSource(source);
      }
      if (!_isCurrent(generation)) return;
      debugPrint('谱面预览音频准备失败: $error');
      debugPrintStack(label: '谱面预览音频准备堆栈', stackTrace: stackTrace);
      _lastError = error;
      _audioAvailable = false;
      _phase = PreviewAudioPhase.visualOnly;
      _clockSource = PreviewClockSource.visualOnlyWallClock;
    }
  }

  bool _isCurrent(int generation) => !_disposed && generation == _generation;

  Future<AudioSource?> _loadAnswerAsset(
    String path, {
    Set<String>? availableAssets,
  }) async {
    if (availableAssets != null && !availableAssets.contains(path)) {
      return null;
    }
    try {
      final data = await rootBundle.load(path);
      return await _engine.loadMem(
        path,
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        mode: LoadMode.memory,
      );
    } catch (error) {
      debugPrint('谱面预览正解音解码失败($path): $error');
      return null;
    }
  }

  Future<bool> _initializeEngine() async {
    if (_engine.isInitialized) {
      _engine.setMaxActiveVoiceCount(_maxEngineVoices);
      await _engine.startAudioDevice();
      return true;
    }

    const configurations = [
      (buffer: 1024, devicePeriod: 256, renderAhead: 1024),
      (buffer: 2048, devicePeriod: 512, renderAhead: 2048),
    ];
    for (final configuration in configurations) {
      try {
        await _engine.init(
          sampleRate: 48000,
          channels: Channels.stereo,
          lowLatency: true,
          bufferSize: configuration.buffer,
          devicePeriodFrames: configuration.devicePeriod,
          renderAheadFrames: configuration.renderAhead,
        );
        _engine.setMaxActiveVoiceCount(_maxEngineVoices);
        await _engine.startAudioDevice();
        return true;
      } catch (error) {
        debugPrint('SoLoud 预览音频配置初始化失败: $error');
        if (_engine.isInitialized) {
          try {
            await _engine.deinitAsync();
          } catch (deinitError) {
            debugPrint('SoLoud 初始化回退清理失败: $deinitError');
          }
        }
      }
    }
    return false;
  }

  Future<void> start() async {
    if (_disposed) return;
    if (kIsWeb) {
      await _startWebMusic();
      if (!_disposed) _startVisualOnly();
      return;
    }
    if (!_audioAvailable || !_engine.isInitialized || _musicSource == null) {
      _startVisualOnly();
      return;
    }

    try {
      await _engine.startAudioDevice();
      await _cancelAnswerVoices();
      _fadeAndStopMusic();
      _ensureClockVoice();

      final engineNow = _engine.getEngineTime();
      final anchor = engineNow + _anchorLead;
      _startAnchor = anchor;
      _cachedOutputLatency = _engine.getOutputLatency();
      _visualClockSmoother.reset();
      _smoothWallWatch
        ..reset()
        ..start();
      _clock.start(
        engineTime: anchor,
        chartTime: _pausedPosition,
        speed: _speed,
      );
      _clockSource = PreviewClockSource.outputPlayhead;
      _phase = PreviewAudioPhase.starting;
      _musicEnded = false;
      _startMusicAt(anchor, _pausedPosition);
      if (_answerEnabled) _startAnswerScheduler();
    } catch (error, stackTrace) {
      debugPrint('谱面预览音频启动失败: $error');
      debugPrintStack(label: '谱面预览音频启动堆栈', stackTrace: stackTrace);
      _lastError = error;
      _fallbackToVisualOnly();
    }
  }

  Future<void> _startWebMusic() async {
    _webMusicStartTimer?.cancel();
    final musicUrl = _webMusicUrl;
    final mapping = _mapping;
    if (musicUrl == null || mapping == null) return;

    try {
      final player = MusicPlaybackController.instance;
      final prepared = await player.preparePreview(
        Uri.parse(musicUrl),
        musicUrl: musicUrl,
      );
      if (!prepared || _disposed) return;

      final musicPosition = mapping.musicTimeAt(_pausedPosition);
      final sourceOffset = musicPosition.isNegative
          ? Duration.zero
          : musicPosition;
      await player.player.setVolume(_musicVolume);
      await player.player.setSpeed(_speed);
      await player.player.seek(sourceOffset);
      if (_disposed) return;

      final beforeMusicStart = musicPosition.isNegative
          ? Duration(
              microseconds: (-musicPosition.inMicroseconds / _speed).round(),
            )
          : Duration.zero;
      if (beforeMusicStart > Duration.zero) {
        _webMusicStartTimer = Timer(beforeMusicStart, () {
          if (!_disposed && _phase == PreviewAudioPhase.visualOnly) {
            unawaited(player.player.play());
          }
        });
      } else {
        await player.player.play();
      }
    } catch (error, stackTrace) {
      debugPrint('谱面预览网页音频启动失败: $error');
      debugPrintStack(label: '谱面预览网页音频启动堆栈', stackTrace: stackTrace);
      _lastError = error;
      _audioAvailable = false;
    }
  }

  void _startVisualOnly() {
    _cancelAnswerTimer();
    _visualStartPosition = _pausedPosition;
    _visualWatch
      ..reset()
      ..start();
    _clockSource = PreviewClockSource.visualOnlyWallClock;
    _phase = PreviewAudioPhase.visualOnly;
  }

  void _ensureClockVoice() {
    if (_clockHandle != null && _engine.getIsValidVoiceHandle(_clockHandle!)) {
      return;
    }
    final source =
        _tapSources[_answerSoundType] ??
        _tapSources.values.firstOrNull ??
        _musicSource;
    if (source == null) throw StateError('静音时钟音源不存在');
    final handle = _engine.play(source, volume: 0, looping: true);
    if (!_engine.getIsValidVoiceHandle(handle)) {
      throw StateError('无法创建静音时钟 voice');
    }
    _engine.setProtectVoice(handle, true);
    _clockHandle = handle;
  }

  void _startMusicAt(Duration anchor, Duration chartPosition) {
    final source = _musicSource;
    final mapping = _mapping;
    if (source == null || mapping == null) return;

    final musicPosition = mapping.musicTimeAt(chartPosition);
    final sourceOffset = musicPosition.isNegative
        ? Duration.zero
        : musicPosition;
    final beforeMusicStart = musicPosition.isNegative
        ? Duration(
            microseconds: (-musicPosition.inMicroseconds / _speed).round(),
          )
        : Duration.zero;
    final musicStart = anchor + beforeMusicStart;
      final handle = _engine.playScheduled(
        source,
        musicStart,
        volume: 0,
        scale: _speed,
      );
      if (!_engine.getIsValidVoiceHandle(handle)) {
        throw StateError('无法创建谱面音乐 voice');
      }
      _engine.setProtectVoice(handle, true);
      _engine.setInaudibleBehavior(handle, true, false);
      _musicHandle = handle;
    if (sourceOffset > Duration.zero) _engine.seek(handle, sourceOffset);
    _engine.fadeScheduled(handle, musicStart, _musicVolume, _fadeDuration);
  }

  void _fadeAndStopMusic() {
    final handle = _musicHandle;
    if (handle == null || !_engine.isInitialized) return;
    _musicHandle = null;
    try {
      if (_engine.getIsValidVoiceHandle(handle)) {
        _engine.fadeScheduled(
          handle,
          _engine.getEngineTime(),
          0,
          _fadeDuration,
          thenStop: true,
        );
      }
    } catch (error) {
      debugPrint('谱面预览音乐淡出失败: $error');
      _stopHandle(handle);
    }
  }

  Future<void> pause() async {
    if (_phase != PreviewAudioPhase.playing &&
        _phase != PreviewAudioPhase.starting &&
        _phase != PreviewAudioPhase.visualOnly) {
      return;
    }
    final frame = sampleFrame();
    _pausedPosition = frame.chartPosition;
    _phase = PreviewAudioPhase.paused;
    _clockSource = PreviewClockSource.frozen;
    _visualWatch.stop();
    _smoothWallWatch.stop();
    _visualClockSmoother.reset();
    _clock.clear();
    _cancelAnswerTimer();
    _webMusicStartTimer?.cancel();
    _webMusicStartTimer = null;
    if (kIsWeb) {
      await MusicPlaybackController.instance.player.pause();
      return;
    }
    await _cancelAnswerVoices();
    _fadeAndStopMusic();
    final clockHandle = _clockHandle;
    _clockHandle = null;
    if (clockHandle != null) _stopHandle(clockHandle);
  }

  Future<void> seek(Duration chartPosition) async {
    _pausedPosition = _nonNegative(chartPosition);
    _visualClockSmoother.reset();
    _clock.clear();
    _cancelAnswerTimer();
    await _cancelAnswerVoices();
    _fadeAndStopMusic();
    _musicEnded = false;
    if (_phase != PreviewAudioPhase.playing &&
        _phase != PreviewAudioPhase.starting) {
      _phase = PreviewAudioPhase.paused;
      _clockSource = PreviewClockSource.frozen;
    }
  }

  Future<void> setSpeed(double speed) async {
    final next = _clampSpeed(speed);
    if ((next - _speed).abs() < 0.000001) return;
    final active =
        _phase == PreviewAudioPhase.playing ||
        _phase == PreviewAudioPhase.starting;
    if (_phase == PreviewAudioPhase.visualOnly) {
      _pausedPosition = sampleFrame().chartPosition;
      _visualStartPosition = _pausedPosition;
      _visualWatch
        ..reset()
        ..start();
    }
    _speed = next;
    if (kIsWeb) {
      if (_audioAvailable) {
        try {
          await MusicPlaybackController.instance.player.setSpeed(next);
        } catch (error) {
          debugPrint('谱面预览网页音频速度更新失败: $error');
        }
      }
      return;
    }
    if (!active || !_audioAvailable || !_engine.isInitialized) return;

    final engineTime = _engine.getEngineTime();
    _clock.setSpeedAt(engineTime, next);
    final musicHandle = _musicHandle;
    if (musicHandle != null && _engine.getIsValidVoiceHandle(musicHandle)) {
      _engine.setRelativePlaySpeed(musicHandle, next);
    }
    await _rescheduleAnswers();
  }

  Future<void> setChart(SimaiChart chart, Duration position) async {
    final active =
        _phase == PreviewAudioPhase.playing ||
        _phase == PreviewAudioPhase.starting;
    if (active) await pause();
    _events = _eventBuilder.build(chart);
    await seek(position);
    if (active) await start();
  }

  Future<void> setOffsets({
    required ChartTimeMapping mapping,
    required int musicOffsetMs,
    required int answerOffsetMs,
  }) async {
    final musicChanged = musicOffsetMs != _musicOffsetMs;
    final answerChanged = answerOffsetMs != _answerOffsetMs;
    if (!musicChanged && !answerChanged) return;
    final active =
        _phase == PreviewAudioPhase.playing ||
        _phase == PreviewAudioPhase.starting;
    final position = active ? sampleFrame().chartPosition : _pausedPosition;
    _mapping = mapping;
    _musicOffsetMs = musicOffsetMs;
    _answerOffsetMs = answerOffsetMs;
    if (musicChanged && active) {
      await _cancelAnswerVoices();
      _fadeAndStopMusic();
      final anchor = _engine.getEngineTime() + _anchorLead;
      _startAnchor = anchor;
      _cachedOutputLatency = _engine.getOutputLatency();
      _visualClockSmoother.reset();
      _smoothWallWatch
        ..reset()
        ..start();
      _clock.start(engineTime: anchor, chartTime: position, speed: _speed);
      _phase = PreviewAudioPhase.starting;
      _pausedPosition = position;
      _startMusicAt(anchor, position);
      if (_answerEnabled) _startAnswerScheduler();
    } else if (answerChanged) {
      await _rescheduleAnswers();
    }
  }

  void setVolumes({required double music, required double answer}) {
    _musicVolume = _clampVolume(music);
    _answerVolume = _clampVolume(answer);
    if (kIsWeb) {
      unawaited(_setWebMusicVolume());
      return;
    }
    final musicHandle = _musicHandle;
    if (musicHandle != null && _engine.isInitialized) {
      try {
        if (_engine.getIsValidVoiceHandle(musicHandle)) {
          _engine.setVolume(musicHandle, _musicVolume);
        }
      } catch (error) {
        debugPrint('谱面预览音乐音量更新失败: $error');
      }
    }
    for (final handles in _answerHandles.values) {
      for (final handle in handles) {
        try {
          if (_engine.getIsValidVoiceHandle(handle)) {
            _engine.setVolume(handle, _answerVolume);
          }
        } catch (_) {}
      }
    }
  }

  Future<void> _setWebMusicVolume() async {
    try {
      await MusicPlaybackController.instance.player.setVolume(_musicVolume);
    } catch (error) {
      debugPrint('谱面预览网页音频音量更新失败: $error');
    }
  }

  /// Hot-switches the tap success sound (official タップ成功音 Se1..Se8).
  /// All eight variants stay decoded in memory so switching is instant.
  Future<void> setAnswerSoundType(int type) async {
    final next = type.clamp(minAnswerSoundType, maxAnswerSoundType);
    if (_answerSoundType == next) return;
    _answerSoundType = next;
    await _rescheduleAnswers();
  }

  /// Hot-switches the BREAK judgement sound (官方 ブレイク判定サウンド 31 种).
  Future<void> setBreakSoundType(int type) async {
    final next = type.clamp(minBreakSoundType, maxBreakSoundType);
    if (_breakSoundType == next) return;
    _breakSoundType = next;
    await _rescheduleAnswers();
  }

  /// Hot-switches the EX judgement sound (官方 EX判定サウンド 7 种).
  Future<void> setExSoundType(int type) async {
    final next = type.clamp(minExSoundType, maxExSoundType);
    if (_exSoundType == next) return;
    _exSoundType = next;
    await _rescheduleAnswers();
  }

  /// Hot-switches the SLIDE travel whoosh (官方 スライド判定サウンド 31 种).
  Future<void> setSlideSoundType(int type) async {
    final next = type.clamp(minSlideSoundType, maxSlideSoundType);
    if (_slideSoundType == next) return;
    _slideSoundType = next;
    await _rescheduleAnswers();
  }

  /// Immediately plays the given answer clip so the settings page can let
  /// users audition sound types.
  void playAnswerPreview(ChartAnswerSound sound) {
    if (!answerAvailable || !_engine.isInitialized) return;
    final source = _sourceFor(sound);
    if (source == null) return;
    try {
      _engine.play(source, volume: _answerVolume);
    } catch (error) {
      debugPrint('谱面预览正解音试听失败: $error');
    }
  }

  Future<void> setAnswerEnabled(bool enabled) async {
    if (_answerEnabled == enabled) return;
    _answerEnabled = enabled;
    if (!enabled) {
      _cancelAnswerTimer();
      await _cancelAnswerVoices();
      return;
    }
    if (_phase == PreviewAudioPhase.playing ||
        _phase == PreviewAudioPhase.starting) {
      _startAnswerScheduler();
    }
  }

  PreviewAudioFrame sampleFrame() {
    var position = _pausedPosition;
    var latency = Duration.zero;
    if (_phase == PreviewAudioPhase.visualOnly) {
      if (_visualWatch.isRunning) {
        position = Duration(
          microseconds:
              _visualStartPosition.inMicroseconds +
              (_visualWatch.elapsedMicroseconds * _speed).round(),
        );
      }
      _pausedPosition = position;
      return PreviewAudioFrame(
        chartPosition: position,
        phase: _phase,
        clockSource: PreviewClockSource.visualOnlyWallClock,
        outputLatency: Duration.zero,
        musicEnded: true,
      );
    }

    if (_audioAvailable && _engine.isInitialized && _clock.isStarted) {
      try {
        final outputTime = _engine.getPlayheadTime();
        latency = _cachedOutputLatency;
        if (_phase == PreviewAudioPhase.starting && outputTime < _startAnchor) {
          position = _clock.positionAtOutput(
            outputTime,
            anchor: _startAnchor,
            positionAtAnchor: _pausedPosition,
          );
        } else {
          final rawPosition = _clock.positionAtOutput(
            outputTime,
            anchor: _startAnchor,
            positionAtAnchor: _pausedPosition,
          );
          if (_phase == PreviewAudioPhase.starting) {
            _phase = PreviewAudioPhase.playing;
            _visualClockSmoother.reset();
            if (!_smoothWallWatch.isRunning) {
              _smoothWallWatch
                ..reset()
                ..start();
            }
          }
          position = _visualClockSmoother.sample(
            audioChartTime: rawPosition,
            rawOutputPlayhead: outputTime,
            wallTimeUs: _smoothWallWatch.elapsedMicroseconds,
            speed: _speed,
          );
          _pausedPosition = position;
        }
        final mapping = _mapping;
        _musicEnded =
            mapping != null &&
            !mapping.musicTimeAt(position).isNegative &&
            mapping.musicTimeAt(position) >= _musicLength;
      } catch (error) {
        _lastError = error;
        _fallbackToVisualOnly();
        position = _pausedPosition;
      }
    }

    return PreviewAudioFrame(
      chartPosition: position,
      phase: _phase,
      clockSource: _clockSource,
      outputLatency: latency,
      musicEnded: _musicEnded,
    );
  }

  void _startAnswerScheduler() {
    if (!_answerEnabled) return;
    _cancelAnswerTimer();
    _scheduleAnswerEvents();
    _answerTimer = Timer.periodic(_scheduleHeartbeat, (_) {
      _scheduleAnswerEvents();
      if (kDebugMode && kDebugPrintVoiceStats) {
        var pending = 0;
        for (final handles in _answerHandles.values) {
          pending += handles.length;
        }
        debugPrint(
          '正解音voice统计: active=${_engine.isInitialized ? _engine.getActiveVoiceCount() : -1} '
          'pending=$pending events=${_answerQueue.scheduled.length}',
        );
      }
    });
  }

  /// Debug-only switch for per-heartbeat voice statistics while testing.
  static const bool kDebugPrintVoiceStats = bool.fromEnvironment(
    'MAITTX_VOICE_STATS',
  );

  void _cancelAnswerTimer() {
    _answerTimer?.cancel();
    _answerTimer = null;
  }

  Future<void> _rescheduleAnswers() async {
    if (!_audioAvailable || !_engine.isInitialized) return;
    final cancelled = _answerQueue.cancelPending(_engine.getEngineTime());
    final handles = <SoundHandle>{
      for (final index in cancelled) ...?_answerHandles.remove(index),
    };
    _channelHandles.removeWhere((_, handle) => handles.contains(handle));
    _channelTimes.removeWhere((sound, _) => !_channelHandles.containsKey(sound));
    // SoLoud issues the native stop synchronously. Waiting for its completion
    // callbacks here can leave the next 300 ms of dense notes unscheduled.
    for (final handle in handles) {
      unawaited(_stopHandle(handle));
    }
    _scheduleAnswerEvents(replacing: cancelled);
  }

  void _scheduleAnswerEvents({Set<int> replacing = const {}}) {
    if (!_answerEnabled ||
        !_audioAvailable ||
        !_engine.isInitialized ||
        (_phase != PreviewAudioPhase.playing &&
            _phase != PreviewAudioPhase.starting)) {
      return;
    }
    if (!answerAvailable) return;

    _answerQueue.advance(_engine.getEngineTime());
    _answerHandles.removeWhere((index, handles) {
      handles.removeWhere((handle) => !_engine.getIsValidVoiceHandle(handle));
      return handles.isEmpty;
    });
    final outputTime = _engine.getPlayheadTime();
    var outputChart = _clock.positionAt(outputTime);
    if (_phase == PreviewAudioPhase.starting && outputTime < _startAnchor) {
      outputChart = _clock.positionAtOutput(
        outputTime,
        anchor: _startAnchor,
        positionAtAnchor: _pausedPosition,
      );
    }
    // Reap zombie voices: if SoLoud ever excludes a voice from its audible
    // set, it stops advancing and never reaches hasEnded(), staying in the
    // voice table forever. Any event older than the longest clip span has
    // definitely finished playing.
    // 正解音按 1.0x 原速播放，最长素材真实耗时不超过 _maxClipLifespan，
    // 换算到谱面时间轴即为 _maxClipLifespan * _speed。
    final maxAge = Duration(
      microseconds: (_maxClipLifespan.inMicroseconds * _speed).round(),
    );
    _answerHandles.removeWhere((index, handles) {
      if (index >= _events.length) return true;
      final age =
          outputChart -
          ChartAnswerSchedule.sourceStartTime(_events[index], _answerOffsetMs);
      if (age <= maxAge) return false;
      for (final handle in handles) {
        unawaited(_stopHandle(handle));
      }
      return true;
    });
    var horizon = _clock.positionAt(outputTime + _lookAhead);
    if (horizon < _pausedPosition && _phase == PreviewAudioPhase.starting) {
      horizon = _pausedPosition + _lookAhead;
    }

    var pendingVoices = 0;
    for (final handles in _answerHandles.values) {
      pendingVoices += handles.length;
    }
    final eligible = ChartAnswerSchedule.selectIndexes(
      events: _events,
      chartPosition: outputChart,
      throughChartPosition: horizon,
      offsetMs: _answerOffsetMs,
      alreadyScheduled: _answerQueue.scheduled,
      replacing: replacing,
      maxVoices: _maxPendingAnswerVoices - pendingVoices,
    );
    for (final index in eligible) {
      final event = _events[index];
      final sourceStartChart = ChartAnswerSchedule.sourceStartTime(
        event,
        _answerOffsetMs,
      );
      final scheduledAt = _clock.engineTimeAt(sourceStartChart);
      if (!ChartAnswerSchedule.isAheadOfOutput(scheduledAt, outputTime)) {
        continue;
      }
      final trimDuration = ChartAnswerSchedule.tailLimit(
        events: _events,
        index: index,
        speed: _speed,
      );

      final handles = <SoundHandle>[];
      for (final sound in event.sounds) {
        final source = _sourceFor(sound);
        if (source == null) continue;
        try {
          // Channel-owned sounds (EX/BREAK/SLIDE/BREAKSLIDE) replace their
          // predecessor like the game's PlayGameSingleSe; overlapping sounds
          // (tap success / answer tick) keep the dense-gap tail trim instead.
          final duration = _channelSounds.contains(sound)
              ? null
              : trimDuration;
          final handle = _engine.playScheduled(
            source,
            scheduledAt,
            duration: duration,
            volume: _answerVolume,
            scale: answerPlaybackScale,
          );
          if (!_engine.getIsValidVoiceHandle(handle)) continue;
          // Mark every voice mustTick so SoLoud never stops advancing it if
          // a dense passage momentarily exceeds the audible voice cap;
          // otherwise its offset freezes and it leaks forever.
          _engine.setInaudibleBehavior(handle, true, false);
          handles.add(handle);
          if (_channelSounds.contains(sound)) {
            final previous = _channelHandles[sound];
            final previousAt = _channelTimes[sound];
            // Schedule the stop at the new event's start time rather than
            // calling stop() now: the scheduler runs 500ms ahead of the
            // playhead, so an immediate stop() would kill the predecessor
            // before it even starts playing.
            if (previous != null &&
                !identical(previous, handle) &&
                _engine.getIsValidVoiceHandle(previous) &&
                (previousAt == null || scheduledAt > previousAt)) {
              _engine.stopScheduled(previous, scheduledAt);
            }
            _channelHandles[sound] = handle;
            _channelTimes[sound] = scheduledAt;
          }
        } catch (error) {
          debugPrint('谱面预览正解音排程失败: $error');
        }
      }
      if (handles.isNotEmpty) {
        _answerQueue.record(index, scheduledAt);
        _answerHandles[index] = handles;
      }
    }
  }

  Future<void> _cancelAnswerVoices() async {
    final handles = _answerHandles.values.expand((list) => list).toList();
    _answerHandles.clear();
    _answerQueue.clear();
    _channelHandles.clear();
    _channelTimes.clear();
    await Future.wait(handles.map(_stopHandle));
  }

  Future<void> _stopHandle(SoundHandle handle) async {
    if (!_engine.isInitialized) return;
    try {
      if (_engine.getIsValidVoiceHandle(handle)) await _engine.stop(handle);
    } catch (_) {}
  }

  void _fallbackToVisualOnly() {
    _cancelAnswerTimer();
    _visualStartPosition = _pausedPosition;
    _visualWatch
      ..reset()
      ..start();
    _clock.clear();
    _clockSource = PreviewClockSource.visualOnlyWallClock;
    _audioAvailable = false;
    _phase = PreviewAudioPhase.visualOnly;
    unawaited(_cancelAnswerVoices());
    _fadeAndStopMusic();
    final clockHandle = _clockHandle;
    _clockHandle = null;
    if (clockHandle != null) unawaited(_stopHandle(clockHandle));
  }

  Future<void> disposeSession() async {
    _disposed = true;
    ++_generation;
    _phase = PreviewAudioPhase.disposed;
    _clockSource = PreviewClockSource.frozen;
    _cancelAnswerTimer();
    _webMusicStartTimer?.cancel();
    _webMusicStartTimer = null;
    _visualWatch.stop();
    _smoothWallWatch.stop();
    _visualClockSmoother.reset();
    final preparing = _prepareTask;
    if (preparing != null) {
      try {
        await preparing;
      } catch (_) {}
    }

    if (kIsWeb) {
      try {
        await MusicPlaybackController.instance.player.stop();
      } catch (_) {}
    } else if (_engine.isInitialized) {
      try {
        _engine.stopAll();
      } catch (_) {}
      final sources = <AudioSource>{
        if (_musicSource != null) _musicSource!,
        ..._tapSources.values,
        ..._breakSources.values,
        ..._exSources.values,
        ..._slideSources.values,
        if (_breakSlideSource != null) _breakSlideSource!,
        if (_answerTickSource != null) _answerTickSource!,
      };
      for (final source in sources) {
        await _disposeSource(source);
      }
      try {
        await _engine.deinitAsync();
      } catch (error) {
        debugPrint('SoLoud 谱面预览会话关闭失败: $error');
      }
    }
    await _deviceFailureSubscription?.cancel();
    _deviceFailureSubscription = null;
    _musicSource = null;
    _tapSources.clear();
    _breakSources.clear();
    _exSources.clear();
    _slideSources.clear();
    _breakSlideSource = null;
    _answerTickSource = null;
    _channelHandles.clear();
    _channelTimes.clear();
    _musicHandle = null;
    _clockHandle = null;
    _answerHandles.clear();
    _answerQueue.clear();
    _events = const [];
    _clock.clear();
    _musicLength = Duration.zero;
    _webMusicUrl = null;
    _audioAvailable = false;
    _musicEnded = false;
  }

  Future<void> _disposeSource(AudioSource? source) async {
    if (source == null || !_engine.isInitialized) return;
    try {
      await _engine.disposeSource(source);
    } catch (_) {}
  }

  static Duration _nonNegative(Duration value) =>
      value.isNegative ? Duration.zero : value;

  static double _clampSpeed(double speed) =>
      (speed.isFinite ? speed : 1)
          .clamp(minPlaybackSpeed, maxPlaybackSpeed)
          .toDouble();

  static double _clampVolume(double volume) =>
      (volume.isFinite ? volume : 0).clamp(0.0, 1.0).toDouble();
}
