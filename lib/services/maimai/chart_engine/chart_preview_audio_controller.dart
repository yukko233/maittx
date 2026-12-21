import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:maittx/services/cache/cache_manager.dart';
import 'package:maittx/services/maimai/chart_engine/chart_answer_event.dart';
import 'package:maittx/services/maimai/chart_engine/chart_answer_sounds.dart';
import 'package:maittx/services/maimai/chart_engine/chart_sfx_track_renderer.dart';
import 'package:maittx/services/maimai/chart_engine/chart_time_mapping.dart';
import 'package:maittx/services/maimai/chart_engine/preview_audio_frame.dart';
import 'package:maittx/services/maimai/simai_chart_parser.dart';
import 'package:maittx/services/song/music_playback_controller.dart';

/// Owns the output clock and every sound belonging to a chart-preview session.
///
/// Ordinary music playback remains on just_audio. This controller uses one
/// SoLoud mixer for preview music, one streaming MajdataPlay-style SFX PCM
/// track ([ChartSfxTrackRenderer] -> `SoLoud.setBufferStream`), and its
/// inaudible clock voice.
class ChartPreviewAudioController {
  ChartPreviewAudioController({SoLoud? engine})
    : _engine = engine ?? SoLoud.instance;

  static const Duration _anchorLead = Duration(milliseconds: 50);
  static const Duration _fadeDuration = Duration(milliseconds: 15);
  static const int _maxEngineVoices = 64;

  static const int _sfxSampleRate = ChartSfxTrackRenderer.defaultSampleRate;
  static const int _sfxChannels = 2;
  static const int _sfxBytesPerFrame = _sfxChannels * 4; // f32le stereo
  static const int _sfxChunkFrames = 12000; // 250ms per rendered chunk
  static const int _sfxChunkBytes = _sfxChunkFrames * _sfxBytesPerFrame;
  static const Duration _sfxMaxBufferDuration = Duration(seconds: 4);
  static const int _sfxMaxBufferBytes = 4 * _sfxSampleRate * _sfxBytesPerFrame;
  static const double _sfxTargetBufferedSeconds = 1.5;
  static const double _sfxBufferingTimeNeeds = 0.05;
  static const Duration _sfxFeedInterval = Duration(milliseconds: 150);
  static const Duration _sfxRetireDisposeDelay = Duration(milliseconds: 60);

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

  /// 串行化全局 SoLoud 单例的会话生命周期，防止快速退出再进入另一首谱面时
  /// 旧页面的异步 deinitAsync 与新页面的 init 产生竞态。
  static Future<void> _engineLifecycleChain = Future<void>.value();

