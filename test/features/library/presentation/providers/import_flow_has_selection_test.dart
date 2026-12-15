import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/features/library/domain/models/file_tree.dart';
import 'package:private_shelf/features/library/presentation/providers/import_flow_provider.dart';

FileTreeNode _file(String path, {bool include = true}) => FileTreeNode(
  name: path.split('/').last,
  uri: Uri.file('/src/$path'),
  relativePath: path,
  isDirectory: false,
  includeInImport: include,
  isMedia: true,
);

FileTreeNode _dir(
  String path,
  List<FileTreeNode> children, {
  bool include = true,
}) => FileTreeNode(
  name: path.isEmpty ? 'root' : path.split('/').last,
  uri: Uri.file('/src/$path'),
  relativePath: path,
  isDirectory: true,
  children: children,
  includeInImport: include,
);

bool _hasSelection(FileTreeNode? root) =>
    ImportFlowState(rootNode: root).hasImportSelection;

void main() {
  group('ImportFlowState.hasImportSelection', () {
    test('ルートがない場合は false', () {
      expect(_hasSelection(null), isFalse);
    });

    test('単一ファイルが選択されていれば true、外すと false', () {
      expect(_hasSelection(_file('a.jpg')), isTrue);
      expect(_hasSelection(_file('a.jpg', include: false)), isFalse);
    });

    test('子をすべて外すと、ルートが有効のままでも false', () {
      final root = _dir('', [
        _file('a.jpg', include: false),
        _file('b.jpg', include: false),
      ]);
      expect(root.includeInImport, isTrue);
      expect(_hasSelection(root), isFalse);
    });

    test('一部だけ残していれば true', () {
      final root = _dir('', [
        _file('a.jpg', include: false),
        _file('b.jpg'),
      ]);
      expect(_hasSelection(root), isTrue);
    });

    test('ルートを外すと、子が有効でも false', () {
      final root = _dir('', [_file('a.jpg')], include: false);
      expect(_hasSelection(root), isFalse);
    });

    test('ファイルを含まない空のフォルダだけでは false', () {
      expect(_hasSelection(_dir('', const [])), isFalse);
      expect(
        _hasSelection(_dir('', [_dir('empty', const [])])),
        isFalse,
      );
    });

    test('深い階層で残っているファイルを見つける', () {
      FileTreeNode tree({
        bool leaf = true,
        bool middle = true,
      }) => _dir('', [
        _dir('a', [
          _dir('a/b', [
            _dir(
              'a/b/c',
              [_file('a/b/c/deep.jpg', include: leaf)],
              include: middle,
            ),
            _file('a/b/off.jpg', include: false),
          ]),
        ]),
      ]);

      expect(_hasSelection(tree()), isTrue);
      expect(_hasSelection(tree(leaf: false)), isFalse);
      // 経路上のフォルダが外れていれば、その下のファイルは取り込まれない。
      expect(_hasSelection(tree(middle: false)), isFalse);
    });

    test('兄弟のフォルダに有効なファイルがあれば true', () {
      final root = _dir('', [
        _dir('off', [_file('off/a.jpg', include: false)]),
        _dir('on', [_file('on/b.jpg')]),
      ]);
      expect(_hasSelection(root), isTrue);
    });
  });
}
