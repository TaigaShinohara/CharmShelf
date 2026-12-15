"""The format check holds changed files to dart format without blocking old debt."""

import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / "scripts/maintenance/check_dart_format.py"
FORMATTED = "void main() {\n  print(1);\n}\n"
UNFORMATTED = "void main(){print(1);}\n"


@unittest.skipIf(shutil.which("dart") is None, "dart is not on PATH")
class CheckDartFormatTest(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.git("init", "--quiet", "--initial-branch=main")
        self.write(".gitignore", ".dart_tool/\n")
        package = {"name": "sample", "rootUri": "../", "languageVersion": "3.13"}
        self.write(
            ".dart_tool/package_config.json",
            json.dumps({"configVersion": 2, "packages": [package]}),
        )
        self.write("lib/clean.dart", FORMATTED)
        self.write("lib/old_debt.dart", UNFORMATTED)
        self.commit()

    def git(self, *args):
        subprocess.run(
            ["git", "-C", str(self.root), "-c", "user.name=test",
             "-c", "user.email=test@example.invalid", "-c", "commit.gpgsign=false", *args],
            check=True, stdout=subprocess.DEVNULL,
        )

    def write(self, name, text):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)

    def commit(self):
        self.git("add", "--all")
        self.git("commit", "--quiet", "--message=change")

    def check(self, base="HEAD"):
        return subprocess.run(
            [sys.executable, str(SCRIPT), "--base", base],
            cwd=self.root, capture_output=True, text=True,
        )

    def assert_passes(self, result):
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def assert_reports(self, result, *names):
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        reported = [line.strip() for line in result.stdout.splitlines() if line.startswith("  ")]
        self.assertEqual(reported, list(names))

    def test_formatted_change_passes(self):
        self.write("lib/clean.dart", FORMATTED.replace("1", "2"))
        self.write("lib/added.dart", FORMATTED)
        self.commit()
        self.assert_passes(self.check("HEAD~1"))

    def test_regression_and_new_files_fail_committed_or_not(self):
        self.write("lib/clean.dart", UNFORMATTED)
        self.write("lib/added.dart", UNFORMATTED)
        self.assert_reports(self.check(), "lib/added.dart", "lib/clean.dart")
        self.commit()
        self.assert_reports(self.check("HEAD~1"), "lib/added.dart", "lib/clean.dart")

    def test_file_unformatted_before_the_change_is_excused(self):
        self.write("lib/old_debt.dart", UNFORMATTED.replace("1", "2"))
        self.commit()
        self.assert_passes(self.check("HEAD~1"))

    def test_renamed_file_keeps_its_earlier_state(self):
        self.git("mv", "lib/old_debt.dart", "lib/moved.dart")
        self.commit()
        self.assert_passes(self.check("HEAD~1"))

    def test_generated_and_vendored_files_are_ignored(self):
        self.write("lib/model.g.dart", UNFORMATTED)
        self.write("patches/vendor/lib/vendor.dart", UNFORMATTED)
        self.commit()
        self.assert_passes(self.check("HEAD~1"))

    def test_syntax_error_is_not_reported_as_success(self):
        self.write("lib/clean.dart", "void main( {\n")
        self.assertNotEqual(self.check().returncode, 0)


if __name__ == "__main__":
    unittest.main()
