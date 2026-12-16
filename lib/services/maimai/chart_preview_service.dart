import 'dart:io';
import 'dart:async';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/services/song/song_parser_service.dart';

class ChartPreviewException implements Exception {
  final String message;

  const ChartPreviewException(this.message);

  @override
  String toString() => message;
}

class ChartPreviewRequest {
  final int chartId;
  final int difficulty;
  final String difficultyLabel;
  final bool isUtage;

  const ChartPreviewRequest({
    required this.chartId,
    required this.difficulty,
    required this.difficultyLabel,
    this.isUtage = false,
  });

  // 宴会场（Utage）谱面在 LXNS 谱面文件中的段号：
  // 1P 谱面为 &inote_2=，2P 谱面为 &inote_102=（不是普通谱的 difficulty + 2）。
  int get inoteNumber =>
      isUtage ? (difficulty == 1 ? 102 : 2) : difficulty + 2;

  String get chartUrl => 'https://assets2.lxns.net/maimai/chart/$chartId.txt';

  String get musicUrl =>
      'https://assets2.lxns.net/maimai/music/${chartId % 10000}.mp3';

  factory ChartPreviewRequest.fromSong(Song song, Difficulty chartDifficulty) {
    final rawId = int.tryParse(song.id);
    if (rawId == null) {
      throw const ChartPreviewException('歌曲 ID 无效，无法预览谱面');
    }

    final isUtage = song.category == '宴会场';
    late final int chartId;
    late final int difficulty;

    if (isUtage) {
      chartId = rawId;
      difficulty = chartDifficulty.label.toUpperCase().contains('2P') ? 1 : 0;
    } else {
      final normalizedId = int.tryParse(
        SongParserService.normalizeSongIdForLxns(song.id, song.gameVersion),
      );
      if (normalizedId == null) {
        throw const ChartPreviewException('歌曲 ID 转换失败，无法预览谱面');
      }
      chartId =
          chartDifficulty.type.toUpperCase() == 'DX'
              ? normalizedId + 10000
              : normalizedId;
      difficulty = _normalDifficulty(chartDifficulty.label);
    }

    return ChartPreviewRequest(
      chartId: chartId,
      difficulty: difficulty,
      difficultyLabel: chartDifficulty.label,
      isUtage: isUtage,
    );
  }

  static int _normalDifficulty(String label) {
    switch (label.toLowerCase().replaceAll(' ', '')) {
      case 'basic':
        return 0;
      case 'advanced':
        return 1;
      case 'expert':
        return 2;
      case 'master':
        return 3;
      case 're:master':
      case 'remaster':
        return 4;
      default:
        throw ChartPreviewException('不支持的谱面难度：$label');
    }
  }
}

class ChartPreviewService {
  static const int _maximumChartBytes = 4 * 1024 * 1024;

  final BaseCacheManager _cacheManager;

  ChartPreviewService({BaseCacheManager? cacheManager})
    : _cacheManager = cacheManager ?? DefaultCacheManager();

  Future<String> loadChart(ChartPreviewRequest request) async {
    try {
      final File file = await _cacheManager
          .getSingleFile(request.chartUrl)
          .timeout(const Duration(seconds: 20));
      if (await file.length() > _maximumChartBytes) {
        throw const ChartPreviewException('谱面文件过大，已停止加载');
      }

      var text = await file.readAsString();
      if (text.startsWith('\ufeff')) {
        text = text.substring(1);
      }
      if (text.trim().isEmpty) {
        throw const ChartPreviewException('谱面文件为空');
      }

      final marker = '&inote_${request.inoteNumber}=';
      final hasInote = RegExp(
        r'^\s*&inote_\d+=',
        multiLine: true,
      ).hasMatch(text);
      if (hasInote && !text.toLowerCase().contains(marker)) {
        throw ChartPreviewException(
          '该文件不包含 ${request.difficultyLabel} 谱面（$marker）',
        );
      }
      return text;
    } on ChartPreviewException {
      rethrow;
    } catch (error) {
      throw ChartPreviewException('谱面下载失败：$error');
    }
  }
}
