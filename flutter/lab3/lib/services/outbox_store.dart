import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

class OutboxItem {
  final String id;
  final String channel;
  final String text;
  String status;

  OutboxItem({
    required this.id,
    required this.channel,
    required this.text,
    this.status = 'В очереди',
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'channel': channel,
    'text': text,
    'status': status,
  };

  factory OutboxItem.fromJson(Map<String, dynamic> json) => OutboxItem(
    id: '${json['id']}',
    channel: '${json['channel']}',
    text: '${json['text'] ?? ''}',
    status: '${json['status'] ?? 'В очереди'}',
  );
}

class OutboxStore {
  Future<List<OutboxItem>> read(String user) async {
    final raw = (await SharedPreferences.getInstance()).getString(
      'outbox_$user',
    );
    if (raw == null) return [];
    return (jsonDecode(raw) as List)
        .map((e) => OutboxItem.fromJson(e))
        .toList();
  }

  Future<void> save(String user, List<OutboxItem> items) async =>
      (await SharedPreferences.getInstance()).setString(
        'outbox_$user',
        jsonEncode(items.map((e) => e.toJson()).toList()),
      );
}
