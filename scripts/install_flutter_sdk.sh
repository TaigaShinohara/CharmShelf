#!/usr/bin/env bash
# pubspec.yaml の environment.flutter と同じ版の Flutter SDK を、専用の場所に用意する。
# 共有の Flutter SDK や Mac 全体の Flutter・JDK 設定は変更しない。
#
# 使い方: bash scripts/install_flutter_sdk.sh [SDKの置き場所]
#   置き場所の優先順位: 引数 > CHARMSHELF_FLUTTER_SDK_DIR > .toolchains/flutter-<版>
#   取得元は CHARMSHELF_FLUTTER_REPOSITORY で差し替えられる（手元のcloneなど）。
set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
repo_root="$(cd "$script_dir/.." && pwd)"
version="$(
  awk '
    /^environment:/ { in_environment = 1; next }
    in_environment && /^[^[:space:]]/ { exit }
    in_environment && $1 == "flutter:" { print $2; exit }
  ' "$repo_root/pubspec.yaml"
)"
if [[ -z "$version" ]]; then
  echo 'pubspec.yamlのenvironment.flutterがありません。' >&2
  exit 1
fi

# flutter clean で消えないよう、既定の置き場所は build/ の外にする。
sdk_dir="${1:-${CHARMSHELF_FLUTTER_SDK_DIR:-$repo_root/.toolchains/flutter-$version}}"
source_repository="${CHARMSHELF_FLUTTER_REPOSITORY:-https://github.com/flutter/flutter.git}"

if [[ -e "$sdk_dir" || -L "$sdk_dir" ]]; then
  if [[ ! -x "$sdk_dir/bin/flutter" ]]; then
    echo "Flutter SDKではないものがあるため停止します: $sdk_dir" >&2
    exit 1
  fi
  echo "既存のSDKを確認します: $sdk_dir"
else
  mkdir -p "$(dirname "$sdk_dir")"
  partial_dir="$(mktemp -d "$sdk_dir.partial.XXXXXX")"
  trap 'rm -rf "$partial_dir"' EXIT
  git -c advice.detachedHead=false clone --depth 1 --branch "$version" \
    "$source_repository" "$partial_dir"
  mv "$partial_dir" "$sdk_dir"
  trap - EXIT
fi

sdk_dir="$(cd "$sdk_dir" && pwd -P)"
# 初回はここでDart SDKとFlutterツールを取得する。
"$sdk_dir/bin/flutter" --suppress-analytics --version
FLUTTER_BIN="$sdk_dir/bin/flutter" bash "$script_dir/maintenance/check_flutter_version.sh"
printf 'SDK revision: %s\n' "$(git -C "$sdk_dir" rev-parse HEAD)"
printf 'FLUTTER_BIN=%s\n' "$sdk_dir/bin/flutter"
