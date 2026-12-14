import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/models/lyrics.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/services/song/full_audio_source_service.dart';
import 'package:maittx/services/song/lyrics_service.dart';
import 'package:maittx/services/song/music_playback_controller.dart';
import 'package:maittx/services/song/netease_account_service.dart';
import 'package:maittx/widgets/music_lyrics_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song _sampleSong() => Song(
  id: '10625',
  title: 'Night of Nights',
  artist: 'ビートまりお',
  imageUrl: '',
  category: '东方Project',
  gameVersion: 'DX2024',
  difficulties: const [],
  chartType: 'DX谱面',
  alias: const [],
  bpm: '180',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('LrcParser & LyricsDocument', () {
    test('parses multi-timestamp LRC, metadata offset, and merges Chinese translation', () {
      const primaryLrc = '''
[ti:Test Song]
[offset:200]
[00:10.00][01:00.00]Repeated Chorus
[00:20.50]Second Line
''';
      const transLrc = '''
[00:10.10]重复的副歌
[00:20.45]第二句翻译
[01:00.05]重复的副歌
''';

      final doc = LrcParser.buildDocument(
        songKey: '625',
        source: '网易云音乐',
        rawLrc: primaryLrc,
        translatedLrc: transLrc,
      );

      expect(doc.isSynced, isTrue);
      expect(doc.isInstrumental, isFalse);
      expect(doc.globalOffsetMs, 200);
      expect(doc.lines.length, 3);
      expect(doc.lines[0].text, 'Repeated Chorus');
      expect(doc.lines[0].translation, '重复的副歌');
      expect(doc.lines[1].text, 'Second Line');
      expect(doc.lines[1].translation, '第二句翻译');
      expect(doc.lines[2].timestamp, const Duration(minutes: 1));
      expect(doc.lines[2].translation, '重复的副歌');
    });

    test('prevents credit metadata lines from stealing the first lyric line translation', () {
      // 真实网易云歌词结构（如 YOASOBI《群青》）：
      // 制作信息行被均匀插在 00:00.000 ~ 首句之间，编曲行距首句仅 322ms（< 350ms 容差）
      const primaryLrc = '''
[00:00.000] 作词 : Ayase
[00:00.322] 作曲 : Ayase
[00:00.644] 编曲 : Ayase
[00:00.966]嗚呼いつもの様に
[00:03.516]過ぎる日々にあくびが出る
''';
      const transLrc = '''
[00:00.966]啊啊 像往常一样
[00:03.516]冲着逝去的日子 打个哈欠
''';

      final doc = LrcParser.buildDocument(
        songKey: 'gunjou',
        source: '网易云音乐',
        rawLrc: primaryLrc,
        translatedLrc: transLrc,
      );

      expect(doc.lines[0].translation, isNull);
      expect(doc.lines[1].translation, isNull);
      expect(doc.lines[2].text, '编曲 : Ayase');
      expect(doc.lines[2].translation, isNull);
      expect(doc.lines[3].text, '嗚呼いつもの様に');
      expect(doc.lines[3].translation, '啊啊 像往常一样');
      expect(doc.lines[4].translation, '冲着逝去的日子 打个哈欠');
    });

    test('matches first lyric translation even with slight timestamp drift or same-timestamp translator credit', () {
      const driftedPrimary = '''
[00:00.644] 编曲 : Ayase
[00:00.966]嗚呼いつもの様に
''';
      const driftedTrans = '''
[00:00.780]啊啊 像往常一样
''';

      final driftedDoc = LrcParser.buildDocument(
        songKey: 'gunjou_drift',
        source: '网易云音乐',
        rawLrc: driftedPrimary,
        translatedLrc: driftedTrans,
      );
      expect(driftedDoc.lines[0].translation, isNull);
      expect(driftedDoc.lines[1].translation, '啊啊 像往常一样');

      const sameTsPrimary = '''
[00:00.00]嗚呼いつもの様に
''';
      const sameTsTrans = '''
[00:00.00]翻译：测试译者
[00:00.00]啊啊 像往常一样
''';
      final sameTsDoc = LrcParser.buildDocument(
        songKey: 'same_ts',
        source: '网易云音乐',
        rawLrc: sameTsPrimary,
        translatedLrc: sameTsTrans,
      );
      expect(sameTsDoc.lines.first.translation, '啊啊 像往常一样');
    });

    test('detects single-line instrumental hints automatically', () {
      final doc = LrcParser.buildDocument(
        songKey: '999',
        source: '网易云音乐',
        rawLrc: '[00:00.00]纯音乐，请欣赏',
      );
      expect(doc.isInstrumental, isTrue);
      expect(doc.hasLyrics, isFalse);
    });

    test('detects maimai Game Size cut mismatch when full-size lyrics exceed track duration', () {
      final doc = LrcParser.buildDocument(
        songKey: '625',
        source: '网易云音乐',
        sourceDuration: const Duration(minutes: 4, seconds: 10),
        rawLrc: '''
[00:10.00]Verse 1
[03:50.00]Outro
''',
      );

      expect(
        doc.evaluateTimingStatus(const Duration(minutes: 2, seconds: 5)),
        LyricsTimingStatus.likelyCutMismatch,
      );
      expect(
        doc.evaluateTimingStatus(const Duration(minutes: 4, seconds: 8)),
        LyricsTimingStatus.synced,
      );
    });

    test('segment anchor skips cut middle verse and aligns bridge/outro accurately', () {
      // 模拟完整版歌词：
      // 0: 0:10 主歌1
      // 1: 0:45 副歌1
      // 2: 1:15 主歌2（舞萌剪裁版跳过）
      // 3: 1:45 主歌2B（舞萌剪裁版跳过）
      // 4: 2:15 桥段（舞萌剪裁版在 1:12 直接切入这里）
      // 5: 2:40 尾副歌（对齐后应在 1:37）
      final doc = LrcParser.buildDocument(
        songKey: '625',
        source: '网易云音乐',
        rawLrc: '''
[00:10.00]Verse 1
[00:45.00]Chorus 1
[01:15.00]Skipped Verse 2A
[01:45.00]Skipped Verse 2B
[02:15.00]Bridge
[02:40.00]Final Chorus
''',
      );

      final calibrated = doc.withSegmentAnchorAt(
        lineIndex: 4,
        targetAudioPosition: const Duration(minutes: 1, seconds: 12),
      );

      // 校准后应认定为 synced
      expect(
        calibrated.evaluateTimingStatus(const Duration(minutes: 2, seconds: 5)),
        LyricsTimingStatus.synced,
      );
      // 0:50 仍在副歌1
      expect(
        calibrated.activeLineIndexAt(const Duration(seconds: 50)),
        1,
      );
      // 1:15 即使与被跳过的第 2 行原时间重合，也必须命中校准后的第 4 行桥段！
      expect(
        calibrated.activeLineIndexAt(const Duration(minutes: 1, seconds: 15)),
        4,
      );
      // 1:38 应落在第 5 行尾副歌（2:40 - 1:03 = 1:37）
      expect(
        calibrated.activeLineIndexAt(const Duration(minutes: 1, seconds: 38)),
        5,
      );

      // 导出的标准 LRC 应自动剔除被剪裁覆盖的第 2、3 行，并包含重算后的时间戳
      final exported = calibrated.exportSyncedLrc();
      expect(exported, contains('[00:10.00]Verse 1'));
      expect(exported, contains('[00:45.00]Chorus 1'));
      expect(exported, isNot(contains('Skipped Verse 2A')));
      expect(exported, isNot(contains('Skipped Verse 2B')));
      expect(exported, contains('[01:12.00]Bridge'));
      expect(exported, contains('[01:37.00]Final Chorus'));

      // JSON 持久化往返不丢锚点与偏移
      final restored = LyricsDocument.fromJson(calibrated.toJson());
      expect(restored.anchors.length, 1);
      expect(restored.anchors.first.lineIndex, 4);
      expect(
        restored.activeLineIndexAt(const Duration(minutes: 1, seconds: 38)),
        5,
      );
    });
  });

  group('LyricsService candidate scoring', () {
    test('prefers duration-matched Game Size candidate and penalizes off-vocal covers', () {
      final gameSizeScore = LyricsService.scoreCandidate(
        targetTitle: '千本桜',
        targetArtist: '黒うさP',
        candidateTitle: '千本桜 (Game Size)',
        candidateArtist: '黒うさP',
        targetDuration: const Duration(minutes: 2, seconds: 5),
        candidateDuration: const Duration(minutes: 2, seconds: 6),
      );
      final fullSizeScore = LyricsService.scoreCandidate(
        targetTitle: '千本桜',
        targetArtist: '黒うさP',
        candidateTitle: '千本桜',
        candidateArtist: '黒うさP',
        targetDuration: const Duration(minutes: 2, seconds: 5),
        candidateDuration: const Duration(minutes: 4, seconds: 5),
      );
      final offVocalScore = LyricsService.scoreCandidate(
        targetTitle: '千本桜',
        targetArtist: '黒うさP',
        candidateTitle: '千本桜 (Off Vocal)',
        candidateArtist: '黒うさP',
        targetDuration: const Duration(minutes: 2, seconds: 5),
        candidateDuration: const Duration(minutes: 2, seconds: 5),
      );

      expect(gameSizeScore, greaterThan(fullSizeScore));
      expect(fullSizeScore, greaterThan(offVocalScore));
    });

    test('strictArtistCheck strongly prefers original artist over same-title cover or mismatch', () {
      final originalScore = LyricsService.scoreCandidate(
        targetTitle: 'INTERNET OVERDOSE',
        targetArtist: 'Aiobahn feat. KOTOKO',
        candidateTitle: 'INTERNET OVERDOSE',
        candidateArtist: 'Aiobahn / KOTOKO',
        candidateArtistParts: const ['Aiobahn', 'KOTOKO'],
        strictArtistCheck: true,
        sourceBonus: 0.08,
      );
      final mismatchedArtistScore = LyricsService.scoreCandidate(
        targetTitle: 'INTERNET OVERDOSE',
        targetArtist: 'Aiobahn feat. KOTOKO',
        candidateTitle: 'INTERNET OVERDOSE',
        candidateArtist: '某翻唱UP主',
        candidateArtistParts: const ['某翻唱UP主'],
        strictArtistCheck: true,
        sourceBonus: 0.08,
      );
      final liveCoverScore = LyricsService.scoreCandidate(
        targetTitle: 'INTERNET OVERDOSE',
        targetArtist: 'Aiobahn feat. KOTOKO',
        candidateTitle: 'INTERNET OVERDOSE (歌ってみた)',
        candidateArtist: 'Aiobahn',
        candidateArtistParts: const ['Aiobahn'],
        strictArtistCheck: true,
        sourceBonus: 0.08,
      );

      expect(originalScore, greaterThan(0.95));
      expect(mismatchedArtistScore, lessThan(0.60));
      expect(originalScore, greaterThan(liveCoverScore));
    });

    test('parseCloudSearchSongs extracts ar/al/dt/alia/fee fields accurately', () {
      final parsed = NeteaseAccountService.parseCloudSearchSongs([
        {
          'id': 26096272,
          'name': '千本桜',
          'ar': [
            {
              'id': 1,
              'name': '黒うさP',
              'tns': ['黑兔P'],
              'alias': ['WhiteFlame'],
            },
            {'id': 2, 'name': '初音ミク'},
          ],
          'al': {'name': 'ALL THAT 千本桜!!'},
          'alia': ['千本樱'],
          'dt': 243000,
          'fee': 1,
        },
      ]);

      expect(parsed.length, 1);
      final item = parsed.first;
      expect(item.id, '26096272');
      expect(item.title, '千本桜');
      expect(item.artistDisplay, '黒うさP / 初音ミク');
      expect(item.artistAliases, containsAll(['黑兔P', 'WhiteFlame']));
      expect(item.songAliases, contains('千本樱'));
      expect(item.album, 'ALL THAT 千本桜!!');
      expect(item.duration, const Duration(seconds: 243));
      expect(item.isVipTrack, isTrue);
    });
  });

  group('FullAudioSourceService helpers', () {
    test('rejects 30s VIP preview MP3 sizes and accepts real full tracks', () {
      expect(
        FullAudioSourceService.isLikelyFullMp3Size(
          480 * 1024,
          const Duration(minutes: 4, seconds: 5),
        ),
        isFalse,
      );
      expect(
        FullAudioSourceService.isLikelyFullMp3Size(
          3900 * 1024,
          const Duration(minutes: 4, seconds: 5),
        ),
        isTrue,
      );
    });

    test('builds and parses custom music API templates cleanly', () {
      final url = FullAudioSourceService.buildCustomApiUrl(
        template: 'https://example.com/api?q={title}&a={artist}&id={songId}',
        title: 'Test Song',
        artist: 'Artist',
        songId: '625',
      );
      expect(
        url,
        'https://example.com/api?q=Test+Song&a=Artist&id=625',
      );

      final parsed = FullAudioSourceService.parseCustomApiResponse(
        '{"data":{"url":"https://cdn.example.com/a.mp3","duration":245,"lrc":"[00:01.00]Hi"}}',
      );
      expect(parsed, isNotNull);
      expect(parsed!.url, 'https://cdn.example.com/a.mp3');
      expect(parsed.duration, const Duration(seconds: 245));
      expect(parsed.lrc, '[00:01.00]Hi');
    });
  });

  group('NeteaseAccountService & eapi crypto', () {
    test('encrypts eapi params deterministically and decodes plaintext or encrypted responses', () {
      final hex = NeteaseEapiCrypto.encryptParams(
        '/api/login/qrcode/unikey',
        {'type': 1},
      );
      // 输出必须为非空大写 16 进制且是 32 字符(16字节块)的整数倍
      expect(hex, matches(RegExp(r'^[0-9A-F]+$')));
      expect(hex.length % 32, 0);

      // 明文 JSON 响应直接透传解码
      const plainJson = '{"code":200,"unikey":"abc123"}';
      expect(
        NeteaseEapiCrypto.decodeResponseBytes(
          Uint8List.fromList(utf8.encode(plainJson)),
        ),
        plainJson,
      );

      // 加密字节流能通过 AES-128-ECB 正常还原
      final cipherBytes = Uint8List.fromList([
        for (int i = 0; i < hex.length; i += 2)
          int.parse(hex.substring(i, i + 2), radix: 16),
      ]);
      final decodedPlain = NeteaseEapiCrypto.decodeResponseBytes(cipherBytes);
      expect(decodedPlain, contains('/api/login/qrcode/unikey-36cd479b6b5-'));
      expect(decodedPlain, contains('{"type":1}'));
    });

    test('extracts MUSIC_U and __csrf from raw token, full cookie string, and Set-Cookie headers', () {
      const sampleToken = '0123456789ABCDEF0123456789ABCDEF';
      final fromFull = NeteaseAccountService.extractCookiesFromInput(
        'NMTID=aaa; MUSIC_U=$sampleToken; __csrf=deadbeef1234; Path=/',
      );
      expect(fromFull, isNotNull);
      expect(fromFull!.musicU, sampleToken);
      expect(fromFull.csrf, 'deadbeef1234');

      final fromBare = NeteaseAccountService.extractCookiesFromInput(sampleToken);
      expect(fromBare, isNotNull);
      expect(fromBare!.musicU, sampleToken);

      final fromHeaders =
          NeteaseAccountService.extractCookiesFromSetCookieHeaders(const [
            'MUSIC_U=$sampleToken; Max-Age=1296000; Path=/',
            '__csrf=cafe1234; Path=/',
          ]);
      expect(fromHeaders.musicU, sampleToken);
      expect(fromHeaders.csrf, 'cafe1234');
    });
  });

  group('MusicLyricsView responsive rendering', () {
    final syncedDoc = LrcParser.buildDocument(
      songKey: '625',
      source: '网易云音乐',
      sourceDuration: const Duration(minutes: 4, seconds: 10),
      rawLrc: '''
[00:05.00]First line of maimai song
[00:15.00]Second line with longer Japanese text for layout check
[03:50.00]Final line
''',
      translatedLrc: '''
[00:05.00]第一句中文翻译
[00:15.00]第二句较长的中文翻译用于防溢出测试
[03:50.00]最后一句翻译
''',
    );

    for (final size in const [Size(411, 914), Size(640, 360)]) {
      testWidgets('renders synced lyrics and calibration panel cleanly at $size', (
        tester,
      ) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              backgroundColor: const Color(0xFF101420),
              body: MusicLyricsView(
                song: _sampleSong(),
                playback: MusicPlaybackController.instance,
                document: syncedDoc,
                loading: false,
                accentColor: const Color(0xFF7FA6FF),
                showTranslation: true,
                onToggleTranslation: (_) {},
                onDocumentUpdated: (_) {},
                onTapBlankToReturn: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('First line of maimai song'), findsOneWidget);
        expect(find.text('第一句中文翻译'), findsOneWidget);

        // 点击展开微调工具栏
        await tester.tap(find.text('微调'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('-0.5s'), findsOneWidget);
        expect(find.text('+0.5s'), findsOneWidget);
        expect(find.text('重置'), findsOneWidget);
      });
    }

    testWidgets('single tap returns to cover, while vertical scroll activates seek overlay', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(411, 914));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      int returnCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: const Color(0xFF101420),
            body: MusicLyricsView(
              song: _sampleSong(),
              playback: MusicPlaybackController.instance,
              document: syncedDoc,
              loading: false,
              accentColor: const Color(0xFF7FA6FF),
              showTranslation: true,
              onToggleTranslation: (_) {},
              onDocumentUpdated: (_) {},
              onTapBlankToReturn: () => returnCount++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 平时不显示中线寻句条（opacity == 0），直接单击歌词直接返回封面
      AnimatedOpacity seekOpacity() => tester.widget<AnimatedOpacity>(
        find.ancestor(
          of: find.byIcon(Icons.play_arrow_rounded),
          matching: find.byType(AnimatedOpacity),
        ),
      );
      expect(seekOpacity().opacity, 0.0);

      await tester.tap(find.text('First line of maimai song'));
      await tester.pump();
      expect(returnCount, 1);

      // 上下滑动歌词进入寻句模式，中线寻句播放跳转条淡入显示
      await tester.drag(find.byType(SingleChildScrollView), const Offset(0, -120));
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);
      expect(seekOpacity().opacity, 1.0);

      // 在寻句态点击歌词行触发跳转，不再误触返回封面
      await tester.tap(find.text('First line of maimai song'));
      await tester.pump(const Duration(milliseconds: 100));
      expect(returnCount, 1);
      expect(seekOpacity().opacity, 0.0);

      // 等待 3.5s 定时器清理避免测试结束时有挂起 Timer
      await tester.pump(const Duration(seconds: 4));
    });
  });
}
