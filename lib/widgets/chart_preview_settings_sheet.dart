import 'dart:async';

import 'package:flutter/material.dart';
import 'package:maittx/services/maimai/chart_engine/chart_answer_event.dart';
import 'package:maittx/services/maimai/chart_engine/chart_answer_sounds.dart';
import 'package:maittx/services/maimai/chart_engine/chart_preview_audio_controller.dart';
import 'package:maittx/services/maimai/chart_engine/chart_sfx_track_renderer.dart';

/// 谱面预览设置面板状态快照与操作回调集合。
class ChartPreviewSettingsDelegate {
  final double hiSpeed;
  final double touchSpeed;
  final double speed;
  final bool alwaysKeepHiSpeed;
  final String mirrorMode;
  final String judgmentLineDesign;
  final bool showHitEffect;
  final bool slideRotation;
  final bool pinkSlideStart;
  final bool highlightExNotes;
  final bool normalColorBreakSlide;
  final bool ddrColorMode;
  final bool ddrColorExtended;
  final bool showFireworks;
  final int fpsLimit;
  final bool showFps;
  final bool showVideo;
  final bool showCover;
  final String? videoError;
  final String videoServer;
  final double musicVolume;
  final bool answerEnabled;
  final double soundVolume;
  final bool judgeEnabled;
  final double judgeVolume;
  final int musicOffsetMs;
  final int soundOffsetMs;
  final int judgeOffsetMs;
  final bool answerReady;
  final int answerSoundType;
  final int breakSoundType;
  final int exSoundType;
  final int slideSoundType;
  final ChartSfxVolumes sfxVolumes;

  final ValueChanged<double> onHiSpeedChanged;
  final ValueChanged<double> onTouchSpeedChanged;
  final ValueChanged<double> onSpeedChanged;
  final ValueChanged<bool> onAlwaysKeepHiSpeedChanged;
  final ValueChanged<String> onMirrorModeChanged;
  final ValueChanged<String> onJudgmentLineDesignChanged;
  final ValueChanged<bool> onShowHitEffectChanged;
  final ValueChanged<bool> onSlideRotationChanged;
  final ValueChanged<bool> onPinkSlideStartChanged;
  final ValueChanged<bool> onHighlightExNotesChanged;
  final ValueChanged<bool> onNormalColorBreakSlideChanged;
  final ValueChanged<bool> onDdrColorModeChanged;
  final ValueChanged<bool> onDdrColorExtendedChanged;
  final ValueChanged<bool> onShowFireworksChanged;
  final ValueChanged<int> onFpsLimitChanged;
  final ValueChanged<bool> onShowFpsChanged;
  final ValueChanged<String> onBackgroundModeChanged;
  final VoidCallback onEditVideoServer;
  final ValueChanged<double> onMusicVolumeChanged;
  final ValueChanged<bool> onAnswerEnabledChanged;
  final ValueChanged<double> onSoundVolumeChanged;
  final ValueChanged<bool> onJudgeEnabledChanged;
  final ValueChanged<double> onJudgeVolumeChanged;
  final ValueChanged<int> onMusicOffsetChanged;
  final ValueChanged<int> onSoundOffsetChanged;
  final ValueChanged<int> onJudgeOffsetChanged;
  final ValueChanged<int> onAnswerSoundTypeChanged;
  final ValueChanged<int> onBreakSoundTypeChanged;
  final ValueChanged<int> onExSoundTypeChanged;
  final ValueChanged<int> onSlideSoundTypeChanged;
  final ValueChanged<ChartSfxVolumes> onSfxVolumesChanged;
  final ValueChanged<ChartAnswerSound> onPlayAnswerPreview;
  final VoidCallback onResetAudioSettings;

