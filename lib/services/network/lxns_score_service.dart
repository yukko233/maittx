import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:maittx/models/song.dart';
import 'package:maittx/services/song/song_parser_service.dart';

class LxnsApiException implements Exception {
  const LxnsApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

class LxnsPlayerProfile {
  const LxnsPlayerProfile({
    required this.name,
    required this.friendCode,
    this.avatarUrl,
  });

  final String name;
  final String friendCode;
  final String? avatarUrl;
}

class LxnsScoreConversionResult {
  const LxnsScoreConversionResult({
    required this.records,
    required this.skippedRecords,
  });

  final List<Map<String, dynamic>> records;
  final List<Map<String, dynamic>> skippedRecords;
}

class LxnsUploadResult {
  const LxnsUploadResult({
    required this.uploadedCount,
    required this.skippedCount,
  });

  final int uploadedCount;
  final int skippedCount;
}

class LxnsScoreService {
  LxnsScoreService({http.Client? client}) : _client = client ?? http.Client();

  static const String _baseUrl = 'https://maimai.lxns.net/api/v0';
  final http.Client _client;

  Future<LxnsPlayerProfile> fetchPlayerProfile(String apiToken) async {
    final response = await _client.get(
      Uri.parse('$_baseUrl/user/maimai/player'),
      headers: _headers(apiToken),
    );
    final data = _readData(response);
    if (data is! Map) {
      throw const LxnsApiException('落雪返回的玩家信息格式不正确');
    }

    final player = Map<String, dynamic>.from(data);
    final icon = player['icon'];
    final iconId = icon is Map ? icon['id']?.toString() : null;
    return LxnsPlayerProfile(
      name: player['name']?.toString() ?? '',
      friendCode: player['friend_code']?.toString() ?? '',
      avatarUrl:
          iconId == null || iconId.isEmpty
              ? null
              : SongParserService.buildIconUrl(iconId),
    );
  }

  Future<List<Map<String, dynamic>>> fetchNormalizedScores({
    required String apiToken,
    required List<Song> songs,
  }) async {
    final response = await _client.get(
      Uri.parse('$_baseUrl/user/maimai/player/scores'),
      headers: _headers(apiToken),
    );
    final data = _readData(response);
    if (data is! List) {
      throw const LxnsApiException('落雪返回的成绩格式不正确');
    }
    return normalizeFetchedScores(data, songs);
  }

  Future<LxnsUploadResult> uploadCapturedRecords({
    required String apiToken,
    required List<Map<String, dynamic>> records,
    required List<Song> songs,
  }) async {
    final converted = convertRecordsForUpload(records, songs);
    if (converted.records.isEmpty) {
      throw const LxnsApiException('没有可上传到落雪的有效成绩');
    }

    final response = await _client.post(
      Uri.parse('$_baseUrl/user/maimai/player/scores'),
      headers: _headers(apiToken),
      body: jsonEncode({'scores': converted.records}),
    );
    _readData(response, allowNullData: true);
    return LxnsUploadResult(
      uploadedCount: converted.records.length,
      skippedCount: converted.skippedRecords.length,
    );
  }

  static List<Map<String, dynamic>> normalizeFetchedScores(
    List<dynamic> scores,
    List<Song> songs,
  ) {
    return scores.whereType<Map>().map((rawScore) {
      final score = Map<String, dynamic>.from(rawScore);
      final levelIndex = _asInt(score['level_index']);
      final lxnsType = _normalizeLxnsType(score['type']);
      final song = _findSongByLxnsId(
        score['id']?.toString() ?? '',
        lxnsType,
        songs,
      );
      final difficulty =
          song != null &&
                  levelIndex >= 0 &&
                  levelIndex < song.difficulties.length
              ? song.difficulties[levelIndex]
              : null;

      return <String, dynamic>{
        'song_id': song?.id ?? score['id']?.toString() ?? '',
        'title': score['song_name']?.toString() ?? song?.title ?? '',
        'level': score['level']?.toString() ?? '',
        // 落雪的宴谱固定使用 level_index=0，但应用内首个宴谱难度叫 1P，
        // 不能按普通谱面映射成 Basic，否则歌曲详情页无法匹配成绩。
        'level_label': lxnsType == 'utage' ? '1P' : _levelLabel(levelIndex),
        'level_index': levelIndex,
        'achievements': _asDouble(score['achievements']),
        'fc': score['fc']?.toString() ?? '',
        'fs': score['fs']?.toString() ?? '',
        'dxScore': _asInt(score['dx_score']),
        'ds': difficulty?.value ?? _asDouble(score['level_value']),
        'rate': score['rate']?.toString() ?? '',
        'type': switch (lxnsType) {
          'standard' => 'SD',
          'utage' => 'UTAGE',
          _ => 'DX',
        },
      };
    }).toList();
  }

