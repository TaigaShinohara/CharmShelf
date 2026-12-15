import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/core/services/library_storage_lock.dart';
import 'package:private_shelf/core/services/storage_operation_gate.dart';

void main() {
  tearDown(() => StorageOperationGate.recoveryRequired = false);

  /// 待ち行列に積んだ処理が進めるところまで進める。
  Future<void> settle() => Future<void>.delayed(Duration.zero);

  test('同じDBの処理は、前の処理が終わってから順に実行する', () async {
    final database = Object();
    final finishFirst = Completer<void>();
    final events = <String>[];

    final first = LibraryStorageLock.run(database, () async {
      events.add('first start');
      await finishFirst.future;
      events.add('first end');
      return 1;
    });
    final second = LibraryStorageLock.run(database, () async {
      events.add('second');
      return 2;
    });
    final third = LibraryStorageLock.run(database, () async {
      events.add('third');
      return 3;
    });
    await settle();
    expect(events, ['first start']);

    finishFirst.complete();
    expect(await Future.wait([first, second, third]), [1, 2, 3]);
    expect(events, ['first start', 'first end', 'second', 'third']);
  });

  test('別のDBの処理は、互いに待たない', () async {
    final finish = Completer<void>();
    final blocked = LibraryStorageLock.run(Object(), () => finish.future);
    var ran = false;

    await LibraryStorageLock.run(Object(), () async => ran = true);

    expect(ran, isTrue);
    finish.complete();
    await blocked;
  });

  test('失敗は呼び出し元に返し、後に続く処理は止めない', () async {
    final database = Object();
    final failed = LibraryStorageLock.run<void>(
      database,
      () async => throw StateError('broken'),
    );
    final next = LibraryStorageLock.run(database, () async => 'next');

    await expectLater(failed, throwsStateError);
    expect(await next, 'next');
    expect(StorageOperationGate.isBusy, isFalse);
  });

  test('ロックを持つ間は、データの移し替えを始められない', () async {
    final finish = Completer<void>();
    final running = LibraryStorageLock.run(Object(), () => finish.future);

    await expectLater(
      StorageOperationGate.maintenance(() async {}),
      throwsA(isA<StorageOperationBusy>()),
    );

    finish.complete();
    await running;
    await StorageOperationGate.maintenance(() async {});
  });

  test('移し替えや復旧待ちの間は、処理を実行せずに断る', () async {
    final database = Object();
    var ran = false;
    Future<void> attempt() =>
        LibraryStorageLock.run(database, () async => ran = true);

    final finish = Completer<void>();
    final maintenance = StorageOperationGate.maintenance(() => finish.future);
    await expectLater(attempt(), throwsA(isA<StorageOperationBusy>()));
    finish.complete();
    await maintenance;

    StorageOperationGate.recoveryRequired = true;
    await expectLater(attempt(), throwsA(isA<StorageOperationBusy>()));
    expect(ran, isFalse);

    StorageOperationGate.recoveryRequired = false;
    await attempt();
    expect(ran, isTrue);
  });
}
