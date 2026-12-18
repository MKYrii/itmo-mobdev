import 'package:shared_preferences/shared_preferences.dart';

class DraftStore {
  Future<String?> read(String user, String channel) async =>
      (await SharedPreferences.getInstance()).getString(
        'draft_${user}_$channel',
      );

  Future<void> write(String user, String channel, String text) async =>
      (await SharedPreferences.getInstance()).setString(
        'draft_${user}_$channel',
        text,
      );

  Future<void> clear(String user, String channel) async =>
      (await SharedPreferences.getInstance()).remove('draft_${user}_$channel');
}
