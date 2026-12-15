import 'dart:math' as math;

import 'package:flutter/material.dart';

enum ChartPreviewLayoutMode { tablet, desktop }

/// Responsive shell for the chart stage and its supporting information.
class ChartPreviewResponsiveLayout extends StatelessWidget {
  const ChartPreviewResponsiveLayout({
    super.key,
    required this.stage,
    required this.summary,
    required this.controls,
    required this.fullscreen,
    required this.controlsVisible,
  });

  static const stageKey = ValueKey('chart-preview-responsive-stage');
  static const summaryKey = ValueKey('chart-preview-responsive-summary');
  static const controlsKey = ValueKey('chart-preview-responsive-controls');

  final Widget stage;
  final Widget summary;
  final Widget controls;
  final bool fullscreen;
  final bool controlsVisible;

  static ChartPreviewLayoutMode modeFor(Size size) {
    final landscape = size.width >= size.height * 1.08;
    final shortLandscape = size.width >= 700 && size.height < 600;
    return landscape && (size.width >= 960 || shortLandscape)
        ? ChartPreviewLayoutMode.desktop
        : ChartPreviewLayoutMode.tablet;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        if (fullscreen && !controlsVisible) {
          return Center(
            child: SizedBox.square(
              key: stageKey,
              dimension: size.shortestSide,
              child: stage,
            ),
          );
        }
        if (size.width < 600) {
          return SingleChildScrollView(
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: size.height),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  AspectRatio(key: stageKey, aspectRatio: 1, child: stage),
                  if (!fullscreen)
                    KeyedSubtree(key: summaryKey, child: summary),
                  SafeArea(key: controlsKey, top: false, child: controls),
                ],
              ),
            ),
          );
        }
        return switch (modeFor(size)) {
          ChartPreviewLayoutMode.desktop => _DesktopChartPreviewLayout(
            stage: stage,
            summary: summary,
            controls: controls,
            fullscreen: fullscreen,
          ),
          ChartPreviewLayoutMode.tablet =>
            fullscreen
                ? _FullscreenPortraitChartPreviewLayout(
                    stage: stage,
                    summary: summary,
                    controls: controls,
                  )
                : _TabletChartPreviewLayout(
                    stage: stage,
                    summary: summary,
                    controls: controls,
                  ),
        };
      },
    );
  }
}

class _DesktopChartPreviewLayout extends StatelessWidget {
  const _DesktopChartPreviewLayout({
    required this.stage,
    required this.summary,
    required this.controls,
    required this.fullscreen,
  });

  final Widget stage;
  final Widget summary;
  final Widget controls;
  final bool fullscreen;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final outerPadding = fullscreen ? 8.0 : 16.0;
        final gap = fullscreen ? 8.0 : 16.0;
        final railWidth = (constraints.maxWidth * 0.30).clamp(360.0, 460.0);
        final stageSide = math.max(
          0.0,
          math.min(
            constraints.maxHeight - outerPadding * 2,
            constraints.maxWidth - railWidth - gap - outerPadding * 2,
          ),
        );
        final contentWidth = stageSide + gap + railWidth;
        return Center(
          child: SizedBox(
            width: contentWidth,
            height: constraints.maxHeight,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: outerPadding),
              child: Row(
                children: [
                  SizedBox.square(
                    key: ChartPreviewResponsiveLayout.stageKey,
                    dimension: stageSide,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(fullscreen ? 8 : 14),
                      child: stage,
                    ),
                  ),
                  SizedBox(width: gap),
                  Expanded(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xFF1C1D29),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white12),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: Column(
                          children: [
                            KeyedSubtree(
                              key: ChartPreviewResponsiveLayout.summaryKey,
                              child: summary,
                            ),
                            const Divider(height: 1, color: Colors.white12),
                            Expanded(
                              child: KeyedSubtree(
                                key: ChartPreviewResponsiveLayout.controlsKey,
                                child: controls,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TabletChartPreviewLayout extends StatelessWidget {
  const _TabletChartPreviewLayout({
    required this.stage,
    required this.summary,
    required this.controls,
  });

  final Widget stage;
  final Widget summary;
  final Widget controls;

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: AspectRatio(
            key: ChartPreviewResponsiveLayout.stageKey,
            aspectRatio: 1,
            child: stage,
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          sliver: SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: _Panel(
                  key: ChartPreviewResponsiveLayout.summaryKey,
                  child: summary,
                ),
              ),
            ),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          sliver: SliverToBoxAdapter(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: _Panel(
                  key: ChartPreviewResponsiveLayout.controlsKey,
                  child: controls,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _FullscreenPortraitChartPreviewLayout extends StatelessWidget {
  const _FullscreenPortraitChartPreviewLayout({
    required this.stage,
    required this.summary,
    required this.controls,
  });

  final Widget stage;
  final Widget summary;
  final Widget controls;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final remaining = constraints.maxHeight - constraints.maxWidth;
        final panelHeight = remaining.clamp(180.0, 330.0);
        final content = Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            AspectRatio(
              key: ChartPreviewResponsiveLayout.stageKey,
              aspectRatio: 1,
              child: stage,
            ),
            SizedBox(
              height: panelHeight,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  color: Color(0xFF1C1D29),
                  border: Border(top: BorderSide(color: Colors.white12)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: SingleChildScrollView(
                        key: ChartPreviewResponsiveLayout.summaryKey,
                        child: summary,
                      ),
                    ),
                    const VerticalDivider(width: 1, color: Colors.white12),
                    Expanded(
                      flex: 3,
                      child: KeyedSubtree(
                        key: ChartPreviewResponsiveLayout.controlsKey,
                        child: controls,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
        return remaining < panelHeight
            ? SingleChildScrollView(child: content)
            : content;
      },
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF1C1D29),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white12),
      ),
      child: ClipRRect(borderRadius: BorderRadius.circular(14), child: child),
    );
  }
}
