import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/tianyi_client.dart';

class TianyiState extends ChangeNotifier {
  TianyiState._();
  static final TianyiState I = TianyiState._();

  static const _kCookie = 'tianyi_cookie';
  static const _kBrowserId = 'tianyi_browser_id';
  static const _kNickname = 'tianyi_nickname';

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();
  TianyiClient? _client;
  String _nickname = '';
  Completer<void>? _initCompleter;
  bool _initialized = false;

  bool get isLoggedIn => _client != null;
  String get username => _nickname;
  TianyiClient get client {
    final c = _client;
    if (c == null) throw TianyiException('天翼云盘未登录，请先导入 Cookie');
    return c;
  }

  Future<void> init() {
    if (_initialized) return Future.value();
    return _initCompleter ??= _initInternal();
  }

  Future<void> _initInternal() async {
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
        final cred = TianyiCredential(cookie: cookie, browserId: browserId ?? '', nickname: nickname ?? '');
        final client = TianyiClient(credential: cred);
        try {
          await client.validate();
          _client = client;
          _nickname = nickname?.isNotEmpty == true ? nickname! : await client.getUserInfo();
          await _persist(cred.copyWith(nickname: _nickname));
        } catch (_) {
          // keep stored credential? no - require re-login only if clearly invalid; but keep client for now
          _client = client;
          _nickname = nickname ?? '';
        }
      }
      _initialized = true;
    } catch (e) {
      debugPrint('[TianyiState] init error: $e');
      _initialized = true;
    } finally {
      notifyListeners();
    }
  }

  Future<void> login(String raw) async {
    final client = TianyiClient();
    final cred = await client.login(raw);
    _client = client;
    _nickname = cred.nickname.isNotEmpty ? cred.nickname : '天翼云盘用户';
    await _persist(cred.copyWith(nickname: _nickname));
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

extension on TianyiCredential {
  TianyiCredential copyWith({String? nickname}) => TianyiCredential(
        cookie: cookie,
        browserId: browserId,
        nickname: nickname ?? this.nickname,
      );
}
