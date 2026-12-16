// The Android implementation is selected through dependency_overrides.
// ignore: depend_on_referenced_packages
import 'package:android_file_picker/android_file_picker.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Pins what the patched Android implementation sends to and returns from the
/// native side for the export call the app makes, so an update of the
/// federated file_picker packages cannot change it unnoticed.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('miguelruivo.flutter.plugins.filepicker');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final bytes = Uint8List.fromList('{"charms":[]}\n'.codeUnits);
  late FilePickerPlatform original;
  late List<MethodCall> calls;

  void respond(Future<Object?> Function() response) =>
      messenger.setMockMethodCallHandler(channel, (call) {
        calls.add(call);
        return response();
      });

  Future<Uri?> save() => FilePicker.saveFile(
    dialogTitle: 'synthetic title',
    fileName: 'synthetic.json',
    bytes: bytes,
    mimeType: 'application/json',
  );

  setUp(() {
    original = FilePickerPlatform.instance;
    FilePickerPlatform.instance = FilePickerAndroid();
    calls = [];
  });
  tearDown(() {
    FilePickerPlatform.instance = original;
    messenger.setMockMethodCallHandler(channel, null);
  });

  test(
    'the export is sent as one save call with unchanged arguments',
    () async {
      const saved = '/document/primary:Download/synthetic.json';
      respond(() async => saved);

      expect(await save(), Uri.parse(saved));
      expect(calls, hasLength(1));
      expect(calls.single.method, 'save');
      expect(calls.single.arguments, {
        'fileName': 'synthetic.json',
        'fileType': 'application/json',
        'initialDirectory': null,
        'bytes': bytes,
      });
    },
  );

  test('a cancelled save dialog returns null', () async {
    respond(() async => null);

    expect(await save(), isNull);
  });

  test('a native failure reaches the caller', () async {
    respond(() async => throw PlatformException(code: 'unknown_path'));

    await expectLater(
      save(),
      throwsA(
        isA<PlatformException>().having((e) => e.code, 'code', 'unknown_path'),
      ),
    );
  });
}
