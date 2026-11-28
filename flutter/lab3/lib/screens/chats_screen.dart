import 'package:flutter/material.dart';

import '../services/api_service.dart';
import '../services/draft_store.dart';
import '../models/message.dart';
import '../widgets/image_screen.dart';

class ChatsScreen extends StatefulWidget {
  final ApiService api;
  final VoidCallback onLogout;

  const ChatsScreen({super.key, required this.api, required this.onLogout});

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> {
  final drafts = DraftStore();
  List<String> channels = [];
  String? selected;
  bool loading = true;
  String? error;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    setState(() => loading = true);
    try {
      channels = await widget.api.channels();
      error = null;
    } catch (e) {
      error = e is ApiException && e.kind == 'server'
          ? 'Сервис временно недоступен'
          : 'Не удалось связаться с сервером';
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> logout() async {
    await widget.api.logout();
    widget.onLogout();
  }

  @override
  Widget build(BuildContext c) {
    final wide = MediaQuery
        .of(c)
        .size
        .width > 700;
    final list = loading
        ? const Center(child: CircularProgressIndicator())
        : error != null
        ? Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(error!),
          TextButton(onPressed: refresh, child: const Text('Повторить')),
        ],
      ),
    )
        : channels.isEmpty
        ? const Center(child: Text('Каналов пока нет'))
        : RefreshIndicator(
      onRefresh: refresh,
      child: ListView(
        children: channels
            .map(
              (x) =>
              ListTile(
                selected: x == selected,
                title: Text(x),
                leading: const Icon(Icons.tag),
                onTap: () => setState(() => selected = x),
              ),
        )
            .toList(),
      ),
    );
    return Scaffold(
      appBar: AppBar(
        leading: !wide && selected != null
            ? IconButton(
          onPressed: () => setState(() => selected = null),
          icon: const Icon(Icons.arrow_back),
          tooltip: 'К списку чатов',
        )
            : null,
        title: Text(selected ?? 'Каналы'),
        actions: [
          IconButton(onPressed: refresh, icon: const Icon(Icons.refresh)),
          IconButton(onPressed: logout, icon: const Icon(Icons.logout)),
        ],
      ),
      body: wide
          ? Row(
        children: [
          SizedBox(width: 280, child: list),
          Expanded(
            child: selected == null
                ? const Center(child: Text('Выберите чат'))
                : ChatScreen(
              key: ValueKey(selected),
              api: widget.api,
              channel: selected!,
              drafts: drafts,
              onBack: () => setState(() => selected = null),
            ),
          ),
        ],
      )
          : selected == null
          ? list
          : ChatScreen(
        key: ValueKey(selected),
        api: widget.api,
        channel: selected!,
        drafts: drafts,
        onBack: () => setState(() => selected = null),
      ),
    );
  }
}

class ChatScreen extends StatefulWidget {
  final ApiService api;
  final String channel;
  final DraftStore drafts;
  final VoidCallback onBack;