  static LxnsScoreConversionResult convertRecordsForUpload(
    List<Map<String, dynamic>> sourceRecords,
    List<Song> songs,
  ) {
    final records = <Map<String, dynamic>>[];
    final skipped = <Map<String, dynamic>>[];

    for (final source in sourceRecords) {
      final lxnsType = _normalizeLxnsType(source['type']);
      final song = _findSongForUpload(source, lxnsType, songs);
      final sourceLevelIndex = _asInt(source['level_index'], fallback: -1);
      final levelIndex = lxnsType == 'utage' ? 0 : sourceLevelIndex;
      final achievements = _asDouble(source['achievements']);
      if (song == null || levelIndex < 0 || achievements <= 0) {
        skipped.add({
          ...source,
          'reason': song == null ? '无法根据曲名、谱面类型或歌曲 ID 匹配落雪曲库 ID' : '难度或达成率无效',
        });
        continue;
      }

      final normalizedId =
          lxnsType == 'utage'
              ? song.id
              : SongParserService.normalizeSongIdForLxns(
                song.id,
                song.gameVersion,
              );
      final id = int.tryParse(normalizedId);
      if (id == null) {
        skipped.add({...source, 'reason': '歌曲 ID 无法转换为落雪曲库 ID'});
        continue;
      }

      final fc = source['fc']?.toString();
      final fs = source['fs']?.toString();
      records.add({
        'id': id,
        'type': lxnsType,
        'level_index': levelIndex,
        'achievements': achievements,
        'fc': fc == null || fc.isEmpty ? null : fc,
        'fs': fs == null || fs.isEmpty ? null : fs,
        'dx_score': _asInt(source['dxScore'] ?? source['dx_score']),
      });
    }

    return LxnsScoreConversionResult(records: records, skippedRecords: skipped);
  }

  dynamic _readData(http.Response response, {bool allowNullData = false}) {
    dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (_) {
      throw LxnsApiException(
        '落雪返回状态码 ${response.statusCode}: ${response.body}',
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message =
          decoded is Map ? decoded['message']?.toString() : response.body;
      throw LxnsApiException(
        '落雪返回状态码 ${response.statusCode}: ${message ?? response.body}',
      );
    }
    if (decoded is! Map) {
      throw const LxnsApiException('落雪返回了无法识别的响应');
    }
    if (decoded['success'] == false) {
      throw LxnsApiException(decoded['message']?.toString() ?? '落雪请求失败');
    }
    if (!allowNullData && !decoded.containsKey('data')) {
      throw const LxnsApiException('落雪响应缺少 data 字段');
    }
    return decoded['data'];
  }

  static Map<String, String> _headers(String token) => {
    'Content-Type': 'application/json',
    'X-User-Token': token,
  };

  static Song? _findSongForUpload(
    Map<String, dynamic> record,
    String lxnsType,
    List<Song> songs,
  ) {
    final sourceId = record['song_id']?.toString();
    if (sourceId != null && sourceId.isNotEmpty) {
      final direct =
          songs
              .where(
                (song) => song.id == sourceId && _supportsType(song, lxnsType),
              )
              .toList();
      if (direct.length == 1) return direct.single;

      final normalized =
          songs
              .where(
                (song) =>
                    SongParserService.normalizeSongIdForLxns(
                          song.id,
                          song.gameVersion,
                        ) ==
                        sourceId &&
                    _supportsType(song, lxnsType),
              )
              .toList();
      if (normalized.length == 1) return normalized.single;
    }

    final title = record['title']?.toString().trim();
    if (title == null || title.isEmpty) return null;
    final titleMatches =
        songs
            .where(
              (song) =>
                  song.title.trim() == title && _supportsType(song, lxnsType),
            )
            .toList();
    return titleMatches.length == 1 ? titleMatches.single : null;
  }

  static Song? _findSongByLxnsId(
    String lxnsId,
    String lxnsType,
    List<Song> songs,
  ) {
    final matches =
        songs
            .where(
              (song) =>
                  (lxnsType == 'utage'
                          ? song.id
                          : SongParserService.normalizeSongIdForLxns(
                            song.id,
                            song.gameVersion,
                          )) ==
                      lxnsId &&
                  _supportsType(song, lxnsType),
            )
            .toList();
    return matches.length == 1 ? matches.single : null;
  }

  static bool _supportsType(Song song, String lxnsType) {
    if (lxnsType == 'utage') {
      return song.chartType == '宴会场' || song.category == '宴会场';
    }
    final expectedType = lxnsType == 'standard' ? 'SD' : 'DX';
    return song.difficulties.any(
      (difficulty) => difficulty.type.toUpperCase() == expectedType,
    );
  }

  static String _normalizeLxnsType(dynamic value) {
    final type = value?.toString().toLowerCase() ?? '';
    if (type == 'utage' || type == '宴会场') return 'utage';
    return type == 'sd' || type == 'standard' ? 'standard' : 'dx';
  }

  static String _levelLabel(int levelIndex) => switch (levelIndex) {
    0 => 'Basic',
    1 => 'Advanced',
    2 => 'Expert',
    3 => 'Master',
    4 => 'Re:MASTER',
    10 => 'Utage',
    _ => '未知',
  };

  static int _asInt(dynamic value, {int fallback = 0}) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  static double _asDouble(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse(value?.toString() ?? '') ?? 0;
  }
}
