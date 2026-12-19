import 'dart:math' as math;
import 'dart:ui';

import 'package:maittx/models/song.dart';

/// 单行 OCR 识别结果（附带可选坐标，用于主选中卡片居中加权）。
class OcrTextLine {
  final String text;
  final Rect? boundingBox;
  final Size? imageSize;

  const OcrTextLine({
    required this.text,
    this.boundingBox,
    this.imageSize,
  });
}

/// OCR 模糊匹配单条候选结果。
class OcrMatchCandidate {
  final Song song;

  /// 归一化置信度，范围 [0.0, 1.0]。
  final double score;

  /// 主命中字段：title / artist / alias。
  final String matchedField;

  /// 触发命中的原始 OCR 文本。
  final String matchedText;

  /// 是否同时命中了曲师名（歌名+曲师协同确认）。
  final bool artistConfirmed;

  /// 是否同时命中了 BPM。
  final bool bpmMatched;

  const OcrMatchCandidate({
    required this.song,
    required this.score,
    required this.matchedField,
    required this.matchedText,
    this.artistConfirmed = false,
    this.bpmMatched = false,
  });
}

/// OCR 搜歌整体结果。
class OcrSearchOutcome {
  final List<OcrMatchCandidate> candidates;
  final List<String> cleanedLines;
  final int? detectedBpm;
  final String suggestedQuery;

  const OcrSearchOutcome({
    required this.candidates,
    required this.cleanedLines,
    required this.detectedBpm,
    required this.suggestedQuery,
  });
}

/// 面向舞萌 DX 选曲/结算界面的离线 OCR 文本清洗与模糊匹配引擎。
class PhotoSongOcrMatcher {
  static final RegExp _bpmRegex = RegExp(
    r'bpm\s*[:：]?\s*(\d{2,3})',
    caseSensitive: false,
  );

  static final RegExp _pureNoiseRegex = RegExp(
    r'^[\d\s\.\+\-\/\:\(\)%\?!！？~～]+$',
  );

  /// 机台选曲/结算界面常见固定 UI 文案（标准化后匹配）。
  static const Set<String> _uiNoiseTerms = {
    'basic',
    'advanced',
    'expert',
    'master',
    'remaster',
    'utage',
    'dx',
    'std',
    'standard',
    'new',
    'bpm',
    'level',
    'lv',
    'score',
    'combo',
    'sync',
    'achievement',
    'deluxe',
    'clear',
    'fc',
    'ap',
    'fs',
    'fdx',
    '初级',
    '高级',
    '专家',
    '大师',
    '宴会场',
    '等级',
    '谱师',
    '譜師',
    '譜面',
    '舞萌',
    '流行&动漫',
    '流行动漫',
    '其他游戏',
    '音击中二节奏',
    '东方project',
    '下一步',
    '返回',
    '下一种类',
    '新',
    '游客',
    '初学者',
    '新人出道',
    '可用点数',
    '曲目',
    '通关的曲数',
    '请选择想要游玩的乐曲',
    '标准乐谱',
    'dx乐谱',
    '乐谱和标准乐谱之间切换哦',
    '通过按键可以更改种类排序的设置哟',
  };

