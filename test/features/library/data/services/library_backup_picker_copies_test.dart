import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;

import 'package:private_shelf/app/initialization_flow.dart';
import 'package:private_shelf/features/library/data/services/library_backup_picker_copies.dart';
import 'package:private_shelf/features/library/data/services/library_backup_service.dart';

class _Service extends Mock implements LibraryBackupService {}

void main() {
  late Directory temp;
  late Directory cache;
  late LibraryBackupPickerCopies copies;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('picker_copies_');
    cache = await Directory(p.join(temp.path, 'cache')).create();
    copies = LibraryBackupPickerCopies(cache);
  });
  tearDown(() => temp.delete(recursive: true));

  Future<File> write(String path) async {
    final file = File(p.join(temp.path, path));
    await file.parent.create(recursive: true);
    return file.writeAsString('synthetic');
  }

  test('a picker copy is deleted together with its empty folder', () async {
    final copy = await write('cache/file_picker/1/chosen.tagshelf');

    await copies.remove(copy);
    await copies.remove(copy); // 消し終えた後に呼んでも失敗しない。

    expect(await copy.exists(), isFalse);
    expect(await copy.parent.exists(), isFalse);
  });

  test('a file outside the picker cache is never deleted', () async {
    final original = await write('documents/chosen.tagshelf');
    final beside = await write('cache/other/chosen.tagshelf');
    final escaping = await write('cache/file_picker-old/chosen.tagshelf');
    await Directory(p.join(cache.path, 'file_picker')).create();

    await copies.remove(original);
    await copies.remove(beside);
    await copies.remove(escaping);
    await copies.remove(
      File(p.join(cache.path, 'file_picker', '..', 'other', 'chosen.tagshelf')),
    );

    expect(await original.exists(), isTrue);
    expect(await beside.exists(), isTrue);
    expect(await escaping.exists(), isTrue);
  });

  test('startup removes left backup copies but no other picked file', () async {
    final left = await write('cache/file_picker/1/left.tagshelf');
    final upper = await write('cache/file_picker/2/LEFT.TAGSHELF');
    final imported = await write('cache/file_picker/3/photo.jpg');
    final service = _Service();
    when(service.recoverInterruptedRestores).thenThrow(
      const FileSystemException('restore recovery unavailable'),
    );
    final container = ProviderContainer(
      overrides: [
        libraryBackupServiceProvider.overrideWith((ref) async => service),
        libraryBackupPickerCopiesProvider.overrideWith((ref) async => copies),
      ],
    );
    addTearDown(container.dispose);

    await container.read(interruptedRestoreRecoveryRunnerProvider)();

    expect(await left.exists(), isFalse);
    expect(await upper.exists(), isFalse);
    expect(await imported.exists(), isTrue);
  });

  test('nothing to sweep when the picker never made a copy', () async {
    await copies.removeAll();

    expect(await cache.list().isEmpty, isTrue);
  });
}
