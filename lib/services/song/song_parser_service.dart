// 歌曲解析服务，处理JSON数据到Song对象的转换
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/services/song/version_helper.dart';
import 'package:maittx/services/song/category_helper.dart';

class SongParserService {
  static const String _maimaiAssetsBaseUrl = 'https://assets2.lxns.net/maimai';

  static String buildIconUrl(String iconId) =>
      '$_maimaiAssetsBaseUrl/icon/$iconId.png';
  static String buildPlateUrl(String plateId) =>
      '$_maimaiAssetsBaseUrl/plate/$plateId.png';
  static String buildFrameUrl(String frameId) =>
      '$_maimaiAssetsBaseUrl/frame/$frameId.png';

  static String buildJacketUrl(String songId, String simplifiedGameVersion) {
    final normalizedSongId = normalizeSongIdForLxns(
      songId,
      simplifiedGameVersion,
    );
    return '$_maimaiAssetsBaseUrl/jacket/$normalizedSongId.png';
  }

  static String buildMusicUrl(String songId, String simplifiedGameVersion) {
    final normalizedSongId = normalizeSongIdForLxns(
      songId,
      simplifiedGameVersion,
    );
    return '$_maimaiAssetsBaseUrl/music/$normalizedSongId.mp3';
  }

  static String normalizeSongIdForLxns(
    String songId,
    String simplifiedGameVersion,
  ) {
    if (!_isPostFinaleVersion(simplifiedGameVersion)) {
      // Finale 及之前：不处理
      return songId;
    }
    // Finale 之后（DX代）的 ID 处理：
    // 6位，以 "100" 开头（宴会场，如 100998）→ 去掉 "100" 前缀后去前导零 → 998
    // 5位，以 "10" 开头（标转DX追加谱，如 10625）→ 去掉 "10" 前缀后去前导零 → 625
    // 其他5位以上（如 11234）→ 去掉第一位 → 1234
    // 4位及以下：不处理（DX转标等情况）
    if (songId.length == 6 && songId.startsWith('100')) {
      final stripped = int.tryParse(songId.substring(3));
      return stripped != null ? stripped.toString() : songId.substring(3);
    }
    if (songId.length == 5 && songId.startsWith('10')) {
      final stripped = int.tryParse(songId.substring(2));
      return stripped != null ? stripped.toString() : songId.substring(2);
    }
    if (songId.length >= 5) {
      return songId.substring(1);
    }
    return songId;
  }

  static bool _isPostFinaleVersion(String simplifiedGameVersion) {
    final currentWeight =
        VersionHelper.simplifiedVersionWeight[simplifiedGameVersion] ?? 0;
    final finaleWeight = VersionHelper.simplifiedVersionWeight['Finale'] ?? 130;
    return currentWeight > finaleWeight;
  }

