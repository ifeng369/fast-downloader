import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/quark_client.dart';
import '../api/quark_models.dart';
import '../core/gopeed/gopeed_boot.dart';
import '../core/web_cookies.dart';
import '../utils/app_logger.dart';

class AppState extends ChangeNotifier {
  static const _sysChannel = WebCookies.channel;
  static const _kCookie = 'quark_cookie';
  static const _kCookieBackup = 'quark_cookie_backup';
  static const _kUserCache = 'quark_user_cache';
  static const _kDownloadDir = 'download_dir';
  static const _kConnections = 'connections';
  static const _kXunleiConnections = 'xunlei_connections';
  static const _kUcConnections = 'uc_connections';
  static const _kNetdisk123Connections = 'netdisk123_connections';

  static const _kC139Connections = 'c139_connections';
  static const _kAliyunConnections = 'aliyun_connections';
  static const _kAliyunConnMigrated = 'aliyun_conn_64_migrated';
  static const _kTianyiConnections = 'tianyi_connections';
  static const _kWeiyunConnections = 'weiyun_connections';
  static const _kMaxRunning = 'max_running';
  static const _kConnectionBudget = 'connection_budget';
  static const _kCloseAction = 'window_close_action';
  static const _kThemeMode = 'app_theme_mode';
  static const _kUploadParallelism = 'upload_parallelism';

  /// 应用外观模式：system（跟随系统）/ light / dark
  String themeMode = 'system';

  static AppState? _instance;
  static AppState get I => _instance ??= AppState._();

  AppState._();

  final QuarkClient quark = QuarkClient();
  final _secure = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  QuarkUserInfo? user;
  String? loginError;
  bool loading = false;

  String downloadDir = '';

  /// 夸克网盘单任务最大线程数（默认 512）
  int connections = 512;

  /// 迅雷云盘单任务最大线程数（默认 64，迅雷直链单连接限速档位更高，64 线程足够拉满）
  int xunleiConnections = 64;

  /// UC 网盘单任务最大线程数（默认 64；登录态单连接约 500KB/s，游客约 100KB/s）
  int ucConnections = 64;

  /// 123 网盘单任务最大线程数（默认 128，直链为临时 CDN 链接，多线程拉满）
  int netdisk123Connections = 128;

  /// 移动云盘每个文件下载线程数
  int c139Connections = 32;

  /// 阿里云盘每个文件下载线程数
  int aliyunConnections = 64;

  /// 天翼云盘每个文件下载线程数
  int tianyiConnections = 8;

  /// 腾讯微云每个文件下载线程数
  int weiyunConnections = 8;

  /// 全局同时运行的任务数上限（Gopeed maxRunning），超出的任务排队等待
  int maxRunning = 4;

  /// 全局活动连接预算：所有任务的总连接数不超过该值。
  /// 单任务时可拿到接近全部预算保证速度，批量任务自动分摊避免打爆网络中断。
  int connectionBudget = 256;

  /// Windows 关闭窗口行为：ask_once（首次询问后记住）/ minimize / exit / ask
  String closeAction = 'ask_once';

  /// 同时上传任务数（默认 1：一次一个文件，减少接口限流与内存占用）
  int uploadParallelism = 1;

  Timer? _sessionTimer;

  bool get isLoggedIn => user != null;

  Future<void> init() async {
    await _loadSettings();
    final cookie = await _loadCookie();
    if (cookie == null || cookie.isEmpty) return;
    quark.setCookie(cookie);
    _startSessionRefresher();
    user = await _readCachedUser();
    await refreshUser();
  }

