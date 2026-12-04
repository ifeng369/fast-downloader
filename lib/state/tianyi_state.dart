import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/tianyi_client.dart';
import '../core/log/app_logger.dart';

class TianyiState extends ChangeNotifier {
  static final TianyiState I = TianyiState._();
  TianyiState._();

  static const _kCookie = 'tianyi_cookie';
  static const _kBrowserId = 'tianyi_browser_id';
  static const _kNickname = 'tianyi_nickname';

  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    mOptions: MacOsOptions(useDataProtectionKeyChain: false),
  );

  TianyiClient? _client;
  String _nickname = '';

  bool _ready = false;
  bool _validating = false;
  final Completer<void> _initCompleter = Completer<void>();

  bool get isLoggedIn => _client != null;
  bool get validating => _validating;
  String get username => _nickname.isNotEmpty ? _nickname : (_client?.accountLabel ?? '');

  TianyiClient get client {
    final c = _client;
    if (c == null) throw TianyiException('天翼云盘未登录，请先登录 Cookie');
    return c;
  }

  Future<void> init() async {
    if (_ready) return _initCompleter.future;
    _ready = true;
    try {
      String? cookie = await _secureStorage.read(key: _kCookie);
      String? browserId = await _secureStorage.read(key: _kBrowserId);
      String? nickname = await _secureStorage.read(key: _kNickname);
      if (cookie == null || cookie.isEmpty) {
        final prefs = await SharedPreferences.getInstance();
        cookie = prefs.getString(_kCookie);
        browserId = prefs.getString(_kBrowserId);
        nickname = prefs.getString(_kNickname);
      }
      if (cookie != null && cookie.isNotEmpty) {
        final cred = TianyiCredential(
          cookie: cookie,
          browserId: browserId ?? '',
          nickname: nickname ?? '',
        );
        final client = TianyiClient(credential: cred);
        try {
          await client.validate();
          _client = client;
          _nickname = nickname ?? client.accountLabel;
        } catch (e) {
          // keep credential but mark invalid by not setting client; user can re-login
          AppLogger.I.w('tianyi', '恢复登录态失败: $e');
        }
      }
    } catch (e) {
      AppLogger.I.e('tianyi', '恢复登录态失败: $e');
    }
    if (!_initCompleter.isCompleted) _initCompleter.complete();
    notifyListeners();
  }

  Future<void> login(String raw) async {
    final client = await TianyiClient.login(raw);
    _client = client;
    _nickname = client.accountLabel;
    await _persist(client.credential);
    notifyListeners();
  }

  Future<void> logout() async {
    _client = null;
    _nickname = '';
    await _secureStorage.delete(key: _kCookie);
    await _secureStorage.delete(key: _kBrowserId);
    await _secureStorage.delete(key: _kNickname);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kCookie);
    await prefs.remove(_kBrowserId);
    await prefs.remove(_kNickname);
    notifyListeners();
  }

  Future<void> _persist(TianyiCredential cred) async {
    await _secureStorage.write(key: _kCookie, value: cred.cookie);
    await _secureStorage.write(key: _kBrowserId, value: cred.browserId);
    await _secureStorage.write(key: _kNickname, value: cred.nickname);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kCookie, cred.cookie);
    await prefs.setString(_kBrowserId, cred.browserId);
    await prefs.setString(_kNickname, cred.nickname);
  }
}
