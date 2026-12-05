import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/aliyun_client.dart';
import '../core/web_cookies.dart';
import '../utils/app_logger.dart';

/// 阿里云盘登录态。单账号 token JSON 持久化。
class AliyunState extends ChangeNotifier {
  static const _kCredential = 'aliyun_credential';

  static AliyunState? _instance;
  static AliyunState get I => _instance ??= AliyunState._();

  final AliyunClient client = AliyunClient();
  final _secure = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  bool _ready = false;
  bool _validating = false;
  Timer? _keepAlive;
  final Completer<void> _initCompleter = Completer<void>();

  AliyunState._() {
    client.onCredentialChanged = (cred) {
      _write(_kCredential, jsonEncode(cred.toJson()));
    };
  }

  bool get isLoggedIn => client.hasLogin;
  bool get validating => _validating;
  String get username => client.accountLabel;

  Future<void> init() async {
    if (_ready) return _initCompleter.future;
    _ready = true;
    try {
      final raw = await _read(_kCredential);
      if (raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          client.setCredential(
              AliyunCredential.fromJson(decoded.cast<String, dynamic>()));
          final ok = await client.validate();
          if (!ok) {
            AppLogger.I.w('aliyun', '登录态已失效，保留凭证等待重新登录');
          }
        }
      }
    } catch (e) {
      AppLogger.I.e('aliyun', '恢复登录态失败: $e');
    }
    if (!_initCompleter.isCompleted) _initCompleter.complete();
    notifyListeners();
    _startKeepAlive();
  }

  /// 定期刷新 access_token，避免 refresh_token 长期不用而过期。
  void _startKeepAlive() {
    _keepAlive?.cancel();
    if (!client.hasLogin) return;
    _keepAlive = Timer.periodic(const Duration(minutes: 30), (_) {
      if (client.hasLogin) {
        unawaited(client.keepAlive());
      }
    });
  }

  /// 通过网页 token JSON 登录。返回 null 表示成功。
  Future<String?> login(String raw) async {
    if (raw.trim().isEmpty) return '请粘贴 token JSON 或 Access Token';
    _validating = true;
    notifyListeners();
    try {
      final err = await client.login(raw);
      if (err != null) return err;
      await _write(_kCredential, jsonEncode(client.credential.toJson()));
      _startKeepAlive();
      AppLogger.I.i('aliyun', '登录成功 ${client.accountLabel}');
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
    client.clear();
    try {
      await _secure.delete(key: _kCredential);
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kCredential);
    } catch (_) {}
    await WebCookies.clear();
    AppLogger.I.i('aliyun', '已退出登录');
    notifyListeners();
  }

  Future<void> refreshQuota() async {}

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
      AppLogger.I.w('aliyun', '写入安全存储失败: $e');
    }
  }
}
