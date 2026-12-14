import 'dart:convert';

/// 单行歌词数据。
class LyricLine {
  final Duration? timestamp;
  final String text;
  final String? translation;

  const LyricLine({
    this.timestamp,
    required this.text,
    this.translation,
  });

  LyricLine copyWith({
    Duration? timestamp,
    String? text,
    String? translation,
  }) {
    return LyricLine(
      timestamp: timestamp ?? this.timestamp,
      text: text ?? this.text,
      translation: translation ?? this.translation,
    );
  }
}

/// 分段锚点：专治舞萌 Game Size 非线性跳剪。
/// 从 `lineIndex` 开始的歌词段将应用 `offsetMs`（叠加在全局偏移之上）。
class LyricSegmentAnchor {
  final int lineIndex;
  final int offsetMs;

  const LyricSegmentAnchor({
    required this.lineIndex,
    required this.offsetMs,
  });

  Map<String, dynamic> toJson() => {
    'lineIndex': lineIndex,
    'offsetMs': offsetMs,
  };

  factory LyricSegmentAnchor.fromJson(Map<String, dynamic> json) {
    return LyricSegmentAnchor(
      lineIndex: (json['lineIndex'] as num?)?.toInt() ?? 0,
      offsetMs: (json['offsetMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// 当前歌词与音频时间轴的同步评估状态。
enum LyricsTimingStatus {
  synced,
  likelyCutMismatch,
  plainText,
  instrumental,
}

/// 在线搜索得到的候选歌词版本（供用户查看时长并手动切换）。
class LyricsCandidate {
  final String id;
  final String title;
  final String artist;
  final String album;
  final Duration? duration;
  final String source;
  final String sourceLabel;
  final bool isInstrumental;
  final bool hasTranslation;
  final String? syncedLrc;
  final String? translatedLrc;
  final String? plainLyrics;
  final double score;

  const LyricsCandidate({
    required this.id,
    required this.title,
    required this.artist,
    this.album = '',
    this.duration,
    required this.source,
    required this.sourceLabel,
    this.isInstrumental = false,
    this.hasTranslation = false,
    this.syncedLrc,
    this.translatedLrc,
    this.plainLyrics,
    this.score = 0.0,
  });

  bool get hasSyncedLyrics =>
      syncedLrc != null && syncedLrc!.trim().isNotEmpty;
}

/// 某首歌最终装配好的歌词文档（含用户校准状态与持久化能力）。
class LyricsDocument {
  final String songKey;
  final String source;
  final String sourceTitle;
  final String sourceArtist;
  final Duration? sourceDuration;
  final String? rawLrc;
  final String? translatedLrc;
  final String? plainLyrics;
  final List<LyricLine> lines;
  final bool isInstrumental;
  final bool isSynced;
  final int globalOffsetMs;
  final List<LyricSegmentAnchor> anchors;
  final bool freeScrollPreferred;

  const LyricsDocument({
    required this.songKey,
    required this.source,
    this.sourceTitle = '',
    this.sourceArtist = '',
    this.sourceDuration,
    this.rawLrc,
    this.translatedLrc,
    this.plainLyrics,
    required this.lines,
    this.isInstrumental = false,
    this.isSynced = false,
    this.globalOffsetMs = 0,
    this.anchors = const [],
    this.freeScrollPreferred = false,
  });

  bool get hasLyrics => lines.isNotEmpty;
  bool get hasTranslation =>
      lines.any((line) => line.translation != null && line.translation!.trim().isNotEmpty);
  bool get hasCustomCalibration => globalOffsetMs != 0 || anchors.isNotEmpty;

  /// 计算指定行在叠加全局偏移与对应分段锚点后的有效播放时间戳。
  Duration? effectiveTimestampFor(int index) {
    if (index < 0 || index >= lines.length) return null;
    final original = lines[index].timestamp;
    if (original == null) return null;

    int segmentOffset = 0;
    for (final anchor in anchors) {
      if (anchor.lineIndex <= index) {
        segmentOffset = anchor.offsetMs;
      } else {
        break;
      }
    }

    final ms = original.inMilliseconds + globalOffsetMs + segmentOffset;
    return Duration(milliseconds: ms < 0 ? 0 : ms);
  }

  /// 评估当前歌词是否与实际播放时长存在舞萌剪裁错位。
  LyricsTimingStatus evaluateTimingStatus(Duration? trackDuration) {
    if (isInstrumental) return LyricsTimingStatus.instrumental;
    if (!isSynced) return LyricsTimingStatus.plainText;
    if (hasCustomCalibration) return LyricsTimingStatus.synced;

    Duration? refDuration = sourceDuration;
    if (refDuration == null || refDuration <= Duration.zero) {
      for (int i = lines.length - 1; i >= 0; i--) {
        if (lines[i].timestamp != null) {
          refDuration = lines[i].timestamp;
          break;
        }
      }
    }

    if (trackDuration != null &&
        trackDuration.inSeconds > 20 &&
        refDuration != null &&
        refDuration.inSeconds > trackDuration.inSeconds + 15) {
      return LyricsTimingStatus.likelyCutMismatch;
    }

    return LyricsTimingStatus.synced;
  }

  /// 根据当前播放位置返回当前高亮行索引（支持非线性跳剪分段锚点自动跳过被剪段）。
  int activeLineIndexAt(Duration position) {
    if (!isSynced || lines.isEmpty) return -1;

    // 确定当前播放时刻所属的活跃分段区间 [segStart, segEnd)
    int segStart = 0;
    int segEnd = lines.length;

    if (anchors.isNotEmpty) {
      // 按锚点起始行升序检查：一旦音频进度达到某个锚点行的有效时间，即切入该锚点所在分段，
      // 自动跨过中间被舞萌 Game Size 剪掉的段落（即使被剪段原始时间戳有重叠）。
      int activeAnchorIdx = -1;
      for (int i = 0; i < anchors.length; i++) {
        final anchorLine = anchors[i].lineIndex;
        if (anchorLine < 0 || anchorLine >= lines.length) continue;
        final anchorTime = effectiveTimestampFor(anchorLine);
        if (anchorTime != null && position >= anchorTime) {
          activeAnchorIdx = i;
        }
      }

      if (activeAnchorIdx >= 0) {
        segStart = anchors[activeAnchorIdx].lineIndex.clamp(0, lines.length);
        segEnd = activeAnchorIdx + 1 < anchors.length
            ? anchors[activeAnchorIdx + 1].lineIndex.clamp(segStart, lines.length)
            : lines.length;
      } else {
        segStart = 0;
        segEnd = anchors.first.lineIndex.clamp(0, lines.length);
      }
    }

    int active = -1;
    for (int i = segStart; i < segEnd; i++) {
      final ts = effectiveTimestampFor(i);
      if (ts == null) continue;
      if (ts <= position) {
        active = i;
      } else {
        break;
      }
    }
    return active;
  }

  /// 在指定行设置分段锚点，使该行及之后段落立即对齐到 `targetAudioPosition`。
  LyricsDocument withSegmentAnchorAt({
    required int lineIndex,
    required Duration targetAudioPosition,
  }) {
    if (lineIndex < 0 || lineIndex >= lines.length) return this;
    final original = lines[lineIndex].timestamp;
    if (original == null) return this;

    final neededOffset =
        targetAudioPosition.inMilliseconds -
        original.inMilliseconds -
        globalOffsetMs;

    final updated = anchors
        .where((item) => item.lineIndex != lineIndex)
        .toList()
      ..add(LyricSegmentAnchor(lineIndex: lineIndex, offsetMs: neededOffset))
      ..sort((a, b) => a.lineIndex.compareTo(b.lineIndex));

    return copyWith(
      anchors: updated,
      freeScrollPreferred: false,
    );
  }

  /// 导出已应用偏移与分段锚点的标准 `.lrc` 文本。
  String exportSyncedLrc({bool includeTranslation = true}) {
    if (lines.isEmpty) return '';
    final buffer = StringBuffer();
    if (sourceTitle.isNotEmpty) {
      buffer.writeln('[ti:$sourceTitle]');
    }
    if (sourceArtist.isNotEmpty) {
      buffer.writeln('[ar:$sourceArtist]');
    }

    // 计算被后续锚点时间覆盖的废弃行（跳剪丢弃段），导出时自动剔除
    final List<int> keptIndices = <int>[];
    if (anchors.isEmpty) {
      for (int i = 0; i < lines.length; i++) {
        keptIndices.add(i);
      }
    } else {
      // 逐段保留严格早于下一段锚点起始时刻的行
      final boundaries = <int>[0, for (final a in anchors) a.lineIndex, lines.length];
      for (int s = 0; s < boundaries.length - 1; s++) {
        final start = boundaries[s].clamp(0, lines.length);
        final end = boundaries[s + 1].clamp(start, lines.length);
        final Duration? nextAnchorStart = s + 1 < boundaries.length - 1
            ? effectiveTimestampFor(boundaries[s + 1])
            : null;
        for (int i = start; i < end; i++) {
          final ts = effectiveTimestampFor(i);
          if (nextAnchorStart != null && ts != null && ts >= nextAnchorStart) {
            continue;
          }
          keptIndices.add(i);
        }
      }
    }

    for (final index in keptIndices) {
      final line = lines[index];
      final ts = effectiveTimestampFor(index);
      final tag = ts != null ? _formatLrcTag(ts) : '';
      buffer.writeln('$tag${line.text}');
      if (includeTranslation &&
          line.translation != null &&
          line.translation!.trim().isNotEmpty) {
        buffer.writeln('$tag${line.translation!.trim()}');
      }
    }
    return buffer.toString().trimRight();
  }

  static String _formatLrcTag(Duration d) {
    final totalMs = d.inMilliseconds.clamp(0, 35999999);
    final minutes = totalMs ~/ 60000;
    final seconds = (totalMs % 60000) ~/ 1000;
    final centiseconds = (totalMs % 1000) ~/ 10;
    return '[${minutes.toString().padLeft(2, '0')}:'
        '${seconds.toString().padLeft(2, '0')}.'
        '${centiseconds.toString().padLeft(2, '0')}]';
  }

  LyricsDocument copyWith({
    String? songKey,
    String? source,
    String? sourceTitle,
    String? sourceArtist,
    Duration? sourceDuration,
    String? rawLrc,
    String? translatedLrc,
    String? plainLyrics,
    List<LyricLine>? lines,
    bool? isInstrumental,
    bool? isSynced,
    int? globalOffsetMs,
    List<LyricSegmentAnchor>? anchors,
    bool? freeScrollPreferred,
  }) {
    return LyricsDocument(
      songKey: songKey ?? this.songKey,
      source: source ?? this.source,
      sourceTitle: sourceTitle ?? this.sourceTitle,
      sourceArtist: sourceArtist ?? this.sourceArtist,
      sourceDuration: sourceDuration ?? this.sourceDuration,
      rawLrc: rawLrc ?? this.rawLrc,
      translatedLrc: translatedLrc ?? this.translatedLrc,
      plainLyrics: plainLyrics ?? this.plainLyrics,
      lines: lines ?? this.lines,
      isInstrumental: isInstrumental ?? this.isInstrumental,
      isSynced: isSynced ?? this.isSynced,
      globalOffsetMs: globalOffsetMs ?? this.globalOffsetMs,
      anchors: anchors ?? this.anchors,
      freeScrollPreferred: freeScrollPreferred ?? this.freeScrollPreferred,
    );
  }

  Map<String, dynamic> toJson() => {
    'songKey': songKey,
    'source': source,
    'sourceTitle': sourceTitle,
    'sourceArtist': sourceArtist,
    'sourceDurationMs': sourceDuration?.inMilliseconds,
    'rawLrc': rawLrc,
    'translatedLrc': translatedLrc,
    'plainLyrics': plainLyrics,
    'isInstrumental': isInstrumental,
    'globalOffsetMs': globalOffsetMs,
    'anchors': anchors.map((e) => e.toJson()).toList(),
    'freeScrollPreferred': freeScrollPreferred,
  };

  String toJsonString() => jsonEncode(toJson());

  factory LyricsDocument.fromJson(Map<String, dynamic> json) {
    final songKey = json['songKey']?.toString() ?? '';
    final source = json['source']?.toString() ?? '本地缓存';
    final sourceTitle = json['sourceTitle']?.toString() ?? '';
    final sourceArtist = json['sourceArtist']?.toString() ?? '';
    final durationMs = (json['sourceDurationMs'] as num?)?.toInt();
    final rawLrc = json['rawLrc']?.toString();
    final translatedLrc = json['translatedLrc']?.toString();
    final plainLyrics = json['plainLyrics']?.toString();
    final isInstrumental = json['isInstrumental'] == true;
    final globalOffsetMs = (json['globalOffsetMs'] as num?)?.toInt() ?? 0;
    final freeScrollPreferred = json['freeScrollPreferred'] == true;
    final rawAnchors = json['anchors'] as List<dynamic>? ?? const [];
    final anchors = rawAnchors
        .whereType<Map<String, dynamic>>()
        .map(LyricSegmentAnchor.fromJson)
        .toList()
      ..sort((a, b) => a.lineIndex.compareTo(b.lineIndex));

    return LrcParser.buildDocument(
      songKey: songKey,
      source: source,
      sourceTitle: sourceTitle,
      sourceArtist: sourceArtist,
      sourceDuration: durationMs != null
          ? Duration(milliseconds: durationMs)
          : null,
      rawLrc: rawLrc,
      translatedLrc: translatedLrc,
      plainLyrics: plainLyrics,
      isInstrumental: isInstrumental,
      globalOffsetMs: globalOffsetMs,
      anchors: anchors,
      freeScrollPreferred: freeScrollPreferred,
    );
  }
}

/// 标准 LRC 解析器（支持多时间戳行、双语翻译合并、纯音乐自动识别）。
class LrcParser {
  static final RegExp _timeTagRegex = RegExp(
    r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]',
  );
  static final RegExp _offsetTagRegex = RegExp(
    r'\[offset:\s*([+-]?\d+)\s*\]',
    caseSensitive: false,
  );
  static final RegExp _instrumentalHintRegex = RegExp(
    r'^(?:纯音乐[，,\s]*请欣赏|pure\s*music|instrumental|无歌词)$',
    caseSensitive: false,
  );
  static final RegExp _creditMetadataLineRegex = RegExp(
    r'^(?:作[词詞]|作[曲]|编[曲]|編[曲]|词|詞|曲|制作人|製作人|监制|監製|统筹|統籌|'
    r'混音|母带|母帶|录音|錄音|和声|和聲|和音|吉他|贝斯|貝斯|鼓|键盘|鍵盤|钢琴|鋼琴|弦乐|弦樂|'
    r'演唱|原唱|翻唱|歌手|主唱|出品|发行|發行|翻译|翻譯|译者|譯者|校对|校對|后期|後期|'
    r'OP|SP|Lyrics?|Lyricist|Composer|Arranger|Arranged\s*by|Composed\s*by|'
    r'Written\s*by|Produced\s*by|Producer|Vocal|Mix|Mastering|Translated\s*by)'
    r'\s*[:：/／]',
    caseSensitive: false,
  );

  static bool _isCreditMetadataLine(String text) {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    return _creditMetadataLineRegex.hasMatch(trimmed);
  }

  static LyricsDocument buildDocument({
    required String songKey,
    required String source,
    String sourceTitle = '',
    String sourceArtist = '',
    Duration? sourceDuration,
    String? rawLrc,
    String? translatedLrc,
    String? plainLyrics,
    bool isInstrumental = false,
    int globalOffsetMs = 0,
    List<LyricSegmentAnchor> anchors = const [],
    bool freeScrollPreferred = false,
  }) {
    if (isInstrumental) {
      return LyricsDocument(
        songKey: songKey,
        source: source,
        sourceTitle: sourceTitle,
        sourceArtist: sourceArtist,
        sourceDuration: sourceDuration,
        rawLrc: rawLrc,
        translatedLrc: translatedLrc,
        plainLyrics: plainLyrics,
        lines: const [],
        isInstrumental: true,
        isSynced: false,
        globalOffsetMs: globalOffsetMs,
        anchors: anchors,
        freeScrollPreferred: freeScrollPreferred,
      );
    }

    var parsedOffset = 0;
    List<LyricLine> lines = const [];
    bool synced = false;

    if (rawLrc != null && rawLrc.trim().isNotEmpty) {
      final parsed = parseLrcWithMetadata(rawLrc);
      parsedOffset = parsed.lrcOffsetMs;
      lines = parsed.lines;
      synced = parsed.isSynced;

      if (synced && translatedLrc != null && translatedLrc.trim().isNotEmpty) {
        final transParsed = parseLrcWithMetadata(
          translatedLrc,
          consolidateSameTimestamp: false,
        );
        if (transParsed.lines.isNotEmpty) {
          lines = mergeTranslations(lines, transParsed.lines);
        }
      }
    }

    if (lines.isEmpty && plainLyrics != null && plainLyrics.trim().isNotEmpty) {
      lines = _parsePlainText(plainLyrics);
      synced = false;
    }

    // 识别网易云等来源常见的单行“纯音乐，请欣赏”
    final detectedInstrumental =
        lines.length == 1 && _instrumentalHintRegex.hasMatch(lines.first.text.trim());

    if (detectedInstrumental) {
      return LyricsDocument(
        songKey: songKey,
        source: source,
        sourceTitle: sourceTitle,
        sourceArtist: sourceArtist,
        sourceDuration: sourceDuration,
        rawLrc: rawLrc,
        translatedLrc: translatedLrc,
        plainLyrics: plainLyrics,
        lines: const [],
        isInstrumental: true,
        isSynced: false,
        globalOffsetMs: globalOffsetMs,
        anchors: anchors,
        freeScrollPreferred: freeScrollPreferred,
      );
    }

    // 如果 LRC 本身带 [offset:xxx] 且用户没有额外设置全局偏移，自动纳入初始偏移
    final effectiveGlobalOffset =
        globalOffsetMs != 0 ? globalOffsetMs : parsedOffset;

    return LyricsDocument(
      songKey: songKey,
      source: source,
      sourceTitle: sourceTitle,
      sourceArtist: sourceArtist,
      sourceDuration: sourceDuration,
      rawLrc: rawLrc,
      translatedLrc: translatedLrc,
      plainLyrics: plainLyrics,
      lines: lines,
      isInstrumental: false,
      isSynced: synced,
      globalOffsetMs: effectiveGlobalOffset,
      anchors: anchors,
      freeScrollPreferred: freeScrollPreferred,
    );
  }

  static ({List<LyricLine> lines, bool isSynced, int lrcOffsetMs})
  parseLrcWithMetadata(
    String input, {
    bool consolidateSameTimestamp = true,
  }) {
    int lrcOffsetMs = 0;
    final List<LyricLine> timedLines = <LyricLine>[];
    final List<LyricLine> plainFallback = <LyricLine>[];

    final rawLines = const LineSplitter().convert(input);
    for (final rawLine in rawLines) {
      final trimmed = rawLine.trim();
      if (trimmed.isEmpty) continue;

      final offsetMatch = _offsetTagRegex.firstMatch(trimmed);
      if (offsetMatch != null) {
        lrcOffsetMs = int.tryParse(offsetMatch.group(1) ?? '') ?? 0;
        continue;
      }

      final matches = _timeTagRegex.allMatches(trimmed).toList();
      if (matches.isEmpty) {
        // 忽略 [ti:] / [ar:] / [al:] / [by:] 等纯标签行
        if (RegExp(r'^\[[a-zA-Z]+:.*\]$').hasMatch(trimmed)) {
          continue;
        }
        plainFallback.add(LyricLine(text: trimmed));
        continue;
      }

      final text = trimmed.replaceAll(_timeTagRegex, '').trim();
      if (text.isEmpty) continue;

      for (final match in matches) {
        final minutes = int.tryParse(match.group(1) ?? '0') ?? 0;
        final seconds = int.tryParse(match.group(2) ?? '0') ?? 0;
        final fracRaw = match.group(3);
        int millis = 0;
        if (fracRaw != null) {
          if (fracRaw.length == 1) {
            millis = (int.tryParse(fracRaw) ?? 0) * 100;
          } else if (fracRaw.length == 2) {
            millis = (int.tryParse(fracRaw) ?? 0) * 10;
          } else {
            millis = int.tryParse(fracRaw.substring(0, 3)) ?? 0;
          }
        }
        timedLines.add(
          LyricLine(
            timestamp: Duration(
              minutes: minutes,
              seconds: seconds,
              milliseconds: millis,
            ),
            text: text,
          ),
        );
      }
    }

    if (timedLines.isNotEmpty) {
      timedLines.sort((a, b) => a.timestamp!.compareTo(b.timestamp!));
      if (!consolidateSameTimestamp) {
        return (lines: timedLines, isSynced: true, lrcOffsetMs: lrcOffsetMs);
      }
      // 合并相同时间戳的双语交错 LRC（常见于导入的合并双语 LRC）
      final List<LyricLine> consolidated = <LyricLine>[];
      for (final line in timedLines) {
        if (consolidated.isNotEmpty &&
            consolidated.last.timestamp == line.timestamp &&
            consolidated.last.translation == null &&
            consolidated.last.text != line.text) {
          consolidated[consolidated.length - 1] = consolidated.last.copyWith(
            translation: line.text,
          );
        } else {
          consolidated.add(line);
        }
      }
      return (lines: consolidated, isSynced: true, lrcOffsetMs: lrcOffsetMs);
    }

    return (lines: plainFallback, isSynced: false, lrcOffsetMs: 0);
  }

  /// 按全局最近时间差（±350ms）将翻译 LRC 合并到原文行：
  /// 1. 优先匹配精确/近精确时间戳（≤10ms），彻底避免首行前的「作词/作曲/编曲」等
  ///    制作信息行因时间戳距离首句较近（如 322ms）而抢占第一句真实歌词的翻译；
  /// 2. 其余候选按全局时间差从小到大分配，并阻止制作信息行在非精确匹配时抢占普通歌词翻译。
  static List<LyricLine> mergeTranslations(
    List<LyricLine> primary,
    List<LyricLine> translations,
  ) {
    if (primary.isEmpty || translations.isEmpty) return primary;

    final result = List<LyricLine>.from(primary);
    final primaryMatched = List<bool>.filled(result.length, false);
    final transUsed = List<bool>.filled(translations.length, false);
    final primaryIsCredit = [
      for (final line in result) _isCreditMetadataLine(line.text),
    ];
    final transIsCredit = [
      for (final line in translations) _isCreditMetadataLine(line.text),
    ];

    void applyCandidatePairs(
      List<({int pIdx, int tIdx, int diff, int creditMismatch})> pairs,
    ) {
      pairs.sort((a, b) {
        final byCredit = a.creditMismatch.compareTo(b.creditMismatch);
        if (byCredit != 0) return byCredit;
        final byDiff = a.diff.compareTo(b.diff);
        if (byDiff != 0) return byDiff;
        final byPrimary = a.pIdx.compareTo(b.pIdx);
        if (byPrimary != 0) return byPrimary;
        return a.tIdx.compareTo(b.tIdx);
      });

      for (final pair in pairs) {
        if (primaryMatched[pair.pIdx] || transUsed[pair.tIdx]) continue;
        final transText = translations[pair.tIdx].text.trim();
        if (transText.isEmpty || transText == result[pair.pIdx].text.trim()) {
          continue;
        }
        primaryMatched[pair.pIdx] = true;
        transUsed[pair.tIdx] = true;
        result[pair.pIdx] = result[pair.pIdx].copyWith(translation: transText);
      }
    }

    // Pass 1: 精确 / 近精确时间戳优先（≤10ms）
    final exactPairs =
        <({int pIdx, int tIdx, int diff, int creditMismatch})>[];
    for (int i = 0; i < result.length; i++) {
      final pTime = result[i].timestamp;
      if (pTime == null) continue;
      for (int j = 0; j < translations.length; j++) {
        final tTime = translations[j].timestamp;
        if (tTime == null) continue;
        final diff = (pTime.inMilliseconds - tTime.inMilliseconds).abs();
        if (diff <= 10) {
          exactPairs.add((
            pIdx: i,
            tIdx: j,
            diff: diff,
            creditMismatch: primaryIsCredit[i] == transIsCredit[j] ? 0 : 1,
          ));
        }
      }
    }
    applyCandidatePairs(exactPairs);

    // Pass 2: 容差内（≤350ms）全局最小时间差匹配，禁止制作信息行抢占正文翻译
    final fuzzyPairs =
        <({int pIdx, int tIdx, int diff, int creditMismatch})>[];
    for (int i = 0; i < result.length; i++) {
      if (primaryMatched[i]) continue;
      final pTime = result[i].timestamp;
      if (pTime == null) continue;
      for (int j = 0; j < translations.length; j++) {
        if (transUsed[j]) continue;
        final tTime = translations[j].timestamp;
        if (tTime == null) continue;
        final diff = (pTime.inMilliseconds - tTime.inMilliseconds).abs();
        if (diff > 350) continue;
        if (primaryIsCredit[i] && !transIsCredit[j]) continue;
        if (!primaryIsCredit[i] && transIsCredit[j]) continue;
        fuzzyPairs.add((
          pIdx: i,
          tIdx: j,
          diff: diff,
          creditMismatch: 0,
        ));
      }
    }
    applyCandidatePairs(fuzzyPairs);

    return result;
  }

  static List<LyricLine> _parsePlainText(String input) {
    return const LineSplitter()
        .convert(input)
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .map((line) => LyricLine(text: line))
        .toList();
  }
}
