import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:html/dom.dart';
import 'package:http/http.dart' as http;
import 'package:maittx/models/user_info.dart';

/// 水鱼成绩上传服务
/// 解析从 VPN 代理抓取的 HTML 数据，并上传到水鱼查分器 API
class DivingFishUploadService {
  static final DivingFishUploadService _instance =
      DivingFishUploadService._internal();
  factory DivingFishUploadService() => _instance;
  DivingFishUploadService._internal();

  int _debugLogCount = 0;

  static const String _updateRecordsUrl =
      'https://www.diving-fish.com/api/maimaidxprober/player/update_records';

  /// 解析从微信抓取的 HTML 页面，提取成绩记录
  ///
  /// 优先尝试 page_parser.py 的选择器 (div.w_450.m_15.p_r.f_0)
  /// 回退到 WahlapHtmlParser 的选择器 (.music_score_block)
  List<Map<String, dynamic>> parseHtml(
    String htmlContent, {
    int? difficultyIndex,
  }) {
    _debugLogCount = 0;
    final document = html_parser.parse(htmlContent);
    final results = <Map<String, dynamic>>[];
    final isUtagePage = difficultyIndex == 10;

    // 记录 HTML 头部用于调试
    debugPrint('DivingFishUploadService: HTML 总长度 ${htmlContent.length}');

    // 选择器 1: page_parser.py 格式
    final divs = document.querySelectorAll('div.w_450.m_15.p_r.f_0');
    debugPrint(
      'DivingFishUploadService: 选择器 div.w_450.m_15.p_r.f_0 找到 ${divs.length} 个 div',
    );

    if (divs.isNotEmpty) {
      for (final div in divs) {
        try {
          final record = _parseRecordDiv(div, isUtage: isUtagePage);
          if (record != null) {
            results.add(record);
          }
        } catch (e) {
          debugPrint('DivingFishUploadService: 解析 div 失败: $e');
          continue;
        }
      }
      debugPrint('DivingFishUploadService: 共解析出 ${results.length} 条记录');
      return results;
    }

    // 选择器 2: 真实 wahlap 页面结构
    // 每行记录结构：div[class*="score_back"] > form > [img.diff, img.type, div.clearfix, div.music_lv_block, div.music_name_block, div.music_score_block(w_112), div.music_score_block(w_190), img.fc, img.fs, img.rate]
    // 入口使用 .music_name_block（与 Go 参考项目一致）
    final nameBlocks = document.querySelectorAll('.music_name_block');
    debugPrint(
      'DivingFishUploadService: 选择器 .music_name_block 找到 ${nameBlocks.length} 个元素',
    );

    for (final nameBlock in nameBlocks) {
      try {
        final form = nameBlock.parent;
        if (form == null || form.localName != 'form') continue;

        final record = _parseFormRecord(form, isUtage: isUtagePage);
        if (record != null) {
          results.add(record);
        }
      } catch (e) {
        debugPrint('DivingFishUploadService: 解析记录失败: $e');
        continue;
      }
    }

    debugPrint('DivingFishUploadService: 共解析出 ${results.length} 条记录');
    return results;
  }

