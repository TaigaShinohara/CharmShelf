#!/usr/bin/env bash
# patches/libwebp-Xcode を libwebp-Xcode の指定タグから作り直す。
#
# 使い方: bash scripts/maintenance/update_libwebp_xcode.sh <libwebp-Xcode のタグ>
#   例:   bash scripts/maintenance/update_libwebp_xcode.sh 1.5.0
#
# libwebp-Xcode は libwebp 本体を git サブモジュールで持つ。そのタグが指す
# サブモジュールのコミットも取得し、SwiftPM が使うファイルだけを内容を変えずに
# 同梱して SHA256SUMS を作り直す。上流の include/ はシンボリックリンクだが、
# ソース検査がリンクを許さないので実ファイルとしてコピーする。
set -euo pipefail

tag="${1:?libwebp-Xcode のタグを指定してください（例: 1.5.0）}"
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
target="$root/patches/libwebp-Xcode"
work="$(mktemp -d "${TMPDIR:-/tmp}/libwebp-xcode-XXXXXX")"
trap 'rm -rf "$work"' EXIT

git clone --quiet https://github.com/SDWebImage/libwebp-Xcode.git "$work/xcode"
git -C "$work/xcode" -c advice.detachedHead=false checkout --quiet "refs/tags/$tag"
git -C "$work/xcode" submodule --quiet update --init libwebp
xcode_commit="$(git -C "$work/xcode" rev-parse HEAD)"
webp_commit="$(git -C "$work/xcode/libwebp" rev-parse HEAD)"
webp_tag="$(git -C "$work/xcode/libwebp" describe --tags --exact-match 2>/dev/null || echo '(タグなし)')"

new="$work/new"
mkdir -p "$new/libwebp"
cp "$work/xcode/Package.swift" "$new/"
# -L: include/ のシンボリックリンクを、指している実ファイルとしてコピーする。
cp -RL "$work/xcode/include" "$new/include"
for item in src sharpyuv COPYING PATENTS AUTHORS; do
  cp -R "$work/xcode/libwebp/$item" "$new/libwebp/"
done
cp "$new/libwebp/COPYING" "$new/libwebp/PATENTS" "$new/"
cp "$target/README.patch.md" "$new/"
if [[ -n "$(find "$new" -type l)" ]]; then
  echo "シンボリックリンクが残っています" >&2
  exit 1
fi
(cd "$new" && find . -type f ! -name README.patch.md ! -name SHA256SUMS | sed 's|^\./||' \
  | LC_ALL=C sort | while IFS= read -r file; do
      printf '%s  %s\n' "$(shasum -a 256 "$file" | cut -d' ' -f1)" "$file"
    done > SHA256SUMS)

rm -rf "$target"
mv "$new" "$target"

cat <<NEXT
patches/libwebp-Xcode を作り直しました。
  libwebp-Xcode $tag: $xcode_commit
  libwebp $webp_tag: $webp_commit

続けて行うこと:
  1. patches/libwebp-Xcode/README.patch.md のタグとコミットを上の値に直す
  2. docs/DEPENDENCY_OVERRIDES.md の libwebp-Xcode の行の版を直す
  3. python3 scripts/maintenance/export_public_notices.py（許諾文が変わった場合）
  4. python3 scripts/maintenance/check_patch_records.py と
     python3 scripts/maintenance/check_secrets.py を実行する
  5. Mac で flutter build ios --simulator --debug のクリーンビルドが通ることを確かめる
NEXT
