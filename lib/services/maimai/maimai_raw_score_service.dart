import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class MaimaiRawScoreService {
  static const String rawUserMusicFileName = 'wahlap_raw_user_music.json';

  Future<Map<String, int>> loadPlayCounts() async {
    try {
      final directory = await getApplicationDocumentsDirectory();
      final file = File(p.join(directory.path, rawUserMusicFileName));
      if (!await file.exists()) {
        return const {};
      }

      final decoded = jsonDecode(await file.readAsString());
      final records = _extractRecords(decoded);
      final playCounts = <String, int>{};
      for (final record in records) {
        final musicId = _toInt(record['musicId']);
        final level = _toInt(record['level']);
        final playCount = _toInt(record['playCount']);
        if (musicId == null || level == null || playCount == null) {
          continue;
        }
        if (playCount <= 0) {
          continue;
        }
        playCounts[keyFor(musicId.toString(), level)] = playCount;
      }
      return playCounts;
    } catch (e) {
      debugPrint('MaimaiRawScoreService: 读取原始成绩 playCount 失败: $e');
      return const {};
    }
  }

  String keyFor(String musicId, int levelIndex) => '$musicId:$levelIndex';

  List<Map<String, dynamic>> _extractRecords(dynamic decoded) {
    if (decoded is Map<String, dynamic>) {
      final records = decoded['records'];
      if (records is List) {
        return records.whereType<Map>().map(_toStringDynamicMap).toList();
      }
    }
    if (decoded is List) {
      return decoded.whereType<Map>().map(_toStringDynamicMap).toList();
    }
    return const [];
  }

  Map<String, dynamic> _toStringDynamicMap(Map<dynamic, dynamic> map) {
    return map.map((key, value) => MapEntry(key.toString(), value));
  }

  int? _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }
}