  const ChatScreen({
    super.key,
    required this.api,
    required this.channel,
    required this.drafts,
    required this.onBack,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  List<Message> messages = [];
  final pending = <String, String>{};
  TextEditingController? input;
  bool loading = true,
      sending = false,
      loadingOlder = false;
  String? error;
  String user = '';

  @override
  void initState() {
    super.initState();
    load();
    _initDraft();
  }

  Future<void> _initDraft() async {
    user = await widget.api.storage.read(key: 'user') ?? '';
    input = TextEditingController(
      text: await widget.drafts.read(user, widget.channel),
    );
    if (mounted) setState(() {});
    input?.addListener(
          () => widget.drafts.write(user, widget.channel, input!.text),
    );
  }

  Future<void> load({bool older = false}) async {
    try {
      final ids = messages.map((e) => int.tryParse(e.id) ?? 0).toList();
      final cursor = ids.isEmpty ? null : ids.reduce((a, b) => a < b ? a : b);
      final m = await widget.api.messages(
          widget.channel, before: older ? cursor : null);

      messages = [...m.where((e) => !ids.contains(e.id)), ...messages];
      error = null;
    } catch (e) {
      error = 'Не удалось загрузить сообщения';
    } finally {
      if (mounted) setState(() {
        loading = false;
        loadingOlder = false;
      });
    }
  }

  Future<void> send() async {
    if (input == null || sending || input!
        .text
        .trim()
        .isEmpty) return;
    final text = input!.text;
    setState(() => sending = true);
    final localId = 'local-${DateTime
        .now()
        .microsecondsSinceEpoch}';
    setState(() {
      sending = true;
      pending[localId] = 'Отправляется';
      messages = [
        ...messages,
        Message(id: localId, from: user, text: text.trim()),
      ];
    });
    try {
      await widget.api.send(widget.channel, text.trim());
      pending[localId] = 'Отправлено';
      input!.clear();
      await widget.drafts.clear(user, widget.channel);
      messages.removeWhere((m) => m.id == localId);
      await load();
    } catch (_) {
      pending[localId] = 'Не удалось подтвердить отправку';
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> retry(Message message) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) =>
          AlertDialog(
            title: const Text('Повторить отправку?'),
            content: const Text('Сообщение могло быть доставлено серверу.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, false),
                  child: const Text('Отмена')),
              FilledButton(onPressed: () => Navigator.pop(c, true),
                  child: const Text('Повторить')),
            ],
          ),
    );
    if (ok != true) return;
    pending[message.id] = 'Отправляется';
    setState(() {});
    try {
      await widget.api.send(widget.channel, message.text ?? '');
      pending[message.id] = 'Отправлено';
      messages.removeWhere((m) => m.id == message.id);
      await load();
    } catch (_) {
      pending[message.id] = 'Не удалось подтвердить отправку';
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext c) =>
      WillPopScope(
        onWillPop: () async {
          widget.onBack();
          return false;
        },
        child: Column(
          children: [
            Expanded(
              child: loading && messages.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : error != null && messages.isEmpty
                  ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(error!),
                    TextButton(
                      onPressed: load,
                      child: const Text('Повторить'),
                    ),
                  ],
                ),
              )
                  : Column(
                children: [
                  if (messages.isNotEmpty)
                    TextButton(
                      onPressed: loadingOlder ? null : () {
                        setState(() => loadingOlder = true);
                        load(older: true);
                      },
                      child: Text(
                          loadingOlder ? 'Загрузка…' : 'Загрузить предыдущие'),
                    ),
                  Expanded(child: RefreshIndicator(
                      onRefresh: load,
                      child: ListView(
                        reverse: true,
                        children: messages
                            .map(
                              (m) =>
                              ListTile(
                                onTap: pending[m.id] ==
                                    'Не удалось подтвердить отправку' ? () =>
                                    retry(m) : null,
                                title: m.text != null
                                    ? Text(m.text!)
                                    : m.image != null
                                    ? GestureDetector(
                                  onTap: () =>
                                      Navigator.push(
                                        c,
                                        MaterialPageRoute(
                                          builder: (_) =>
                                              ImageScreen(
                                                url:
                                                '${ApiService.baseUrl}/img/${m
                                                    .image}',
                                              ),
                                        ),
                                      ),
                                  child: Image.network(
                                    '${ApiService.baseUrl}/thumb/${m.image}',
                                    height: 100,
                                  ),
                                )
                                    : const SizedBox(),
                                subtitle: Text('${m.from}${pending[m.id] == null
                                    ? ''
                                    : ' · ${pending[m.id]}'}'),
                              ),
                        )
                            .toList(),
                      )),
                  ),
                ],
              ),
            ),
            SafeArea(
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: input,
                      minLines: 1,
                      maxLines: 4,
                      decoration: const InputDecoration(hintText: 'Сообщение'),
                    ),
                  ),
                  IconButton(
                    onPressed: sending ? null : send,
                    icon: sending
                        ? const CircularProgressIndicator()
                        : const Icon(Icons.send),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
}
