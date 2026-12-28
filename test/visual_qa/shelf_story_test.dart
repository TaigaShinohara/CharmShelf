import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:isar/isar.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:private_shelf/core/feedback/feedback_providers.dart';
import 'package:private_shelf/core/providers/isar_provider.dart';
import 'package:private_shelf/core/providers/path_provider.dart';
import 'package:private_shelf/core/router/app_router.dart';
import 'package:private_shelf/core/theme/app_theme.dart';
import 'package:private_shelf/features/library/domain/models/collection.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/domain/models/tag.dart';
import 'package:private_shelf/features/library/domain/models/tag_facet.dart';
import 'package:private_shelf/features/library/domain/models/viewing_history.dart';
import 'package:private_shelf/features/settings/presentation/providers/privacy_settings_provider.dart';
import 'package:private_shelf/features/settings/domain/models/privacy_settings.dart';
import 'package:private_shelf/features/tab_navigation/presentation/main_tab_page.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';
import 'package:private_shelf/shared/widgets/feedback/app_snackbar.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _fontPath = String.fromEnvironment('UX_QA_FONT');
const _iconPath = String.fromEnvironment('UX_QA_ICON_FONT');
const _artPath = String.fromEnvironment('UX_QA_ART');
const _out = String.fromEnvironment(
  'UX_QA_OUTPUT',
  defaultValue: 'build/shelf_story',
);
const _dark = bool.fromEnvironment('UX_QA_DARK');
const _boundary = ValueKey('story-boundary');

typedef _Work = ({
  String title,
  String art,
  List<String> charms,
  int daysAgo,
  bool favorite,
  String? note,
});

const _works = <_Work>[
  (
    title: '夏の海辺',
    art: 'summer',
    charms: ['夏', '懐かしい'],
    daysAgo: 0,
    favorite: false,
    note: null,
  ),
  (
    title: '猫と暮らす',
    art: 'cat',
    charms: ['猫', '癒やし'],
    daysAgo: 1,
    favorite: true,
    note: null,
  ),
  (
    title: '夕暮れの町',
    art: 'dusk',
    charms: ['夕暮れ', '懐かしい'],
    daysAgo: 2,
    favorite: false,
    note: null,
  ),
  (
    title: '森のスケッチ',
    art: 'forest',
    charms: ['癒やし'],
    daysAgo: 3,
    favorite: false,
    note: null,
  ),
  (
    title: '星の観測ノート',
    art: 'night',
    charms: ['寝る前に', '癒やし'],
    daysAgo: 130,
    favorite: false,
    note: '眠れない夜に買った一冊。青がきれい。',
  ),
  (
    title: 'ばらの庭',
    art: 'rose',
    charms: ['宝物'],
    daysAgo: 60,
    favorite: true,
    note: null,
  ),
  (
    title: '雪の日の写真',
    art: 'snow',
    charms: ['懐かしい', '冬'],
    daysAgo: 330,
    favorite: false,
    note: 'はじめて北へ行った冬。',
  ),
  (
    title: '喫茶店めぐり',
    art: 'cafe',
    charms: ['疲れた日に'],
    daysAgo: 25,
    favorite: false,
    note: null,
  ),
  (
    title: '夜の街',
    art: 'city',
    charms: ['寝る前に'],
    daysAgo: 90,
    favorite: false,
    note: null,
  ),
  (
    title: '海のイラスト集',
    art: 'sea',
    charms: ['夏', '宝物'],
    daysAgo: 45,
    favorite: false,
    note: null,
  ),
];

class _Privacy extends PrivacySettingsNotifier {
  @override
  Future<PrivacySettings> build() async => const PrivacySettings();
}

