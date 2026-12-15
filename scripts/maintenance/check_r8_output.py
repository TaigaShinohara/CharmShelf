#!/usr/bin/env python3
"""R8で縮小したdexに、実行時に名前で探すクラスとメンバーが残っているかを検査する。

縮小していないDebug APKを基準にする。ネイティブライブラリ（JNI）、jniを使うDartパッケージ、
リフレクションが名前で参照するものは、縮小後も同じ名前で残っている必要がある。
あわせて、アプリのkeep規則がどのクラスにも当たらない（実在しないパッケージを指す）状態を検出する。
"""

import argparse
import json
import re
import struct
import zipfile
from pathlib import Path
from urllib.parse import unquote, urlparse

# Flutter SDKがClass.forNameで読み込むため、ネイティブライブラリの文字列には現れない。
REFLECTIVE_CLASSES = {"io/flutter/plugins/GeneratedPluginRegistrant"}
# 基準の取り方が壊れて検査が素通りしないように、必ず対象に含まれるべきクラス。
SENTINEL_CLASS = "io/flutter/embedding/engine/FlutterJNI"
# OSが提供するクラス。新しいAPIのクラスは、Debugのdexに代用の定義が入ることがある。
FRAMEWORK_PREFIXES = ("android/", "java/", "javax/", "dalvik/")
NATIVE_STRING = re.compile(rb"[A-Za-z0-9_$]+(?:/[A-Za-z0-9_$]+)*")
DART_CLASS_LITERAL = re.compile(r"""['"]([a-z]\w*(?:/[\w$]+)+)['"]""")


def _uleb128(data: bytes, offset: int) -> tuple[int, int]:
    value = shift = 0
    while True:
        byte = data[offset]
        offset += 1
        value |= (byte & 0x7F) << shift
        if byte < 0x80:
            return value, offset
        shift += 7


def dex_classes(data: bytes) -> dict[str, set[str]]:
    """dexが定義するクラス（a/b/C形式）ごとの、定義されたメソッド名を返す。"""
    if data[:4] != b"dex\n":
        raise ValueError("DEX header is missing")
    string_ids_off = struct.unpack_from("<I", data, 60)[0]
    type_ids_off = struct.unpack_from("<I", data, 68)[0]
    method_ids_off = struct.unpack_from("<I", data, 92)[0]
    class_count, class_defs_off = struct.unpack_from("<II", data, 96)

    def string(index: int) -> str:
        offset = struct.unpack_from("<I", data, string_ids_off + 4 * index)[0]
        _, start = _uleb128(data, offset)
        return data[start : data.index(b"\0", start)].decode("utf-8", "replace")

    classes: dict[str, set[str]] = {}
    for index in range(class_count):
        entry = class_defs_off + 32 * index
        type_index = struct.unpack_from("<I", data, entry)[0]
        descriptor = string(struct.unpack_from("<I", data, type_ids_off + 4 * type_index)[0])
        methods: set[str] = set()
        offset = struct.unpack_from("<I", data, entry + 24)[0]
        if offset:
            counts = []
            for _ in range(4):
                count, offset = _uleb128(data, offset)
                counts.append(count)
            for _ in range(2 * (counts[0] + counts[1])):
                _, offset = _uleb128(data, offset)
            for count in counts[2:]:
                method_index = 0
                for _ in range(count):
                    difference, offset = _uleb128(data, offset)
                    _, offset = _uleb128(data, offset)
                    _, offset = _uleb128(data, offset)
                    method_index += difference
                    name_index = struct.unpack_from("<I", data, method_ids_off + 8 * method_index + 4)[0]
                    methods.add(string(name_index))
        classes[descriptor[1:-1]] = methods
    return classes


def load_classes(path: Path) -> dict[str, set[str]]:
    """APK、またはdexを置いたディレクトリからクラスを読む。"""
    if path.is_dir():
        sources = [file.read_bytes() for file in sorted(path.rglob("*.dex"))]
    else:
        with zipfile.ZipFile(path) as archive:
            sources = [archive.read(name) for name in archive.namelist() if re.fullmatch(r"classes\d*\.dex", name)]
    if not sources:
        raise ValueError(f"{path}: dexがありません")
    classes: dict[str, set[str]] = {}
    for data in sources:
        classes.update(dex_classes(data))
    return classes


def native_strings(apk: Path) -> set[str]:
    """APK内の.soに含まれる識別子とクラス名の文字列を返す。"""
    found: set[str] = set()
    with zipfile.ZipFile(apk) as archive:
        for name in archive.namelist():
            if not (name.startswith("lib/") and name.endswith(".so")):
                continue
            for match in set(NATIVE_STRING.findall(archive.read(name))):
                text = match.decode("ascii")
                found.add(text)
                # 型記述子（Lio/flutter/Foo;）の中のクラス名も拾う。
                if text.startswith("L") and "/" in text:
                    found.add(text[1:])
    if not found:
        raise ValueError(f"{apk}: ネイティブライブラリがありません")
    return found


