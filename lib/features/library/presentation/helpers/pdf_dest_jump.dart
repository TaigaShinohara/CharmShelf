enum PdfDestJumpResult { moved, interrupted, failed }

/// Runs a jump to a destination inside the open PDF.
///
/// pdfrx 3.x answers `false` both for a destination it cannot resolve and for
/// an animation cut short by a touch or a newer jump. Only the first is an
/// error worth showing to the reader.
Future<PdfDestJumpResult> jumpToPdfDest({
  required bool Function() canResolve,
  required Future<bool> Function() go,
}) async {
  try {
    if (!canResolve()) return PdfDestJumpResult.failed;
    return await go() ? PdfDestJumpResult.moved : PdfDestJumpResult.interrupted;
  } catch (_) {
    // Do not put document destinations or URLs into logs.
    return PdfDestJumpResult.failed;
  }
}
