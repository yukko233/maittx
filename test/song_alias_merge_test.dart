import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/services/song/song_parser_service.dart';

void main() {
  group('歌曲别名源合并', () {
    test('落雪复用封面 ID，并与柚子和 DXRating 去重合并', () {
      final songs = [
        _song(
          id: '11001',
          title: 'BLACK ROSE',
          version: 'DX2020',
          aliases: ['已有', 'Same'],
        ),
        _song(id: '1020', title: 'Technicians High', version: 'DX2020'),
        _song(id: '11020', title: 'Technicians High', version: 'DX2020'),
        _song(id: '100998', title: '[宴]Oshama Scramble!', version: 'DX2026'),
        _song(id: '8', title: 'True Love Song', version: 'maimai'),
        _song(id: '18', title: 'Love You', version: 'maimai'),
      ];
      final parser = SongParserService();

      parser.mergeAliasFromJsonString(
        songs,
        jsonEncode({
          'content': [
            {
              'SongID': 11001,
              'Alias': ['已有', '柚子', ' SAME '],
            },
          ],
        }),
      );
      parser.mergeLxnsAliasFromJsonString(
        songs,
        jsonEncode({
          'aliases': [
            {
              'song_id': 1001,
              'aliases': ['柚子', '落雪', '  '],
            },
            {
              'song_id': 1020,
              'aliases': ['双版本'],
            },
            {
              'song_id': 100998,
              'aliases': ['宴会'],
            },
            {
              'song_id': 8,
              'aliases': ['真爱'],
            },
          ],
        }),
      );
      parser.mergeDxRatingAliasFromJsonString(
        songs,
        jsonEncode([
          {'song_id': 'BLACK ROSE', 'name': '落雪'},
          {'song_id': 'BLACK ROSE', 'name': 'DXRating'},
          {'song_id': 'BLACK ROSE', 'name': 'dxrating'},
          {'song_id': 'Technicians High', 'name': '标题源'},
          {'song_id': '不存在的歌曲', 'name': '不应写入'},
        ]),
      );

      expect(songs[0].alias, ['已有', 'Same', '柚子', '落雪', 'DXRating']);
      expect(songs[1].alias, ['双版本', '标题源']);
      expect(songs[2].alias, ['双版本', '标题源']);
      expect(songs[3].alias, ['宴会']);
      expect(songs[4].alias, ['真爱']);
      expect(songs[5].alias, isEmpty);
    });

    test('封面和落雪共用同一套 ID 归一化规则', () {
      expect(
        SongParserService.normalizeSongIdForLxns('11001', 'DX2020'),
        '1001',
      );
      expect(
        SongParserService.normalizeSongIdForLxns('10625', 'DX2020'),
        '625',
      );
      expect(
        SongParserService.normalizeSongIdForLxns('100998', 'DX2026'),
        '998',
      );
      expect(SongParserService.normalizeSongIdForLxns('417', 'DX2020'), '417');
      expect(
        SongParserService.normalizeSongIdForLxns('11001', 'Finale'),
        '11001',
      );
    });
  });
}

Song _song({
  required String id,
  required String title,
  required String version,
  List<String> aliases = const [],
}) {
  return Song(
    id: id,
    title: title,
    artist: '',
    imageUrl: '',
    category: '舞萌',
    gameVersion: version,
    difficulties: const [
      Difficulty(label: 'Basic', value: 1, color: Colors.green, type: 'DX'),
    ],
    chartType: 'DX谱面',
    alias: List.of(aliases),
  );
}
