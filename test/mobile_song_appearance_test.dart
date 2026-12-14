import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/models/user_info.dart';
import 'package:maittx/page/song_detail_page.dart';
import 'package:maittx/widgets/song_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

Song fixtureSong() => Song(
  id: '1',
  title: 'Test song',
  artist: 'Test artist',
  imageUrl: '',
  category: '舞萌',
  gameVersion: '舞萌DX2025',
  chartType: 'DX',
  alias: ['test alias'],
  bpm: '180',
  difficulties: const [
    Difficulty(label: 'Basic', value: 4, color: Colors.green, type: 'DX'),
    Difficulty(label: 'Advanced', value: 8, color: Colors.orange, type: 'DX'),
    Difficulty(label: 'Expert', value: 12, color: Colors.red, type: 'DX'),
    Difficulty(
      label: 'Master',
      value: 14,
      color: Colors.purple,
      type: 'DX',
      charter: 'Test charter',
      notes: NoteData(
        tap: 100,
        hold: 20,
        slide: 40,
        touch: 30,
        breakNote: 10,
        total: 200,
      ),
    ),
  ],
);

void main() {
  for (final width in [390.0, 430.0, 768.0, 1024.0, 1440.0]) {
    testWidgets('song detail and difficulty switching at $width', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      UserInfo().showMusicPlayerInDetail = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async =>
                '${Directory.systemTemp.path}/maittx-widget-tests-no-data',
          );
      await tester.binding.setSurfaceSize(Size(width, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(home: SongDetailPage(song: fixtureSong())),
      );
      await tester.runAsync(
        () async => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      if (width < 600) {
        await expectLater(
          find.byType(Scaffold).first,
          matchesGoldenFile('goldens/mobile_song_detail_${width.toInt()}.png'),
        );
      }
      await tester.tap(find.text('Expert').first);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }
  testWidgets('original mobile song card', (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(children: [SongCard(song: fixtureSong())]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/mobile_song_card.png'),
    );
  });
}