  // 从原始JSON数据解析单个歌曲对象
  Song parseSongFromJson(Map<String, dynamic> json) {
    var basicInfo = json['basic_info'];
    String title = basicInfo != null ? basicInfo['title'] ?? '未知标题' : '未知标题';
    String artist =
        basicInfo != null ? basicInfo['artist'] ?? '未知艺术家' : '未知艺术家';
    String? bpm = basicInfo != null ? basicInfo['bpm']?.toString() : null;

    String songId = json['id']?.toString() ?? '0';

    // 解析并映射分类
    String rawCategory =
        basicInfo != null ? basicInfo['genre'] ?? '未知分类' : '未知分类';
    String simplifiedCategory = CategoryHelper.simplifyCategory(rawCategory);

    // 解析并映射游戏版本
    String rawGameVersion = '';
    if (basicInfo != null) {
      if (basicInfo['from'] != null &&
          basicInfo['from'].toString().isNotEmpty) {
        rawGameVersion = basicInfo['from'].toString();
      } else if (basicInfo['version'] != null &&
          basicInfo['version'].toString().isNotEmpty) {
        rawGameVersion = basicInfo['version'].toString();
      }
    }
    String simplifiedGameVersion = VersionHelper.simplifyVersion(
      rawGameVersion,
    );

    String imageUrl = buildJacketUrl(songId, simplifiedGameVersion);

    // 解析难度列表
    List<double> dsList = List<double>.from(
      (json['ds'] as List<dynamic>?)?.map((e) => e.toDouble()) ?? [],
    );
    List<String> levelList = List<String>.from(
      (json['level'] as List<dynamic>?)?.map((e) => e.toString()) ?? [],
    );

    // 尝试获取谱面详细信息
    List<Map<String, dynamic>>? chartsData;
    if (json.containsKey('charts') && json['charts'] is List) {
      chartsData = List<Map<String, dynamic>>.from(json['charts']);
    }

    List<Difficulty> difficulties = [];
    // 定义标准难度名称列表，与dsList/levelList的索引对应
    const List<String> standardDifficultyNames = [
      'Basic',
      'Advanced',
      'Expert',
      'Master',
      'Re:Master',
    ];

    // 获取顶层的谱面类型字符串
    String overallSongType = json['type']?.toString() ?? 'SD';

    // 根据dsList的长度遍历，创建Difficulty对象
    for (int i = 0; i < dsList.length; i++) {
      if (i < levelList.length) {
        double value = dsList[i];
        String label;
        Color color;
        String type = overallSongType;

        // 谱面设计师和音符数据
        String? charter;
        NoteData? notes;

        // 如果有谱面详细数据，解析对应的设计师和音符信息
        if (chartsData != null && i < chartsData.length) {
          Map<String, dynamic> chartInfo = chartsData[i];

          // 解析谱面设计师
          charter = chartInfo['charter']?.toString();

          // 解析音符数据
          if (chartInfo.containsKey('notes') && chartInfo['notes'] is List) {
            List<dynamic> notesList = chartInfo['notes'];

            // 根据谱面类型（SD/DX）解析音符数量
            if (type == 'DX') {
              // DX谱面有5种音符: TAP(0), HOLD(1), SLIDE(2), TOUCH(3), BREAK(4)
              int tap = i < notesList.length ? notesList[0] ?? 0 : 0;
              int hold = notesList.length > 1 ? notesList[1] ?? 0 : 0;
              int slide = notesList.length > 2 ? notesList[2] ?? 0 : 0;
              int touch = notesList.length > 3 ? notesList[3] ?? 0 : 0;
              int breakNote = notesList.length > 4 ? notesList[4] ?? 0 : 0;

              // 计算总物量
              int total = tap + hold + slide + touch + breakNote;

              notes = NoteData(
                tap: tap,
                hold: hold,
                slide: slide,
                touch: touch,
                breakNote: breakNote,
                total: total,
              );
            } else {
              // 标准谱面有4种音符: TAP(0), HOLD(1), SLIDE(2), BREAK(3)
              int tap = i < notesList.length ? notesList[0] ?? 0 : 0;
              int hold = notesList.length > 1 ? notesList[1] ?? 0 : 0;
              int slide = notesList.length > 2 ? notesList[2] ?? 0 : 0;
              int breakNote = notesList.length > 3 ? notesList[3] ?? 0 : 0;

              // 计算总物量
              int total = tap + hold + slide + breakNote;

              notes = NoteData(
                tap: tap,
                hold: hold,
                slide: slide,
                touch: 0,
                breakNote: breakNote,
                total: total,
              );
            }
          }
        }

        // 根据索引确定标准难度名称和颜色，或处理宴会场等额外难度
        if (simplifiedCategory == '宴会场') {
          // 如果是宴会场歌曲
          // 宴会场歌曲的难度标签特殊处理
          if (i == 0) {
            label = '1P';
            color = Colors.blue; // 1P 可以使用蓝色
          } else if (i == 1) {
            label = '2P';
            color = Colors.red; // 2P 可以使用红色
          } else {
            label = levelList[i]; // 其他情况保留原有标签
            color = Colors.teal; // 默认颜色
          }
        } else {
          // 非宴会场歌曲保持原有逻辑
          if (i < standardDifficultyNames.length) {
            label = standardDifficultyNames[i];
            // 修正 Re:MASTER 的显示问题
            if (label.toLowerCase() == 're:master') {
              label = 'Re:Master';
            }
            switch (i) {
              case 0:
                color = Colors.green;
                break;
              case 1:
                color = Colors.orange;
                break;
              case 2:
                color = Colors.pinkAccent;
                break;
              case 3:
                color = Colors.purple;
                break;
              case 4:
                color = const Color(0xFFB476DB);
                break;
              default:
                color = Colors.grey;
            }
          } else {
            // 处理未知或额外的非宴会场难度
            label = levelList[i];
            color = Colors.grey;
          }
        }

        // 创建Difficulty对象并添加到列表
        difficulties.add(
          Difficulty(
            label: label,
            value: value,
            color: color,
            type: type,
            charter: charter,
            notes: notes,
          ),
        );
      } else {
        debugPrint(
          '警告: 歌曲$title的难度数据长度不一致。dsList: ${dsList.length}, levelList: ${levelList.length}。跳过剩余难度。',
        );
        break;
      }
    }

    // 根据Difficulty列表判断Song的ChartType
    String songChartType = '未知类型';
    if (json['type']?.toString() == 'SD') {
      songChartType = '标准谱面';
    } else if (json['type']?.toString() == 'DX') {
      songChartType = 'DX谱面';
    }
    if (simplifiedCategory == '宴会场') {
      songChartType = '宴会场';
    }

    return Song(
      id: songId,
      title: title,
      artist: artist,
      imageUrl: imageUrl,
      category: simplifiedCategory,
      gameVersion: simplifiedGameVersion,
      difficulties: difficulties,
      chartType: songChartType,
      alias: [],
      bpm: bpm,
    );
  }

