import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/core/feedback/feedback_providers.dart';
import 'package:private_shelf/core/theme/app_theme.dart';
import 'package:private_shelf/features/onboarding/presentation/onboarding_screen.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';

// 初回の案内を1ページずつ画像にする。フォント未指定のCIでは、全ページを
// 最後までたどれること（はみ出しや押せないボタンがないこと）だけを確かめる。
const _fontPath = String.fromEnvironment('UX_QA_FONT');
const _iconPath = String.fromEnvironment('UX_QA_ICON_FONT');
const _boundaryKey = ValueKey('onboarding-preview-boundary');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (_fontPath.isNotEmpty) {
      final loader = FontLoader('UxPreview');
      loader.addFont(File(_fontPath).readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
    if (_iconPath.isNotEmpty) {
      final loader = FontLoader('MaterialIcons');
      loader.addFont(File(_iconPath).readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
  });

  Future<void> capture(WidgetTester tester, String name) async {
    expect(tester.takeException(), isNull);
    if (_fontPath.isEmpty) return;
    final imageElements = find.byType(Image).evaluate().toList();
    await tester.runAsync(() async {
      for (final element in imageElements) {
        await precacheImage((element.widget as Image).image, element);
      }
    });
    await tester.pumpAndSettle();
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_boundaryKey),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage(pixelRatio: 2);
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        final directory = Directory('build/onboarding_review');
        await directory.create(recursive: true);
        await File('${directory.path}/$name.png')
            .writeAsBytes(data!.buffer.asUint8List());
      } finally {
        image.dispose();
      }
    });
  }

  ThemeData previewTheme(bool dark) {
    var theme = dark ? AppTheme.dark : AppTheme.light;
    if (_fontPath.isEmpty) return theme;
    ButtonStyle font(ButtonStyle? style) =>
        (style ?? const ButtonStyle()).copyWith(
          textStyle: WidgetStateProperty.resolveWith(
            (states) => (style?.textStyle?.resolve(states) ?? const TextStyle())
                .copyWith(fontFamily: 'UxPreview'),
          ),
        );
    theme = theme.copyWith(
      textTheme: theme.textTheme.apply(fontFamily: 'UxPreview'),
      primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: 'UxPreview'),
      filledButtonTheme: FilledButtonThemeData(
        style: font(theme.filledButtonTheme.style),
      ),
      textButtonTheme: TextButtonThemeData(
        style: font(theme.textButtonTheme.style),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: font(theme.outlinedButtonTheme.style),
      ),
      chipTheme: theme.chipTheme.copyWith(
        labelStyle: theme.chipTheme.labelStyle?.copyWith(
          fontFamily: 'UxPreview',
        ),
      ),
    );
    return theme;
  }

  const variants = [
    (name: 'ja', locale: Locale('ja'), size: Size(390, 844), scale: 1.0),
    (name: 'ja_small', locale: Locale('ja'), size: Size(320, 568), scale: 1.0),
    (name: 'ja_large', locale: Locale('ja'), size: Size(390, 844), scale: 2.0),
    (name: 'en', locale: Locale('en'), size: Size(390, 844), scale: 1.0),
    (name: 'ja_dark', locale: Locale('ja'), size: Size(390, 844), scale: 1.0),
  ];

  for (final variant in variants) {
    testWidgets('onboarding pages ${variant.name}', (tester) async {
      tester.view.physicalSize = variant.size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var completed = false;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [hapticsEnabledProvider.overrideWith((ref) => false)],
          child: MaterialApp(
            theme: previewTheme(variant.name.endsWith('dark'))
                .copyWith(platform: TargetPlatform.android),
            locale: variant.locale,
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                disableAnimations: true,
                textScaler: TextScaler.linear(variant.scale),
              ),
              child: RepaintBoundary(key: _boundaryKey, child: child!),
            ),
            home: OnboardingScreen(
              onComplete: () => completed = true,
              onTrySample: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final next = find.byKey(const ValueKey('onboarding-next'));
      for (var page = 1; page <= 8 && !completed; page++) {
        await capture(tester, '${variant.name}_$page');
        expect(next.hitTestable(), findsOneWidget);
        await tester.tap(next);
        await tester.pumpAndSettle();
      }
      expect(completed, isTrue);
      expect(tester.takeException(), isNull);
    });
  }
}
