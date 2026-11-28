import 'package:flutter/material.dart';

import 'services/api_service.dart';
import 'screens/login_screen.dart';
import 'screens/chats_screen.dart';

void main() => runApp(const MyApp());

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _AppState();
}

class _AppState extends State<MyApp> {
  final api = ApiService();
  String? user;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    await api.restore();
    final u = await api.storage.read(key: 'user');
    if (api.token != null && u != null) setState(() => user = u);
  }

  @override
  Widget build(BuildContext c) =>
      MaterialApp(
        debugShowCheckedModeBanner: false,
        title: 'Channels',
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.indigo),
          useMaterial3: true,
        ),
        home: user == null
            ? LoginScreen(api: api, onSuccess: (u) => setState(() => user = u))
            : ChatsScreen(
            api: api, onLogout: () => setState(() => user = null)),
      );
}
