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
  Timer? _keepAlive;

  /// 保活间隔：天翼 Cookie 不主动续期会过期，6 小时探活一次。
  static const Duration _keepAliveInterval = Duration(hours: 6);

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
    if (_client.hasCredential) _startKeepAlive();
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
      _startKeepAlive();
      AppLogger.I.i('tianyi', '登录成功 $nickname');
      return null;
    } catch (e) {
      return '登录失败: $e';
    } finally {
      _validating = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    _keepAlive?.cancel();
    _keepAlive = null;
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

  @override
  void dispose() {
    _keepAlive?.cancel();
    _keepAlive = null;
    super.dispose();
  }

  // ---------------- 自动续期 ----------------

  void _startKeepAlive() {
    _keepAlive?.cancel();
    if (!_client.hasCredential) return;
    _keepAlive = Timer.periodic(_keepAliveInterval, (_) => _keepAliveTick());
  }

  /// 定时探活：访问一次文件列表触发服务端滑动续期，
  /// 同时合并响应里的 Set-Cookie；真正过期则登出并等待重新登录。
  Future<void> _keepAliveTick() async {
    if (!_client.hasCredential) {
      _keepAlive?.cancel();
      return;
    }
    try {
      await _client.listFiles(TianyiClient.rootId);
      try {
        final nick = await _client.getUserInfo();
        if (nick.isNotEmpty && nick != _nickname) {
          _nickname = nick;
          notifyListeners();
        }
      } catch (_) {}
      // 保活请求可能带回新的 Set-Cookie（已在 client 内合并），统一回写
      final cred = _client.credential;
      if (cred != null) {
        await _write(_kCredential, jsonEncode(cred.toJson()));
      }
      AppLogger.I.i('tianyi', '登录态保活成功');
    } catch (e) {
      if (TianyiClient.isAuthError(e)) {
        AppLogger.I.w('tianyi', '登录态已过期，自动登出: $e');
        await logout();
      } else {
        AppLogger.I.w('tianyi', '保活失败（网络/服务异常）: $e');
      }
    }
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
