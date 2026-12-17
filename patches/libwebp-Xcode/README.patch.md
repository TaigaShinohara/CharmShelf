# libwebp-Xcode 1.5.0 vendored copy

This directory is an unmodified copy of the files SwiftPM uses from
libwebp-Xcode 1.5.0. It is not a code patch: it only stops each clean iOS build
from cloning libwebp, which libwebp-Xcode pulls in as a git submodule. On a
developer Mac that clone took about 15 of the 20 minutes of a clean build.

Sources:

- https://github.com/SDWebImage/libwebp-Xcode tag `1.5.0`,
  commit `0d60654eeefd5d7d2bef3835804892c40225e8b2`: `Package.swift` and
  `include/`. Upstream `include/` holds symbolic links into `libwebp/`; this
  repository does not allow symbolic links in sources, so they are replaced by
  copies of the same headers.
- Its `libwebp` submodule, https://github.com/webmproject/libwebp tag `v1.5.0`,
  commit `a4d7a715337ded4451fec90ff8ce79728e04126c`: `src/`, `sharpyuv/`,
  `COPYING`, `PATENTS` and `AUTHORS`.

`COPYING` and `PATENTS` at the top are copies of the ones in `libwebp/`, so the
license export finds them.

These are the same revisions the previous `Package.resolved` pinned. Other files
of both repositories (Xcode project, examples, build scripts, tests and
documentation) are not used by the SwiftPM target and are left out.

`SHA256SUMS` lists the SHA-256 of every file SwiftPM uses, taken from those
commits; `sha256sum -c SHA256SUMS` in this directory checks the copy. To compare
with upstream directly, check out both commits and archive:

```sh
git -C libwebp-Xcode archive 0d60654eeefd5d7d2bef3835804892c40225e8b2 Package.swift include
git -C libwebp archive a4d7a715337ded4451fec90ff8ce79728e04126c src sharpyuv COPYING PATENTS AUTHORS
```

## Updating

Run `bash scripts/maintenance/update_libwebp_xcode.sh <libwebp-Xcode tag>`. It
rebuilds this directory from that tag and its libwebp submodule, regenerates
`SHA256SUMS`, and prints the remaining steps (this file's revisions, the ledger
row, license export and checks). `check_patch_records.py` fails in CI when a file
here no longer matches `SHA256SUMS`, so the copy cannot drift by hand edits.

Watch https://github.com/webmproject/libwebp releases for security fixes:
Dependabot does not see this vendored copy.

`patches/SDWebImageWebPCoder/Package.swift` refers to this directory by path.
Review it together with SDWebImageWebPCoder when that package returns to its
official release.
