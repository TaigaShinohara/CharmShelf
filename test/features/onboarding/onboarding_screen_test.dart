import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/core/feedback/feedback_providers.dart';
import 'package:private_shelf/core/theme/app_theme.dart';
import 'package:private_shelf/features/onboarding/presentation/onboarding_screen.dart';
import 'package:private_shelf/features/onboarding/presentation/widgets/onboarding_scenes.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';

const _next = ValueKey('onboarding-next');
const _previous = ValueKey('onboarding-previous');
const _sample = ValueKey('onboarding-sample');
const _progress = ValueKey('onboarding-page-progress');

Widget subject({
  required VoidCallback onComplete,
  VoidCallback? onTrySample,
  bool preview = false,
  bool afterWelcome = false,
  bool disableAnimations = true,
  bool accessibleNavigation = false,
  double textScale = 1,
  Locale locale = const Locale('ja'),
  ThemeData? theme,
}) => ProviderScope(
  overrides: [hapticsEnabledProvider.overrideWith((ref) => false)],
  child: MaterialApp(
    locale: locale,
    theme: theme,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        disableAnimations: disableAnimations,
        accessibleNavigation: accessibleNavigation,
        textScaler: TextScaler.linear(textScale),
      ),
      child: child!,
    ),
    home: OnboardingScreen(
      onComplete: onComplete,
      onTrySample: onTrySample,
      preview: preview,
      afterWelcome: afterWelcome,
    ),
  ),
);

AppLocalizations _l10n(WidgetTester tester) => AppLocalizations.of(
  tester.element(find.byType(OnboardingScreen, skipOffstage: false)),
)!;

Finder _page(int index) => find.byKey(PageStorageKey('onboarding-page-$index'));

List<String> _titles(AppLocalizations l10n) => [
  l10n.onboardingCatalogTitle,
  l10n.onboardingTaggingTitle,
  l10n.onboardingOriginalTitle,
];

void _expectPage(WidgetTester tester, int index) {
  expect(tester.widget<Text>(find.byKey(_progress)).data, '${index + 1} / 3');
  expect(
    find.descendant(
      of: _page(index),
      matching: find.text(_titles(_l10n(tester))[index]),
    ),
    findsOneWidget,
  );
  expect(tester.takeException(), isNull);
}

