import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/c139_client.dart';
import '../core/web_cookies.dart';
import '../utils/app_logger.dart';

/// 移动云盘（139）登录态。单账号 Cookie 持久化。
class C139State extends ChangeNotifier {
  static const _kCookie = 'c139_cookie';

  static C139State? _instance;
  static C139State get I => _instance ??= C139State._();

  final C139Client client = C139Client();
  final _secure = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  bool _ready = false;
  bool _validating = false;
  final Completer<void> _initCompleter = Completer<void>();
  Timer? _keepAlive;

  /// 保活间隔：139 Cookie 到期前每 6 小时探活并回写 Cookie。
  static const Duration _keepAliveInterval = Duration(hours: 6);

  C139State._();

  bool get isLoggedIn => client.hasLogin;
  bool get validating => _validating;
  String get username => client.accountLabel;

  Future<void> init() async {
    if (_ready) return _initCompleter.future;
    _ready = true;
    try {
      final cookie = await _read(_kCookie);
      if (cookie.isNotEmpty) {
        client.setCookie(cookie);
        final ok = await client.validate();
        if (!ok) {
          AppLogger.I.w('c139', '登录态已失效，保留 Cookie 等待重新登录');
        }
      }
    } catch (e) {
      AppLogger.I.e('c139', '恢复登录态失败: $e');
    }
    if (!_initCompleter.isCompleted) _initCompleter.complete();
    if (client.hasLogin) _startKeepAlive();
    notifyListeners();
  }

  /// 通过网页 Cookie 登录。返回 null 表示成功。
  Future<String?> login(String cookie) async {
    final value = cookie.trim();
    if (value.isEmpty) return '请粘贴 Cookie';
    client.setCookie(value);
    if (!client.hasLogin) {
      client.clear();
      return 'Cookie 中缺少 authorization，请登录 yun.139.com 后重新复制';
    }
    _validating = true;
    notifyListeners();
    try {
      final ok = await client.validate();
      if (!ok) {
        client.clear();
        return '登录态无效或已过期，请重新复制 Cookie';
      }
      await _write(_kCookie, value);
      _startKeepAlive();
      AppLogger.I.i('c139', '登录成功 ${client.accountLabel}');
      return null;
    } catch (e) {
      client.clear();
      return '登录失败: $e';
    } finally {
      _validating = false;
      notifyListeners();
    }
  }

  Future<void> logout() async {
    _keepAlive?.cancel();
    _keepAlive = null;
    client.clear();
    try {
      await _secure.delete(key: _kCookie);
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kCookie);
    } catch (_) {}
    await WebCookies.clear();
    AppLogger.I.i('c139', '已退出登录');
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
    if (!client.hasLogin) return;
    _keepAlive = Timer.periodic(_keepAliveInterval, (_) => _keepAliveTick());
  }

  /// 定时探活：列一次根目录触发服务端刷新 Cookie 并回写；
  /// 真正失效则登出，避免界面显示「已登录」但所有请求都失败。
  Future<void> _keepAliveTick() async {
    if (!client.hasLogin) {
      _keepAlive?.cancel();
      return;
    }
    try {
      await client.listFiles(C139Client.rootId);
      await _write(_kCookie, client.cookie);
      AppLogger.I.i('c139', '登录态保活成功');
    } catch (e) {
      if (C139Client.isAuthError(e)) {
        AppLogger.I.w('c139', '登录态已过期，自动登出: $e');
        await logout();
      } else {
        AppLogger.I.w('c139', '保活失败（网络/服务异常）: $e');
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
    } catch (_) {
      return '';
    }
  }

  Future<void> _write(String key, String value) async {
    try {
      await _secure.write(key: key, value: value);
    } catch (e) {
      AppLogger.I.w('c139', '写入安全存储失败: $e');
    }
  }
}
