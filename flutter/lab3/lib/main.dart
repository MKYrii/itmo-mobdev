import 'package:flutter/material.dart';

import 'services/api_service.dart';
import 'screens/login_screen.dart';
import 'screens/chats_screen.dart';
import 'services/notification_service.dart';

void main() => runApp(const MyApp());

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _AppState();
}

class _AppState extends State<MyApp> {
  final api = ApiService();
  final notifications = NotificationService();
  String? user;
  String? pendingChannel;
  int channelOpenEvent = 0;

  @override
  void initState() {
    super.initState();
    _initNotifications();
    _restore();
  }

  Future<void> _initNotifications() async {
    await notifications.init(onTap: _openChannel);
    final channel = await notifications.launchChannel();
    if (channel != null && mounted)
      setState(() {
        pendingChannel = channel;
        channelOpenEvent++;
      });
  }

  Future<void> _openChannel(String channel) async {
    if (mounted)
      setState(() {
        pendingChannel = channel;
        channelOpenEvent++;
      });
  }

  Future<void> _restore() async {
    await api.restore();
    final u = await api.storage.read(key: 'user');
    if (api.token != null && u != null) setState(() => user = u);
  }

  void _loginSucceeded(String name) {
    setState(() => user = name);
    if (pendingChannel != null) setState(() => channelOpenEvent++);
  }

  @override
  Widget build(BuildContext c) => MaterialApp(
    debugShowCheckedModeBanner: false,
    title: 'Channels',
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
      useMaterial3: true,
    ),
    home: user == null
        ? LoginScreen(api: api, onSuccess: _loginSucceeded)
        : ChatsScreen(
            api: api,
            initialChannel: pendingChannel,
            channelOpenEvent: channelOpenEvent,
            notifications: notifications,
            onLogout: () => setState(() {
              user = null;
              pendingChannel = null;
            }),
          ),
  );
}
