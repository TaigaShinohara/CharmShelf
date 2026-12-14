"""R8 output checks must fail when a looked-up name or a keep rule target is missing."""

import importlib.util
from pathlib import Path
import struct
import tempfile
import unittest
import zipfile


MODULE_PATH = Path(__file__).resolve().parents[2] / "scripts/maintenance/check_r8_output.py"
SPEC = importlib.util.spec_from_file_location("check_r8_output", MODULE_PATH)
CHECK = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CHECK)

JNI = CHECK.SENTINEL_CLASS
REGISTRANT = "io/flutter/plugins/GeneratedPluginRegistrant"


def uleb128(value):
    encoded = bytearray()
    while True:
        byte, value = value & 0x7F, value >> 7
        encoded.append(byte | (0x80 if value else 0))
        if not value:
            return bytes(encoded)


def dex(classes):
    """Build the minimal DEX tables that the check reads."""
    strings = [f"L{name};" for name in classes]
    methods = []
    for index, names in enumerate(classes.values()):
        for name in names:
            methods.append((index, len(strings)))
            strings.append(name)
    header = 0x70
    string_ids_off = header
    type_ids_off = string_ids_off + 4 * len(strings)
    method_ids_off = type_ids_off + 4 * len(classes)
    class_defs_off = method_ids_off + 8 * len(methods)
    data_off = class_defs_off + 32 * len(classes)
    data = bytearray()
    string_offsets = []
    for text in strings:
        string_offsets.append(data_off + len(data))
        data += uleb128(len(text)) + text.encode() + b"\0"
    class_defs = bytearray()
    first = 0
    for index, names in enumerate(classes.values()):
        offset = data_off + len(data)
        data += uleb128(0) + uleb128(0) + uleb128(len(names)) + uleb128(0)
        for position in range(len(names)):
            data += uleb128(first if position == 0 else 1) + uleb128(0) + uleb128(0)
        first += len(names)
        class_defs += struct.pack("<8I", index, 0, 0, 0, 0, 0, offset, 0)
    result = bytearray(b"dex\n035\0".ljust(header, b"\0"))
    struct.pack_into("<I", result, 60, string_ids_off)
    struct.pack_into("<I", result, 68, type_ids_off)
    struct.pack_into("<I", result, 92, method_ids_off)
    struct.pack_into("<II", result, 96, len(classes), class_defs_off)
    result += b"".join(struct.pack("<I", offset) for offset in string_offsets)
    result += b"".join(struct.pack("<I", index) for index in range(len(classes)))
    result += b"".join(struct.pack("<HHI", owner, 0, name) for owner, name in methods)
    return bytes(result + class_defs + data)


class R8OutputTest(unittest.TestCase):
    UNSHRUNK = {
        JNI: {"handlePlatformMessage", "unused"},
        REGISTRANT: {"registerWith"},
        "com/example/Looked": set(),
        "com/example/plugin/Plugin": set(),
    }
    NATIVE = {JNI, "handlePlatformMessage"}
    DART = {"com/example/Looked", "android/content/Context"}
    RULES = "-keep class com.example.plugin.** { *; }\n"

    def problems(self, shrunk, rules=RULES, native=NATIVE):
        return CHECK.find_problems(self.UNSHRUNK, shrunk, native, self.DART, rules)[0]

    def test_reads_classes_and_methods_from_dex(self):
        self.assertEqual(CHECK.dex_classes(dex(self.UNSHRUNK)), self.UNSHRUNK)

    def test_accepts_output_that_keeps_every_referenced_name(self):
        shrunk = dict(self.UNSHRUNK, **{JNI: {"handlePlatformMessage"}})
        self.assertEqual(self.problems(shrunk), [])

    def test_reports_renamed_classes_from_each_source(self):
        for name in (JNI, REGISTRANT, "com/example/Looked"):
            shrunk = {key: value for key, value in self.UNSHRUNK.items() if key != name}
            self.assertIn(name, "".join(self.problems(shrunk)))

    def test_reports_a_method_that_native_code_looks_up(self):
        shrunk = dict(self.UNSHRUNK, **{JNI: set()})
        self.assertEqual(len(self.problems(shrunk)), 1)
        self.assertIn("handlePlatformMessage", self.problems(shrunk)[0])

    def test_reports_a_keep_rule_for_a_package_that_does_not_exist(self):
        rules = self.RULES + "# -keep class commented.** { *; }\n-keepnames class io.missing.** { *; }\n"
        self.assertEqual(self.problems(self.UNSHRUNK, rules), ["keep規則に該当するクラスがありません: io.missing.**"])

    def test_fails_when_the_baseline_cannot_be_established(self):
        self.assertTrue(self.problems(self.UNSHRUNK, native={"unrelated"}))

    def test_reads_dex_and_native_names_from_an_apk(self):
        with tempfile.TemporaryDirectory() as directory:
            apk = Path(directory) / "app.apk"
            with zipfile.ZipFile(apk, "w") as archive:
                archive.writestr("classes.dex", dex(self.UNSHRUNK))
                archive.writestr("lib/arm64-v8a/libflutter.so", f"\0L{JNI};\0handlePlatformMessage\0".encode())
            self.assertEqual(CHECK.load_classes(apk), self.UNSHRUNK)
            self.assertLessEqual(self.NATIVE, CHECK.native_strings(apk))


if __name__ == "__main__":
    unittest.main()