  /// 从 form 元素中解析一条成绩记录
  /// form 结构：img.h_20(难度) img.music_kind_icon(类型) div.clearfix div.music_lv_block(等级) div.music_name_block(曲名) div.music_score_block.w_112(达成率) div.music_score_block.w_190(DX分数) img.h_30... img.h_30... img.h_30...
  Map<String, dynamic>? _parseFormRecord(Element form, {bool isUtage = false}) {
    // 曲名
    final title = form.querySelector('.music_name_block')?.text.trim() ?? '';
    if (title.isEmpty) return null;

    // 达成率 - 第一个 .music_score_block (w_112)
    final scoreBlocks = form.querySelectorAll('.music_score_block');
    if (scoreBlocks.length < 2) return null;
    final achievements = _parsePercentage(scoreBlocks[0].text.trim());
    if (achievements <= 0) return null;

    // DX 分数 - 第二个 .music_score_block (w_190)
    final dxScoreText = scoreBlocks[1].text.trim();
    // 格式 "294 / 294"，取斜杠前部分
    final dxScoreParts = dxScoreText.split('/');
    final dxScore = _parseInt(
      dxScoreParts.isNotEmpty ? dxScoreParts[0].trim() : dxScoreText,
    );

    // 难度（从 difficulty 图标 src 提取）
    final diffImg = form.querySelector('img.h_20');
    String difficulty = isUtage ? 'utage' : 'master';
    if (diffImg != null) {
      final src = diffImg.attributes['src'] ?? '';
      difficulty = _extractDifficultyFromSrc(src);
    }

    // 等级
    final lvText = form.querySelector('.music_lv_block')?.text.trim() ?? '';
    final levelIndex =
        isUtage ? 10 : _parseLevelFromLvBlock(lvText, difficulty);

    // 歌曲类型 (SD/DX) - 从 music_kind_icon img src
    String type = isUtage ? 'utage' : 'DX';
    final typeImg = form.querySelector('img.music_kind_icon');
    if (!isUtage && typeImg != null) {
      final src = typeImg.attributes['src'] ?? '';
      if (src.contains('standard') || src.contains('music_standard')) {
        type = 'SD';
      }
    }

    // FC/FS - 从图标提取
    // 实际页面中 FC/FS 图标可能是 img.h_30 或其他 img
    // 需要遍历所有 img，根据 src 内容判断 FC/FS/Rate
    final allImages = form.querySelectorAll('img');
    String fc = '';
    String fs = '';

    // 收集所有图标信息用于诊断
    final iconDebugInfo = <String>[];

    for (final img in allImages) {
      final src = img.attributes['src'] ?? '';
      final className = img.attributes['class'] ?? '';
      final lowerSrc = src.toLowerCase();

      // 跳过难度图标和类型图标
      if (className.contains('h_20') || className.contains('music_kind_icon')) {
        continue;
      }

      // 提取图标名
      final iconName = _extractMusicIcon(src);
      if (iconName.isEmpty && !lowerSrc.contains('icon')) {
        continue;
      }

      iconDebugInfo.add('[$className] $src -> $iconName');

      // FC 判断（仅当 fc 还未赋值时）
      if (fc.isEmpty) {
        final mapped = _mapFcIcon(iconName, lowerSrc);
        if (mapped.isNotEmpty) fc = mapped;
      }

      // FS 判断（仅当 fs 还未赋值时）
      if (fs.isEmpty) {
        final mapped = _mapFsIcon(iconName, lowerSrc);
        if (mapped.isNotEmpty) fs = mapped;
      }
    }

    // 诊断日志：前3条记录打印图标信息
    if (_debugLogCount < 3 && iconDebugInfo.isNotEmpty) {
      _debugLogCount++;
      debugPrint(
        'DivingFishUploadService: [$title] icons: ${iconDebugInfo.join(', ')}',
      );
      debugPrint('DivingFishUploadService: [$title] fc=$fc, fs=$fs');
    }

    return {
      'title': title,
      'type': type,
      'level_index': levelIndex,
      'achievements': achievements,
      'dxScore': dxScore,
      'fc': fc,
      'fs': fs,
    };
  }

  /// 从难度图标 src 提取难度名称
  String _extractDifficultyFromSrc(String src) {
    final lower = src.toLowerCase();
    if (lower.contains('remaster')) return 'remaster';
    if (lower.contains('master')) return 'master';
    if (lower.contains('expert')) return 'expert';
    if (lower.contains('advanced')) return 'advanced';
    if (lower.contains('basic')) return 'basic';
    return 'master';
  }