def dart_class_names(package_config: Path) -> set[str]:
    """jniを使うDartパッケージが名前で指定するJavaクラス名を返す。

    jnigenはCompanionの定義を使われなくても生成するので、CompanionはDartが
    「外側のクラス.Companion」を参照する場合だけ含める。
    """
    names: set[str] = set()
    for package in json.loads(package_config.read_text())["packages"]:
        uri = urlparse(package["rootUri"])
        root = Path(unquote(uri.path))
        if uri.scheme != "file":
            root = package_config.parent / root
        pubspec = root / "pubspec.yaml"
        if not pubspec.is_file():
            continue
        if package["name"] != "jni" and not re.search(r"^\s+jni(_flutter)?:", pubspec.read_text(), re.M):
            continue
        code = "\n".join(source.read_text(errors="replace") for source in sorted((root / "lib").rglob("*.dart")))
        for name in DART_CLASS_LITERAL.findall(code):
            simple = name.rsplit("/", 1)[1]
            if simple.endswith("$Companion"):
                outer = re.escape(simple.removesuffix("$Companion"))
                if not re.search(rf"(?<![\w$]){outer}\.Companion\b", code):
                    continue
            names.add(name)
    return names


def keep_patterns(rules: str) -> list[str]:
    """keep規則が指すクラス名の指定を返す。全クラスを指す指定は対象外。"""
    patterns = []
    for line in rules.splitlines():
        line = line.split("#", 1)[0].strip()
        match = re.match(r"-keep\S*\s.*?\b(?:class|interface|enum)\s+([\w.*$?]+)", line)
        if match and match.group(1).strip("*"):
            patterns.append(match.group(1))
    return patterns


def pattern_matches(pattern: str, classes) -> bool:
    expression = "".join(
        ".*" if part == "**" else "[^.]*" if part == "*" else "[^.]" if part == "?" else re.escape(part)
        for part in re.split(r"(\*\*|\*|\?)", pattern)
    )
    return any(re.fullmatch(expression, name.replace("/", ".")) for name in classes)


def find_problems(
    unshrunk: dict[str, set[str]],
    shrunk: dict[str, set[str]],
    native: set[str],
    dart: set[str],
    rules: str,
) -> tuple[list[str], int]:
    """問題の一覧と、名前で参照されるものとして確かめたクラス数を返す。"""
    if SENTINEL_CLASS not in unshrunk or SENTINEL_CLASS not in native:
        return [f"基準にできません: {SENTINEL_CLASS} が見つかりません"], 0
    required = {
        name
        for name in (native | dart | REFLECTIVE_CLASSES) & unshrunk.keys()
        if not name.startswith(FRAMEWORK_PREFIXES)
    }
    problems = [f"クラスが残っていません: {name}" for name in sorted(required - shrunk.keys())]
    for name in sorted(required & shrunk.keys()):
        # Dartが名前で指定するクラスは、呼ぶメソッドを特定できないので全て残す。
        # コンパイラが足すメソッドと、空なら除ける静的初期化子は対象外。
        looked_up = (
            {method for method in unshrunk[name] if "$$" not in method and method != "<clinit>"}
            if name in dart
            else unshrunk[name] & native
        )
        for method in sorted(looked_up - shrunk[name]):
            problems.append(f"メソッドが残っていません: {name}.{method}")
    problems += [
        f"keep規則に該当するクラスがありません: {pattern}"
        for pattern in keep_patterns(rules)
        if not pattern_matches(pattern, shrunk)
    ]
    return problems, len(required)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--unshrunk", type=Path, required=True, help="縮小していないDebug APK")
    parser.add_argument("--shrunk", type=Path, required=True, help="R8が出力したdexのディレクトリ、またはAPK")
    parser.add_argument("--rules", type=Path, default=Path("android/app/proguard-rules.pro"))
    parser.add_argument("--package-config", type=Path, default=Path(".dart_tool/package_config.json"))
    args = parser.parse_args()

    problems, checked = find_problems(
        load_classes(args.unshrunk),
        load_classes(args.shrunk),
        native_strings(args.unshrunk),
        dart_class_names(args.package_config),
        args.rules.read_text(),
    )
    if problems:
        raise SystemExit("\n".join(problems))
    print(f"R8 output: {checked} classes referenced by name are present; every keep rule matches")


if __name__ == "__main__":
    main()
