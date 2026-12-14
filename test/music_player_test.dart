import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/page/music_player_page.dart';
import 'package:maittx/services/song/cover_palette_service.dart';
import 'package:maittx/services/song/full_audio_source_service.dart';
import 'package:maittx/services/song/lyrics_service.dart';
import 'package:maittx/services/song/music_playback_controller.dart';
import 'package:maittx/widgets/music_audio_source_sheet.dart';
import 'package:maittx/widgets/music_equalizer_indicator.dart';
import 'package:maittx/widgets/music_mini_player.dart';
import 'package:maittx/widgets/music_queue_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _makeSong({
  required String id,
  required String title,
  String artist = 'Test Artist',
  String gameVersion = 'Finale',
  String category = '舞萌',
  String chartType = '标准谱面',
  List<String> alias = const [],
  String? bpm = '180',
  bool isFavorite = false,
}) {
  return Song(
    id: id,
    title: title,
    artist: artist,
    imageUrl: '',
    category: category,
    gameVersion: gameVersion,
    difficulties: const [],
    chartType: chartType,
    alias: List<String>.from(alias),
    bpm: bpm,
    isFavorite: isFavorite,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('MusicPlaybackController deduplication & models', () {
    test('deduplicates SD and DX charts sharing the same normalized music URL and merges aliases', () {
      final sdSong = _makeSong(
        id: '625',
        title: 'Test Track',
        gameVersion: 'Finale',
        chartType: '标准谱面',
        alias: ['老别名', '通用别名'],
      );
      final dxSong = _makeSong(
        id: '10625',
        title: 'Test Track',
        gameVersion: 'DX2024',
        chartType: 'DX谱面',
        alias: ['新DX别名', '通用别名'],
      );
      final otherSong = _makeSong(
        id: '700',
        title: 'Another Track',
        gameVersion: 'Finale',
      );

      final result = MusicPlaybackController.deduplicateSongsByMusicUrl(
        [sdSong, dxSong, otherSong],
      );

      expect(result.length, 2);
      expect(result.first.id, '625');
      expect(result.first.alias, containsAll(['老别名', '通用别名', '新DX别名']));
      expect(result.first.alias.length, 3);
      expect(result[1].id, '700');
    });

    test('deduplication prefers favorited entry when one duplicate is favorited', () {
      final sdSong = _makeSong(
        id: '625',
        title: 'Test Track',
        gameVersion: 'Finale',
        alias: ['别名A'],
      );
      final dxSong = _makeSong(
        id: '10625',
        title: 'Test Track',
        gameVersion: 'DX2024',
        alias: ['别名B'],
      );

      final result = MusicPlaybackController.deduplicateSongsByMusicUrl(
        [sdSong, dxSong],
        favoriteIds: {'10625'},
      );

      expect(result.length, 1);
      expect(result.first.id, '10625');
      expect(result.first.isFavorite, isTrue);
      expect(result.first.alias, containsAll(['别名A', '别名B']));
    });

    test('playModeLabel and SleepTimerState formatting', () {
      expect(
        MusicPlaybackController.playModeLabel(PlaybackPlayMode.repeatAll),
        '列表循环',
      );
      expect(
        MusicPlaybackController.playModeLabel(PlaybackPlayMode.shuffle),
        '随机播放',
      );
      expect(
        MusicPlaybackController.playModeLabel(PlaybackPlayMode.repeatOne),
        '单曲循环',
      );
      expect(
        MusicPlaybackController.playModeLabel(PlaybackPlayMode.sequence),
        '顺序播放',
      );

      expect(SleepTimerState.off.isActive, isFalse);
      expect(SleepTimerState.off.shortLabel, '定时');
      expect(
        const SleepTimerState(
          mode: SleepTimerMode.afterCurrentTrack,
        ).shortLabel,
        '播完本曲',
      );
      expect(
        const SleepTimerState(
          mode: SleepTimerMode.minutes15,
          remaining: Duration(minutes: 14, seconds: 5),
        ).shortLabel,
        '14:05',
      );
    });

    test('resolveCoverSlideDirection respects manual previous/next opposite direction and keeps shuffle auto-advance uniform', () {
      // 随机模式非手动切歌（如自动切歌/点歌）：不看列表索引，统一向右推进（1）
      expect(
        MusicPlayerPanel.resolveCoverSlideDirection(
          isShuffleMode: true,
          previousIndex: 50,
          currentIndex: 3,
          queueLength: 100,
        ),
        1,
      );
      // 随机模式手动点击上一曲 / 右滑封面：与下一曲（1）相反，使用 -1
      expect(
        MusicPlayerPanel.resolveCoverSlideDirection(
          isShuffleMode: true,
          previousIndex: 3,
          currentIndex: 50,
          queueLength: 100,
          manualDirection: -1,
        ),
        -1,
      );
      // 随机模式手动点击下一曲 / 左滑封面：使用 1
      expect(
        MusicPlayerPanel.resolveCoverSlideDirection(
          isShuffleMode: true,
          previousIndex: 50,
          currentIndex: 3,
          queueLength: 100,
          manualDirection: 1,
        ),
        1,
      );
      expect(
        MusicPlayerPanel.resolveCoverSlideDirection(
          isShuffleMode: false,
          previousIndex: 50,
          currentIndex: 3,
          queueLength: 100,
        ),
        -1,
      );
      expect(
        MusicPlayerPanel.resolveCoverSlideDirection(
          isShuffleMode: false,
          previousIndex: 99,
          currentIndex: 0,
          queueLength: 100,
        ),
        1,
      );
    });

    test('buildShuffledQueue anchors current song at index 0 without losing or duplicating songs', () {
      final songs = List.generate(
        20,
        (i) => _makeSong(id: 'song_$i', title: 'Track $i'),
      );
      final shuffled = MusicPlaybackController.buildShuffledQueue(
        songs,
        anchorSongId: 'song_7',
        random: Random(42),
      );

      expect(shuffled.length, songs.length);
      expect(shuffled.first.id, 'song_7');
      expect(shuffled.map((s) => s.id).toSet().length, songs.length);
      // 确认其余顺序确实被打乱，而不是原样顺序
      expect(
        shuffled.map((s) => s.id).toList(),
        isNot(equals(songs.map((s) => s.id).toList())),
      );
    });

    test('shuffle mode previous track strictly replays history stack instead of picking a random song', () {
      final songs = List.generate(
        5,
        (i) => _makeSong(id: 's$i', title: 'Song $i'),
      );
      final controller = MusicPlaybackController.instance;
      controller.seedQueueForTest(
        songs,
        currentSongId: 's0',
        playMode: PlaybackPlayMode.shuffle,
      );
      addTearDown(() => controller.seedQueueForTest(const []));

      // 模拟随机播放顺序：s0 -> s3 -> s1
      controller.simulateTrackTransitionForTest('s3');
      controller.simulateTrackTransitionForTest('s1');

      expect(controller.peekPreviousSong()?.id, 's3');
      expect(controller.popPreviousHistorySongIdForTest(), 's3');

      // 回退到 s3 后，再点一次上一首应当回到 s0，而不是又回到 s1
      expect(controller.peekPreviousSong()?.id, 's0');
      expect(controller.popPreviousHistorySongIdForTest(), 's0');

      // 历史栈已空时，不再返回已回退过的曲目
      expect(controller.popPreviousHistorySongIdForTest(), isNull);
    });
  });

  group('CoverPalette', () {
    test('always produces dark high-contrast backgrounds for light and dark seeds', () {
      for (final seed in const [
        Colors.white,
        Colors.black,
        Color(0xFFFFD54F),
        Color(0xFFE91E63),
        Color(0xFF00BCD4),
      ]) {
        final palette = CoverPalette.fromSeed(seed);
        expect(palette.backgroundTop.computeLuminance(), lessThan(0.18));
        expect(palette.backgroundBottom.computeLuminance(), lessThan(0.05));
      }
    });
  });

  group('MusicEqualizerIndicator', () {
    testWidgets('stops animation cleanly when paused', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: MusicEqualizerIndicator(
                isPlaying: true,
                color: Colors.blue,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: MusicEqualizerIndicator(
                isPlaying: false,
                color: Colors.blue,
              ),
            ),
          ),
        ),
      );
      // 暂停态应当能够正常 settle，不空跑 Ticker
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('MusicPlayerPanel & MusicMiniPlayer responsive layout', () {
    final sampleSongs = [
      _makeSong(
        id: '101',
        title: 'A Very Long Maimai DX Song Title That Should Ellipsize Gracefully Without Overflowing',
        artist: 'Composer feat. Vocalist (Extended Mix)',
        category: '舞萌',
        gameVersion: 'DX2025',
        bpm: '222',
      ),
      _makeSong(
        id: '102',
        title: 'Second Track',
        artist: 'Artist B',
        category: '流行&动漫',
        gameVersion: 'DX2024',
        bpm: '175',
      ),
    ];

    setUp(() {
      MusicPlaybackController.instance.seedQueueForTest(
        sampleSongs,
        currentSongId: '101',
        sourceLabel: '全部歌曲',
      );
    });

    tearDown(() {
      MusicPlaybackController.instance.seedQueueForTest(const []);
    });

    for (final size in const [
      Size(390, 844),
      Size(411, 914),
      Size(640, 360),
      Size(420, 760),
    ]) {
      testWidgets('MusicPlayerPanel renders with active song without overflow at $size', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MusicPlayerPanel(
                playback: MusicPlaybackController.instance,
                isFullScreen: size.width < 500,
                onCollapse: size.width < 500 ? () {} : null,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 120));
        await tester.pump(const Duration(milliseconds: 1800));
        expect(tester.takeException(), isNull);
        // 默认测试队列为舞萌原版：不显示歌词入口，显示正在播放与舞萌原版标识
        expect(find.text('正在播放'), findsOneWidget);
        expect(find.text('歌词'), findsNothing);
        expect(find.text('舞萌原版'), findsOneWidget);
        expect(find.text('全部歌曲 · 1/2'), findsOneWidget);

        // Tag 区域所有标签必须保持在同一行
        final tagY = tester.getCenter(find.text('舞萌')).dy;
        expect(
          (tester.getCenter(find.text('BPM 222')).dy - tagY).abs(),
          lessThan(1.0),
        );
        expect(
          (tester.getCenter(find.text('DX2025')).dy - tagY).abs(),
          lessThan(1.0),
        );

        // 底部设置工具栏 4 个按钮必须保持在同一行
        final barY = tester.getCenter(find.text('舞萌原版')).dy;
        for (final label in const ['倍速', '定时', '谱面']) {
          expect(
            (tester.getCenter(find.text(label)).dy - barY).abs(),
            lessThan(1.0),
          );
        }

        if (size.width >= 500) {
          expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsNothing);
        } else {
          expect(find.byIcon(Icons.keyboard_arrow_down_rounded), findsOneWidget);
        }
      });
    }

    testWidgets('MusicPlayerPanel shows lyrics toggle only when full audio track is active', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(411, 914));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      MusicPlaybackController.instance.seedQueueForTest(
        sampleSongs,
        currentSongId: '101',
        sourceLabel: '全部歌曲',
        trackSource: const ActiveTrackSourceInfo(
          songId: '101',
          kind: AudioTrackKind.full,
          providerLabel: '网易云完整版',
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MusicPlayerPanel(
              playback: MusicPlaybackController.instance,
              isFullScreen: true,
              onCollapse: () {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.takeException(), isNull);
      expect(find.text('封面'), findsOneWidget);
      expect(find.text('歌词'), findsOneWidget);
      expect(find.text('网易云完整版'), findsOneWidget);
      // 较长音源名称下，底部工具栏仍严格保持单行
      final barY = tester.getCenter(find.text('网易云完整版')).dy;
      for (final label in const ['倍速', '定时', '谱面']) {
        expect(
          (tester.getCenter(find.text(label)).dy - barY).abs(),
          lessThan(1.0),
        );
      }
    });

    testWidgets('MusicMiniPlayer tap & swipe-up triggers expand and opens queue sheet cleanly', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(411, 914));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      int expandCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: MusicMiniPlayer(
                playback: MusicPlaybackController.instance,
                onExpand: () => expandCount++,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 120));
      expect(tester.takeException(), isNull);

      // 点击 Mini Player 标题区域展开
      await tester.tap(find.text('Composer feat. Vocalist (Extended Mix)'));
      await tester.pump();
      expect(expandCount, 1);

      // 打开播放队列弹窗
      await tester.tap(find.byIcon(Icons.queue_music_rounded));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('当前播放队列'), findsOneWidget);
      expect(find.text('Second Track'), findsOneWidget);
    });

    testWidgets('showMusicQueueSheet renders without error in dark surface mode', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(411, 914));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showMusicQueueSheet(
                  context,
                  playback: MusicPlaybackController.instance,
                  darkSurface: true,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('当前播放队列'), findsOneWidget);
      expect(find.text('(2)'), findsOneWidget);
    });

    testWidgets('showMusicAudioSourceSheet displays NetEase Full vs Game Ver preference pills without overflow', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showMusicAudioSourceSheet(
                  context,
                  song: sampleSongs.first,
                  playback: MusicPlaybackController.instance,
                  accentColor: const Color(0xFF4F7CFF),
                ),
                child: const Text('open-source'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open-source'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('网易云版本偏好'), findsOneWidget);
      expect(find.text('完整版'), findsOneWidget);
      expect(find.text('Game Ver'), findsOneWidget);
    });

    testWidgets('exiting full-screen player does not restore focus to previously focused search box', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(411, 914));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final searchFocusNode = FocusNode();
      addTearDown(searchFocusNode.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => Column(
                children: [
                  TextField(
                    focusNode: searchFocusNode,
                    decoration: const InputDecoration(hintText: 'search'),
                  ),
                  ElevatedButton(
                    onPressed: () async {
                      searchFocusNode.unfocus();
                      searchFocusNode.canRequestFocus = false;
                      try {
                        await showFullScreenMusicPlayer(
                          context,
                          playback: MusicPlaybackController.instance,
                        );
                      } finally {
                        searchFocusNode.unfocus();
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          searchFocusNode.canRequestFocus = true;
                        });
                      }
                    },
                    child: const Text('open-player'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      // 1. 先点搜索框使其获焦
      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(searchFocusNode.hasFocus, isTrue);

      // 2. 进入全屏播放器
      await tester.tap(find.text('open-player'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(searchFocusNode.hasFocus, isFalse);

      // 3. 点击左上角收起按钮退出播放器
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down_rounded));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 50));

      // 4. 退出后搜索框绝不能重新获焦（避免弹出输入法），但再次主动点击仍可正常获焦
      expect(searchFocusNode.hasFocus, isFalse);
      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(searchFocusNode.hasFocus, isTrue);
    });
  });

  group('FullAudioSourceService NetEase version preference', () {
    test('detects Game Ver / Game Size / Full Ver markers accurately', () {
      expect(
        FullAudioSourceService.isGameVersionCandidate('系ぎて (Game Ver.)'),
        isTrue,
      );
      expect(
        FullAudioSourceService.isGameVersionCandidate('群青 (Game Size)'),
        isTrue,
      );
      expect(
        FullAudioSourceService.isGameVersionCandidate('Track (ゲームサイズ)'),
        isTrue,
      );
      expect(
        FullAudioSourceService.isGameVersionCandidate('Track', 'TV Size Edit'),
        isTrue,
      );
      expect(
        FullAudioSourceService.isGameVersionCandidate('群青'),
        isFalse,
      );
      expect(
        FullAudioSourceService.isFullVersionMarker('系ぎて (Full Ver.)'),
        isTrue,
      );
    });

    test('ranks Full Ver and Game Ver according to user preference while preserving fallback', () {
      final fullBase = LyricsService.scoreCandidate(
        targetTitle: 'Contrapasso',
        targetArtist: 't+pazolite',
        candidateTitle: 'Contrapasso',
        candidateArtist: 't+pazolite',
        strictArtistCheck: true,
        sourceBonus: 0.08,
      );
      final gameBase = LyricsService.scoreCandidate(
        targetTitle: 'Contrapasso',
        targetArtist: 't+pazolite',
        candidateTitle: 'Contrapasso (Game Ver.)',
        candidateArtist: 't+pazolite',
        strictArtistCheck: true,
        sourceBonus: 0.08,
      );

      // 偏好完整版：完整版胜出，且仅有 Game Ver 时仍高于 0.62 阈值可回退
      final fullScoreUnderFull =
          fullBase +
          FullAudioSourceService.scoreVersionPreferenceAdjustment(
            preference: NeteaseVersionPreference.full,
            candidateTitle: 'Contrapasso',
            candidateDuration: const Duration(minutes: 4, seconds: 10),
          );
      final gameScoreUnderFull =
          gameBase +
          FullAudioSourceService.scoreVersionPreferenceAdjustment(
            preference: NeteaseVersionPreference.full,
            candidateTitle: 'Contrapasso (Game Ver.)',
            candidateDuration: const Duration(minutes: 2, seconds: 5),
          );
      expect(fullScoreUnderFull, greaterThan(gameScoreUnderFull));
      expect(gameScoreUnderFull, greaterThanOrEqualTo(0.62));

      // 偏好 Game Ver：Game Ver 胜出，且仅有完整版时仍高于 0.62 阈值可回退
      final fullScoreUnderGame =
          fullBase +
          FullAudioSourceService.scoreVersionPreferenceAdjustment(
            preference: NeteaseVersionPreference.gameVer,
            candidateTitle: 'Contrapasso',
            candidateDuration: const Duration(minutes: 4, seconds: 10),
          );
      final gameScoreUnderGame =
          gameBase +
          FullAudioSourceService.scoreVersionPreferenceAdjustment(
            preference: NeteaseVersionPreference.gameVer,
            candidateTitle: 'Contrapasso (Game Ver.)',
            candidateDuration: const Duration(minutes: 2, seconds: 5),
          );
      expect(gameScoreUnderGame, greaterThan(fullScoreUnderGame));
      expect(fullScoreUnderGame, greaterThanOrEqualTo(0.62));
    });

    test('persists NeteaseVersionPreference to SharedPreferences', () async {
      await FullAudioSourceService.instance.setVersionPreference(
        NeteaseVersionPreference.gameVer,
      );
      expect(
        FullAudioSourceService.instance.versionPreference.value,
        NeteaseVersionPreference.gameVer,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('music_netease_version_preference'), 'game_ver');

      // 恢复默认避免污染后续测试
      await FullAudioSourceService.instance.setVersionPreference(
        NeteaseVersionPreference.full,
      );
    });
  });
}
