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
  final chatKeys = <String, GlobalKey<_ChatScreenState>>{};
  bool loading = true;
  String? error;
  String? refreshError;

  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    final hasCachedChannels = channels.isNotEmpty;
    if (!hasCachedChannels) setState(() => loading = true);
    try {
      channels = await widget.api.channels();
      error = null;
      refreshError = null;
    } catch (e) {
      if (!hasCachedChannels) {
        error = e is ApiException && e.kind == 'server'
            ? 'Сервис временно недоступен'
            : 'Не удалось связаться с сервером';
      } else {
        refreshError = e is ApiException && e.kind == 'server'
            ? 'Сервис временно недоступен'
            : 'Нет сети: список каналов не обновлён';
      }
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
    final channelList = loading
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
    final list = refreshError == null || channels.isEmpty
        ? channelList
        : Column(
            children: [
              MaterialBanner(
                content: Text(
                  refreshError!,
                  style: TextStyle(color: Theme.of(c).colorScheme.error),
                ),
                actions: [
                  TextButton(
                    onPressed: refresh,
                    child: const Text('Повторить'),
                  ),
                ],
              ),
              Expanded(child: channelList),
            ],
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
              key: chatKeys.putIfAbsent(
                selected!,
                () => GlobalKey<_ChatScreenState>(),
              ),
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
        key: chatKeys.putIfAbsent(
          selected!,
          () => GlobalKey<_ChatScreenState>(),
        ),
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
  final scrollController = ScrollController();
  bool requestInProgress = false;
  bool hasOlder = true;

  @override
  void initState() {
    super.initState();
    load();
    _initDraft();
  }

  Future<void> _initDraft() async {
    final restoredUser = await widget.api.storage.read(key: 'user') ?? '';
    final restoredDraft = await widget.drafts.read(
      restoredUser,
      widget.channel,
    );
    if (!mounted) return;
    user = restoredUser;
    input = TextEditingController(text: restoredDraft);
    setState(() {});
    input?.addListener(
          () => widget.drafts.write(user, widget.channel, input!.text),
    );
  }

  Future<void> load({bool older = false}) async {
    if (requestInProgress) return;
    requestInProgress = true;
    final wasAtBottom = !scrollController.hasClients ||
        scrollController.position.extentAfter < 80;
    final wasEmpty = messages.isEmpty;
    try {
      final numericIds = messages
          .map((message) => int.tryParse(message.id))
          .whereType<int>()
          .toList();
      final cursor = numericIds.isEmpty
          ? null
          : numericIds.reduce((a, b) => a < b ? a : b);
      final m = await widget.api.messages(
          widget.channel, before: older ? cursor : null);
      if (older) {
        if (m.length < 20) hasOlder = false;
      } else {
        hasOlder = m.length == 20;
      }
      final byId = <String, Message>{
        for (final message in messages) message.id: message,
      };
      for (final message in m) {
        byId.putIfAbsent(message.id, () => message);
      }
      messages = byId.values.toList()
        ..sort((a, b) =>
            (int.tryParse(a.id) ?? 0).compareTo(int.tryParse(b.id) ?? 0));
      error = null;
    } catch (e) {
      error = e is ApiException && e.kind == 'server'
          ? 'Сервис временно недоступен'
          : 'Нет сети: не удалось загрузить сообщения';
    } finally {
      requestInProgress = false;
      if (mounted) setState(() {
        loading = false;
        loadingOlder = false;
      });
      if (mounted && !older && (wasEmpty || wasAtBottom)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (scrollController.hasClients) {
            scrollController.jumpTo(scrollController.position.maxScrollExtent);
          }
        });
      }
    }
  }

  Future<void> send() async {
    if (input == null || sending || input!
        .text
        .trim()
        .isEmpty) return;
    final text = input!.text.trim();
    setState(() => sending = true);
    final localId = 'local-${DateTime
        .now()
        .microsecondsSinceEpoch}';
    setState(() {
      sending = true;
      pending[localId] = 'Отправляется';
      messages = [
        ...messages,
        Message(id: localId, from: user, text: text),
      ];
    });
    try {
      await widget.api.send(widget.channel, text);
      pending[localId] = 'Отправлено';
      if (input!.text == text) {
        input!.clear();
        await widget.drafts.clear(user, widget.channel);
      }
      messages.removeWhere((m) => m.id == localId);
      await load();
    } catch (e) {
      pending[localId] = 'Не удалось подтвердить отправку';
      error = e is ApiException && e.kind == 'server'
          ? 'Сервис временно недоступен. Сообщение могло быть доставлено.'
          : 'Нет сети или сервер не подтвердил отправку. Текст сохранён; сообщение могло быть доставлено.';
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> retry(Message message) async {
    final action = await showDialog<String>(
      context: context,
      builder: (c) =>
          AlertDialog(
            title: const Text('Повторить отправку?'),
            content: const Text('Сообщение могло быть доставлено серверу.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(c, 'cancel'),
                  child: const Text('Отмена')),
              TextButton(onPressed: () => Navigator.pop(c, 'edit'),
                  child: const Text('Вернуть в редактор')),
              FilledButton(onPressed: () => Navigator.pop(c, 'retry'),
                  child: const Text('Повторить')),
            ],
          ),
    );
    if (action == 'edit') {
      input?.text = message.text ?? '';
      setState(() => messages.removeWhere((item) => item.id == message.id));
      return;
    }
    if (action != 'retry') return;
    pending[message.id] = 'Отправляется';
    setState(() {});
    try {
      await widget.api.send(widget.channel, message.text ?? '');
      pending[message.id] = 'Отправлено';
      if (input?.text == message.text) {
        input!.clear();
        await widget.drafts.clear(user, widget.channel);
      }
      messages.removeWhere((m) => m.id == message.id);
      await load();
    } catch (e) {
      pending[message.id] = 'Не удалось подтвердить отправку';
      error = e is ApiException && e.kind == 'server'
          ? 'Сервис временно недоступен. Сообщение могло быть доставлено.'
          : 'Нет сети или сервер не подтвердил отправку. Сообщение могло быть доставлено.';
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
                  if (error != null && messages.isNotEmpty)
                    MaterialBanner(
                      content: Text(
                        error!,
                        style: TextStyle(color: Theme.of(c).colorScheme.error),
                      ),
                      actions: [
                        TextButton(
                          onPressed: load,
                          child: const Text('Повторить'),
                        ),
                      ],
                    ),
                  if (messages.isNotEmpty && hasOlder)
                    TextButton(
                      onPressed: loadingOlder || requestInProgress ? null : () {
                        setState(() => loadingOlder = true);
                        load(older: true);
                      },
                      child: Text(
                          loadingOlder ? 'Загрузка…' : 'Загрузить предыдущие'),
                    ),
                  Expanded(child: RefreshIndicator(
                      onRefresh: load,
                      child: ListView(
                        controller: scrollController,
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

  @override
  void dispose() {
    input?.dispose();
    scrollController.dispose();
    super.dispose();
  }
}
