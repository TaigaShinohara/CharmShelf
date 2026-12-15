import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_shelf/core/services/local_notification_service_io.dart';

/// サービスはシングルトンで初期化が一度だけなので、1本の流れで確かめる。
void main() {
  testWidgets('Android の通知チャンネル名は端末の言語に合わせる', (tester) async {
    final shownChannels = <String, String>{};
    final syncedNames = <Map<Object?, Object?>>[];
    final messenger = tester.binding.defaultBinaryMessenger;

    void mockChannel(String name, Object? Function(MethodCall call) handler) {
      final channel = MethodChannel(name);
      messenger.setMockMethodCallHandler(channel, (call) async {
        return handler(call);
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }

    mockChannel('dexterous.com/flutter/local_notifications', (call) {
      if (call.method == 'show' || call.method == 'zonedSchedule') {
        final arguments = call.arguments as Map<Object?, Object?>;
        final specifics =
            arguments['platformSpecifics']! as Map<Object?, Object?>;
        shownChannels[specifics['channelId']! as String] =
            specifics['channelName']! as String;
      }
      return call.method == 'initialize' ? true : null;
    });
    mockChannel('com.tsmusic.privateshelf/saf', (call) {
      if (call.method == 'syncNotificationChannelNames') {
        final arguments = call.arguments as Map<Object?, Object?>;
        syncedNames.add(arguments['names']! as Map<Object?, Object?>);
      }
      return null;
    });
    mockChannel('flutter_timezone', (_) => 'Asia/Tokyo');

    FlutterLocalNotificationsPlatform.instance =
        AndroidFlutterLocalNotificationsPlugin();
    tester.platformDispatcher.localesTestValue = const [Locale('en', 'US')];
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);

    final service = LocalNotificationService.instance;

    Future<void> notifyOnEveryChannel() async {
      shownChannels.clear();
      final results = [
        await service.showProgress(
          id: 1,
          title: 't',
          body: 'b',
          maxProgress: 10,
          currentProgress: 1,
          forceUpdate: true,
        ),
        await service.showNow(id: 2, title: 't', body: 'b'),
        await service.scheduleAt(
          id: 3,
          title: 't',
          body: 'b',
          scheduledTime: DateTime.now().add(const Duration(days: 1)),
        ),
      ];
      expect(results.map((result) => result.isSuccess), everyElement(isTrue));
    }

    const english = {
      'progress_channel': 'Progress',
      'default_channel': 'General',
      'scheduled_channel': 'Scheduled notifications',
    };
    const japanese = {
      'progress_channel': '進捗通知',
      'default_channel': 'デフォルト',
      'scheduled_channel': 'スケジュール通知',
    };

    // 起動時：作成済みチャンネルの改名と、新しく出す通知の両方が英語。
    expect((await service.init()).isSuccess, isTrue);
    expect(syncedNames, [english]);
    await notifyOnEveryChannel();
    expect(shownChannels, english);

    // 実行中に言語を変えると、名前を送り直す。
    syncedNames.clear();
    tester.platformDispatcher.localesTestValue = const [Locale('ja', 'JP')];
    await tester.pump();
    expect(syncedNames, [japanese]);
    await notifyOnEveryChannel();
    expect(shownChannels, japanese);

    // 対応していない言語だけなら、画面と同じく日本語にする。
    syncedNames.clear();
    tester.platformDispatcher.localesTestValue = const [Locale('fr', 'FR')];
    await tester.pump();
    expect(syncedNames, [japanese]);

    // 優先順位の後ろに対応言語があれば、画面と同じくそれを使う。
    syncedNames.clear();
    tester.platformDispatcher.localesTestValue = const [
      Locale('fr', 'FR'),
      Locale('en', 'GB'),
    ];
    await tester.pump();
    expect(syncedNames, [english]);
  });
}
