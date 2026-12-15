import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 「外部アプリで開く」の Android 実装は依存パッケージ内の Java で、host の
/// テストからは実行できない。そのため、アプリが実際に解決している版の
/// ソースを読み、相手に渡す権限が広がっていないことを確かめる。
void main() {
  late String source;

  setUpAll(() {
    final config = File('.dart_tool/package_config.json').absolute;
    final json = jsonDecode(config.readAsStringSync()) as Map<String, Object?>;
    final package = (json['packages'] as List)
        .cast<Map<String, Object?>>()
        .singleWhere((entry) => entry['name'] == 'open_file_android');
    final root = Uri.parse('${package['rootUri']}/');
    final plugin = config.uri
        .resolveUri(root)
        .resolve(
          'android/src/main/java/com/crazecoder/openfile/'
          'OpenFilePlugin.java',
        );
    source = File.fromUri(plugin).readAsStringSync();
  });

  test('開く相手には読み取り権限だけを渡す', () {
    final start = source.indexOf('private void startActivity()');
    final end = source.indexOf('private void openApkFile()');
    expect(start, isNonNegative);
    expect(end, greaterThan(start));
    final launch = source.substring(start, end);

    expect(launch, contains('FLAG_GRANT_READ_URI_PERMISSION'));
    expect(launch, isNot(contains('FLAG_GRANT_WRITE_URI_PERMISSION')));
  });

  test('対応する全アプリへの取り消されない権限付与をしない', () {
    expect(source, isNot(contains('grantUriPermission(')));
  });
}
