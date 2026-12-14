import 'dart:math' as math;

import 'package:flutter/material.dart';

/// All breakpoints use logical pixels and the space actually available.
abstract final class ResponsiveBreakpoints {
  static const double tablet = 600;
  static const double desktop = 1000;
  static const double contentMaxWidth = 1440;
}

/// Leaves the original phone layout (including its padding) untouched.
class ResponsivePageFrame extends StatelessWidget {
  const ResponsivePageFrame({
    super.key,
    required this.child,
    this.maxWidth = ResponsiveBreakpoints.contentMaxWidth,
  });

  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < ResponsiveBreakpoints.tablet ||
            !constraints.hasBoundedWidth) {
          return child;
        }
        final gutter = constraints.maxWidth < ResponsiveBreakpoints.desktop
            ? 16.0
            : 24.0;
        return Align(
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: math.min(maxWidth, constraints.maxWidth - gutter * 2),
            child: child,
          ),
        );
      },
    );
  }
}

/// Keeps the body in the same element slot when resizing, preserving tab state.
class ResponsiveNavigationBody extends StatelessWidget {
  const ResponsiveNavigationBody({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
    required this.child,
  });

  final List<BottomNavigationBarItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= ResponsiveBreakpoints.tablet;
        return Row(
          children: [
            SizedBox(
              width: wide ? (constraints.maxWidth >= 1200 ? 168 : 80) : 0,
              child: wide
                  ? SafeArea(
                      child: LayoutBuilder(
                        builder: (context, railConstraints) =>
                            SingleChildScrollView(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  minHeight: railConstraints.maxHeight,
                                ),
                                child: IntrinsicHeight(
                                  child: NavigationRail(
                                    extended: constraints.maxWidth >= 1200,
                                    minWidth: 80,
                                    minExtendedWidth: 168,
                                    labelType: constraints.maxWidth >= 1200
                                        ? NavigationRailLabelType.none
                                        : NavigationRailLabelType.all,
                                    selectedIndex: selectedIndex,
                                    onDestinationSelected: onSelected,
                                    destinations: [
                                      for (final item in items)
                                        NavigationRailDestination(
                                          icon: item.icon,
                                          label: Text(item.label ?? ''),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                      ),
                    )
                  : null,
            ),
            Expanded(child: child),
          ],
        );
      },
    );
  }
}

/// Same vertical header + expanded body on phones/tablets; independently
/// scrollable information/filter sidebar on desktop.
class ResponsiveMasterDetail extends StatelessWidget {
  const ResponsiveMasterDetail({
    super.key,
    required this.header,
    required this.body,
    this.showSidebar = true,
    this.sidebarWidth = 360,
  });

  final Widget header;
  final Widget body;
  final bool showSidebar;
  final double sidebarWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final wide =
            constraints.maxWidth >= ResponsiveBreakpoints.desktop ||
            (constraints.maxWidth >= 760 && constraints.maxHeight < 600);
        return Flex(
          direction: wide ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: wide
              ? CrossAxisAlignment.start
              : CrossAxisAlignment.center,
          children: [
            if (wide)
              SizedBox(
                width: showSidebar ? sidebarWidth : 0,
                child: showSidebar
                    ? SingleChildScrollView(child: header)
                    : null,
              )
            else if (constraints.maxWidth >= ResponsiveBreakpoints.tablet &&
                constraints.maxHeight < 600)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: constraints.maxHeight / 2,
                ),
                child: SingleChildScrollView(child: header),
              )
            else
              header,
            Expanded(child: body),
          ],
        );
      },
    );
  }
}

int _cardColumns(double width, double minCardWidth) =>
    width < ResponsiveBreakpoints.tablet
    ? 1
    : math.max(1, (width / minCardWidth).floor());

Widget _cardRow(
  BuildContext context,
  int row,
  int columns,
  int count,
  IndexedWidgetBuilder builder, {
  double spacing = 0,
}) => Row(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    for (var column = 0; column < columns; column++) ...[
      if (column > 0 && spacing > 0) SizedBox(width: spacing),
      Expanded(
        child: row * columns + column < count
            ? builder(context, row * columns + column)
            : const SizedBox.shrink(),
      ),
    ],
  ],
);

/// Variable-height rows avoid clipping long titles or scaled text. The original
/// single-column ListView and prototype are retained on narrow screens.
class ResponsiveCardList extends StatelessWidget {
  const ResponsiveCardList({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.controller,
    this.physics,
    this.prototypeItem,
    this.minCardWidth = 380,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;
  final ScrollController? controller;
  final ScrollPhysics? physics;
  final Widget? prototypeItem;
  final double minCardWidth;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = _cardColumns(constraints.maxWidth, minCardWidth);
      return ListView.builder(
        controller: controller,
        physics: physics,
        prototypeItem: columns == 1 ? prototypeItem : null,
        itemCount: (itemCount / columns).ceil(),
        itemBuilder: columns == 1
            ? itemBuilder
            : (context, row) =>
                  _cardRow(context, row, columns, itemCount, itemBuilder),
      );
    },
  );
}

class ResponsiveSliverCards extends StatelessWidget {
  const ResponsiveSliverCards({super.key, required this.delegate});

  final SliverChildBuilderDelegate delegate;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) {
      const spacing = 12.0;
      final columns = _cardColumns(
        constraints.crossAxisExtent + spacing,
        380 + spacing,
      );
      if (columns == 1) return SliverList(delegate: delegate);
      final count = delegate.childCount!;
      return SliverList(
        delegate: SliverChildBuilderDelegate(
          (context, row) => _cardRow(
            context,
            row,
            columns,
            count,
            (context, index) => delegate.builder(context, index)!,
            spacing: spacing,
          ),
          childCount: (count / columns).ceil(),
        ),
      );
    },
  );
}
