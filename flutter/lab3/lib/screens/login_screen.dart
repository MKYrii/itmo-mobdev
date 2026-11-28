import 'package:flutter/material.dart';

import '../services/api_service.dart';

class LoginScreen extends StatefulWidget {
  final ApiService api;
  final ValueChanged<String> onSuccess;

  const LoginScreen({super.key, required this.api, required this.onSuccess});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final name = TextEditingController(),
      password = TextEditingController();
  bool busy = false;
  String? error;

  Future<void> submit() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await widget.api.login(name.text.trim(), password.text);
      widget.onSuccess(name.text.trim());
    } catch (e) {
      setState(
            () =>
        error = e is ApiException && e.kind == 'auth'
            ? 'Неверный логин или пароль'
            : e is ApiException && e.kind == 'server'
            ? 'Сервис временно недоступен'
            : 'Не удалось связаться с сервером',
      );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext c) =>
      Scaffold(
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.forum, size: 64),
                  Text('Вход', style: TextStyle(fontSize: 28)),
                  TextField(
                    controller: name,
                    decoration: const InputDecoration(labelText: 'Логин'),
                  ),
                  TextField(
                    controller: password,
                    obscureText: true,
                    decoration: const InputDecoration(labelText: 'Пароль'),
                  ),
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(color: Theme
                          .of(c)
                          .colorScheme
                          .error),
                    ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: busy ? null : submit,
                    child: busy
                        ? const CircularProgressIndicator()
                        : const Text('Войти'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
