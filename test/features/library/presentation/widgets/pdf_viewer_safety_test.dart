import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pdfrx/pdfrx.dart' as pdfrx;
import 'package:private_shelf/core/providers/path_provider.dart';
import 'package:private_shelf/features/library/domain/models/media_item.dart';
import 'package:private_shelf/features/library/presentation/widgets/pdf_viewer.dart';
import 'package:private_shelf/features/library/presentation/widgets/viewer_state_panel.dart';

import '../../../../helpers/test_helpers.dart';

/// What the app hands to pdfrx: the link handler and the load-failure hooks.
/// Rendering itself is pdfrx's job and is not exercised here.
void main() {
  late Directory documents;
  late List<Uri> launched;

  setUp(() {
    documents = Directory.systemTemp.createTempSync('pdf_viewer_safety_');
    File(p.join(documents.path, 'sample.pdf')).writeAsStringSync('%PDF-1.4\n');
    launched = [];
  });

  tearDown(() {
    documents.deleteSync(recursive: true);
  });

  Future<void> pumpViewer(WidgetTester tester) async {
    final item = MediaItem()
      ..id = 21
      ..path = 'sample.pdf'
      ..originalPath = 'sample.pdf'
      ..sourceType = MediaSourceType.localCopy
      ..type = MediaType.file;
    await tester.pumpWidget(
      createProviderApp(
        Scaffold(
          body: PdfViewer(
            item: item,
            launchExternalLink: (uri) async {
              launched.add(uri);
              return true;
            },
          ),
        ),
        overrides: [
          appDocumentsPathSyncProvider.overrideWith((ref) => documents.path),
        ],
      ),
    );
    await tester.pump();
  }

  Future<void> closeViewer(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  }

  pdfrx.PdfViewer viewerOf(WidgetTester tester) =>
      tester.widget<pdfrx.PdfViewer>(find.byType(pdfrx.PdfViewer));

  Future<void> tapLink(WidgetTester tester, pdfrx.PdfLink link) async {
    viewerOf(tester).params.linkHandlerParams!.onLinkTap(link);
    // The viewer shows an indeterminate loading state: pumpAndSettle would
    // never finish.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  pdfrx.PdfLink urlLink(String url) =>
      pdfrx.PdfLink(const [], url: Uri.parse(url));

  group('external links', () {
    testWidgets('pdfrx is given the app handler and no detected links', (
      tester,
    ) async {
      await pumpViewer(tester);
      // Without a handler, or with links detected from page text, a tap would
      // not be limited to the annotations the app checks and confirms.
      final params = viewerOf(tester).params.linkHandlerParams;
      expect(params, isNotNull);
      expect(params!.enableAutoLinkDetection, isFalse);
      await closeViewer(tester);
    });

    for (final url in [
      'https://example.com/document',
      'http://example.com/document',
      'mailto:reader@example.com',
      'tel:+81123456789',
    ]) {
      testWidgets('$url is not opened before confirmation or after cancel', (
        tester,
      ) async {
        await pumpViewer(tester);
        await tapLink(tester, urlLink(url));

        expect(find.byType(AlertDialog), findsOneWidget);
        expect(find.text(Uri.parse(url).toString()), findsOneWidget);
        expect(launched, isEmpty);

        await tester.tap(find.byTooltip('キャンセル').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(find.byType(AlertDialog), findsNothing);
        expect(launched, isEmpty);
        await closeViewer(tester);
      });
    }

    testWidgets('dismissing the confirmation does not open the link', (
      tester,
    ) async {
      await pumpViewer(tester);
      await tapLink(tester, urlLink('https://example.com/document'));

      await tester.tapAt(const Offset(5, 5));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(find.byType(AlertDialog), findsNothing);
      expect(launched, isEmpty);
      await closeViewer(tester);
    });

    testWidgets('OK opens exactly the confirmed destination once', (
      tester,
    ) async {
      final target = Uri.parse('https://example.com/document');
      await pumpViewer(tester);
      await tapLink(tester, pdfrx.PdfLink(const [], url: target));

      await tester.tap(find.text('OK'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(launched, [target]);
      await closeViewer(tester);
    });

    for (final url in [
      'javascript:alert(1)',
      'file:///private/document.pdf',
      'data:text/html,content',
      'intent://example.com',
      'https://user:password@example.com',
    ]) {
      testWidgets('$url gets neither a dialog nor a launch', (tester) async {
        await pumpViewer(tester);
        await tapLink(tester, urlLink(url));

        expect(find.byType(AlertDialog), findsNothing);
        expect(launched, isEmpty);
        await closeViewer(tester);
      });
    }

    testWidgets(
      'a URL carried next to a destination still needs confirmation',
      (tester) async {
        // Before the document is ready the destination cannot be used, so the
        // handler falls through to the URL.
        await pumpViewer(tester);
        await tapLink(
          tester,
          pdfrx.PdfLink(
            const [],
            url: Uri.parse('https://example.com/document'),
            dest: const pdfrx.PdfDest(1, pdfrx.PdfDestCommand.fit, null),
          ),
        );

        expect(find.byType(AlertDialog), findsOneWidget);
        expect(launched, isEmpty);
        await tester.tap(find.byTooltip('キャンセル').last);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
        expect(launched, isEmpty);
        await closeViewer(tester);
      },
    );
  });

  group('load failure', () {
    Future<void> reportLoad(
      WidgetTester tester,
      pdfrx.PdfViewer viewer, {
      required bool succeeded,
    }) async {
      // pdfrx calls setState right before it reports, so a frame follows. The
      // app applies a failure in that frame's post-frame callback.
      tester.binding.scheduleFrame();
      viewer.params.onDocumentLoadFinished!(viewer.documentRef, succeeded);
      await tester.pump();
      await tester.pump();
    }

    testWidgets('a failed load replaces the viewer with the failure panel', (
      tester,
    ) async {
      await pumpViewer(tester);
      final viewer = viewerOf(tester);

      await reportLoad(tester, viewer, succeeded: false);

      expect(find.byType(pdfrx.PdfViewer), findsNothing);
      final panel = tester.widget<ViewerStatePanel>(
        find.byType(ViewerStatePanel),
      );
      expect(panel.kind, ViewerFailureKind.decodeFailed);
      expect(panel.onRetry, isNotNull);
      expect(panel.onOpenExternal, isNotNull);
      expect(panel.onShare, isNotNull);
      await closeViewer(tester);
    });

    testWidgets('a successful load keeps the viewer', (tester) async {
      await pumpViewer(tester);
      final viewer = viewerOf(tester);

      await reportLoad(tester, viewer, succeeded: true);

      expect(find.byType(pdfrx.PdfViewer), findsOneWidget);
      expect(find.byType(ViewerStatePanel), findsNothing);
      await closeViewer(tester);
    });

    testWidgets('retry builds a new viewer and ignores the old failure', (
      tester,
    ) async {
      await pumpViewer(tester);
      final first = viewerOf(tester);
      await reportLoad(tester, first, succeeded: false);

      tester.widget<ViewerStatePanel>(find.byType(ViewerStatePanel)).onRetry!();
      await tester.pump();

      final second = viewerOf(tester);
      expect(second.key, isNot(first.key));

      await reportLoad(tester, first, succeeded: false);

      expect(find.byType(pdfrx.PdfViewer), findsOneWidget);
      expect(find.byType(ViewerStatePanel), findsNothing);
      await closeViewer(tester);
    });

    testWidgets("pdfrx's own error banner stays hidden", (tester) async {
      // The default banner shows raw error text and opens a help URL without
      // asking.
      await pumpViewer(tester);
      final viewer = viewerOf(tester);

      final banner = viewer.params.errorBannerBuilder!(
        tester.element(find.byType(pdfrx.PdfViewer)),
        const FormatException('broken'),
        null,
        viewer.documentRef,
      );

      expect(banner, isA<SizedBox>());
      expect((banner as SizedBox).width, 0);
      expect(banner.height, 0);
      await closeViewer(tester);
    });
  });
}