  const ChartPreviewSettingsDelegate({
    required this.hiSpeed,
    required this.touchSpeed,
    required this.speed,
    required this.alwaysKeepHiSpeed,
    required this.mirrorMode,
    required this.judgmentLineDesign,
    required this.showHitEffect,
    required this.slideRotation,
    required this.pinkSlideStart,
    required this.highlightExNotes,
    required this.normalColorBreakSlide,
    required this.ddrColorMode,
    required this.ddrColorExtended,
    required this.showFireworks,
    required this.fpsLimit,
    required this.showFps,
    required this.showVideo,
    required this.showCover,
    required this.videoError,
    required this.videoServer,
    required this.musicVolume,
    required this.answerEnabled,
    required this.soundVolume,
    required this.judgeEnabled,
    required this.judgeVolume,
    required this.musicOffsetMs,
    required this.soundOffsetMs,
    required this.judgeOffsetMs,
    required this.answerReady,
    required this.answerSoundType,
    required this.breakSoundType,
    required this.exSoundType,
    required this.slideSoundType,
    required this.sfxVolumes,
    required this.onHiSpeedChanged,
    required this.onTouchSpeedChanged,
    required this.onSpeedChanged,
    required this.onAlwaysKeepHiSpeedChanged,
    required this.onMirrorModeChanged,
    required this.onJudgmentLineDesignChanged,
    required this.onShowHitEffectChanged,
    required this.onSlideRotationChanged,
    required this.onPinkSlideStartChanged,
    required this.onHighlightExNotesChanged,
    required this.onNormalColorBreakSlideChanged,
    required this.onDdrColorModeChanged,
    required this.onDdrColorExtendedChanged,
    required this.onShowFireworksChanged,
    required this.onFpsLimitChanged,
    required this.onShowFpsChanged,
    required this.onBackgroundModeChanged,
    required this.onEditVideoServer,
    required this.onMusicVolumeChanged,
    required this.onAnswerEnabledChanged,
    required this.onSoundVolumeChanged,
    required this.onJudgeEnabledChanged,
    required this.onJudgeVolumeChanged,
    required this.onMusicOffsetChanged,
    required this.onSoundOffsetChanged,
    required this.onJudgeOffsetChanged,
    required this.onAnswerSoundTypeChanged,
    required this.onBreakSoundTypeChanged,
    required this.onExSoundTypeChanged,
    required this.onSlideSoundTypeChanged,
    required this.onSfxVolumesChanged,
    required this.onPlayAnswerPreview,
    required this.onResetAudioSettings,
  });
}

/// 谱面预览专用深色主题（页面主体、底部抽屉、菜单与对话框共用，
/// 避免 showModalBottomSheet / showDialog 脱离局部 Theme 导致浅色黑字画在深底上）。
ThemeData buildChartPreviewDarkTheme(BuildContext context) {
  final seedColor = Theme.of(context).colorScheme.primary;
  final baseDark = ColorScheme.fromSeed(
    seedColor: seedColor,
    brightness: Brightness.dark,
    surface: const Color(0xFF1C1D29),
  );
  final darkScheme = baseDark.copyWith(
    surface: const Color(0xFF1C1D29),
    surfaceContainer: const Color(0xFF232536),
    surfaceContainerHigh: const Color(0xFF282B3E),
    onSurface: Colors.white,
    onSurfaceVariant: const Color(0xFFD5DCE6),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: darkScheme,
    scaffoldBackgroundColor: const Color(0xFF12131B),
    canvasColor: const Color(0xFF232536),
    dialogTheme: const DialogThemeData(
      backgroundColor: Color(0xFF1E2030),
      titleTextStyle: TextStyle(
        color: Colors.white,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
      contentTextStyle: TextStyle(color: Color(0xFFD5DCE6), fontSize: 14),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: Color(0xFF1C1D29),
      modalBackgroundColor: Color(0xFF1C1D29),
      surfaceTintColor: Colors.transparent,
    ),
    listTileTheme: const ListTileThemeData(
      textColor: Colors.white,
      iconColor: Color(0xFFE2E8F0),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(foregroundColor: const Color(0xFF93C5FD)),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: const Color(0xFFE2E8F0)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFF262838),
      hintStyle: const TextStyle(color: Colors.white38),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Colors.white24),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: Colors.white24),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: darkScheme.primary, width: 1.5),
      ),
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: darkScheme.primary,
      inactiveTrackColor: Colors.white24,
      thumbColor: Colors.white,
      overlayColor: darkScheme.primary.withValues(alpha: 0.2),
      valueIndicatorColor: darkScheme.primaryContainer,
      valueIndicatorTextStyle: const TextStyle(color: Colors.white),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return Colors.white;
        return const Color(0xFFCBD5E1);
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) return darkScheme.primary;
        return const Color(0xFF33374B);
      }),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.white24),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: const Color(0xFF262838),
      selectedColor: darkScheme.primaryContainer,
      secondarySelectedColor: darkScheme.primaryContainer,
      side: const BorderSide(color: Colors.white24),
      labelStyle: const TextStyle(
        color: Color(0xFFE2E8F0),
        fontSize: 12,
        fontWeight: FontWeight.w500,
      ),
      secondaryLabelStyle: const TextStyle(
        color: Colors.white,
        fontSize: 12,
        fontWeight: FontWeight.w600,
      ),
      checkmarkColor: Colors.white,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        visualDensity: VisualDensity.compact,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        side: const WidgetStatePropertyAll(BorderSide(color: Colors.white24)),
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return darkScheme.primaryContainer;
          }
          return const Color(0xFF262838);
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return Colors.white;
          }
          return const Color(0xFFE2E8F0);
        }),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
        ),
      ),
    ),
  );
}

