import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:code_assets/code_assets.dart';
import 'package:crypto/crypto.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

import '../lib/src/proxy_http_client.dart';

const _pdfiumRelease = 'chromium%2F8125';
const _assetName = 'libpdfium';

// SHA-256 of every chromium/8125 archive this hook may download, taken from
// the GitHub release asset digests (uploaded 2026-10-26). An archive that is
// missing here or does not match is refused, so a replaced release asset or a
// tampered cache never reaches the build. Update these together with
// _pdfiumRelease.
const _pdfiumArchiveSha256 = <String, String>{
  'pdfium-android-arm.tgz':
      'ac4ac5319ded88ba5d885747a6b2641e7f712c9797de0770465104abe4dbf7da',
  'pdfium-android-arm64.tgz':
      '0495e57163429937caaee1bdd9b07924a7098dbd51d1b97645d124e349f097b4',
  'pdfium-android-x64.tgz':
      'bd68707f29f2316c20f9d5c793b8731796a4a65408ac4d3c30bc606390354e41',
  'pdfium-android-x86.tgz':
      '9d4f7edf5b46e1ab155d9da3e56520f2554900997c74e21951f524ea7928c622',
  'pdfium-mac-arm64.tgz':
      '4939bd935ac83ddc09a3a4f038bc43a19cea1660316a3667f26cb07a070e139d',
  'pdfium-mac-x64.tgz':
      '8a5193535b80c7215d8932f6647ae5097465b6dba2811602c21e120c2af112b0',
  'pdfium-win-arm64.tgz':
      'd394ba61991fb53f4d87f70988035f337d9e73f2bd2c3c1b966df8c43fcabb05',
  'pdfium-win-x64.tgz':
      '9a964261760cff52570aabf038ab346d3a5034dd8b30d0d5fe8861235d356b8b',
  'pdfium-win-x86.tgz':
      '5aa1eb3e7de0589534245a181cb51def90d1dc76e987aea4be524a8cb3db1069',
  'pdfium-linux-arm.tgz':
      '4f86498cf83aa62c4892b30d7041e16de2f1ac6099cd117982561222b54618ff',
  'pdfium-linux-arm64.tgz':
      '8b8818f2ec57d1b213d952ca6d7f0ffeca9d0110487d0e20ad83ba918bc92efa',
  'pdfium-linux-x64.tgz':
      'e1c3ce6e270cb5e0c20816b379ad9f2c1309972697c505f508de92bf5e7d6659',
  'pdfium-linux-x86.tgz':
      '890ccf6a0eef4440c4b6bb213bca6e11d593111deb77875dd6153ac72ff3a11a',
};

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;

    // Process-wide PDFium gate: a tiny dylib whose statics are shared across
    // Flutter engines in one OS process. Built on every platform, including iOS
    // (where libpdfium itself comes from pdfium_flutter's XCFramework).
    await CBuilder.library(
      name: 'pdfrx_pdfium_gate',
      packageName: input.packageName,
      assetName: 'src/pdfrx_pdfium_gate.dart',
      sources: ['src/pdfrx_pdfium_gate.c'],
    ).run(input: input, output: output);

    if (input.config.code.targetOS == OS.iOS) return;

    final target = _PdfiumTarget.fromCodeConfig(input.config.code);
    final outputSubdir = _pdfiumRelease.replaceAll('%2F', '_');
    final outputFile = input.outputDirectoryShared.resolve(
      '$outputSubdir/${target.archivePlatform}-${target.archiveArch}/${target.libraryFileName}',
    );

    await _downloadPdfium(
      outputFile: outputFile,
      target: target,
      pdfiumRelease: _pdfiumRelease,
    );

    output.assets.code.add(
      CodeAsset(
        package: input.packageName,
        name: _assetName,
        linkMode: DynamicLoadingBundled(),
        file: outputFile,
      ),
    );
  });
}

