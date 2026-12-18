import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

class NotificationService {
  final plugin = FlutterLocalNotificationsPlugin();
  Future<void> Function(String channel)? onTap;

  Future<void> init({Future<void> Function(String channel)? onTap}) async {
    this.onTap = onTap;
    const settings = AndroidInitializationSettings('@mipmap/ic_launcher');
    await plugin.initialize(
      const InitializationSettings(android: settings),
      onDidReceiveNotificationResponse: (response) {
        final channel = response.payload;
        if (channel != null) this.onTap?.call(channel);
      },
    );
  }

  Future<String?> launchChannel() async {
    final details = await plugin.getNotificationAppLaunchDetails();
    return details?.didNotificationLaunchApp == true
        ? details?.notificationResponse?.payload
        : null;
  }

  Future<bool> get enabled async =>
      (await SharedPreferences.getInstance()).getBool('notifications_enabled') ?? false;

  Future<void> requestPermission() async {
    final accepted = await plugin
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();
    await (await SharedPreferences.getInstance()).setBool(
      'notifications_enabled',
      accepted ?? true,
    );
  }

  Future<void> show(String channel, int count) => plugin.show(
        channel.hashCode & 0x7fffffff,
        channel,
        count == 1 ? 'Новое сообщение' : '$count новых сообщений',
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'chat_messages',
            'Сообщения чата',
            channelDescription: 'Новые сообщения в каналах',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
        ),
        payload: channel,
      );
}
