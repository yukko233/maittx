import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:image_gallery_saver_plus/image_gallery_saver_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/services/maimai/chart_preview_service.dart';
import 'package:maittx/services/maimai/simai_chart_parser.dart';
import 'package:maittx/services/song/music_playback_controller.dart';
import 'package:maittx/widgets/chart_preview_export_timeline.dart';
import 'package:maittx/widgets/chart_preview_settings_sheet.dart';
import 'package:maittx/widgets/chart_preview_timeline.dart';
import 'package:maittx/widgets/cached_chart_layer.dart';
import 'package:maittx/widgets/cached_cover_image.dart';
import 'package:maittx/page/chart_preview_responsive_layout.dart';
import 'package:maittx/services/maimai/chart_engine/chart_ab_loop.dart';
import 'package:maittx/services/maimai/chart_engine/chart_gif_exporter.dart';
import 'package:maittx/services/maimai/chart_engine/chart_transport_queue.dart';
import 'package:maittx/services/maimai/chart_engine/chart_preview_audio_controller.dart';
import 'package:maittx/services/maimai/chart_engine/chart_time_mapping.dart';
import 'package:maittx/services/maimai/chart_engine/preview_audio_frame.dart';
import 'package:maittx/services/maimai/chart_engine/simai_chart_painter.dart';

export 'package:maittx/services/maimai/chart_engine/simai_chart_painter.dart';

class ChartPreviewPage extends StatefulWidget {
  final Song song;
  final Difficulty difficulty;

  const ChartPreviewPage({
    super.key,
    required this.song,
    required this.difficulty,
  });

  @override
  State<ChartPreviewPage> createState() => _ChartPreviewPageState();
}

