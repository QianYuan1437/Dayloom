import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Reserve a lane outside the cards so dragging never covers a control.
double scrollGutter(BuildContext c) =>
    MediaQuery.sizeOf(c).width >= 790 ? 14 : 8;

class DayloomScrollBehavior extends MaterialScrollBehavior {
  const DayloomScrollBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    final desktop = switch (getPlatform(context)) {
      TargetPlatform.windows ||
      TargetPlatform.linux ||
      TargetPlatform.macOS => true,
      _ => false,
    };
    final horizontal =
        axisDirectionToAxis(details.direction) == Axis.horizontal;
    return Scrollbar(
      controller: details.controller,
      thumbVisibility: desktop,
      thickness: desktop && !horizontal ? null : 3,
      child: MediaQuery.highContrastOf(context)
          ? child
          : _ScrollEdges(child: child),
    );
  }
}

/// Keep the thumb outside the filters. Metrics notifications also cover
/// resizing the window, opening the keyboard and filtering a list to zero.
class _ScrollEdges extends StatefulWidget {
  const _ScrollEdges({required this.child});

  final Widget child;

  @override
  State<_ScrollEdges> createState() => _ScrollEdgesState();
}

class _ScrollEdgesState extends State<_ScrollEdges> {
  double start = 0, end = 0;
  bool horizontal = false;

  bool update(ScrollMetrics m, int depth) {
    if (depth != 0) return false;
    final across = m.axis == Axis.horizontal;
    final limit = math.min(across ? 14.0 : 22.0, m.viewportDimension / 6);
    final reverse = axisDirectionIsReversed(m.axisDirection);
    final a = math.min(limit, reverse ? m.extentAfter : m.extentBefore);
    final b = math.min(limit, reverse ? m.extentBefore : m.extentAfter);
    if (start != a || end != b || horizontal != across) {
      setState(() {
        start = a;
        end = b;
        horizontal = across;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final axis = horizontal ? Alignment.centerRight : Alignment.bottomCenter;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => update(n.metrics, n.depth),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => update(n.metrics, n.depth),
        child: Stack(
          fit: StackFit.passthrough,
          children: [
            widget.child,
            if (start > 0) edge(-axis, start),
            if (end > 0) edge(axis, end),
          ],
        ),
      ),
    );
  }

  Widget edge(Alignment alignment, double extent) {
    final theme = Theme.of(context);
    final tint = context.findAncestorWidgetOfExactType<Dialog>() != null
        ? theme.colorScheme.surface
        : theme.scaffoldBackgroundColor;
    final strength = extent / (horizontal ? 14 : 22);
    return Positioned.fill(
      child: IgnorePointer(
        child: Align(
          alignment: alignment,
          child: SizedBox(
            width: horizontal ? extent : double.infinity,
            height: horizontal ? double.infinity : extent,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: -alignment,
                  end: alignment,
                  colors: [
                    tint.withValues(alpha: 0),
                    tint.withValues(alpha: .18 * tint.a * strength),
                    tint.withValues(alpha: .94 * tint.a * strength),
                  ],
                ),
              ),
              // Only filter narrow edge strips. The centre stays sharp and
              // neither gestures nor the scrollbar are composited into them.
              child: Flex(
                direction: horizontal ? Axis.horizontal : Axis.vertical,
                verticalDirection: alignment.y < 0
                    ? VerticalDirection.up
                    : VerticalDirection.down,
                textDirection: alignment.x < 0
                    ? TextDirection.rtl
                    : TextDirection.ltr,
                children: [
                  for (final sigma in const [.65, 1.5, 3.0])
                    Expanded(
                      child: ClipRect(
                        child: BackdropFilter(
                          filter: ui.ImageFilter.blur(
                            sigmaX: sigma * strength,
                            sigmaY: sigma * strength,
                          ),
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