/// 設定画面の「CharmShelfの物語」にある理想の場面を、本物のデータベースと
/// ファイルで通す。フォントと画像の指定がないときは何もしない。
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late Isar isar;

  setUpAll(() async {
    await Isar.initializeIsarCore(download: true);
    for (final (family, path) in [
      ('Roboto', _fontPath),
      ('FlutterTest', _fontPath),
      ('MaterialIcons', _iconPath),
    ]) {
      if (path.isEmpty) continue;
      final loader = FontLoader(family)
        ..addFont(File(path).readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
  });

  Future<void> settle(WidgetTester tester, [int rounds = 60]) async {
    for (var i = 0; i < rounds; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 6)),
      );
      await tester.pump(const Duration(milliseconds: 40));
    }
  }

  Future<void> shot(WidgetTester tester, String name) async {
    await settle(tester);
    final error = tester.takeException();
    if (error != null) debugPrint('EXCEPTION $name: $error');
    final box = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(_boundary),
    );
    await tester.runAsync(() async {
      final image = await box.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await Directory(_out).create(recursive: true);
      await File('$_out/$name.png').writeAsBytes(data!.buffer.asUint8List());
    });
  }

  Future<void> start(
    WidgetTester tester, {
    int count = 10,
    Map<String, Object> prefs = const {'tutorial.library.completed': true},
    bool charms = true,
    double textScale = 1,
    Size size = const Size(390, 844),
  }) async {
    SharedPreferences.setMockInitialValues(prefs);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      dir = await Directory.systemTemp.createTemp('shelf_story_');
      isar = await Isar.open(
        isarSchemas,
        directory: dir.path,
        name: p.basename(dir.path),
        inspector: false,
      );
      await _seed(isar, dir, count, charms);
    });
    // 読み込み中の処理が残っていると close が戻らないため、閉じずに終える。
    addTearDown(() => dir.deleteSync(recursive: true));
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => dir.path,
    );
    final theme = _withFont(_dark ? AppTheme.dark : AppTheme.light);
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const MainTabPage(),
          routes: ($appRoutes.first as GoRoute).routes,
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          isarProvider.overrideWith((ref) async => isar),
          appDocumentsPathSyncProvider.overrideWithValue(dir.path),
          hapticsEnabledProvider.overrideWith((ref) => false),
          privacySettingsNotifierProvider.overrideWith(_Privacy.new),
        ],
        child: MaterialApp.router(
          debugShowCheckedModeBanner: false,
          theme: theme,
          locale: const Locale('ja'),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          routerConfig: router,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: RepaintBoundary(
              key: _boundary,
              child: AppSnackBarOverlayHost(child: child!),
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 2));
    await settle(tester, 4);
  }

  final skip = _fontPath.isEmpty || _artPath.isEmpty;

  testWidgets('夜、棚を開いて気分で選び、再会して飾る', skip: skip, (tester) async {
    await start(tester);
    await shot(tester, '01_open_library');
    await tester.tap(find.text('ホーム').last);
    await shot(tester, '02_home');
    await tester.drag(
      find.byType(CustomScrollView).last,
      const Offset(0, -620),
    );
    await shot(tester, '03_home_scrolled');
    await tester.drag(find.byType(CustomScrollView).last, const Offset(0, 900));
    await settle(tester);
    await tester.tap(find.text('癒やし').hitTestable().first);
    await shot(tester, '04_mood');
    await tester.tap(find.text('星の観測ノート').hitTestable().first);
    await shot(tester, '05_viewer');
    await tester.tapAt(const Offset(195, 420));
    await shot(tester, '06_viewer_tapped');
    await tester.tapAt(const Offset(195, 420));
    await settle(tester);
    final charm = find.byKey(const ValueKey('viewer-charm'));
    if (charm.evaluate().isNotEmpty) {
      await tester.tap(charm);
      await shot(tester, '07_viewer_charm');
      await tester.tap(find.text('夏').hitTestable().last);
      await shot(tester, '08_viewer_charm_added');
      await tester.tap(find.byTooltip('閉じる').hitTestable().last);
      await settle(tester);
      await tester.fling(
        find.byType(PageView).last,
        const Offset(-300, 0),
        1000,
      );
      await shot(tester, '09_viewer_next_page');
    }
    await finish(tester);
  });

  testWidgets('案内と見送り', skip: skip, (tester) async {
    await start(tester, prefs: {});
    await shot(tester, '12_first_guide');
    await tester.tap(find.byType(FilledButton).last);
    await settle(tester);
    await tester.tap(find.text('ホーム').last);
    await settle(tester);
    await shot(tester, '12b_home');
    await tester.tap(find.byIcon(Icons.snooze_outlined).first);
    await settle(tester, 10);
    await shot(tester, '13_skipped');
    final undo = find.text('元に戻す');
    if (undo.evaluate().isNotEmpty) {
      await tester.tap(undo.last);
      await shot(tester, '14_undone');
    }
    await finish(tester);
  });

  testWidgets('一冊だけ迎えた棚', skip: skip, (tester) async {
    await start(tester, count: 1, charms: false);
    await shot(tester, '10_one_library');
    await tester.tap(find.text('ホーム').last);
    await shot(tester, '11_one_home');
    await tester.tap(find.text('夏の海辺 1').hitTestable().first);
    await shot(tester, '15_one_viewer');
    await finish(tester);
  });

  testWidgets('チャームの一覧', skip: skip, (tester) async {
    await start(tester);
    await tester.tap(find.byTooltip('チャームから選ぶ').hitTestable().first);
    await shot(tester, '30_charms');
    await finish(tester);
  });

  testWidgets('小さい画面と大きい文字', skip: skip, (tester) async {
    await start(tester, textScale: 2, size: const Size(320, 640));
    await shot(tester, '40_large_library');
    await tester.tap(find.byIcon(Icons.home_outlined).last);
    await shot(tester, '41_large_home');
    await tester.drag(
      find.byType(CustomScrollView).last,
      const Offset(0, -500),
    );
    await shot(tester, '42_large_home_scrolled');
    await tester.drag(
      find.byType(CustomScrollView).last,
      const Offset(0, -500),
    );
    await shot(tester, '43_large_home_scrolled');
    await finish(tester);
  });

  testWidgets('空の棚', skip: skip, (tester) async {
    await start(tester, count: 0, prefs: {});
    await shot(tester, '20_empty_library');
    await tester.tap(find.text('ホーム').last);
    await shot(tester, '21_empty_home');
    await finish(tester);
  });
}

