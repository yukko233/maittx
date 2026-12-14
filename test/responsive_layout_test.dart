import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/page/responsive_layout.dart';
import 'package:maittx/widgets/song_card.dart';

Song _song(int index) => Song(
  id: '$index',
  title: 'A long song title that should never be clipped vertically $index',
  artist: 'Test artist',
  imageUrl: '',
  category: '舞萌',
  gameVersion: '舞萌DX2025',
  difficulties: const [
    Difficulty(label: 'Basic', value: 4, color: Colors.green, type: 'DX'),
    Difficulty(label: 'Advanced', value: 8, color: Colors.orange, type: 'DX'),
    Difficulty(label: 'Expert', value: 12, color: Colors.red, type: 'DX'),
    Difficulty(label: 'Master', value: 14, color: Colors.purple, type: 'DX'),
    Difficulty(
      label: 'Re:Master',
      value: 14.8,
      color: Colors.purple,
      type: 'DX',
    ),
  ],
  chartType: 'DX',
  alias: [],
);

void main() {
  for (final size in const [
    Size(390, 844),
    Size(599, 844),
    Size(600, 900),
    Size(768, 1024),
    Size(1024, 768),
    Size(1440, 900),
    Size(1920, 1080),
    Size(900, 360),
  ]) {
    testWidgets('content bounds and real song cards at $size', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ResponsivePageFrame(
              child: ResponsiveCardList(
                itemCount: 19,
                itemBuilder: (_, index) => SongCard(song: _song(index)),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final listRect = tester.getRect(find.byType(ResponsiveCardList));
      if (size.width < 600) {
        expect(listRect.left, 0);
        expect(listRect.width, size.width);
      } else {
        expect(listRect.width, lessThanOrEqualTo(1440));
        expect(listRect.center.dx, size.width / 2);
      }
      if (size.width >= 1024) {
        final first = tester.getRect(find.byType(SongCard).at(0));
        final second = tester.getRect(find.byType(SongCard).at(1));
        expect(first.top, second.top);
        expect(second.left, greaterThan(first.left));
      }
      await tester.drag(find.byType(ListView), const Offset(0, -1200));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('navigation resize preserves input and scroll state', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ResponsiveNavigationBody(
            items: const [
              BottomNavigationBarItem(
                icon: Icon(Icons.music_note),
                label: '歌曲',
              ),
              BottomNavigationBarItem(icon: Icon(Icons.person), label: '我的'),
            ],
            selectedIndex: 0,
            onSelected: (_) {},
            child: ListView(children: const [TextField()]),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), 'preserved search');
    final originalState = tester.state(find.byType(TextField));
    for (final size in const [
      Size(768, 1024),
      Size(1440, 900),
      Size(900, 200),
      Size(390, 844),
    ]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(tester.state(find.byType(TextField)), same(originalState));
      expect(find.text('preserved search'), findsOneWidget);
      expect(
        find.byType(NavigationRail),
        size.width >= 600 ? findsOneWidget : findsNothing,
      );
    }
  });

  testWidgets('desktop sidebar scrolls in short windows', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1440, 400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ResponsiveMasterDetail(
            header: Column(
              children: List.generate(
                30,
                (index) => SizedBox(height: 48, child: Text('Filter $index')),
              ),
            ),
            body: ListView(children: const [Text('results')]),
          ),
        ),
      ),
    );
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -1300),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Filter 29').hitTestable(), findsOneWidget);
    expect(find.text('results').hitTestable(), findsOneWidget);
  });

  testWidgets('score sliver keeps every item in order across columns', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              ResponsiveSliverCards(
                delegate: SliverChildBuilderDelegate(
                  (_, index) => SizedBox(
                    height: 120 + index * 5.0,
                    child: Text('Score $index'),
                  ),
                  childCount: 8,
                ),
              ),
            ],
          ),
        ),
      ),
    );
    for (var i = 0; i < 8; i++) {
      expect(find.text('Score $i'), findsOneWidget);
    }
    expect(
      tester.getTopLeft(find.text('Score 0')).dy,
      tester.getTopLeft(find.text('Score 2')).dy,
    );
    expect(
      tester.getTopLeft(find.text('Score 3')).dy,
      greaterThan(tester.getTopLeft(find.text('Score 2')).dy),
    );
    expect(tester.takeException(), isNull);
  });
}