class _ChartPreviewPageState extends State<ChartPreviewPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  final ChartPreviewService _service = ChartPreviewService();
  final SimaiChartParser _parser = SimaiChartParser();
  final MusicPlaybackController _playbackController =
      MusicPlaybackController.instance;
  final ChartPreviewAudioController _audioController =
      ChartPreviewAudioController();
  final ValueNotifier<double> _position = ValueNotifier(0);
  final ValueNotifier<double> _controlPosition = ValueNotifier(0);
  final GlobalKey _chartBoundaryKey = GlobalKey();
  final ChartTransportQueue _transport = ChartTransportQueue();
  final SimaiChartRenderCache _renderCache = SimaiChartRenderCache();
  final ValueNotifier<int> _settingsRevision = ValueNotifier<int>(0);
  bool _playRequested = false;
  int _seekGeneration = 0;

  late final Ticker _ticker;
  SimaiChart? _chart;
  String? _error;
  bool _loading = true;
  int _chartLoadElapsedSec = 0;
  int _chartLoadAttempt = 0;
  Timer? _chartLoadTimer;
  bool _playing = false;
  bool _audioLoading = false;
  bool _audioSlow = false;
  Timer? _audioSlowTimer;
  bool _audioReady = false;
  bool _audioFailed = false;
  Future<void>? _audioLoadFuture;
  bool _answerReady = false;
  bool _answerEnabled = false;
  bool _resumeAfterSeek = false;
  bool _timelineSeeking = false;
  Duration _lastFrameUpdate = Duration.zero;
  double _speed = 1;
  double _hiSpeed = 6;
  bool _alwaysKeepHiSpeed = false;
  bool _slideRotation = false;
  bool _pinkSlideStart = false;
  bool _highlightExNotes = false;
  bool _normalColorBreakSlide = false;
  bool _ddrColorMode = false;
  bool _ddrColorExtended = false;
  bool _showFireworks = true;
  bool _showHitEffect = true;
  bool _showFps = false;
  String _mirrorMode = 'none';
  String _judgmentLineDesign = 'simple';
  int _musicOffsetMs = 0;
  int _soundOffsetMs = 0;
  int _fpsLimit = 0;
  final ValueNotifier<int> _displayFps = ValueNotifier(0);
  Duration? _fpsSampleStartedAt;
  int _fpsSampleFrames = 0;
  double _musicVolume = 0.8;
  double _soundVolume = 0.5;
  int _answerSoundType = ChartPreviewAudioController.minAnswerSoundType;
  int _breakSoundType = ChartPreviewAudioController.minBreakSoundType;
  int _exSoundType = ChartPreviewAudioController.minExSoundType;
  int _slideSoundType = ChartPreviewAudioController.minSlideSoundType;
  String _selectedDifficultyLabel = '';
  String? _rawChartText;
  int _settingsTabIndex = 0;
  bool _settingsSheetOpen = false;
  bool _fullscreen = false;
  bool _showFullscreenControls = true;
  bool _fullscreenLocked = false;
  final Set<int> _fullscreenControlPointers = {};
  Timer? _fullscreenControlsTimer;
  Timer? _speedUpdateTimer;
  ChartAbLoopState _abLoop = ChartAbLoopState.off;
  bool _abLoopWrapping = false;
  int? _chartId;
  bool _showVideo = false;
  bool _showCover = true;
  bool _captureBoundaryVisible = false;
  String _videoServer = 'https://maimai-video.lxns.net/';
  bool _videoLoading = false;
  bool _videoSlow = false;
  bool _videoBuffering = false;
  Timer? _videoSlowTimer;
  Timer? _videoBufferingTimer;
  String? _videoError;
  String? _videoSource;
  VideoPlayerController? _videoPlayer;
  double? _videoPlaybackSpeed;
  bool _videoSyncing = false;
  Completer<void>? _videoSyncDone;
  int _videoSyncGeneration = 0;
  DateTime? _lastVideoAutoSeekAt;
  DateTime? _lastVideoRateUpdateAt;
  Duration _lastVideoSyncRequest = Duration.zero;
  bool _seeking = false;
  Future<void>? _seekPauseFuture;
  RangeValues? _gifRange;
  double? _gifZoomStart;
  ChartGifExportPreset _gifPreset = ChartGifExportPreset.standard;
  ChartGifCancelToken? _gifCancelToken;
  bool _gifExporting = false;
  double _gifExportProgress = 0;
  String _gifExportStage = '';
  Duration _lastControlUpdate = Duration.zero;
  ui.Image? _sensorImage;
  PreviewAudioFrame? _lastAudioFrame;
  String? _previewMusicUrl;
  Timer? _offsetUpdateTimer;
  Future<void> _wakeLockUpdate = Future<void>.value();

  static const _settingsPrefix = 'chart_preview_';
  static const _chartCaptureChannel = MethodChannel(
    'yunanexus.maittx/chart_capture',
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ticker = createTicker(_onTick);
    final request = ChartPreviewRequest.fromSong(
      widget.song,
      widget.difficulty,
    );
    _previewMusicUrl = request.musicUrl;
    unawaited(
      _playbackController.claimChartPreview(request.musicUrl).catchError((
        Object error,
        StackTrace stackTrace,
      ) {
        debugPrint('停止普通音乐播放器失败: $error');
        debugPrintStack(stackTrace: stackTrace);
      }),
    );
    unawaited(_restoreSettings());
    unawaited(_load());
    unawaited(_loadSensorImage());
  }

  Future<void> _restoreSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final mirror = prefs.getString('${_settingsPrefix}mirror');
      final judgment = prefs.getString('${_settingsPrefix}judgment');
      setState(() {
        _hiSpeed = (prefs.getDouble('${_settingsPrefix}hiSpeed') ?? _hiSpeed)
            .clamp(3.0, 9.0)
            .toDouble();
        _speed = (prefs.getDouble('${_settingsPrefix}speed') ?? _speed)
            .clamp(
              ChartPreviewAudioController.minPlaybackSpeed,
              ChartPreviewAudioController.maxPlaybackSpeed,
            )
            .toDouble();
        _alwaysKeepHiSpeed =
            prefs.getBool('${_settingsPrefix}keepHiSpeed') ??
            _alwaysKeepHiSpeed;
        _slideRotation =
            prefs.getBool('${_settingsPrefix}slideRotation') ?? _slideRotation;
        _pinkSlideStart =
            prefs.getBool('${_settingsPrefix}pinkSlideStart') ??
            _pinkSlideStart;
        _highlightExNotes =
            prefs.getBool('${_settingsPrefix}highlightEx') ?? _highlightExNotes;
        _normalColorBreakSlide =
            prefs.getBool('${_settingsPrefix}normalBreakSlide') ??
            _normalColorBreakSlide;
        _ddrColorMode =
            prefs.getBool('${_settingsPrefix}ddrColorMode') ?? _ddrColorMode;
        _ddrColorExtended =
            prefs.getBool('${_settingsPrefix}ddrColorExtended') ??
            _ddrColorExtended;
        _showFireworks =
            prefs.getBool('${_settingsPrefix}fireworks') ?? _showFireworks;
        _showHitEffect =
            prefs.getBool('${_settingsPrefix}hitEffect') ?? _showHitEffect;
        _mirrorMode =
            const {
              'none',
              'horizontal',
              'vertical',
              'rotate180',
            }.contains(mirror)
            ? mirror!
            : _mirrorMode;
        _judgmentLineDesign =
            const {'blind', 'noLine', 'simple', 'sensor'}.contains(judgment)
            ? judgment!
            : _judgmentLineDesign;
        _musicVolume =
            (prefs.getDouble('${_settingsPrefix}musicVolume') ?? _musicVolume)
                .clamp(0.0, 1.0)
                .toDouble();
        _soundVolume =
            (prefs.getDouble('${_settingsPrefix}soundVolume') ?? _soundVolume)
                .clamp(0.0, 1.0)
                .toDouble();
        _musicOffsetMs =
            (prefs.getInt('${_settingsPrefix}musicOffset') ?? _musicOffsetMs)
                .clamp(-2000, 2000);
        _soundOffsetMs =
            (prefs.getInt('${_settingsPrefix}soundOffset') ?? _soundOffsetMs)
                .clamp(-200, 200);
        _answerSoundType =
            (prefs.getInt('${_settingsPrefix}soundType') ?? _answerSoundType)
                .clamp(
                  ChartPreviewAudioController.minAnswerSoundType,
                  ChartPreviewAudioController.maxAnswerSoundType,
                );
        _breakSoundType =
            (prefs.getInt('${_settingsPrefix}breakType') ?? _breakSoundType)
                .clamp(
                  ChartPreviewAudioController.minBreakSoundType,
                  ChartPreviewAudioController.maxBreakSoundType,
                );
        _exSoundType = (prefs.getInt('${_settingsPrefix}exType') ?? _exSoundType)
            .clamp(
              ChartPreviewAudioController.minExSoundType,
              ChartPreviewAudioController.maxExSoundType,
            );
        _slideSoundType =
            (prefs.getInt('${_settingsPrefix}slideType') ?? _slideSoundType)
                .clamp(
                  ChartPreviewAudioController.minSlideSoundType,
                  ChartPreviewAudioController.maxSlideSoundType,
                );
        final fps = prefs.getInt('${_settingsPrefix}fps') ?? _fpsLimit;
        _fpsLimit = const {0, 60, 120}.contains(fps) ? fps : 0;
        _showFps = prefs.getBool('${_settingsPrefix}showFps') ?? _showFps;
        // 调试：--dart-define=MAITTX_SHOW_FPS=true 强制开启实时帧数。
        if (const bool.fromEnvironment('MAITTX_SHOW_FPS')) _showFps = true;
        _answerEnabled =
            prefs.getBool('${_settingsPrefix}soundEnabled') ?? _answerEnabled;
        _showVideo = prefs.getBool('${_settingsPrefix}showVideo') ?? _showVideo;
        _showCover =
            prefs.getBool('${_settingsPrefix}showCover') ?? !_showVideo;
        _videoServer =
            prefs.getString('${_settingsPrefix}videoServer') ?? _videoServer;
      });
      _notifySettingsChanged();
      final chart = _chart;
      if (chart != null) unawaited(_applyCurrentAudioSettings(chart));
      if (_showVideo && _chart != null) unawaited(_loadVideo());
    } catch (error) {
      debugPrint('谱面预览设置加载失败: $error');
    }
  }

  void _notifySettingsChanged() {
    if (!mounted) return;
    _settingsRevision.value++;
  }

  void _showToast(String message) {
    unawaited(
      Fluttertoast.showToast(
        msg: message,
        toastLength: Toast.LENGTH_SHORT,
      ),
    );
  }

  void _updateSetting(VoidCallback update) {
    if (!mounted) return;
    setState(update);
    _notifySettingsChanged();
    unawaited(_persistSettings());
  }

  Future<void> _persistSettings() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await Future.wait([
        prefs.setDouble('${_settingsPrefix}hiSpeed', _hiSpeed),
        prefs.setDouble('${_settingsPrefix}speed', _speed),
        prefs.setBool('${_settingsPrefix}keepHiSpeed', _alwaysKeepHiSpeed),
        prefs.setBool('${_settingsPrefix}slideRotation', _slideRotation),
        prefs.setBool('${_settingsPrefix}pinkSlideStart', _pinkSlideStart),
        prefs.setBool('${_settingsPrefix}highlightEx', _highlightExNotes),
        prefs.setBool(
          '${_settingsPrefix}normalBreakSlide',
          _normalColorBreakSlide,
        ),
        prefs.setBool('${_settingsPrefix}ddrColorMode', _ddrColorMode),
        prefs.setBool('${_settingsPrefix}ddrColorExtended', _ddrColorExtended),
        prefs.setBool('${_settingsPrefix}fireworks', _showFireworks),
        prefs.setBool('${_settingsPrefix}hitEffect', _showHitEffect),
        prefs.setString('${_settingsPrefix}mirror', _mirrorMode),
        prefs.setString('${_settingsPrefix}judgment', _judgmentLineDesign),
        prefs.setDouble('${_settingsPrefix}musicVolume', _musicVolume),
        prefs.setDouble('${_settingsPrefix}soundVolume', _soundVolume),
        prefs.setInt('${_settingsPrefix}musicOffset', _musicOffsetMs),
        prefs.setInt('${_settingsPrefix}soundOffset', _soundOffsetMs),
        prefs.setInt('${_settingsPrefix}soundType', _answerSoundType),
        prefs.setInt('${_settingsPrefix}breakType', _breakSoundType),
        prefs.setInt('${_settingsPrefix}exType', _exSoundType),
        prefs.setInt('${_settingsPrefix}slideType', _slideSoundType),
        prefs.setInt('${_settingsPrefix}fps', _fpsLimit),
        prefs.setBool('${_settingsPrefix}showFps', _showFps),
        prefs.setBool('${_settingsPrefix}soundEnabled', _answerEnabled),
        prefs.setBool('${_settingsPrefix}showVideo', _showVideo),
        prefs.setBool('${_settingsPrefix}showCover', _showCover),
        prefs.setString('${_settingsPrefix}videoServer', _videoServer),
      ]);
    } catch (error) {
      debugPrint('谱面预览设置保存失败: $error');
    }
  }

  Future<void> _loadSensorImage() async {
    try {
      final data = await rootBundle.load('assets/chart/sensor.webp');
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (mounted) setState(() => _sensorImage = frame.image);
    } catch (error) {
      debugPrint('谱面预览传感器资源加载失败: $error');
    }
  }

  void _startChartLoadTimer() {
    _chartLoadTimer?.cancel();
    _chartLoadElapsedSec = 0;
    _chartLoadTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || !_loading) {
        timer.cancel();
        return;
      }
      setState(() => _chartLoadElapsedSec++);
    });
  }

  void _stopChartLoadTimer() {
    _chartLoadTimer?.cancel();
    _chartLoadTimer = null;
  }

  Future<void> _load() async {
    final attempt = ++_chartLoadAttempt;
    _startChartLoadTimer();
    try {
      final request = ChartPreviewRequest.fromSong(
        widget.song,
        widget.difficulty,
      );
      final text = await _service.loadChart(request);
      final chart = _parser.parse(text, request.inoteNumber);
      if (!mounted || attempt != _chartLoadAttempt) return;
      _stopChartLoadTimer();
      setState(() {
        _chartId = request.chartId;
        _rawChartText = text;
        _selectedDifficultyLabel = request.difficultyLabel;
        _chart = chart;
        _loading = false;
        _chartLoadElapsedSec = 0;
      });
      _audioLoadFuture = _loadAudio(request.musicUrl);
      if (_showVideo) unawaited(_loadVideo());
    } catch (error) {
      if (!mounted || attempt != _chartLoadAttempt) return;
      _stopChartLoadTimer();
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _loadAudio(String url) async {
    _audioSlowTimer?.cancel();
    if (mounted) {
      setState(() {
        _audioLoading = true;
        _audioSlow = false;
      });
    }
    _audioSlowTimer = Timer(const Duration(milliseconds: 2200), () {
      if (!mounted || !_audioLoading) return;
      setState(() => _audioSlow = true);
    });
    try {
      final chart = _chart;
      if (chart == null) return;
      await _audioController.prepare(
        musicUrl: url,
        chart: chart,
        mapping: _timeMapping(chart),
        speed: _speed,
        musicOffsetMs: _musicOffsetMs,
        answerOffsetMs: _soundOffsetMs,
        musicVolume: _musicVolume,
        answerVolume: _soundVolume,
        answerEnabled: _answerEnabled,
        answerSoundType: _answerSoundType,
        breakSoundType: _breakSoundType,
        exSoundType: _exSoundType,
        slideSoundType: _slideSoundType,
      );
      if (!mounted) return;
      _audioSlowTimer?.cancel();
      setState(() {
        _audioLoading = false;
        _audioSlow = false;
        _audioReady = _audioController.audioAvailable;
        _audioFailed = !_audioController.audioAvailable;
        _answerReady = _audioController.answerAvailable;
      });
      _notifySettingsChanged();
    } catch (error, stackTrace) {
      debugPrint('谱面预览音乐加载失败: $url, $error');
      debugPrintStack(label: '谱面预览音乐加载堆栈', stackTrace: stackTrace);
      if (!mounted) return;
      _audioSlowTimer?.cancel();
      setState(() {
        _audioLoading = false;
        _audioSlow = false;
        _audioFailed = true;
        _audioReady = false;
        _playing = false;
        _playRequested = false;
      });
      _ticker.stop();
      _resetPreviewFps();
      _setScreenAwake(false);
    }
  }

  String? get _currentVideoUrl {
    final chartId = _chartId;
    final base = _videoServer.trim().replaceFirst(RegExp(r'/+$'), '');
    if (chartId == null || base.isEmpty) return null;
    return '$base/${chartId % 10000}.mp4';
  }

  Future<void> _setShowVideo(bool enabled) async {
    if (!enabled) {
      _updateSetting(() {
        _showVideo = false;
        _showCover = true;
        _videoError = null;
      });
      await _disposeVideo();
      return;
    }
    _updateSetting(() {
      _showVideo = true;
      _showCover = false;
      _videoError = null;
    });
    await _loadVideo();
  }

  Future<void> _setShowCover(bool enabled) async {
    if (!enabled) {
      _updateSetting(() => _showCover = false);
      return;
    }
    _updateSetting(() {
      _showCover = true;
      _showVideo = false;
      _videoError = null;
    });
    await _disposeVideo();
  }

  Future<void> _loadVideo() async {
    final url = _currentVideoUrl;
    if (!_showVideo || url == null) return;
    if (_videoSource == url && _videoPlayer?.value.isInitialized == true) {
      await _syncVideo(_position.value, force: true);
      return;
    }
    if (_videoSource == url && _videoLoading) {
      // _loadVideo 可能已经由设置恢复流程启动。播放按钮需要等同一个
      // 加载过程结束，避免谱面音乐/动画先于背景视频开始。
      while (mounted && _showVideo && _videoSource == url && _videoLoading) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      return;
    }
    await _disposeVideo();
    if (!mounted || !_showVideo) return;
    _videoSlowTimer?.cancel();
    setState(() {
      _videoLoading = true;
      _videoSlow = false;
      _videoBuffering = false;
      _videoError = null;
      _videoSource = url;
    });
    _notifySettingsChanged();
    _videoSlowTimer = Timer(const Duration(milliseconds: 2000), () {
      if (!mounted || !_videoLoading) return;
      setState(() => _videoSlow = true);
    });
    // 背景视频不承担音频。mixWithOthers 会让 Android 的 ExoPlayer 不抢
    // 音频焦点，否则即便视频音量为 0 也会暂停 just_audio 的谱面音乐。
    final controller = VideoPlayerController.networkUrl(
      Uri.parse(url),
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    _videoPlayer = controller;
    try {
      await controller.initialize().timeout(const Duration(seconds: 20));
      await controller.setLooping(true);
      await controller.setVolume(0);
      await controller.setPlaybackSpeed(_speed);
      _videoPlaybackSpeed = _speed;
      if (!mounted || !_showVideo || _videoPlayer != controller) {
        await controller.dispose();
        return;
      }
      controller.addListener(_onVideoControllerChanged);
      _videoSlowTimer?.cancel();
      setState(() {
        _videoLoading = false;
        _videoSlow = false;
      });
      _notifySettingsChanged();
      await _syncVideo(_position.value, force: true);
    } catch (error) {
      debugPrint('谱面预览背景视频加载失败: $url, $error');
      await controller.dispose();
      if (_videoPlayer == controller) _videoPlayer = null;
      if (!mounted) return;
      _videoSlowTimer?.cancel();
      final isTimeout = error is TimeoutException;
      setState(() {
        _videoLoading = false;
        _videoSlow = false;
        _videoBuffering = false;
        _videoError = isTimeout ? '背景视频加载超时，网络较慢' : '背景视频加载失败';
      });
      _notifySettingsChanged();
      if (isTimeout) {
        _showToast('背景视频加载超时，可在设置中切回封面');
      }
    }
  }

  void _onVideoControllerChanged() {
    final controller = _videoPlayer;
    if (!mounted || controller == null || !_showVideo) return;
    final buffering =
        controller.value.isInitialized &&
        controller.value.isBuffering &&
        _playing;
    if (buffering) {
      if (_videoBuffering || _videoBufferingTimer != null) return;
      _videoBufferingTimer = Timer(const Duration(milliseconds: 1000), () {
        _videoBufferingTimer = null;
        if (!mounted || !_showVideo || !_playing) return;
        final current = _videoPlayer;
        if (current != null &&
            current.value.isInitialized &&
            current.value.isBuffering) {
          setState(() => _videoBuffering = true);
        }
      });
    } else {
      _videoBufferingTimer?.cancel();
      _videoBufferingTimer = null;
      if (_videoBuffering) {
        setState(() => _videoBuffering = false);
      }
    }
  }

  Future<void> _disposeVideo() async {
    final controller = _videoPlayer;
    _videoSlowTimer?.cancel();
    _videoSlowTimer = null;
    _videoBufferingTimer?.cancel();
    _videoBufferingTimer = null;
    _videoSyncGeneration++;
    _videoPlayer = null;
    _videoSource = null;
    _videoPlaybackSpeed = null;
    _lastVideoAutoSeekAt = null;
    _lastVideoRateUpdateAt = null;
    _videoLoading = false;
    _videoSlow = false;
    _videoBuffering = false;
    if (controller != null) {
      controller.removeListener(_onVideoControllerChanged);
      await controller.dispose();
    }
  }

  bool _isVideoSyncValid(int generation, VideoPlayerController controller) {
    return mounted &&
        generation == _videoSyncGeneration &&
        _showVideo &&
        identical(_videoPlayer, controller) &&
        controller.value.isInitialized;
  }

  Future<void> _setVideoPlaybackSpeed(VideoPlayerController controller) async {
    if (_videoPlaybackSpeed == _speed) return;
    await controller.setPlaybackSpeed(_speed);
    _videoPlaybackSpeed = _speed;
  }

  Future<void> _adjustVideoClockRate(
    VideoPlayerController controller,
    double drift,
  ) async {
    if (controller.value.isBuffering) return;
    final now = DateTime.now();
    final previous = _lastVideoRateUpdateAt;
    if (previous != null &&
        now.difference(previous) < const Duration(milliseconds: 800)) {
      return;
    }
    // 音频时钟是唯一权威。背景视频是 24~30fps，采用温和的滞回校速，
    // 避免高频对 Android ExoPlayer/MediaCodec 调用 setPlaybackSpeed 引发掉帧。
    final correction = (-drift * 0.15).clamp(-0.06, 0.06).toDouble();
    final targetSpeed = (_speed + correction)
        .clamp(_speed * 0.8, math.min(2.0, _speed * 1.2))
        .toDouble();
    if (_videoPlaybackSpeed != null &&
        (_videoPlaybackSpeed! - targetSpeed).abs() < 0.01) {
      return;
    }
    await controller.setPlaybackSpeed(targetSpeed);
    _videoPlaybackSpeed = targetSpeed;
    _lastVideoRateUpdateAt = now;
  }

  Future<void> _pauseVideo() async {
    final controller = _videoPlayer;
    if (controller == null || !controller.value.isInitialized) return;
    try {
      if (controller.value.isPlaying) await controller.pause();
    } catch (error) {
      debugPrint('谱面预览背景视频暂停失败: $error');
    }
  }

  Future<void> _waitForVideoSyncIdle() async {
    await _videoSyncDone?.future;
  }

  Future<void> _syncVideo(double chartSeconds, {bool force = false}) async {
    while (_videoSyncing) {
      if (!force) return;
      // Forced sync is part of the transport transaction. Its Future must not
      // complete until this target is actually applied to the video player.
      _videoSyncGeneration++;
      await _waitForVideoSyncIdle();
    }
    final controller = _videoPlayer;
    final chart = _chart;
    if ((!_showVideo && !force) ||
        controller == null ||
        chart == null ||
        (_seeking && !force)) {
      return;
    }
    if (!controller.value.isInitialized) return;
    final generation = _videoSyncGeneration;
    _videoSyncing = true;
    final done = Completer<void>();
    _videoSyncDone = done;
    try {
      final frame = _lastAudioFrame ?? _audioController.sampleFrame();
      final clockAdvancing =
          _playing &&
          (frame.phase == PreviewAudioPhase.playing ||
              frame.phase == PreviewAudioPhase.visualOnly);
      final syncChartSeconds = clockAdvancing
          ? frame.chartPosition.inMicroseconds / 1000000
          : chartSeconds;
      final target = _videoSecondsForChart(chart, syncChartSeconds);
      final duration = controller.value.duration.inMicroseconds / 1000000;
      if (target <= 0 || (duration.isFinite && target >= duration)) {
        if (!_isVideoSyncValid(generation, controller)) return;
        if (controller.value.isPlaying) await controller.pause();
        if (!_isVideoSyncValid(generation, controller)) return;
        if (controller.value.position > Duration.zero) {
          await controller.seekTo(Duration.zero);
        }
        return;
      }
      // VideoPlayerValue.position is updated by video_player's 100ms timer,
      // so it is too stale for a 100ms sync loop and can make a seek appear
      // to move backwards.  Query the platform position at sync points only;
      // this keeps per-frame painting free of platform-channel work.
      final currentPosition = await controller.position;
      if (!_isVideoSyncValid(generation, controller) ||
          currentPosition == null) {
        return;
      }
      final current = currentPosition.inMicroseconds / 1000000;
      final drift = current - target;
      if (clockAdvancing) {
        // seekTo 会让 Android MediaCodec 进入 FLUSHING。视频网络抖动时，
        // 如果每个 ticker 都校正一次，便会形成 flush -> 落后 -> flush 的循环。
        // 小偏移使用渐进校速追赶，只有严重偏移或用户主动操作才 seek。
        final autoSeekAllowed =
            !controller.value.isBuffering &&
            (_lastVideoAutoSeekAt == null ||
                DateTime.now().difference(_lastVideoAutoSeekAt!) >=
                    const Duration(milliseconds: 1500));
        var didSeek = false;
        if (force || (drift.abs() > 1.0 && autoSeekAllowed)) {
          if (!_isVideoSyncValid(generation, controller)) return;
          await controller.seekTo(
            Duration(microseconds: (target * 1000000).round()),
          );
          _lastVideoAutoSeekAt = DateTime.now();
          _videoPlaybackSpeed = null;
          didSeek = true;
        }
        if (!_isVideoSyncValid(generation, controller)) return;
        final isRateAdjusted =
            _videoPlaybackSpeed != null &&
            (_videoPlaybackSpeed! - _speed).abs() >= 0.005;
        if (force || didSeek) {
          await _setVideoPlaybackSpeed(controller);
        } else if (drift.abs() > 0.12) {
          await _adjustVideoClockRate(controller, drift);
        } else if (isRateAdjusted && drift.abs() < 0.05) {
          await _setVideoPlaybackSpeed(controller);
        }
        if (!_isVideoSyncValid(generation, controller)) return;
        if (!controller.value.isPlaying) await controller.play();
      } else {
        if (!_isVideoSyncValid(generation, controller)) return;
        if (controller.value.isPlaying) await controller.pause();
        if (!_isVideoSyncValid(generation, controller)) return;
        if (force || drift.abs() > 0.04) {
          await controller.seekTo(
            Duration(microseconds: (target * 1000000).round()),
          );
        }
      }
    } catch (error) {
      debugPrint('谱面预览背景视频同步失败: $error');
    } finally {
      _videoSyncing = false;
      _videoSyncDone = null;
      done.complete();
    }
  }

  double _videoSecondsForChart(SimaiChart chart, double chartSeconds) =>
      _timeMapping(
        chart,
      ).musicTimeAt(ChartTimeMapping.fromSeconds(chartSeconds)).inMicroseconds /
      Duration.microsecondsPerSecond;

  Future<void> _editVideoServer() async {
    final controller = TextEditingController(text: _videoServer);
    final previewTheme = _buildDarkPreviewTheme(context);
    final value = await showDialog<String>(
      context: context,
      builder: (context) => Theme(
        data: previewTheme,
        child: AlertDialog(
          title: const Text('视频服务器'),
          content: TextField(
            controller: controller,
            autofocus: true,
            style: const TextStyle(color: Colors.white),
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              hintText: 'https://maimai-video.lxns.net/',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, controller.text),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    final next = value?.trim();
    if (!mounted || next == null || next.isEmpty || next == _videoServer) {
      return;
    }
    _updateSetting(() => _videoServer = next);
    if (_showVideo) await _loadVideo();
  }

  Future<void> _confirmShowVideo() async {
    final previewTheme = _buildDarkPreviewTheme(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => Theme(
        data: previewTheme,
        child: AlertDialog(
          title: const Text('开启背景视频'),
          content: const Text('背景视频需要从视频服务器加载，会消耗较多流量，确定开启吗？'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('开启'),
            ),
          ],
        ),
      ),
    );
    if (confirmed == true && mounted) unawaited(_setShowVideo(true));
  }

  void _onTick(Duration elapsed) {
    final chart = _chart;
    if (!_playing || chart == null) return;
    // 120 表示跟随显示器的最高刷新率，不再额外用 Dart 时间门控；
    // 在 120Hz 设备上，8.33ms 的微小调度误差会把本可提交的帧误判为过早。
    if (_fpsLimit > 0 &&
        _fpsLimit < 120 &&
        (elapsed - _lastFrameUpdate).inMicroseconds < 1000000 ~/ _fpsLimit) {
      return;
    }
    _lastFrameUpdate = elapsed;
    _recordPreviewFps(elapsed);
    final previousPhase = _lastAudioFrame?.phase;
    final frame = _audioController.sampleFrame();
    _lastAudioFrame = frame;
    if (frame.phase == PreviewAudioPhase.visualOnly &&
        _audioReady &&
        !_audioFailed) {
      setState(() {
        _audioReady = false;
        _audioFailed = true;
      });
    }
    final value = frame.chartPosition.inMicroseconds / 1000000;
    if (_abLoop.shouldWrap(value) && !_abLoopWrapping) {
      _abLoopWrapping = true;
      unawaited(_wrapAbLoop());
      return;
    }
    if (value >= chart.duration) {
      // 谱面走完后不把音乐截断：音符/正解音已无新事件，让音乐自然播到
      // 音乐文件结尾再停（与游戏内表现一致）。
      _position.value = chart.duration;
      _controlPosition.value = chart.duration;
      final musicFinished = kIsWeb && _audioController.audioAvailable
          ? _webMusicEnded()
          : frame.musicEnded;
      if (musicFinished) {
        unawaited(_pause());
      }
    } else {
      _position.value = value.clamp(0, chart.duration);
      if (_showVideo &&
          previousPhase == PreviewAudioPhase.starting &&
          frame.phase == PreviewAudioPhase.playing) {
        unawaited(_syncVideo(_position.value, force: true));
      }
      // 背景视频只有 24~30fps，每 500ms 检查一次漂移即可，减少跨 Platform Channel
      // 查询 ExoPlayer position 的开销以及对 120Hz 主/光栅线程的干扰。
      if (_showVideo &&
          elapsed.inMicroseconds - _lastVideoSyncRequest.inMicroseconds >=
              500000) {
        _lastVideoSyncRequest = elapsed;
        unawaited(_syncVideo(_position.value));
      }
      if ((elapsed - _lastControlUpdate).inMilliseconds >= 100) {
        _lastControlUpdate = elapsed;
        _controlPosition.value = _position.value;
      }
    }
  }

  void _recordPreviewFps(Duration elapsed) {
    if (!_showFps) return;
    final startedAt = _fpsSampleStartedAt;
    if (startedAt == null) {
      _fpsSampleStartedAt = elapsed;
      _fpsSampleFrames = 0;
      return;
    }
    _fpsSampleFrames++;
    final sampleDuration = elapsed - startedAt;
    if (sampleDuration < const Duration(milliseconds: 500)) return;
    _displayFps.value =
        (_fpsSampleFrames *
                Duration.microsecondsPerSecond /
                sampleDuration.inMicroseconds)
            .round();
    _fpsSampleStartedAt = elapsed;
    _fpsSampleFrames = 0;
  }

  /// Web 端音乐走 just_audio；播放头到达音乐文件末尾视为音乐结束。
  bool _webMusicEnded() {
    final player = MusicPlaybackController.instance.player;
    final duration = player.duration;
    if (duration == null) return false;
    return player.position >= duration;
  }

  void _resetPreviewFps() {
    _fpsSampleStartedAt = null;
    _fpsSampleFrames = 0;
    _displayFps.value = 0;
  }

  void _setShowFps(bool enabled) {
    _updateSetting(() {
      _showFps = enabled;
      _resetPreviewFps();
    });
  }

  Future<void> _togglePlayback() async {
    if (_playRequested || _playing) {
      await _pause();
      return;
    }
    final chart = _chart;
    if (chart == null) return;
    if (mounted) {
      setState(() => _playRequested = true);
    } else {
      _playRequested = true;
    }
    final generation = _transport.invalidate();
    try {
      await _transport.run(generation, (current) async {
        await _audioLoadFuture;
        if (!mounted || !current()) return;
        if (_showVideo) await _loadVideo();
        if (!mounted || !current()) return;
        await _syncControllerAudioSettings(chart);
        if (!mounted || !current()) return;
        if (_position.value >= chart.duration - 0.01) {
          _position.value = 0;
          _controlPosition.value = 0;
        }
        await _audioController.seek(
          ChartTimeMapping.fromSeconds(_position.value),
        );
        if (!mounted || !current()) return;
        await _syncVideo(_position.value, force: true);
        if (!mounted || !current()) return;
        await _audioController.start();
        if (!mounted || !current()) return;
        _resumePreparedPlayback();
      });
    } catch (error, stackTrace) {
      if (_transport.isCurrent(generation)) {
        _handleAudioFailure(error, stackTrace);
      }
    }
  }

  void _resumePreparedPlayback() {
    _lastFrameUpdate = Duration.zero;
    _lastControlUpdate = Duration.zero;
    _lastVideoSyncRequest = Duration.zero;
    _resetPreviewFps();
    _playRequested = true;
    _lastAudioFrame = _audioController.sampleFrame();
    setState(() => _playing = true);
    _setScreenAwake(true);
    if (!_ticker.isActive) _ticker.start();
  }

  void _setScreenAwake(bool enabled) {
    _wakeLockUpdate = _wakeLockUpdate
        .catchError((Object _) {})
        .then((_) => enabled ? WakelockPlus.enable() : WakelockPlus.disable())
        .catchError((Object error, StackTrace stackTrace) {
          debugPrint('谱面预览屏幕常亮切换失败: $error');
          debugPrintStack(stackTrace: stackTrace);
        });
  }

  void _handleAudioFailure(Object error, StackTrace stackTrace) {
    debugPrint('谱面预览音乐播放失败: $error');
    debugPrintStack(label: '谱面预览音乐播放堆栈', stackTrace: stackTrace);
    if (!mounted) return;
    _ticker.stop();
    _resetPreviewFps();
    _setScreenAwake(false);
    unawaited(_audioController.pause());
    _playRequested = false;
    _videoSyncGeneration++;
    unawaited(_pauseVideo());
    setState(() {
      _audioFailed = true;
      _audioReady = false;
      _playing = false;
    });
  }

  Future<void> _pause({bool forSeek = false}) async {
    final generation = _transport.invalidate();
    _playRequested = false;
    if (!forSeek) {
      _seeking = false;
      _timelineSeeking = false;
      _resumeAfterSeek = false;
    }
    final frame = _audioController.sampleFrame();
    _lastAudioFrame = frame;
    final frameSeconds = frame.chartPosition.inMicroseconds / 1000000;
    _position.value = _chart == null
        ? frameSeconds
        : frameSeconds.clamp(0, _chart!.duration);
    _controlPosition.value = _position.value;
    _ticker.stop();
    _resetPreviewFps();
    _setScreenAwake(false);
    _videoBufferingTimer?.cancel();
    _videoBufferingTimer = null;
    if (mounted) {
      setState(() {
        _playing = false;
        _videoBuffering = false;
      });
    }
    // 先使正在进行的同步任务失效，再暂停视频，避免竞态任务随后调用 play。
    _videoSyncGeneration++;
    await _transport.run(generation, (current) async {
      await Future.wait([_pauseVideo(), _audioController.pause()]);
      await _waitForVideoSyncIdle();
      if (!mounted || !current()) return;
      _lastAudioFrame = _audioController.sampleFrame();
      await _pauseVideo();
      // Dragging will issue one seek on release. Seeking again at its start
      // adds decoder flushes and races the finger's new position.
      if (!_seeking) await _syncVideo(_position.value, force: true);
    });
  }

  void _beginSeek(double _) {
    final resume = _playing || _playRequested || _resumeAfterSeek;
    _seeking = true;
    _resumeAfterSeek = resume;
    _seekPauseFuture = _pause(forSeek: true);
    _seekGeneration = _transport.generation;
  }

  void _ensureSeekStartedFromChange() {
    if (_seeking || _timelineSeeking) return;
    // 某些 Android 输入注入路径会直接产生 onChanged，但没有先产生
    // onChangeStart。播放状态下必须在这里先暂停音频，否则 ticker 会继续
    // 用旧音频时钟推进，松手后 seek 又会被播放器位置拉回去。
    if (_playing || _playRequested) _beginSeek(_position.value);
  }

  void _updateSeek(double value) {
    _ensureSeekStartedFromChange();
    _position.value = value;
    _controlPosition.value = value;
  }

  Future<void> _endSeek(double value) async {
    if (!_seeking) _beginSeek(value);
    final generation = _seekGeneration;
    final pauseFuture = _seekPauseFuture;
    _seekPauseFuture = null;
    final resume = _resumeAfterSeek;
    try {
      if (pauseFuture != null) await pauseFuture;
      await _transport.run(generation, (current) async {
        if (!mounted || !current()) return;
        _updateSeek(value);
        final chart = _chart;
        if (chart != null) {
          await _audioController.seek(ChartTimeMapping.fromSeconds(value));
          await _syncControllerAudioSettings(chart);
        }
        if (!mounted || !current()) return;
        await _syncVideo(value, force: true);
        if (!mounted || !current()) return;
        _seeking = false;
        _resumeAfterSeek = false;
        if (resume && chart != null) {
          await _audioController.start();
          if (!mounted || !current()) return;
          _resumePreparedPlayback();
        }
      });
    } catch (error, stackTrace) {
      debugPrint('谱面预览拖动同步失败: $error');
      debugPrintStack(label: '谱面预览拖动同步堆栈', stackTrace: stackTrace);
    } finally {
      if (_transport.isCurrent(generation)) {
        _seeking = false;
        _resumeAfterSeek = false;
      }
    }
  }

  void _beginTimelineSeek() {
    if (_timelineSeeking) return;
    _timelineSeeking = true;
    _beginSeek(_position.value);
  }

  void _seekTimeline(double value) {
    _updateSeek(value);
  }

  Future<void> _endTimelineSeek() async {
    if (!_timelineSeeking) return;
    _timelineSeeking = false;
    await _endSeek(_position.value);
  }

  Future<void> _wrapAbLoop() async {
    final chart = _chart;
    final target = _abLoop.start;
    if (chart == null || target == null || !_abLoop.isActive) {
      _abLoopWrapping = false;
      return;
    }
    final generation = _transport.invalidate();
    try {
      await _transport.run(generation, (current) async {
        if (!mounted || !current()) return;
        final clamped = target.clamp(0.0, chart.duration).toDouble();
        _position.value = clamped;
        _controlPosition.value = clamped;
        await _audioController.seek(ChartTimeMapping.fromSeconds(clamped));
        if (!mounted || !current()) return;
        await _syncVideo(clamped, force: true);
        if (!mounted || !current()) return;
        if (_playing) {
          await _audioController.start();
          if (!mounted || !current()) return;
          _lastAudioFrame = _audioController.sampleFrame();
        }
      });
    } catch (error, stackTrace) {
      debugPrint('谱面预览 A-B 循环回跳失败: $error');
      debugPrintStack(stackTrace: stackTrace);
    } finally {
      _abLoopWrapping = false;
    }
  }

  void _toggleAbLoop() {
    final chart = _chart;
    if (chart == null || chart.duration <= 0) return;
    final next = _abLoop.toggleAt(_position.value, chart.duration);
    setState(() => _abLoop = next);
    if (next.isPendingEnd) {
      _showToast('已设 A 点 ${_formatTime(next.start!)}，再次点击设 B 点');
    } else if (next.isActive) {
      _showToast(
        '已开启 A-B 循环 ${_formatTime(next.start!)} – ${_formatTime(next.end!)}',
      );
      if (_position.value < next.start! || _position.value >= next.end! - 0.05) {
        unawaited(_seekTo(next.start!));
      }
    } else {
      _showToast('已清除 A-B 循环');
    }
  }

  void _clearAbLoop() {
    if (!_abLoop.hasStart) return;
    setState(() => _abLoop = ChartAbLoopState.off);
    _showToast('已清除 A-B 循环');
  }

  Future<void> _setSpeed(double value) async {
    final speed = value
        .clamp(
          ChartPreviewAudioController.minPlaybackSpeed,
          ChartPreviewAudioController.maxPlaybackSpeed,
        )
        .toDouble();
    _updateSetting(() => _speed = speed);
    _speedUpdateTimer?.cancel();
    _speedUpdateTimer = Timer(const Duration(milliseconds: 35), () {
      unawaited(_applySpeed(speed));
    });
  }

  Future<void> _applySpeed(double speed) async {
    final generation = _transport.generation;
    await _transport.run(generation, (current) async {
      if (!mounted || !current()) return;
      await _audioController.setSpeed(speed);
      if (!mounted || !current()) return;
      final video = _videoPlayer;
      if (video != null && video.value.isInitialized) {
        try {
          await _setVideoPlaybackSpeed(video);
        } catch (error) {
          debugPrint('谱面预览背景视频调速失败: $error');
        }
      }
      if (current()) await _syncVideo(_position.value, force: true);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && (_playing || _playRequested)) {
      unawaited(_pause());
    }
  }

  @override
  void dispose() {
    _transport.invalidate();
    _playRequested = false;
    _gifCancelToken?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _ticker.dispose();
    _fullscreenControlsTimer?.cancel();
    _speedUpdateTimer?.cancel();
    _offsetUpdateTimer?.cancel();
    _chartLoadTimer?.cancel();
    _audioSlowTimer?.cancel();
    _videoSlowTimer?.cancel();
    _videoBufferingTimer?.cancel();
    _renderCache.clear();
    _settingsRevision.dispose();
    _position.dispose();
    _controlPosition.dispose();
    _displayFps.dispose();
    _setScreenAwake(false);
    final previewUrl = _previewMusicUrl;
    if (previewUrl != null) _playbackController.clearChartPreview(previewUrl);
    unawaited(_audioController.disposeSession());
    if (_fullscreen) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    unawaited(_disposeVideo());
    super.dispose();
  }

  Future<void> _toggleFullscreen() async {
    final next = !_fullscreen;
    _fullscreenControlsTimer?.cancel();
    setState(() {
      _fullscreen = next;
      _showFullscreenControls = true;
      _fullscreenLocked = false;
      _fullscreenControlPointers.clear();
    });
    await SystemChrome.setEnabledSystemUIMode(
      next ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
    _scheduleFullscreenControlsHide();
  }

  void _scheduleFullscreenControlsHide() {
    _fullscreenControlsTimer?.cancel();
    if (!_fullscreen ||
        _fullscreenLocked ||
        _settingsSheetOpen ||
        _fullscreenControlPointers.isNotEmpty) {
      return;
    }
    _fullscreenControlsTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted || !_fullscreen || _fullscreenLocked || _settingsSheetOpen) {
        return;
      }
      setState(() {
        _showFullscreenControls = false;
      });
    });
  }

  void _handleFullscreenSurfaceTap() {
    if (!_fullscreen || _fullscreenLocked) return;
    if (_showFullscreenControls) {
      _fullscreenControlPointers.clear();
      setState(() => _showFullscreenControls = false);
      _fullscreenControlsTimer?.cancel();
    } else {
      setState(() => _showFullscreenControls = true);
      _scheduleFullscreenControlsHide();
    }
  }

  void _toggleFullscreenLock() {
    if (!_fullscreen) return;
    final locked = !_fullscreenLocked;
    _fullscreenControlsTimer?.cancel();
    _fullscreenControlPointers.clear();
    setState(() {
      _fullscreenLocked = locked;
      _showFullscreenControls = !locked;
    });
    if (!locked) _scheduleFullscreenControlsHide();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || _chart == null) {
      return KeyEventResult.ignored;
    }
    final focusedWidget = FocusManager.instance.primaryFocus?.context?.widget;
    if (focusedWidget is EditableText) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space) {
      unawaited(_togglePlayback());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyR) {
      unawaited(_restartCurrentMeasure());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyL) {
      _toggleAbLoop();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM) {
      unawaited(_setAnswerEnabled(!_answerEnabled));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF) {
      unawaited(_toggleFullscreen());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && _fullscreen) {
      unawaited(_toggleFullscreen());
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.bracketLeft ||
        key == LogicalKeyboardKey.bracketRight) {
      final delta = key == LogicalKeyboardKey.bracketRight ? 0.1 : -0.1;
      final next = ((_speed + delta) * 10).round() / 10;
      unawaited(_setSpeed(next));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (HardwareKeyboard.instance.isShiftPressed) {
        _stepMeasure(-1);
      } else {
        _stepPosition(-1);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (HardwareKeyboard.instance.isShiftPressed) {
        _stepMeasure(1);
      } else {
        _stepPosition(1);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      final delta = key == LogicalKeyboardKey.arrowUp ? 0.25 : -0.25;
      _updateSetting(() => _hiSpeed = (_hiSpeed + delta).clamp(3.0, 9.0));
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<({Uint8List bytes, String filename})?> _captureCurrentFrame() async {
    try {
      if (_playing && !_captureBoundaryVisible) {
        setState(() => _captureBoundaryVisible = true);
        await WidgetsBinding.instance.endOfFrame;
      }
      final boundary =
          _chartBoundaryKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) return null;
      final chart = _chart;
      const pixelRatio = 2.0;
      final image = await boundary.toImage(pixelRatio: pixelRatio);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) throw StateError('无法生成当前帧');
        final filename =
            'maimai_chart_${widget.song.id}_${chart?.inoteNumber ?? 'preview'}_'
            '${(_position.value * 1000).round()}ms.png';
        return (
          bytes: Uint8List.fromList(
            data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
          ),
          filename: filename,
        );
      } finally {
        image.dispose();
      }
    } finally {
      if (_captureBoundaryVisible && mounted && _playing) {
        setState(() => _captureBoundaryVisible = false);
      }
    }
  }

  Future<void> _saveCurrentFrame() async {
    try {
      final frame = await _captureCurrentFrame();
      if (frame == null) return;
      final result = await ImageGallerySaverPlus.saveImage(
        frame.bytes,
        quality: 100,
        name: frame.filename,
      );
      if (!mounted) return;
      final success = result is Map && result['isSuccess'] == true;
      _showToast(success ? '当前帧已保存到相册' : '保存当前帧失败');
    } catch (error) {
      if (mounted) {
        _showToast('保存当前帧失败：$error');
      }
    }
  }

  Rect? _shareOriginRect() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final origin = box.localToGlobal(Offset.zero);
    return origin & box.size;
  }

  Future<void> _shareCurrentFrame() async {
    File? temporaryFile;
    try {
      final frame = await _captureCurrentFrame();
      if (frame == null) return;
      final directory = await getTemporaryDirectory();
      temporaryFile = File(
        '${directory.path}${Platform.pathSeparator}${frame.filename}',
      );
      await temporaryFile.writeAsBytes(frame.bytes, flush: true);
      await Share.shareXFiles(
        [XFile(temporaryFile.path)],
        sharePositionOrigin: _shareOriginRect(),
      );
    } catch (error) {
      if (mounted) {
        _showToast('分享当前帧失败：$error');
      }
    } finally {
      if (temporaryFile != null) {
        try {
          await temporaryFile.delete();
        } catch (_) {}
      }
    }
  }

  Future<void> _copyCurrentFrame() async {
    if (!Platform.isAndroid && !Platform.isIOS) {
      if (mounted) {
        _showToast('当前平台暂不支持复制图片到剪贴板');
      }
      return;
    }
    try {
      final frame = await _captureCurrentFrame();
      if (frame == null) return;
      final copied = await _chartCaptureChannel.invokeMethod<bool>(
        'copyImageToClipboard',
        <String, Object>{'png': frame.bytes},
      );
      if (!mounted) return;
      _showToast(copied == true ? '当前帧已复制到剪贴板' : '复制当前帧失败');
    } catch (error) {
      if (mounted) {
        _showToast('复制当前帧失败：$error');
      }
    }
  }

  Future<void> _showFrameActionMenu() async {
    final previewTheme = _buildDarkPreviewTheme(context);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1C1D29),
      builder: (context) => Theme(
        data: previewTheme,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.share),
                title: const Text('系统分享'),
                onTap: () => Navigator.pop(context, 'share'),
              ),
              ListTile(
                leading: const Icon(Icons.download),
                title: const Text('下载图片'),
                onTap: () => Navigator.pop(context, 'download'),
              ),
              ListTile(
                leading: const Icon(Icons.content_copy),
                title: const Text('复制到剪贴板'),
                onTap: () => Navigator.pop(context, 'copy'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'share':
        await _shareCurrentFrame();
      case 'download':
        await _saveCurrentFrame();
      case 'copy':
        await _copyCurrentFrame();
    }
  }

  Future<void> _showCaptureMenu() async {
    final previewTheme = _buildDarkPreviewTheme(context);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1C1D29),
      builder: (context) => Theme(
        data: previewTheme,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.camera_alt),
                title: const Text('导出当前帧'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.pop(context, 'frame-actions'),
              ),
              ListTile(
                leading: const Icon(Icons.movie),
                title: const Text('导出 GIF'),
                onTap: () => Navigator.pop(context, 'gif'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'frame-actions') {
      await _showFrameActionMenu();
    } else if (action == 'gif') {
      _startGifExport();
    }
  }

  void _startGifExport() {
    final chart = _chart;
    if (chart == null || chart.duration <= 0) return;
    if (_playing) unawaited(_pause());
    const initialDuration = 8.0;
    const maxGifDuration = 15.0;
    final abRange = _abLoop.toRangeValues();
    final double start;
    final double end;
    if (abRange != null) {
      start = abRange.start.clamp(0.0, chart.duration).toDouble();
      final clampedEnd = math.min(chart.duration, start + maxGifDuration);
      end = abRange.end.clamp(start, clampedEnd).toDouble();
      if (abRange.end - abRange.start > maxGifDuration) {
        _showToast('A-B 区间超过 15 秒，已自动截取前 15 秒');
      }
    } else {
      start = math.min(_position.value, math.max(0.0, chart.duration - 0.5));
      end = math.min(chart.duration, start + initialDuration);
    }
    final duration = _gifZoomDuration(chart);
    final maxStart = math.max(0.0, chart.duration - duration);
    setState(() {
      _gifRange = RangeValues(start, end);
      _gifZoomStart = ((start + end) / 2 - duration / 2)
          .clamp(0.0, maxStart)
          .toDouble();
    });
  }

  void _applyAbRangeToGif() {
    final chart = _chart;
    final abRange = _abLoop.toRangeValues();
    if (chart == null || abRange == null) return;
    if (abRange.end - abRange.start > 15.0) {
      _showToast('A-B 区间超过 15 秒，已截取前 15 秒');
    }
    _updateGifRange(abRange);
    final duration = _gifZoomDuration(chart);
    final maxStart = math.max(0.0, chart.duration - duration);
    final range = _gifRange;
    if (range != null) {
      setState(() {
        _gifZoomStart = ((range.start + range.end) / 2 - duration / 2)
            .clamp(0.0, maxStart)
            .toDouble();
      });
    }
  }

  void _cancelGifExport() {
    if (_gifExporting) {
      _gifCancelToken?.cancel();
      _showToast('正在取消 GIF 导出...');
      return;
    }
    setState(() {
      _gifRange = null;
      _gifZoomStart = null;
    });
  }

  double _gifZoomDuration(SimaiChart chart) {
    if (chart.duration <= 0) return 0;
    return math.min(
      chart.duration,
      math.max(15.0, math.min(60.0, chart.duration / 4)),
    );
  }

  double _gifZoomStartFor(SimaiChart chart) {
    final duration = _gifZoomDuration(chart);
    final maxStart = math.max(0.0, chart.duration - duration);
    return (_gifZoomStart ?? 0).clamp(0.0, maxStart).toDouble();
  }

  void _updateGifRange(RangeValues value) {
    final chart = _chart;
    if (chart == null) return;
    final minDuration = math.min(0.5, chart.duration);
    final maxDuration = math.min(15.0, chart.duration);
    var start = value.start.clamp(0.0, chart.duration).toDouble();
    var end = value.end.clamp(0.0, chart.duration).toDouble();
    if (end < start) {
      final swap = start;
      start = end;
      end = swap;
    }
    if (end - start < minDuration) {
      end = math.min(chart.duration, start + minDuration);
      start = math.max(0.0, end - minDuration);
    }
    if (end - start > maxDuration) {
      end = math.min(chart.duration, start + maxDuration);
    }
    setState(() => _gifRange = RangeValues(start, end));
    _updateSeek(start);
  }

  void _panGifZoom(double delta) {
    final chart = _chart;
    if (chart == null) return;
    final duration = _gifZoomDuration(chart);
    final maxStart = math.max(0.0, chart.duration - duration);
    setState(() {
      _gifZoomStart = (_gifZoomStartFor(chart) + delta)
          .clamp(0.0, maxStart)
          .toDouble();
    });
  }

  Widget _buildGifExportPanel(SimaiChart chart) {
    final range = _gifRange!;
    return Material(
      color: const Color(0xFF242635),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(Icons.movie, size: 17, color: Colors.white70),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    'GIF 导出范围',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text(
                  '${_formatTime(range.start)} – ${_formatTime(range.end)}',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 12,
                    fontFeatures: [ui.FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            IgnorePointer(
              ignoring: _gifExporting,
              child: Opacity(
                opacity: _gifExporting ? 0.55 : 1,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ChartPreviewExportTimeline(
                      chart: chart,
                      position: _position,
                      range: range,
                      windowStart: _gifZoomStartFor(chart),
                      windowDuration: _gifZoomDuration(chart),
                      onRangeChanged: _updateGifRange,
                      onPreview: _updateSeek,
                      onViewportPan: _panGifZoom,
                    ),
                    const SizedBox(height: 6),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final preset in ChartGifExportPreset.values)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                label: Text(preset.label),
                                selected: _gifPreset == preset,
                                showCheckmark: false,
                                visualDensity: VisualDensity.compact,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                onSelected: (_) =>
                                    setState(() => _gifPreset = preset),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            if (_gifExporting) ...[
              LinearProgressIndicator(value: _gifExportProgress),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _gifExportStage.isEmpty
                          ? '正在生成 GIF ${(100 * _gifExportProgress).round()}%'
                          : _gifExportStage,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 12,
                        fontFeatures: [ui.FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _cancelGifExport,
                    child: const Text('取消导出'),
                  ),
                ],
              ),
            ] else
              Row(
                children: [
                  if (_abLoop.isActive)
                    TextButton.icon(
                      onPressed: _applyAbRangeToGif,
                      icon: const Icon(Icons.repeat_rounded, size: 16),
                      label: const Text('使用 A-B 区间'),
                    ),
                  const Spacer(),
                  TextButton(
                    onPressed: _cancelGifExport,
                    child: const Text('取消'),
                  ),
                  FilledButton(
                    onPressed: () => unawaited(_showGifExportActions()),
                    child: const Text('确认导出'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showGifExportActions() async {
    final previewTheme = _buildDarkPreviewTheme(context);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: const Color(0xFF1C1D29),
      builder: (context) => Theme(
        data: previewTheme,
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.share),
                title: const Text('系统分享'),
                onTap: () => Navigator.pop(context, 'share'),
              ),
              ListTile(
                leading: const Icon(Icons.download),
                title: const Text('保存到相册'),
                onTap: () => Navigator.pop(context, 'download'),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    await _exportGif(share: action == 'share');
  }

  Future<void> _exportGif({required bool share}) async {
    final chart = _chart;
    final range = _gifRange;
    if (chart == null || range == null || _gifExporting) return;

    final preset = _gifPreset;
    final cancelToken = ChartGifCancelToken();
    _gifCancelToken = cancelToken;

    final originalPosition = _position.value;
    final wasPlaying = _playing;
    if (wasPlaying) await _pause();
    if (!mounted) return;
    await WidgetsBinding.instance.endOfFrame;
    final boundary =
        _chartBoundaryKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null || boundary.size.width <= 0) return;
    setState(() {
      _gifExporting = true;
      _gifExportProgress = 0;
      _gifExportStage = '正在采样画面 0%';
    });

    final fps = preset.fps;
    final frameDurationMs = preset.frameDurationMs;
    final frameCount = math.max(1, ((range.end - range.start) * fps).ceil());
    final pixelRatio = math.min(1.0, preset.maxWidth / boundary.size.width);
    final rawFrames = <ChartRawRgbaFrame>[];
    File? temporaryFile;
    var completed = false;
    try {
      for (var index = 0; index < frameCount; index++) {
        if (cancelToken.isCancelled || !mounted) {
          throw const ChartGifExportCancelled();
        }
        final seconds = math.min(
          range.end,
          range.start + index * frameDurationMs / 1000,
        );
        _position.value = seconds;
        _controlPosition.value = seconds;
        await _syncVideo(seconds, force: true);
        await WidgetsBinding.instance.endOfFrame;
        if (_showVideo && _videoPlayer != null) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        if (cancelToken.isCancelled || !mounted) {
          throw const ChartGifExportCancelled();
        }

        final image = await boundary.toImage(pixelRatio: pixelRatio);
        final width = image.width;
        final height = image.height;
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        image.dispose();
        if (data == null) throw StateError('无法读取 GIF 帧');
        rawFrames.add(
          ChartRawRgbaFrame(
            width: width,
            height: height,
            rgbaBytes: Uint8List.fromList(
              data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
            ),
          ),
        );

        if (mounted) {
          final sampleRatio = (index + 1) / frameCount;
          setState(() {
            _gifExportProgress = sampleRatio * 0.75;
            _gifExportStage =
                '正在采样画面 ${index + 1}/$frameCount (${(sampleRatio * 100).round()}%)';
          });
        }
        await Future<void>.delayed(Duration.zero);
      }

      if (cancelToken.isCancelled || !mounted) {
        throw const ChartGifExportCancelled();
      }
      setState(() {
        _gifExportProgress = 0.85;
        _gifExportStage = '正在后台编码 GIF...';
      });

      final bytes = await ChartGifExporter.encodeFramesInBackground(
        frames: rawFrames,
        frameDurationMs: frameDurationMs,
      );
      if (cancelToken.isCancelled || !mounted) {
        throw const ChartGifExportCancelled();
      }

      final directory = await getTemporaryDirectory();
      final filename =
          'maimai_chart_${widget.song.id}_${chart.inoteNumber}_'
          '${DateTime.now().millisecondsSinceEpoch}.gif';
      temporaryFile = File(
        '${directory.path}${Platform.pathSeparator}$filename',
      );
      await temporaryFile.writeAsBytes(bytes, flush: true);
      if (mounted) {
        setState(() {
          _gifExportProgress = 1.0;
          _gifExportStage = '导出完成';
        });
      }
      if (share) {
        await Share.shareXFiles(
          [XFile(temporaryFile.path, mimeType: 'image/gif', name: filename)],
          sharePositionOrigin: _shareOriginRect(),
        );
        completed = true;
        if (mounted) {
          _showToast('GIF 已提交系统分享');
        }
      } else {
        final result = await ImageGallerySaverPlus.saveFile(
          temporaryFile.path,
          name: filename,
        );
        final success = result is Map && result['isSuccess'] == true;
        completed = success;
        if (mounted) {
          _showToast(success ? 'GIF 已保存到相册' : 'GIF 保存失败');
        }
      }
    } on ChartGifExportCancelled {
      if (mounted) {
        _showToast('已取消 GIF 导出');
      }
    } catch (error) {
      if (mounted) {
        _showToast('GIF 导出失败：$error');
      }
    } finally {
      _gifCancelToken = null;
      if (temporaryFile != null) {
        try {
          await temporaryFile.delete();
        } catch (_) {}
      }
      _position.value = originalPosition;
      _controlPosition.value = originalPosition;
      await _syncVideo(originalPosition, force: true);
      if (mounted) {
        setState(() {
          _gifExporting = false;
          _gifExportProgress = 0;
          _gifExportStage = '';
          if (completed) {
            _gifRange = null;
            _gifZoomStart = null;
          }
        });
      }
      if (wasPlaying && mounted) await _togglePlayback();
    }
  }

  Future<void> _copyCurrentTimeUrl() async {
    final chart = _chart;
    final chartId = _chartId;
    if (chart == null || chartId == null) return;
    final url = Uri.https('maimai.lxns.net', '/chart', {
      'chart_id': '$chartId',
      'difficulty': '${chart.inoteNumber - 2}',
      'beat': chart.beatAt(_position.value).round().toString(),
    });
    await Clipboard.setData(ClipboardData(text: url.toString()));
    if (mounted) {
      _showToast('当前时间点链接已复制');
    }
  }

  ThemeData _buildDarkPreviewTheme(BuildContext context) =>
      buildChartPreviewDarkTheme(context);

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: _buildDarkPreviewTheme(context),
      child: Scaffold(
        backgroundColor: const Color(0xFF12131B),
        appBar: _fullscreen
            ? null
            : AppBar(
                title: Text(
                  '谱面预览 · ${_selectedDifficultyLabel.isEmpty ? widget.difficulty.label : _selectedDifficultyLabel}',
                ),
                backgroundColor: const Color(0xFF1C1D29),
                foregroundColor: Colors.white,
                actions: [
                  IconButton(
                    tooltip: '全屏预览',
                    onPressed: _toggleFullscreen,
                    icon: const Icon(Icons.fullscreen),
                  ),
                ],
              ),
        body: _fullscreen ? _buildBody() : SafeArea(child: _buildBody()),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      final isSlow = _chartLoadElapsedSec >= 3;
      final canManualRetry = _chartLoadElapsedSec >= 8;
      final scheme = Theme.of(context).colorScheme;
      final statusTitle = isSlow
          ? '当前网络较慢，正在努力拉取谱面…'
          : '正在加载谱面与音频…';
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 328),
            child: Container(
              padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF222436), Color(0xFF171926)],
                ),
                borderRadius: BorderRadius.circular(22),
                border: Border.all(
                  color: isSlow
                      ? const Color(0x66FBBF24)
                      : Colors.white.withValues(alpha: 0.12),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.45),
                    blurRadius: 24,
                    offset: const Offset(0, 12),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: scheme.primary.withValues(alpha: 0.35),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: scheme.primary.withValues(alpha: 0.18),
                          blurRadius: 18,
                          spreadRadius: 1,
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: SizedBox.square(
                        dimension: 92,
                        child: CachedCoverImage(
                          imageUrl: widget.song.imageUrl,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    widget.song.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15.5,
                      fontWeight: FontWeight.w700,
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: scheme.primary.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Text(
                      widget.difficulty.label,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(999),
                    child: LinearProgressIndicator(
                      minHeight: 4,
                      backgroundColor: Colors.white12,
                      color: isSlow ? const Color(0xFFFBBF24) : scheme.primary,
                    ),
                  ),
                  const SizedBox(height: 12),
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 240),
                    child: Row(
                      key: ValueKey(isSlow),
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          isSlow
                              ? Icons.wifi_tethering_error_rounded
                              : Icons.cloud_download_outlined,
                          size: 15,
                          color: isSlow
                              ? const Color(0xFFFBBF24)
                              : Colors.white60,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            statusTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isSlow
                                  ? const Color(0xFFFDE68A)
                                  : Colors.white70,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    child: isSlow
                        ? Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  canManualRetry
                                      ? '已等待 ${_chartLoadElapsedSec}s，可继续等待或重新拉取'
                                      : '已等待 ${_chartLoadElapsedSec}s，请保持网络畅通',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white54,
                                    fontSize: 11.5,
                                    fontFeatures: [
                                      ui.FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                if (canManualRetry) ...[
                                  const SizedBox(height: 12),
                                  OutlinedButton.icon(
                                    onPressed: _retry,
                                    icon: const Icon(
                                      Icons.refresh_rounded,
                                      size: 16,
                                    ),
                                    label: const Text('重新加载'),
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.white,
                                      side: const BorderSide(
                                        color: Colors.white24,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.white70, size: 48),
              const SizedBox(height: 12),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70),
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: _retry, child: const Text('重试')),
            ],
          ),
        ),
      );
    }

    final chart = _chart!;
    return LayoutBuilder(
      builder: (context, constraints) =>
          _buildResponsiveContent(chart, constraints),
    );
  }

  Widget _buildResponsiveContent(SimaiChart chart, BoxConstraints constraints) {
    final width = constraints.maxWidth;
    final height = constraints.maxHeight;
    final usePhoneLayout = width < 600;
    final responsiveMode = usePhoneLayout
        ? null
        : ChartPreviewResponsiveLayout.modeFor(Size(width, height));
    final isDesktopMode = responsiveMode == ChartPreviewLayoutMode.desktop;
    final scrollableControls =
        !usePhoneLayout && (_fullscreen || isDesktopMode);
    final stage = _buildStageSurface(chart);
    final summary = _buildChartSummary(chart);
    final controls = _buildControls(
      chart,
      sidePanel: scrollableControls,
      alwaysShowSettings: isDesktopMode && !_fullscreen,
    );
    final Widget content;
    if (usePhoneLayout && !_fullscreen) {
      // 不再使用 SliverFillRemaining：它在计算 child 的 intrinsic height 时会
      // 与子树里的 LayoutBuilder 在 debug 构建中断言冲突，导致整个内容区黑屏。
      content = CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [stage, summary, controls],
            ),
          ),
        ],
      );
    } else if (usePhoneLayout) {
      final stageSide = math.min(width, height);
      content = Stack(
        fit: StackFit.expand,
        children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
            alignment: _showFullscreenControls
                ? const Alignment(0, -0.45)
                : Alignment.center,
            child: SizedBox.square(dimension: stageSide, child: stage),
          ),
          Positioned(
            left: 8,
            right: 8,
            bottom: 8,
            child: IgnorePointer(
              ignoring: !_showFullscreenControls,
              child: AnimatedSlide(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                offset: _showFullscreenControls
                    ? Offset.zero
                    : const Offset(0, 0.25),
                child: AnimatedOpacity(
                  duration: const Duration(milliseconds: 200),
                  curve: Curves.easeOutCubic,
                  opacity: _showFullscreenControls ? 1 : 0,
                  child: SafeArea(
                    top: false,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0xEB1C1D29),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: controls,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    } else {
      content = ChartPreviewResponsiveLayout(
        stage: stage,
        summary: summary,
        controls: controls,
        fullscreen: _fullscreen,
        controlsVisible: !_fullscreen || _showFullscreenControls,
      );
    }
    final focusedContent = Focus(
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: content,
    );
    if (!_fullscreen) return focusedContent;
    return Stack(
      fit: StackFit.expand,
      children: [
        focusedContent,
        Positioned(
          top: 8,
          right: 8,
          child: IgnorePointer(
            ignoring: !(_showFullscreenControls || _fullscreenLocked),
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 200),
              opacity: (_showFullscreenControls || _fullscreenLocked) ? 1 : 0,
              child: SafeArea(
                child: IconButton.filledTonal(
                  tooltip: _fullscreenLocked ? '解锁控制' : '锁定控制',
                  onPressed: _toggleFullscreenLock,
                  icon: Icon(_fullscreenLocked ? Icons.lock : Icons.lock_open),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  void _retry() {
    _audioSlowTimer?.cancel();
    _videoSlowTimer?.cancel();
    _videoBufferingTimer?.cancel();
    setState(() {
      _loading = true;
      _chartLoadElapsedSec = 0;
      _error = null;
      _audioLoading = false;
      _audioSlow = false;
      _videoSlow = false;
      _videoBuffering = false;
      _audioFailed = false;
      _audioReady = false;
      _answerReady = false;
    });
    unawaited(_load());
  }

  Widget _buildStage(SimaiChart chart) {
    final video = _videoPlayer;
    final hasVideo = _showVideo && video?.value.isInitialized == true;
    final hasCover = _showCover && !hasVideo;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (hasCover)
          Positioned.fill(
            child: ClipOval(
              child: CachedCoverImage(
                imageUrl: widget.song.imageUrl,
                fit: BoxFit.cover,
              ),
            ),
          ),
        if (hasVideo)
          const Positioned.fill(child: ColoredBox(color: Colors.black)),
        if (hasVideo)
          Positioned.fill(
            child: RepaintBoundary(
              child: FittedBox(
                // LXNS 将视频完整居中放进正方形画布，剩余区域保持黑色，
                // 不会用 cover 裁掉宽屏视频的左右内容。
                fit: BoxFit.contain,
                child: SizedBox(
                  width: video!.value.size.width,
                  height: video.value.size.height,
                  child: VideoPlayer(video),
                ),
              ),
            ),
          ),
        CachedChartLayer(
          painter: SimaiChartBackgroundPainter(
            judgmentLineDesign: _judgmentLineDesign,
            mirrorMode: _mirrorMode,
            showBackgroundMedia: hasVideo || hasCover,
            sensorImage: _sensorImage,
          ),
        ),
        RepaintBoundary(
          child: CustomPaint(
            painter: SimaiChartPainter(
              chart: chart,
              position: _position,
              isPlaying: _playing,
              hiSpeed: _hiSpeed,
              playbackSpeed: _speed,
              alwaysKeepHiSpeed: _alwaysKeepHiSpeed,
              mirrorMode: _mirrorMode,
              judgmentLineDesign: _judgmentLineDesign,
              slideRotation: _slideRotation,
              pinkSlideStart: _pinkSlideStart,
              highlightExNotes: _highlightExNotes,
              normalColorBreakSlide: _normalColorBreakSlide,
              ddrColorMode: _ddrColorMode,
              ddrColorExtended: _ddrColorExtended,
              showFireworks: _showFireworks,
              showHitEffect: _showHitEffect,
              showBackgroundVideo: hasVideo,
              sensorImage: _sensorImage,
              renderCache: _renderCache,
            ),
            child: const SizedBox.expand(),
          ),
        ),
        RepaintBoundary(
          child: CustomPaint(
            painter: SimaiChartHudPainter(
              chart: chart,
              position: _controlPosition,
              isPlaying: _playing,
              playbackSpeed: _speed,
            ),
            child: const SizedBox.expand(),
          ),
        ),
        if (_showFps)
          Positioned(
            bottom: 8,
            right: 8,
            child: IgnorePointer(
              child: ValueListenableBuilder<int>(
                valueListenable: _displayFps,
                builder: (context, fps, _) => Text(
                  'FPS: ${fps == 0 ? '--' : fps}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    shadows: [
                      Shadow(
                        color: Colors.black,
                        offset: Offset(1, 1),
                        blurRadius: 2,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  void _onFullscreenControlPointerDown(PointerDownEvent event) {
    if (!_fullscreen || _fullscreenLocked) return;
    _fullscreenControlPointers.add(event.pointer);
    _fullscreenControlsTimer?.cancel();
  }

  void _onFullscreenControlPointerEnd(PointerEvent event) {
    if (!_fullscreenControlPointers.remove(event.pointer)) return;
    if (_fullscreenControlPointers.isEmpty) {
      _scheduleFullscreenControlsHide();
    }
  }

  Widget _buildStageSurface(SimaiChart chart) {
    final stageChild = _playing && !_captureBoundaryVisible
        ? _buildStage(chart)
        : RepaintBoundary(key: _chartBoundaryKey, child: _buildStage(chart));
    final networkOverlay = _buildNetworkStatusOverlay();
    return AspectRatio(
      aspectRatio: 1,
      child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _fullscreen ? _handleFullscreenSurfaceTap : null,
            child: stageChild,
          ),
          if (networkOverlay != null)
            Positioned(
              left: 16,
              right: 16,
              bottom: 14,
              child: Center(child: networkOverlay),
            ),
        ],
      ),
    );
  }

  Widget? _buildNetworkStatusOverlay() {
    final waitingStart = _playRequested && !_playing;
    String? message;
    var showSwitchCover = false;
    var accentColor = const Color(0xFF93C5FD);

    if (waitingStart && _audioLoading) {
      message = _audioSlow
          ? '网络较慢，正在缓冲音频，就绪后自动播放…'
          : '音频缓冲中，就绪后自动播放…';
      if (_audioSlow) accentColor = const Color(0xFFFBBF24);
    } else if (waitingStart && _showVideo && _videoLoading) {
      message = _videoSlow
          ? '网络较慢，背景视频缓冲中…'
          : '背景视频加载中，就绪后自动播放…';
      showSwitchCover = true;
      if (_videoSlow) accentColor = const Color(0xFFFBBF24);
    } else if (_audioSlow && _audioLoading) {
      message = '网络较慢，正在后台缓冲音频…';
      accentColor = const Color(0xFFFBBF24);
    } else if (_showVideo && (_videoSlow || _videoBuffering)) {
      message = _videoBuffering ? '网络波动，背景视频缓冲中…' : '网络较慢，正在加载背景视频…';
      showSwitchCover = true;
      accentColor = const Color(0xFFFBBF24);
    }

    if (message == null) return null;

    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: const Color(0xE6151824),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: accentColor.withValues(alpha: 0.48)),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.42),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox.square(
              dimension: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: accentColor,
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                message,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (showSwitchCover) ...[
              const SizedBox(width: 8),
              InkWell(
                borderRadius: BorderRadius.circular(999),
                onTap: () {
                  unawaited(_setShowCover(true));
                  _showToast('已切换为封面背景');
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: Colors.white24),
                  ),
                  child: const Text(
                    '切回封面',
                    style: TextStyle(
                      color: Color(0xFFE2E8F0),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildChartSummary(SimaiChart chart) {
    final counts = chart.noteCounts;
    final showDesigner =
        widget.song.category != '宴会场' &&
        chart.inoteNumber > 3 &&
        chart.designer.trim().isNotEmpty;
    final availableInotes = _availableInotes();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Expanded(
                flex: showDesigner ? 3 : 1,
                child: Text(
                  widget.song.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.left,
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                  ),
                ),
              ),
              if (showDesigner) ...[
                const SizedBox(width: 12),
                Expanded(
                  flex: 2,
                  child: Text(
                    chart.designer,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: const TextStyle(color: Colors.white54, fontSize: 12),
                  ),
                ),
              ],
            ],
          ),
          if (availableInotes.length > 1) ...[
            const SizedBox(height: 6),
            SizedBox(
              width: double.infinity,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: availableInotes
                      .map(
                        (inote) {
                          final isSelected = chart.inoteNumber == inote;
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(
                                _labelForInote(inote),
                                style: TextStyle(
                                  color: isSelected
                                      ? Colors.white
                                      : const Color(0xFFE2E8F0),
                                  fontWeight: isSelected
                                      ? FontWeight.w600
                                      : FontWeight.w500,
                                ),
                              ),
                              selected: isSelected,
                              showCheckmark: false,
                              onSelected: (_) => unawaited(_selectInote(inote)),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                            ),
                          );
                        },
                      )
                      .toList(),
                ),
              ),
            ),
          ],
          const SizedBox(height: 4),
          ValueListenableBuilder<double>(
            valueListenable: _controlPosition,
            builder: (context, position, _) {
              final bpm = chart.bpmAt(position);
              final bpmLabel = (bpm - bpm.round()).abs() < 0.05
                  ? bpm.round().toString()
                  : bpm.toStringAsFixed(1);
              final measure = math.max(1, (chart.beatAt(position) / 4).floor() + 1);
              final completed = chart.completedNoteCountsAt(position);
              final items = <Widget>[
                _noteCountItem(
                  'TAP',
                  counts.tap,
                  completed.tap,
                  const Color(0xFFFF5B8D),
                ),
                _noteCountItem(
                  'HOLD',
                  counts.hold,
                  completed.hold,
                  const Color(0xFFFFC857),
                ),
                _noteCountItem(
                  'SLIDER',
                  counts.slide,
                  completed.slide,
                  const Color(0xFF5CA8FF),
                ),
                _noteCountItem(
                  'TOUCH',
                  counts.touch,
                  completed.touch,
                  const Color(0xFF48DDE0),
                ),
                _noteCountItem(
                  'BREAK 保护',
                  counts.breakProtected,
                  completed.breakProtected,
                  const Color(0xFFFFB15C),
                ),
                _noteCountItem(
                  'BREAK',
                  counts.breakUnprotected,
                  completed.breakUnprotected,
                  const Color(0xFFFF8C00),
                ),
              ];
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF262838),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: Text(
                          'BPM $bpmLabel · 第 $measure 小节',
                          style: const TextStyle(
                            color: Color(0xFFE2E8F0),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [ui.FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                      if (_abLoop.isActive) ...[
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0x2E34D399),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: const Color(0x8034D399)),
                          ),
                          child: Text(
                            'A-B ${_formatTime(_abLoop.start!)}–${_formatTime(_abLoop.end!)}',
                            style: const TextStyle(
                              color: Color(0xFF6EE7B7),
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              fontFeatures: [ui.FontFeature.tabularFigures()],
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final columns = constraints.maxWidth >= 560 ? 3 : 2;
                      const spacing = 8.0;
                      final itemWidth =
                          (constraints.maxWidth - spacing * (columns - 1)) /
                          columns;
                      return Wrap(
                        spacing: spacing,
                        runSpacing: 0,
                        children: [
                          for (final item in items)
                            SizedBox(width: itemWidth, child: item),
                        ],
                      );
                    },
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _noteCountItem(String label, int total, int completed, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Row(
        children: [
          Expanded(
            child: Tooltip(
              message: label,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  label,
                  maxLines: 1,
                  style: TextStyle(
                    color: color,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 50),
            child: Text(
              '$completed/$total',
              maxLines: 1,
              softWrap: false,
              textAlign: TextAlign.right,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 11,
                fontWeight: FontWeight.w600,
                fontFeatures: [ui.FontFeature.tabularFigures()],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildControls(
    SimaiChart chart, {
    bool sidePanel = false,
    bool alwaysShowSettings = false,
  }) {
    final content = RepaintBoundary(
      child: Material(
        color: const Color(0xFF1C1D29),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 2, 8, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Stack(
                  children: [
                    ChartPreviewTimeline(
                      chart: chart,
                      position: _controlPosition,
                      abLoop: _abLoop,
                      onSeekStart: _beginTimelineSeek,
                      onSeek: _seekTimeline,
                      onSeekEnd: () => unawaited(_endTimelineSeek()),
                    ),
                    if (_gifRange != null)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ChartPreviewOverviewSelection(
                            chart: chart,
                            position: _position,
                            range: _gifRange!,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (_gifRange != null) ...[
                const SizedBox(height: 4),
                _buildGifExportPanel(chart),
              ],
              const SizedBox(height: 4),
              _buildQuickActionStrip(alwaysShowSettings: alwaysShowSettings),
              const SizedBox(height: 2),
              _buildTransportControls(sidePanel: sidePanel),
              _buildControlStatus(
                chart,
                sidePanel: sidePanel,
                alwaysShowSettings: alwaysShowSettings,
              ),
              if (alwaysShowSettings)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: math.min(
                      390,
                      MediaQuery.sizeOf(context).height * 0.46,
                    ),
                  ),
                  child: SingleChildScrollView(
                    child: ChartPreviewSettingsContent(
                      delegate: _buildSettingsDelegate(),
                      selectedTabIndex: _settingsTabIndex,
                      onTabChanged: (tab) {
                        if (mounted) setState(() => _settingsTabIndex = tab);
                      },
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    final panel = sidePanel ? SingleChildScrollView(child: content) : content;
    if (!_fullscreen) return panel;
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onFullscreenControlPointerDown,
      onPointerUp: _onFullscreenControlPointerEnd,
      onPointerCancel: _onFullscreenControlPointerEnd,
      child: panel,
    );
  }

  static const _quickSpeedCycle = <double>[1.0, 0.75, 0.5, 0.25, 1.25, 1.5];
  static const _mirrorCycle = <String>[
    'none',
    'horizontal',
    'vertical',
    'rotate180',
  ];

  void _cycleQuickSpeed() {
    var nearestIndex = 0;
    var bestDiff = double.infinity;
    for (var i = 0; i < _quickSpeedCycle.length; i++) {
      final diff = (_speed - _quickSpeedCycle[i]).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        nearestIndex = i;
      }
    }
    final nextSpeed =
        _quickSpeedCycle[(nearestIndex + 1) % _quickSpeedCycle.length];
    unawaited(_setSpeed(nextSpeed));
    _showToast('倍速 ${nextSpeed.toStringAsFixed(2)}x');
  }

  void _cycleMirrorMode() {
    final currentIndex = _mirrorCycle.indexOf(_mirrorMode);
    final next = _mirrorCycle[(currentIndex + 1) % _mirrorCycle.length];
    _updateSetting(() => _mirrorMode = next);
    final label = switch (next) {
      'horizontal' => '左右反',
      'vertical' => '上下反',
      'rotate180' => '全反',
      _ => '关闭',
    };
    _showToast('镜像：$label');
  }

  String _mirrorShortLabel() => switch (_mirrorMode) {
    'horizontal' => '左右反',
    'vertical' => '上下反',
    'rotate180' => '全反',
    _ => '镜像',
  };

  Widget _buildQuickActionStrip({required bool alwaysShowSettings}) {
    final speedActive = (_speed - 1.0).abs() > 0.01;
    final mirrorActive = _mirrorMode != 'none';
    final abColor = _abLoop.isActive
        ? const Color(0xFF34D399)
        : _abLoop.isPendingEnd
        ? const Color(0xFFFBBF24)
        : null;
    final abLabel = _abLoop.isActive
        ? 'A↔B ${_formatTime(_abLoop.start!)}–${_formatTime(_abLoop.end!)}'
        : _abLoop.shortLabel;
    return SizedBox(
      height: 30,
      width: double.infinity,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Row(
          children: [
            _quickPill(
              icon: Icons.speed_rounded,
              label: '${_speed.toStringAsFixed(2)}x',
              active: speedActive,
              tooltip: '点击切换常用倍速 ([ / ])',
              onTap: _cycleQuickSpeed,
              onLongPress: () => _openSettingsSheet(
                tabIndex: 0,
                alwaysShowSettings: alwaysShowSettings,
              ),
            ),
            const SizedBox(width: 6),
            _quickPill(
              icon: Icons.repeat_rounded,
              label: abLabel,
              active: _abLoop.hasStart,
              accentColor: abColor,
              tooltip: 'A-B 循环 (L)，长按清除',
              onTap: _toggleAbLoop,
              onLongPress: _abLoop.hasStart ? _clearAbLoop : null,
            ),
            const SizedBox(width: 6),
            _quickPill(
              icon: Icons.bolt_rounded,
              label: 'HS ${_hiSpeed.toStringAsFixed(2)}',
              active: false,
              tooltip: '流速设置 (↑ / ↓)',
              onTap: () => _openSettingsSheet(
                tabIndex: 0,
                alwaysShowSettings: alwaysShowSettings,
              ),
            ),
            const SizedBox(width: 6),
            _quickPill(
              icon: Icons.flip_rounded,
              label: _mirrorShortLabel(),
              active: mirrorActive,
              tooltip: '点击切换镜像模式',
              onTap: _cycleMirrorMode,
            ),
            const SizedBox(width: 6),
            _quickPill(
              icon: _answerEnabled
                  ? Icons.volume_up_rounded
                  : Icons.volume_off_rounded,
              label: _answerEnabled ? '正解音开' : '正解音关',
              active: _answerEnabled,
              tooltip: '切换正解音 (M)',
              onTap: () => unawaited(_setAnswerEnabled(!_answerEnabled)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _quickPill({
    required IconData icon,
    required String label,
    required bool active,
    required String tooltip,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
    Color? accentColor,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final highlight = accentColor ?? scheme.primary;
    final bgColor = active
        ? highlight.withValues(alpha: 0.22)
        : const Color(0xFF262838);
    final borderColor = active
        ? highlight.withValues(alpha: 0.7)
        : Colors.white12;
    final fgColor = active ? Colors.white : const Color(0xFFD5DCE6);
    return Tooltip(
      message: tooltip,
      child: Material(
        color: bgColor,
        shape: StadiumBorder(side: BorderSide(color: borderColor)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 14, color: active ? highlight : fgColor),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: TextStyle(
                    color: fgColor,
                    fontSize: 11.5,
                    fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                    fontFeatures: const [ui.FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTransportControls({required bool sidePanel}) {
    final isWaitingStart = _playRequested && !_playing;
    final primaryButton = IconButton.filled(
      onPressed: _togglePlayback,
      icon: isWaitingStart
          ? SizedBox.square(
              dimension: 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                color: Theme.of(context).colorScheme.onPrimary,
              ),
            )
          : Icon(_playing ? Icons.pause : Icons.play_arrow),
      tooltip: isWaitingStart ? '正在缓冲，点击取消' : '播放/暂停 (Space)',
      iconSize: 28,
      padding: const EdgeInsets.all(10),
    );
    final secondaryButtons = <Widget>[
      _controlButton(
        Icons.keyboard_double_arrow_left,
        '上一小节 (Shift+←)',
        () => _stepMeasure(-1),
      ),
      _controlButton(Icons.chevron_left, '上一拍 (←)', () => _stepPosition(-1)),
      primaryButton,
      _controlButton(Icons.chevron_right, '下一拍 (→)', () => _stepPosition(1)),
      _controlButton(
        Icons.keyboard_double_arrow_right,
        '下一小节 (Shift+→)',
        () => _stepMeasure(1),
      ),
    ];
    final auxiliaryButtons = <Widget>[
      _controlButton(
        Icons.refresh,
        _abLoop.isActive ? '回到 A 点 (R)' : '重播本小节 (R)',
        _restartCurrentMeasure,
      ),
      _controlButton(
        _answerEnabled ? Icons.volume_up : Icons.volume_off,
        _answerEnabled ? '关闭正解音 (M)' : '开启正解音 (M)',
        () => unawaited(_setAnswerEnabled(!_answerEnabled)),
      ),
    ];
    final row = Row(
      mainAxisSize: sidePanel ? MainAxisSize.min : MainAxisSize.max,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        ...secondaryButtons.take(2),
        const SizedBox(width: 2),
        primaryButton,
        const SizedBox(width: 2),
        ...secondaryButtons.skip(3),
        const SizedBox(width: 6),
        ...auxiliaryButtons,
      ],
    );
    if (!sidePanel) return row;
    return SingleChildScrollView(scrollDirection: Axis.horizontal, child: row);
  }

  Widget _buildControlStatus(
    SimaiChart chart, {
    required bool sidePanel,
    required bool alwaysShowSettings,
  }) {
    final time = ValueListenableBuilder<double>(
      valueListenable: _controlPosition,
      builder: (context, position, _) => Text(
        '${_formatTime(position)} / ${_formatTime(chart.duration)}',
        style: const TextStyle(
          color: Colors.white70,
          fontFeatures: [ui.FontFeature.tabularFigures()],
        ),
      ),
    );
    final actions = <Widget>[
      if (_audioFailed)
        const Tooltip(
          message: '音频不可用，当前仅播放谱面画面；音乐和正解音不会播放',
          child: Icon(Icons.music_off, color: Colors.white54),
        ),
      if (_audioReady && _answerEnabled && !_answerReady)
        const Tooltip(
          message: '正解音资源加载失败',
          child: Icon(Icons.volume_off, color: Colors.orangeAccent),
        ),
      if (!alwaysShowSettings)
        TextButton.icon(
          onPressed: () => _openSettingsSheet(alwaysShowSettings: false),
          icon: const Icon(Icons.tune, size: 18),
          label: const Text('设置'),
        ),
      IconButton(
        tooltip: '复制当前时间点 URL',
        onPressed: _copyCurrentTimeUrl,
        icon: const Icon(Icons.link, size: 20),
        color: Colors.white70,
        visualDensity: VisualDensity.compact,
      ),
      IconButton(
        tooltip: '画面导出',
        onPressed: _showCaptureMenu,
        icon: const Icon(Icons.camera_alt, size: 20),
        color: Colors.white70,
        visualDensity: VisualDensity.compact,
      ),
      if (_fullscreen)
        IconButton(
          tooltip: '退出全屏 (Esc)',
          onPressed: _toggleFullscreen,
          icon: const Icon(Icons.fullscreen_exit, size: 20),
          color: Colors.white70,
          visualDensity: VisualDensity.compact,
        ),
    ];
    if (sidePanel) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          time,
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(mainAxisSize: MainAxisSize.min, children: actions),
          ),
        ],
      );
    }
    return Row(
      children: [const SizedBox(width: 12), time, const Spacer(), ...actions],
    );
  }

  Widget _controlButton(IconData icon, String tooltip, VoidCallback onPressed) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: () => unawaited(Future<void>.sync(onPressed)),
        icon: Icon(icon, size: 20),
        color: Colors.white70,
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  void _openSettingsSheet({int? tabIndex, required bool alwaysShowSettings}) {
    if (tabIndex != null && mounted) {
      setState(() => _settingsTabIndex = tabIndex);
    }
    if (alwaysShowSettings) return;
    _fullscreenControlsTimer?.cancel();
    _settingsSheetOpen = true;
    unawaited(
      showChartPreviewSettingsSheet(
        context,
        theme: _buildDarkPreviewTheme(context),
        revision: _settingsRevision,
        delegateBuilder: _buildSettingsDelegate,
        initialTabIndex: tabIndex ?? _settingsTabIndex,
        onTabChanged: (tab) {
          if (mounted) setState(() => _settingsTabIndex = tab);
        },
      ).whenComplete(() {
        _settingsSheetOpen = false;
        if (mounted && _fullscreen) {
          _scheduleFullscreenControlsHide();
        }
      }),
    );
  }

  ChartPreviewSettingsDelegate _buildSettingsDelegate() {
    return ChartPreviewSettingsDelegate(
      hiSpeed: _hiSpeed,
      speed: _speed,
      alwaysKeepHiSpeed: _alwaysKeepHiSpeed,
      mirrorMode: _mirrorMode,
      judgmentLineDesign: _judgmentLineDesign,
      showHitEffect: _showHitEffect,
      slideRotation: _slideRotation,
      pinkSlideStart: _pinkSlideStart,
      highlightExNotes: _highlightExNotes,
      normalColorBreakSlide: _normalColorBreakSlide,
      ddrColorMode: _ddrColorMode,
      ddrColorExtended: _ddrColorExtended,
      showFireworks: _showFireworks,
      fpsLimit: _fpsLimit,
      showFps: _showFps,
      showVideo: _showVideo,
      showCover: _showCover,
      videoLoading: _videoLoading,
      videoError: _videoError,
      videoServer: _videoServer,
      musicVolume: _musicVolume,
      soundVolume: _soundVolume,
      musicOffsetMs: _musicOffsetMs,
      soundOffsetMs: _soundOffsetMs,
      answerReady: _answerReady,
      answerSoundType: _answerSoundType,
      breakSoundType: _breakSoundType,
      exSoundType: _exSoundType,
      slideSoundType: _slideSoundType,
      onHiSpeedChanged: (value) => _updateSetting(() => _hiSpeed = value),
      onSpeedChanged: (value) => unawaited(_setSpeed(value)),
      onAlwaysKeepHiSpeedChanged: (value) =>
          _updateSetting(() => _alwaysKeepHiSpeed = value),
      onMirrorModeChanged: (value) =>
          _updateSetting(() => _mirrorMode = value),
      onJudgmentLineDesignChanged: (value) =>
          _updateSetting(() => _judgmentLineDesign = value),
      onShowHitEffectChanged: (value) =>
          _updateSetting(() => _showHitEffect = value),
      onSlideRotationChanged: (value) =>
          _updateSetting(() => _slideRotation = value),
      onPinkSlideStartChanged: (value) =>
          _updateSetting(() => _pinkSlideStart = value),
      onHighlightExNotesChanged: (value) =>
          _updateSetting(() => _highlightExNotes = value),
      onNormalColorBreakSlideChanged: (value) =>
          _updateSetting(() => _normalColorBreakSlide = value),
      onDdrColorModeChanged: (value) =>
          _updateSetting(() => _ddrColorMode = value),
      onDdrColorExtendedChanged: (value) =>
          _updateSetting(() => _ddrColorExtended = value),
      onShowFireworksChanged: (value) =>
          _updateSetting(() => _showFireworks = value),
      onFpsLimitChanged: (value) => _updateSetting(() => _fpsLimit = value),
      onShowFpsChanged: _setShowFps,
      onBackgroundModeChanged: (value) {
        if (value == 'video') {
          unawaited(_confirmShowVideo());
        } else if (value == 'cover') {
          unawaited(_setShowCover(true));
        } else {
          _updateSetting(() {
            _showCover = false;
            _showVideo = false;
            _videoError = null;
          });
          unawaited(_disposeVideo());
        }
      },
      onEditVideoServer: () => unawaited(_editVideoServer()),
      onMusicVolumeChanged: (value) => unawaited(_setMusicVolume(value)),
      onSoundVolumeChanged: (value) => unawaited(_setSoundVolume(value)),
      onMusicOffsetChanged: (value) {
        _updateSetting(() => _musicOffsetMs = value);
        _scheduleOffsetUpdate();
      },
      onSoundOffsetChanged: (value) {
        _updateSetting(() => _soundOffsetMs = value);
        _scheduleOffsetUpdate();
      },
      onAnswerSoundTypeChanged: (value) =>
          unawaited(_setAnswerSoundType(value)),
      onBreakSoundTypeChanged: (value) => unawaited(_setBreakSoundType(value)),
      onExSoundTypeChanged: (value) => unawaited(_setExSoundType(value)),
      onSlideSoundTypeChanged: (value) => unawaited(_setSlideSoundType(value)),
      onPlayAnswerPreview: _audioController.playAnswerPreview,
      onResetAudioSettings: () => unawaited(_resetAudioSettings()),
    );
  }

  String _formatTime(double seconds) {
    final value = seconds.isFinite ? math.max(0, seconds).floor() : 0;
    final minutes = value ~/ 60;
    return '$minutes:${(value % 60).toString().padLeft(2, '0')}';
  }

  ChartTimeMapping _timeMapping(SimaiChart chart) => ChartTimeMapping(
    first: ChartTimeMapping.fromSeconds(chart.firstSeconds),
    leadIn: ChartTimeMapping.fromSeconds(chart.leadInSeconds),
    musicOffset: Duration(milliseconds: _musicOffsetMs),
  );

  Future<void> _applyCurrentAudioSettings(SimaiChart chart) async {
    final generation = _transport.generation;
    await _transport.run(generation, (current) async {
      if (current()) await _syncControllerAudioSettings(chart);
    });
  }

  Future<void> _syncControllerAudioSettings(SimaiChart chart) async {
    _audioController.setVolumes(music: _musicVolume, answer: _soundVolume);
    await _audioController.setOffsets(
      mapping: _timeMapping(chart),
      musicOffsetMs: _musicOffsetMs,
      answerOffsetMs: _soundOffsetMs,
    );
    await _audioController.setAnswerEnabled(_answerEnabled);
    await _audioController.setAnswerSoundType(_answerSoundType);
    await _audioController.setBreakSoundType(_breakSoundType);
    await _audioController.setExSoundType(_exSoundType);
    await _audioController.setSlideSoundType(_slideSoundType);
    await _audioController.setSpeed(_speed);
  }

  void _scheduleOffsetUpdate() {
    _offsetUpdateTimer?.cancel();
    _offsetUpdateTimer = Timer(const Duration(milliseconds: 60), () {
      final chart = _chart;
      if (chart == null || !mounted) return;
      unawaited(_applyAudioOffsets(chart));
    });
  }

  Future<void> _applyAudioOffsets(SimaiChart chart) async {
    final generation = _transport.generation;
    await _transport.run(generation, (current) async {
      if (!mounted || !current()) return;
      await _audioController.setOffsets(
        mapping: _timeMapping(chart),
        musicOffsetMs: _musicOffsetMs,
        answerOffsetMs: _soundOffsetMs,
      );
      if (current() && _showVideo) {
        await _syncVideo(_position.value, force: true);
      }
    });
  }

  Future<void> _setAnswerEnabled(bool enabled) async {
    _updateSetting(() => _answerEnabled = enabled);
    final generation = _transport.generation;
    await _transport.run(generation, (current) async {
      if (!mounted || !current()) return;
      await _audioController.setAnswerEnabled(enabled);
      if (mounted && current()) {
        setState(() => _answerReady = _audioController.answerAvailable);
        _notifySettingsChanged();
      }
    });
  }

  List<int> _availableInotes() {
    final text = _rawChartText;
    if (text == null) return const [];
    final result = <int>[];
    for (var inote = 2; inote <= 6; inote++) {
      if (RegExp('^\\s*&inote_$inote=', multiLine: true).hasMatch(text)) {
        result.add(inote);
      }
    }
    if (widget.song.category == '宴会场') {
      return result.where((value) => value == 2 || value == 3).toList();
    }
    return result;
  }

  String _labelForInote(int inote) {
    if (widget.song.category == '宴会场') return inote == 3 ? '2P' : '1P';
    return switch (inote) {
      2 => 'Basic',
      3 => 'Advanced',
      4 => 'Expert',
      5 => 'Master',
      6 => 'Re:MASTER',
      _ => 'inote_$inote',
    };
  }

  Future<void> _selectInote(int inote) async {
    final text = _rawChartText;
    final current = _chart;
    if (text == null || current == null || current.inoteNumber == inote) {
      return;
    }
    final wasPlaying = _playing;
    if (wasPlaying) await _pause();
    final generation = _transport.invalidate();
    try {
      await _transport.run(generation, (current) async {
        if (!mounted || !current()) return;
        final chart = _parser.parse(text, inote);
        final nextPosition = _position.value.clamp(0.0, chart.duration);
        setState(() {
          _chart = chart;
          _selectedDifficultyLabel = _labelForInote(inote);
          _abLoop = ChartAbLoopState.off;
        });
        _position.value = nextPosition;
        _controlPosition.value = nextPosition;
        await _audioController.setChart(
          chart,
          ChartTimeMapping.fromSeconds(nextPosition),
        );
        if (wasPlaying && current()) {
          await _syncControllerAudioSettings(chart);
          await _audioController.start();
          if (current()) _resumePreparedPlayback();
        }
      });
    } catch (error) {
      if (mounted) {
        _showToast('切换难度失败：$error');
      }
    }
  }

  Future<void> _setMusicVolume(double value) async {
    _updateSetting(() => _musicVolume = value.clamp(0.0, 1.0).toDouble());
    _audioController.setVolumes(music: _musicVolume, answer: _soundVolume);
  }

  Future<void> _setSoundVolume(double value) async {
    _updateSetting(() => _soundVolume = value.clamp(0.0, 1.0).toDouble());
    _audioController.setVolumes(music: _musicVolume, answer: _soundVolume);
  }

  Future<void> _setAnswerSoundType(int type) async {
    final next = type
        .clamp(
          ChartPreviewAudioController.minAnswerSoundType,
          ChartPreviewAudioController.maxAnswerSoundType,
        )
        .toInt();
    if (next == _answerSoundType) return;
    _updateSetting(() => _answerSoundType = next);
    final generation = _transport.generation;
    await _transport.run(generation, (current) async {
      if (!mounted || !current()) return;
      await _audioController.setAnswerSoundType(next);
    });
  }

  Future<void> _setBreakSoundType(int type) async {
    final next = type
        .clamp(
          ChartPreviewAudioController.minBreakSoundType,
          ChartPreviewAudioController.maxBreakSoundType,
        )
        .toInt();
    if (next == _breakSoundType) return;
    _updateSetting(() => _breakSoundType = next);
    final generation = _transport.generation;
    await _transport.run(generation, (current) async {
      if (!mounted || !current()) return;
      await _audioController.setBreakSoundType(next);
    });
  }

  Future<void> _setExSoundType(int type) async {
    final next = type
        .clamp(
          ChartPreviewAudioController.minExSoundType,
          ChartPreviewAudioController.maxExSoundType,
        )
        .toInt();
    if (next == _exSoundType) return;
    _updateSetting(() => _exSoundType = next);
    final generation = _transport.generation;
    await _transport.run(generation, (current) async {
      if (!mounted || !current()) return;
      await _audioController.setExSoundType(next);
    });
  }

  Future<void> _setSlideSoundType(int type) async {
    final next = type
        .clamp(
          ChartPreviewAudioController.minSlideSoundType,
          ChartPreviewAudioController.maxSlideSoundType,
        )
        .toInt();
    if (next == _slideSoundType) return;
    _updateSetting(() => _slideSoundType = next);
    final generation = _transport.generation;
    await _transport.run(generation, (current) async {
      if (!mounted || !current()) return;
      await _audioController.setSlideSoundType(next);
    });
  }

  Future<void> _resetAudioSettings() async {
    _offsetUpdateTimer?.cancel();
    _updateSetting(() {
      _musicVolume = 0.8;
      _soundVolume = 0.5;
      _musicOffsetMs = 0;
      _soundOffsetMs = 0;
      _answerEnabled = false;
      _answerSoundType = ChartPreviewAudioController.minAnswerSoundType;
      _breakSoundType = ChartPreviewAudioController.minBreakSoundType;
      _exSoundType = ChartPreviewAudioController.minExSoundType;
      _slideSoundType = ChartPreviewAudioController.minSlideSoundType;
    });
    _audioController.setVolumes(music: _musicVolume, answer: _soundVolume);

    final chart = _chart;
    if (chart == null) return;
    await _applyCurrentAudioSettings(chart);
    if (mounted) {
      setState(() => _answerReady = _audioController.answerAvailable);
      _notifySettingsChanged();
    }
  }

  Future<void> _seekTo(double value) async {
    final chart = _chart;
    if (chart == null) return;
    final nextPosition = value.clamp(0.0, chart.duration);
    _beginSeek(nextPosition);
    _updateSeek(nextPosition);
    await _endSeek(nextPosition);
  }

  Future<void> _stepPosition(int direction) async {
    final chart = _chart;
    if (chart == null) return;
    final currentBeat = chart.beatAt(_position.value);
    final divisor = chart.divisorAt(_position.value).clamp(1.0, 32.0);
    final step = 4 / divisor;
    final targetBeat = math.max(0.0, currentBeat + direction * step);
    await _seekTo(chart.secondsAtBeat(targetBeat));
  }

  Future<void> _stepMeasure(int direction) async {
    final chart = _chart;
    if (chart == null) return;
    final currentBeat = chart.beatAt(_position.value);
    final targetBeat = math
        .max(0.0, (currentBeat / 4).floor() * 4 + direction * 4)
        .toDouble();
    await _seekTo(chart.secondsAtBeat(targetBeat));
  }

  Future<void> _restartCurrentMeasure() async {
    final chart = _chart;
    if (chart == null) return;
    if (_abLoop.isActive) {
      await _seekTo(_abLoop.start!);
      return;
    }
    final currentBeat = chart.beatAt(_position.value);
    await _seekTo(chart.secondsAtBeat((currentBeat / 4).floor() * 4));
  }
}

