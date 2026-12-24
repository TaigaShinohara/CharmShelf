import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/shared/icons/library_action_icons.dart';

void main() {
  final cases = [
    (
      name: 'add',
      icon: const CharmIcon.add(),
      operation: const Offset(18, 16),
      gap: const Offset(14.3, 15.8),
    ),
    (
      name: 'charm selected',
      icon: const CharmIcon.filled(),
      operation: const Offset(12, 15),
      gap: const Offset(12, 3.6),
    ),
    (
      name: 'catalog',
      icon: const CatalogizeIcon(),
      operation: const Offset(18.5, 19.5),
      gap: const Offset(11.8, 19),
    ),
    (
      name: 'release',
      icon: const CatalogizeIcon.release(),
      operation: const Offset(8, 8),
      gap: const Offset(6.6, 5),
    ),
  ];

  for (final entry in cases) {
    for (final foreground in [Colors.black, Colors.white]) {
      testWidgets('${entry.name}: transparent gaps survive tint $foreground', (
        tester,
      ) async {
        final key = GlobalKey();
        const background = Color(0xFF326B92);
        await tester.pumpWidget(
          MaterialApp(
            home: Center(
              child: RepaintBoundary(
                key: key,
                child: ColoredBox(
                  color: background,
                  child: IconTheme(
                    data: IconThemeData(size: 384, color: foreground),
                    child: entry.icon,
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          final boundary =
              key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await boundary.toImage();
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          ))!;
          Color pixel(Offset point) {
            final x = (point.dx * image.width / 24).floor();
            final y = (point.dy * image.height / 24).floor();
            final offset = (y * image.width + x) * 4;
            return Color.fromARGB(
              bytes.getUint8(offset + 3),
              bytes.getUint8(offset),
              bytes.getUint8(offset + 1),
              bytes.getUint8(offset + 2),
            );
          }

          expect(
            pixel(entry.operation),
            foreground,
            reason: 'operation is visible',
          );
          expect(
            pixel(entry.gap),
            background,
            reason: 'cutout reveals background',
          );
          image.dispose();
        });
      });
    }
  }
}