  // 将柚子别名从 JSON 字符串合并到歌曲列表中。
  void mergeAliasFromJsonString(List<Song> songs, String aliasJsonString) {
    try {
      final decodedJson = jsonDecode(aliasJsonString);
      if (decodedJson is! Map || decodedJson['content'] is! List) {
        debugPrint('别名数据格式不正确，JSON不是预期的Map或不包含"content"键。');
        return;
      }

      final songsById = _indexSongs(songs, (song) => [song.id]);
      for (final rawItem in decodedJson['content'] as List) {
        if (rawItem is! Map || rawItem['Alias'] is! List) {
          debugPrint('别名列表元素格式不正确: $rawItem');
          continue;
        }
        final songId = rawItem['SongID']?.toString().trim() ?? '';
        _mergeAliases(songsById[songId] ?? const [], rawItem['Alias'] as List);
      }
    } catch (e) {
      debugPrint('解析或合并别名数据失败: $e');
    }
  }

  // 落雪使用其资源 ID；本地歌曲同时按原始 ID 和封面 ID 建立索引。
  void mergeLxnsAliasFromJsonString(List<Song> songs, String aliasJsonString) {
    try {
      final decodedJson = jsonDecode(aliasJsonString);
      if (decodedJson is! Map || decodedJson['aliases'] is! List) {
        debugPrint('落雪别名数据格式不正确，缺少 "aliases" 列表。');
        return;
      }

      final songsByLxnsId = _indexSongs(songs, (song) {
        return {song.id, normalizeSongIdForLxns(song.id, song.gameVersion)};
      });
      for (final rawItem in decodedJson['aliases'] as List) {
        if (rawItem is! Map || rawItem['aliases'] is! List) {
          debugPrint('落雪别名列表元素格式不正确: $rawItem');
          continue;
        }
        final songId = rawItem['song_id']?.toString().trim() ?? '';
        _mergeAliases(
          songsByLxnsId[songId] ?? const [],
          rawItem['aliases'] as List,
        );
      }
    } catch (e) {
      debugPrint('解析或合并落雪别名数据失败: $e');
    }
  }

  // DXRating 的 song_id 实际为歌曲标题，每一项只包含一个别名 name。
  void mergeDxRatingAliasFromJsonString(
    List<Song> songs,
    String aliasJsonString,
  ) {
    try {
      final decodedJson = jsonDecode(aliasJsonString);
      if (decodedJson is! List) {
        debugPrint('DXRating 别名数据格式不正确，根节点不是列表。');
        return;
      }

      final songsByTitle = _indexSongs(
        songs,
        (song) => [_normalizeAliasKey(song.title)],
      );
      for (final rawItem in decodedJson) {
        if (rawItem is! Map) {
          debugPrint('DXRating 别名列表元素格式不正确: $rawItem');
          continue;
        }
        final title = _normalizeAliasKey(rawItem['song_id']?.toString() ?? '');
        _mergeAliases(songsByTitle[title] ?? const [], [rawItem['name']]);
      }
    } catch (e) {
      debugPrint('解析或合并 DXRating 别名数据失败: $e');
    }
  }

  Map<String, List<Song>> _indexSongs(
    List<Song> songs,
    Iterable<String> Function(Song song) keysForSong,
  ) {
    final result = <String, List<Song>>{};
    for (final song in songs) {
      for (final key in keysForSong(song)) {
        if (key.isEmpty) {
          continue;
        }
        final matches = result.putIfAbsent(key, () => []);
        if (!matches.contains(song)) {
          matches.add(song);
        }
      }
    }
    return result;
  }

  void _mergeAliases(Iterable<Song> songs, Iterable<dynamic> aliases) {
    for (final song in songs) {
      final existingKeys = song.alias.map(_normalizeAliasKey).toSet();
      for (final rawAlias in aliases) {
        final alias = rawAlias?.toString().trim() ?? '';
        final aliasKey = _normalizeAliasKey(alias);
        if (aliasKey.isNotEmpty && existingKeys.add(aliasKey)) {
          song.alias.add(alias);
        }
      }
    }
  }

