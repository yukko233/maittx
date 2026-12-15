import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maittx/page/chart_preview_responsive_layout.dart';

void main() {
  test('layout mode follows available shape instead of width alone', () {
    expect(
      ChartPreviewResponsiveLayout.modeFor(const Size(768, 1024)),
      ChartPreviewLayoutMode.tablet,
    );
    expect(
      ChartPreviewResponsiveLayout.modeFor(const Size(1024, 768)),
      ChartPreviewLayoutMode.desktop,
    );
    expect(
      ChartPreviewResponsiveLayout.modeFor(const Size(1440, 900)),
      ChartPreviewLayoutMode.desktop,
    );
    expect(
      ChartPreviewResponsiveLayout.modeFor(const Size(1000, 1000)),
      ChartPreviewLayoutMode.tablet,
    );
    expect(
      ChartPreviewResponsiveLayout.modeFor(const Size(768, 360)),
      ChartPreviewLayoutMode.desktop,
    );
  });

  for (final size in const [Size(320, 480), Size(392.5, 851), Size(430, 960)]) {
    testWidgets(
      'phone stage fills width and controls remain reachable at $size',
      (tester) async {
        tester.view.devicePixelRatio = 2.75;
        tester.view.physicalSize = size * tester.view.devicePixelRatio;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        for (final fullscreen in [false, true]) {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ChartPreviewResponsiveLayout(
                  fullscreen: fullscreen,
                  controlsVisible: true,
                  stage: const ColoredBox(color: Colors.black),
                  summary: const SizedBox(height: 150),
                  controls: const SizedBox(
                    height: 200,
                    child: Center(child: Text('play')),
                  ),
                ),
              ),
            ),
          );
          final stage = tester.getRect(
            find.byKey(ChartPreviewResponsiveLayout.stageKey),
          );
          expect(stage.size, Size.square(size.width));
          expect(
            tester
                .getTopLeft(
                  find.byKey(ChartPreviewResponsiveLayout.controlsKey),
                )
                .dy,
            greaterThanOrEqualTo(stage.bottom),
          );
          await tester.ensureVisible(find.text('play'));
          await tester.pumpAndSettle();
          expect(find.text('play').hitTestable(), findsOneWidget);
          expect(tester.takeException(), isNull);
        }
      },
    );
  }

  for (final size in const [
    Size(600, 840),
    Size(600, 900),
    Size(673.5, 1512.25),
    Size(768, 1024),
    Size(1000, 1000),
    Size(1024, 768),
    Size(1440, 900),
    Size(1920, 1080),
    Size(900, 360),
  ]) {
    testWidgets('chart preview regions remain usable at $size', (tester) async {
      await tester.binding.setSurfaceSize(size);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            backgroundColor: const Color(0xFF12131B),
            body: ChartPreviewResponsiveLayout(
              fullscreen: false,
              controlsVisible: true,
              stage: const ColoredBox(color: Colors.black),
              summary: const SizedBox(
                height: 112,
                child: Center(child: Text('statistics')),
              ),
              controls: SizedBox(
                height: 230,
                child: ListView(
                  children: const [
                    SizedBox(height: 180, child: Text('timeline')),
                    SizedBox(height: 180, child: Text('settings')),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final stage = tester.getRect(
        find.byKey(ChartPreviewResponsiveLayout.stageKey),
      );
      expect(stage.width, closeTo(stage.height, 0.01));
      expect(stage.width, lessThanOrEqualTo(size.height));

      final mode = ChartPreviewResponsiveLayout.modeFor(size);
      if (mode == ChartPreviewLayoutMode.tablet) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -180));
        await tester.pumpAndSettle();
      }
      final summary = tester.getRect(
        find.byKey(ChartPreviewResponsiveLayout.summaryKey),
      );
      if (mode == ChartPreviewLayoutMode.desktop) {
        expect(stage.right, lessThan(summary.left));
      } else {
        expect(stage.width, size.width);
        final currentStage = tester.getRect(
          find.byKey(ChartPreviewResponsiveLayout.stageKey),
        );
        expect(summary.top, greaterThan(currentStage.bottom));
        await tester.ensureVisible(
          find.byKey(ChartPreviewResponsiveLayout.controlsKey),
        );
        await tester.pumpAndSettle();
      }

      final scrollables = find.byType(Scrollable);
      expect(scrollables, findsWidgets);
      await tester.drag(scrollables.last, const Offset(0, -120));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('fullscreen hides all chrome and maximizes the stage', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1440, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ChartPreviewResponsiveLayout(
            fullscreen: true,
            controlsVisible: false,
            stage: ColoredBox(color: Colors.black),
            summary: Text('statistics'),
            controls: Text('controls'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final stage = tester.getRect(
      find.byKey(ChartPreviewResponsiveLayout.stageKey),
    );
    expect(stage.size, const Size.square(900));
    expect(find.byKey(ChartPreviewResponsiveLayout.summaryKey), findsNothing);
    expect(find.byKey(ChartPreviewResponsiveLayout.controlsKey), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'portrait fullscreen keeps stage above a scrollable control dock',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(768, 1024));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChartPreviewResponsiveLayout(
              fullscreen: true,
              controlsVisible: true,
              stage: const ColoredBox(color: Colors.black),
              summary: const SizedBox(height: 240, child: Text('statistics')),
              controls: ListView(
                children: const [
                  SizedBox(height: 600, child: Text('controls')),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final stage = tester.getRect(
        find.byKey(ChartPreviewResponsiveLayout.stageKey),
      );
      final controls = tester.getRect(
        find.byKey(ChartPreviewResponsiveLayout.controlsKey),
      );
      expect(stage.width, 768);
      expect(stage.bottom, lessThanOrEqualTo(controls.top));
      await tester.drag(
        find.descendant(
          of: find.byKey(ChartPreviewResponsiveLayout.controlsKey),
          matching: find.byType(Scrollable),
        ),
        const Offset(0, -300),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
