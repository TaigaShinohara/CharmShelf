"""The patch record check must report each kind of omission."""
import hashlib
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

MODULE_PATH = Path(__file__).resolve().parents[2] / 'scripts/maintenance/check_patch_records.py'
SPEC = importlib.util.spec_from_file_location('check_patch_records', MODULE_PATH)
CHECK = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CHECK)

PUBSPEC = '''name: sample
dependencies:
  path: ^1.9.1
  direct:
    path: patches/direct
  hosted: ^1.0.0
dependency_overrides:
  # comment
  pinned: 2.5.1
  transitive:
    path: patches/transitive
flutter:
  assets:
    - assets/
'''

LEDGER = '''| パッケージ | 基準バージョン |
|---|---|
| direct | 1.0.0 |
| pinned | 2.5.1 |
| transitive | 1.0.0 |

| other table |
'''


class CheckPatchRecordsTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix='charmshelf-patch-records-')
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.write('pubspec.yaml', PUBSPEC)
        self.write(CHECK.LEDGER, LEDGER)
        self.write('patches/direct/README.patch.md', 'notes')
        self.write('patches/transitive/README.patch', 'notes')
        self.write('patches/direct/libsample.so', 'binary')
        self.write(CHECK.BINARY_RECORD, json.dumps({'files': [{
            'file': 'patches/direct/libsample.so',
            'sha256': hashlib.sha256(b'binary').hexdigest(),
            'bytes': 6,
        }]}))

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text, encoding='utf-8')

    def test_complete_records_pass(self):
        self.assertEqual(
            CHECK.patched_packages(PUBSPEC), {'direct', 'pinned', 'transitive'})
        CHECK.main(self.root)

    def test_reports_missing_ledger_rows(self):
        self.write(CHECK.LEDGER, LEDGER.replace('| pinned | 2.5.1 |\n', ''))
        self.write('patches/vendored/README.patch.md', 'notes')
        issues = CHECK.ledger_issues(self.root)
        self.assertEqual([issue.split(':')[0] for issue in issues], ['pinned', 'vendored'])

    def test_reports_missing_patch_readme(self):
        (self.root / 'patches/direct/README.patch.md').unlink()
        self.assertEqual(len(CHECK.readme_issues(self.root)), 1)
        with self.assertRaises(SystemExit):
            CHECK.main(self.root)

    def test_reports_unrecorded_changed_and_removed_binaries(self):
        self.write('patches/direct/libother.a', 'other')
        self.write('patches/direct/libsample.so', 'change')
        self.assertEqual(len(CHECK.binary_issues(self.root)), 2)
        (self.root / 'patches/direct/libother.a').unlink()
        (self.root / 'patches/direct/libsample.so').unlink()
        self.assertEqual(len(CHECK.binary_issues(self.root)), 1)

    def write_vendored(self):
        self.write('patches/vendored/README.patch.md', 'notes')
        self.write('patches/vendored/src/a.c', 'a')
        self.write('patches/vendored/src/b.h', 'b')
        sums = ''.join(
            f'{hashlib.sha256(text.encode()).hexdigest()}  {name}\n'
            for name, text in (('src/a.c', 'a'), ('src/b.h', 'b')))
        self.write('patches/vendored/SHA256SUMS', sums)

    def test_vendored_checksums_pass(self):
        self.write_vendored()
        self.assertEqual(CHECK.checksum_issues(self.root), [])

    def test_reports_changed_added_and_missing_vendored_files(self):
        self.write_vendored()
        self.write('patches/vendored/src/a.c', 'changed')
        self.write('patches/vendored/src/new.c', 'new')
        (self.root / 'patches/vendored/src/b.h').unlink()
        issues = CHECK.checksum_issues(self.root)
        self.assertEqual(
            [issue.split(':')[0] for issue in issues],
            ['patches/vendored/src/new.c', 'patches/vendored/src/b.h', 'patches/vendored/src/a.c'])

    def test_reports_symlink_and_malformed_line(self):
        self.write_vendored()
        (self.root / 'patches/vendored/src/b.h').unlink()
        (self.root / 'patches/vendored/src/b.h').symlink_to('a.c')
        with open(self.root / 'patches/vendored/SHA256SUMS', 'a', encoding='utf-8') as sums:
            sums.write('not a checksum line\n')
        self.assertEqual(len(CHECK.checksum_issues(self.root)), 2)


if __name__ == '__main__':
    unittest.main()