  String _normalizeAliasKey(String value) => value.trim().toLowerCase();

  // 将拟合定数数据应用到歌曲列表中
  void applyFitDataToSongs(List<Song> songs, String fitDataJsonString) {
    try {
      final Map<String, dynamic> fitData = jsonDecode(fitDataJsonString);

      if (!fitData.containsKey('charts')) {
        debugPrint('错误: 拟合定数数据中没有找到"charts"字段');
        return;
      }

      final Map<String, dynamic> charts = fitData['charts'];
      debugPrint('拟合定数数据包含 ${charts.length} 首歌曲的数据');

      int appliedCount = 0;
      for (var song in songs) {
        if (charts.containsKey(song.id)) {
          final List<dynamic> songFitValues = charts[song.id];

          for (int i = 0; i < song.difficulties.length; i++) {
            if (i < songFitValues.length) {
              final difficulty = song.difficulties[i];
              final dynamic fitValue = songFitValues[i]['fit_diff'];

              if (fitValue != null) {
                double parsedFitValue;
                try {
                  parsedFitValue = double.parse(fitValue.toString());
                } catch (e) {
                  debugPrint(
                    '警告: 无法解析歌曲${song.title}难度${difficulty.label}的拟合定数值"$fitValue": $e',
                  );
                  continue;
                }

                final updatedDifficulty = difficulty.copyWith(
                  fitValue: parsedFitValue,
                );

                song.difficulties[i] = updatedDifficulty;
                appliedCount++;
              }
            }
          }
        }
      }

      debugPrint('拟合定数数据已应用到歌曲列表中，共处理 $appliedCount 个难度');
    } catch (e) {
      debugPrint('解析或应用拟合定数数据失败: $e');
    }
  }

  // 对歌曲列表进行排序
  void sortSongs(List<Song> songs) {
    // 预处理，创建一个从标准歌曲标题到其ID的映射，用于快速查找
    final Map<String, String> titleToIdMap = {};
    for (var song in songs) {
      try {
        if (int.parse(song.id) <= 100000) {
          titleToIdMap[song.title] = song.id;
        }
      } catch (e) {
        // 忽略无法解析ID的歌曲
      }
    }

    // 检查宴会场歌曲是否能匹配到常规版
    bool isMatchedUtage(Song song) {
      try {
        final id = int.parse(song.id);
        if (id > 100000) {
          // 如果是宴会场歌曲
          if (song.title.length > 3) {
            final trimmedTitle = song.title.substring(3);
            return titleToIdMap.containsKey(trimmedTitle);
          }
        }
        return true; // 非宴会场歌曲或其他情况都视为匹配
      } catch (e) {
        return true;
      }
    }

    // 获取每首歌用于排序的"主ID"
    int getPrimarySortId(Song song) {
      try {
        final id = int.parse(song.id);
        if (id > 100000) {
          // 如果是宴会场歌曲
          if (song.title.length > 3) {
            final trimmedTitle = song.title.substring(3);
            if (titleToIdMap.containsKey(trimmedTitle)) {
              // 返回其对应的常规歌曲的ID作为主ID
              return int.parse(titleToIdMap[trimmedTitle]!);
            }
          }
          // 对于标题无法匹配到常规曲的宴会场歌曲，使用一个很大的值确保排到最后
          return 999999999;
        } else {
          // 常规歌曲使用自身ID作为主ID
          return id;
        }
      } catch (e) {
        return 0; // 解析失败的歌曲排在最前面
      }
    }

    songs.sort((a, b) {
      final isMatchedA = isMatchedUtage(a);
      final isMatchedB = isMatchedUtage(b);

      // 首先按匹配状态分组：匹配的在前，未匹配的宴会场在后
      if (isMatchedA && !isMatchedB) {
        return -1; // a在前
      }
      if (!isMatchedA && isMatchedB) {
        return 1; // b在前
      }

      final primaryIdA = getPrimarySortId(a);
      final primaryIdB = getPrimarySortId(b);

      // 在同一分组内，按主ID倒序排序
      final primaryCompare = primaryIdB.compareTo(primaryIdA);
      if (primaryCompare != 0) {
        return primaryCompare;
      }

      // 如果主ID相同，按真实ID升序排序（常规版在前，宴会场在后）
      try {
        final secondaryIdA = int.parse(a.id);
        final secondaryIdB = int.parse(b.id);
        return secondaryIdA.compareTo(secondaryIdB);
      } catch (e) {
        return 0;
      }
    });
  }
}
