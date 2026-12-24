import 'package:flutter/material.dart';
import 'entry.dart';
import 'scroll.dart';

const teal = Color(0xff146b59);
const gold = Color(0xffffcf71);
const palettes = [
  ('松绿', teal),
  ('海蓝', Color(0xff3769ba)),
  ('靛紫', Color(0xff6756b6)),
  ('湖青', Color(0xff087d8d)),
  ('浅金', Color(0xff996b0b)),
  ('暖橙', Color(0xffb9541d)),
  ('玫红', Color(0xffb03360)),
  ('石墨', Color(0xff526170)),
];
const accents = [
  Color(0xff3973cc),
  Color(0xffd67b36),
  Color(0xff8e64c6),
  Color(0xff1d9576),
  Color(0xffc95e7b),
];
const categoryIcons = [
  Icons.work_outline_rounded,
  Icons.local_cafe_outlined,
  Icons.auto_stories_outlined,
  Icons.directions_run_rounded,
  Icons.bookmark_border_rounded,
];

extension Palette on BuildContext {
  ColorScheme get colors => Theme.of(this).colorScheme;
  bool get dark => colors.brightness == Brightness.dark;
  Color get ink => colors.onSurface;
  Color get green => colors.primary;
  Color get muted => colors.onSurfaceVariant;
  Color get panelColor {
    final opacity = Theme.of(this).scaffoldBackgroundColor.a;
    // Preserve contrast for text, while the cards follow the backdrop.
    return colors.surface.withValues(alpha: .55 + .45 * opacity);
  }

  Color get line => colors.outlineVariant.withValues(alpha: dark ? .48 : .7);
  Color get mint => Color.alphaBlend(
    green.withValues(alpha: dark ? .18 : .11),
    colors.surface,
  );
  Color accent(int i) =>
      dark ? Color.lerp(accents[i], Colors.white, .32)! : accents[i];
}

ThemeData theme(Brightness brightness, [int index = 0]) {
  final dark = brightness == Brightness.dark;
  final seed = palettes[index].$2;
  final base = ColorScheme.fromSeed(seedColor: seed, brightness: brightness);
  final scheme = base.copyWith(
    primary: dark ? Color.lerp(seed, Colors.white, .57)! : seed,
    onPrimary: dark ? const Color(0xff121617) : Colors.white,
    surface: dark
        ? Color.alphaBlend(seed.withValues(alpha: .09), const Color(0xff1b2023))
        : Colors.white,
  );
  final outline = BorderSide(
    color: scheme.outlineVariant.withValues(alpha: dark ? .5 : .74),
  );
  final shape = RoundedRectangleBorder(borderRadius: radius(16));
  final button = ButtonStyle(
    shape: WidgetStatePropertyAll(shape),
    minimumSize: const WidgetStatePropertyAll(Size(48, 42)),
  );
  final menu = MenuStyle(
    backgroundColor: WidgetStatePropertyAll(scheme.surface),
    surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
    shape: WidgetStatePropertyAll(shape),
    side: WidgetStatePropertyAll(outline),
    elevation: const WidgetStatePropertyAll(5),
    padding: const WidgetStatePropertyAll(EdgeInsets.all(5)),
    maximumSize: const WidgetStatePropertyAll(Size(double.infinity, 340)),
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    sliderTheme: SliderThemeData(
      trackHeight: 4,
      tickMarkShape: SliderTickMarkShape.noTickMark,
      showValueIndicator: ShowValueIndicator.onDrag,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        final active =
            states.contains(WidgetState.dragged) ||
            states.contains(WidgetState.hovered);
        return scheme.primary.withValues(alpha: active ? .8 : .46);
      }),
      thickness: const WidgetStatePropertyAll(6),
      crossAxisMargin: 2,
      mainAxisMargin: 10,
      minThumbLength: 36,
      radius: const Radius.circular(8),
    ),
    menuTheme: MenuThemeData(style: menu),
    dropdownMenuTheme: DropdownMenuThemeData(menuStyle: menu),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surface,
      shape: shape.copyWith(side: outline),
    ),
    menuButtonTheme: MenuButtonThemeData(
      style: ButtonStyle(
        minimumSize: const WidgetStatePropertyAll(Size(148, 44)),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: radius(11)),
        ),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(style: button),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: button.copyWith(side: WidgetStatePropertyAll(outline)),
    ),
    textButtonTheme: TextButtonThemeData(style: button),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: radius(12)),
      side: outline,
    ),
    fontFamilyFallback: const [
      'Microsoft YaHei UI',
      'Noto Sans CJK SC',
      'Noto Sans SC',
      'sans-serif',
    ],
    scaffoldBackgroundColor: Color.alphaBlend(
      seed.withValues(alpha: dark ? .065 : .033),
      dark ? const Color(0xff101416) : const Color(0xfffafbfc),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: const Duration(milliseconds: 400),
      showDuration: const Duration(seconds: 4),
      constraints: const BoxConstraints(maxWidth: 300),
      margin: const EdgeInsets.all(10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: dark ? const Color(0xff373942) : const Color(0xff30303a),
        borderRadius: radius(10),
      ),
      textStyle: type(13, weight: FontWeight.w400, color: Colors.white),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surface,
      height: 68,
      indicatorColor: scheme.primary.withValues(alpha: dark ? .2 : .12),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surface,
      shape: RoundedRectangleBorder(borderRadius: radius(23)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerLow,
      enabledBorder: OutlineInputBorder(
        borderRadius: radius(16),
        borderSide: outline,
      ),
      border: OutlineInputBorder(borderRadius: radius(15), borderSide: outline),
      focusedBorder: OutlineInputBorder(
        borderRadius: radius(15),
        borderSide: BorderSide(color: scheme.primary, width: 1.5),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: radius(16)),
    ),
  );
}