ThemeData _withFont(ThemeData theme) {
  const family = 'Roboto';
  TextStyle? font(TextStyle? style) => style?.copyWith(fontFamily: family);
  ButtonStyle button(ButtonStyle? style) =>
      (style ?? const ButtonStyle()).copyWith(
        textStyle: WidgetStateProperty.resolveWith(
          (states) =>
              font(style?.textStyle?.resolve(states)) ??
              const TextStyle(fontFamily: family),
        ),
      );
  return theme.copyWith(
    textTheme: theme.textTheme.apply(fontFamily: family),
    primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: family),
    appBarTheme: theme.appBarTheme.copyWith(
      titleTextStyle: font(theme.appBarTheme.titleTextStyle),
    ),
    dialogTheme: theme.dialogTheme.copyWith(
      titleTextStyle: font(theme.dialogTheme.titleTextStyle),
      contentTextStyle: font(theme.dialogTheme.contentTextStyle),
    ),
    chipTheme: theme.chipTheme.copyWith(
      labelStyle: font(theme.chipTheme.labelStyle),
      secondaryLabelStyle: font(theme.chipTheme.secondaryLabelStyle),
    ),
    listTileTheme: theme.listTileTheme.copyWith(
      titleTextStyle: font(theme.listTileTheme.titleTextStyle),
      subtitleTextStyle: font(theme.listTileTheme.subtitleTextStyle),
    ),
    textButtonTheme: TextButtonThemeData(
      style: button(theme.textButtonTheme.style),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: button(theme.filledButtonTheme.style),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: button(theme.outlinedButtonTheme.style),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: button(theme.elevatedButtonTheme.style),
    ),
  );
}

Future<void> _seed(Isar isar, Directory dir, int count, bool charms) async {
  final now = DateTime.now();
  final names = <String>{for (final work in _works.take(count)) ...work.charms}
      .toList();
  final palette = [
    Colors.teal,
    Colors.indigo,
    Colors.orange,
    Colors.pink,
    Colors.blue,
    Colors.green,
    Colors.purple,
    Colors.brown,
  ];
  await isar.writeTxn(() async {
    final facet = TagFacet()
      ..name = '気分'
      ..createdAt = now;
    await isar.tagFacets.put(facet);
    final tags = <String, Tag>{};
    if (charms) {
      for (final (i, name) in names.indexed) {
        final tag = Tag()
          ..name = name
          ..facetId = facet.id
          ..key = Tag.buildKey(facet.id, name)
          ..colorValue = palette[i % palette.length].toARGB32()
          ..createdAt = now;
        await isar.tags.put(tag);
        tags[name] = tag;
      }
    }
    for (final (i, work) in _works.take(count).indexed) {
      final folder = 'library/${work.title}';
      final added = now.subtract(Duration(days: work.daysAgo + 20));
      final seen = now.subtract(Duration(days: work.daysAgo, hours: 2));
      await Directory(p.join(dir.path, folder)).create(recursive: true);
      final folderItem = MediaItem()
        ..uid = 'folder-$i'
        ..path = folder
        ..originalPath = work.title
        ..type = MediaType.folder
        ..parentPath = null
        ..addedAt = added
        ..updatedAt = added;
      await isar.mediaItems.put(folderItem);
      final files = <MediaItem>[];
      for (var k = 0; k < 4; k++) {
        final path = '$folder/${work.title} ${k + 1}.jpg';
        await File('$_artPath/${work.art}$k.jpg').copy(p.join(dir.path, path));
        final item = MediaItem()
          ..uid = 'file-$i-$k'
          ..path = path
          ..originalPath = path
          ..parentPath = folder
          ..size = 120000
          ..addedAt = added
          ..updatedAt = added;
        await isar.mediaItems.put(item);
        files.add(item);
      }
      final catalog = MediaCollection()
        ..uid = 'catalog-$i'
        ..path = folder
        ..title = work.title
        ..isCatalog = true
        ..isFavorite = work.favorite
        ..notes = work.note
        ..tier = work.favorite ? 5 : 0
        ..createdAt = added
        ..updatedAt = added
        ..lastViewedAt = seen
        ..coverImagePath = files.first.path
        ..lastViewedItemId = files.first.id;
      await isar.mediaCollections.put(catalog);
      catalog.items.add(folderItem);
      await catalog.items.save();
      if (charms) {
        catalog.tags.addAll(work.charms.map((name) => tags[name]!));
        await catalog.tags.save();
      }
      await isar.viewingHistorys.put(
        ViewingHistory()
          ..itemUid = files.first.uid!
          ..openedAt = seen,
      );
    }
  });
}