  /// 从更复杂的上下文中解析等级（回退方法）
  int _parseLevelFromLvBlock(String lvText, String difficulty) {
    final idx = _srcToLevelIndex(difficulty);
    if (idx >= 0) return idx;
    if (lvText.isNotEmpty) {
      // 尝试从等级文字匹配
      final lower = lvText.toLowerCase();
      if (lower.contains('remas')) return 4;
      if (lower.contains('mas')) return 3;
      if (lower.contains('exp')) return 2;
      if (lower.contains('adv')) return 1;
      if (lower.contains('bas')) return 0;
    }
    return 3; // 默认 Master
  }

  /// 解析单个成绩 div，逻辑对齐 page_parser.py 的 get_data_from_div
  Map<String, dynamic>? _parseRecordDiv(Element div, {bool isUtage = false}) {
    final form = div.querySelector('form');
    if (form == null) return null;

    // 判断歌曲类型 (DX/SD)
    String type = isUtage ? 'utage' : _determineSongType(form, div);

    // 从 form 的子元素中提取数据
    // page_parser.py 使用 form.contents 索引，这里用 DOM 查询替代
    final title = _extractTitle(form);
    if (title == null || title.isEmpty) return null;

    final levelIndex = isUtage ? 10 : _extractLevelIndex(form);
    final achievements = _extractAchievements(form);
    final dxScore = _extractDxScore(form);
    final fc = _extractFc(form);
    final fs = _extractFs(form);

    // 没有达成率则跳过
    if (achievements <= 0) return null;

    return {
      'title': title,
      'type': type,
      'level_index': levelIndex,
      'achievements': achievements,
      'dxScore': dxScore,
      'fc': fc,
      'fs': fs,
    };
  }

  /// 判断歌曲类型 (DX/SD)
  /// 对齐 page_parser.py 中的类型判断逻辑
  String _determineSongType(Element form, Element div) {
    // 方法1: 从 form 内的图片 src 判断
    final images = form.querySelectorAll('img');
    for (final img in images) {
      final src = img.attributes['src'] ?? '';
      // 检查是否是难度图标（diff_xxx.png）
      if (src.contains('diff_') && src.contains('.png')) {
        continue; // 这是难度图标，不是类型图标
      }
      // 检查是否是音乐类型图标（music_standard.png / music_dx.png）
      final musicMatch = RegExp(r'music_(.+?)\.png').firstMatch(src);
      if (musicMatch != null) {
        return musicMatch.group(1) == 'standard' ? 'SD' : 'DX';
      }
    }

    // 方法2: 从父元素的 id 判断
    final parentId = div.parent?.attributes['id'];
    if (parentId != null && parentId.isNotEmpty) {
      return parentId.substring(0, 3) == 'sta' ? 'SD' : 'DX';
    }

    // 方法3: 从相邻兄弟元素的 src 判断
    final nextSibling = div.nextElementSibling;
    if (nextSibling != null) {
      final src = nextSibling.attributes['src'] ?? '';
      final match = RegExp(r'_(.+?)\.png').firstMatch(src);
      if (match != null) {
        return match.group(1) == 'standard' ? 'SD' : 'DX';
      }
    }

    // 默认 DX
    return 'DX';
  }

  /// 提取歌曲标题
  String? _extractTitle(Element form) {
    // 成绩列表页使用 music_name_block；保留 music_title 兼容旧页面。
    final titleEl =
        form.querySelector('.music_name_block') ??
        form.querySelector('.music_title');
    if (titleEl != null) {
      return titleEl.text.trim();
    }
    // 回退：从 title 属性或文本提取
    final inputs = form.querySelectorAll('input');
    for (final input in inputs) {
      final name = input.attributes['name'] ?? '';
      if (name == 'title') {
        return input.attributes['value']?.trim();
      }
    }
    return null;
  }

