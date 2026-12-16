"""The archive check must inspect the aggregate notices the app actually bundles."""
import gzip
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

SOURCE = Path(__file__).resolve().parents[2] / 'scripts/maintenance/check_ios_archive.py'
spec = importlib.util.spec_from_file_location('archive_check', SOURCE)
archive_check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(archive_check)


class BundledLicensesTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.repo = Path(temp.name) / 'repo'
        self.app = Path(temp.name) / 'Runner.app'
        self.native = [
            {'package': 'plugin', 'text': 'Plugin license\nline two\n'},
            {'package': 'libwebp', 'text': 'WebP license\n'},
        ]
        self.notices = [
            {'package': 'plugin', 'text': '--- LICENSE ---\nPlugin license\r\nline two\r\n'},
            {'package': 'libwebp', 'text': 'WebP license\n'},
        ]

    def write(self, path, value):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(value))

    def inspect(self, bundled=None):
        notices = 'assets/licenses/third_party_notices.json'
        self.write(self.repo / notices, self.notices)
        self.write(self.repo / 'assets/licenses/ios_native_licenses.json', self.native)
        bundled_path = self.app / 'Frameworks/App.framework/flutter_assets' / f'{notices}.gz'
        bundled_path.parent.mkdir(parents=True, exist_ok=True)
        bundled_path.write_bytes(gzip.compress(
            json.dumps(self.notices if bundled is None else bundled).encode()))
        return archive_check.inspect_bundled_licenses(self.app, self.repo)

    def test_accepts_bundle_without_the_generator_input(self):
        self.assertEqual(self.inspect(), 2)

    def test_rejects_missing_bundled_notices(self):
        with self.assertRaisesRegex(ValueError, 'Missing bundled license notices'):
            archive_check.inspect_bundled_licenses(self.app, self.repo)

    def test_rejects_bundle_that_differs_from_the_reviewed_asset(self):
        with self.assertRaisesRegex(ValueError, 'do not match the reviewed asset'):
            self.inspect(bundled=self.notices[:1])

    def test_rejects_empty_notices(self):
        self.notices = []
        with self.assertRaisesRegex(ValueError, 'do not match the reviewed asset'):
            self.inspect()

    def test_rejects_native_package_absent_from_notices(self):
        self.notices.pop()
        with self.assertRaisesRegex(ValueError, 'missing from bundled notices: libwebp'):
            self.inspect()

    def test_rejects_native_text_absent_from_notices(self):
        self.native[0]['text'] = 'Updated plugin license\n'
        with self.assertRaisesRegex(ValueError, 'missing from bundled notices: plugin'):
            self.inspect()

    def test_rejects_empty_native_list(self):
        self.native = []
        with self.assertRaisesRegex(ValueError, 'license list is empty'):
            self.inspect()


if __name__ == '__main__':
    unittest.main()
