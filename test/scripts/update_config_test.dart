import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

import '../../scripts/update_config.dart' as generator;

/// template_config.yaml のキーを、生成されるAppConfigに結びつけて確かめる。
///
/// キーを足したのに実装へ渡っていない、実装を消したのにキーだけ残った、
/// という状態を防ぐ。

/// AppConfig を経由せず、別の仕組みが直接読むキー。
const _readOutsideAppConfig = {'company.email'};

Object? _plain(Object? value) => switch (value) {
  YamlMap() => {
    for (final entry in value.entries) '${entry.key}': _plain(entry.value),
  },
  YamlList() => [for (final item in value) _plain(item)],
  _ => value,
};

Map<String, Object?> _loadTemplate() {
  final text = File('template_config.yaml').readAsStringSync();
  return _plain(loadYaml(text)) as Map<String, Object?>;
}

/// 葉（値）までのキーの並び。リストは1つの値として扱う。
Iterable<List<String>> _leafPaths(
  Map<String, Object?> map, [
  List<String> prefix = const [],
]) sync* {
  for (final entry in map.entries) {
    final path = [...prefix, entry.key];
    final value = entry.value;
    if (value is Map<String, Object?>) {
      yield* _leafPaths(value, path);
    } else {
      yield path;
    }
  }
}

Object? _read(Map<String, Object?> map, List<String> path) {
  Object? current = map;
  for (final key in path) {
    current = (current as Map<String, Object?>)[key];
  }
  return current;
}

Map<String, Object?> _copy(Map<String, Object?> map) =>
    jsonDecode(jsonEncode(map)) as Map<String, Object?>;

void _write(Map<String, Object?> map, List<String> path, Object? value) {
  var current = map;
  for (final key in path.take(path.length - 1)) {
    current = current[key] as Map<String, Object?>;
  }
  current[path.last] = value;
}

/// 値を変えたとき、確実に別の値になるものを返す。
Object? _changed(List<String> path, Object? value) {
  final name = path.join('.');
  if (name == 'animation.preset') {
    return value == 'dynamic' ? 'subtle' : 'dynamic';
  }
  if (name == 'features.dark_mode.default') {
    return value == 'dark' ? 'light' : 'dark';
  }
  if (value is bool) return !value;
  if (value is int) return value + 7;
  if (value is double) return value == 0.25 ? 0.75 : 0.25;
  if (value is List) return [...value, 'fr'];
  if (value is String && RegExp(r'^#[0-9A-Fa-f]{6}$').hasMatch(value)) {
    return value.toUpperCase() == '#010203' ? '#030201' : '#010203';
  }
  if (value is String) return '$value-changed';
  throw StateError('$name の型 ${value.runtimeType} に対応していません');
}

Future<String> _generate(Map<String, Object?> config) async {
  final root = Directory.systemTemp.createTempSync('charmshelf-app-config-');
  try {
    // JSONはYAMLとして読めるので、そのまま書き出す。
    File('${root.path}/template_config.yaml')
        .writeAsStringSync(jsonEncode(config));
    await generator.generateAppConfig(root);
    return File('${root.path}/lib/core/config/app_config.dart')
        .readAsStringSync();
  } finally {
    root.deleteSync(recursive: true);
  }
}

void main() {
  test('リポジトリのAppConfigは template_config.yaml から生成した内容と一致する', () async {
    final generated = await _generate(_loadTemplate());
    final committed = File('lib/core/config/app_config.dart')
        .readAsStringSync();

    expect(
      committed,
      generated,
      reason: 'dart run scripts/update_config.dart を実行して生成し直してください。',
    );
  });

  test('template_config.yaml のすべてのキーは、変えると生成結果が変わる', () async {
    final template = _loadTemplate();
    final baseline = await _generate(template);
    final unused = <String>[];

    for (final path in _leafPaths(template)) {
      final name = path.join('.');
      if (_readOutsideAppConfig.contains(name)) continue;
      final changed = _copy(template);
      _write(changed, path, _changed(path, _read(template, path)));
      if (await _generate(changed) == baseline) unused.add(name);
    }

    expect(
      unused,
      isEmpty,
      reason:
          '実装に反映されていないキーです。反映するか、テンプレートから外してください。'
          '（AppConfig を経由せず別の仕組みが読むキーは、このテストの _readOutsideAppConfig に追加）',
    );
  });

  test('効果音の音量は 0.0〜1.0 に丸める', () async {
    for (final entry in {1.5: '1.0', -0.5: '0.0', 0.25: '0.25'}.entries) {
      final config = _copy(_loadTemplate());
      _write(config, ['feedback', 'sound', 'volume'], entry.key);

      expect(
        await _generate(config),
        contains('soundVolume: ${entry.value},'),
        reason: '${entry.key}',
      );
    }
  });

  test('dark_mode.default は system / light / dark 以外なら system にする', () async {
    for (final entry in {
      'light': 'light',
      'dark': 'dark',
      'system': 'system',
      'unknown': 'system',
    }.entries) {
      final config = _copy(_loadTemplate());
      _write(config, ['features', 'dark_mode', 'default'], entry.key);

      expect(
        await _generate(config),
        contains("darkModeDefault: '${entry.value}',"),
        reason: entry.key,
      );
    }
  });
}