  /// 提取难度索引
  /// 对齐 page_parser.py 中的 get_level_index
  int _extractLevelIndex(Element form) {
    // 从 music_lv_block 或难度图标提取
    final lvBlock = form.querySelector('.music_lv_block');
    if (lvBlock != null) {
      // 尝试从 class 判断难度
      final classes = lvBlock.classes.toList();
      for (final cls in classes) {
        final idx = _difficultyClassToIndex(cls);
        if (idx >= 0) return idx;
      }
    }

    // 从图片 src 判断难度
    final images = form.querySelectorAll('img');
    for (final img in images) {
      final src = img.attributes['src'] ?? '';
      final idx = _srcToLevelIndex(src);
      if (idx >= 0) return idx;
    }

    // 默认 Master
    return 3;
  }

  /// 提取达成率
  double _extractAchievements(Element form) {
    final scoreBlock = form.querySelector('.music_score_block');
    if (scoreBlock != null) {
      final text = scoreBlock.text.trim();
      return _parsePercentage(text);
    }
    return 0.0;
  }

  /// 提取 DX 分数
  int _extractDxScore(Element form) {
    final scoreBlocks = form.querySelectorAll('.music_score_block');
    final dxBlock =
        form.querySelector('.music_dx_score') ??
        (scoreBlocks.length > 1 ? scoreBlocks[1] : null);
    if (dxBlock != null) {
      final text = dxBlock.text.trim();
      // 格式可能是 "1234 / 5678"，取第一个数字
      final parts = text.split('/');
      if (parts.isNotEmpty) {
        return _parseInt(parts[0].trim());
      }
      return _parseInt(text);
    }
    return 0;
  }

  /// 提取 FC 状态（遍历所有图标，根据 src 内容判断）
  String _extractFc(Element form) {
    final images = form.querySelectorAll('img');
    for (final img in images) {
      final src = img.attributes['src'] ?? '';
      final className = img.attributes['class'] ?? '';
      if (className.contains('h_20') || className.contains('music_kind_icon')) {
        continue;
      }
      final iconName = _extractMusicIcon(src);
      final lowerSrc = src.toLowerCase();
      if (iconName.isEmpty && !lowerSrc.contains('icon')) {
        continue;
      }
      final mapped = _mapFcIcon(iconName, lowerSrc);
      if (mapped.isNotEmpty) {
        return mapped;
      }
    }
    return '';
  }

  /// 提取 FS 状态（遍历所有图标，根据 src 内容判断）
  String _extractFs(Element form) {
    final images = form.querySelectorAll('img');
    for (final img in images) {
      final src = img.attributes['src'] ?? '';
      final className = img.attributes['class'] ?? '';
      if (className.contains('h_20') || className.contains('music_kind_icon')) {
        continue;
      }
      final iconName = _extractMusicIcon(src);
      final lowerSrc = src.toLowerCase();
      if (iconName.isEmpty && !lowerSrc.contains('icon')) {
        continue;
      }
      final mapped = _mapFsIcon(iconName, lowerSrc);
      if (mapped.isNotEmpty) {
        return mapped;
      }
    }
    return '';
  }

  /// 从图标 src 提取 music_icon 名称
  /// 参考 page_parser.py: get_music_icon = re.search(r"music_icon_(.+?)\.png", src)
  String _extractMusicIcon(String src) {
    final match = RegExp(r'music_icon_(.+?)\.png').firstMatch(src);
    if (match != null) {
      final name = match.group(1)!;
      return name == 'back' ? '' : name;
    }
    return '';
  }

  /// 从图标名和 src 映射 FC 状态
  /// 只使用 music_icon_ 精确提取的 iconName，不使用 contains 回退
  /// （因为 URL 中 wahlap.com 包含 "ap" 子串会导致误判）
  String _mapFcIcon(String iconName, String lowerSrc) {
    if (iconName.isEmpty) return '';
    const map = <String, String>{
      'app': 'app',
      'ap_plus': 'app',
      'ap': 'ap',
      'fcp': 'fcp',
      'fc_plus': 'fcp',
      'fc': 'fc',
    };
    return map[iconName] ?? '';
  }