BorderRadius radius([double r = 22]) => BorderRadius.circular(r);
TextStyle type(
  double size, {
  Color? color,
  FontWeight weight = FontWeight.w500,
}) => TextStyle(
  fontSize: size,
  height: 1.38,
  color: color,
  fontWeight: size >= 16 && weight == FontWeight.w500
      ? FontWeight.w600
      : weight,
);
Widget panel(
  BuildContext c,
  Widget child, {
  double padding = 20,
  Color? color,
}) => Container(
  padding: EdgeInsets.all(padding),
  decoration: BoxDecoration(
    color: color ?? c.panelColor,
    borderRadius: radius(),
    border: Border.all(color: c.line),
  ),
  child: child,
);
Widget gap([double d = 16]) => SizedBox(height: d, width: d);
Widget dot(Color color, [double size = 7]) => Container(
  width: size,
  height: size,
  decoration: BoxDecoration(color: color, shape: BoxShape.circle),
);
Widget categoryLabel(BuildContext c, int i) => Row(
  mainAxisSize: MainAxisSize.min,
  children: [dot(c.accent(i), 8), gap(7), Text(categories[i])],
);
void message(BuildContext c, String text, {VoidCallback? undo}) {
  ScaffoldMessenger.of(c)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        action: undo == null
            ? null
            : SnackBarAction(label: '撤销', onPressed: undo),
      ),
    );
}

