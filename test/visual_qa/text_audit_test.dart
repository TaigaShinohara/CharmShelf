import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:private_shelf/core/feedback/feedback_providers.dart';
import 'package:private_shelf/core/providers/path_provider.dart';
import 'package:private_shelf/features/library/domain/models/media_filter.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/presentation/providers/library_view_model.dart';
import 'package:private_shelf/features/library/presentation/providers/library_view_settings_provider.dart';
import 'package:private_shelf/features/library/presentation/providers/media_filter_provider.dart';
import 'package:private_shelf/features/library/presentation/screens/internal_library_screen.dart';

import '../helpers/test_helpers.dart';

// 長い日本語・英数字のファイル名を、小さい画面から大きい画面まで、
// 文字サイズを変えて並べ、はみ出し（overflow）が起きないことを確かめる。
// UX_QA_FONT に日本語フォントを渡すと build/text_audit に画像も残す。
const _fontPath = String.fromEnvironment('UX_QA_FONT');
const _iconPath = String.fromEnvironment('UX_QA_ICON_FONT');

class _Filter extends MediaFilterNotifier {
  @override
  MediaFilter build() => const MediaFilter(
    rootOnly: true,
    onlyCatalogs: false,
    sourceType: MediaSourceType.localCopy,
  );
}

class _Items extends LibraryViewModel {
  _Items(this.items);
  final List<MediaItem> items;
  @override
  FutureOr<List<MediaItem>> build() => items;
}

const _names = [
  '夏休みの北海道旅行で撮った写真と動画のまとめフォルダ',
  'メモ.txt',
  '第一章_はじまりの朝_最終稿（修正版）.md',
  'IMG_20260815_123456789_HDR_PANORAMA.jpg',
  '取扱説明書.pdf',
  'ああああああああああああああああああああああああああああああ.png',
];

List<MediaItem> _items() => [
  for (final (i, n) in _names.indexed)
    MediaItem()
      ..id = i + 1
      ..path = 'library/$n'
      ..originalPath = '/tmp/$n'
      ..sourceType = MediaSourceType.localCopy
      ..type = i == 0 ? MediaType.folder : MediaType.file
      ..size = 123456789
      ..updatedAt = DateTime(2026, 12, 18)
      ..parentPath = null,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    for (final (family, path) in [
      ('FlutterTest', _fontPath),
      ('Roboto', _fontPath),
      ('MaterialIcons', _iconPath),
    ]) {
      if (path.isEmpty) continue;
      final loader = FontLoader(family);
      loader.addFont(File(path).readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
  });
  setUp(setupMockSharedPreferences);

  const sizes = {
    'se1': Size(320, 568),
    'android_s': Size(360, 640),
    'iphone': Size(390, 844),
    'tablet': Size(768, 1024),
  };
  const scales = [1.0, 1.3, 2.0];
  for (final mode in ViewMode.values) {
    for (final locale in const [Locale('ja'), Locale('en')]) {
      for (final MapEntry(key: sizeName, value: size) in sizes.entries) {
        for (final scale in scales) {
          final name =
              'library_${mode.name}_${locale.languageCode}_${sizeName}_x$scale';
          testWidgets(name, (tester) async {
            tester.view.physicalSize = size;
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.reset);
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(tester.platformDispatcher.clearAllTestValues);
            final errors = <String>[];
            final old = FlutterError.onError;
            FlutterError.onError = (d) {
              errors.add(d.exceptionAsString());
              old?.call(d);
            };
            await tester.pumpWidget(
              RepaintBoundary(
                key: const ValueKey('b'),
                child: createProviderApp(
                  const InternalLibraryScreen(),
                  locale: locale,
                  overrides: [
                    hapticsEnabledProvider.overrideWith((ref) => false),
                    mediaFilterNotifierProvider.overrideWith(_Filter.new),
                    libraryViewModelProvider.overrideWith(
                      () => _Items(_items()),
                    ),
                    globalViewModeProvider.overrideWithValue(mode),
                    appDocumentsPathSyncProvider.overrideWith((ref) => '/tmp'),
                  ],
                ),
              ),
            );
            await tester.pumpAndSettle();
            FlutterError.onError = old;
            if (_fontPath.isNotEmpty) {
              final boundary = tester.renderObject<RenderRepaintBoundary>(
                find.byKey(const ValueKey('b')),
              );
              await tester.runAsync(() async {
                final image = await boundary.toImage(pixelRatio: 1);
                final data = await image.toByteData(
                  format: ui.ImageByteFormat.png,
                );
                await Directory('build/text_audit').create(recursive: true);
                await File('build/text_audit/$name.png')
                    .writeAsBytes(data!.buffer.asUint8List());
                image.dispose();
              });
            }
            expect(errors, isEmpty, reason: name);
          });
        }
      }
    }
  }
}
