import 'package:flutter/material.dart';
import 'entry.dart';

const teal = Color(0xff146b59);
const gold = Color(0xffffcf71);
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
  Color get muted => dark ? const Color(0xffa1b7b1) : const Color(0xff62736e);
  Color get green => colors.primary;
  Color get line => dark ? const Color(0xff334641) : const Color(0xffe2eae6);
  Color get mint => dark ? const Color(0xff254d42) : const Color(0xffdef1e8);
  Color accent(int i) =>
      dark ? Color.lerp(accents[i], Colors.white, .32)! : accents[i];
}

ThemeData theme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: teal, brightness: brightness)
      .copyWith(
        primary: dark ? const Color(0xff8ee0c2) : teal,
        surface: dark ? const Color(0xff1d2c29) : Colors.white,
        onSurface: dark ? const Color(0xffedf6f3) : const Color(0xff1a322c),
      );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    fontFamilyFallback: const [
      'Microsoft YaHei UI',
      'Noto Sans CJK SC',
      'Noto Sans SC',
      'sans-serif',
    ],
    scaffoldBackgroundColor: dark
        ? const Color(0xff12201d)
        : const Color(0xfff5f8f6),
    tooltipTheme: const TooltipThemeData(
      waitDuration: Duration(milliseconds: 400),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surface,
      height: 68,
      indicatorColor: dark ? const Color(0xff254d42) : const Color(0xffdef1e8),
    ),
    dialogTheme: DialogThemeData(backgroundColor: scheme.surface),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: dark ? const Color(0xff15221f) : const Color(0xfff3f6f4),
      border: OutlineInputBorder(
        borderRadius: radius(15),
        borderSide: BorderSide.none,
      ),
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
  FontWeight weight = FontWeight.w600,
}) => TextStyle(fontSize: size, color: color, fontWeight: weight);
Widget panel(
  BuildContext c,
  Widget child, {
  double padding = 20,
  Color? color,
}) => Container(
  padding: EdgeInsets.all(padding),
  decoration: BoxDecoration(
    color: color ?? c.colors.surface,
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