Future<bool> confirm(
  BuildContext c,
  String title,
  String text,
  String action,
) async =>
    await showDialog<bool>(
      context: c,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(text),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

class Scene extends CustomPainter {
  final bool dark;
  Scene(this.dark);
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 240, size.height / 132);
    void fill(Path path, int color) =>
        canvas.drawPath(path, Paint()..color = Color(color));
    void circle(double x, double y, double r, int color) =>
        canvas.drawCircle(Offset(x, y), r, Paint()..color = Color(color));
    void stroke(Path p, double width, int color) => canvas.drawPath(
      p,
      Paint()
        ..color = Color(color)
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round,
    );
    circle(153, 52, 38, 0xffffd882);
    fill(
      Path()
        ..moveTo(2, 107)
        ..quadraticBezierTo(52, 24, 117, 80)
        ..quadraticBezierTo(172, 122, 222, 86)
        ..lineTo(221, 108)
        ..close(),
      0xffadddca,
    );
    fill(
      Path()
        ..moveTo(45, 108)
        ..cubicTo(103, 111, 160, 19, 238, 107)
        ..close(),
      0xff5ca58b,
    );
    fill(
      Path()
        ..moveTo(8, 107)
        ..quadraticBezierTo(78, 58, 178, 107)
        ..close(),
      0xff297d68,
    );
    for (final x in [35.0, 185.0, 204.0]) {
      final y = x == 204 ? 65.0 : 82.0;
      stroke(
        Path()
          ..moveTo(x, 106)
          ..lineTo(x, y),
        3,
        0xff145345,
      );
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, y), width: 15, height: 30),
        Paint()..color = const Color(0xff145345),
      );
    }
    stroke(
      Path()
        ..moveTo(74, 38)
        ..quadraticBezierTo(81, 35, 85, 42)
        ..quadraticBezierTo(87, 34, 95, 33),
      2.5,
      dark ? 0xffaedacb : 0xff287662,
    );
    stroke(
      Path()
        ..moveTo(98, 22)
        ..quadraticBezierTo(103, 21, 106, 25)
        ..quadraticBezierTo(108, 20, 112, 20),
      2,
      dark ? 0xffaedacb : 0xff287662,
    );
    stroke(
      Path()
        ..moveTo(56, 115)
        ..lineTo(135, 115)
        ..moveTo(148, 115)
        ..lineTo(181, 115)
        ..moveTo(88, 123)
        ..lineTo(149, 123),
      3,
      0xff97cbbb,
    );
  }

  @override
  bool shouldRepaint(Scene old) => old.dark != dark;
}

class RoundedChoice<T> extends StatelessWidget {
  const RoundedChoice({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onSelected,
  });
  final String label;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onSelected;
  @override
  Widget build(BuildContext context) {
    final c = context;
    final media = MediaQuery.of(c);
    final room =
        media.size.height - media.viewInsets.vertical - media.padding.vertical;
    // MenuAnchor disables the inherited scroll behaviour. Keep its focus,
    // positioning and dismissal, and give long choices their own viewport.
    return MenuAnchor(
      clipBehavior: Clip.antiAlias,
      menuChildren: [
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: (room - 64).clamp(80.0, 302.0),
          ),
          child: ScrollConfiguration(
            behavior: const DayloomScrollBehavior(),
            child: SingleChildScrollView(
              primary: false,
              padding: EdgeInsets.only(right: options.length > 6 ? 15 : 8),
              child: IntrinsicWidth(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final item in options.entries)
                      MenuItemButton(
                        onPressed: () => onSelected(item.key),
                        leadingIcon: Icon(
                          item.key == value ? Icons.check_rounded : null,
                          size: 18,
                          color: c.green,
                        ),
                        child: Text(
                          item.value,
                          style: type(
                            14,
                            color: item.key == value ? c.green : c.ink,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
      builder: (context, menu, _) => Semantics(
        label: label,
        expanded: menu.isOpen,
        child: OutlinedButton(
          onPressed: menu.isOpen ? menu.close : () => menu.open(),
          style: OutlinedButton.styleFrom(
            foregroundColor: c.ink,
            backgroundColor: menu.isOpen
                ? c.mint
                : c.colors.surfaceContainerLow,
            side: BorderSide(color: menu.isOpen ? c.green : c.line),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          ),
          child: Row(
            children: [
              Expanded(child: Text(options[value]!, style: type(14))),
              gap(6),
              Icon(
                menu.isOpen
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                size: 19,
                color: c.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
