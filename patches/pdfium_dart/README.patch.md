# pdfium_dart 0.4.1 archive verification

Official archive: https://pub.dev/api/archives/pdfium_dart-0.4.1.tar.gz

SHA-256: `3e250021b2f462058aae216837902fdc8b2cb7f0657e4ec2bc9ac541f960ff84`

The official archive is vendored unchanged except for the two files recorded,
with their reason, upstream hash and resulting hash, in
`scripts/maintenance/path_override_upstream_hashes.json`. The upstream LICENSE
is retained. No app data or global SDK files are modified.

The build hook downloads the non-V8 PDFium binary release `chromium/8125` from
bblanchon/pdfium-binaries and bundles the extracted library into Android,
macOS and Windows builds and host tests. Upstream extracts whatever the
download returns and reuses a library left in the shared output directory
without checking it. This patch:

- pins the SHA-256 of every archive the hook may download, taken from the
  GitHub release asset digests (uploaded 2026-10-26; the Android arm64 value
  matches `docs/NATIVE_PROVENANCE.md`), and refuses an archive that is not
  pinned or does not match before extracting it;
- keeps the verified archive in the shared output directory, re-checks its
  hash every time the hook runs, and extracts the library from it each time
  instead of trusting a cached library.

`pubspec.yaml` drops the upstream monorepo `resolution: workspace` so the
package resolves as an independent path dependency, and depends on `crypto`
(already in the app's dependency graph) for the hash check.

iOS is unaffected: its PDFium XCFramework comes from pdfium_flutter's SwiftPM
binary target, which SwiftPM already verifies with its declared checksum.

When `_pdfiumRelease` changes, update every pinned hash from the new release,
then follow the notice steps in `docs/NATIVE_PROVENANCE.md`. Drop this patch
once an official release verifies the archive.
