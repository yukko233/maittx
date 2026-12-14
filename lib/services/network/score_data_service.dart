import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:maittx/models/score_source.dart';
import 'package:maittx/models/user_info.dart';
import 'package:maittx/services/network/lxns_score_service.dart';
import 'package:maittx/services/song/song_service.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ScoreRefreshResult {
  const ScoreRefreshResult({required this.source, required this.recordCount});

  final ScoreSource source;
  final int recordCount;
}

class ScoreDataService {
  ScoreDataService({
    http.Client? client,
    LxnsScoreService? lxnsScoreService,
    SongService? songService,
  }) : _client = client ?? http.Client(),
       _lxnsScoreService = lxnsScoreService ?? LxnsScoreService(client: client),
       _songService = songService ?? SongService();

  static const String _divingFishRecordsUrl =
      'https://www.diving-fish.com/api/maimaidxprober/player/records';
  static const String refreshTimestampKey =
      'last_user_records_refresh_timestamp';
  static const String recordsSourceKey = 'user_records_score_source';

  final http.Client _client;
  final LxnsScoreService _lxnsScoreService;
  final SongService _songService;

  Future<ScoreRefreshResult> refreshSelectedRecords(UserInfo userInfo) {
    return refreshRecords(source: userInfo.scoreSource, userInfo: userInfo);
  }

  Future<ScoreRefreshResult> refreshRecords({
    required ScoreSource source,
    required UserInfo userInfo,
  }) async {
    final List<Map<String, dynamic>> records;
    switch (source) {
      case ScoreSource.divingFish:
        final token = userInfo.divingFishImportToken;
        if (token == null || token.isEmpty) {
          throw Exception('未设置水鱼 Import-Token');
        }
        records = await _fetchDivingFishRecords(token);
      case ScoreSource.lxns:
        final token = userInfo.lxnsApiToken;
        if (token == null || token.isEmpty) {
          throw Exception('未设置落雪个人 API 密钥');
        }
        final songs = await _songService.loadSongs();
        records = await _lxnsScoreService.fetchNormalizedScores(
          apiToken: token,
          songs: songs,
        );
    }

    await _saveRecords(records, source);
    return ScoreRefreshResult(source: source, recordCount: records.length);
  }

  Future<List<Map<String, dynamic>>> _fetchDivingFishRecords(
    String importToken,
  ) async {
    final response = await _client.get(
      Uri.parse(_divingFishRecordsUrl),
      headers: {
        'Import-Token': importToken,
        'Content-Type': 'application/json',
      },
    );
    if (response.statusCode != 200) {
      throw Exception('水鱼返回状态码 ${response.statusCode}: ${response.body}');
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map || decoded['records'] is! List) {
      throw Exception('水鱼返回的成绩格式不正确');
    }
    return (decoded['records'] as List)
        .whereType<Map>()
        .map((record) => Map<String, dynamic>.from(record))
        .toList();
  }

  Future<void> _saveRecords(
    List<Map<String, dynamic>> records,
    ScoreSource source,
  ) async {
    final directory = await getApplicationDocumentsDirectory();
    final file = File(p.join(directory.path, 'user_records.json'));
    await file.writeAsString(jsonEncode(records));

    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
      refreshTimestampKey,
      DateTime.now().millisecondsSinceEpoch,
    );
    await prefs.setString(recordsSourceKey, source.storageValue);
    debugPrint(
      'ScoreDataService: 已保存 ${records.length} 条${source.label}成绩到 ${file.path}',
    );
  }

  Future<bool> hasCurrentSourceCache(ScoreSource source) async {
    final prefs = await SharedPreferences.getInstance();
    final cachedSource = prefs.getString(recordsSourceKey);
    if (cachedSource != source.storageValue) return false;
    final directory = await getApplicationDocumentsDirectory();
    return File(p.join(directory.path, 'user_records.json')).exists();
  }

  Future<List<dynamic>> loadCachedRecords() async {
    final directory = await getApplicationDocumentsDirectory();
    final file = File(p.join(directory.path, 'user_records.json'));
    if (!await file.exists()) return const [];
    final decoded = jsonDecode(await file.readAsString());
    return decoded is List ? decoded : const [];
  }

  static Future<void> clearLocalRecordsCache() async {
    final directory = await getApplicationDocumentsDirectory();
    final file = File(p.join(directory.path, 'user_records.json'));
    if (await file.exists()) await file.delete();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(refreshTimestampKey);
    await prefs.remove(recordsSourceKey);
  }
}