Future<void> _tap(WidgetTester tester, Key key) async {
  final finder = find.byKey(key);
  await Scrollable.ensureVisible(tester.element(finder), alignment: .5);
  expect(finder.hitTestable(), findsOneWidget);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// 画面内へ寄せたあと、隠れておらず、48×48 以上で押せることを確かめる。
Future<void> _expectTapTarget(WidgetTester tester, Key key) async {
  final target = find.byKey(key);
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
  expect(target.hitTestable(), findsOneWidget, reason: '$key');
  final size = tester.getSize(target);
  const minimum = kMinInteractiveDimension;
  expect(size.width, greaterThanOrEqualTo(minimum), reason: '$key');
  expect(size.height, greaterThanOrEqualTo(minimum), reason: '$key');
}

Finder get _motions => find.byWidgetPredicate((widget) {
  final key = widget.key;
  return key is ValueKey<String> && key.value.startsWith('onboarding-motion-');
});

void main() {
  for (final locale in ['ja', 'en']) {
    testWidgets('$locale: sample charms can be toggled and revisited', (
      tester,
    ) async {
      await tester.pumpWidget(
        subject(
          onComplete: () {},
          locale: Locale(locale),
          disableAnimations: false,
        ),
      );
      await _tap(tester, _next);
      final l10n = _l10n(tester);
      const unwind = ValueKey(SampleCharm.unwind);
      const travel = ValueKey(SampleCharm.travel);
      await _expectTapTarget(tester, unwind);
      expect(find.text(l10n.onboardingCharmUnwind), findsOneWidget);
      await _tap(tester, unwind);
      expect(find.text(l10n.onboardingCharmUnwind), findsNWidgets(2));
      await _tap(tester, travel);
      expect(find.text(l10n.onboardingCharmTravel), findsOneWidget);
      await _tap(tester, _previous);
      await _tap(tester, _next);
      expect(find.text(l10n.onboardingCharmUnwind), findsNWidgets(2));
      await _tap(tester, unwind);
      expect(find.text(l10n.onboardingCharmUnwind), findsOneWidget);
      await _tap(tester, _next);
      _expectPage(tester, 2);
    });

    testWidgets('$locale: every page is shown in order before starting', (
      tester,
    ) async {
      var completed = 0;
      var samples = 0;
      await tester.pumpWidget(
        subject(
          onComplete: () => completed++,
          onTrySample: () => samples++,
          locale: Locale(locale),
        ),
      );
      final l10n = _l10n(tester);
      for (var page = 0; page < 3; page++) {
        _expectPage(tester, page);
        // 飛ばす操作はない。始める・見本は最後のページだけ。
        expect(find.text(l10n.onboardingSkip), findsNothing);
        expect(find.byKey(_sample), page == 2 ? findsOneWidget : findsNothing);
        expect(
          find.text(l10n.onboardingStart),
          page == 2 ? findsOneWidget : findsNothing,
        );
        expect(find.byKey(_previous), page == 0 ? findsNothing : findsOne);
        if (page < 2) await _tap(tester, _next);
      }
      final limits = find.text(l10n.onboardingDataLimits);
      await tester.ensureVisible(limits);
      expect(limits.hitTestable(), findsOneWidget);
      expect(completed, 0);
      await _tap(tester, _next);
      expect(completed, 1);
      expect(samples, 0);
    });

    testWidgets('$locale: the sample is offered at the end only once', (
      tester,
    ) async {
      var completed = 0;
      var samples = 0;
      await tester.pumpWidget(
        subject(
          onComplete: () => completed++,
          onTrySample: () => samples++,
          locale: Locale(locale),
        ),
      );
      await _tap(tester, _next);
      await _tap(tester, _next);
      await _tap(tester, _sample);
      expect(samples, 1);
      expect(tester.widget<FilledButton>(find.byKey(_next)).onPressed, isNull);
      expect(completed, 0);
    });

    testWidgets(
      '$locale: the three scenes tell one story with the same photos',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          subject(onComplete: () {}, locale: Locale(locale)),
        );
        Set<String> photoAssets(Finder scene) => tester
            .widgetList<Image>(
              find.descendant(of: scene, matching: find.byType(Image)),
            )
            .map((image) {
              final provider = image.image is ResizeImage
                  ? (image.image as ResizeImage).imageProvider
                  : image.image;
              return (provider as AssetImage).assetName;
            })
            .toSet();
        final scenes = <Set<String>>[];
        for (final (index, key) in [
          'onboarding-scene-catalog',
          'onboarding-scene-charms',
          'onboarding-scene-original',
        ].indexed) {
          final scene = find.byKey(ValueKey(key));
          expect(scene, findsOneWidget);
          scenes.add(photoAssets(scene));
          if (index < 2) await _tap(tester, _next);
        }
        expect(scenes.first, hasLength(3));
        expect(scenes[1], scenes.first);
        expect(scenes[2], scenes.first);
        expect(find.text(_l10n(tester).onboardingPreviewLabel), findsNothing);
      },
    );

    for (final height in [568.0, 400.0]) {
      testWidgets('$locale: pages at 320×$height and 200% remain operable', (
        tester,
      ) async {
        tester.view.physicalSize = Size(320, height);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var samples = 0;
        await tester.pumpWidget(
          subject(
            onComplete: () {},
            onTrySample: () => samples++,
            textScale: 2,
            locale: Locale(locale),
            // golden を除く CI でも、製品の見た目のまま押せるか確かめる。
            theme: AppTheme.light,
          ),
        );
        final l10n = _l10n(tester);
        final messages = [
          l10n.onboardingCatalogMessage,
          l10n.onboardingTaggingMessage,
          l10n.onboardingOriginalMessage,
        ];
        for (var page = 0; page < 3; page++) {
          _expectPage(tester, page);
          // 400px・200%では本文がページより長くなる。少なくとも読み始めが
          // 見えて、続きはスクロールで読めることを確かめる。
          final message = find.text(messages[page]);
          await tester.ensureVisible(message);
          final top = tester.getRect(message).topCenter + const Offset(0, 4);
          expect(tester.getRect(_page(page)).contains(top), isTrue);
          expect(
            tester
                .hitTestOnBinding(top)
                .path
                .any((entry) => entry.target == tester.renderObject(message)),
            isTrue,
          );
          await tester.drag(_page(page), const Offset(0, -1200));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          if (page > 0) await _expectTapTarget(tester, _previous);
          if (page == 2) await _expectTapTarget(tester, _sample);
          await _expectTapTarget(tester, _next);
          if (page < 2) await _tap(tester, _next);
        }
        await _tap(tester, _sample);
        expect(samples, 1);
      });
    }
  }

  testWidgets('system back returns to the previous page', (tester) async {
    var completed = 0;
    await tester.pumpWidget(subject(onComplete: () => completed++));
    await _tap(tester, _next);
    await _tap(tester, _next);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    _expectPage(tester, 1);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    _expectPage(tester, 0);
    expect(completed, 0);
  });

  testWidgets('settings preview shows the same pages and closes once', (
    tester,
  ) async {
    var closed = 0;
    await tester.pumpWidget(
      subject(onComplete: () => closed++, preview: true, onTrySample: () {}),
    );
    await _tap(tester, _next);
    await _tap(tester, _next);
    _expectPage(tester, 2);
    expect(find.byKey(_sample), findsNothing);
    expect(find.text(_l10n(tester).onboardingClose), findsOneWidget);
    await _tap(tester, _next);
    expect(closed, 1);
  });

  testWidgets('screen readers receive headings and progress', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      await tester.pumpWidget(subject(onComplete: () {}));
      for (var page = 0; page < 3; page++) {
        final l10n = _l10n(tester);
        final heading = find.text(_titles(l10n)[page]);
        await tester.ensureVisible(heading);
        expect(
          tester
              .getSemantics(heading)
              .getSemanticsData()
              .flagsCollection
              .isHeader,
          isTrue,
        );
        final progress = tester
            .getSemantics(find.byKey(_progress))
            .getSemanticsData();
        expect(progress.label, l10n.onboardingPagePosition(page + 1, 3));
        expect(progress.flagsCollection.isLiveRegion, isTrue);
        expect(
          tester.getSemantics(_page(page)).getSemanticsData().label,
          isNot(contains('assets/')),
        );
        if (page < 2) await _tap(tester, _next);
      }
    } finally {
      semantics.dispose();
    }
  });

  for (final setting in ['disableAnimations', 'accessibleNavigation']) {
    testWidgets('$setting displays static pages', (tester) async {
      await tester.pumpWidget(
        subject(
          onComplete: () {},
          disableAnimations: setting == 'disableAnimations',
          accessibleNavigation: setting == 'accessibleNavigation',
        ),
      );
      for (var page = 0; page < 3; page++) {
        _expectPage(tester, page);
        expect(_motions, findsNothing);
        if (page < 2) await _tap(tester, _next);
      }
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  }

  testWidgets('arrival motion never delays moving on', (tester) async {
    var completed = 0;
    await tester.pumpWidget(
      subject(
        onComplete: () => completed++,
        disableAnimations: false,
        afterWelcome: true,
      ),
    );
    expect(
      find.byKey(const ValueKey('onboarding-motion-catalog')),
      findsOneWidget,
    );
    for (var tap = 0; tap < 3; tap++) {
      await tester.tap(find.byKey(_next));
      await tester.pumpAndSettle();
    }
    expect(completed, 1);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