  /// 常见日文汉字 / 繁体 -> 简体映射表，提高中日混排曲名召回率。
  static const Map<String, String> _kanjiFoldMap = {
    '桜': '樱',
    '櫻': '樱',
    '夢': '梦',
    '恋': '恋',
    '戀': '恋',
    '剣': '剑',
    '劍': '剑',
    '龍': '龙',
    '竜': '龙',
    '華': '华',
    '楽': '乐',
    '樂': '乐',
    '愛': '爱',
    '東': '东',
    '時': '时',
    '無': '无',
    '黒': '黑',
    '響': '响',
    '絵': '绘',
    '繪': '绘',
    '戦': '战',
    '戰': '战',
    '変': '变',
    '變': '变',
    '絶': '绝',
    '絕': '绝',
    '続': '续',
    '續': '续',
    '終': '终',
    '撃': '击',
    '擊': '击',
    '謎': '谜',
    '涙': '泪',
    '淚': '泪',
    '銀': '银',
    '鉄': '铁',
    '鐵': '铁',
    '風': '风',
    '飛': '飞',
    '鳥': '鸟',
    '鳴': '鸣',
    '紅': '红',
    '蒼': '苍',
    '藍': '蓝',
    '緑': '绿',
    '綠': '绿',
    '雲': '云',
    '電': '电',
    '機': '机',
    '界': '界',
    '悪': '恶',
    '惡': '恶',
    '魔': '魔',
    '姫': '姬',
    '壊': '坏',
    '壞': '坏',
    '滅': '灭',
    '焔': '焰',
    '閃': '闪',
    '輪': '轮',
    '廻': '回',
    '咲': '咲',
    '鏡': '镜',
    '鐘': '钟',
    '願': '愿',
    '記憶': '记忆',
    '記': '记',
    '憶': '忆',
    '歌': '歌',
    '譜': '谱',
    '師': '师',
    '獄': '狱',
  };

  /// 标准化文本用于模糊比对：全角转半角、小写、片假名转平假名、常用异体字归一、去除标点与空白。
  static String normalizeForMatching(String input) {
    if (input.isEmpty) return '';
    final buffer = StringBuffer();
    for (final rune in input.runes) {
      int code = rune;
      // 全角 ASCII（！..～）转半角
      if (code >= 0xFF01 && code <= 0xFF5E) {
        code -= 0xFEE0;
      } else if (code == 0x3000) {
        // 全角空格
        continue;
      }
      // 片假名（ァ..ヶ）转平假名（ぁ..ゖ）
      if (code >= 0x30A1 && code <= 0x30F6) {
        code -= 0x60;
      }

      final ch = String.fromCharCode(code).toLowerCase();
      final mapped = _kanjiFoldMap[ch] ?? ch;

      // 仅保留字母、数字、中文、日文假名、韩文及少量曲名高频特征符号（如 ω、φ、α、β）
      if (_isKeptRune(mapped.runes.first)) {
        buffer.write(mapped);
      }
    }
    return buffer.toString();
  }

  static bool _isKeptRune(int code) {
    // 0-9, a-z
    if ((code >= 0x30 && code <= 0x39) || (code >= 0x61 && code <= 0x7A)) {
      return true;
    }
    // 平假名 / 片假名 / 长音符 ー
    if ((code >= 0x3040 && code <= 0x30FF)) {
      return true;
    }
    // CJK 统一表意文字及扩展 A
    if ((code >= 0x4E00 && code <= 0x9FFF) ||
        (code >= 0x3400 && code <= 0x4DBF)) {
      return true;
    }
    // 希腊字母（曲名中常见 α/β/ω/φ/λ 等）
    if (code >= 0x0370 && code <= 0x03FF) {
      return true;
    }
    // 舞萌曲名常见特殊/数学/装饰符号（如 ∀/≠/∞/☆/★/♪/†/‡/×/÷/→/♡ 等）
    if ((code >= 0x2020 && code <= 0x2021) ||
        (code >= 0x2190 && code <= 0x27BF) ||
        code == 0x00D7 ||
        code == 0x00F7) {
      return true;
    }
    return false;
  }

  /// 判断某行 OCR 文本是否为舞萌界面固定 UI 噪点。
  static bool isUiNoiseLine(String rawText) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return true;
    if (_pureNoiseRegex.hasMatch(trimmed)) return true;

    final normalized = normalizeForMatching(trimmed);
    if (normalized.isEmpty) return true;
    if (_uiNoiseTerms.contains(normalized)) return true;

