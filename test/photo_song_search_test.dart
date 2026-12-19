import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/services/song/cover_vector_store.dart';
import 'package:maittx/services/song/photo_song_ocr_matcher.dart';
import 'package:maittx/services/song/photo_song_search_service.dart';

Song _makeSong({
  required String id,
  required String title,
  required String artist,
  required String imageUrl,
  String? bpm,
  List<String> alias = const [],
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    imageUrl: imageUrl,
    category: '舞萌',
    gameVersion: 'DX2025',
    difficulties: const [],
    chartType: 'DX',
    alias: alias,
    bpm: bpm,
  );
}

void main() {
  final sampleSongs = <Song>[
    _makeSong(
      id: '1001',
      title: 'CIRCLE CAMPAIGN',
      artist: 'サツキ feat.天音かなた',
      imageUrl: 'https://example.com/cover/1001.png',
      bpm: '182',
      alias: ['圆圈活动'],
    ),
    _makeSong(
      id: '1002',
      title: '地獄',
      artist: '某曲师A',
      imageUrl: 'https://example.com/cover/1002.png',
      bpm: '160',
    ),
    _makeSong(
      id: '1003',
      title: 'シスターシスター',
      artist: '某曲师B',
      imageUrl: 'https://example.com/cover/1003.png',
      bpm: '145',
    ),
    _makeSong(
      id: '1004',
      title: '千本桜',
      artist: '黒うさP',
      imageUrl: 'https://example.com/cover/1004.png',
      bpm: '154',
      alias: ['千本樱'],
    ),
  ];

  group('PhotoSongOcrMatcher', () {
    test('能从舞萌选曲界面多卡片文本中过滤噪点、提取 BPM 并优先锁定居中选中歌曲', () {
      const imageSize = Size(1000, 1800);
      final lines = <OcrTextLine>[
        const OcrTextLine(
          text: '可用点数 24',
          boundingBox: Rect.fromLTWH(750, 20, 200, 40),
          imageSize: imageSize,
        ),
        const OcrTextLine(
          text: '舞萌',
          boundingBox: Rect.fromLTWH(450, 950, 100, 50),
          imageSize: imageSize,
        ),
        const OcrTextLine(
          text: 'BASIC 初级 等级 4',
          boundingBox: Rect.fromLTWH(380, 1380, 240, 40),
          imageSize: imageSize,
        ),
        const OcrTextLine(
          text: 'CIRCLE CAMPAIGN',
          boundingBox: Rect.fromLTWH(380, 1430, 240, 40),
          imageSize: imageSize,
        ),
        const OcrTextLine(
          text: 'サツキ feat.天音かなた',
          boundingBox: Rect.fromLTWH(400, 1475, 200, 30),
          imageSize: imageSize,
        ),
        const OcrTextLine(
          text: 'BPM 182',
          boundingBox: Rect.fromLTWH(520, 1520, 100, 25),
          imageSize: imageSize,
        ),
        // 右侧相邻小卡片干扰
        const OcrTextLine(
          text: '地獄',
          boundingBox: Rect.fromLTWH(680, 1380, 80, 30),
          imageSize: imageSize,
        ),
        const OcrTextLine(
          text: 'シスターシスター',
          boundingBox: Rect.fromLTWH(840, 1380, 120, 30),
          imageSize: imageSize,
        ),
      ];

      final outcome = PhotoSongOcrMatcher.matchSongs(
        lines: lines,
        songs: sampleSongs,
      );

      expect(outcome.detectedBpm, 182);
      expect(outcome.candidates, isNotEmpty);
      expect(outcome.candidates.first.song.id, '1001');
      expect(outcome.candidates.first.artistConfirmed, isTrue);
      expect(outcome.candidates.first.bpmMatched, isTrue);
    });

    test('支持错字容错、全半角与中日异体字归一化匹配', () {
      final outcome1 = PhotoSongOcrMatcher.matchSongs(
        lines: const [OcrTextLine(text: 'C1RCLE CAMPA1GN')],
        songs: sampleSongs,
      );
      expect(outcome1.candidates, isNotEmpty);
      expect(outcome1.candidates.first.song.id, '1001');

      final outcome2 = PhotoSongOcrMatcher.matchSongs(
        lines: const [OcrTextLine(text: '千本樱')],
        songs: sampleSongs,
      );
      expect(outcome2.candidates, isNotEmpty);
      expect(outcome2.candidates.first.song.id, '1004');
    });
  });

  group('CoverVectorIndexStore', () {
    test('Int8 量化存储、二进制序列化往返及多视角 Top-K 检索准确', () {
      final store = CoverVectorIndexStore(modelVersion: 1);
      final v1 = Float32List.fromList([1.0, 0.2, -0.3, 0.5, 0.1, -0.4, 0.8, 0.0]);
      final v2 = Float32List.fromList([-0.9, 0.1, 0.7, -0.2, 0.4, 0.3, -0.6, 0.2]);

      store.putVector('https://example.com/cover/1001.png', v1);
      store.putVector('https://example.com/cover/1002.png', v2);

      final encoded = store.encodeToBytes();
      final reloaded = CoverVectorIndexStore(modelVersion: 1);
      expect(reloaded.decodeFromBytes(encoded), isTrue);
      expect(reloaded.length, 2);
      expect(reloaded.embeddingDim, 8);

      // 模型版本号不匹配时应拒绝加载
      final mismatched = CoverVectorIndexStore(modelVersion: 2);
      expect(mismatched.decodeFromBytes(encoded), isFalse);

      // 多视角查询（第一个视角无关，第二个视角接近 v1）
      final noisyView = Float32List.fromList([0.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0]);
      final nearV1 = Float32List.fromList([0.98, 0.19, -0.28, 0.51, 0.11, -0.39, 0.79, 0.02]);

      final hits = reloaded.searchTopK([noisyView, nearV1], topK: 5);
      expect(hits, isNotEmpty);
      expect(hits.first.imageUrl, 'https://example.com/cover/1001.png');
      expect(hits.first.similarity, greaterThan(0.98));
    });
  });

  group('PhotoSongSearchService.fuseResults', () {
    test('双路同时命中置顶，且纯封面无文字场景也能正确返回候选', () {
      final ocrOutcome = PhotoSongOcrMatcher.matchSongs(
        lines: const [OcrTextLine(text: 'CIRCLE CAMPAIGN')],
        songs: sampleSongs,
      );

      final fusedBoth = PhotoSongSearchService.fuseResults(
        songs: sampleSongs,
        ocrOutcome: ocrOutcome,
        coverMatches: const [
          CoverVectorMatch(
            imageUrl: 'https://example.com/cover/1001.png',
            similarity: 0.78,
          ),
          CoverVectorMatch(
            imageUrl: 'https://example.com/cover/1002.png',
            similarity: 0.75,
          ),
        ],
      );

      expect(fusedBoth.first.song.id, '1001');
      expect(fusedBoth.first.source, PhotoMatchSource.both);

      // 纯封面场景（无 OCR 结果）
      final fusedCoverOnly = PhotoSongSearchService.fuseResults(
        songs: sampleSongs,
        ocrOutcome: const OcrSearchOutcome(
          candidates: [],
          cleanedLines: [],
          detectedBpm: 154,
          suggestedQuery: '',
        ),
        coverMatches: const [
          CoverVectorMatch(
            imageUrl: 'https://example.com/cover/1004.png',
            similarity: 0.72,
          ),
        ],
      );

      expect(fusedCoverOnly, hasLength(1));
      expect(fusedCoverOnly.first.song.id, '1004');
      expect(fusedCoverOnly.first.source, PhotoMatchSource.cover);
      expect(fusedCoverOnly.first.bpmMatched, isTrue);
    });

    test('同曲师沾边+低封面分不会反超「歌名+曲师+BPM」强命中的真实目标曲', () {
      final regressionSongs = <Song>[
        _makeSong(
          id: '2001',
          title: 'インターネットサバイバー',
          artist: 'あやぽんず＊ feat.ビートまりお',
          imageUrl: 'https://example.com/cover/2001.png',
          bpm: '200',
        ),
        _makeSong(
          id: '2002',
          title: '人間が大好きなこわれた妖怪の唄',
          artist: 'ビートまりお',
          imageUrl: 'https://example.com/cover/2002.png',
          bpm: '55',
        ),
      ];

      final ocrOutcome = PhotoSongOcrMatcher.matchSongs(
        lines: const [
          OcrTextLine(text: '人間が大好きなこわれ'),
          OcrTextLine(text: 'ビートまりお'),
          OcrTextLine(text: 'BPM 55'),
        ],
        songs: regressionSongs,
      );

      final fused = PhotoSongSearchService.fuseResults(
        songs: regressionSongs,
        ocrOutcome: ocrOutcome,
        coverMatches: const [
          // 模拟干扰曲在封面路拿到一个中等噪声分，而目标曲未进入封面 Top-K
          CoverVectorMatch(
            imageUrl: 'https://example.com/cover/2001.png',
            similarity: 0.62,
          ),
        ],
      );

      expect(fused, isNotEmpty);
      expect(fused.first.song.id, '2002');
      expect(fused.first.source, PhotoMatchSource.ocr);
      expect(fused.first.combinedScore, greaterThan(0.90));
      // 仅曲师名沾边的干扰曲不应被标记为“双命中”
      final distractor = fused.firstWhere((c) => c.song.id == '2001');
      expect(distractor.source, isNot(PhotoMatchSource.both));
      expect(distractor.combinedScore, lessThan(fused.first.combinedScore));
    });

    test('特殊符号歌名（如 ∀）可被保留匹配，且「曲师+BPM」强命中高于一般封面噪点', () {
      final specialSongs = <Song>[
        _makeSong(
          id: '3001',
          title: '∀',
          artist: 'ああああ',
          imageUrl: 'https://example.com/cover/3001.png',
          bpm: '245',
        ),
        _makeSong(
          id: '3002',
          title: 'Sweets×Sweets',
          artist: 'Team-D',
          imageUrl: 'https://example.com/cover/3002.png',
          bpm: '140',
        ),
      ];

      // 1. 直接识别出特殊符号 ∀ 也能命中
      final directSymbol = PhotoSongOcrMatcher.matchSongs(
        lines: const [OcrTextLine(text: '∀')],
        songs: specialSongs,
      );
      expect(directSymbol.candidates, isNotEmpty);
      expect(directSymbol.candidates.first.song.id, '3001');

      // 2. 即使 OCR 漏掉了 ∀，仅靠「曲师 ああああ + BPM 245」也能稳压 0.77 封面噪声
      final artistBpmOnly = PhotoSongOcrMatcher.matchSongs(
        lines: const [
          OcrTextLine(text: 'ああああ'),
          OcrTextLine(text: 'BPM 245'),
        ],
        songs: specialSongs,
      );
      final fused = PhotoSongSearchService.fuseResults(
        songs: specialSongs,
        ocrOutcome: artistBpmOnly,
        coverMatches: const [
          CoverVectorMatch(
            imageUrl: 'https://example.com/cover/3002.png',
            similarity: 0.80,
          ),
        ],
      );
      expect(fused.first.song.id, '3001');
      expect(fused.first.bpmMatched, isTrue);
    });

    test('mapScreenRectToPhotoRect 能将 20:9 屏幕上的 1:1 正方形框精准映射为 4:3 照片上的 1:1 正方形', () {
      // 模拟 1080x2400 (411x914 dp) 屏幕 + 1600x1200 (4:3) 相机预览
      const screenSize = Size(411, 914);
      const previewSize = Size(1600, 1200);
      final coverSide = screenSize.width * 0.62;
      final screenRect = Rect.fromLTWH(
        (screenSize.width - coverSide) / 2 / screenSize.width,
        0.19,
        coverSide / screenSize.width,
        coverSide / screenSize.height,
      );

      final photoNorm = PhotoSongSearchService.mapScreenRectToPhotoRect(
        screenNormalizedRect: screenRect,
        screenSize: screenSize,
        cameraPreviewSize: previewSize,
      );

      // 竖拍后照片像素尺寸为 1200 x 1600
      final cropWidthPx = photoNorm.width * 1200;
      final cropHeightPx = photoNorm.height * 1600;
      expect((cropWidthPx - cropHeightPx).abs(), lessThan(1.0));
      // 水平居中
      expect((photoNorm.center.dx - 0.5).abs(), lessThan(1e-6));
    });
  });
}
