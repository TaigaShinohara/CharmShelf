import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/features/library/presentation/helpers/pdf_dest_jump.dart';

void main() {
  test('a completed jump is reported as moved', () async {
    final result = await jumpToPdfDest(
      canResolve: () => true,
      go: () async => true,
    );
    expect(result, PdfDestJumpResult.moved);
  });

  test('a resolvable jump cut short is not an error', () async {
    final result = await jumpToPdfDest(
      canResolve: () => true,
      go: () async => false,
    );
    expect(result, PdfDestJumpResult.interrupted);
  });

  test('an unresolvable destination fails without navigating', () async {
    var navigations = 0;
    final result = await jumpToPdfDest(
      canResolve: () => false,
      go: () async {
        navigations++;
        return false;
      },
    );
    expect(result, PdfDestJumpResult.failed);
    expect(navigations, 0);
  });

  test('a throwing resolver or navigation is a failure', () async {
    expect(
      await jumpToPdfDest(
        canResolve: () => throw StateError('resolver'),
        go: () async => true,
      ),
      PdfDestJumpResult.failed,
    );
    expect(
      await jumpToPdfDest(
        canResolve: () => true,
        go: () async => throw StateError('navigation'),
      ),
      PdfDestJumpResult.failed,
    );
  });
}
