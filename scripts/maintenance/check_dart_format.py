#!/usr/bin/env python3
"""Fail when a change leaves a Dart file unformatted.

Much of the tree predates this check, so only files that are new, or that were
formatted at the base commit, are held to `dart format`. Once every file is
formatted, this is the same as checking the whole tree.
"""

from __future__ import annotations

import argparse
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

# Vendored packages keep their upstream style, and generators own their output.
EXCLUDED = (":(exclude)patches", ":(exclude,glob)**/*.g.dart")
PATHSPEC = ("--", "*.dart", *EXCLUDED)


def git(root: Path, *args: str) -> bytes:
    return subprocess.run(
        ["git", "-C", str(root), *args], check=True, stdout=subprocess.PIPE
    ).stdout


def changed_files(root: Path, fork: str) -> dict[str, str | None]:
    """Map each added or modified file to its path at the fork, if it had one."""
    # Compared with the working tree, so uncommitted work is checked too.
    fields = iter(
        git(
            root, "diff", "--name-status", "-z", "-M", "--diff-filter=AMR",
            fork, *PATHSPEC,
        ).decode().split("\0")
    )
    files: dict[str, str | None] = {}
    for status in fields:
        if not status:
            continue
        old = next(fields)
        if status.startswith("R"):
            files[next(fields)] = old
        else:
            files[old] = None if status == "A" else old
    untracked = git(root, "ls-files", "--others", "--exclude-standard", "-z", *PATHSPEC)
    for path in untracked.decode().split("\0"):
        if path:
            files[path] = None
    return files


def unformatted(dart: str, cwd: Path, paths: list[str]) -> set[str]:
    if not paths:
        return set()
    result = subprocess.run(
        [dart, "format", "--output=none", "--set-exit-if-changed", *paths],
        cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True,
    )
    changed = {
        line.removeprefix("Changed ")
        for line in result.stdout.splitlines()
        if line.startswith("Changed ")
    }
    # 1 means "would reformat". Anything else, such as a syntax error, is fatal.
    if result.returncode not in (0, 1) or (result.returncode == 1) != bool(changed):
        raise SystemExit(f"dart format failed:\n{result.stdout}")
    return changed


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--base", default="origin/main",
        help="commit the change is compared against (default: %(default)s)",
    )
    args = parser.parse_args()
    root = Path(git(Path.cwd(), "rev-parse", "--show-toplevel").decode().strip())
    dart = shutil.which("dart")
    if dart is None:
        raise SystemExit("dart was not found on PATH")
    # Without it dart format guesses the language version, and with it the style.
    package_config = root / ".dart_tool/package_config.json"
    if not package_config.is_file():
        raise SystemExit("Run flutter pub get first: package_config.json is missing")

    fork = git(root, "merge-base", args.base, "HEAD").decode().strip()
    files = changed_files(root, fork)
    failing = unformatted(dart, root, sorted(files))

    # Excuse the files that were already unformatted before this change. Their
    # base contents are checked inside the package to get the same style.
    with tempfile.TemporaryDirectory(dir=package_config.parent) as scratch:
        earlier: dict[str, str] = {}
        for path in sorted(failing):
            old = files[path]
            if old is None:
                continue
            copy = Path(scratch, old)
            copy.parent.mkdir(parents=True, exist_ok=True)
            copy.write_bytes(git(root, "show", f"{fork}:{old}"))
            earlier[old] = path
        excused = {
            earlier[old]
            for old in unformatted(dart, Path(scratch), sorted(earlier))
        }

    offenders = sorted(failing - excused)
    if offenders:
        print("These Dart files are new or were formatted before this change:")
        for path in offenders:
            print(f"  {path}")
        print("Run: dart format " + " ".join(offenders))
        return 1
    print(f"Dart format: {len(files)} changed file(s) checked, none regressed")
    if excused:
        print(f"  {len(excused)} of them were already unformatted before this change")
    return 0


if __name__ == "__main__":
    sys.exit(main())
