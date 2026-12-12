#!/bin/zsh
set -euo pipefail

tagshelf_script_dir="${0:A:h}"
tagshelf_project_root="${tagshelf_script_dir:h}"
tagshelf_flutter_bin="${FLUTTER_BIN:-${commands[flutter]:-}}"

cd "${tagshelf_project_root}"
tagshelf_expected_fingerprint_path="${CHARMSHELF_ANDROID_UPLOAD_CERTIFICATE:-android/upload_certificate.sha256}"
python3 scripts/check_distribution_config.py android --android-upload-certificate "${tagshelf_expected_fingerprint_path}"
tagshelf_expected_fingerprint="$(tr -d '[:space:]' < "${tagshelf_expected_fingerprint_path}")"
FLUTTER_BIN="${tagshelf_flutter_bin}" bash scripts/maintenance/check_flutter_version.sh

# An inherited JAVA_HOME that cannot run here (for example an Intel JDK on Apple
# silicon) stops Gradle and jarsigner. Use JDK 17 for this process only.
if [[ -n "${JAVA_HOME:-}" ]] && ! "${JAVA_HOME}/bin/java" -version >/dev/null 2>&1; then
  if ! tagshelf_java_home="$(env -u JAVA_HOME /usr/libexec/java_home -v 17 2>/dev/null)"; then
    print -u2 -- "JAVA_HOMEを実行できず、代わりのJDK 17も見つかりません: ${JAVA_HOME}"
    exit 1
  fi
  print -u2 -- "JAVA_HOMEを実行できないため、このビルドに限りJDK 17を使います: ${tagshelf_java_home}"
  export JAVA_HOME="${tagshelf_java_home}"
  export PATH="${JAVA_HOME}/bin:${PATH}"
fi

# Re-enter under the project-specific 1Password profile. The shared runner
# removes temporary signing files after this process and its checks finish.
if ! python3 scripts/project_auth.py --check-signing auth/android-signing.local.json android; then
  exec python3 scripts/android_signing_1password.py --context-version 2 -- /bin/zsh "$0" "$@"
fi

python3 scripts/maintenance/check_private_content.py --sources-only

# Flutter 3.47 filters dev-only Android plugins in the release-mode tooling
# preparation, which --no-pub skips. After tests/pub get, an old registrant can
# otherwise reference IntegrationTestPlugin absent from release dependencies.
tagshelf_build_arguments=()
for tagshelf_argument in "$@"; do
  if [[ "${tagshelf_argument}" == --no-pub ]]; then
    print 'Release用プラグイン登録を再生成するため、--no-pubは使用しません。'
  else
    tagshelf_build_arguments+=("${tagshelf_argument}")
  fi
done
tagshelf_lock_hash_before="$(shasum -a 256 pubspec.lock | awk '{print $1}')"
# Build serialization (hub rule, 2026-11-23): on the dev VM, run the heavy
# build under the VM-wide build lock so only one build runs at a time across
# projects. Machines without the wrapper (e.g. the release Mac) build directly.
tagshelf_build_lock=()
if [[ -x "$HOME/workspace/tools/with-build-lock.sh" ]] && (( ${+commands[flock]} )); then
  tagshelf_build_lock=("$HOME/workspace/tools/with-build-lock.sh")
fi
"${tagshelf_build_lock[@]}" "${tagshelf_flutter_bin}" build appbundle --release --dart-define=ENV=production "${tagshelf_build_arguments[@]}"
tagshelf_lock_hash_after="$(shasum -a 256 pubspec.lock | awk '{print $1}')"
if [[ "${tagshelf_lock_hash_before}" != "${tagshelf_lock_hash_after}" ]]; then
  print -u2 '依存lockが変化しました。このAABをリリース候補として使用しないでください。'
  exit 1
fi

tagshelf_aab_path="build/app/outputs/bundle/release/app-release.aab"
if ! tagshelf_jarsigner_output="$(jarsigner -verify "${tagshelf_aab_path}" 2>&1)"; then
  print -u2 -- "${tagshelf_jarsigner_output}"
  exit 1
fi

tagshelf_certificate="$(
  keytool \
    -J-Duser.language=en \
    -J-Duser.country=US \
    -printcert \
    -jarfile "${tagshelf_aab_path}"
)"
tagshelf_actual_fingerprints=(
  "${(@f)$(
    print -r -- "${tagshelf_certificate}" |
      awk -F'SHA256: ' '/SHA256:/{print toupper($2)}' |
      sed 's/[[:space:]]//g' |
      sort -u
  )}"
)

if (( ${#tagshelf_actual_fingerprints[@]} != 1 )); then
  print -u2 'Release bundle must have exactly one signing certificate'
  exit 1
fi
if [[ "${tagshelf_certificate}" == *'Android Debug'* ]]; then
  print -u2 'Android Debug certificate must never sign a release bundle'
  exit 1
fi

if [[ "${tagshelf_actual_fingerprints[1]}" != "${tagshelf_expected_fingerprint}" ]]; then
  print -u2 'Release bundle was signed by an unexpected certificate'
  exit 1
fi

print "Release bundle signature verified: ${tagshelf_actual_fingerprints[1]}"
python3 scripts/maintenance/check_android_bundle.py "${tagshelf_aab_path}"
python3 scripts/maintenance/check_private_content.py --archive "${tagshelf_aab_path}"
