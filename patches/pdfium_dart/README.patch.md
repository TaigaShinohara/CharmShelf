# pdfium_dart 0.4.4 cached-library verification

Official archive: https://pub.dev/api/archives/pdfium_dart-0.4.4.tar.gz

SHA-256: `b8cfc581c0267075f7052d803a46bbc05c7b3ced8537f432060366edd61679aa`

The official archive is vendored unchanged except for the two files recorded,
with their reason, upstream hash and resulting hash, in
`scripts/maintenance/path_override_upstream_hashes.json`. The upstream LICENSE
is retained. No app data or global SDK files are modified.

The build hook downloads the non-V8 PDFium binary release `chromium/8125` from
bblanchon/pdfium-binaries and bundles the extracted library into Android,
macOS and Windows builds and host tests. Upstream pins the SHA-256 of every
archive the hook may download (`lib/src/pdfium_archive_integrity.dart`) and
checks it at download time, but then reuses the extracted library left in the
shared output directory without checking it. This patch keeps the verified
archive in that directory, re-checks its hash against the upstream pins every
time the hook runs, and extracts the library from it each time instead of
trusting a cached library.

`pubspec.yaml` drops the upstream monorepo `resolution: workspace` so the
package resolves as an independent path dependency.

iOS is unaffected: its PDFium XCFramework comes from pdfium_flutter's SwiftPM
binary target, which SwiftPM already verifies with its declared checksum.

When `pdfiumRelease` changes, confirm that upstream's pinned hashes match the
new release's asset digests, then follow the notice steps in
`docs/NATIVE_PROVENANCE.md`. Drop this patch once an official release stops
reusing an unverified extracted library.
