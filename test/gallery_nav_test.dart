import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:messagerie/features/media/images.dart';

void main() {
  testWidgets('PC : flèches à l\'écran et au clavier pour passer d\'une photo à l\'autre', (t) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await t.pumpWidget(const MaterialApp(home: GalleryPage(mxcs: ['mxc://a/1', 'mxc://a/2', 'mxc://a/3'])));
    await t.pumpAndSettle();
    expect(find.text('1 / 3'), findsOneWidget);
    await t.tap(find.byIcon(Icons.chevron_right_rounded));
    await t.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await t.pumpAndSettle();
    expect(find.text('3 / 3'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await t.pumpAndSettle();
    expect(find.text('2 / 3'), findsOneWidget);
    // glisser à la souris
    await t.dragFrom(t.getCenter(find.byType(PageView)), const Offset(-600, 0), kind: PointerDeviceKind.mouse);
    await t.pumpAndSettle();
    expect(find.text('3 / 3'), findsOneWidget);
    debugDefaultTargetPlatformOverride = null;
  });
}