/// 在手机竖屏或全屏下以半透明可拖拽抽屉打开设置面板，
/// 调整流速/镜像/皮肤时上方谱面保持实时可见。
Future<void> showChartPreviewSettingsSheet(
  BuildContext context, {
  required ThemeData theme,
  required Listenable revision,
  required ChartPreviewSettingsDelegate Function() delegateBuilder,
  required int initialTabIndex,
  required ValueChanged<int> onTabChanged,
}) {
  var currentTab = initialTabIndex;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    barrierColor: Colors.black26,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      return Theme(
        data: theme,
        child: StatefulBuilder(
          builder: (context, setSheetState) {
            return DraggableScrollableSheet(
              initialChildSize: 0.48,
              minChildSize: 0.28,
              maxChildSize: 0.80,
              expand: false,
              builder: (context, scrollController) {
                return Container(
                  decoration: BoxDecoration(
                    color: const Color(0xF5171924),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(20),
                    ),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Column(
                    children: [
                      const SizedBox(height: 8),
                      Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white24,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 8, 4),
                        child: Row(
                          children: [
                            const Text(
                              '谱面预览设置',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const Spacer(),
                            IconButton(
                              tooltip: '关闭设置',
                              visualDensity: VisualDensity.compact,
                              onPressed: () =>
                                  Navigator.of(sheetContext).pop(),
                              icon: const Icon(
                                Icons.close_rounded,
                                color: Colors.white70,
                                size: 20,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: ListenableBuilder(
                          listenable: revision,
                          builder: (context, _) {
                            return SingleChildScrollView(
                              controller: scrollController,
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                              child: ChartPreviewSettingsContent(
                                delegate: delegateBuilder(),
                                selectedTabIndex: currentTab,
                                showTopDivider: false,
                                onTabChanged: (tab) {
                                  currentTab = tab;
                                  onTabChanged(tab);
                                  setSheetState(() {});
                                },
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      );
    },
  );
}

/// 谱面预览三栏设置面板（桌面右侧常驻与移动端抽屉共用）。
class ChartPreviewSettingsContent extends StatelessWidget {
  final ChartPreviewSettingsDelegate delegate;
  final int selectedTabIndex;
  final ValueChanged<int> onTabChanged;
  final bool showTopDivider;

  const ChartPreviewSettingsContent({
    super.key,
    required this.delegate,
    required this.selectedTabIndex,
    required this.onTabChanged,
    this.showTopDivider = true,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showTopDivider) const Divider(color: Colors.white12, height: 12),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<int>(
            segments: const [
              ButtonSegment(value: 0, label: Text('速度与操作')),
              ButtonSegment(value: 1, label: Text('视觉与皮肤')),
              ButtonSegment(value: 2, label: Text('音频')),
            ],
            selected: {selectedTabIndex},
            showSelectedIcon: false,
            onSelectionChanged: (values) => onTabChanged(values.first),
          ),
        ),
        const SizedBox(height: 8),
        if (selectedTabIndex == 0) ..._buildSpeedSettings(),
        if (selectedTabIndex == 1) ..._buildVisualSettings(),
        if (selectedTabIndex == 2) ..._buildAudioSettings(),
      ],
    );
  }

  List<Widget> _buildSpeedSettings() {
    return [
      _sliderWithStepper(
        label: '流速 (Hi-Speed)',
        value: delegate.hiSpeed,
        min: 1.0,
        max: 10.0,
        divisions: 36,
        step: 0.25,
        valueLabel: delegate.hiSpeed.toStringAsFixed(2),
        onChanged: delegate.onHiSpeedChanged,
      ),
      _sliderWithStepper(
        label: 'Touch 流速',
        value: delegate.touchSpeed,
        min: 1.0,
        max: 10.0,
        divisions: 36,
        step: 0.25,
        valueLabel: delegate.touchSpeed.toStringAsFixed(2),
        onChanged: delegate.onTouchSpeedChanged,
      ),
      _sliderWithPresets(
        label: '播放倍速',
        value: delegate.speed,
        min: ChartPreviewAudioController.minPlaybackSpeed,
        max: ChartPreviewAudioController.maxPlaybackSpeed,
        divisions: 28,
        presets: const [0.25, 0.5, 0.75, 1.0, 1.25, 1.5],
        valueLabel: '${delegate.speed.toStringAsFixed(2)}x',
        onChanged: delegate.onSpeedChanged,
      ),
      SwitchListTile.adaptive(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: const Text('保持谱面流速', style: TextStyle(color: Colors.white)),
        value: delegate.alwaysKeepHiSpeed,
        onChanged: delegate.onAlwaysKeepHiSpeedChanged,
      ),
    ];
  }

  List<Widget> _buildVisualSettings() {
    return [
      _segmentedSetting(
        label: '镜像模式',
        value: delegate.mirrorMode,
        choices: const {
          'none': '无',
          'horizontal': '左右反',
          'vertical': '上下反',
          'rotate180': '全反',
        },
        onChanged: delegate.onMirrorModeChanged,
      ),
      _segmentedSetting(
        label: '判定线样式',
        value: delegate.judgmentLineDesign,
        choices: const {
          'blind': '无',
          'noLine': '判定点',
          'simple': '判定线',
          'sensor': '判定区',
        },
        onChanged: delegate.onJudgmentLineDesignChanged,
      ),
      _switchSetting(
        '显示判定点打击特效',
        delegate.showHitEffect,
        delegate.onShowHitEffectChanged,
      ),
      _switchSetting(
        '星星头旋转',
        delegate.slideRotation,
        delegate.onSlideRotationChanged,
      ),
      _switchSetting(
        '使用粉色星星头',
        delegate.pinkSlideStart,
        delegate.onPinkSlideStartChanged,
      ),
      _switchSetting(
        '高亮保护套',
        delegate.highlightExNotes,
        delegate.onHighlightExNotesChanged,
      ),
      _switchSetting(
        '使用标准颜色的绝赞星星',
        delegate.normalColorBreakSlide,
        delegate.onNormalColorBreakSlideChanged,
      ),
      _switchSetting(
        'DDR 配色',
        delegate.ddrColorMode,
        delegate.onDdrColorModeChanged,
      ),
      if (delegate.ddrColorMode)
        _switchSetting(
          '扩展 DDR 配色',
          delegate.ddrColorExtended,
          delegate.onDdrColorExtendedChanged,
        ),
      _switchSetting(
        '显示烟花特效',
        delegate.showFireworks,
        delegate.onShowFireworksChanged,
      ),
      _segmentedSetting(
        label: '帧数限制',
        value: delegate.fpsLimit.toString(),
        choices: const {'0': '无限制', '120': '120 FPS', '60': '60 FPS'},
        onChanged: (value) =>
            delegate.onFpsLimitChanged(int.tryParse(value) ?? 0),
      ),
      _switchSetting(
        '显示实时帧数（FPS）',
        delegate.showFps,
        delegate.onShowFpsChanged,
      ),
      const Divider(color: Colors.white12, height: 8),
      _segmentedSetting(
        label: '背景模式',
        value: delegate.showVideo
            ? 'video'
            : (delegate.showCover ? 'cover' : 'none'),
        choices: const {'cover': '封面', 'video': '视频', 'none': '纯黑'},
        onChanged: delegate.onBackgroundModeChanged,
      ),
      if (delegate.videoError != null)
        Text(
          delegate.videoError!,
          style: const TextStyle(color: Colors.orangeAccent, fontSize: 12),
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: delegate.onEditVideoServer,
          icon: const Icon(Icons.dns_outlined, size: 18),
          label: Text('视频服务器：${delegate.videoServer}'),
        ),
      ),
    ];
  }

  List<Widget> _buildAudioSettings() {
    return [
      _sliderSetting(
        label: '音乐音量',
        value: delegate.musicVolume,
        min: 0,
        max: 1,
        divisions: 20,
        valueLabel: '${(delegate.musicVolume * 100).round()}%',
        onChanged: delegate.onMusicVolumeChanged,
      ),
      const Divider(color: Colors.white12, height: 12),
      _switchSetting(
        '正解音（判定 / 滑条 / 触摸）',
        delegate.answerEnabled,
        delegate.onAnswerEnabledChanged,
      ),
      _sliderSetting(
        label: '正解音总音量',
        value: delegate.soundVolume,
        min: 0,
        max: 1,
        divisions: 20,
        valueLabel: '${(delegate.soundVolume * 100).round()}%',
        onChanged: delegate.onSoundVolumeChanged,
      ),
      _categoryVolumesSection(),
      if (ChartAnswerSounds.hasSelectableVariants) _answerSoundTypeSetting(),
      const Divider(color: Colors.white12, height: 12),
      _switchSetting(
        '击打音（节拍引导滴答）',
        delegate.judgeEnabled,
        delegate.onJudgeEnabledChanged,
      ),
      _sliderSetting(
        label: '击打音音量',
        value: delegate.judgeVolume,
        min: 0,
        max: 1,
        divisions: 20,
        valueLabel: '${(delegate.judgeVolume * 100).round()}%',
        onChanged: delegate.onJudgeVolumeChanged,
      ),
      const Divider(color: Colors.white12, height: 12),
      _sliderWithStepper(
        label: '音乐偏移',
        value: delegate.musicOffsetMs.toDouble(),
        min: -2000,
        max: 2000,
        divisions: 400,
        step: 10,
        valueLabel: '${delegate.musicOffsetMs}ms',
        onChanged: (value) => delegate.onMusicOffsetChanged(value.round()),
      ),
      _sliderWithStepper(
        label: '正解音偏移',
        value: delegate.soundOffsetMs.toDouble(),
        min: -200,
        max: 200,
        divisions: 80,
        step: 1,
        valueLabel: '${delegate.soundOffsetMs}ms',
        onChanged: (value) => delegate.onSoundOffsetChanged(value.round()),
      ),
      _sliderWithStepper(
        label: '击打音偏移',
        value: delegate.judgeOffsetMs.toDouble(),
        min: -200,
        max: 200,
        divisions: 80,
        step: 1,
        valueLabel: '${delegate.judgeOffsetMs}ms',
        onChanged: (value) => delegate.onJudgeOffsetChanged(value.round()),
      ),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: delegate.onResetAudioSettings,
          icon: const Icon(Icons.restore, size: 18),
          label: const Text('恢复音频默认设置'),
        ),
      ),
    ];
  }

  Widget _categoryVolumesSection() {
    final v = delegate.sfxVolumes;
    return Theme(
      data: ThemeData.dark().copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 6),
        title: const Text(
          '判定分类音量',
          style: TextStyle(color: Colors.white, fontSize: 14),
        ),
        iconColor: Colors.white70,
        collapsedIconColor: Colors.white54,
        children: [
          _sliderSetting(
            label: 'TAP / HOLD 音',
            value: v.tapHold,
            min: 0,
            max: 1,
            divisions: 20,
            valueLabel: '${(v.tapHold * 100).round()}%',
            onChanged: (next) =>
                delegate.onSfxVolumesChanged(v.copyWith(tapHold: next)),
          ),
          _sliderSetting(
            label: 'BREAK 判定音',
            value: v.breakSe,
            min: 0,
            max: 1,
            divisions: 20,
            valueLabel: '${(v.breakSe * 100).round()}%',
            onChanged: (next) =>
                delegate.onSfxVolumesChanged(v.copyWith(breakSe: next)),
          ),
          _sliderSetting(
            label: 'EX 判定音',
            value: v.ex,
            min: 0,
            max: 1,
            divisions: 20,
            valueLabel: '${(v.ex * 100).round()}%',
            onChanged: (next) =>
                delegate.onSfxVolumesChanged(v.copyWith(ex: next)),
          ),
          _sliderSetting(
            label: 'SLIDE 行进音',
            value: v.slide,
            min: 0,
            max: 1,
            divisions: 20,
            valueLabel: '${(v.slide * 100).round()}%',
            onChanged: (next) =>
                delegate.onSfxVolumesChanged(v.copyWith(slide: next)),
          ),
          _sliderSetting(
            label: 'BREAK SLIDE 音',
            value: v.breakSlide,
            min: 0,
            max: 1,
            divisions: 20,
            valueLabel: '${(v.breakSlide * 100).round()}%',
            onChanged: (next) =>
                delegate.onSfxVolumesChanged(v.copyWith(breakSlide: next)),
          ),
          _sliderSetting(
            label: 'TOUCH / 持续音',
            value: v.touch,
            min: 0,
            max: 1,
            divisions: 20,
            valueLabel: '${(v.touch * 100).round()}%',
            onChanged: (next) =>
                delegate.onSfxVolumesChanged(v.copyWith(touch: next)),
          ),
          _sliderSetting(
            label: '烟花特效音',
            value: v.touchHold,
            min: 0,
            max: 1,
            divisions: 20,
            valueLabel: '${(v.touchHold * 100).round()}%',
            onChanged: (next) =>
                delegate.onSfxVolumesChanged(v.copyWith(touchHold: next)),
          ),
          _sliderSetting(
            label: '击打引导音（Answer）',
            value: v.answer,
            min: 0,
            max: 1,
            divisions: 20,
            valueLabel: '${(v.answer * 100).round()}%',
            onChanged: (next) =>
                delegate.onSfxVolumesChanged(v.copyWith(answer: next)),
          ),
        ],
      ),
    );
  }

  Widget _answerSoundTypeSetting() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _soundGroup(
          label: '成功音（TAP/HOLD）',
          sound: ChartAnswerSound.tap,
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final sound in ChartAnswerSounds.tap)
                ChoiceChip(
                  label: Text(
                    '${sound.type} ${sound.name}',
                    style: TextStyle(
                      color: delegate.answerSoundType == sound.type
                          ? Colors.white
                          : const Color(0xFFE2E8F0),
                      fontSize: 12,
                      fontWeight: delegate.answerSoundType == sound.type
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                  selected: delegate.answerSoundType == sound.type,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) =>
                      delegate.onAnswerSoundTypeChanged(sound.type),
                ),
            ],
          ),
        ),
        _soundGroup(
          label: 'BREAK 判定音',
          sound: ChartAnswerSound.breakNote,
          child: _soundDropdown(
            items: ChartAnswerSounds.breaks,
            value: delegate.breakSoundType,
            onChanged: delegate.onBreakSoundTypeChanged,
          ),
        ),
        _soundGroup(
          label: 'EX 判定音',
          sound: ChartAnswerSound.ex,
          child: Wrap(
            spacing: 6,
            runSpacing: 4,
            children: [
              for (final sound in ChartAnswerSounds.ex)
                ChoiceChip(
                  label: Text(
                    '${sound.type} ${sound.name}',
                    style: TextStyle(
                      color: delegate.exSoundType == sound.type
                          ? Colors.white
                          : const Color(0xFFE2E8F0),
                      fontSize: 12,
                      fontWeight: delegate.exSoundType == sound.type
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                  selected: delegate.exSoundType == sound.type,
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  onSelected: (_) => delegate.onExSoundTypeChanged(sound.type),
                ),
            ],
          ),
        ),
        _soundGroup(
          label: 'SLIDE 行进音',
          sound: ChartAnswerSound.slide,
          child: _soundDropdown(
            items: ChartAnswerSounds.slide,
            value: delegate.slideSoundType,
            onChanged: delegate.onSlideSoundTypeChanged,
          ),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _soundDropdown({
    required List<ChartAnswerBreakSound> items,
    required int value,
    required ValueChanged<int> onChanged,
  }) {
    final safeValue = items.any((e) => e.type == value)
        ? value
        : items.first.type;
    return DropdownButtonFormField<int>(
      initialValue: safeValue,
      isDense: true,
      menuMaxHeight: 320,
      dropdownColor: const Color(0xFF232536),
      iconEnabledColor: Colors.white70,
      style: const TextStyle(color: Colors.white, fontSize: 13),
      decoration: const InputDecoration(
        isDense: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      ),
      items: [
        for (final sound in items)
          DropdownMenuItem(
            value: sound.type,
            child: Text(
              '${sound.type} ${sound.name}',
              style: const TextStyle(color: Colors.white, fontSize: 13),
            ),
          ),
      ],
      onChanged: (next) {
        if (next != null) onChanged(next);
      },
    );
  }

  Widget _soundGroup({
    required String label,
    required ChartAnswerSound sound,
    required Widget child,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(color: Colors.white70)),
            IconButton(
              tooltip: '试听',
              iconSize: 18,
              visualDensity: VisualDensity.compact,
              onPressed: delegate.answerReady
                  ? () => delegate.onPlayAnswerPreview(sound)
                  : null,
              icon: const Icon(Icons.play_circle_outline),
            ),
          ],
        ),
        child,
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _sliderWithStepper({
    required String label,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required double step,
    required String valueLabel,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(label, style: const TextStyle(color: Colors.white70)),
            ),
            IconButton(
              icon: const Icon(Icons.remove, size: 16),
              color: Colors.white70,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              onPressed: value <= min
                  ? null
                  : () => onChanged((value - step).clamp(min, max).toDouble()),
            ),
            Text(
              valueLabel,
              style: const TextStyle(
                color: Colors.white,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            IconButton(
              icon: const Icon(Icons.add, size: 16),
              color: Colors.white70,
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 28, height: 28),
              onPressed: value >= max
                  ? null
                  : () => onChanged((value + step).clamp(min, max).toDouble()),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max).toDouble(),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _sliderWithPresets({
    required String label,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required List<double> presets,
    required String valueLabel,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(color: Colors.white70)),
            Text(
              valueLabel,
              style: const TextStyle(
                color: Colors.white,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max).toDouble(),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (final preset in presets)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    label: Text(
                      '${preset}x',
                      style: TextStyle(
                        color: (value - preset).abs() < 0.01
                            ? Colors.white
                            : const Color(0xFFE2E8F0),
                        fontSize: 12,
                      ),
                    ),
                    selected: (value - preset).abs() < 0.01,
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    onSelected: (_) => onChanged(preset),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
      ],
    );
  }

  Widget _segmentedSetting({
    required String label,
    required String value,
    required Map<String, String> choices,
    required ValueChanged<String> onChanged,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: Colors.white70)),
          const SizedBox(height: 6),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<String>(
              segments: choices.entries
                  .map(
                    (entry) =>
                        ButtonSegment(value: entry.key, label: Text(entry.value)),
                  )
                  .toList(),
              selected: {value},
              showSelectedIcon: false,
              onSelectionChanged: (values) => onChanged(values.first),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sliderSetting({
    required String label,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required String valueLabel,
    required ValueChanged<double> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(color: Colors.white70)),
            Text(
              valueLabel,
              style: const TextStyle(
                color: Colors.white,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max).toDouble(),
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _switchSetting(
    String label,
    bool value,
    ValueChanged<bool> onChanged,
  ) {
    return SwitchListTile.adaptive(
      dense: true,
      contentPadding: EdgeInsets.zero,
      title: Text(label, style: const TextStyle(color: Colors.white)),
      value: value,
      onChanged: onChanged,
    );
  }
}
