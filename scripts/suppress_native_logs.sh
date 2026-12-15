#!/bin/bash

# Androidのデバッグ用システムログを抑制するスクリプト
# CCodec, MediaCodec, LegacyGraphicsTrackerなどのノイズとなるログを抑制します。
#
# 使い方:
#   scripts/suppress_native_logs.sh             # 抑制する（端末の再起動まで有効）
#   scripts/suppress_native_logs.sh --persist   # 再起動後も残るよう persist.* も書き込む
#   scripts/suppress_native_logs.sh --restore   # 書き込んだ値を空にして既定の状態へ戻す
#   scripts/suppress_native_logs.sh --help
#
# 何が変わるか:
#   - 既定: 接続中の端末（エミュレーター含む）の system property
#     `log.tag.<タグ>` を WARN にする。この値は端末の再起動で消える。
#   - --persist: 加えて `persist.log.tag.<タグ>` も WARN にする。
#     こちらは再起動後も残るため、--restore で戻すまで続く。
#   - --restore: 上記の両方（log.tag.* / persist.log.tag.*）を空文字にする。
#     空文字は「設定なし」として扱われ、ログレベルは既定に戻る。
#     --persist を使わなかった場合も実行して問題ない。
#   - 変更対象は下の TAGS に挙げたタグのログレベルだけで、アプリのデータや
#     端末のその他の設定には触れない。
#
# 接続先が複数あるときは、adb が参照する環境変数 ANDROID_SERIAL で端末を選ぶ。

set -u

TAGS=(
  "CCodec"
  "CCodecConfig"
  "MediaCodec"
  "LegacyGraphicsTracker"
  "AidlBufferPool"
  "AidlBufferPoolAcc"
  "WindowOnBackDispatcher"
  "InsetsController"
  "ImeTracker"
  "Surface"
  "SurfaceUtils"
  "AudioSystem"
  "ExoPlayerImpl"
  "VideoCapabilities"
  "ReflectedParamUpdater"
  "Codec2Client"
  "DMCodecAdapterFactory"
  "ApexCodecsLazy"
  "ColorUtils"
  "ProfileInstaller"
  "AssistStructure"
)

usage() {
  sed -n '3,24p' "$0" | sed 's/^# \{0,1\}//'
}

MODE="suppress"
PERSIST=0

for arg in "$@"; do
  case "$arg" in
    --restore) MODE="restore" ;;
    --persist) PERSIST=1 ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Error: 不明なオプション: $arg" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [ "$MODE" = "restore" ] && [ "$PERSIST" -eq 1 ]; then
  echo "Error: --restore と --persist は同時に指定できません。" >&2
  exit 2
fi

if ! command -v adb >/dev/null 2>&1; then
  echo "Error: adb が見つかりません。" >&2
  exit 1
fi

# デバイスが接続されているか確認
if ! adb devices | grep -q -E "device$"; then
  echo "Warning: No Android devices/emulators found. Please start an emulator or connect a device."
  exit 1
fi

if [ "$MODE" = "restore" ]; then
  echo "Restoring log.tag properties (clearing values set by this script)..."
  for tag in "${TAGS[@]}"; do
    echo "Restoring tag: $tag"
    adb shell setprop "log.tag.$tag" ""
    adb shell setprop "persist.log.tag.$tag" ""
  done
  echo "Restored. Restart your Flutter app to see the changes."
  exit 0
fi

echo "Setting adb log.tag properties to WARN to suppress debug/info logs..."
echo "(再起動で元に戻ります。戻すには --restore を実行してください)"

for tag in "${TAGS[@]}"; do
  echo "Suppressing tag: $tag"
  adb shell setprop "log.tag.$tag" WARN
  if [ "$PERSIST" -eq 1 ]; then
    # 再起動後も維持したい場合のみ persist も設定する（--restore で戻す）
    adb shell setprop "persist.log.tag.$tag" WARN
  fi
done

echo "Successfully configured log.tag properties."
if [ "$PERSIST" -eq 1 ]; then
  echo "persist.log.tag.* も設定しました。戻すには: scripts/suppress_native_logs.sh --restore"
fi
echo "Please restart your Flutter app (press 'R' in flutter run) to see the changes."
