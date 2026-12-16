// 本地B50数据服务类，处理从本地文件读取数据并生成B50列表
import 'dart:io';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:maittx/services/maimai/maimai_raw_score_service.dart';
import 'package:path_provider/path_provider.dart';
import 'package:maittx/services/song/rating_helper.dart';

enum _LocalScoreMode { b50, ap50, pc50 }

class LocalB50Service {
  final MaimaiRawScoreService _rawScoreService;

  LocalB50Service({MaimaiRawScoreService? rawScoreService})
    : _rawScoreService = rawScoreService ?? MaimaiRawScoreService();

  // 从本地文件读取用户成绩记录
  Future<List<dynamic>?> loadUserRecords() async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final recordsFile = File('${directory.path}/user_records.json');

      if (!await recordsFile.exists()) {
        debugPrint('LocalB50Service: user_records.json 文件不存在');
        return null;
      }

      final recordsContent = await recordsFile.readAsString();
      final List<dynamic> records = jsonDecode(recordsContent);
      debugPrint('LocalB50Service: 成功读取 ${records.length} 条用户成绩记录');

      return records;
    } catch (e) {
      debugPrint('LocalB50Service: 读取用户成绩记录失败: $e');
      return null;
    }
  }

  // 从本地文件读取歌曲数据
  Future<List<dynamic>?> loadSongData() async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final songDataFile = File('${directory.path}/song_data.json');

      if (!await songDataFile.exists()) {
        debugPrint('LocalB50Service: song_data.json 文件不存在');
        return null;
      }

      final songDataContent = await songDataFile.readAsString();
      final List<dynamic> songData = jsonDecode(songDataContent);
      debugPrint('LocalB50Service: 成功读取 ${songData.length} 首歌曲数据');

      return songData;
    } catch (e) {
      debugPrint('LocalB50Service: 读取歌曲数据失败: $e');
      return null;
    }
  }

  // 根据song_id查找歌曲信息
  Map<String, dynamic>? findSongById(List<dynamic> songData, String songId) {
    try {
      return songData.firstWhere(
        (song) => song['id']?.toString() == songId,
        orElse: () => null,
      );
    } catch (e) {
      return null;
    }
  }

  // 生成本地B50数据
  Future<Map<String, dynamic>?> generateLocalB50() async {
    return _generateLocalScoreData(_LocalScoreMode.b50);
  }

  // 生成本地AP50数据
  Future<Map<String, dynamic>?> generateLocalAP50() async {
    return _generateLocalScoreData(_LocalScoreMode.ap50);
  }

  // 生成本地PC50数据
  Future<Map<String, dynamic>?> generateLocalPC50() async {
    return _generateLocalScoreData(_LocalScoreMode.pc50);
  }

  // 内部方法：生成本地成绩数据
  Future<Map<String, dynamic>?> _generateLocalScoreData(
    _LocalScoreMode mode,
  ) async {
    try {
      // 读取用户成绩记录
      final userRecords = await loadUserRecords();
      if (userRecords == null || userRecords.isEmpty) {
        debugPrint('LocalB50Service: 无法读取用户成绩记录');
        return null;
      }

      // 读取歌曲数据
      final songData = await loadSongData();
      if (songData == null || songData.isEmpty) {
        debugPrint('LocalB50Service: 无法读取歌曲数据');
        return null;
      }

      final playCounts = await _rawScoreService.loadPlayCounts();
      if (mode == _LocalScoreMode.pc50 && playCounts.isEmpty) {
        debugPrint('LocalB50Service: 未找到华立原始PC数据，尝试使用成绩记录内的游玩次数');
      }

      // 为每个成绩记录计算DX Rating并添加歌曲信息
      List<Map<String, dynamic>> enrichedRecords = [];

      for (var record in userRecords) {
        try {
          // 安全获取字段
          final String songId = record['song_id']?.toString() ?? '';
          final double ds = _safeParseDouble(record['ds']);
          final double achievements = _safeParseDouble(record['achievements']);
          final String fc = record['fc']?.toString() ?? '';

          if (songId.isEmpty || ds == 0 || achievements == 0) {
            continue; // 跳过无效记录
          }

          // AP50模式：只保留AP成绩
          if (mode == _LocalScoreMode.ap50 &&
              fc.toLowerCase() != 'ap' &&
              fc.toLowerCase() != 'app') {
            continue; // 跳过非AP成绩
          }

          final levelIndex = _levelIndexForRecord(record);
          final rawPlayCount =
              levelIndex == null
                  ? 0
                  : playCounts[_rawScoreService.keyFor(songId, levelIndex)] ??
                      0;
          final playCount =
              rawPlayCount > 0
                  ? rawPlayCount
                  : _safeParseInt(record['play_count'] ?? record['playCount']);
          if (mode == _LocalScoreMode.pc50 && playCount <= 0) {
            continue;
          }

          // 计算DX Rating
          final int dxRating = RatingHelper.calculateDxRating(
            ds,
            achievements,
            fc: fc,
          );

          // 查找歌曲信息
          final songInfo = findSongById(songData, songId);
          final bool isNew = songInfo?['basic_info']?['is_new'] ?? false;

          // 创建增强的记录
          Map<String, dynamic> enrichedRecord = Map<String, dynamic>.from(
            record,
          );
          enrichedRecord['dx_rating'] = dxRating;
          enrichedRecord['is_new'] = isNew;
          enrichedRecord['song_name'] =
              record['title'] ?? songInfo?['title'] ?? '未知歌曲';
          enrichedRecord['play_count'] = playCount;

          enrichedRecords.add(enrichedRecord);
        } catch (e) {
          debugPrint('LocalB50Service: 处理记录时出错: $e');
          continue;
        }
      }

      if (enrichedRecords.isEmpty) {
        final modeStr = _modeName(mode);
        debugPrint('LocalB50Service: 没有有效的$modeStr成绩记录');
        return null;
      }

      // PC50优先按游玩次数排序，其余模式按DX Rating排序。
      enrichedRecords.sort((a, b) {
        if (mode == _LocalScoreMode.pc50) {
          final playCountComparison = (b['play_count'] as int? ?? 0).compareTo(
            a['play_count'] as int? ?? 0,
          );
          if (playCountComparison != 0) {
            return playCountComparison;
          }
        }
        final int aDxRating = a['dx_rating'] as int? ?? 0;
        final int bDxRating = b['dx_rating'] as int? ?? 0;
        return bDxRating.compareTo(aDxRating);
      });

      // 分离B15 (新歌) 和B35 (旧歌)
      List<Map<String, dynamic>> b15Records = []; // DX谱面（新歌）
      List<Map<String, dynamic>> b35Records = []; // 标准谱面（旧歌）

      for (var record in enrichedRecords) {
        if (record['is_new'] == true && b15Records.length < 15) {
          b15Records.add(record);
        } else if (record['is_new'] != true && b35Records.length < 35) {
          b35Records.add(record);
        }

        // 如果两个列表都满了就停止
        if (b15Records.length >= 15 && b35Records.length >= 35) {
          break;
        }
      }

      // 计算总Rating
      final int totalRating =
          b15Records.fold<int>(
            0,
            (sum, record) => sum + (record['dx_rating'] as int? ?? 0),
          ) +
          b35Records.fold<int>(
            0,
            (sum, record) => sum + (record['dx_rating'] as int? ?? 0),
          );

      final modeStr = _modeName(mode);
      final sectionPrefix = switch (mode) {
        _LocalScoreMode.b50 => 'B',
        _LocalScoreMode.ap50 => 'AP',
        _LocalScoreMode.pc50 => 'PC',
      };
      debugPrint('LocalB50Service: 生成$modeStr数据成功');
      debugPrint(
        'LocalB50Service: ${sectionPrefix}15(新歌)数量: ${b15Records.length}',
      );
      debugPrint(
        'LocalB50Service: ${sectionPrefix}35(旧歌)数量: ${b35Records.length}',
      );
      debugPrint('LocalB50Service: 计算总Rating: $totalRating');

      return {
        'rating': totalRating,
        'charts': {
          'dx': b15Records, // 新歌作为DX
          'sd': b35Records, // 旧歌作为标准
        },
      };
    } catch (e) {
      final modeStr = _modeName(mode);
      debugPrint('LocalB50Service: 生成本地$modeStr数据失败: $e');
      return null;
    }
  }

  String _modeName(_LocalScoreMode mode) => switch (mode) {
    _LocalScoreMode.b50 => 'B50',
    _LocalScoreMode.ap50 => 'AP50',
    _LocalScoreMode.pc50 => 'PC50',
  };

  int? _levelIndexForRecord(dynamic record) {
    final rawIndex = record['level_index'];
    if (rawIndex is int) return rawIndex;
    if (rawIndex is num) return rawIndex.toInt();
    if (rawIndex is String) {
      final parsed = int.tryParse(rawIndex);
      if (parsed != null) return parsed;
    }

    final label = record['level_label']?.toString().toLowerCase();
    return switch (label) {
      'basic' => 0,
      'advanced' => 1,
      'expert' => 2,
      'master' => 3,
      're:master' || 'remaster' || 're-master' => 4,
      _ => null,
    };
  }

  // 安全解析double值
  double _safeParseDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is num) return value.toDouble();
    if (value is String) {
      try {
        return double.parse(value);
      } catch (_) {
        return 0.0;
      }
    }
    return 0.0;
  }

  int _safeParseInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }
}
