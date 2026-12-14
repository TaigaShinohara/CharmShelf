"""Fastlane builds with the same Flutter whose version it checked.

The real Fastfile and check_flutter_version.sh run in a synthetic checkout.
Flutter, Xcode, Java tools and every Fastlane action are stubs: nothing is
built, signed, uploaded or read from credentials.
"""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
RUBY = os.environ.get("RUBY_BIN") or ("/usr/bin/ruby" if Path("/usr/bin/ruby").is_file() else shutil.which("ruby"))
PINNED = "3.47.5"
FINGERPRINT = ":".join(["AB"] * 32)

# Like Fastlane, evaluate the Fastfile and run the lane inside fastlane/.
# eval only ever receives this repository's own Fastfile (copied into the
# temporary checkout); it is what gives __dir__ the value Fastlane gives it.
HARNESS = r'''
require "open3"
require "fileutils"
# Fastlane reads the Fastfile as UTF-8; the bare test environment has no locale.
Encoding.default_external = Encoding::UTF_8
module UI
  def self.message(*); end
  def self.success!(*); end
  def self.user_error!(message); abort(message); end
end
$lanes = {}
def default_platform(*); end
def platform(name); $platform = name; yield; end
def lane(name, &block); $lanes[[$platform, name]] = block; end
def sh(*command, log: true)
  return "synthetic profile" if command.first == "/usr/bin/security"
  output, status = Open3.capture2e(*command)
  abort("#{command.join(' ')}: #{output}") unless status.success?
  output
end
def app_store_connect_api_key(*); :api_key; end
def latest_testflight_build_number(*); 1; end
def update_code_signing_settings(*); end
def upload_to_testflight(*); end
def upload_to_app_store(*); end

Dir.chdir(File.join(ARGV[0], "fastlane")) do
  eval(File.read("Fastfile"), TOPLEVEL_BINDING, "Fastfile")
  ARGV[1] == "android" ? build_android_aab : $lanes.fetch([:ios, ARGV[1].to_sym]).call
end
'''

PLIST_STUB = r'''
module Plist
  def self.parse_xml(_)
    { "Name" => "Fixture", "UUID" => "fixture-uuid", "TeamIdentifier" => ["TEAM"],
      "Entitlements" => { "application-identifier" => "TEAM.org.charmshelf.opensource" } }
  end
end
class Hash
  def to_plist; "synthetic"; end
end
'''


def executable(path, body):
    path.write_text("#!/bin/sh\n" + body)
    path.chmod(0o700)


def fake_flutter(path, label, version):
    executable(path, f'echo "{label} $*" >> "$CALL_LOG"\n'
                     f'if [ "$1" = --version ]; then echo \'{{"frameworkVersion":"{version}"}}\'; fi\n'
                     'if [ "$2" = ipa ]; then mkdir -p build/ios/ipa && : > build/ios/ipa/Runner.ipa; fi\n')


@unittest.skipUnless(RUBY, "Ruby is only required for optional Fastlane lane checks")
class FastlaneFlutterTests(unittest.TestCase):
    def run_build(self, target, *, path_version, configured_version=None, ci_signing=False):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory).resolve()
            for folder in ("fastlane", "scripts/maintenance", "android", "tools", "pinned dir", "rubylib", "home"):
                (root / folder).mkdir(parents=True)
            shutil.copyfile(ROOT / "fastlane/Fastfile", root / "fastlane/Fastfile")
            shutil.copyfile(ROOT / "scripts/maintenance/check_flutter_version.sh",
                            root / "scripts/maintenance/check_flutter_version.sh")
            for name in ("check_distribution_config.py", "maintenance/check_path_override_upstream.py",
                         "maintenance/check_android_bundle.py", "maintenance/check_ios_swift_packages.py",
                         "maintenance/export_ios_licenses.py", "maintenance/check_ios_archive.py"):
                (root / "scripts" / name).write_text("")
            (root / "pubspec.yaml").write_text(f"environment:\n  flutter: {PINNED}\n")
            (root / "android/upload_certificate.sha256").write_text(FINGERPRINT)
            (root / "rubylib/plist.rb").write_text(PLIST_STUB)

            tools = root / "tools"
            (tools / "python3").symlink_to(sys.executable)
            for name in ("git", "jarsigner", "xcodebuild"):
                executable(tools / name, "exit 0\n")
            executable(tools / "keytool", f"echo 'SHA256: {FINGERPRINT}'\n")
            fake_flutter(tools / "flutter", "PATH", path_version)

            log = root / "flutter-calls.log"
            log.touch()
            home = root / "home"
            env = {"PATH": f"{tools}:/usr/bin:/bin", "HOME": str(home), "CALL_LOG": str(log),
                   "PYTHONDONTWRITEBYTECODE": "1", "APP_STORE_CONNECT_API_KEY_ID": "synthetic",
                   "APP_STORE_CONNECT_ISSUER_ID": "synthetic", "APP_STORE_CONNECT_API_KEY_CONTENT": "synthetic"}
            if configured_version:
                # A space in the path checks that the build does not split it.
                configured = root / "pinned dir/flutter"
                fake_flutter(configured, "FLUTTER_BIN", configured_version)
                env["FLUTTER_BIN"] = str(configured)
            if ci_signing:
                env.update(GITHUB_ACTIONS="true", IOS_PROVISIONING_PROFILE_UUID="fixture-uuid")
                profiles = home / "Library/Developer/Xcode/UserData/Provisioning Profiles"
                profiles.mkdir(parents=True)
                (profiles / "fixture-uuid.mobileprovision").touch()

            result = subprocess.run([RUBY, "-I", str(root / "rubylib"), "-e", HARNESS, str(root), target],
                                    env=env, capture_output=True, text=True)
            calls = [line.split(" --release")[0] for line in log.read_text().splitlines()]
            return result, calls

    def assert_one_flutter(self, label, **versions):
        expected = {
            "android": ["--version --machine", "pub get", "build appbundle"],
            "beta": ["--version --machine", "build ipa"],
            "release": ["--version --machine", "build ipa"],
        }
        for target, commands in expected.items():
            with self.subTest(target=target):
                result, calls = self.run_build(target, **versions)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(calls, [f"{label} {command}" for command in commands])

    def test_flutter_bin_is_checked_and_builds_even_when_path_differs(self):
        self.assert_one_flutter("FLUTTER_BIN", path_version="0.0.0", configured_version=PINNED)

    def test_path_flutter_is_checked_and_builds_without_flutter_bin(self):
        self.assert_one_flutter("PATH", path_version=PINNED)

    def test_ci_signing_branch_builds_with_the_checked_flutter(self):
        result, calls = self.run_build("release", path_version="0.0.0", configured_version=PINNED, ci_signing=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(calls, ["FLUTTER_BIN --version --machine", "FLUTTER_BIN build ipa"])

    def test_version_mismatch_stops_before_any_build(self):
        for target in ("android", "release"):
            with self.subTest(target=target):
                result, calls = self.run_build(target, path_version=PINNED, configured_version="0.0.0")
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("check_flutter_version.sh", result.stderr)
                self.assertEqual(calls, ["FLUTTER_BIN --version --machine"])


if __name__ == "__main__":
    unittest.main()
