#!/usr/bin/env bash
# Fail when the preceding step changed a tracked file or left a file that is
# neither tracked nor ignored, such as a generated source nobody committed.
set -euo pipefail
cd "$(dirname "$0")/../.."
status="$(git status --porcelain --untracked-files=all)"
if [[ -n "$status" ]]; then
  echo 'The checkout is not clean. Commit these files or add them to .gitignore:' >&2
  printf '%s\n' "$status" >&2
  git --no-pager diff --stat >&2
  git --no-pager diff | head -n 200 >&2
  exit 1
fi
