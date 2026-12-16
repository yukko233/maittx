import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/models/song.dart';

void main() {
  group('宴会场谱面定数显示', () {
    test('formatUtageDifficultyValue 将 .0 显示为整数?、.7 显示为整数+?', () {
      expect(formatUtageDifficultyValue(13.0), '13?');
      expect(formatUtageDifficultyValue(13.7), '13+?');
      expect(formatUtageDifficultyValue(14.0), '14?');
      expect(formatUtageDifficultyValue(14.7), '14+?');
    });

    test('宴会场歌曲按问号标级显示，普通歌曲保持带小数点的定数', () {
      final utageSong = Song(
        id: '100022',
        title: '[宴]In Chaos',
        artist: 'test',
        imageUrl: '',
        category: '宴会场',
        gameVersion: 'DX2024',
        difficulties: const [
          Difficulty(
            label: '1P',
            value: 14.7,
            color: Colors.blue,
            type: 'DX',
          ),
          Difficulty(
            label: '2P',
            value: 14.0,
            color: Colors.red,
            type: 'DX',
          ),
        ],
        chartType: '宴会场',
        alias: const [],
      );
      expect(utageSong.isUtage, isTrue);
      expect(
        utageSong.difficultyDisplayValue(utageSong.difficulties[0]),
        '14+?',
      );
      expect(
        utageSong.difficultyDisplayValue(utageSong.difficulties[1]),
        '14?',
      );

      final normalSong = Song(
        id: '8',
        title: '普通曲',
        artist: 'test',
        imageUrl: '',
        category: '舞萌',
        gameVersion: 'DX2024',
        difficulties: const [
          Difficulty(
            label: 'Master',
            value: 13.7,
            color: Colors.purple,
            type: 'DX',
          ),
        ],
        chartType: 'DX谱面',
        alias: const [],
      );
      expect(normalSong.isUtage, isFalse);
      expect(
        normalSong.difficultyDisplayValue(normalSong.difficulties[0]),
        '13.7',
      );
    });

    test('chartType 为宴会场时同样视作宴会场歌曲', () {
      final song = Song(
        id: '100001',
        title: '[宴]test',
        artist: 'test',
        imageUrl: '',
        category: '舞萌',
        gameVersion: 'DX2024',
        difficulties: const [],
        chartType: '宴会场',
        alias: const [],
      );
      expect(song.isUtage, isTrue);
    });
  });
}
