import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/core/providers/shared_preferences_provider.dart';
import 'package:private_shelf/features/library/presentation/providers/secret_mode_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('以前の版が保存した値は読まず、起動時はオフ', () async {
    SharedPreferences.setMockInitialValues({'library_hidden_mode': true});
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWith((ref) async => preferences),
      ],
    );
    addTearDown(container.dispose);

    expect(await container.read(secretModeProvider.future), isFalse);
  });

  test('切り替えても端末に保存しない', () async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    final container = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWith((ref) async => preferences),
      ],
    );
    addTearDown(container.dispose);

    await container.read(secretModeProvider.future);
    await container.read(secretModeProvider.notifier).toggle();

    expect(container.read(secretModeProvider).value, isTrue);
    expect(preferences.getKeys(), isEmpty);
  });

  test('画面が購読をやめても、アプリの起動中はオンのまま', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    final subscription = container.listen(secretModeProvider, (_, _) {});
    await container.read(secretModeProvider.future);
    await container.read(secretModeProvider.notifier).toggle();
    subscription.close();
    await Future<void>.delayed(Duration.zero);

    expect(container.read(secretModeProvider).value, isTrue);
  });

  test('resetでオフに戻り、オフのときは何も変えない', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(secretModeProvider.future);
    final notifier = container.read(secretModeProvider.notifier);

    await notifier.toggle();
    expect(container.read(secretModeProvider).value, isTrue);
    notifier.reset();
    expect(container.read(secretModeProvider).value, isFalse);

    var notified = 0;
    container.listen(secretModeProvider, (_, _) => notified++);
    notifier.reset();
    expect(notified, 0);
  });
}
