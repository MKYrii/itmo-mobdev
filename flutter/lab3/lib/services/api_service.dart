import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';

import '../models/message.dart';

class ApiException implements Exception {
  final String kind;

  const ApiException(this.kind);
}

class ApiService {
  static const baseUrl = 'https://faerytea.name';
  final FlutterSecureStorage storage;
  String? token;

  ApiService({FlutterSecureStorage? storage})
      : storage = storage ?? const FlutterSecureStorage();

  Future<void> restore() async {
    token = await storage.read(key: 'token');
  }

  Future<void> login(String name, String password) async {
    final url = Uri.parse('$baseUrl/login');
    final body = {"name": name, "pwd": password};
    _logRequest('POST', url, body: {'name': name, 'pwd': '<redacted>'});
    final r = await http.post(
      url,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(body),
    );
    _logResponse(r);
    if (r.statusCode == 401 || r.statusCode == 403)
      throw const ApiException('auth');
    if (r.statusCode >= 500) throw const ApiException('server');
    if (r.statusCode < 200 || r.statusCode >= 300)
      throw const ApiException('network');

    final rawToken = r.body.trim();
    if (rawToken.isEmpty) throw const ApiException('network');
    token =
    rawToken.startsWith('"') ? jsonDecode(rawToken) as String : rawToken;
    await storage.write(key: 'token', value: token);
    await storage.write(key: 'user', value: name);
  }

  Future<void> logout() async {
    if (token != null) {
      try {
        final url = Uri.parse('$baseUrl/logout');
        _logRequest('POST', url, headers: {'X-Auth-Token': '<redacted>'});
        final r = await http.post(
          url,
          headers: {'X-Auth-Token': token!},
        );
        _logResponse(r);
      } catch (_) {}
    }
    token = null;
    await storage.deleteAll();
  }

  Future<List<String>> channels() async {
    final r = await _get('/channels');
    return (jsonDecode(r.body) as List).cast<String>();
  }

  Future<List<Message>> messages(String channel, {int? before}) async {
    final query = <String, String>{'limit': '20', 'reverse': 'true'};
    if (before != null) query['lastKnownId'] = '$before';
    final uri = Uri.parse('$baseUrl/channel/${Uri.encodeComponent(channel)}')
        .replace(queryParameters: query);
    final r = await _getUri(uri);
    return (jsonDecode(r.body) as List)
        .map((e) => Message.fromJson(e))
        .toList();
  }

  Future<void> send(String channel, String text) async {
    final user = await storage.read(key: 'user');
    final url = Uri.parse('$baseUrl/messages');
    final body = {
      'from': user,
      'to': channel,
      'data': {'Text': {'text': text}},
    };
    _logRequest(
        'POST', url, headers: {'X-Auth-Token': '<redacted>'}, body: body);
    final r = await http.post(
      url,
      headers: {'Content-Type': 'application/json', 'X-Auth-Token': token!},
      body: jsonEncode(body),
    );
    _logResponse(r);
    if (r.statusCode == 401 || r.statusCode == 403) {
      throw const ApiException('auth');
    }
    if (r.statusCode >= 500) throw const ApiException('server');
    if (r.statusCode < 200 || r.statusCode >= 300)
      throw const ApiException('network');
  }

  Future<http.Response> _get(String path) async {
    return _getUri(Uri.parse('$baseUrl$path'));
  }

  Future<http.Response> _getUri(Uri url) async {
    _logRequest('GET', url, headers: {'X-Auth-Token': '<redacted>'});
    final r = await http.get(
      url,
      headers: {'X-Auth-Token': token!},
    );
    _logResponse(r);
    if (r.statusCode == 401 || r.statusCode == 403) {
      throw const ApiException('auth');
    }
    if (r.statusCode >= 500) throw const ApiException('server');
    if (r.statusCode < 200 || r.statusCode >= 300)
      throw const ApiException('network');
    return r;
  }

  void _logRequest(String method, Uri url,
      {Map<String, String>? headers, Object? body}) {
    debugPrint('[API] $method $url'
        '${headers == null ? '' : ' headers=${jsonEncode(headers)}'}'
        '${body == null ? '' : ' body=${jsonEncode(body)}'}');
  }

  void _logResponse(http.Response response) {
    debugPrint(
        '[API] response ${response.statusCode} ${response.request?.url}');
  }
}
