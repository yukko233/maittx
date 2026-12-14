/// Built-in open-source judgement-sound catalog used by chart preview.
///
/// Audio clips are sourced from TeamMajdata/MajdataPlay (GPL-3.0):
/// - `answer.wav` (`answer.wav`)
/// - `tap01.wav` (`tap_perfect.wav`)
/// - `break/break_000001.wav` (`break.wav`)
/// - `ex/extap_000001.wav` (`tap_ex.wav`)
/// - `slide/slide_000001.wav` (`slide.wav`)
/// - `breakslide.wav` (`break_slide.wav`)
class ChartAnswerTapSound {
  const ChartAnswerTapSound(this.type, this.name, this.asset);

  final int type;
  final String name;
  final String asset;
}

class ChartAnswerBreakSound {
  const ChartAnswerBreakSound(this.type, this.name, this.asset);

  final int type;
  final String name;
  final String asset;
}

class ChartAnswerExSound {
  const ChartAnswerExSound(this.type, this.name, this.asset);

  final int type;
  final String name;
  final String asset;
}

class ChartAnswerSounds {
  const ChartAnswerSounds._();

  /// TAP / HOLD 成功音（MajdataPlay `tap_perfect.wav`）。
  static const List<ChartAnswerTapSound> tap = [
    ChartAnswerTapSound(1, '默认', 'assets/chart/answer/tap01.wav'),
  ];

  /// BREAK 判定音（MajdataPlay `break.wav`）。
  static const List<ChartAnswerBreakSound> breaks = [
    ChartAnswerBreakSound(1, '默认', 'assets/chart/answer/break/break_000001.wav'),
  ];

  /// EX 判定音（MajdataPlay `tap_ex.wav`）。
  static const List<ChartAnswerExSound> ex = [
    ChartAnswerExSound(1, '默认', 'assets/chart/answer/ex/extap_000001.wav'),
  ];

  /// SLIDE 行进音（MajdataPlay `slide.wav`）。
  static const List<ChartAnswerBreakSound> slide = [
    ChartAnswerBreakSound(1, '默认', 'assets/chart/answer/slide/slide_000001.wav'),
  ];

  /// BREAK SLIDE 行进音（MajdataPlay `break_slide.wav`）。
  static const String breakSlideAsset = 'assets/chart/answer/breakslide.wav';

  /// 正解音引导滴答（MajdataPlay `answer.wav`）。
  static const String answerTickAsset = 'assets/chart/answer/answer.wav';

  /// 当前构建是否包含多套可选判定音效。
  static bool get hasSelectableVariants =>
      tap.length > 1 ||
      breaks.length > 1 ||
      ex.length > 1 ||
      slide.length > 1;
}
