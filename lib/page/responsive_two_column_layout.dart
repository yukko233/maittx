import 'package:flutter/material.dart';

class ResponsiveTwoColumnLayout extends StatelessWidget {
  final Widget mainContent;
  final Widget? sideContent;

  const ResponsiveTwoColumnLayout({
    super.key,
    required this.mainContent,
    this.sideContent,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth > 600 && sideContent != null) {
          // 两栏布局
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: mainContent),
              SizedBox(width: 16),
              Expanded(flex: 2, child: sideContent!),
            ],
          );
        } else {
          // 单栏布局
          return mainContent;
        }
      },
    );
  }
}
