import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

void main() async {
  const srcDir = 'lib/l10n_src';
  final jaSrcDir = p.join(srcDir, 'ja');
  final enSrcDir = p.join(srcDir, 'en');

  // 1. ファイル構成のチェック
  stdout.writeln('--- Checking file consistency ---');
  final jaFiles = await _getArbFiles(jaSrcDir);
  final enFiles = await _getArbFiles(enSrcDir);

  final onlyInJaFiles = jaFiles.difference(enFiles);
  final onlyInEnFiles = enFiles.difference(jaFiles);

  var hasError = false;

  if (onlyInJaFiles.isNotEmpty) {
    stderr.writeln('Error: Files found only in JA:');
    for (final f in onlyInJaFiles) {
      stderr.writeln('  - $f (Missing in EN)');
    }
    hasError = true;
  }

  if (onlyInEnFiles.isNotEmpty) {
    stderr.writeln('Error: Files found only in EN:');
    for (final f in onlyInEnFiles) {
      stderr.writeln('  - $f (Missing in JA)');
    }
    hasError = true;
  }

  if (!hasError) {
    stdout.writeln('File consistency: OK!');
  }

  // 2. マージ済みファイルのキー整合性チェック
  stdout.writeln('\n--- Checking key consistency (Merged files) ---');
  final jaFile = File('lib/l10n/app_ja.arb');
  final enFile = File('lib/l10n/app_en.arb');

  if (!jaFile.existsSync() || !enFile.existsSync()) {
    stderr.writeln(
      'Error: Merged ARB files not found. Run merge_l10n.dart first.',
    );
    exitCode = 1;
    return;
  }

  final jaJson = jsonDecode(jaFile.readAsStringSync()) as Map<String, dynamic>;
  final enJson = jsonDecode(enFile.readAsStringSync()) as Map<String, dynamic>;

  final jaKeys = jaJson.keys
      .where((k) => !k.startsWith('@') && k != '@@locale')
      .toSet();
  final enKeys = enJson.keys
      .where((k) => !k.startsWith('@') && k != '@@locale')
      .toSet();

  final onlyInJa = jaKeys.difference(enKeys);
  final onlyInEn = enKeys.difference(jaKeys);

  if (onlyInJa.isEmpty && onlyInEn.isEmpty) {
    stdout.writeln('Key consistency: OK! All keys match between ja and en.');
  } else {
    hasError = true;
    if (onlyInJa.isNotEmpty) {
      stderr.writeln('\nKeys only in JA (${onlyInJa.length}):');
      for (final key in onlyInJa.toList()..sort()) {
        stderr.writeln('- $key');
      }
    }
    if (onlyInEn.isNotEmpty) {
      stderr.writeln('\nKeys only in EN (${onlyInEn.length}):');
      for (final key in onlyInEn.toList()..sort()) {
        stderr.writeln('- $key');
      }
    }
  }

  // 3. プレースホルダーとメタデータの整合性チェック
  stdout.writeln('\n--- Checking placeholder metadata ---');
  hasError = _checkMetadata(jaJson, 'JA') || hasError;
  hasError = _checkMetadata(enJson, 'EN') || hasError;

  stdout.writeln('\n--- Checking English plurals ---');
  hasError = _checkEnglishPlurals(enJson) || hasError;

  if (hasError) {
    exit(1);
  }
}

bool _checkMetadata(Map<String, dynamic> json, String label) {
  var hasError = false;
  final keys = json.keys.where((k) => !k.startsWith('@') && k != '@@locale');
  for (final key in keys) {
    final value = json[key];
    if (value is! String) continue;

    // プレースホルダー {xxx} を抽出
    final placeholderRegex = RegExp(r'\{([a-zA-Z0-9_]+)\}');
    final matches = placeholderRegex.allMatches(value);

    // pluralなどの複雑な構文は一旦除外（単純なプレースホルダーのみチェック）
    if (value.contains(', plural,') || value.contains(', select,')) {
      // plural/selectの場合はメタデータ必須
      if (!json.containsKey('@$key')) {
        hasError = true;
        stderr.writeln(
          'Error [$label]: Complex message "$key" is missing metadata (@$key).',
        );
      }
      continue;
    }

    if (matches.isNotEmpty) {
      if (!json.containsKey('@$key')) {
        hasError = true;
        stderr.writeln(
          'Error [$label]: Message "$key" has placeholders but missing metadata (@$key).',
        );
        continue;
      }

      final metadata = json['@$key'] as Map<String, dynamic>?;
      final placeholders = metadata?['placeholders'] as Map<String, dynamic>?;

      for (final match in matches) {
        final pName = match.group(1);
        if (placeholders == null || !placeholders.containsKey(pName)) {
          hasError = true;
          stderr.writeln(
            'Error [$label]: Placeholder "{$pName}" in "$key" is not defined in @$key.',
          );
        }
      }
    }
  }
  return hasError;
}

/// 英語は件数で語形が変わる。文字列でないプレースホルダーの後ろに複数形の
/// 名詞を素のまま置くと「1 items」になるので、ICU の plural を必須にする。
bool _checkEnglishPlurals(Map<String, dynamic> json) {
  // `{count} items`、`{count} deleted items` のように、3語先まで調べる。
  final followedByWords = RegExp(r'\{(\w+)\}((?:\s+[A-Za-z]+){1,3})');
  final optionalPlural = RegExp(r'\w\(s\)');

  var hasError = false;
  for (final MapEntry(:key, :value) in json.entries) {
    if (key.startsWith('@') || value is! String) continue;
    final metadata = json['@$key'] as Map<String, dynamic>?;
    final placeholders = metadata?['placeholders'] as Map<String, dynamic>?;

    final needsPlural = followedByWords
        .allMatches(_removePluralBlocks(value))
        .any((match) {
          final placeholder = placeholders?[match.group(1)];
          if ((placeholder as Map?)?['type'] == 'String') return false;
          final words = match.group(2)!.trim().split(RegExp(r'\s+'));
          return words.any((word) => word.endsWith('s'));
        });

    if (needsPlural || optionalPlural.hasMatch(value)) {
      hasError = true;
      stderr.writeln(
        'Error [EN]: "$key" needs ICU plural syntax '
        '(e.g. {count, plural, =1{1 item} other{{count} items}}).',
      );
    }
  }
  return hasError;
}

/// `{x, plural, ...}` の部分を、入れ子の波括弧ごと取り除く。
String _removePluralBlocks(String message) {
  final start = RegExp(r'\{\s*\w+\s*,\s*plural\s*,');
  var result = message;
  while (true) {
    final match = start.firstMatch(result);
    if (match == null) return result;
    var depth = 0;
    var end = match.start;
    do {
      if (result[end] == '{') depth++;
      if (result[end] == '}') depth--;
      end++;
    } while (depth > 0 && end < result.length);
    result = result.replaceRange(match.start, end, '');
  }
}

Future<Set<String>> _getArbFiles(String path) async {
  final dir = Directory(path);
  if (!await dir.exists()) return {};
  return dir
      .listSync()
      .where((e) => e is File && e.path.endsWith('.arb'))
      .map((e) => p.basename(e.path))
      .toSet();
}