Future<void> _downloadPdfium({
  required Uri outputFile,
  required _PdfiumTarget target,
  required String pdfiumRelease,
}) async {
  final output = File.fromUri(outputFile);
  final archiveName =
      'pdfium-${target.archivePlatform}-${target.archiveArch}.tgz';
  final expectedSha256 = _pdfiumArchiveSha256[archiveName];
  if (expectedSha256 == null) {
    throw Exception(
      'No pinned SHA-256 for PDFium archive $archiveName; '
      'record it before building this target.',
    );
  }

  // Keep the verified archive and extract from it every time the hook runs,
  // so a library left in the shared output directory is never trusted
  // unchecked.
  final cachedArchive = File.fromUri(outputFile.resolve(archiveName));
  List<int>? archiveBytes;
  if (await cachedArchive.exists()) {
    final cached = await cachedArchive.readAsBytes();
    if (sha256.convert(cached).toString() == expectedSha256) {
      archiveBytes = cached;
    }
  }

  final archiveUri = Uri.parse(
    'https://github.com/bblanchon/pdfium-binaries/releases/download/'
    '$pdfiumRelease/$archiveName',
  );

  if (archiveBytes == null) {
    final response = await getWithRetries(archiveUri);
    if (response.statusCode != 200) {
      throw Exception(
        'Failed to download PDFium: HTTP ${response.statusCode} $archiveUri',
      );
    }
    final actualSha256 = sha256.convert(response.bodyBytes).toString();
    if (actualSha256 != expectedSha256) {
      throw Exception(
        'PDFium archive $archiveUri has SHA-256 $actualSha256, '
        'expected $expectedSha256.',
      );
    }
    archiveBytes = response.bodyBytes;
    await cachedArchive.parent.create(recursive: true);
    await cachedArchive.writeAsBytes(archiveBytes, flush: true);
  }

  final archive = TarDecoder().decodeBytes(
    GZipDecoder().decodeBytes(archiveBytes),
  );
  final member = archive.findFile(target.archiveLibraryPath);
  if (member == null) {
    throw Exception(
      'PDFium archive $archiveUri does not contain ${target.archiveLibraryPath}.',
    );
  }

  await output.parent.create(recursive: true);
  await output.writeAsBytes(member.content as List<int>);
}

final class _PdfiumTarget {
  const _PdfiumTarget({
    required this.archivePlatform,
    required this.archiveArch,
    required this.archiveLibraryPath,
    required this.libraryFileName,
  });

  final String archivePlatform;
  final String archiveArch;
  final String archiveLibraryPath;
  final String libraryFileName;

  static _PdfiumTarget fromCodeConfig(CodeConfig config) {
    final arch = switch (config.targetArchitecture) {
      Architecture.ia32 => 'x86',
      Architecture.x64 => 'x64',
      Architecture.arm => 'arm',
      Architecture.arm64 => 'arm64',
      _ => throw UnsupportedError(
        'Unsupported PDFium architecture: ${config.targetArchitecture}',
      ),
    };

    return switch (config.targetOS) {
      OS.android => _PdfiumTarget(
        archivePlatform: 'android',
        archiveArch: arch,
        archiveLibraryPath: 'lib/libpdfium.so',
        libraryFileName: 'libpdfium.so',
      ),
      OS.windows => _PdfiumTarget(
        archivePlatform: 'win',
        archiveArch: arch,
        archiveLibraryPath: 'bin/pdfium.dll',
        libraryFileName: 'pdfium.dll',
      ),
      OS.linux => _PdfiumTarget(
        archivePlatform: 'linux',
        archiveArch: arch,
        archiveLibraryPath: 'lib/libpdfium.so',
        libraryFileName: 'libpdfium.so',
      ),
      OS.macOS => _PdfiumTarget(
        archivePlatform: 'mac',
        archiveArch: arch,
        archiveLibraryPath: 'lib/libpdfium.dylib',
        libraryFileName: 'libpdfium.dylib',
      ),
      _ => throw UnsupportedError(
        'Unsupported PDFium platform: ${config.targetOS}',
      ),
    };
  }
}
