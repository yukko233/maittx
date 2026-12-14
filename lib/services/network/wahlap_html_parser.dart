import 'package:html/parser.dart' as html_parser;
import 'package:html/dom.dart';

/// 解析从 Wahlap 服务器获取的舞萌 DX 成绩 HTML 页面
class WahlapHtmlParser {
  /// 解析成绩 HTML，返回水鱼 update_records 所需的 JSON 列表
  ///
  /// [html] 是 `/maimai-mobile/record/musicSort/search/` 接口返回的完整 HTML
  /// [pageUrl] 当前的查询 URL（用于构建 Referer）
  static List<Map<String, dynamic>> parseMusicSearchPage(String html) {
    final document = html_parser.parse(html);
    final results = <Map<String, dynamic>>[];

    // 找到所有 difficulty 区域。Wahlap 的页面结构：
    // <div class="music_list_box"> ... </div>
    // 每个 .music_score_block 包含一首歌一个难度的成绩
    final scoreBlocks = document.querySelectorAll('.music_score_block');

    for (final block in scoreBlocks) {
      try {
        final record = _parseScoreBlock(block);
        if (record != null) {
          results.add(record);
        }
      } catch (e) {
        // 跳过解析失败的块，继续处理
        continue;
      }
    }

    return results;
  }

  static Map<String, dynamic>? _parseScoreBlock(Element block) {
    // 获取歌曲 ID
    final musicId =
        block.attributes['data-musicid'] ??
        block.querySelector('[data-musicid]')?.attributes['data-musicid'];
    if (musicId == null) return null;

    // 获取难度（basic/advanced/expert/master/re:master/utage）
    final difficulty =
        block.attributes['data-difficulty'] ??
        block
            .querySelector('[data-difficulty]')
            ?.attributes['data-difficulty'] ??
        'master';

    // 达成率
    final achievementsText =
        _extractText(block, '.music_score_achievement') ??
        _extractText(block, '.achievement_txt') ??
        '';
    final achievements = _parsePercentage(achievementsText);

    // 没有成绩
    if (achievements <= 0) {
      return null;
    }

    // DX 分数
    final dxScoreText =
        _extractText(block, '.music_score_dx_score') ??
        _extractText(block, '.dx_score_txt') ??
        '';
    final dxScore = _parseInt(dxScoreText);

    // 评价（rate）
    final rate =
        _extractImageAlt(block, '.music_score_rating img') ??
        _extractText(block, '.music_score_rating') ??
        '';

    // FC 状态
    final fc = _extractImageAlt(block, '.music_score_icon img.fc') ?? '';

    // FS / Sync 状态
    final fs =
        _extractImageAlt(block, '.music_score_icon img.fs') ??
        _extractImageAlt(block, '.music_score_icon img.sync') ??
        '';

    return {
      'song_id': int.tryParse(musicId) ?? 0,
      'level_index': _difficultyToIndex(difficulty),
      'achievements': achievements,
      'dxScore': dxScore,
      'fc': _normalizeFc(fc),
      'fs': _normalizeFs(fs),
      'rate': _normalizeRate(rate),
    };
  }

  static String? _extractText(Element root, String selector) {
    final el = root.querySelector(selector);
    if (el == null) return null;
    return el.text.trim();
  }

  static String? _extractImageAlt(Element root, String selector) {
    final el = root.querySelector(selector);
    if (el == null) return null;
    return (el.attributes['alt'] ?? el.text).trim();
  }

  static double _parsePercentage(String text) {
    // 形如 "100.0000%" 或 "AAA"
    final match = RegExp(r'(\d+\.?\d*)').firstMatch(text);
    if (match == null) return 0.0;
    return double.tryParse(match.group(1) ?? '0') ?? 0.0;
  }

  static int _parseInt(String text) {
    final match = RegExp(r'(\d+)').firstMatch(text);
    if (match == null) return 0;
    return int.tryParse(match.group(1) ?? '0') ?? 0;
  }

  static int _difficultyToIndex(String difficulty) {
    switch (difficulty.toLowerCase()) {
      case 'basic':
        return 0;
      case 'advanced':
        return 1;
      case 'expert':
        return 2;
      case 'master':
        return 3;
      case 're:master':
      case 'remaster':
        return 4;
      case 'utage':
        return 10;
      default:
        return 3;
    }
  }

  static String _normalizeFc(String raw) {
    final s = raw.toLowerCase();
    if (s.contains('app')) return 'app';
    if (s.contains('sync')) return 'sync'; // 老版本 sync play
    if (s.contains('fs+')) return 'fsd';
    if (s.contains('fdx+')) return 'fdxp';
    if (s.contains('fd')) return 'fdx';
    if (s.contains('fc+')) return 'fcp';
    if (s.contains('fc')) return 'fc';
    return '';
  }

  static String _normalizeFs(String raw) {
    final s = raw.toLowerCase();
    if (s.contains('fs+')) return 'fsd';
    if (s.contains('fdx+')) return 'fdxp';
    if (s.contains('fdx')) return 'fdx';
    if (s.contains('fs')) return 'fs';
    if (s.contains('sync')) return 'sync';
    return '';
  }

  static String _normalizeRate(String raw) {
    final s = raw.toUpperCase();
    if (s.contains('SSS+')) return 'sssp';
    if (s.contains('SSS')) return 'sss';
    if (s.contains('SS+')) return 'ssp';
    if (s.contains('SS')) return 'ss';
    if (s.contains('S+')) return 'sp';
    if (s.contains('S')) return 's';
    if (s.contains('AAA')) return 'aaa';
    if (s.contains('AA')) return 'aa';
    if (s.contains('A')) return 'a';
    if (s.contains('BBB')) return 'bbb';
    if (s.contains('BB')) return 'bb';
    if (s.contains('B')) return 'b';
    if (s.contains('C')) return 'c';
    if (s.contains('D')) return 'd';
    return '';
  }
}