  /// 读取持久化 cookie：优先安全存储，读取失败时回退到普通存储
  Future<String?> _loadCookie() async {
    try {
      final cookie = await _secure.read(key: _kCookie);
      if (cookie != null && cookie.isNotEmpty) return cookie;
    } catch (_) {
      // 部分设备 Keystore 异常导致安全存储不可读，走兜底存储
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_kCookieBackup);
    } catch (_) {
      return null;
    }
  }

  /// 双写持久化：安全存储 + 普通存储兜底
  Future<void> _saveCookie() async {
    final cookie = quark.cookie;
    if (cookie.isEmpty) return;
    try {
      await _secure.write(key: _kCookie, value: cookie);
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kCookieBackup, cookie);
    } catch (_) {}
  }

  Future<void> _clearCookie() async {
    try {
      await _secure.delete(key: _kCookie);
    } catch (_) {}
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kCookieBackup);
      await prefs.remove(_kUserCache);
    } catch (_) {}
  }

  Future<void> _cacheUser(QuarkUserInfo info) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _kUserCache,
        jsonEncode({
          'nickname': info.nickname,
          'avatar': info.avatar,
          'user_id': info.userId,
          'total_size': info.totalSize,
          'used_size': info.usedSize,
        }),
      );
    } catch (_) {}
  }

  Future<QuarkUserInfo?> _readCachedUser() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kUserCache);
      if (raw == null || raw.isEmpty) return null;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return QuarkUserInfo(
        nickname: map['nickname']?.toString() ?? '',
        avatar: map['avatar']?.toString() ?? '',
        userId: map['user_id']?.toString() ?? '',
        totalSize: map['total_size'] is num ? (map['total_size'] as num).toInt() : 0,
        usedSize: map['used_size'] is num ? (map['used_size'] as num).toInt() : 0,
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final savedDownloadDir = prefs.getString(_kDownloadDir)?.trim() ?? '';
    downloadDir = savedDownloadDir.isNotEmpty
        ? savedDownloadDir
        : await _platformDefaultDownloadDir();
    connections = prefs.getInt(_kConnections) ?? 512;
    xunleiConnections = prefs.getInt(_kXunleiConnections) ?? 64;
    ucConnections = prefs.getInt(_kUcConnections) ?? 64;
    netdisk123Connections = prefs.getInt(_kNetdisk123Connections) ?? 128;
    c139Connections = prefs.getInt(_kC139Connections) ?? 32;
    aliyunConnections = prefs.getInt(_kAliyunConnections) ?? 64;
    // 老版本默认 8 线程；被阿里云限速的文件单连接只有 ~28KB/s，
    // 升级后一次性把旧默认值提到 64，用户之后手动选择的值不再覆盖。
    if (!(prefs.getBool(_kAliyunConnMigrated) ?? false)) {
      if (aliyunConnections <= 8) aliyunConnections = 64;
      await prefs.setInt(_kAliyunConnections, aliyunConnections);
      await prefs.setBool(_kAliyunConnMigrated, true);
    }
    tianyiConnections = prefs.getInt(_kTianyiConnections) ?? 8;
    weiyunConnections = prefs.getInt(_kWeiyunConnections) ?? 8;
    maxRunning = prefs.getInt(_kMaxRunning) ?? 4;
    connectionBudget = prefs.getInt(_kConnectionBudget) ?? 256;
    closeAction = prefs.getString(_kCloseAction) ?? 'ask_once';
    themeMode = prefs.getString(_kThemeMode) ?? 'system';
    uploadParallelism = prefs.getInt(_kUploadParallelism) ?? 1;
    notifyListeners();
  }

  Future<void> refreshUser() async {
    loading = true;
    notifyListeners();
    try {
      user = await quark.getUserInfo();
      loginError = null;
      await _cacheUser(user!);
      await _saveCookie();
    } catch (e) {
      // 网络等临时错误不登出：保留已登录状态，避免每次启动都被迫重新登录
      if (user == null) loginError = e.toString();
    }
    loading = false;
    notifyListeners();
  }

  /// 登录：设置 cookie 并验证
  Future<String?> login(String cookie) async {
    try {
      quark.setCookie(cookie);
      final info = await quark.getUserInfo();
      user = info;
      loginError = null;
      _startSessionRefresher();
      await _saveCookie();
      await _cacheUser(info);
      notifyListeners();
      return null;
    } catch (e) {
      quark.setCookie('');
      return e.toString();
    }
  }

  Future<void> logout() async {
    quark.setCookie('');
    user = null;
    await _clearCookie();
    await WebCookies.clear();
    notifyListeners();
  }

  Future<void> setDownloadDir(String dir) async {
    if (!kIsWeb && Platform.isIOS) return;
    downloadDir = dir;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kDownloadDir, dir);
    notifyListeners();
  }

  Future<void> setConnections(int n) async {
    connections = n;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kConnections, n);
    notifyListeners();
  }

  Future<void> setXunleiConnections(int n) async {
    xunleiConnections = n;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kXunleiConnections, n);
    notifyListeners();
  }

  Future<void> setUcConnections(int n) async {
    ucConnections = n;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kUcConnections, n);
    notifyListeners();
  }

  Future<void> setNetdisk123Connections(int n) async {
    netdisk123Connections = n;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kNetdisk123Connections, n);
    notifyListeners();
  }

  Future<void> setC139Connections(int n) async {
    c139Connections = n;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kC139Connections, n);
    notifyListeners();
  }

  Future<void> setAliyunConnections(int n) async {
    aliyunConnections = n;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kAliyunConnections, n);
    notifyListeners();
  }

  Future<void> setTianyiConnections(int n) async {
    tianyiConnections = n;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kTianyiConnections, n);
    notifyListeners();
  }

  Future<void> setWeiyunConnections(int n) async {
    weiyunConnections = n;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kWeiyunConnections, n);
    notifyListeners();
  }

  Future<void> setMaxRunning(int n) async {
    maxRunning = n;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kMaxRunning, n);
    await _applyEngineConfig(maxRunning: n);
    notifyListeners();
  }

  Future<void> setConnectionBudget(int n) async {
    connectionBudget = n;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kConnectionBudget, n);
    await _applyEngineConfig(connections: n);
    notifyListeners();
  }

  /// 设置 Windows 关闭窗口行为（与 WindowCloseHandler 共用同一个 key）
  Future<void> setCloseAction(String action) async {
    closeAction = action;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kCloseAction, action);
    notifyListeners();
  }

  /// 设置同时上传任务数（持久化；立即生效由 UploadManager 下一次 kick 读取）
  Future<void> setUploadParallelism(int n) async {
    uploadParallelism = n;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kUploadParallelism, n);
    notifyListeners();
  }

  /// 设置应用外观模式：system / light / dark（持久化并通知全局重建）
  Future<void> setThemeMode(String mode) async {
    themeMode = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kThemeMode, mode);
    notifyListeners();
  }

  /// 把并发配置同步到 Gopeed 引擎（引擎未启动时忽略，启动时由 app.dart 应用）
  Future<void> _applyEngineConfig({int? maxRunning, int? connections}) async {
    try {
      if (!GopeedEngine.started) return;
      await GopeedEngine.client.updateConfig(
        maxRunning: maxRunning,
        connections: connections,
      );
    } catch (_) {
      // 引擎暂不可用时不阻塞设置
    }
  }

  /// 根据批量任务数计算每个任务应分配的实际连接数：
  /// 预算按「同时运行的任务数」均摊（受 maxRunning 限制），
  /// 保证总活跃连接数 ≤ budget（避免收包软中断打爆核心）。
  /// 单任务时拿满预算保证速度，批量时自动收敛避免连接风暴。
  /// [maxPerTask] 为该网盘的单任务线程上限（夸克默认 512，迅雷默认 64）。
  int effectiveConnections(int batchTotal, {int? maxPerTask}) {
    final cap = maxPerTask ?? connections;
    final total = batchTotal <= 0 ? 1 : batchTotal;
    final concurrent = total < maxRunning ? total : maxRunning;
    final share = (connectionBudget / concurrent).ceil();
    return share.clamp(1, cap);
  }

  /// 每 100 分钟刷新一次会话并持久化最新 cookie
  void _startSessionRefresher() {
    _sessionTimer?.cancel();
    _sessionTimer = Timer.periodic(const Duration(minutes: 100), (_) async {
      await quark.refreshSession();
      await _saveCookie();
    });
  }

  /// 当前可用的下载目录（无存储权限时回退到应用专属目录）。
  /// 返回前确保目录已经创建，所有下载入口都通过这里取得最终路径。
  /// 默认下载目录名（旧版本目录名为 Quarklite，启动时自动改名迁移）
  static const _defaultDirName = 'fast-download';
  static const _legacyDirName = 'Quarklite';

  Future<String> effectiveDownloadDir() async {
    if (kIsWeb) return downloadDir;

    if (Platform.isWindows) {
      final dir = downloadDir.isNotEmpty
          ? downloadDir
          : await _platformDefaultDownloadDir();
      return _ensureDirectory(dir);
    }

    if (Platform.isIOS) {
      final docs = await getApplicationDocumentsDirectory();
      return _ensureDirectory(await _migrateAndJoin(docs.path));
    }

    if (Platform.isAndroid) {
      if (await canWriteDownload()) {
        final dir = downloadDir.isNotEmpty
            ? downloadDir
            : await _migrateAndJoin('/storage/emulated/0/Download');
        return _ensureDirectory(dir);
      }

      final ext = await getExternalStorageDirectory();
      final base = ext?.path ?? (await getApplicationDocumentsDirectory()).path;
      return _ensureDirectory(await _migrateAndJoin(base));
    }

    final dir = downloadDir.isNotEmpty
        ? downloadDir
        : await _platformDefaultDownloadDir();
    return _ensureDirectory(dir);
  }

  Future<String> _platformDefaultDownloadDir() async {
    if (!kIsWeb && Platform.isAndroid) {
      return _migrateAndJoin('/storage/emulated/0/Download');
    }

    if (!kIsWeb && Platform.isIOS) {
      final docs = await getApplicationDocumentsDirectory();
      return _migrateAndJoin(docs.path);
    }

    if (!kIsWeb && Platform.isWindows) {
      final downloads = await _getDownloadsDirectoryOrNull();
      if (downloads != null) return _migrateAndJoin(downloads.path);
      final docs = await getApplicationDocumentsDirectory();
      return _migrateAndJoin(_joinPath(docs.path, 'Downloads'));
    }

    final downloads = await _getDownloadsDirectoryOrNull();
    if (downloads != null) return _migrateAndJoin(downloads.path);
    final docs = await getApplicationDocumentsDirectory();
    return _migrateAndJoin(_joinPath(docs.path, 'Downloads'));
  }

  /// 拼出默认目录；若旧目录（Quarklite）存在且新目录（fast-download）不存在，
  /// 直接把旧目录改名过去，避免老用户的文件"消失"。
  Future<String> _migrateAndJoin(String base) async {
    final target = _joinPath(base, _defaultDirName);
    final legacy = _joinPath(base, _legacyDirName);
    try {
      if (!await Directory(target).exists() &&
          await Directory(legacy).exists()) {
        await Directory(legacy).rename(target);
        AppLogger.I.i('download', '默认下载目录已迁移: $legacy → $target');
      }
    } catch (e) {
      AppLogger.I.w('download', '默认下载目录迁移失败（继续用新目录）: $e');
    }
    return target;
  }

  Future<Directory?> _getDownloadsDirectoryOrNull() async {
    try {
      return await getDownloadsDirectory();
    } catch (_) {
      return null;
    }
  }

  Future<String> _ensureDirectory(String path) async {
    await Directory(path).create(recursive: true);
    return path;
  }

  String _joinPath(String parent, String child) {
    if (parent.endsWith(Platform.pathSeparator)) return '$parent$child';
    return '$parent${Platform.pathSeparator}$child';
  }

  Future<bool> canWriteDownload() async {
    if (!kIsWeb && (Platform.isWindows || Platform.isIOS)) return true;
    try {
      return await _sysChannel.invokeMethod<bool>('canWriteDownload') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openAllFilesAccess() async {
    if (!kIsWeb && (Platform.isWindows || Platform.isIOS)) return;
    try {
      await _sysChannel.invokeMethod('openAllFilesAccess');
    } catch (_) {}
  }

  /// Android：是否已加入电池优化白名单（非 Android 默认 true）。
  Future<bool> isIgnoringBatteryOptimizations() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    try {
      return await _sysChannel.invokeMethod<bool>('isIgnoringBatteryOptimizations') ?? true;
    } catch (_) {
      return true;
    }
  }

  /// Android：跳转系统电池优化授权页，引导加入白名单。
  Future<void> requestIgnoreBatteryOptimizations() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      await _sysChannel.invokeMethod('requestIgnoreBatteryOptimizations');
    } catch (_) {}
  }

  /// 用系统安装器安装 APK（仅 Android）。
  /// 返回 `started` / `needPermission`（已跳转「安装未知应用」授权页）/ 错误描述。
  Future<String?> installApk(String path) async {
    if (kIsWeb || !Platform.isAndroid) return '仅 Android 支持直接安装 APK';
    try {
      return await _sysChannel.invokeMethod<String>('installApk', {'path': path});
    } catch (e) {
      return '调用失败: $e';
    }
  }

  /// 读取应用内 WebView 在指定 URL 下的 Cookie 请求头（仅 Android，原生 CookieManager）
  Future<String?> webViewCookies(String url) async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      return await _sysChannel.invokeMethod<String>('getCookies', {'url': url});
    } catch (_) {
      return null;
    }
  }

  /// 取走系统「分享到 Quarklite」进来的文本（取走后原生侧清空）
  Future<String?> takeSharedText() async {
    if (kIsWeb || !Platform.isAndroid) return null;
    try {
      final t = await _sysChannel.invokeMethod<String>('takeSharedText');
      final text = (t ?? '').trim();
      return text.isEmpty ? null : text;
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    quark.dispose();
    _sessionTimer?.cancel();
    super.dispose();
  }
}