    // 形如 "basic初级等级4"、"bpm182"、"vercn160"、"1358"
    if (normalized.startsWith('bpm') && normalized.length <= 7) return true;
    if (normalized.startsWith('vercn') || normalized.startsWith('verjp')) {
      return true;
    }
    if (normalized.contains('请选择想要游玩') ||
        normalized.contains('标准乐谱之间切换') ||
        normalized.contains('更改种类排序') ||
        normalized.contains('通关的曲数') ||
        normalized.contains('可用点数')) {
      return true;
    }
    if ((normalized.startsWith('basic') ||
            normalized.startsWith('advanced') ||
            normalized.startsWith('expert') ||
            normalized.startsWith('master') ||
            normalized.startsWith('remaster')) &&
        (normalized.contains('初级') ||
            normalized.contains('高级') ||
            normalized.contains('专家') ||
            normalized.contains('大师') ||
            normalized.contains('等级'))) {
      return true;
    }
    return false;
  }

  /// 从所有 OCR 行中提取 BPM（如 "BPM 182"）。
  static int? extractBpm(List<OcrTextLine> lines) {
    for (final line in lines) {
      final match = _bpmRegex.firstMatch(line.text);
      if (match != null) {
        final value = int.tryParse(match.group(1)!);
        if (value != null && value >= 40 && value <= 450) {
          return value;
        }
      }
    }
    return null;
  }

  /// 计算单个文本行的位置权重：当有坐标信息时，靠近画面水平中心的选中卡片权重更高。
  static double _spatialWeight(OcrTextLine line) {
    final box = line.boundingBox;
    final size = line.imageSize;
    if (box == null || size == null || size.width <= 0 || size.height <= 0) {
      return 1.0;
    }
    final centerX = box.center.dx / size.width;
    final centerY = box.center.dy / size.height;

    // 水平偏离中心越多（例如右侧相邻小卡），权重平滑衰减，最低 0.80
    final dx = (centerX - 0.5).abs();
    double weight = 1.0 - (dx * 0.40).clamp(0.0, 0.20);

    // 画面最顶部状态栏（y < 0.10）略微降权
    if (centerY < 0.10) {
      weight *= 0.85;
    }
    return weight;
  }

  /// 执行 OCR 文本与曲库的模糊匹配。
  static OcrSearchOutcome matchSongs({
    required List<OcrTextLine> lines,
    required List<Song> songs,
    Map<String, List<String>> customAliasesBySongId = const {},
    int maxResults = 15,
  }) {
    final detectedBpm = extractBpm(lines);

    // 1. 过滤 UI 噪点，保留有效候选行及其位置权重
    final List<_WeightedQuery> queries = [];
    final List<String> cleanedLines = [];
    final Set<String> seenNormalized = {};

    for (final line in lines) {
      final raw = line.text.trim();
      if (isUiNoiseLine(raw)) continue;
      final norm = normalizeForMatching(raw);
      if (norm.isEmpty) continue;
      cleanedLines.add(raw);
      if (seenNormalized.add(norm)) {
        queries.add(
          _WeightedQuery(
            raw: raw,
            normalized: norm,
            spatialWeight: _spatialWeight(line),
          ),
        );
      }
    }

    // 相邻两行拼接（处理超长歌名在卡片上折行的情况）
    for (int i = 0; i + 1 < cleanedLines.length; i++) {
      final combinedRaw = '${cleanedLines[i]} ${cleanedLines[i + 1]}';
      final combinedNorm = normalizeForMatching(combinedRaw);
      if (combinedNorm.length >= 4 &&
          combinedNorm.length <= 48 &&
          seenNormalized.add(combinedNorm)) {
        queries.add(
          _WeightedQuery(
            raw: combinedRaw,
            normalized: combinedNorm,
            spatialWeight: 0.96,
          ),
        );
      }
    }

    if (queries.isEmpty) {
      return OcrSearchOutcome(
        candidates: const [],
        cleanedLines: cleanedLines,
        detectedBpm: detectedBpm,
        suggestedQuery: '',
      );
    }

    // 2. 遍历曲库打分
    final List<OcrMatchCandidate> results = [];

    for (final song in songs) {
      final normTitle = normalizeForMatching(song.title);
      final normArtist = normalizeForMatching(song.artist);
      final customAliases = customAliasesBySongId[song.id] ?? const <String>[];

      double bestTitleScore = 0.0;
      String bestTitleText = '';

      double bestArtistScore = 0.0;
      String bestArtistText = '';

      double bestAliasScore = 0.0;
      String bestAliasText = '';

      for (final q in queries) {
        if (normTitle.isNotEmpty) {
          final sim =
              _stringSimilarity(q.normalized, normTitle) * q.spatialWeight;
          if (sim > bestTitleScore) {
            bestTitleScore = sim;
            bestTitleText = q.raw;
          }
        }

        if (normArtist.isNotEmpty && q.normalized.length >= 2) {
          final sim =
              _stringSimilarity(q.normalized, normArtist) * q.spatialWeight;
          if (sim > bestArtistScore) {
            bestArtistScore = sim;
            bestArtistText = q.raw;
          }
        }

        for (final alias in song.alias) {
          final normAlias = normalizeForMatching(alias);
          if (normAlias.length < 2) continue;
          final sim =
              _stringSimilarity(q.normalized, normAlias) * q.spatialWeight;
          if (sim > bestAliasScore) {
            bestAliasScore = sim;
            bestAliasText = q.raw;
          }
        }

        for (final alias in customAliases) {
          final normAlias = normalizeForMatching(alias);
          if (normAlias.length < 2) continue;
          final sim =
              _stringSimilarity(q.normalized, normAlias) * q.spatialWeight;
          if (sim > bestAliasScore) {
            bestAliasScore = sim;
            bestAliasText = q.raw;
          }
        }
      }

      // 选取主字段得分
      double finalScore = bestTitleScore;
      String matchedField = 'title';
      String matchedText = bestTitleText;

      final weightedAlias = bestAliasScore * 0.85;
      if (weightedAlias > finalScore) {
        finalScore = weightedAlias;
        matchedField = 'alias';
        matchedText = bestAliasText;
      }

      final weightedArtist = bestArtistScore * 0.72;
      if (weightedArtist > finalScore) {
        finalScore = weightedArtist;
        matchedField = 'artist';
        matchedText = bestArtistText;
      }

      // 歌名 + 曲师协同确认加成
      final bool artistConfirmed =
          bestTitleScore >= 0.45 && bestArtistScore >= 0.55;
      if (artistConfirmed) {
        finalScore = (finalScore + 0.15).clamp(0.0, 1.0);
      }

      // BPM 辅助确认加成
      final bool bpmMatched =
          detectedBpm != null && _songMatchesBpm(song.bpm, detectedBpm);
      if (bpmMatched && finalScore >= 0.35) {
        finalScore = (finalScore + 0.10).clamp(0.0, 1.0);
      }

      if (finalScore >= 0.42) {
        results.add(
          OcrMatchCandidate(
            song: song,
            score: finalScore,
            matchedField: matchedField,
            matchedText: matchedText,
            artistConfirmed: artistConfirmed,
            bpmMatched: bpmMatched,
          ),
        );
      }
    }

    results.sort((a, b) => b.score.compareTo(a.score));

    final topResults = results.length > maxResults
        ? results.sublist(0, maxResults)
        : results;

    final suggestedQuery = topResults.isNotEmpty
        ? topResults.first.matchedText
        : (cleanedLines.isNotEmpty ? cleanedLines.first : '');

    return OcrSearchOutcome(
      candidates: topResults,
      cleanedLines: cleanedLines,
      detectedBpm: detectedBpm,
      suggestedQuery: suggestedQuery,
    );
  }

  static bool _songMatchesBpm(String? songBpm, int detectedBpm) {
    if (songBpm == null || songBpm.trim().isEmpty) return false;
    final direct = int.tryParse(songBpm.trim());
    if (direct != null) {
      return (direct - detectedBpm).abs() <= 1;
    }
    // 处理区间 BPM（如 "120-182"）
    final matches = RegExp(r'\d+').allMatches(songBpm);
    for (final m in matches) {
      final v = int.tryParse(m.group(0)!);
      if (v != null && (v - detectedBpm).abs() <= 1) {
        return true;
      }
    }
    return false;
  }

  /// 综合相似度（0.0 ~ 1.0）：精确命中 + 子串命中 + 编辑距离 + 2-gram Dice。
  static double _stringSimilarity(String query, String target) {
    if (query.isEmpty || target.isEmpty) return 0.0;
    if (query == target) return 1.0;

    final minLen = math.min(query.length, target.length);
    final maxLen = math.max(query.length, target.length);

    // 长度差异过于悬殊时（且无包含关系），快速剪枝避免误召回
    if (minLen == 1 && maxLen > 2) {
      return 0.0;
    }

    double containScore = 0.0;
    if (minLen >= 2 && (target.contains(query) || query.contains(target))) {
      // 子串命中：覆盖率越高分越高
      containScore = 0.72 + 0.25 * (minLen / maxLen);
    }

    // 长度差距超过 3 倍时不做编辑距离计算以节省开销
    if (maxLen > minLen * 3 && containScore == 0.0) {
      return 0.0;
    }

    final dist = _levenshteinDistance(query, target);
    final levSim = (1.0 - dist / maxLen).clamp(0.0, 1.0);
    final ngramSim = _bigramDice(query, target);

    final fuzzyScore = levSim * 0.65 + ngramSim * 0.35;
    return math.max(containScore, fuzzyScore);
  }

  static int _levenshteinDistance(String a, String b) {
    final aUnits = a.runes.toList(growable: false);
    final bUnits = b.runes.toList(growable: false);
    final m = aUnits.length;
    final n = bUnits.length;
    if (m == 0) return n;
    if (n == 0) return m;

    var prev = List<int>.generate(n + 1, (i) => i);
    var curr = List<int>.filled(n + 1, 0);

    for (int i = 1; i <= m; i++) {
      curr[0] = i;
      final aChar = aUnits[i - 1];
      for (int j = 1; j <= n; j++) {
        final cost = aChar == bUnits[j - 1] ? 0 : 1;
        final del = prev[j] + 1;
        final ins = curr[j - 1] + 1;
        final sub = prev[j - 1] + cost;
        curr[j] = math.min(math.min(del, ins), sub);
      }
      final tmp = prev;
      prev = curr;
      curr = tmp;
    }
    return prev[n];
  }

  static double _bigramDice(String a, String b) {
    final aRunes = a.runes.toList(growable: false);
    final bRunes = b.runes.toList(growable: false);
    if (aRunes.length < 2 || bRunes.length < 2) {
      return a == b ? 1.0 : 0.0;
    }

    final Map<int, int> counts = {};
    for (int i = 0; i + 1 < aRunes.length; i++) {
      final key = (aRunes[i] << 21) ^ aRunes[i + 1];
      counts[key] = (counts[key] ?? 0) + 1;
    }

    int intersection = 0;
    for (int i = 0; i + 1 < bRunes.length; i++) {
      final key = (bRunes[i] << 21) ^ bRunes[i + 1];
      final count = counts[key];
      if (count != null && count > 0) {
        intersection++;
        counts[key] = count - 1;
      }
    }

    return (2.0 * intersection) / ((aRunes.length - 1) + (bRunes.length - 1));
  }
}

class _WeightedQuery {
  final String raw;
  final String normalized;
  final double spatialWeight;

  const _WeightedQuery({
    required this.raw,
    required this.normalized,
    required this.spatialWeight,
  });
}
