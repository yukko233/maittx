import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/services/song/song_search_service.dart';

void main() {
  group('歌曲关键词搜索', () {
    final song = Song(
      id: '11811',
      title: '测试歌曲',
      artist: '测试艺术家',
      imageUrl: '',
      category: '舞萌',
      gameVersion: 'DX2026',
      difficulties: const [
        Difficulty(label: 'Basic', value: 1, color: Colors.green, type: 'DX'),
      ],
      chartType: 'DX谱面',
      alias: ['官方别名', 'MixedCaseAlias'],
    );

    test('支持标题、艺术家、ID和官方别名', () {
      expect(songMatchesKeyword(song, '测试歌曲'), isTrue);
      expect(songMatchesKeyword(song, '艺术家'), isTrue);
      expect(songMatchesKeyword(song, '11811'), isTrue);
      expect(songMatchesKeyword(song, '官方别名'), isTrue);
      expect(songMatchesKeyword(song, 'mixedcase'), isTrue);
    });

    test('支持自定义别名且忽略大小写', () {
      expect(
        songMatchesKeyword(
          song,
          'CUSTOM',
          customAliases: const ['custom alias'],
        ),
        isTrue,
      );
    });

    test('无匹配条件时返回 false', () {
      expect(songMatchesKeyword(song, '不存在'), isFalse);
    });
  });
}
