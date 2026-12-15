import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/gen_l10n/app_localizations.dart';

void main() {
  final en = lookupAppLocalizations(const Locale('en'));
  final ja = lookupAppLocalizations(const Locale('ja'));

  test('件数が1なら英語は単数形になる', () {
    expect(en.libraryItemCount(1), '1 item');
    expect(en.libraryFolderSummary(1, 1), '1 catalog, 1 file');
    expect(
      en.libraryFolderSummaryCounts(1, 1, 1),
      '1 folder, 1 file · 1 catalog',
    );
    expect(
      en.libraryBackupRestoreCompleted(1, 1),
      'Restored. Added 1 item; kept 1 existing item.',
    );
    expect(en.tagExportCompleted(1, 1), 'Exported 1 category and 1 charm');
    expect(
      en.startupOperationsBlockedMessage(1),
      '1 operation stopped partway last time and could not be undone. '
      'No files or records were deleted. Try again, or set this operation '
      'aside and continue.',
    );
  });

  test('件数が0や2以上なら英語は複数形になる', () {
    expect(en.libraryItemCount(0), '0 items');
    expect(en.libraryItemCount(2), '2 items');
    expect(en.libraryFolderSummary(2, 0), '2 catalogs, 0 files');
    expect(
      en.libraryFolderSummaryCounts(2, 3, 4),
      '2 folders, 3 files · 4 catalogs',
    );
    expect(
      en.libraryBackupRestoreCompleted(2, 0),
      'Restored. Added 2 items; kept 0 existing items.',
    );
    expect(en.tagExportCompleted(2, 3), 'Exported 2 categories and 3 charms');
    expect(
      en.startupOperationsBlockedMessage(2),
      '2 operations stopped partway last time and could not be undone. '
      'No files or records were deleted. Try again, or set these operations '
      'aside and continue.',
    );
  });

  test('複数の件数はそれぞれ独立して単数形と複数形を選ぶ', () {
    expect(
      en.referenceMigrationCounts(1, 2, 1),
      '1 file · 2 known bytes · 1 unknown size',
    );
    expect(
      en.settingsBackupCreateSummary(1, 2, 1),
      '1 catalog, 2 items, and 1 charm',
    );
  });

  test('日本語は件数で形が変わらない', () {
    for (final count in [1, 2]) {
      expect(ja.libraryItemCount(count), contains('$count'));
    }
  });
}
