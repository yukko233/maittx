import 'dart:math' as math;

import 'package:flutter/material.dart';

enum ChartPreviewLayoutMode { tablet, desktop }

/// Responsive shell for the chart stage and its supporting information.
///
/// Portrait layouts keep the 1:1 chart stage filling the full viewport width
/// while dividing all remaining vertical space between summary and controls
/// without outer page scrolling.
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
    final nearSquareWide = size.width >= 960 && size.width >= size.height * 0.9;
    final shortLandscape = size.width >= 700 && size.height < 600;
    return (landscape && (size.width >= 960 || shortLandscape)) ||
            nearSquareWide
        ? ChartPreviewLayoutMode.desktop
        : ChartPreviewLayoutMode.tablet;
  }

  /// Whether a portrait viewport should place summary and controls side-by-side
  /// below the full-width stage instead of stacking them vertically.
  static bool usesSplitPortraitDock(Size size) {
    final remaining = size.height - size.width;
    if (size.width >= 600) return remaining < 360;
    return size.width >= 420 && remaining < 190;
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
          if (!fullscreen && usesSplitPortraitDock(size)) {
            return _SplitPortraitChartPreviewLayout(
              stage: stage,
              summary: summary,
              controls: controls,
            );
          }
          return _PortraitChartPreviewLayout(
            stage: stage,
            summary: summary,
            controls: controls,
            fullscreen: fullscreen,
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
            fullscreen || usesSplitPortraitDock(size)
                ? _SplitPortraitChartPreviewLayout(
                    stage: stage,
                    summary: summary,
                    controls: controls,
                  )
                : _PortraitChartPreviewLayout(
                    stage: stage,
                    summary: summary,
                    controls: controls,
                    fullscreen: false,
                  ),
        };
      },
    );
  }
}

/// Scales [child] down only when its natural size exceeds the allocated slot,
/// keeping every control visible and tappable without outer page scrolling.
class _FitWithinSlot extends StatelessWidget {
  const _FitWithinSlot({required this.child, this.expandHeight = true});

  final Widget child;
  final bool expandHeight;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedWidth || !constraints.hasBoundedHeight) {
          return child;
        }
        if (constraints.maxWidth <= 0 || constraints.maxHeight <= 0) {
          return const SizedBox.shrink();
        }
        final content = FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.center,
          child: SizedBox(width: constraints.maxWidth, child: child),
        );
        if (expandHeight) {
          return SizedBox(
            width: constraints.maxWidth,
            height: constraints.maxHeight,
            child: content,
          );
        }
        return ConstrainedBox(
          constraints: BoxConstraints(
            minWidth: constraints.maxWidth,
            maxWidth: constraints.maxWidth,
            maxHeight: constraints.maxHeight,
          ),
          child: content,
        );
      },
    );
  }
}

/// Vertical portrait layout: full-width 1:1 stage on top, with summary hugging
/// its compact height and controls filling all remaining space without page scrolling.
class _PortraitChartPreviewLayout extends StatelessWidget {
  const _PortraitChartPreviewLayout({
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
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        final remaining = math.max(0.0, height - width);

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              key: ChartPreviewResponsiveLayout.stageKey,
              aspectRatio: 1,
              child: stage,
            ),
            if (fullscreen)
              Expanded(
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    color: Color(0xFF1C1D29),
                    border: Border(top: BorderSide(color: Colors.white12)),
                  ),
                  child: SafeArea(
                    key: ChartPreviewResponsiveLayout.controlsKey,
                    top: false,
                    child: _FitWithinSlot(child: controls),
                  ),
                ),
              )
            else
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: remaining * 0.44),
                      child: DecoratedBox(
                        key: ChartPreviewResponsiveLayout.summaryKey,
                        decoration: const BoxDecoration(
                          color: Color(0xFF161722),
                          border: Border(
                            top: BorderSide(color: Colors.white12),
                            bottom: BorderSide(color: Colors.white12),
                          ),
                        ),
                        child: _FitWithinSlot(
                          expandHeight: false,
                          child: summary,
                        ),
                      ),
                    ),
                    Expanded(
                      child: DecoratedBox(
                        decoration: const BoxDecoration(
                          color: Color(0xFF1C1D29),
                        ),
                        child: SafeArea(
                          key: ChartPreviewResponsiveLayout.controlsKey,
                          top: false,
                          child: _FitWithinSlot(child: controls),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Wide portrait layout (e.g. 3:4 / 5:7 tablets or fullscreen portrait):
/// full-width 1:1 stage on top, with summary and controls placed side-by-side
/// filling 100% of the remaining height without page scrolling.
class _SplitPortraitChartPreviewLayout extends StatelessWidget {
  const _SplitPortraitChartPreviewLayout({
    required this.stage,
    required this.summary,
    required this.controls,
  });

  final Widget stage;
  final Widget summary;
  final Widget controls;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AspectRatio(
          key: ChartPreviewResponsiveLayout.stageKey,
          aspectRatio: 1,
          child: stage,
        ),
        Expanded(
          child: DecoratedBox(
            decoration: const BoxDecoration(
              color: Color(0xFF1C1D29),
              border: Border(top: BorderSide(color: Colors.white12)),
            ),
            child: SafeArea(
              top: false,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    flex: 2,
                    child: DecoratedBox(
                      key: ChartPreviewResponsiveLayout.summaryKey,
                      decoration: const BoxDecoration(
                        color: Color(0xFF161722),
                      ),
                      child: _FitWithinSlot(child: summary),
                    ),
                  ),
                  const VerticalDivider(width: 1, color: Colors.white12),
                  Expanded(
                    flex: 3,
                    child: KeyedSubtree(
                      key: ChartPreviewResponsiveLayout.controlsKey,
                      child: _FitWithinSlot(child: controls),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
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
