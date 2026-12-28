import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/features/home/presentation/widgets/recent_collection_card.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/presentation/providers/tag_view_model.dart';
import 'package:private_shelf/features/library/presentation/screens/charm_shelf.dart';
import 'package:private_shelf/features/settings/domain/models/privacy_settings.dart';
import 'package:private_shelf/features/settings/presentation/providers/privacy_settings_provider.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';

class _Private extends PrivacySettingsNotifier {
  @override
  Future<PrivacySettings> build() async =>
      const PrivacySettings(useSecretThumbnailMode: true);
}

void main() {
  for (final count in [0, 5000]) {
    testWidgets('charm shelf with $count matches only builds visible works', (
      tester,
    ) async {
      final mood = Tag()
        ..id = 10
        ..name = 'Night';
      final works = List.generate(5000, (i) {
        final item = MediaItem()
          ..id = i + 1
          ..path = 'library/$i';
        item.collection.value = MediaCollection()
          ..path = item.path
          ..isCatalog = true
          ..title = 'Work $i';
        return item;
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            privacySettingsNotifierProvider.overrideWith(_Private.new),
            visibleTagListProvider.overrideWith((_) => AsyncData([mood])),
            shelfCatalogsProvider(10)
                .overrideWith((_) => Stream.value(works.take(count).toList())),
            shelfCatalogsProvider(null)
                .overrideWith((_) => Stream.value(works)),
          ],
          child: const MaterialApp(
            locale: Locale('ja'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: CharmShelfPage(initialId: 10),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final cards = find.byType(RecentCollectionCard);
      if (count == 0) {
        expect(cards, findsNothing);
        await tester.tap(find.text('この棚に作品を加える'));
        await tester.pumpAndSettle();
        expect(cards, findsWidgets);
        await tester.tap(find.text('キャンセル'));
        await tester.pumpAndSettle();
        expect(cards, findsNothing);
      } else {
        expect(cards, findsWidgets);
        expect(cards.evaluate().length, lessThan(100));
        expect(find.text('Work 0'), findsOneWidget);
        await tester.drag(
          find.byType(CustomScrollView).last,
          const Offset(0, -1200),
        );
        await tester.pumpAndSettle();
        expect(find.text('Work 0'), findsNothing);
        expect(cards, findsWidgets);
      }
      expect(tester.takeException(), isNull);
    });
  }

  test('チャームは付けている作品が多い順に並び、非表示は出ない', () {
    Tag tag(int id, String name) => Tag()
      ..id = id
      ..name = name;
    final calm = tag(1, '癒やし');
    final night = tag(2, '夜');
    final secret = tag(3, '秘密')..isHidden = true;
    final counted = countCharms([
      [calm, secret],
      [night, secret],
      [night, secret],
    ]);
    expect(counted.map((e) => (e.tag.name, e.count)), [('夜', 2), ('癒やし', 1)]);
  });
}
