import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/weiyun_client.dart';
import '../api/weiyun_models.dart';
import '../core/web_cookies.dart';
import '../utils/app_logger.dart';

/// 腾讯微云登录态管理（Cookie 持久化 + 启动校验）。
class WeiyunState extends ChangeNotifier {
  static const _kCookie = 'weiyun_cookie';
  static const _kCookieBackup = 'weiyun_cookie_backup';
  static const _kUser = 'weiyun_user_json';

  static WeiyunState? _instance;
  static WeiyunState get I => _instance ??= WeiyunState._();

  final WeiyunClient client = WeiyunClient();
  final _secure = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  WeiyunUser? user;
  String? loginError;
  bool _ready = false;
  Timer? _refreshTimer;

  WeiyunState._();

  bool get isLoggedIn => user != null;

  String get username => user?.label ?? '腾讯微云';

  String get rootKey {
    final u = user;
    if (u == null) return '';
    return u.mainDirKey.isNotEmpty ? u.mainDirKey : u.rootDirKey;
  }

  String get rootParentKey => client.rootParentKey;

  /// 启动时恢复登录态：读 Cookie → 先用缓存展示 → 后台校验。
  Future<void> init() async {
    if (_ready) return;
    _ready = true;
    try {
      final cookie = await _loadCookie();
      if (cookie.isEmpty) return;
      client.setCookie(cookie);
      final cached = await _readCachedUser();
      if (cached != null) {
        user = cached;
        client.setRootKey(rootKey);
        notifyListeners();
      }
      _startRefresher();
      unawaited(refreshUser());
      AppLogger.I.i('weiyun', '恢复登录态 有Cookie=true');
    } catch (e) {
      AppLogger.I.e('weiyun', '恢复登录态失败: $e');
    }
  }

  /// 校验 Cookie 是否仍有效；登录态失效时自动登出。
  Future<void> refreshUser() async {
    if (!client.hasLogin) return;
    try {
      final info = await client.getUserInfo();
      user = info;
      loginError = null;
      client.setRootKey(rootKey);
      await _cacheUser(info);
      await _saveCookie();
      await ensureRoot();
      notifyListeners();
    } on WeiyunException catch (e) {
      AppLogger.I.w('weiyun', '校验登录态失败: $e');
      if (WeiyunClient.isAuthError(e)) {
        await logout();
      } else if (user == null) {
        loginError = e.message;
        notifyListeners();
      }
    } catch (e) {
      if (user == null) {
        loginError = e.toString();
        notifyListeners();
      }
    }
  }

  /// 确保根目录 key / 根目录父 key 已就绪（首次进入网盘页时调用）。
  Future<void> ensureRoot() async {
    if (user == null) {
      await refreshUser();
    }
    if (user == null) return;
    client.setRootKey(rootKey);
    if (client.rootParentKey.isNotEmpty) return;
    final key = rootKey;
    if (key.isEmpty) return;
    try {
      final path = await client.getDirPath(key);
      if (path.isNotEmpty) {
        client.setRootParentKey(path.last.pdirKey);
      }
    } catch (e) {
      AppLogger.I.w('weiyun', '获取根目录父 key 失败: $e');
    }
  }

  /// Cookie 登录：先验证再落盘。
  Future<String?> login(String cookie) async {
    final text = cookie.trim();
    if (text.isEmpty) return '请先粘贴 Cookie';
    client.setCookie(text);
    try {
      final info = await client.getUserInfo();
      user = info;
      loginError = null;
      client.setRootKey(rootKey);
      await _saveCookie();
      await _cacheUser(info);
      await ensureRoot();
      _startRefresher();
      notifyListeners();
      AppLogger.I.i('weiyun', '登录成功 uin=${info.uin}');
      return null;
    } catch (e) {
      client.setCookie('');
      final msg = e is WeiyunException ? e.message : e.toString();
      AppLogger.I.e('weiyun', '登录失败: $msg');
      return msg;
    }
  }

  Future<void> logout() async {
    client.clear();
    user = null;
    loginError = null;
    _refreshTimer?.cancel();
    _refreshTimer = null;
    await _clearCookie();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kUser);
    } catch (_) {}
    AppLogger.I.i('weiyun', '已退出登录');
    await WebCookies.clear();
    notifyListeners();
  }

  // ---------------- 会话保活 ----------------

  void _startRefresher() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(const Duration(hours: 6), (_) async {
      if (!client.hasLogin) return;
      try {
        await refreshUser();
        await _saveCookie();
        AppLogger.I.i('weiyun', '会话保活完成');
      } catch (_) {}
    });
  }

  // ---------------- 持久化 ----------------

  Future<String> _loadCookie() async {
    try {
      final v = await _secure.read(key: _kCookie);
      if (v != null && v.isNotEmpty) {
        AppLogger.I.i('weiyun', 'Cookie 来源=安全存储');
        return v;
      }
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getString(_kCookieBackup);
      if (v != null && v.isNotEmpty) {
        AppLogger.I.i('weiyun', 'Cookie 来源=本地备份');
        return v;
      }
    } catch (_) {}
    return '';
  }

  Future<void> _saveCookie() async {
    final c = client.cookie;
    if (c.isEmpty) return;
    try {
      await _secure.write(key: _kCookie, value: c);
    } catch (e) {
      AppLogger.I.w('weiyun', '安全存储写入失败（回退到普通存储）: $e');
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kCookieBackup, c);
    } catch (_) {}
  }

  Future<void> _clearCookie() async {
    try {
      await _secure.delete(key: _kCookie);
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kCookieBackup);
    } catch (_) {}
  }

  Future<void> _cacheUser(WeiyunUser info) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kUser, jsonEncode(info.toJson()));
    } catch (_) {}
  }

  Future<WeiyunUser?> _readCachedUser() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kUser);
      if (raw == null || raw.isEmpty) return null;
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      return WeiyunUser.fromJson(map.cast<String, dynamic>());
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    super.dispose();
  }
}
