import 'dart:convert';
import 'dart:typed_data';
import 'dart:collection';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/message.dart';

class CacheStore {
  static const maxMessages = 500;
  static const maxImageBytes = 20 * 1024 * 1024;

  Future<SharedPreferences> get _prefs => SharedPreferences.getInstance();

  Future<List<String>> readChannels() async =>
      (await _prefs).getStringList('cache_channels') ?? [];

  Future<void> saveChannels(List<String> channels) async =>
      (await _prefs).setStringList('cache_channels', channels);

  Future<List<Message>?> readMessages(String channel) async {
    final raw = (await _prefs).getString('cache_messages_$channel');
    if (raw == null) return null;
    return (jsonDecode(raw) as List)
        .map((e) => Message.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveMessages(String channel, List<Message> messages) async {
    final unique = <String, Message>{for (final m in messages) m.id: m};
    final values = unique.values.toList()
      ..sort(
        (a, b) => (int.tryParse(a.id) ?? 0).compareTo(int.tryParse(b.id) ?? 0),
      );
    final bounded = values.length > maxMessages
        ? values.sublist(values.length - maxMessages)
        : values;
    await (await _prefs).setString(
      'cache_messages_$channel',
      jsonEncode(bounded.map((m) => m.toJson()).toList()),
    );
  }

  Future<Uint8List?> readImage(String key) async {
    final value = (await _prefs).getString('cache_image_$key');
    return value == null ? null : base64Decode(value);
  }

  Future<void> saveImage(String key, Uint8List bytes) async {
    final prefs = await _prefs;
    final entries = SplayTreeMap<String, int>();
    for (final k in prefs.getKeys().where(
      (k) => k.startsWith('cache_image_'),
    )) {
      final data = prefs.getString(k);
      if (data != null) entries[k] = base64Decode(data).length;
    }
    var total = entries.values.fold<int>(0, (a, b) => a + b);
    final imageKey = 'cache_image_$key';
    if (entries.containsKey(imageKey)) total -= entries.remove(imageKey)!;
    for (final oldKey in List<String>.from(entries.keys)) {
      if (total + bytes.length <= maxImageBytes) break;
      total -= entries.remove(oldKey)!;
      await prefs.remove(oldKey);
    }
    if (total + bytes.length <= maxImageBytes)
      await prefs.setString(imageKey, base64Encode(bytes));
  }
}
