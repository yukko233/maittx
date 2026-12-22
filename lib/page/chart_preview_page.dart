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
import 'package:maittx/services/maimai/chart_engine/chart_sfx_track_renderer.dart';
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
  int _chartLoadAttempt = 0;
  bool _playing = false;
  bool _audioReady = false;
  bool _audioFailed = false;
  Future<void>? _audioLoadFuture;
  bool _answerReady = false;
  bool _answerEnabled = false;
  bool _judgeEnabled = false;
  bool _resumeAfterSeek = false;
  bool _timelineSeeking = false;
  Duration _lastFrameUpdate = Duration.zero;
  double _speed = 1;
  double _hiSpeed = 6;
  double _touchSpeed = 6;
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
  int _judgeOffsetMs = 0;
  int _fpsLimit = 0;
  final ValueNotifier<int> _displayFps = ValueNotifier(0);
  Duration? _fpsSampleStartedAt;
  int _fpsSampleFrames = 0;
  double _musicVolume = 0.8;
  double _soundVolume = 0.5;
  double _judgeVolume = 0.5;
  int _answerSoundType = ChartPreviewAudioController.minAnswerSoundType;
  int _breakSoundType = ChartPreviewAudioController.minBreakSoundType;
  int _exSoundType = ChartPreviewAudioController.minExSoundType;
  int _slideSoundType = ChartPreviewAudioController.minSlideSoundType;
  ChartSfxVolumes _sfxVolumes = const ChartSfxVolumes();
  Timer? _sfxVolumeUpdateTimer;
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
  bool _videoBuffering = false;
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
            .clamp(1.0, 10.0)
            .toDouble();
        _touchSpeed =
            (prefs.getDouble('${_settingsPrefix}touchSpeed') ?? _hiSpeed)
                .clamp(1.0, 10.0)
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
        _judgeVolume =
            (prefs.getDouble('${_settingsPrefix}judgeVolume') ?? _soundVolume)
                .clamp(0.0, 1.0)
                .toDouble();
        _musicOffsetMs =
            (prefs.getInt('${_settingsPrefix}musicOffset') ?? _musicOffsetMs)
                .clamp(-2000, 2000);
        _soundOffsetMs =
            (prefs.getInt('${_settingsPrefix}soundOffset') ?? _soundOffsetMs)
                .clamp(-200, 200);
        _judgeOffsetMs =
            (prefs.getInt('${_settingsPrefix}judgeOffset') ?? _soundOffsetMs)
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
        _sfxVolumes = ChartSfxVolumes(
          answer: (prefs.getDouble('${_settingsPrefix}volAnswer') ?? 1.0)
              .clamp(0.0, 1.0)
              .toDouble(),
          tapHold: (prefs.getDouble('${_settingsPrefix}volTapHold') ?? 1.0)
              .clamp(0.0, 1.0)
              .toDouble(),
          breakSe: (prefs.getDouble('${_settingsPrefix}volBreak') ?? 1.0)
              .clamp(0.0, 1.0)
              .toDouble(),
          slide: (prefs.getDouble('${_settingsPrefix}volSlide') ?? 1.0)
              .clamp(0.0, 1.0)
              .toDouble(),
          breakSlide:
              (prefs.getDouble('${_settingsPrefix}volBreakSlide') ?? 1.0)
                  .clamp(0.0, 1.0)
                  .toDouble(),
          ex: (prefs.getDouble('${_settingsPrefix}volEx') ?? 1.0)
              .clamp(0.0, 1.0)
              .toDouble(),
          touch: (prefs.getDouble('${_settingsPrefix}volTouch') ?? 1.0)
              .clamp(0.0, 1.0)
              .toDouble(),
          touchHold: (prefs.getDouble('${_settingsPrefix}volTouchHold') ?? 1.0)
              .clamp(0.0, 1.0)
              .toDouble(),
        );
        final fps = prefs.getInt('${_settingsPrefix}fps') ?? _fpsLimit;
        _fpsLimit = const {0, 60, 120}.contains(fps) ? fps : 0;
        _showFps = prefs.getBool('${_settingsPrefix}showFps') ?? _showFps;
        // 调试：--dart-define=MAITTX_SHOW_FPS=true 强制开启实时帧数。
        if (const bool.fromEnvironment('MAITTX_SHOW_FPS')) _showFps = true;
        _answerEnabled =
            prefs.getBool('${_settingsPrefix}soundEnabled') ?? _answerEnabled;
        _judgeEnabled =
            prefs.getBool('${_settingsPrefix}judgeEnabled') ?? _answerEnabled;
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
        prefs.setDouble('${_settingsPrefix}touchSpeed', _touchSpeed),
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
        prefs.setDouble('${_settingsPrefix}judgeVolume', _judgeVolume),
        prefs.setInt('${_settingsPrefix}musicOffset', _musicOffsetMs),
        prefs.setInt('${_settingsPrefix}soundOffset', _soundOffsetMs),
        prefs.setInt('${_settingsPrefix}judgeOffset', _judgeOffsetMs),
        prefs.setInt('${_settingsPrefix}soundType', _answerSoundType),
        prefs.setInt('${_settingsPrefix}breakType', _breakSoundType),
        prefs.setInt('${_settingsPrefix}exType', _exSoundType),
        prefs.setInt('${_settingsPrefix}slideType', _slideSoundType),
        prefs.setDouble('${_settingsPrefix}volAnswer', _sfxVolumes.answer),
        prefs.setDouble('${_settingsPrefix}volTapHold', _sfxVolumes.tapHold),
        prefs.setDouble('${_settingsPrefix}volBreak', _sfxVolumes.breakSe),
        prefs.setDouble('${_settingsPrefix}volSlide', _sfxVolumes.slide),
        prefs.setDouble(
          '${_settingsPrefix}volBreakSlide',
          _sfxVolumes.breakSlide,
        ),
        prefs.setDouble('${_settingsPrefix}volEx', _sfxVolumes.ex),
        prefs.setDouble('${_settingsPrefix}volTouch', _sfxVolumes.touch),
        prefs.setDouble(
          '${_settingsPrefix}volTouchHold',
          _sfxVolumes.touchHold,
        ),
        prefs.setInt('${_settingsPrefix}fps', _fpsLimit),
        prefs.setBool('${_settingsPrefix}showFps', _showFps),
        prefs.setBool('${_settingsPrefix}soundEnabled', _answerEnabled),
        prefs.setBool('${_settingsPrefix}judgeEnabled', _judgeEnabled),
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

  Future<void> _load() async {
    final attempt = ++_chartLoadAttempt;
    try {
      final request = ChartPreviewRequest.fromSong(
        widget.song,
        widget.difficulty,
      );
      final text = await _service.loadChart(request);
      final chart = _parser.parse(text, request.inoteNumber);
      if (!mounted || attempt != _chartLoadAttempt) return;
      setState(() {
        _chartId = request.chartId;
        _rawChartText = text;
        _selectedDifficultyLabel = request.difficultyLabel;
        _chart = chart;
        _loading = false;
      });
      _audioLoadFuture = _loadAudio(request.musicUrl);
      if (_showVideo) unawaited(_loadVideo());
    } catch (error) {
      if (!mounted || attempt != _chartLoadAttempt) return;
      setState(() {
        _error = error.toString();
        _loading = false;
      });
    }
  }

  Future<void> _loadAudio(String url) async {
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
        judgeOffsetMs: _judgeOffsetMs,
        musicVolume: _musicVolume,
        answerVolume: _soundVolume,
        judgeVolume: _judgeVolume,
        answerEnabled: _answerEnabled,
        judgeEnabled: _judgeEnabled,
        answerSoundType: _answerSoundType,
        breakSoundType: _breakSoundType,
        exSoundType: _exSoundType,
        slideSoundType: _slideSoundType,
        sfxVolumes: _sfxVolumes,
      );
      if (!mounted) return;
      setState(() {
        _audioReady = _audioController.audioAvailable;
        _audioFailed = !_audioController.audioAvailable;
        _answerReady = _audioController.answerAvailable;
      });
      _notifySettingsChanged();
    } catch (error, stackTrace) {
      debugPrint('谱面预览音乐加载失败: $url, $error');
      debugPrintStack(label: '谱面预览音乐加载堆栈', stackTrace: stackTrace);
      if (!mounted) return;
      setState(() {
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
    setState(() {
      _videoLoading = true;
      _videoBuffering = false;
      _videoError = null;
      _videoSource = url;
    });
    _notifySettingsChanged();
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
      setState(() {
        _videoLoading = false;
      });
      _notifySettingsChanged();
      await _syncVideo(_position.value, force: true);
    } catch (error) {
      debugPrint('谱面预览背景视频加载失败: $url, $error');
      await controller.dispose();
      if (_videoPlayer == controller) _videoPlayer = null;
      if (!mounted) return;
      final isTimeout = error is TimeoutException;
      setState(() {
        _videoLoading = false;
        _videoBuffering = false;
        _videoError = isTimeout ? '背景视频加载超时' : '背景视频加载失败';
      });
      _notifySettingsChanged();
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
    _videoBufferingTimer?.cancel();
    _videoBufferingTimer = null;
    _videoSyncGeneration++;
    _videoPlayer = null;
    _videoSource = null;
    _videoPlaybackSpeed = null;
    _lastVideoAutoSeekAt = null;
    _lastVideoRateUpdateAt = null;
    _videoLoading = false;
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
    if (next.isActive) {
      if (_position.value < next.start! || _position.value >= next.end! - 0.05) {
        unawaited(_seekTo(next.start!));
      }
    }
  }

  void _clearAbLoop() {
    if (!_abLoop.hasStart) return;
    setState(() => _abLoop = ChartAbLoopState.off);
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
    _sfxVolumeUpdateTimer?.cancel();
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
    if (key == LogicalKeyboardKey.keyJ) {
      unawaited(_setJudgeEnabled(!_judgeEnabled));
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
      // 宴会场：1P(inote_2) => difficulty=0，2P(inote_102) => difficulty=1
      'difficulty':
          '${widget.song.category == '宴会场' ? (chart.inoteNumber == 102 ? 1 : 0) : chart.inoteNumber - 2}',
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
                toolbarHeight: 46,
                titleTextStyle: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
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
      return Center(child: _buildPlayButton());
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
    final size = Size(width, height);
    final usePhoneLayout = width < 600;
    final responsiveMode = usePhoneLayout
        ? null
        : ChartPreviewResponsiveLayout.modeFor(size);
    final isDesktopMode = responsiveMode == ChartPreviewLayoutMode.desktop;
    final remainingPortraitHeight = math.max(0.0, height - width);
    final isSplitDock =
        !isDesktopMode &&
        !_fullscreen &&
        ChartPreviewResponsiveLayout.usesSplitPortraitDock(size);
    final tightPortrait =
        !isDesktopMode &&
        (isSplitDock ||
            remainingPortraitHeight < (_fullscreen ? 190 : 250));
    final generousSpacing =
        !isDesktopMode &&
        !isSplitDock &&
        !tightPortrait &&
        remainingPortraitHeight >= 355;
    final double timelineHeight;
    if (isDesktopMode) {
      timelineHeight = 64.0;
    } else if (isSplitDock) {
      timelineHeight = 36.0;
    } else if (_fullscreen) {
      timelineHeight = (remainingPortraitHeight - (tightPortrait ? 88 : 140))
          .clamp(38.0, 96.0)
          .toDouble();
    } else if (tightPortrait) {
      timelineHeight = (remainingPortraitHeight - 86 - 88)
          .clamp(36.0, 52.0)
          .toDouble();
    } else {
      timelineHeight = (remainingPortraitHeight -
              98 -
              (generousSpacing ? 148 : 140))
          .clamp(52.0, 104.0)
          .toDouble();
    }
    final stage = _buildStageSurface(chart);
    final summary = _buildChartSummary(chart, compact: tightPortrait);
    final controls = _buildControls(
      chart,
      sidePanel: isDesktopMode,
      alwaysShowSettings: isDesktopMode && !_fullscreen,
      compact: tightPortrait,
      timelineHeight: timelineHeight,
      generousSpacing: generousSpacing,
    );
    final content = ChartPreviewResponsiveLayout(
      stage: stage,
      summary: summary,
      controls: controls,
      fullscreen: _fullscreen,
      controlsVisible: !_fullscreen || _showFullscreenControls,
    );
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
    _videoBufferingTimer?.cancel();
    setState(() {
      _loading = true;
      _error = null;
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
              touchSpeed: _touchSpeed,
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
    return AspectRatio(
      aspectRatio: 1,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _fullscreen ? _handleFullscreenSurfaceTap : null,
        child: stageChild,
      ),
    );
  }
  Widget _buildChartSummary(SimaiChart chart, {bool compact = false}) {
    final counts = chart.noteCounts;
    final showDesigner =
        widget.song.category != '宴会场' &&
        chart.inoteNumber > 3 &&
        chart.designer.trim().isNotEmpty;
    final availableInotes = _availableInotes();
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: 12,
        vertical: compact ? 4 : 6,
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final maxWidth = constraints.maxWidth;
          final showDesignerInRow = showDesigner && maxWidth >= 260;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.song.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.left,
                      style: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: compact ? 13.5 : 14.5,
                      ),
                    ),
                  ),
                  if (showDesignerInRow) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: maxWidth * 0.28),
                      child: Text(
                        chart.designer,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          color: Colors.white54,
                          fontSize: compact ? 10.5 : 11.5,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 8),
                  ValueListenableBuilder<double>(
                    valueListenable: _controlPosition,
                    builder: (context, position, _) {
                      final bpm = chart.bpmAt(position);
                      final bpmLabel = (bpm - bpm.round()).abs() < 0.05
                          ? bpm.round().toString()
                          : bpm.toStringAsFixed(1);
                      final measure = math.max(
                        1,
                        (chart.beatAt(position) / 4).floor() + 1,
                      );
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF262838),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: Colors.white12),
                        ),
                        child: Text(
                          maxWidth >= 280
                              ? 'BPM $bpmLabel · 第 $measure 小节'
                              : 'BPM $bpmLabel',
                          style: const TextStyle(
                            color: Color(0xFFE2E8F0),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [ui.FontFeature.tabularFigures()],
                          ),
                        ),
                      );
                    },
                  ),
                ],
              ),
              if (availableInotes.length > 1) ...[
                SizedBox(height: compact ? 3 : 5),
                SizedBox(
                  width: double.infinity,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (var i = 0; i < availableInotes.length; i++) ...[
                          if (i > 0) const SizedBox(width: 6),
                          _summaryDifficultyPill(
                            label: _labelForInote(availableInotes[i]),
                            selected: chart.inoteNumber == availableInotes[i],
                            compact: compact,
                            onTap: () =>
                                unawaited(_selectInote(availableInotes[i])),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
              SizedBox(height: compact ? 3 : 5),
              ValueListenableBuilder<double>(
                valueListenable: _controlPosition,
                builder: (context, position, _) {
                  final completed = chart.completedNoteCountsAt(position);
                  final items = <Widget>[
                    _noteCountItem(
                      'TAP',
                      counts.tap,
                      completed.tap,
                      const Color(0xFFFF5B8D),
                      compact: compact,
                    ),
                    _noteCountItem(
                      'HOLD',
                      counts.hold,
                      completed.hold,
                      const Color(0xFFFFC857),
                      compact: compact,
                    ),
                    _noteCountItem(
                      'SLIDER',
                      counts.slide,
                      completed.slide,
                      const Color(0xFF5CA8FF),
                      compact: compact,
                    ),
                    _noteCountItem(
                      'TOUCH',
                      counts.touch,
                      completed.touch,
                      const Color(0xFF48DDE0),
                      compact: compact,
                    ),
                    _noteCountItem(
                      'BREAK 保护',
                      counts.breakProtected,
                      completed.breakProtected,
                      const Color(0xFFFFB15C),
                      compact: compact,
                    ),
                    _noteCountItem(
                      'BREAK',
                      counts.breakUnprotected,
                      completed.breakUnprotected,
                      const Color(0xFFFF8C00),
                      compact: compact,
                    ),
                  ];
                  final columns = maxWidth >= 290 ? 3 : 2;
                  const spacing = 8.0;
                  final itemWidth =
                      (maxWidth - spacing * (columns - 1)) / columns;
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
    );
  }

  Widget _summaryDifficultyPill({
    required String label,
    required bool selected,
    required bool compact,
    required VoidCallback onTap,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final bgColor = selected
        ? scheme.primary.withValues(alpha: 0.24)
        : const Color(0xFF222434);
    final borderColor = selected ? scheme.primary : Colors.white12;
    return Material(
      color: bgColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(7),
        side: BorderSide(color: borderColor),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 8 : 10,
            vertical: compact ? 2.5 : 3.5,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: compact ? 11 : 11.5,
              color: selected ? Colors.white : const Color(0xFFE2E8F0),
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _noteCountItem(
    String label,
    int total,
    int completed,
    Color color, {
    bool compact = false,
  }) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: compact ? 0.5 : 1),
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
          const SizedBox(width: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 42),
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
    bool compact = false,
    double timelineHeight = 64,
    bool generousSpacing = false,
  }) {
    final content = RepaintBoundary(
      child: Material(
        color: const Color(0xFF1C1D29),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            12,
            compact ? 4 : 8,
            12,
            compact ? 2 : 6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Stack(
                children: [
                  ChartPreviewTimeline(
                    chart: chart,
                    position: _controlPosition,
                    abLoop: _abLoop,
                    height: timelineHeight,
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
              if (_gifRange != null) ...[
                const SizedBox(height: 4),
                _buildGifExportPanel(chart),
              ],
              SizedBox(height: compact ? 3 : (generousSpacing ? 10 : 7)),
              _buildQuickActionStrip(
                alwaysShowSettings: alwaysShowSettings,
                compact: compact,
              ),
              SizedBox(height: compact ? 2 : (generousSpacing ? 10 : 7)),
              _buildTransportControls(
                alwaysShowSettings: alwaysShowSettings,
                compact: compact,
              ),
              SizedBox(height: compact ? 0 : (generousSpacing ? 8 : 5)),
              _buildControlStatus(
                chart,
                sidePanel: sidePanel,
                alwaysShowSettings: alwaysShowSettings,
                compact: compact,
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

  Widget _buildQuickActionStrip({
    required bool alwaysShowSettings,
    bool compact = false,
  }) {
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
    final pills = <Widget>[
      _quickPill(
        icon: Icons.speed_rounded,
        label: '${_speed.toStringAsFixed(2)}x',
        active: speedActive,
        compact: compact,
        tooltip: '点击切换常用倍速 ([ / ])',
        onTap: _cycleQuickSpeed,
        onLongPress: () => _openSettingsSheet(
          tabIndex: 0,
          alwaysShowSettings: alwaysShowSettings,
        ),
      ),
      _quickPill(
        icon: Icons.repeat_rounded,
        label: abLabel,
        active: _abLoop.hasStart,
        compact: compact,
        accentColor: abColor,
        tooltip: 'A-B 循环 (L)，长按清除',
        onTap: _toggleAbLoop,
        onLongPress: _abLoop.hasStart ? _clearAbLoop : null,
      ),
      _quickPill(
        icon: Icons.bolt_rounded,
        label: 'HS ${_hiSpeed.toStringAsFixed(2)}',
        active: false,
        compact: compact,
        tooltip: '流速设置 (↑ / ↓)',
        onTap: () => _openSettingsSheet(
          tabIndex: 0,
          alwaysShowSettings: alwaysShowSettings,
        ),
      ),
      _quickPill(
        icon: Icons.flip_rounded,
        label: _mirrorShortLabel(),
        active: mirrorActive,
        compact: compact,
        tooltip: '点击切换镜像模式',
        onTap: _cycleMirrorMode,
      ),
      _quickPill(
        icon: _answerEnabled
            ? Icons.volume_up_rounded
            : Icons.volume_off_rounded,
        label: '正解音',
        active: _answerEnabled,
        compact: compact,
        tooltip: '切换正解音 (M)，长按打开音频设置',
        onTap: () => unawaited(_setAnswerEnabled(!_answerEnabled)),
        onLongPress: () => _openSettingsSheet(
          tabIndex: 2,
          alwaysShowSettings: alwaysShowSettings,
        ),
      ),
      _quickPill(
        icon: _judgeEnabled
            ? Icons.graphic_eq_rounded
            : Icons.music_off_rounded,
        label: '击打音',
        active: _judgeEnabled,
        compact: compact,
        accentColor: const Color(0xFF38BDF8),
        tooltip: '切换击打音 (J)，长按打开音频设置',
        onTap: () => unawaited(_setJudgeEnabled(!_judgeEnabled)),
        onLongPress: () => _openSettingsSheet(
          tabIndex: 2,
          alwaysShowSettings: alwaysShowSettings,
        ),
      ),
    ];
    return SizedBox(
      height: compact ? 23 : 28,
      width: double.infinity,
      child: LayoutBuilder(
        builder: (context, constraints) {
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(minWidth: constraints.maxWidth),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (var i = 0; i < pills.length; i++) ...[
                    if (i > 0) const SizedBox(width: 4),
                    pills[i],
                  ],
                ],
              ),
            ),
          );
        },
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
    bool compact = false,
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
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 6 : 7,
              vertical: compact ? 2 : 3,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 13,
                  color: active ? highlight : fgColor,
                ),
                const SizedBox(width: 3),
                Text(
                  label,
                  style: TextStyle(
                    color: fgColor,
                    fontSize: 11,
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

  Widget _buildPlayButton({bool compact = false}) {
    final waiting = _playRequested && !_playing;
    final busy =
        _loading ||
        (!_audioReady && !_audioFailed) ||
        waiting ||
        (_showVideo && (_videoLoading || _videoBuffering));
    return IconButton.filled(
      onPressed: _loading ? null : _togglePlayback,
      icon: busy
          ? SizedBox.square(
              dimension: compact ? 18 : 22,
              child: CircularProgressIndicator(
                strokeWidth: 2.4,
                color: _loading
                    ? Colors.white
                    : Theme.of(context).colorScheme.onPrimary,
              ),
            )
          : Icon(_playing ? Icons.pause : Icons.play_arrow),
      tooltip: _loading
          ? null
          : waiting
          ? '正在缓冲，点击取消'
          : '播放/暂停 (Space)',
      iconSize: compact ? 21 : 26,
      padding: EdgeInsets.zero,
      constraints: BoxConstraints.tightFor(
        width: compact ? 34 : 46,
        height: compact ? 34 : 46,
      ),
    );
  }

  Widget _buildTransportControls({
    required bool alwaysShowSettings,
    bool compact = false,
  }) {
    final primaryButton = _buildPlayButton(compact: compact);
    final secondaryButtons = <Widget>[
      _controlButton(
        Icons.keyboard_double_arrow_left,
        '上一小节 (Shift+←)',
        () => _stepMeasure(-1),
        compact: compact,
      ),
      _controlButton(
        Icons.chevron_left,
        '上一拍 (←)',
        () => _stepPosition(-1),
        compact: compact,
      ),
      primaryButton,
      _controlButton(
        Icons.chevron_right,
        '下一拍 (→)',
        () => _stepPosition(1),
        compact: compact,
      ),
      _controlButton(
        Icons.keyboard_double_arrow_right,
        '下一小节 (Shift+→)',
        () => _stepMeasure(1),
        compact: compact,
      ),
    ];
    final auxiliaryButtons = <Widget>[
      _controlButton(
        Icons.refresh,
        _abLoop.isActive ? '回到 A 点 (R)' : '重播本小节 (R)',
        _restartCurrentMeasure,
        compact: compact,
      ),
      _controlButton(
        Icons.equalizer_rounded,
        '音频设置（音乐 / 正解音 / 击打音）',
        () => _openSettingsSheet(
          tabIndex: 2,
          alwaysShowSettings: alwaysShowSettings,
        ),
        compact: compact,
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        return Center(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: math.min(constraints.maxWidth, 340),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  ...secondaryButtons.take(2),
                  primaryButton,
                  ...secondaryButtons.skip(3),
                  ...auxiliaryButtons,
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildControlStatus(
    SimaiChart chart, {
    required bool sidePanel,
    required bool alwaysShowSettings,
    bool compact = false,
  }) {
    final time = ValueListenableBuilder<double>(
      valueListenable: _controlPosition,
      builder: (context, position, _) => Text(
        '${_formatTime(position)} / ${_formatTime(chart.duration)}',
        style: TextStyle(
          color: Colors.white70,
          fontSize: compact ? 11.5 : 12.5,
          fontFeatures: const [ui.FontFeature.tabularFigures()],
        ),
      ),
    );
    final compactIconConstraints = BoxConstraints.tightFor(
      width: compact ? 30 : 34,
      height: compact ? 24 : 30,
    );
    final actions = <Widget>[
      if (_audioFailed)
        const Tooltip(
          message: '音频不可用，当前仅播放谱面画面；音乐和正解音不会播放',
          child: Icon(Icons.music_off, color: Colors.white54),
        ),
      if (_audioReady && (_answerEnabled || _judgeEnabled) && !_answerReady)
        const Tooltip(
          message: '音效资源加载失败',
          child: Icon(Icons.volume_off, color: Colors.orangeAccent),
        ),
      if (!alwaysShowSettings)
        TextButton.icon(
          onPressed: () => _openSettingsSheet(alwaysShowSettings: false),
          style: TextButton.styleFrom(
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 6 : 8,
              vertical: 2,
            ),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          icon: Icon(Icons.tune, size: compact ? 15 : 17),
          label: Text(
            '设置',
            style: TextStyle(fontSize: compact ? 11.5 : 12.5),
          ),
        ),
      IconButton(
        tooltip: '复制当前时间点 URL',
        onPressed: _copyCurrentTimeUrl,
        icon: Icon(Icons.link, size: compact ? 17 : 19),
        color: Colors.white70,
        padding: EdgeInsets.zero,
        constraints: compactIconConstraints,
        visualDensity: VisualDensity.compact,
      ),
      IconButton(
        tooltip: '画面导出',
        onPressed: _showCaptureMenu,
        icon: Icon(Icons.camera_alt, size: compact ? 17 : 19),
        color: Colors.white70,
        padding: EdgeInsets.zero,
        constraints: compactIconConstraints,
        visualDensity: VisualDensity.compact,
      ),
      if (_fullscreen)
        IconButton(
          tooltip: '退出全屏 (Esc)',
          onPressed: _toggleFullscreen,
          icon: Icon(Icons.fullscreen_exit, size: compact ? 17 : 19),
          color: Colors.white70,
          padding: EdgeInsets.zero,
          constraints: compactIconConstraints,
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
    return SizedBox(
      width: double.infinity,
      child: Row(
        children: [
          time,
          const Spacer(),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Row(mainAxisSize: MainAxisSize.min, children: actions),
            ),
          ),
        ],
      ),
    );
  }

  Widget _controlButton(
    IconData icon,
    String tooltip,
    VoidCallback onPressed, {
    bool compact = false,
  }) {
    return Tooltip(
      message: tooltip,
      child: IconButton(
        onPressed: () => unawaited(Future<void>.sync(onPressed)),
        icon: Icon(icon, size: compact ? 18 : 20),
        color: Colors.white70,
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tightFor(
          width: compact ? 32 : 38,
          height: compact ? 30 : 38,
        ),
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
      touchSpeed: _touchSpeed,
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
      videoError: _videoError,
      videoServer: _videoServer,
      musicVolume: _musicVolume,
      answerEnabled: _answerEnabled,
      judgeEnabled: _judgeEnabled,
      soundVolume: _soundVolume,
      judgeVolume: _judgeVolume,
      musicOffsetMs: _musicOffsetMs,
      soundOffsetMs: _soundOffsetMs,
      judgeOffsetMs: _judgeOffsetMs,
      answerReady: _answerReady,
      answerSoundType: _answerSoundType,
      breakSoundType: _breakSoundType,
      exSoundType: _exSoundType,
      slideSoundType: _slideSoundType,
      sfxVolumes: _sfxVolumes,
      onHiSpeedChanged: (value) => _updateSetting(() => _hiSpeed = value),
      onTouchSpeedChanged: (value) => _updateSetting(() => _touchSpeed = value),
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
      onAnswerEnabledChanged: (value) => unawaited(_setAnswerEnabled(value)),
      onJudgeEnabledChanged: (value) => unawaited(_setJudgeEnabled(value)),
      onSoundVolumeChanged: (value) => unawaited(_setSoundVolume(value)),
      onJudgeVolumeChanged: (value) => unawaited(_setJudgeVolume(value)),
      onMusicOffsetChanged: (value) {
        _updateSetting(() => _musicOffsetMs = value);
        _scheduleOffsetUpdate();
      },
      onSoundOffsetChanged: (value) {
        _updateSetting(() => _soundOffsetMs = value);
        _scheduleOffsetUpdate();
      },
      onJudgeOffsetChanged: (value) {
        _updateSetting(() => _judgeOffsetMs = value);
        _scheduleOffsetUpdate();
      },
      onAnswerSoundTypeChanged: (value) =>
          unawaited(_setAnswerSoundType(value)),
      onBreakSoundTypeChanged: (value) => unawaited(_setBreakSoundType(value)),
      onExSoundTypeChanged: (value) => unawaited(_setExSoundType(value)),
      onSlideSoundTypeChanged: (value) => unawaited(_setSlideSoundType(value)),
      onSfxVolumesChanged: _setSfxVolumes,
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
    _audioController.setVolumes(
      music: _musicVolume,
      answer: _soundVolume,
      judge: _judgeVolume,
    );
    await _audioController.setOffsets(
      mapping: _timeMapping(chart),
      musicOffsetMs: _musicOffsetMs,
      answerOffsetMs: _soundOffsetMs,
      judgeOffsetMs: _judgeOffsetMs,
    );
    await _audioController.setAnswerEnabled(_answerEnabled);
    await _audioController.setJudgeEnabled(_judgeEnabled);
    await _audioController.setAnswerSoundType(_answerSoundType);
    await _audioController.setBreakSoundType(_breakSoundType);
    await _audioController.setExSoundType(_exSoundType);
    await _audioController.setSlideSoundType(_slideSoundType);
    await _audioController.setSfxVolumes(_sfxVolumes);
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
        judgeOffsetMs: _judgeOffsetMs,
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

  Future<void> _setJudgeEnabled(bool enabled) async {
    _updateSetting(() => _judgeEnabled = enabled);
    final generation = _transport.generation;
    await _transport.run(generation, (current) async {
      if (!mounted || !current()) return;
      await _audioController.setJudgeEnabled(enabled);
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
      // LXNS 宴会场谱面：1P 为 &inote_2=，2P 为 &inote_102=（不存在 inote_3）。
      final utage = <int>[];
      if (result.contains(2)) utage.add(2);
      if (RegExp(r'^\s*&inote_102=', multiLine: true).hasMatch(text)) {
        utage.add(102);
      }
      return utage;
    }
    return result;
  }

  String _labelForInote(int inote) {
    if (widget.song.category == '宴会场') return inote == 102 ? '2P' : '1P';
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
    _audioController.setVolumes(
      music: _musicVolume,
      answer: _soundVolume,
      judge: _judgeVolume,
    );
  }

  Future<void> _setSoundVolume(double value) async {
    _updateSetting(() => _soundVolume = value.clamp(0.0, 1.0).toDouble());
    _audioController.setVolumes(
      music: _musicVolume,
      answer: _soundVolume,
      judge: _judgeVolume,
    );
  }

  Future<void> _setJudgeVolume(double value) async {
    _updateSetting(() => _judgeVolume = value.clamp(0.0, 1.0).toDouble());
    _audioController.setVolumes(
      music: _musicVolume,
      answer: _soundVolume,
      judge: _judgeVolume,
    );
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

  void _setSfxVolumes(ChartSfxVolumes volumes) {
    if (volumes == _sfxVolumes) return;
    _updateSetting(() => _sfxVolumes = volumes);
    _sfxVolumeUpdateTimer?.cancel();
    _sfxVolumeUpdateTimer = Timer(const Duration(milliseconds: 60), () {
      if (!mounted) return;
      unawaited(_audioController.setSfxVolumes(_sfxVolumes));
    });
  }

  Future<void> _resetAudioSettings() async {
    _offsetUpdateTimer?.cancel();
    _sfxVolumeUpdateTimer?.cancel();
    _updateSetting(() {
      _musicVolume = 0.8;
      _soundVolume = 0.5;
      _judgeVolume = 0.5;
      _musicOffsetMs = 0;
      _soundOffsetMs = 0;
      _judgeOffsetMs = 0;
      _answerEnabled = false;
      _judgeEnabled = false;
      _answerSoundType = ChartPreviewAudioController.minAnswerSoundType;
      _breakSoundType = ChartPreviewAudioController.minBreakSoundType;
      _exSoundType = ChartPreviewAudioController.minExSoundType;
      _slideSoundType = ChartPreviewAudioController.minSlideSoundType;
      _sfxVolumes = const ChartSfxVolumes();
    });
    _audioController.setVolumes(
      music: _musicVolume,
      answer: _soundVolume,
      judge: _judgeVolume,
    );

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

