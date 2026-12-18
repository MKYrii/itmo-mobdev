import 'package:flutter/material.dart';

import 'dart:typed_data';
import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../services/api_service.dart';
import '../services/draft_store.dart';
import '../models/message.dart';
import '../widgets/image_screen.dart';
import '../services/notification_service.dart';
import '../services/outbox_store.dart';

class ChatsScreen extends StatefulWidget {
  final ApiService api;
  final VoidCallback onLogout;
  final String? initialChannel;
  final int channelOpenEvent;
  final NotificationService? notifications;

  const ChatsScreen({
    super.key,
    required this.api,
    required this.onLogout,
    this.initialChannel,
    this.channelOpenEvent = 0,
    this.notifications,
  });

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
  DateTime? lastMessageCheck;
  bool notificationsEnabled = false;
  final unreadCounts = <String, int>{};
  final mutedChannels = <String>{};
  final chatAtBottom = <String, bool>{};
  final outboxStore = OutboxStore();
  List<OutboxItem> outbox = [];
  bool outboxRunning = false;
  final pausedOutboxChannels = <String>{};
  final unreadMessageIds = <String, Set<String>>{};
  String username = '';

  @override
  void didUpdateWidget(covariant ChatsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialChannel != null &&
        (widget.initialChannel != oldWidget.initialChannel ||
            widget.channelOpenEvent != oldWidget.channelOpenEvent)) {
      setState(() => selected = widget.initialChannel);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bootstrap();
    pollTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!polling) _checkNewMessages();
    });
    _enableNotifications();
    _loadChannelState();
    _loadOutbox();
  }

  Future<void> _bootstrap() async {
    await _restoreChannels();
    await refresh();
  }

  String _readKey(String channel) => 'read_${username}_$channel';

  String _muteKey(String channel) => 'mute_${username}_$channel';

  String _unreadKey(String channel) => 'unread_${username}_$channel';

  String _unreadIdsKey(String channel) => 'unread_ids_${username}_$channel';

  Future<void> _loadOutbox() async {
    username = await widget.api.storage.read(key: 'user') ?? '';
    outbox = await outboxStore.read(username);
    var changed = false;
    for (final item in outbox) {
      if (item.status == 'Отправляется') {
        item.status = 'Не удалось подтвердить отправку';
        changed = true;
      }
    }
    if (changed) await outboxStore.save(username, outbox);
    if (mounted) setState(() {});
    _flushOutbox();
  }

  Future<void> _flushOutbox() async {
    if (outboxRunning || username.isEmpty) return;
    outboxRunning = true;
    var changed = false;
    try {
      for (final channel in channels.toSet()) {
        if (pausedOutboxChannels.contains(channel)) continue;
        final nextIndex = outbox.indexWhere((item) => item.channel == channel);
        if (nextIndex < 0) continue;
        final item = outbox[nextIndex];
        if (item.status == 'Не удалось подтвердить отправку' ||
            item.status == 'Ожидает входа')
          continue;
        item.status = 'Отправляется';
        changed = true;
        await outboxStore.save(username, outbox);
        if (mounted) setState(() {});
        try {
          await widget.api.send(item.channel, item.text);
          outbox.remove(item);
          changed = true;
          await outboxStore.save(username, outbox);
          chatKeys[item.channel]?.currentState?.load();
        } catch (e) {
          if (e is ApiException && e.kind == 'auth') {
            pausedOutboxChannels.add(channel);
          }
          item.status = e is ApiException && e.kind == 'auth'
              ? 'Ожидает входа'
              : 'Не удалось подтвердить отправку';
          changed = true;
          await outboxStore.save(username, outbox);
        }
      }
    } finally {
      outboxRunning = false;
      if (mounted && changed) setState(() {});
    }
  }

  Future<void> _queue(String channel, String text) async {
    if (username.isEmpty) return;
    final item = OutboxItem(
      id: 'outbox-${DateTime.now().microsecondsSinceEpoch}',
      channel: channel,
      text: text,
    );
    outbox.add(item);
    await outboxStore.save(username, outbox);
    if (mounted) setState(() {});
    _flushOutbox();
  }

  Future<void> _removeOutbox(String id) async {
    outbox.removeWhere((item) => item.id == id);
    await outboxStore.save(username, outbox);
    if (mounted) setState(() {});
  }

  Future<void> _retryOutbox(String id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Повторить отправку?'),
        content: const Text(
          'Сервер мог уже принять сообщение. Повтор может создать дубль.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Повторить'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    OutboxItem? item;
    for (final entry in outbox) {
      if (entry.id == id) {
        item = entry;
        break;
      }
    }
    if (item == null) return;
    pausedOutboxChannels.remove(item.channel);
    item.status = 'В очереди';
    await outboxStore.save(username, outbox);
    if (mounted) setState(() {});
    _flushOutbox();
  }

  Future<void> _loadChannelState() async {
    username = await widget.api.storage.read(key: 'user') ?? '';
    if (channels.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    for (final channel in channels) {
      if (prefs.getBool(_muteKey(channel)) ?? false) mutedChannels.add(channel);
      unreadCounts[channel] = prefs.getInt(_unreadKey(channel)) ?? 0;
      unreadMessageIds[channel] =
          (prefs.getStringList(_unreadIdsKey(channel)) ?? []).toSet();
    }
    if (mounted) setState(() {});
  }

  Future<void> _setMuted(String channel, bool muted) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_muteKey(channel), muted);
    if (!mounted) return;
    setState(() {
      if (muted) {
        mutedChannels.add(channel);
      } else {
        mutedChannels.remove(channel);
      }
    });
  }

  Future<void> _markRead(String channel, int messageId) async {
    final prefs = await SharedPreferences.getInstance();
    final key = _readKey(channel);
    final old = prefs.getInt(key) ?? 0;
    final alreadyZero = (unreadCounts[channel] ?? 0) == 0;
    if (messageId <= old && alreadyZero) return;
    if (messageId > old) await prefs.setInt(key, messageId);
    await prefs.setInt(_unreadKey(channel), 0);
    unreadMessageIds[channel]?.clear();
    await prefs.setStringList(_unreadIdsKey(channel), []);
    if (!mounted) return;
    setState(() => unreadCounts[channel] = 0);
  }

  Future<void> _enableNotifications() async {
    final service = widget.notifications;
    if (service == null) return;
    if (await service.enabled) {
      notificationsEnabled = true;
      return;
    }
    await service.requestPermission();
    notificationsEnabled = await service.enabled;
  }

  Future<void> _restoreChannels() async {
    final cached = await widget.api.cachedChannels();
    channels = cached;
    if (widget.initialChannel != null && cached.contains(widget.initialChannel))
      selected = widget.initialChannel;
    await _loadChannelState();
    if (mounted && channels.isNotEmpty)
      setState(() {
        loading = false;
        error = null;
      });
  }

  Future<void> _checkNewMessages() async {
    if (polling || channels.isEmpty) return;
    final now = DateTime.now();
    if (lastMessageCheck != null &&
        now.difference(lastMessageCheck!) < const Duration(seconds: 20)) {
      return;
    }
    polling = true;
    lastMessageCheck = now;
    final prefs = await SharedPreferences.getInstance();
    final username = await widget.api.storage.read(key: 'user') ?? '';
    final current = selected;
    var changed = false;
    try {
      final toCheck = <String>{};
      if (current != null) toCheck.add(current);
      for (var i = 0; i < channels.length && i < 30; i++) {
        toCheck.add(channels[i]);
      }
      final lastSlowKey = 'slow_check_$username';
      final lastSlow = prefs.getInt(lastSlowKey) ?? 0;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (nowMs - lastSlow > 15 * 60 * 1000) {
        toCheck.addAll(channels);
        await prefs.setInt(lastSlowKey, nowMs);
      }

      for (final channel in toCheck) {
        try {
          final key = 'notify_last_${username}_$channel';
          final old = prefs.getInt(key);
          if (old == null) {
            final cached = await widget.api.cachedMessages(channel);
            final cachedIds =
                cached?.map((m) => int.tryParse(m.id) ?? 0).toList() ?? [];
            if (cachedIds.isNotEmpty) {
              await prefs.setInt(
                key,
                cachedIds.reduce((a, b) => a > b ? a : b),
              );
            }
            continue;
          }
          final latest = await widget.api.newMessages(channel, old);
          if (latest.isEmpty) continue;
          final newest = latest
              .map((m) => int.tryParse(m.id) ?? 0)
              .reduce((a, b) => a > b ? a : b);
          final baseline = prefs.getInt(key);
          if (baseline == null) {
            await prefs.setInt(key, newest);
            continue;
          }
          final newMessages = latest
              .where((m) => (int.tryParse(m.id) ?? 0) > baseline)
              .toList();
          final fresh = newMessages.where((m) => m.from != username).toList();
          final knownIds = unreadMessageIds.putIfAbsent(
            channel,
            () => <String>{},
          );
          final addedUnread = fresh
              .where(
                (message) =>
                    !knownIds.contains(message.id) && knownIds.add(message.id),
              )
              .length;
          final previousUnread = prefs.getInt(_unreadKey(channel)) ?? 0;
          final isOpenAtEnd =
              channel == current &&
              (chatAtBottom[channel] ?? (previousUnread == 0));
          unreadCounts[channel] = isOpenAtEnd
              ? 0
              : previousUnread + addedUnread;
          await prefs.setInt(_unreadKey(channel), unreadCounts[channel]!);
          await prefs.setStringList(_unreadIdsKey(channel), knownIds.toList());
          if (fresh.isNotEmpty && channel == current) {
            chatKeys[channel]?.currentState?.load();
          } else if (fresh.isNotEmpty && channel != current) {
            if (notificationsEnabled && !mutedChannels.contains(channel)) {
              await widget.notifications?.show(channel, fresh.length);
            }
          }
          if (newMessages.isNotEmpty) {
            final newestNew = newMessages
                .map((m) => int.tryParse(m.id) ?? 0)
                .reduce((a, b) => a > b ? a : b);
            await prefs.setInt(key, newestNew);
          }
          if (addedUnread > 0) changed = true;
        } catch (_) {}
      }
    } finally {
      polling = false;
      if (mounted && changed) setState(() {});
      if (outbox.isNotEmpty) _flushOutbox();
    }
  }

  Future<void> refresh() async {
    debugPrint('REFRESH');
    final hasCachedChannels = channels.isNotEmpty;
    if (!hasCachedChannels) setState(() => loading = true);
    try {
      channels = await widget.api.channels();
      await _loadChannelState();
      _flushOutbox();
      if (widget.initialChannel != null &&
          channels.contains(widget.initialChannel)) {
        selected = widget.initialChannel;
      }
      error = null;
      refreshError = null;
      if (channels.isNotEmpty) _checkNewMessages();
      if (outbox.isNotEmpty) _flushOutbox();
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
    final currentUser = await widget.api.storage.read(key: 'user') ?? username;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('outbox_$currentUser');
    await widget.api.logout();
    widget.onLogout();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkNewMessages();
      _flushOutbox();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    pollTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext c) {
    final wide = MediaQuery.of(c).size.width > 700;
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
                    (x) => ListTile(
                      selected: x == selected,
                      title: Row(
                        children: [
                          Expanded(child: Text(x)),
                          if ((unreadCounts[x] ?? 0) > 0)
                            CircleAvatar(
                              radius: 12,
                              child: Text(
                                '${unreadCounts[x]}',
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                        ],
                      ),
                      leading: const Icon(Icons.tag),
                      trailing: PopupMenuButton<String>(
                        onSelected: (value) => _setMuted(x, value == 'mute'),
                        itemBuilder: (_) => [
                          PopupMenuItem(
                            value: mutedChannels.contains(x)
                                ? 'unmute'
                                : 'mute',
                            child: Text(
                              mutedChannels.contains(x)
                                  ? 'Включить уведомления'
                                  : 'Тихий режим',
                            ),
                          ),
                        ],
                      ),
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
                          onRead: (id) => _markRead(selected!, id),
                          unreadCount: unreadCounts[selected!] ?? 0,
                          onBottomChanged: (value) =>
                              chatAtBottom[selected!] = value,
                          onQueue: (text) => _queue(selected!, text),
                          onRemove: _removeOutbox,
                          onRetry: _retryOutbox,
                          outboxItems: outbox
                              .where((item) => item.channel == selected)
                              .toList(),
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
              onRead: (id) => _markRead(selected!, id),
              unreadCount: unreadCounts[selected!] ?? 0,
              onBottomChanged: (value) => chatAtBottom[selected!] = value,
              onQueue: (text) => _queue(selected!, text),
              onRemove: _removeOutbox,
              onRetry: _retryOutbox,
              outboxItems: outbox
                  .where((item) => item.channel == selected)
                  .toList(),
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
  final ValueChanged<int> onRead;
  final ValueChanged<bool> onBottomChanged;
  final int unreadCount;
  final Future<void> Function(String) onQueue;
  final List<OutboxItem> outboxItems;
  final Future<void> Function(String) onRemove;
  final Future<void> Function(String) onRetry;

  const ChatScreen({
    super.key,
    required this.api,
    required this.channel,
    required this.drafts,
    required this.onBack,
    required this.onRead,
    required this.onBottomChanged,
    required this.unreadCount,
    required this.onQueue,
    required this.outboxItems,
    required this.onRemove,
    required this.onRetry,
  });

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  List<Message> messages = [];
  final pending = <String, String>{};
  TextEditingController? input;
  bool loading = true, sending = false, loadingOlder = false;
  String? error;
  String user = '';
  final scrollController = ScrollController();
  bool requestInProgress = false;
  bool hasOlder = true;
  bool cacheLoaded = false;
  bool serverLoaded = false;
  int? readThroughId;
  bool showNewMessages = false;
  bool _wasAtBottom = true;

  bool get isAtBottom => _wasAtBottom;

  Future<void> _editQueued(OutboxItem item) async {
    if (item.status != 'В очереди') return;
    if (input != null) input!.text = item.text;
    await widget.onRemove(item.id);
  }

  @override
  void didUpdateWidget(covariant ChatScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.unreadCount > 0 && !_wasAtBottom && !showNewMessages) {
      showNewMessages = true;
    }
  }

  @override
  void initState() {
    super.initState();
    scrollController.addListener(_onScroll);
    _restoreMessages();
    load();
    _initDraft();
  }

  Future<void> _restoreMessages() async {
    final cached = await widget.api.cachedMessages(widget.channel);
    if (!mounted) return;
    setState(() {
      cacheLoaded = cached != null;
      if (cached != null && !serverLoaded) {
        messages = cached;
        loading = false;
        hasOlder = cached.isNotEmpty;
      }
    });
    _updateReadState();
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
    debugPrint('LOAD older=$older requestInProgress=$requestInProgress');
    if (requestInProgress) return;
    requestInProgress = true;
    final wasAtBottom =
        !scrollController.hasClients ||
        scrollController.position.extentAfter < 80;
    _wasAtBottom = wasAtBottom;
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
        widget.channel,
        before: older ? cursor : null,
      );
      if (older) {
        if (m.length < 20) hasOlder = false;
      } else {
        hasOlder = m.length == 20;
      }
      final byId = <String, Message>{
        for (final message in messages) message.id: message,
      };
      final previousIds = byId.keys.toSet();
      for (final message in m) {
        byId.putIfAbsent(message.id, () => message);
      }
      messages = byId.values.toList()
        ..sort(
          (a, b) =>
              (int.tryParse(a.id) ?? 0).compareTo(int.tryParse(b.id) ?? 0),
        );
      await widget.api.saveMessages(widget.channel, messages);
      serverLoaded = true;
      if (older) {
        // Loading history leaves the current read position unchanged.
      } else if (wasAtBottom) {
        _updateReadState();
      } else if (m.any((message) => !previousIds.contains(message.id))) {
        showNewMessages = true;
      }
      error = null;
    } catch (e) {
      error = e is ApiException && e.kind == 'server'
          ? 'Сервис временно недоступен'
          : 'Нет сети: не удалось загрузить сообщения';
      if (!cacheLoaded && messages.isEmpty) error = 'Этот чат ещё не загружен';
    } finally {
      requestInProgress = false;
      if (mounted)
        setState(() {
          loading = false;
          loadingOlder = false;
        });
      if (mounted && !older && wasAtBottom && wasEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (scrollController.hasClients) {
            scrollController.jumpTo(scrollController.position.maxScrollExtent);
            _markCurrentAsRead();
          }
        });
      }
    }
  }

  int? get newestMessageId {
    final ids = messages.map((m) => int.tryParse(m.id)).whereType<int>();
    return ids.isEmpty ? null : ids.reduce((a, b) => a > b ? a : b);
  }

  void _updateReadState() {
    final newest = newestMessageId;
    if (newest == null) return;
    if (messages.isEmpty) return;
    if (!scrollController.hasClients) return;
    if (scrollController.position.extentAfter < 80) {
      readThroughId = newest;
      showNewMessages = false;
      widget.onRead(newest);
    } else {
      showNewMessages = true;
    }
  }

  void _markCurrentAsRead() {
    final newest = newestMessageId;
    if (newest == null) return;
    readThroughId = newest;
    showNewMessages = false;
    widget.onRead(newest);
    if (mounted) setState(() {});
  }

  void _onScroll() {
    if (!scrollController.hasClients) return;
    _wasAtBottom = scrollController.position.extentAfter < 80;
    widget.onBottomChanged(_wasAtBottom);
    if (_wasAtBottom) _markCurrentAsRead();
  }

  void _showNewest() {
    if (!scrollController.hasClients) return;
    scrollController.animateTo(
      scrollController.position.maxScrollExtent,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
    _markCurrentAsRead();
  }

  Future<void> send() async {
    if (input == null || sending || input!.text.trim().isEmpty) return;
    final text = input!.text.trim();
    await widget.onQueue(text);
    if (input!.text == text) {
      input!.clear();
      await widget.drafts.clear(user, widget.channel);
    }
  }

  Future<void> retry(Message message) async {
    final action = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Повторить отправку?'),
        content: const Text('Сообщение могло быть доставлено серверу.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, 'cancel'),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, 'edit'),
            child: const Text('Вернуть в редактор'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, 'retry'),
            child: const Text('Повторить'),
          ),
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
  Widget build(BuildContext c) => WillPopScope(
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
                        child: Text(
                          'Сохранено на устройстве: до 500 сообщений; изображения — до 20 МБ',
                          style: TextStyle(fontSize: 11),
                        ),
                      ),
                    if (error != null && messages.isNotEmpty)
                      MaterialBanner(
                        content: Text(
                          'Сохранённые данные. ${error!}',
                          style: TextStyle(
                            color: Theme.of(c).colorScheme.error,
                          ),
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
                        onPressed: loadingOlder || requestInProgress
                            ? null
                            : () {
                                setState(() => loadingOlder = true);
                                load(older: true);
                              },
                        child: Text(
                          loadingOlder ? 'Загрузка…' : 'Загрузить предыдущие',
                        ),
                      ),
                    if (showNewMessages || widget.unreadCount > 0)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: FilledButton.tonal(
                          onPressed: _showNewest,
                          child: const Text('Новые сообщения'),
                        ),
                      ),
                    Expanded(
                      child: RefreshIndicator(
                        onRefresh: load,
                        child: ListView(
                          controller: scrollController,
                          children: [
                            ...messages
                                .map(
                                  (m) => ListTile(
                                    key: ValueKey('msg-${m.id}'),
                                    onTap:
                                        pending[m.id] ==
                                            'Не удалось подтвердить отправку'
                                        ? () => retry(m)
                                        : null,
                                    title: m.text != null
                                        ? Text(m.text!)
                                        : m.image != null
                                        ? _ImageMessage(
                                            api: widget.api,
                                            image: m.image!,
                                          )
                                        : const SizedBox(),
                                    subtitle: Text(
                                      '${m.from}${pending[m.id] == null ? '' : ' · ${pending[m.id]}'}',
                                    ),
                                  ),
                                )
                                .toList(),
                            ...widget.outboxItems.map(
                              (item) => ListTile(
                                key: ValueKey('outbox-${item.id}'),
                                onTap:
                                    item.status ==
                                            'Не удалось подтвердить отправку' ||
                                        item.status == 'Ожидает входа'
                                    ? () {
                                        widget.onRetry(item.id);
                                      }
                                    : item.status == 'В очереди'
                                    ? () {
                                        _editQueued(item);
                                      }
                                    : null,
                                title: Text(item.text),
                                subtitle: Text('${user} · ${item.status}'),
                                leading: item.status == 'Отправляется'
                                    ? const SizedBox(
                                        width: 20,
                                        height: 20,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                        ),
                                      )
                                    : null,
                                trailing:
                                    item.status == 'В очереди' ||
                                        item.status ==
                                            'Не удалось подтвердить отправку' ||
                                        item.status == 'Ожидает входа'
                                    ? IconButton(
                                        icon: const Icon(Icons.delete_outline),
                                        onPressed: () {
                                          widget.onRemove(item.id);
                                        },
                                      )
                                    : null,
                              ),
                            ),
                          ],
                        ),
                      ),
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
    scrollController.removeListener(_onScroll);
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
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final cached = await widget.api.cache.readImage(widget.image);
    if (cached != null) {
      if (mounted) setState(() => bytes = cached);
      return;
    }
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
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => ImageScreen(api: widget.api, image: widget.image),
            ),
          ),
          child: Image.memory(bytes!, height: 100),
        );
}
