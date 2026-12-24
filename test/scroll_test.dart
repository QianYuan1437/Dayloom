import 'package:dayloom/scroll.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget app(Widget view, {TargetPlatform platform = TargetPlatform.windows}) =>
    MaterialApp(
      theme: ThemeData(platform: platform),
      scrollBehavior: const DayloomScrollBehavior(),
      home: Scaffold(body: SizedBox(width: 300, height: 300, child: view)),
    );

void main() {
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
