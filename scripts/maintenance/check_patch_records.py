#!/usr/bin/env python3
"""パッチ台帳・各パッチの説明・ネイティブバイナリの出所記録に漏れがないかを検査する。"""

import hashlib
import json
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
LEDGER = "docs/DEPENDENCY_OVERRIDES.md"
BINARY_RECORD = "assets/licenses/native_binary_provenance.json"
DEPENDENCY_SECTIONS = ("dependencies", "dev_dependencies", "dependency_overrides")
BINARY_SUFFIXES = {".so", ".a", ".dylib", ".dll"}
README_NAMES = ("README.patch.md", "README.patch")
CHECKSUM_FILE = "SHA256SUMS"


def patched_packages(pubspec: str) -> set[str]:
    """path参照でpatches/を使うパッケージと、すべてのdependency_overrides。"""
    packages: set[str] = set()
    section = name = None
    for line in pubspec.splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        if not line.startswith(" "):
            section, name = line.split(":", 1)[0], None
        elif section not in DEPENDENCY_SECTIONS:
            continue
        elif match := re.match(r"  (\w+):", line):
            name = match[1]
            if section == "dependency_overrides":
                packages.add(name)
        elif name and re.match(r"\s+path:\s*['\"]?(\./)?patches/", line):
            packages.add(name)
    return packages


def ledger_packages(ledger: str) -> set[str]:
    """台帳の先頭の表（パッケージ列）に載っている名前。"""
    names: set[str] = set()
    in_table = False
    for line in ledger.splitlines():
        if line.startswith("| パッケージ |"):
            in_table = True
        elif in_table and line.startswith("|"):
            names.add(line.split("|")[1].strip())
        elif in_table:
            break
    return names


def patch_directories(root: Path) -> list[Path]:
    return sorted(path for path in (root / "patches").iterdir() if path.is_dir())


def ledger_issues(root: Path) -> list[str]:
    listed = ledger_packages((root / LEDGER).read_text(encoding="utf-8"))
    required = patched_packages((root / "pubspec.yaml").read_text(encoding="utf-8"))
    required |= {path.name for path in patch_directories(root)}
    return [f"{name}: {LEDGER} の台帳にない" for name in sorted(required - listed)]


def readme_issues(root: Path) -> list[str]:
    return [
        f"patches/{directory.name}: README.patch.md がない"
        for directory in patch_directories(root)
        if not any((directory / name).is_file() for name in README_NAMES)
    ]


def binary_issues(root: Path) -> list[str]:
    record = json.loads((root / BINARY_RECORD).read_text(encoding="utf-8"))
    recorded = {entry["file"]: entry for entry in record["files"]}
    actual = {
        path.relative_to(root).as_posix()
        for path in (root / "patches").rglob("*")
        # SwiftPMなどが作る.buildは同梱物ではない。
        if path.suffix in BINARY_SUFFIXES and path.is_file() and ".build" not in path.parts
    }
    issues = [f"{name}: {BINARY_RECORD} に記録がない" for name in sorted(actual - set(recorded))]
    issues += [f"{name}: 記録にあるファイルがない" for name in sorted(set(recorded) - actual)]
    for name in sorted(actual & set(recorded)):
        data = (root / name).read_bytes()
        entry = recorded[name]
        if entry.get("sha256") != hashlib.sha256(data).hexdigest() or entry.get("bytes") != len(data):
            issues.append(f"{name}: SHA-256かサイズが記録と違う")
    return issues


def checksum_issues(root: Path) -> list[str]:
    """同梱ソースのSHA256SUMSと実ファイルの一致（改変・追加・欠落）。"""
    issues = []
    for directory in patch_directories(root):
        sums = directory / CHECKSUM_FILE
        if not sums.is_file():
            continue
        prefix = f"patches/{directory.name}"
        recorded = {}
        for line in sums.read_text(encoding="utf-8").splitlines():
            digest, separator, name = line.partition("  ")
            if not separator or not re.fullmatch(r"[0-9a-f]{64}", digest):
                issues.append(f"{prefix}/{CHECKSUM_FILE}: 読めない行: {line!r}")
                continue
            recorded[name] = digest
        actual = {
            path.relative_to(directory).as_posix()
            for path in directory.rglob("*")
            if (path.is_file() or path.is_symlink()) and ".build" not in path.parts
            and path.name not in (CHECKSUM_FILE, *README_NAMES)
        }
        issues += [f"{prefix}/{name}: {CHECKSUM_FILE} に記録がない" for name in sorted(actual - set(recorded))]
        issues += [f"{prefix}/{name}: 記録にあるファイルがない" for name in sorted(set(recorded) - actual)]
        for name in sorted(actual & set(recorded)):
            path = directory / name
            if path.is_symlink() or hashlib.sha256(path.read_bytes()).hexdigest() != recorded[name]:
                issues.append(f"{prefix}/{name}: 上流から取り込んだ内容と違う")
    return issues


def main(root: Path = ROOT) -> None:
    issues = ledger_issues(root) + readme_issues(root) + binary_issues(root) + checksum_issues(root)
    if issues:
        raise SystemExit("Patch record check failed:\n" + "\n".join(issues))
    print(f"Patch records are complete: {len(patch_directories(root))} patch directories")


if __name__ == "__main__":
    main()
