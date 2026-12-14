import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/services/network/lxns_score_service.dart';

void main() {
  group('落雪成绩格式转换', () {
    final songs = [
      _song(id: '834', title: '同一首歌', type: 'SD', ds: 13.4),
      _song(id: '10834', title: '同一首歌', type: 'DX', ds: 13.7),
      _song(id: '100998', title: '宴会歌曲', type: 'DX', ds: 14.0, isUtage: true),
    ];

    test('下载成绩时按落雪 ID 和谱面类型还原应用歌曲 ID 与定数', () {
      final records = LxnsScoreService.normalizeFetchedScores([
        {
          'id': 834,
          'song_name': '同一首歌',
          'level': '13+',
          'level_index': 3,
          'achievements': 100.1234,
          'fc': 'ap',
          'fs': null,
          'dx_score': 1234,
          'rate': 'sssp',
          'type': 'dx',
        },
      ], songs);

      expect(records.single['song_id'], '10834');
      expect(records.single['ds'], 13.7);
      expect(records.single['level_label'], 'Master');
      expect(records.single['dxScore'], 1234);
      expect(records.single['fs'], '');
    });

    test('上传成绩时转换字段并复用歌曲 ID 归一化规则', () {
      final result = LxnsScoreService.convertRecordsForUpload([
        {
          'title': '同一首歌',
          'type': 'DX',
          'level_index': 3,
          'achievements': 99.8765,
          'fc': '',
          'fs': 'fsd',
          'dxScore': 1000,
        },
      ], songs);

      expect(result.skippedRecords, isEmpty);
      expect(result.records.single, {
        'id': 834,
        'type': 'dx',
        'level_index': 3,
        'achievements': 99.8765,
        'fc': null,
        'fs': 'fsd',
        'dx_score': 1000,
      });
    });

    test('下载宴谱成绩时映射为详情页使用的 1P 难度', () {
      final records = LxnsScoreService.normalizeFetchedScores([
        {
          'id': 100998,
          'song_name': '宴会歌曲',
          'level': '14?',
          'level_index': 0,
          'achievements': 96.8296,
          'dx_score': 1625,
          'type': 'utage',
        },
      ], songs);

      expect(records.single['song_id'], '100998');
      expect(records.single['type'], 'UTAGE');
      expect(records.single['level_index'], 0);
      expect(records.single['level_label'], '1P');
      expect(records.single['achievements'], 96.8296);
      expect(records.single['dxScore'], 1625);
    });

    test('无法唯一匹配歌曲时跳过，避免上传到错误曲目', () {
      final duplicateSongs = [
        ...songs,
        _song(id: '11834', title: '同一首歌', type: 'DX', ds: 14.0),
      ];
      final result = LxnsScoreService.convertRecordsForUpload([
        {
          'title': '同一首歌',
          'type': 'DX',
          'level_index': 3,
          'achievements': 100.0,
        },
      ], duplicateSongs);

      expect(result.records, isEmpty);
      expect(result.skippedRecords, hasLength(1));
    });

    test('宴会场保留六位 ID，并按文档将难度设为 0', () {
      final result = LxnsScoreService.convertRecordsForUpload([
        {
          'song_id': 100998,
          'title': '宴会歌曲',
          'type': 'utage',
          'level_index': 10,
          'achievements': 100.0,
          'dxScore': 999,
        },
      ], songs);

      expect(result.skippedRecords, isEmpty);
      expect(result.records.single['id'], 100998);
      expect(result.records.single['type'], 'utage');
      expect(result.records.single['level_index'], 0);
    });
  });

  test('个人 API 使用 X-User-Token 并解析玩家信息', () async {
    late http.Request capturedRequest;
    final client = MockClient((request) async {
      capturedRequest = request;
      return http.Response(
        jsonEncode({
          'success': true,
          'code': 200,
          'data': {
            'name': '落雪玩家',
            'friend_code': 123456789012345,
            'icon': {'id': 200201},
          },
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });

    final profile = await LxnsScoreService(
      client: client,
    ).fetchPlayerProfile('secret-token');

    expect(capturedRequest.headers['X-User-Token'], 'secret-token');
    expect(profile.name, '落雪玩家');
    expect(profile.friendCode, '123456789012345');
    expect(
      profile.avatarUrl,
      'https://assets2.lxns.net/maimai/icon/200201.png',
    );
  });

  test('成绩上传使用个人 API 的 scores 包装格式', () async {
    late http.Request capturedRequest;
    final client = MockClient((request) async {
      capturedRequest = request;
      return http.Response(
        jsonEncode({'success': true, 'code': 200, 'data': null}),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final service = LxnsScoreService(client: client);

    final result = await service.uploadCapturedRecords(
      apiToken: 'secret-token',
      records: [
        {
          'title': '同一首歌',
          'type': 'SD',
          'level_index': 3,
          'achievements': 100.0,
          'dxScore': 1200,
          'fc': 'fc',
          'fs': '',
        },
      ],
      songs: [_song(id: '834', title: '同一首歌', type: 'SD', ds: 13.4)],
    );

    expect(capturedRequest.method, 'POST');
    expect(capturedRequest.headers['X-User-Token'], 'secret-token');
    final body = jsonDecode(capturedRequest.body) as Map<String, dynamic>;
    expect(body['scores'], [
      {
        'id': 834,
        'type': 'standard',
        'level_index': 3,
        'achievements': 100.0,
        'fc': 'fc',
        'fs': null,
        'dx_score': 1200,
      },
    ]);
    expect(result.uploadedCount, 1);
    expect(result.skippedCount, 0);
  });
}

Song _song({
  required String id,
  required String title,
  required String type,
  required double ds,
  bool isUtage = false,
}) {
  return Song(
    id: id,
    title: title,
    artist: '',
    imageUrl: '',
    category: isUtage ? '宴会场' : '舞萌',
    gameVersion: 'DX2020',
    difficulties: [
      Difficulty(label: 'Basic', value: 1, color: Colors.green, type: type),
      Difficulty(label: 'Advanced', value: 2, color: Colors.orange, type: type),
      Difficulty(label: 'Expert', value: 3, color: Colors.red, type: type),
      Difficulty(label: 'Master', value: ds, color: Colors.purple, type: type),
    ],
    chartType:
        isUtage
            ? '宴会场'
            : type == 'SD'
            ? '标准谱面'
            : 'DX谱面',
    alias: const [],
  );
}
