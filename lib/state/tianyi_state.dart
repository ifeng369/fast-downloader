import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/tianyi_client.dart';
import '../core/web_cookies.dart';
import '../utils/app_logger.dart';

class TianyiState extends ChangeNotifier {
  static const _kCredential = 'tianyi_credential';

  static TianyiState? _instance;
  static TianyiState get I => _instance ??= TianyiState._();

  TianyiClient _client = TianyiClient();
  final _secure = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  bool _ready = false;
  bool _validating = false;
  final Completer<void> _initCompleter = Completer<void>();
  String _nickname = '';

  TianyiState._();

  bool get isLoggedIn => _client.hasCredential;
  bool get validating => _validating;
  String get username => _nickname.isNotEmpty ? _nickname : '天翼云盘';
  TianyiClient get client => _client;

  Future<void> init() async {
    if (_ready) return _initCompleter.future;
    _ready = true;
    try {
      final raw = await _read(_kCredential);
      if (raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final cred = TianyiCredential.fromJson(decoded.cast<String, dynamic>());
          _client = TianyiClient(credential: cred);
          _nickname = cred.nickname;
          try {
            await _client.validate();
            // refresh nickname
            try {
              _nickname = await _client.getUserInfo();
            } catch (_) {}
          } catch (e) {
            // keep saved credential so user can retry; but mark as not logged in? keep client
            AppLogger.I.w('tianyi', '恢复登录态失败: $e');
          }
        }
      }
    } catch (e) {
      AppLogger.I.e('tianyi', '恢复登录态异常: $e');
    }
    if (!_initCompleter.isCompleted) _initCompleter.complete();
    notifyListeners();
  }

  /// 登录，返回 null 表示成功。
  Future<String?> login(String raw) async {
    if (raw.trim().isEmpty) return '请粘贴 Cookie';
    _validating = true;
    notifyListeners();
    try {
      final parsed = TianyiClient.parseCredential(raw);
      final client = TianyiClient(credential: parsed);
      final nickname = await client.getUserInfo();
      final cred = TianyiCredential(
        cookie: parsed.cookie,
        browserId: parsed.browserId,
        nickname: nickname,
      );
      client.updateCredential(cred);
      await client.listFiles(TianyiClient.rootId);
      _client = client;
      _nickname = nickname;
      await _write(_kCredential, jsonEncode(cred.toJson()));
      AppLogger.I.i('tianyi', '登录成功 $nickname');
      return null;
    } catch (e) {
      return '登录失败: $e';
    } finally {
      _validating = false;
      notifyListeners();
    }
  }

  /// 账号密码直接登录，返回 null 表示成功。
  Future<String?> loginPassword(String account, String password) async {
    if (account.trim().isEmpty || password.isEmpty) return '请输入账号和密码';
    _validating = true;
    notifyListeners();
    try {
      final client = TianyiClient();
      final cred = await client.signIn(account, password);
      _client = client;
      _nickname = cred.nickname;
      await _write(_kCredential, jsonEncode(cred.toJson()));
      AppLogger.I.i('tianyi', '账号密码登录成功 ${cred.nickname}');
      return null;
    } catch (e) {
      return '登录失败: $e';
    } finally {
      _validating = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    _client = TianyiClient();
    _nickname = '';
    try {
      await _secure.delete(key: _kCredential);
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kCredential);
    } catch (_) {}
    await WebCookies.clear();
    AppLogger.I.i('tianyi', '已退出登录');
    notifyListeners();
  }

  Future<String> _read(String key) async {
    try {
      final v = await _secure.read(key: key);
      if (v != null && v.isNotEmpty) return v;
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(key) ?? '';
    } catch (_) {}
    return '';
  }

  Future<void> _write(String key, String value) async {
    try {
      await _secure.write(key: key, value: value);
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    } catch (_) {}
  }
}
