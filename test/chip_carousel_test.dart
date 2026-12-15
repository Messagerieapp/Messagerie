import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/features/common/widgets.dart';

void main() {
  testWidgets('étiquettes en carrousel : flèches à la souris, molette et glisser font défiler', (t) async {
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 300,
          height: 44,
          child: ChipCarousel(children: [for (var i = 0; i < 12; i++) Chip(label: Text('Étiquette $i'))]),
        ),
      ),
    ));
    await t.pumpAndSettle();
    final list = t.widget<ListView>(find.byType(ListView));
    final ctrl = list.controller!;
    expect(ctrl.offset, 0);
    expect(find.byIcon(Icons.chevron_right_rounded), findsNothing); // au doigt : pas de flèches

    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(150, 22));
    await mouse.moveTo(const Offset(150, 22));
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.chevron_right_rounded), findsOneWidget);
    expect(find.byIcon(Icons.chevron_left_rounded), findsNothing);

    await t.tap(find.byIcon(Icons.chevron_right_rounded));
    await t.pumpAndSettle();
    expect(ctrl.offset, greaterThan(100));
    expect(find.byIcon(Icons.chevron_left_rounded), findsOneWidget);

    // molette verticale → défile à l'horizontale
    final before = ctrl.offset;
    await mouse.moveTo(const Offset(150, 22));
    t.binding.handlePointerEvent(const PointerScrollEvent(position: Offset(150, 22), scrollDelta: Offset(0, 80)));
    await t.pumpAndSettle();
    expect(ctrl.offset, greaterThan(before));

    // glisser à la souris
    final b2 = ctrl.offset;
    await t.dragFrom(const Offset(200, 22), const Offset(150, 0), kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(ctrl.offset, lessThan(b2));
  });
}
