import 'dart:ui' as ui;
import 'package:flutter/rendering.dart';
import 'package:dayloom/scroll.dart';
import 'package:dayloom/style.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget app(Widget view, {TargetPlatform platform = TargetPlatform.windows}) =>
    MaterialApp(
      theme: ThemeData(platform: platform),
      scrollBehavior: const DayloomScrollBehavior(),
      home: Scaffold(body: SizedBox(width: 300, height: 300, child: view)),
    );

void main() {
  testWidgets(
    'transparent scroll edges leave blank background pixels unchanged',
    (t) async {
      final controller = ScrollController(initialScrollOffset: 100);
      addTearDown(controller.dispose);
      final key = GlobalKey();
      for (final bg in const [
        Color(0x40101416),
        Color(0xaafafbfc),
        Color(0xcc101416),
      ]) {
        await t.pumpWidget(
          MaterialApp(
            scrollBehavior: const DayloomScrollBehavior(),
            theme: ThemeData(
              platform: TargetPlatform.windows,
              scaffoldBackgroundColor: bg,
            ),
            home: Center(
              child: RepaintBoundary(
                key: key,
                child: SizedBox(
                  width: 240,
                  height: 200,
                  child: ColoredBox(
                    color: bg,
                    child: SingleChildScrollView(
                      controller: controller,
                      child: const SizedBox(
                        height: 600,
                        width: 240,
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: ColoredBox(
                            color: Colors.blue,
                            child: SizedBox(width: 80, height: 600),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        expect(find.byType(BackdropFilter), findsNWidgets(6));
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final pixels = await t.runAsync(() async {
          final image = await boundary.toImage();
          final result = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          image.dispose();
          return result!;
        });
        int rgba(int x, int y) => pixels!.getUint32((y * 240 + x) * 4);
        for (var y = 0; y < 200; y++) {
          expect(
            rgba(80, y),
            rgba(80, 100),
            reason: 'Unexpected edge tint at y=$y',
          );
        }
        int alpha(int y) => rgba(180, y) & 255;
        expect(alpha(0), lessThan(alpha(12)));
        expect(alpha(199), lessThan(alpha(187)));
        expect(alpha(100), 255);
      }
    },
  );

  testWidgets(
    'long choice menu has independent edge blur and scrolls to last entry',
    (t) async {
      var selected = -1;
      await t.pumpWidget(
        app(
          Center(
            child: RoundedChoice<int>(
              label: '选择',
              value: 0,
              options: {for (int i = 0; i < 12; i++) i: 'entry $i'},
              onSelected: (n) => selected = n,
            ),
          ),
        ),
      );
      await t.tap(find.text('entry 0'));
      await t.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNWidgets(3));
      await t.ensureVisible(find.text('entry 11'));
      await t.pumpAndSettle();
      await t.tap(find.text('entry 11'));
      await t.pumpAndSettle();
      expect(selected, 11);
    },
  );

  testWidgets('blur follows each edge and disappears when content fits', (
    t,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    Widget view(int length) => app(
      ListView.builder(
        controller: controller,
        itemCount: length,
        itemExtent: 48,
        itemBuilder: (_, i) => Text('item $i'),
      ),
    );
    await t.pumpWidget(view(40));
    await t.pumpAndSettle();
    final blur = find.byType(BackdropFilter);
    expect(t.getTopLeft(blur.first).dy, greaterThan(270));
    final bands = blur.evaluate().length;
    expect(bands, greaterThan(1));
    controller.jumpTo(150);
    await t.pumpAndSettle();
    expect(blur, findsNWidgets(bands * 2));
    controller.jumpTo(controller.position.maxScrollExtent);
    await t.pumpAndSettle();
    expect(blur, findsNWidgets(bands));
    expect(t.getTopLeft(blur.last).dy, lessThan(24));
    await t.pumpWidget(view(1));
    await t.pumpAndSettle();
    expect(blur, findsNothing);
  });

  testWidgets('desktop thumb remains draggable outside the blur', (t) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await t.pumpWidget(
      app(
        SingleChildScrollView(
          controller: controller,
          child: const SizedBox(height: 900, width: 300),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(find.byType(Scrollbar), findsOneWidget);
    await t.dragFrom(const Offset(295, 50), const Offset(0, 80));
    await t.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
  });

  testWidgets('nested chip row scrolls independently on Android', (t) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    await t.pumpWidget(
      app(
        ListView(
          children: [
            SingleChildScrollView(
              controller: controller,
              scrollDirection: Axis.horizontal,
              child: const SizedBox(height: 44, width: 900),
            ),
          ],
        ),
        platform: TargetPlatform.android,
      ),
    );
    await t.pumpAndSettle();
    await t.dragFrom(const Offset(292, 20), const Offset(-130, 0));
    await t.pumpAndSettle();
    expect(controller.offset, greaterThan(0));
    for (final e in find.byType(BackdropFilter).evaluate()) {
      expect(e.size!.height, 44);
    }
  });
}