  static Future<T> _runEngineLifecycle<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _engineLifecycleChain = _engineLifecycleChain
        .catchError((Object _) {})
        .then((_) async {
          try {
            completer.complete(await action());
          } catch (error, stackTrace) {
            completer.completeError(error, stackTrace);
          }
        });
    return completer.future;
  }

  final SoLoud _engine;
  final ChartPlaybackClock _clock = ChartPlaybackClock();
  final ChartVisualClockSmoother _visualClockSmoother =
      ChartVisualClockSmoother();
  final Stopwatch _smoothWallWatch = Stopwatch();
  final ChartAnswerEventBuilder _eventBuilder = const ChartAnswerEventBuilder();
  final Stopwatch _visualWatch = Stopwatch();
  Duration _cachedOutputLatency = Duration.zero;

  PreviewAudioPhase _phase = PreviewAudioPhase.loading;
  PreviewClockSource _clockSource = PreviewClockSource.frozen;
  AudioSource? _musicSource;

  /// Decoded MajdataPlay SFX PCM clips mixed into the streaming SFX track.
  final Map<int, ChartSfxPcm> _tapClips = {};
  final Map<int, ChartSfxPcm> _breakClips = {};
  final Map<int, ChartSfxPcm> _exClips = {};
  final Map<int, ChartSfxPcm> _slideClips = {};
  ChartSfxPcm? _breakTapClip;
  ChartSfxPcm? _breakSlideClip;
  ChartSfxPcm? _breakSlideEndClip;
  ChartSfxPcm? _touchClip;
  ChartSfxPcm? _hanabiClip;
  ChartSfxPcm? _touchHoldRiserClip;
  ChartSfxPcm? _answerTickClip;

  /// Lightweight SoLoud sources kept for settings audition previews & clock.
  final Map<int, AudioSource> _tapSources = {};
  final Map<int, AudioSource> _breakSources = {};
  final Map<int, AudioSource> _exSources = {};
  final Map<int, AudioSource> _slideSources = {};
  AudioSource? _breakSlideSource;
  AudioSource? _answerTickSource;

  /// Two independent streaming SFX tracks:
  /// - `_answerChannel`: MajdataPlay note/judge SFX (tap/ex/break/slide/touch/hanabi/riser)
  ///   controlled by 正解音 settings.
  /// - `_judgeChannel`: rhythmic guide click (`answer.wav`) controlled by 击打音 settings.
  final _SfxStreamChannel _answerChannel = _SfxStreamChannel();
  final _SfxStreamChannel _judgeChannel = _SfxStreamChannel();
  final Float32List _sfxChunkScratch = Float32List(_sfxChunkFrames * _sfxChannels);
  final Set<AudioSource> _retiredSfxSources = {};
  final Set<Timer> _retireTimers = {};

  SoundHandle? _musicHandle;
  SoundHandle? _clockHandle;
  Timer? _answerTimer;
  StreamSubscription<AudioDeviceStartFailure>? _deviceFailureSubscription;
  Future<void>? _prepareTask;
  List<ChartAnswerEvent> _events = const [];
  List<ChartTouchHoldSpan> _touchHoldSpans = const [];
  ChartTimeMapping? _mapping;
  Duration _musicLength = Duration.zero;
  Duration _pausedPosition = Duration.zero;
  Duration _visualStartPosition = Duration.zero;
  Duration _startAnchor = Duration.zero;
  Duration _musicStartEngineTime = Duration.zero;
  double _speed = 1;
  int _musicOffsetMs = 0;
  int _answerOffsetMs = 0;
  int _judgeOffsetMs = 0;
  double _musicVolume = 0.8;
  double _answerVolume = 0.5;
  double _judgeVolume = 0.5;
  bool _answerEnabled = false;
  bool _judgeEnabled = false;
  int _answerSoundType = minAnswerSoundType;
  int _breakSoundType = minBreakSoundType;
  int _exSoundType = minExSoundType;
  int _slideSoundType = minSlideSoundType;
  ChartSfxVolumes _sfxVolumes = const ChartSfxVolumes();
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
      _tapClips.isNotEmpty ||
      _breakClips.isNotEmpty ||
      _exClips.isNotEmpty ||
      _slideClips.isNotEmpty ||
      _breakTapClip != null ||
      _breakSlideClip != null ||
      _breakSlideEndClip != null ||
      _touchClip != null ||
      _hanabiClip != null ||
      _touchHoldRiserClip != null ||
      _answerTickClip != null;
  int get answerSoundType => _answerSoundType;
  int get breakSoundType => _breakSoundType;
  int get exSoundType => _exSoundType;
  int get slideSoundType => _slideSoundType;
  ChartSfxVolumes get sfxVolumes => _sfxVolumes;
  Object? get lastError => _lastError;

  AudioSource? _previewSourceFor(ChartAnswerSound sound) => switch (sound) {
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
    ChartAnswerSound.breakTap =>
      _breakSources[_breakSoundType] ?? _breakSources.values.firstOrNull,
    ChartAnswerSound.breakSlideEnd => _breakSlideSource,
    ChartAnswerSound.touch =>
      _tapSources[_answerSoundType] ?? _tapSources.values.firstOrNull,
    ChartAnswerSound.hanabi => null,
    ChartAnswerSound.touchHoldRiser => null,
  };

  Map<ChartAnswerSound, ChartSfxPcm> _currentAnswerClips() {
    final map = <ChartAnswerSound, ChartSfxPcm>{};
    final tap = _tapClips[_answerSoundType] ?? _tapClips.values.firstOrNull;
    if (tap != null) map[ChartAnswerSound.tap] = tap;
    final ex = _exClips[_exSoundType] ?? _exClips.values.firstOrNull;
    if (ex != null) map[ChartAnswerSound.ex] = ex;
    final brk = _breakClips[_breakSoundType] ?? _breakClips.values.firstOrNull;
    if (brk != null) map[ChartAnswerSound.breakNote] = brk;
    final slide = _slideClips[_slideSoundType] ?? _slideClips.values.firstOrNull;
    if (slide != null) map[ChartAnswerSound.slide] = slide;
    if (_breakTapClip != null) map[ChartAnswerSound.breakTap] = _breakTapClip!;
    if (_breakSlideClip != null) {
      map[ChartAnswerSound.breakSlide] = _breakSlideClip!;
    }
    if (_breakSlideEndClip != null) {
      map[ChartAnswerSound.breakSlideEnd] = _breakSlideEndClip!;
    }
    if (_touchClip != null) map[ChartAnswerSound.touch] = _touchClip!;
    if (_hanabiClip != null) map[ChartAnswerSound.hanabi] = _hanabiClip!;
    if (_touchHoldRiserClip != null) {
      map[ChartAnswerSound.touchHoldRiser] = _touchHoldRiserClip!;
    }
    return map;
  }

  Map<ChartAnswerSound, ChartSfxPcm> _currentJudgeClips() => {
    if (_answerTickClip != null) ChartAnswerSound.answerTick: _answerTickClip!,
  };

  Future<void> prepare({
    required String musicUrl,
    required SimaiChart chart,
    required ChartTimeMapping mapping,
    required double speed,
    required int musicOffsetMs,
    required int answerOffsetMs,
    int? judgeOffsetMs,
    required double musicVolume,
    required double answerVolume,
    double? judgeVolume,
    required bool answerEnabled,
    bool? judgeEnabled,
    int answerSoundType = minAnswerSoundType,
    int breakSoundType = minBreakSoundType,
    int exSoundType = minExSoundType,
    int slideSoundType = minSlideSoundType,
    ChartSfxVolumes sfxVolumes = const ChartSfxVolumes(),
  }) {
    final generation = ++_generation;
    _disposed = false;
    _phase = PreviewAudioPhase.loading;
    _clockSource = PreviewClockSource.frozen;
    _lastError = null;
    _mapping = mapping;
    _events = _eventBuilder.build(chart);
    _touchHoldSpans = _eventBuilder.buildTouchHoldSpans(chart);
    _speed = _clampSpeed(speed);
    _musicOffsetMs = musicOffsetMs;
    _answerOffsetMs = answerOffsetMs;
    _judgeOffsetMs = judgeOffsetMs ?? answerOffsetMs;
    _musicVolume = _clampVolume(musicVolume);
    _answerVolume = _clampVolume(answerVolume);
    _judgeVolume = _clampVolume(judgeVolume ?? answerVolume);
    _answerEnabled = answerEnabled;
    _judgeEnabled = judgeEnabled ?? answerEnabled;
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
    _sfxVolumes = sfxVolumes;
    final task = _prepare(generation, musicUrl);
    _prepareTask = task;
    return task.whenComplete(() {
      if (identical(_prepareTask, task)) _prepareTask = null;
    });
  }

  Future<void> _prepare(int generation, String musicUrl) async {
    AudioSource? music;
    final previewSources = <AudioSource>[];
    try {
      await MusicPlaybackController.instance.claimChartPreview(musicUrl);
      if (!_isCurrent(generation)) return;

      if (kIsWeb) {
        _webMusicUrl = musicUrl;
        _audioAvailable = true;
        _phase = PreviewAudioPhase.paused;
        _clockSource = PreviewClockSource.frozen;
        return;
      }

      if (!await _runEngineLifecycle(_initializeEngine)) {
        _audioAvailable = false;
        _phase = PreviewAudioPhase.visualOnly;
        _lastError = StateError('音频设备无法启动');
        return;
      }
      if (!_isCurrent(generation)) return;
      _deviceFailureSubscription ??= _engine.audioDeviceStartFailures.listen((
        _,
      ) {
        if (_disposed) return;
        _lastError = StateError('音频输出设备意外停止');
        _fallbackToVisualOnly();
      });

      final cachedFile = await CustomCacheManager.getMusicFile(musicUrl);
      if (!_isCurrent(generation)) return;
      music = await _engine.loadFile(cachedFile.path, mode: LoadMode.memory);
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

      final tapClips = <int, ChartSfxPcm>{};
      final tapSources = <int, AudioSource>{};
      for (final sound in ChartAnswerSounds.tap) {
        final loaded = await _loadSfxAsset(
          sound.asset,
          availableAssets: availableAssets,
          loadPreviewSource: true,
        );
        if (loaded.pcm != null) tapClips[sound.type] = loaded.pcm!;
        if (loaded.previewSource != null) {
          tapSources[sound.type] = loaded.previewSource!;
          previewSources.add(loaded.previewSource!);
        }
      }

      final breakClips = <int, ChartSfxPcm>{};
      final breakSources = <int, AudioSource>{};
      for (final sound in ChartAnswerSounds.breaks) {
        final loaded = await _loadSfxAsset(
          sound.asset,
          availableAssets: availableAssets,
          loadPreviewSource: true,
        );
        if (loaded.pcm != null) breakClips[sound.type] = loaded.pcm!;
        if (loaded.previewSource != null) {
          breakSources[sound.type] = loaded.previewSource!;
          previewSources.add(loaded.previewSource!);
        }
      }

      final exClips = <int, ChartSfxPcm>{};
      final exSources = <int, AudioSource>{};
      for (final sound in ChartAnswerSounds.ex) {
        final loaded = await _loadSfxAsset(
          sound.asset,
          availableAssets: availableAssets,
          loadPreviewSource: true,
        );
        if (loaded.pcm != null) exClips[sound.type] = loaded.pcm!;
        if (loaded.previewSource != null) {
          exSources[sound.type] = loaded.previewSource!;
          previewSources.add(loaded.previewSource!);
        }
      }

      final slideClips = <int, ChartSfxPcm>{};
      final slideSources = <int, AudioSource>{};
      for (final sound in ChartAnswerSounds.slide) {
        final loaded = await _loadSfxAsset(
          sound.asset,
          availableAssets: availableAssets,
          loadPreviewSource: true,
        );
        if (loaded.pcm != null) slideClips[sound.type] = loaded.pcm!;
        if (loaded.previewSource != null) {
          slideSources[sound.type] = loaded.previewSource!;
          previewSources.add(loaded.previewSource!);
        }
      }

      final breakTap = await _loadSfxAsset(
        ChartAnswerSounds.breakTapAsset,
        availableAssets: availableAssets,
      );
      final breakSlide = await _loadSfxAsset(
        ChartAnswerSounds.breakSlideAsset,
        availableAssets: availableAssets,
        loadPreviewSource: true,
      );
      if (breakSlide.previewSource != null) {
        previewSources.add(breakSlide.previewSource!);
      }
      final breakSlideEnd = await _loadSfxAsset(
        ChartAnswerSounds.breakSlideEndAsset,
        availableAssets: availableAssets,
      );
      final touch = await _loadSfxAsset(
        ChartAnswerSounds.touchAsset,
        availableAssets: availableAssets,
      );
      final hanabi = await _loadSfxAsset(
        ChartAnswerSounds.hanabiAsset,
        availableAssets: availableAssets,
      );
      final touchHoldRiser = await _loadSfxAsset(
        ChartAnswerSounds.touchHoldRiserAsset,
        availableAssets: availableAssets,
      );
      final answerTick = await _loadSfxAsset(
        ChartAnswerSounds.answerTickAsset,
        availableAssets: availableAssets,
        loadPreviewSource: true,
      );
      if (answerTick.previewSource != null) {
        previewSources.add(answerTick.previewSource!);
      }

      if (!_isCurrent(generation)) {
        await _disposeSource(music);
        for (final source in previewSources) {
          await _disposeSource(source);
        }
        return;
      }

      _musicSource = music;
      _tapClips
        ..clear()
        ..addAll(tapClips);
      _breakClips
        ..clear()
        ..addAll(breakClips);
      _exClips
        ..clear()
        ..addAll(exClips);
      _slideClips
        ..clear()
        ..addAll(slideClips);
      _breakTapClip = breakTap.pcm;
      _breakSlideClip = breakSlide.pcm;
      _breakSlideEndClip = breakSlideEnd.pcm;
      _touchClip = touch.pcm;
      _hanabiClip = hanabi.pcm;
      _touchHoldRiserClip = touchHoldRiser.pcm;
      _answerTickClip = answerTick.pcm;

      _tapSources
        ..clear()
        ..addAll(tapSources);
      _breakSources
        ..clear()
        ..addAll(breakSources);
      _exSources
        ..clear()
        ..addAll(exSources);
      _slideSources
        ..clear()
        ..addAll(slideSources);
      _breakSlideSource = breakSlide.previewSource;
      _answerTickSource = answerTick.previewSource;
      previewSources.clear();

      _musicLength = _engine.getLength(music);
      _audioAvailable = true;
      _phase = PreviewAudioPhase.paused;
      _clockSource = PreviewClockSource.frozen;
    } catch (error, stackTrace) {
      if (music != null && !identical(music, _musicSource)) {
        await _disposeSource(music);
      }
      for (final source in previewSources) {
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

  Future<({ChartSfxPcm? pcm, AudioSource? previewSource})> _loadSfxAsset(
    String path, {
    Set<String>? availableAssets,
    bool loadPreviewSource = false,
  }) async {
    if (availableAssets != null && !availableAssets.contains(path)) {
      return (pcm: null, previewSource: null);
    }
    try {
      final data = await rootBundle.load(path);
      final bytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      final pcm = ChartSfxPcm.decodeWav(
        bytes,
        targetSampleRate: _sfxSampleRate,
      );
      AudioSource? previewSource;
      if (loadPreviewSource && _engine.isInitialized) {
        previewSource = await _engine.loadMem(
          path,
          bytes,
          mode: LoadMode.memory,
        );
      }
      return (pcm: pcm, previewSource: previewSource);
    } catch (error) {
      debugPrint('谱面预览正解音解码失败($path): $error');
      return (pcm: null, previewSource: null);
    }
  }

  Future<bool> _initializeEngine() async {
    if (_engine.isInitialized) {
      _engine.setMaxActiveVoiceCount(_maxEngineVoices);
      await _engine.startAudioDevice();
      return true;
    }

    // 显式关闭 renderAheadFrames（设为 0），走 SoLoud 经典确定性直接混音路径：
    // 1. 避免 flutter_soloud 5.0.2 render-ahead retroactive re-mix 在半程调速/
    //    调音量时回滚音乐 seek 状态或破坏排程；
    // 2. 直混路径下 getPlayheadTime() == getEngineTime()，音乐与流式 SFX 轨道
    //    共享同一单调采样时钟域，实现零漂移采样级对齐。
    const bufferSizes = [1024, 2048];
    for (final bufferSize in bufferSizes) {
      try {
        await _engine.init(
          sampleRate: _sfxSampleRate,
          channels: Channels.stereo,
          lowLatency: true,
          bufferSize: bufferSize,
          devicePeriodFrames: 0,
          renderAheadFrames: 0,
        );
        _engine.setMaxActiveVoiceCount(_maxEngineVoices);
        await _engine.startAudioDevice();
        return true;
      } catch (error) {
        debugPrint('SoLoud 预览音频配置初始化失败(bufferSize=$bufferSize): $error');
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
      _stopAllSfxStreams(fadeOut: false);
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
      _startActiveSfxStreamsAt(anchor, _pausedPosition);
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
    _musicStartEngineTime = musicStart;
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
      unawaited(_stopHandle(handle));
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
    _webMusicStartTimer?.cancel();
    _webMusicStartTimer = null;
    if (kIsWeb) {
      await MusicPlaybackController.instance.player.pause();
      return;
    }
    _stopAllSfxStreams(fadeOut: true);
    _fadeAndStopMusic();
    final clockHandle = _clockHandle;
    _clockHandle = null;
    if (clockHandle != null) unawaited(_stopHandle(clockHandle));
  }

  Future<void> seek(Duration chartPosition) async {
    _pausedPosition = _nonNegative(chartPosition);
    _visualClockSmoother.reset();
    _clock.clear();
    _stopAllSfxStreams(fadeOut: false);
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
    if (engineTime < _startAnchor) {
      // 尚未抵达起播锚点：直接以新倍速重建当前锚点，避免分段早于 _startAnchor。
      final position = _pausedPosition;
      _stopAllSfxStreams(fadeOut: false);
      _fadeAndStopMusic();
      final anchor = engineTime + _anchorLead;
      _startAnchor = anchor;
      _clock.start(engineTime: anchor, chartTime: position, speed: next);
      _startMusicAt(anchor, position);
      _startActiveSfxStreamsAt(anchor, position);
      return;
    }

    _clock.setSpeedAt(engineTime, next);
    final currentChart = _clock.positionAt(engineTime);
    if (engineTime < _musicStartEngineTime) {
      // 尚处前奏（音乐延迟等待起播阶段）：必须按新倍速重算 musicStart。
      _fadeAndStopMusic();
      _startMusicAt(engineTime, currentChart);
    } else {
      final musicHandle = _musicHandle;
      if (musicHandle != null && _engine.getIsValidVoiceHandle(musicHandle)) {
        _engine.setRelativePlaySpeed(musicHandle, next);
      }
    }
    _rebuildSfxStreamsAt(
      engineTime,
      currentChart,
      rebuildAnswer: _answerEnabled,
      rebuildJudge: _judgeEnabled,
    );
  }

  Future<void> setChart(SimaiChart chart, Duration position) async {
    final active =
        _phase == PreviewAudioPhase.playing ||
        _phase == PreviewAudioPhase.starting;
    if (active) await pause();
    _events = _eventBuilder.build(chart);
    _touchHoldSpans = _eventBuilder.buildTouchHoldSpans(chart);
    await seek(position);
    if (active) await start();
  }

  Future<void> setOffsets({
    required ChartTimeMapping mapping,
    required int musicOffsetMs,
    required int answerOffsetMs,
    int? judgeOffsetMs,
  }) async {
    final nextJudgeOffset = judgeOffsetMs ?? _judgeOffsetMs;
    final musicChanged = musicOffsetMs != _musicOffsetMs;
    final answerChanged = answerOffsetMs != _answerOffsetMs;
    final judgeChanged = nextJudgeOffset != _judgeOffsetMs;
    if (!musicChanged && !answerChanged && !judgeChanged) return;
    final active =
        _phase == PreviewAudioPhase.playing ||
        _phase == PreviewAudioPhase.starting;
    final position = active ? sampleFrame().chartPosition : _pausedPosition;
    _mapping = mapping;
    _musicOffsetMs = musicOffsetMs;
    _answerOffsetMs = answerOffsetMs;
    _judgeOffsetMs = nextJudgeOffset;
    if (musicChanged && active) {
      _stopAllSfxStreams(fadeOut: true);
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
      _startActiveSfxStreamsAt(anchor, position);
    } else if (active && (answerChanged || judgeChanged)) {
      _rescheduleSfx(
        answer: answerChanged && _answerEnabled,
        judge: judgeChanged && _judgeEnabled,
      );
    }
  }

  void setVolumes({required double music, required double answer, double? judge}) {
    final nextMusic = _clampVolume(music);
    final nextAnswer = _clampVolume(answer);
    final nextJudge = _clampVolume(judge ?? _judgeVolume);
    final musicChanged = (nextMusic - _musicVolume).abs() >= 1e-6;
    final answerChanged = (nextAnswer - _answerVolume).abs() >= 1e-6;
    final judgeChanged = (nextJudge - _judgeVolume).abs() >= 1e-6;
    _musicVolume = nextMusic;
    _answerVolume = nextAnswer;
    _judgeVolume = nextJudge;
    if (kIsWeb) {
      if (musicChanged) unawaited(_setWebMusicVolume());
      return;
    }
    if (!_engine.isInitialized) return;
    if (musicChanged) {
      final musicHandle = _musicHandle;
      if (musicHandle != null) {
        try {
          if (_engine.getIsValidVoiceHandle(musicHandle)) {
            _engine.setVolume(musicHandle, _musicVolume);
          }
        } catch (error) {
          debugPrint('谱面预览音乐音量更新失败: $error');
        }
      }
    }
    if (answerChanged) {
      final handle = _answerChannel.handle;
      if (handle != null) {
        try {
          if (_engine.getIsValidVoiceHandle(handle)) {
            _engine.setVolume(handle, _answerVolume);
          }
        } catch (error) {
          debugPrint('谱面预览正解音音量更新失败: $error');
        }
      }
    }
    if (judgeChanged) {
      final handle = _judgeChannel.handle;
      if (handle != null) {
        try {
          if (_engine.getIsValidVoiceHandle(handle)) {
            _engine.setVolume(handle, _judgeVolume);
          }
        } catch (error) {
          debugPrint('谱面预览击打音音量更新失败: $error');
        }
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

  /// Hot-switches the tap success sound.
  Future<void> setAnswerSoundType(int type) async {
    final next = type.clamp(minAnswerSoundType, maxAnswerSoundType);
    if (_answerSoundType == next) return;
    _answerSoundType = next;
    _rescheduleSfx(answer: true, judge: false);
  }

  /// Hot-switches the BREAK judgement sound.
  Future<void> setBreakSoundType(int type) async {
    final next = type.clamp(minBreakSoundType, maxBreakSoundType);
    if (_breakSoundType == next) return;
    _breakSoundType = next;
    _rescheduleSfx(answer: true, judge: false);
  }

  /// Hot-switches the EX judgement sound.
  Future<void> setExSoundType(int type) async {
    final next = type.clamp(minExSoundType, maxExSoundType);
    if (_exSoundType == next) return;
    _exSoundType = next;
    _rescheduleSfx(answer: true, judge: false);
  }

  /// Hot-switches the SLIDE travel whoosh.
  Future<void> setSlideSoundType(int type) async {
    final next = type.clamp(minSlideSoundType, maxSlideSoundType);
    if (_slideSoundType == next) return;
    _slideSoundType = next;
    _rescheduleSfx(answer: true, judge: false);
  }

  /// Updates the 8-channel category volumes.
  Future<void> setSfxVolumes(ChartSfxVolumes volumes) async {
    if (_sfxVolumes == volumes) return;
    final answerChanged = (volumes.answer - _sfxVolumes.answer).abs() >= 1e-6;
    final otherChanged =
        (volumes.tapHold - _sfxVolumes.tapHold).abs() >= 1e-6 ||
        (volumes.breakSe - _sfxVolumes.breakSe).abs() >= 1e-6 ||
        (volumes.slide - _sfxVolumes.slide).abs() >= 1e-6 ||
        (volumes.breakSlide - _sfxVolumes.breakSlide).abs() >= 1e-6 ||
        (volumes.ex - _sfxVolumes.ex).abs() >= 1e-6 ||
        (volumes.touch - _sfxVolumes.touch).abs() >= 1e-6 ||
        (volumes.touchHold - _sfxVolumes.touchHold).abs() >= 1e-6;
    _sfxVolumes = volumes;
    if (otherChanged || answerChanged) {
      _rescheduleSfx(
        answer: otherChanged && _answerEnabled,
        judge: answerChanged && _judgeEnabled,
      );
    }
  }

  /// Immediately plays the given answer clip so the settings page can let
  /// users audition sound types.
  void playAnswerPreview(ChartAnswerSound sound) {
    if (!answerAvailable || !_engine.isInitialized) return;
    final source = _previewSourceFor(sound);
    if (source == null) return;
    final previewVolume = sound == ChartAnswerSound.answerTick
        ? _judgeVolume
        : _answerVolume;
    try {
      _engine.play(source, volume: previewVolume);
    } catch (error) {
      debugPrint('谱面预览正解音试听失败: $error');
    }
  }

  Future<void> setAnswerEnabled(bool enabled) async {
    if (_answerEnabled == enabled) return;
    _answerEnabled = enabled;
    if (!enabled) {
      _stopChannel(_answerChannel, fadeOut: true);
      _syncFeedTimer();
      return;
    }
    if (_phase == PreviewAudioPhase.playing ||
        _phase == PreviewAudioPhase.starting) {
      _rescheduleSfx(answer: true, judge: false);
    }
  }

  Future<void> setJudgeEnabled(bool enabled) async {
    if (_judgeEnabled == enabled) return;
    _judgeEnabled = enabled;
    if (!enabled) {
      _stopChannel(_judgeChannel, fadeOut: true);
      _syncFeedTimer();
      return;
    }
    if (_phase == PreviewAudioPhase.playing ||
        _phase == PreviewAudioPhase.starting) {
      _rescheduleSfx(answer: false, judge: true);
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

  void _cancelAnswerTimer() {
    _answerTimer?.cancel();
    _answerTimer = null;
  }

  void _rescheduleSfx({required bool answer, required bool judge}) {
    if (!_audioAvailable ||
        !_engine.isInitialized ||
        (_phase != PreviewAudioPhase.playing &&
            _phase != PreviewAudioPhase.starting)) {
      return;
    }
    final engineTime = _engine.getEngineTime();
    if (engineTime < _startAnchor) {
      if (answer) {
        _stopChannel(_answerChannel, fadeOut: false);
        if (_answerEnabled) {
          _startChannelAt(
            _answerChannel,
            _startAnchor,
            _pausedPosition,
            isAnswer: true,
          );
        }
      }
      if (judge) {
        _stopChannel(_judgeChannel, fadeOut: false);
        if (_judgeEnabled) {
          _startChannelAt(
            _judgeChannel,
            _startAnchor,
            _pausedPosition,
            isAnswer: false,
          );
        }
      }
      _syncFeedTimer();
      return;
    }
    _rebuildSfxStreamsAt(
      engineTime,
      _clock.positionAt(engineTime),
      rebuildAnswer: answer,
      rebuildJudge: judge,
    );
  }

  void _startActiveSfxStreamsAt(
    Duration engineStartTime,
    Duration chartStartPosition,
  ) {
    if (_answerEnabled) {
      _startChannelAt(
        _answerChannel,
        engineStartTime,
        chartStartPosition,
        isAnswer: true,
      );
    }
    if (_judgeEnabled) {
      _startChannelAt(
        _judgeChannel,
        engineStartTime,
        chartStartPosition,
        isAnswer: false,
      );
    }
    _syncFeedTimer();
  }

  void _rebuildSfxStreamsAt(
    Duration cutoverEngineTime,
    Duration chartPosition, {
    required bool rebuildAnswer,
    required bool rebuildJudge,
  }) {
    if (rebuildAnswer) {
      _stopChannel(_answerChannel, fadeOut: true, atTime: cutoverEngineTime);
    }
    if (rebuildJudge) {
      _stopChannel(_judgeChannel, fadeOut: true, atTime: cutoverEngineTime);
    }
    if (!_audioAvailable ||
        !_engine.isInitialized ||
        (_phase != PreviewAudioPhase.playing &&
            _phase != PreviewAudioPhase.starting)) {
      _syncFeedTimer();
      return;
    }
    if (rebuildAnswer && _answerEnabled) {
      _startChannelAt(
        _answerChannel,
        cutoverEngineTime,
        chartPosition,
        isAnswer: true,
      );
    }
    if (rebuildJudge && _judgeEnabled) {
      _startChannelAt(
        _judgeChannel,
        cutoverEngineTime,
        chartPosition,
        isAnswer: false,
      );
    }
    _syncFeedTimer();
  }

  void _startChannelAt(
    _SfxStreamChannel channel,
    Duration engineStartTime,
    Duration chartStartPosition, {
    required bool isAnswer,
  }) {
    if (!_audioAvailable || !_engine.isInitialized || !answerAvailable) return;
    final renderer = ChartSfxTrackRenderer(
      events: _events,
      touchHoldSpans: isAnswer ? _touchHoldSpans : const [],
      clips: isAnswer ? _currentAnswerClips() : _currentJudgeClips(),
      soundGains: _sfxVolumes.toSoundGains(),
      startChartTime: chartStartPosition,
      speed: _speed,
      answerOffsetMs: isAnswer ? _answerOffsetMs : _judgeOffsetMs,
      sampleRate: _sfxSampleRate,
    );
    if (renderer.isEmpty) return;

    AudioSource? source;
    try {
      source = _engine.setBufferStream(
        maxBufferSizeDuration: _sfxMaxBufferDuration,
        bufferingType: BufferingType.released,
        bufferingTimeNeeds: _sfxBufferingTimeNeeds,
        sampleRate: _sfxSampleRate,
        channels: Channels.stereo,
        format: BufferType.f32le,
      );
      channel.renderer = renderer;
      channel.source = source;
      channel.renderedFrames = 0;

      // Pre-fill ahead of playScheduled so BufferingType.released starts
      // immediately without triggering an initial buffering pause.
      _feedChannel(channel);

      final handle = _engine.playScheduled(
        source,
        engineStartTime,
        volume: isAnswer ? _answerVolume : _judgeVolume,
        scale: answerPlaybackScale,
      );
      if (!_engine.getIsValidVoiceHandle(handle)) {
        channel.clear();
        unawaited(_disposeSource(source));
        return;
      }
      _engine.setProtectVoice(handle, true);
      _engine.setInaudibleBehavior(handle, true, false);
      channel.handle = handle;
    } catch (error) {
      debugPrint('谱面预览流式 SFX 轨启动失败: $error');
      channel.clear();
      if (source != null) unawaited(_disposeSource(source));
    }
  }

  void _syncFeedTimer() {
    if (_answerChannel.isActive || _judgeChannel.isActive) {
      _answerTimer ??= Timer.periodic(_sfxFeedInterval, (_) {
        _feedChannel(_answerChannel);
        _feedChannel(_judgeChannel);
      });
    } else {
      _cancelAnswerTimer();
    }
  }

  void _feedChannel(_SfxStreamChannel channel) {
    final source = channel.source;
    final renderer = channel.renderer;
    if (source == null ||
        renderer == null ||
        !_engine.isInitialized ||
        (_phase != PreviewAudioPhase.playing &&
            _phase != PreviewAudioPhase.starting)) {
      return;
    }
    try {
      var bufferedBytes = _engine.getBufferSize(source);
      final targetBytes =
          (_sfxTargetBufferedSeconds * _sfxSampleRate * _sfxBytesPerFrame)
              .round();
      while (bufferedBytes < targetBytes &&
          bufferedBytes + _sfxChunkBytes <= _sfxMaxBufferBytes) {
        renderer.renderF32(
          channel.renderedFrames,
          _sfxChunkFrames,
          _sfxChunkScratch,
        );
        _engine.addAudioDataStream(
          source,
          _sfxChunkScratch.buffer.asUint8List(0, _sfxChunkBytes),
        );
        channel.renderedFrames += _sfxChunkFrames;
        bufferedBytes += _sfxChunkBytes;
      }
    } catch (error) {
      debugPrint('谱面预览流式 SFX 写入失败: $error');
    }
  }

  void _stopAllSfxStreams({required bool fadeOut, Duration? atTime}) {
    _cancelAnswerTimer();
    _stopChannel(_answerChannel, fadeOut: fadeOut, atTime: atTime);
    _stopChannel(_judgeChannel, fadeOut: fadeOut, atTime: atTime);
  }

  void _stopChannel(
    _SfxStreamChannel channel, {
    required bool fadeOut,
    Duration? atTime,
  }) {
    final handle = channel.handle;
    final source = channel.source;
    channel.clear();

    if (handle == null || !_engine.isInitialized) {
      if (source != null) unawaited(_disposeSource(source));
      return;
    }

    try {
      if (_engine.getIsValidVoiceHandle(handle)) {
        if (fadeOut) {
          _engine.fadeScheduled(
            handle,
            atTime ?? _engine.getEngineTime(),
            0,
            _fadeDuration,
            thenStop: true,
          );
          if (source != null) _scheduleRetireDispose(source);
          return;
        }
        unawaited(_stopAndDisposeSfx(handle, source));
        return;
      }
    } catch (error) {
      debugPrint('谱面预览流式 SFX 停止失败: $error');
    }
    if (source != null) unawaited(_disposeSource(source));
  }

  void _scheduleRetireDispose(AudioSource source) {
    _retiredSfxSources.add(source);
    late final Timer timer;
    timer = Timer(_sfxRetireDisposeDelay, () {
      _retireTimers.remove(timer);
      if (_retiredSfxSources.remove(source)) {
        unawaited(_disposeSource(source));
      }
    });
    _retireTimers.add(timer);
  }

  Future<void> _stopAndDisposeSfx(
    SoundHandle handle,
    AudioSource? source,
  ) async {
    await _stopHandle(handle);
    if (source != null) await _disposeSource(source);
  }

  Future<void> _stopHandle(SoundHandle handle) async {
    if (!_engine.isInitialized) return;
    try {
      if (_engine.getIsValidVoiceHandle(handle)) await _engine.stop(handle);
    } catch (_) {}
  }

  void _fallbackToVisualOnly() {
    _stopAllSfxStreams(fadeOut: false);
    _visualStartPosition = _pausedPosition;
    _visualWatch
      ..reset()
      ..start();
    _clock.clear();
    _clockSource = PreviewClockSource.visualOnlyWallClock;
    _audioAvailable = false;
    _phase = PreviewAudioPhase.visualOnly;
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
    for (final timer in _retireTimers) {
      timer.cancel();
    }
    _retireTimers.clear();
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
    } else {
      final sources = <AudioSource>{
        if (_musicSource != null) _musicSource!,
        if (_answerChannel.source != null) _answerChannel.source!,
        if (_judgeChannel.source != null) _judgeChannel.source!,
        ..._retiredSfxSources,
        ..._tapSources.values,
        ..._breakSources.values,
        ..._exSources.values,
        ..._slideSources.values,
        if (_breakSlideSource != null) _breakSlideSource!,
        if (_answerTickSource != null) _answerTickSource!,
      };
      await _runEngineLifecycle(() async {
        if (!_engine.isInitialized) return;
        try {
          _engine.stopAll();
        } catch (_) {}
        for (final source in sources) {
          await _disposeSource(source);
        }
        try {
          await _engine.deinitAsync();
        } catch (error) {
          debugPrint('SoLoud 谱面预览会话关闭失败: $error');
        }
      });
    }
    await _deviceFailureSubscription?.cancel();
    _deviceFailureSubscription = null;
    _musicSource = null;
    _answerChannel.clear();
    _judgeChannel.clear();
    _retiredSfxSources.clear();
    _tapClips.clear();
    _breakClips.clear();
    _exClips.clear();
    _slideClips.clear();
    _breakTapClip = null;
    _breakSlideClip = null;
    _breakSlideEndClip = null;
    _touchClip = null;
    _hanabiClip = null;
    _touchHoldRiserClip = null;
    _answerTickClip = null;
    _tapSources.clear();
    _breakSources.clear();
    _exSources.clear();
    _slideSources.clear();
    _breakSlideSource = null;
    _answerTickSource = null;
    _musicHandle = null;
    _clockHandle = null;
    _events = const [];
    _touchHoldSpans = const [];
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

class _SfxStreamChannel {
  ChartSfxTrackRenderer? renderer;
  AudioSource? source;
  SoundHandle? handle;
  int renderedFrames = 0;

  bool get isActive => source != null && renderer != null;

  void clear() {
    renderer = null;
    source = null;
    handle = null;
    renderedFrames = 0;
  }
}