  /// 从图标名和 src 映射 FS 状态
  String _mapFsIcon(String iconName, String lowerSrc) {
    if (iconName.isEmpty) return '';
    const map = <String, String>{
      'fsdp': 'fsdp',
      'fsd_plus': 'fsdp',
      'fsd': 'fsd',
      'fdx': 'fsd',
      'fsp': 'fsp',
      'fs_plus': 'fsp',
      'fs': 'fs',
    };
    return map[iconName] ?? '';
  }

  /// 从 class 名映射难度索引
  int _difficultyClassToIndex(String cls) {
    final lower = cls.toLowerCase();
    if (lower.contains('remaster')) return 4;
    if (lower.contains('master')) return 3;
    if (lower.contains('expert')) return 2;
    if (lower.contains('advanced')) return 1;
    if (lower.contains('basic')) return 0;
    return -1;
  }

  /// 从图片 src 映射难度索引
  int _srcToLevelIndex(String src) {
    final lower = src.toLowerCase();
    if (lower.contains('utage')) return 10;
    if (lower.contains('remaster')) return 4;
    if (lower.contains('master')) return 3;
    if (lower.contains('expert')) return 2;
    if (lower.contains('advanced')) return 1;
    if (lower.contains('basic')) return 0;
    return -1;
  }

  double _parsePercentage(String text) {
    final match = RegExp(r'(\d+\.?\d*)').firstMatch(text);
    if (match == null) return 0.0;
    return double.tryParse(match.group(1) ?? '0') ?? 0.0;
  }

  int _parseInt(String text) {
    final cleaned = text.replaceAll(',', '').replaceAll(' ', '');
    final match = RegExp(r'(\d+)').firstMatch(cleaned);
    if (match == null) return 0;
    return int.tryParse(match.group(1) ?? '0') ?? 0;
  }

  /// 将解析的记录上传到水鱼 API
  ///
  /// [records] 是 parseHtml 返回的记录列表
  /// [importToken] 是水鱼的 Import-Token
  Future<Map<String, int>> uploadRecords({
    required List<Map<String, dynamic>> records,
    required String importToken,
    bool acceptServerErrorAsSuccess = false,
  }) async {
    final divingFishRecords = records;
    if (divingFishRecords.isEmpty) {
      throw Exception('本次没有可上传的成绩');
    }

    debugPrint(
      'DivingFishUploadService: 开始上传 ${divingFishRecords.length} 条记录到水鱼',
    );

    final response = await http.post(
      Uri.parse(_updateRecordsUrl),
      headers: {
        'Content-Type': 'application/json',
        'Import-Token': importToken,
      },
      body: jsonEncode(divingFishRecords),
    );

    if (response.statusCode == 200) {
      try {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return {
          'updates': (data['updates'] as int?) ?? 0,
          'creates': (data['creates'] as int?) ?? 0,
          'skipped': 0,
        };
      } catch (e) {
        return {
          'updates': 0,
          'creates': divingFishRecords.length,
          'skipped': 0,
        };
      }
    } else if (response.statusCode == 500) {
      if (acceptServerErrorAsSuccess) {
        // 兼容旧的 HTML 抓取流程：水鱼偶发 500 但数据可能已经导入。
        debugPrint('DivingFishUploadService: 收到 500 但数据可能已导入');
        return {
          'updates': 0,
          'creates': divingFishRecords.length,
          'skipped': 0,
        };
      }
      throw Exception('水鱼返回状态码 500: ${response.body}');
    } else {
      throw Exception('水鱼返回状态码 ${response.statusCode}: ${response.body}');
    }
  }

  /// 验证 Import-Token 是否有效
  Future<bool> validateImportToken(String token) async {
    try {
      final response = await http.get(
        Uri.parse(
          'https://www.diving-fish.com/api/maimaidxprober/token_available?token=$token',
        ),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('DivingFishUploadService: 验证 token 异常: $e');
      return false;
    }
  }

  /// 从 UserInfo 获取 Import-Token
  Future<String?> getImportToken() async {
    final userInfo = UserInfo();
    await userInfo.loadFromStorage();
    return userInfo.divingFishImportToken;
  }
}
