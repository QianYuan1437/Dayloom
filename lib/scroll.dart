import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Reserve a lane outside the cards so dragging never covers a control.
double scrollGutter(BuildContext c) =>
    MediaQuery.sizeOf(c).width >= 790 ? 18 : 10;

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
      scrollbarOrientation: horizontal
          ? ScrollbarOrientation.bottom
          : ScrollbarOrientation.right,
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
    // Mask only the scrolling layer. Painting a scaffold-coloured gradient
    // over a translucent window would increase its alpha at the edges.
    final content = Stack(
      fit: StackFit.passthrough,
      children: [
        widget.child,
        if (start > 0) edge(-axis, start),
        if (end > 0) edge(axis, end),
      ],
    );
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (n) => update(n.metrics, n.depth),
      child: NotificationListener<ScrollNotification>(
        onNotification: (n) => update(n.metrics, n.depth),
        child: ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (bounds) {
            final length = math.max(
              1.0,
              horizontal ? bounds.width : bounds.height,
            );
            final a = (start / length).clamp(0.0, .5);
            final b = (end / length).clamp(0.0, .5);
            return LinearGradient(
              begin: -axis,
              end: axis,
              colors: [
                a > 0 ? Colors.transparent : Colors.white,
                Colors.white,
                Colors.white,
                b > 0 ? Colors.transparent : Colors.white,
              ],
              stops: [0, a, 1 - b, 1],
            ).createShader(bounds);
          },
          child: content,
        ),
      ),
    );
  }

  Widget edge(Alignment alignment, double extent) {
    final strength = extent / (horizontal ? 14 : 22);
    return Positioned.fill(
      child: IgnorePointer(
        child: Align(
          alignment: alignment,
          child: SizedBox(
            width: horizontal ? extent : double.infinity,
            height: horizontal ? double.infinity : extent,
            // BlendMode.src replaces pixels inside the isolated layer.
            // In particular, empty rows stay fully transparent.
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
                        blendMode: BlendMode.src,
                        filter: ui.ImageFilter.blur(
                          tileMode: TileMode.decal,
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
    );
  }
}
