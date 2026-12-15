import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:private_shelf/features/library/presentation/providers/import_flow_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ファイル選択のサイズは非同期で取得し、選択順を保つ', () async {
    SharedPreferences.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('files-scan-size');
    addTearDown(() => directory.delete(recursive: true));
    final small = File(p.join(directory.path, 'a.jpg'))
      ..writeAsBytesSync(List.filled(3, 1));
    final large = File(p.join(directory.path, 'b.jpg'))
      ..writeAsBytesSync(List.filled(4096, 2));
    final missing = p.join(directory.path, 'missing.jpg');
    final folder = Directory(p.join(directory.path, 'folder.jpg'))
      ..createSync();

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final paths = [large.path, missing, small.path, folder.path];
    await container
        .read(importFlowNotifierProvider.notifier)
        .startFilesScan(paths);

    final children = container
        .read(importFlowNotifierProvider)
        .rootNode!
        .children;
    expect(children.map((node) => node.relativePath), paths);
    // 実在するファイルだけがサイズを持つ。存在しない・フォルダは null のまま。
    expect(children.map((node) => node.size), [4096, null, 3, null]);
  });

  test('サイズ取得中に別の選択へ切り替わったら、古い選択を反映しない', () async {
    SharedPreferences.setMockInitialValues({});
    final directory = await Directory.systemTemp.createTemp('files-scan-race');
    addTearDown(() => directory.delete(recursive: true));
    final first = File(p.join(directory.path, 'first.jpg'))
      ..writeAsBytesSync([1]);
    final second = File(p.join(directory.path, 'second.jpg'))
      ..writeAsBytesSync([1, 2]);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(importFlowNotifierProvider.notifier);
    final firstScan = notifier.startFilesScan([first.path]);
    final secondScan = notifier.startFilesScan([second.path]);
    await Future.wait([firstScan, secondScan]);

    final children = container
        .read(importFlowNotifierProvider)
        .rootNode!
        .children;
    expect(children.map((node) => node.relativePath), [second.path]);
    expect(children.single.size, 2);
  });
}
