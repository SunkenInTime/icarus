import 'package:flutter/material.dart';

class AppScrollbar extends StatelessWidget {
  const AppScrollbar({
    super.key,
    required this.controller,
    required this.child,
    this.orientation,
  });

  final ScrollController controller;
  final Widget child;
  final ScrollbarOrientation? orientation;

  @override
  Widget build(BuildContext context) => RawScrollbar(
        trackVisibility: true,
        thumbVisibility: true,
        thumbColor: const Color(0xFF353435),
        scrollbarOrientation: orientation,
        thickness: 5,
        radius: const Radius.circular(10),
        controller: controller,
        crossAxisMargin: 3,
        mainAxisMargin: 5,
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
          child: child,
        ),
      );
}
