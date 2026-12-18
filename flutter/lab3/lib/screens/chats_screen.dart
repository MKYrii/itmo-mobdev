import 'package:flutter/material.dart';
import 'dart:typed_data';
import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/api_service.dart';
import '../services/draft_store.dart';
import '../models/message.dart';
import '../widgets/image_screen.dart';
import '../services/notification_service.dart';

class ChatsScreen extends StatefulWidget {
  final ApiService api;
  final VoidCallback onLogout;
  final String? initialChannel;
  final int channelOpenEvent;
  final NotificationService? notifications;

  const ChatsScreen({super.key, required this.api, required this.onLogout, this.initialChannel, this.channelOpenEvent = 0, this.notifications});

  @override
  State<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends State<ChatsScreen> with WidgetsBindingObserver {
  final drafts = DraftStore();
  List<String> channels = [];
  String? selected;
  final chatKeys = <String, GlobalKey<_ChatScreenState>>{};
  bool loading = true;
  String? error;
  String? refreshError;
  Timer? pollTimer;
  bool polling = false;
  bool notificationsEnabled = false;

  @override
  void didUpdateWidget(covariant ChatsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialChannel != null && (widget.initialChannel != oldWidget.initialChannel || widget.channelOpenEvent != oldWidget.channelOpenEvent)) {
      setState(() => selected = widget.initialChannel);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _restoreChannels();
    refresh();
    pollTimer = Timer.periodic(const Duration(seconds: 30), (_) => _checkNewMessages());
    _enableNotifications();
  }

  Future<void> _enableNotifications() async {
    final service = widget.notifications;
    if (service == null) return;
    if (await service.enabled) { notificationsEnabled = true; return; }
    await service.requestPermission();
    notificationsEnabled = await service.enabled;
  }

  Future<void> _restoreChannels() async {
    final cached = await widget.api.cachedChannels();
    channels = cached;
    if (widget.initialChannel != null && cached.contains(widget.initialChannel)) selected = widget.initialChannel;
    if (mounted && channels.isNotEmpty) setState(() { loading = false; error = null; });
  }

  Future<void> _checkNewMessages() async {
    if (polling || channels.isEmpty) return;
    polling = true;
    final prefs = await SharedPreferences.getInstance();
    final username = await widget.api.storage.read(key: 'user') ?? '';
    final current = selected;
    try {
      for (final channel in channels) {
        try {
        final key = 'notify_last_${username}_$channel';
        final old = prefs.getInt(key);
        if (old == null) {
          final cached = await widget.api.cachedMessages(channel);
          final cachedIds = cached?.map((m) => int.tryParse(m.id) ?? 0).toList() ?? [];
          if (cachedIds.isNotEmpty) await prefs.setInt(key, cachedIds.reduce((a, b) => a > b ? a : b));
        }
        final latest = await widget.api.messages(channel);
        if (latest.isEmpty) continue;
        final newest = latest.map((m) => int.tryParse(m.id) ?? 0).reduce((a, b) => a > b ? a : b);
        final baseline = prefs.getInt(key);
        if (baseline == null) { await prefs.setInt(key, newest); continue; }
        final fresh = latest.where((m) => (int.tryParse(m.id) ?? 0) > baseline && m.from != username).toList();
        if (fresh.isNotEmpty && channel == current) {
          chatKeys[channel]?.currentState?.load();
        } else if (fresh.isNotEmpty && channel != current) {
          if (notificationsEnabled) await widget.notifications?.show(channel, fresh.length);
        }
        await prefs.setInt(key, newest);
        } catch (_) {}
      }
    } finally {
    polling = false;
    }
  }

  Future<void> refresh() async {
    final hasCachedChannels = channels.isNotEmpty;
    if (!hasCachedChannels) setState(() => loading = true);
    try {
      channels = await widget.api.channels();
      if (widget.initialChannel != null && channels.contains(widget.initialChannel)) {
        selected = widget.initialChannel;
      }
      error = null;
      refreshError = null;
      _checkNewMessages();
    } catch (e) {
      if (channels.isEmpty) {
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
    pollTimer?.cancel();
    await widget.api.logout();
    widget.onLogout();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _checkNewMessages();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    pollTimer?.cancel();
    super.dispose();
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
  bool cacheLoaded = false;
  bool serverLoaded = false;

  @override
  void initState() {
    super.initState();
    _restoreMessages();
    load();
    _initDraft();
  }

  Future<void> _restoreMessages() async {
    final cached = await widget.api.cachedMessages(widget.channel);
    if (!mounted) return;
    setState(() {
      cacheLoaded = cached != null;
      if (cached != null && !serverLoaded) { messages = cached; loading = false; hasOlder = cached.isNotEmpty; }
    });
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
      await widget.api.saveMessages(widget.channel, messages);
      serverLoaded = true;
      error = null;
    } catch (e) {
      error = e is ApiException && e.kind == 'server'
          ? 'Сервис временно недоступен'
          : 'Нет сети: не удалось загрузить сообщения';
      if (!cacheLoaded && messages.isEmpty) error = 'Этот чат ещё не загружен';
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
                  if (cacheLoaded && error == null)
                    const Padding(
                      padding: EdgeInsets.all(4),
                      child: Text('Сохранено на устройстве: до 500 сообщений; изображения — до 20 МБ', style: TextStyle(fontSize: 11)),
                    ),
                  if (error != null && messages.isNotEmpty)
                    MaterialBanner(
                      content: Text(
                        'Сохранённые данные. ${error!}',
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
                                    ? _ImageMessage(api: widget.api, image: m.image!)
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

class _ImageMessage extends StatefulWidget {
  final ApiService api;
  final String image;
  const _ImageMessage({required this.api, required this.image});
  @override
  State<_ImageMessage> createState() => _ImageMessageState();
}

class _ImageMessageState extends State<_ImageMessage> {
  Uint8List? bytes;
  @override
  void initState() { super.initState(); _load(); }
  Future<void> _load() async {
    final cached = await widget.api.cache.readImage(widget.image);
    if (cached != null && mounted) setState(() => bytes = cached);
    try {
      final response = await widget.api.image(widget.image, thumbnail: true);
      await widget.api.cache.saveImage(widget.image, response.bodyBytes);
      if (mounted) setState(() => bytes = response.bodyBytes);
    } catch (_) {}
  }
  @override
  Widget build(BuildContext context) => bytes == null
      ? const SizedBox(height: 100, child: Center(child: Icon(Icons.image)))
      : GestureDetector(
          onTap: () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => ImageScreen(api: widget.api, image: widget.image))),
          child: Image.memory(bytes!, height: 100));
}
