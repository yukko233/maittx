import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/page/b50_page.dart';
import 'package:maittx/page/old_version_progress_page.dart';
import 'package:maittx/page/plate_progress_page.dart';
import 'package:maittx/page/song_list_page.dart';
import 'package:maittx/widgets/song_card.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Cache-manager's platform database is mocked so widget tests never open SQLite.
// ignore: depend_on_referenced_packages
import 'package:sqflite/sqflite.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory cache;
  setUpAll(() async {
    // Use Flutter's bundled production font: Ahem's square Latin glyphs make
    // the existing phone score/statistics rows artificially overflow.
    final config = File('.dart_tool/package_config.json');
    final packages = jsonDecode(config.readAsStringSync())['packages'] as List;
    final flutterPackage = packages.cast<Map<String, dynamic>>().firstWhere(
      (p) => p['name'] == 'flutter',
    );
    final sdk = Directory.fromUri(
      config.absolute.uri.resolve(flutterPackage['rootUri'] as String),
    ).parent.parent;
    final font = File(
      '${sdk.path}/bin/cache/artifacts/material_fonts/roboto-regular.ttf',
    );
    final loader = FontLoader('Roboto')
      ..addFont(Future.value(ByteData.sublistView(font.readAsBytesSync())));
    await loader.load();
  });
  setUp(() {
    cache = Directory.systemTemp.createTempSync('maittx-layout-fixture-');
    if (databaseFactoryOrNull == null) {
      databaseFactory = databaseFactorySqflitePlugin;
    }
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('com.tekartik.sqflite'), (
          call,
        ) async {
          switch (call.method) {
            case 'getDatabasesPath':
              return cache.path;
            case 'openDatabase':
              return {'id': 1};
            case 'query':
              return call.arguments['sql'].toString().contains('user_version')
                  ? [
                      {'user_version': 3},
                    ]
                  : <Map<String, Object?>>[];
            case 'execute':
              return {'transactionId': 1};
            case 'batch':
              return <Object>[];
            case 'insert':
            case 'update':
              return 1;
            default:
              return null;
          }
        });
    SharedPreferences.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => cache.path,
        );
    File('${cache.path}/song_data.json').writeAsStringSync(
      jsonEncode([
        for (var i = 1; i <= 18; i++)
          {
            'id': '$i',
            'title': 'Fixture $i',
            'type': 'SD',
            'basic_info': {
              'title': 'Fixture $i',
              'artist': 'Test artist',
              'genre': 'maimai',
              'from': 'maimai',
              'bpm': 180,
              'is_new': i > 12,
            },
            'ds': [4.0, 8.0, 12.0, 14.0],
            'level': ['4', '8', '12', '14'],
            'charts': List.generate(
              4,
              (_) => {
                'charter': 'Test',
                'notes': [100, 20, 40, 10],
              },
            ),
          },
      ]),
    );
    for (final name in [
      'aliases_data',
      'aliases_lxns_data',
      'aliases_dxrating_data',
      'fit_data',
    ]) {
      File('${cache.path}/$name.json').writeAsStringSync('{}');
    }
    File('${cache.path}/user_records.json').writeAsStringSync(
      jsonEncode([
        for (var i = 1; i <= 18; i++)
          {
            'song_id': i,
            'title': 'Fixture $i',
            'level_index': 3,
            'level_label': 'Master',
            'ds': 14.0,
            'achievements': 100.5,
            'fc': 'app',
            'fs': 'fsdp',
            'dxScore': 500,
          },
      ]),
    );
  });
  tearDown(() async {
    // Only the unique test-owned cache directory can be removed.
    assert(
      cache.path.startsWith(
        '${Directory.systemTemp.path}${Platform.pathSeparator}maittx-layout-fixture-',
      ),
    );
    await Future<void>.delayed(const Duration(milliseconds: 100));
    await cache.delete(recursive: true);
  });

  for (final size in const [
    Size(390, 844),
    Size(768, 1024),
    Size(1440, 900),
    Size(1024, 360),
    Size(768, 360),
  ]) {
    for (final entry in <String, Widget Function()>{
      'songs': () => const SongListPage(),
      'b50': () =>
          const B50Page(username: 'Test player', userId: '1', avatarUrl: ''),
      'plate': () => const PlateProgressPage(),
      'old': () => const OldVersionProgressPage(),
    }.entries) {
      testWidgets('loaded ${entry.key} at $size', (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(fontFamily: 'Roboto'),
            home: entry.key == 'songs'
                ? Scaffold(body: entry.value())
                : entry.value(),
          ),
        );
        for (var frame = 0; frame < 30; frame++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(
            () async => Future<void>.delayed(const Duration(milliseconds: 30)),
          );
          if (find.byType(CircularProgressIndicator).evaluate().isEmpty) break;
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        if (entry.key == 'songs') {
          expect(find.byType(SongCard), findsWidgets);
          final state = tester.state<SongListPageState>(
            find.byType(SongListPage),
          );
          state.toggleFilterOptionsVisibility();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          await tester.enterText(find.byType(TextField).first, 'Fixture 1');
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          if (size.width >= 600) {
            await tester.drag(
              find.byKey(const Key('song-list-outside-filter-area')),
              const Offset(0, -120),
            );
            await tester.pumpAndSettle();
            expect(find.byType(TextField), findsWidgets);
            expect(tester.takeException(), isNull);
          }
        } else {
          expect(find.byType(CircularProgressIndicator), findsNothing);
        }
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(
          () async => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
      });
    }
  }
}
