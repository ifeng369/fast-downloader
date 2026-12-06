import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../state/download_service.dart';
import '../widgets/miuix_common.dart';
import 'auto_updater.dart';

/// 平台对应的安装包（latest.json 里的 assets 条目）
class UpdateAsset {
  final String name;
  final Uri url;
  final String sha256;

  const UpdateAsset({required this.name, required this.url, this.sha256 = ''});
}

class AppUpdate {
  final String version;
  final Uri releaseUrl;
  final String notes;

  /// 当前平台可用的安装包；没有匹配到时为 null（只能打开下载页）
  final UpdateAsset? asset;

  const AppUpdate({
    required this.version,
    required this.releaseUrl,
    required this.notes,
    this.asset,
  });
}

/// 检查更新：读取 Release 附带的 `latest.json`（不依赖 GitHub API，避免匿名限流 403）。
///
/// **默认走 `https://gh.ifeng369.top/<原始链接>` 代理**（国内直连 GitHub 经常不通），
/// 代理失败再回退直连 `https://github.com/<repo>/releases/latest/download/latest.json`。
class UpdateChecker {
  UpdateChecker._();

  /// 版本号：优先由构建注入（CI 用 --dart-define=APP_VERSION=1.3.10），
  /// 本地直接运行时回退到下方默认值（需与 pubspec.yaml 的 version 保持一致）
  static const currentVersion = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: '1.3.94',
  );

  static const repo = 'ifeng369/fast-downloader';

  /// GitHub 加速代理前缀（下载/取清单时拼在原始 URL 前面）
  static const proxyPrefix = 'https://gh.ifeng369.top/';

  /// 代理地址：https://gh.ifeng369.top/<原始 URL>
  static Uri proxyUrl(Uri url) => Uri.parse('$proxyPrefix${url.toString()}');

  static final Uri _latestJsonUrl = Uri.parse(
    'https://github.com/$repo/releases/latest/download/latest.json',
  );

  /// 最近一次检查失败的原因（手动检查时展示，避免把失败伪装成“已是最新”）
  static String? lastError;

  static final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 20),
      headers: const {'User-Agent': 'fast-downloader-update-checker'},
    ),
  );

  static Future<AppUpdate?> check() async {
    lastError = null;
    // 默认走代理（国内直连 GitHub 经常不通），代理失败再回退直连；
    // 两者都是静态文件，不消耗 GitHub API 配额
    String? body;
    for (final url in [proxyUrl(_latestJsonUrl), _latestJsonUrl]) {
      body = await _fetchText(url);
      if (body != null) break;
    }
    if (body == null) {
      lastError ??= '无法连接 GitHub 或代理，请检查网络';
      return null;
    }
    // 中途某一路失败但另一路拿到了内容（如代理挂了回退直连），
    // 不能把 lastError 留着，否则「已是最新」会被误报成「检查失败」
    lastError = null;
    final info = parseLatestJson(body);
    if (info == null) {
      lastError = 'latest.json 内容不正确';
      return null;
    }
    if (!_isNewer(info.version, currentVersion)) return null;
    return info;
  }

  static Future<String?> _fetchText(Uri url) async {
    try {
      final resp = await _dio.get<dynamic>(
        url.toString(),
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (s) => s != null && s < 400,
        ),
      );
      final data = resp.data;
      return data is String ? data : jsonEncode(data);
    } on DioException catch (e) {
      lastError = '获取 latest.json 失败（${e.response?.statusCode ?? e.type.name}）';
      return null;
    } catch (e) {
      lastError = '获取 latest.json 失败: $e';
      return null;
    }
  }

  /// latest.json 结构：
  /// ```json
  /// {"version":"1.3.10","notes":"...","assets":[{"name":"...","url":"...","sha256":"..."}]}
  /// ```
  static AppUpdate? parseLatestJson(String body) {
    try {
      final data = jsonDecode(body);
      if (data is! Map) return null;
      final version = _normalize(
        (data['version'] ?? data['tag'] ?? '').toString(),
      );
      if (version == null) return null;
      final notes = (data['notes'] ?? data['body'] ?? '').toString().trim();
      return AppUpdate(
        version: version,
        releaseUrl: Uri.parse(
          'https://github.com/$repo/releases/tag/v$version',
        ),
        notes: notes,
        asset: pickAsset(data['assets']),
      );
    } catch (_) {
      return null;
    }
  }

  /// 从 assets 里挑出当前平台的安装包：
  /// - Windows：`*.zip`（优先名字带 windows）
  /// - Android：`*.apk`（优先 arm64-v8a）
  static UpdateAsset? pickAsset(dynamic assets) {
    final items = <UpdateAsset>[];
    if (assets is List) {
      for (final a in assets) {
        if (a is! Map) continue;
        final name = (a['name'] ?? '').toString();
        final url = Uri.tryParse(
          (a['url'] ?? a['browser_download_url'] ?? '').toString(),
        );
        if (name.isEmpty || url == null || !url.hasScheme) continue;
        items.add(
          UpdateAsset(
            name: name,
            url: url,
            sha256: (a['sha256'] ?? '').toString(),
          ),
        );
      }
    }
    if (items.isEmpty || kIsWeb) return null;
    String lower(UpdateAsset a) => a.name.toLowerCase();
    if (Platform.isAndroid) {
      final apks = items.where((a) => lower(a).endsWith('.apk')).toList();
      if (apks.isEmpty) return null;
      final arm64 = apks.where((a) => lower(a).contains('arm64')).toList();
      return arm64.isNotEmpty ? arm64.first : apks.first;
    }
    if (Platform.isWindows) {
      final zips = items.where((a) => lower(a).endsWith('.zip')).toList();
      if (zips.isEmpty) return null;
      final win = zips.where((a) => lower(a).contains('windows')).toList();
      return win.isNotEmpty ? win.first : zips.first;
    }
    return null;
  }

  static const _skippedVersionKey = 'update_skipped_version';
  static const _deferredVersionKey = 'update_deferred_version';
  static const _deferredUntilKey = 'update_deferred_until';
  static const _promptedVersionKey = 'update_prompted_version';

  /// 正在检查/弹窗中：防止连点导致重复请求与弹窗叠加
  static bool _inFlight = false;

  /// 检查更新是否进行中：入口菜单据此禁用（不弹 loading 浮层）
  static final ValueNotifier<bool> checking = ValueNotifier<bool>(false);

  static Future<void> checkAndPrompt(
    BuildContext context, {
    bool manual = false,
  }) async {
    if (_inFlight) return;
    _inFlight = true;
    checking.value = true;
    try {
      final update = await check();
      if (!context.mounted) return;
      if (update == null) {
        if (manual) {
          final err = lastError;
          MiuixToast.show(err == null ? '当前已是最新版本' : '检查更新失败：$err');
        }
        return;
      }
      // 已永久跳过，或在「稍后提醒」的延后期内：不再重复弹窗
      if (await _isSkipped(update.version) || await _isDeferred(update.version)) {
        if (manual) {
          MiuixToast.show('已延后此版本更新提醒');
        }
        return;
      }
      // 自动检查：同一版本已经弹过一次就不再打扰（手动检查仍可弹出）
      if (!manual && await _isPrompted(update.version)) return;
      // 该版本的更新包已在下载/等待安装：不再重复弹窗
      if (AutoUpdater.isPendingVersion(update.version)) {
        if (manual) {
          MiuixToast.show('${update.version} 的更新包正在下载或等待安装');
        }
        return;
      }
      await _savePrompted(update.version);
      final notes = update.notes.isEmpty ? '' : '\n\n${update.notes}';
      final asset = update.asset;
      final choice = await miuixChoiceDialog<String>(
        context,
        title: '发现新版本 ${update.version}',
        options: [
          if (asset != null) 'proxy',
          if (asset != null) 'direct',
          'open',
          'later',
          'skip',
        ],
        current: asset != null ? 'proxy' : 'open',
        labelOf: (value) => switch (value) {
          'proxy' => '代理下载（gh.ifeng369.top 加速）',
          'direct' => '直接下载（GitHub 直连）',
          'open' => '打开 GitHub 下载页',
          'skip' => '此次更新不再提醒',
          _ => '稍后提醒',
        },
        hint: '当前版本 $currentVersion$notes',
      );
      // 已有其他弹窗占用：本次不处理，避免把「稍后提醒」误写进去
      if (miuixChoiceDialogWasBusy) return;
      if (choice == null) {
        await _saveDeferred(update.version);
        return;
      }
      switch (choice) {
        case 'later':
          await _saveDeferred(update.version);
          return;
        case 'skip':
          await _saveSkipped(update.version);
          return;
        case 'open':
          await launchUrl(
            update.releaseUrl,
            mode: LaunchMode.externalApplication,
          );
          return;
        case 'direct':
        case 'proxy':
          final target = update.asset;
          if (target == null) return;
          final viaProxy = choice == 'proxy';
          // 文件名带版本号：避免与历史更新包重名被 Gopeed 改名，也便于精确匹配
          final fileName = _versionedFileName(target.name, update.version);
          var err = await DownloadService.addDirectUrl(
            url: (viaProxy ? proxyUrl(target.url) : target.url).toString(),
            fileName: fileName,
            cookie: '',
            referer: 'https://github.com/',
          );
          if (viaProxy && err != null) {
            // 代理不可用/不稳定：自动回退直连
            err = await DownloadService.addDirectUrl(
              url: target.url.toString(),
              fileName: fileName,
              cookie: '',
              referer: 'https://github.com/',
            );
            if (err == null) await _markPending(update, fileName);
            MiuixToast.show(err == null ? '代理不可用，已改用直连下载：$fileName' : err);
            return;
          }
          if (err == null) await _markPending(update, fileName);
          MiuixToast.show(err == null ? '已加入下载任务：$fileName' : err);
          return;
      }
    } finally {
      // 等弹窗关闭动画结束再释放，避免关闭瞬间被再次触发导致弹窗重复
      try {
        await MiuixOverlayPanel.lastClosed
            .timeout(const Duration(seconds: 30));
      } catch (_) {}
      _inFlight = false;
      checking.value = false;
    }
  }

  /// 给更新包文件名插入版本号：fast-downloader-windows-x64-1.3.31.zip
  static String _versionedFileName(String name, String version) {
    if (version.isEmpty || name.contains('-$version')) return name;
    final dot = name.lastIndexOf('.');
    if (dot <= 0) return '$name-$version';
    return '${name.substring(0, dot)}-$version${name.substring(dot)}';
  }

  /// 记录「更新包已加入下载队列」：下载完成后由 AutoUpdater 自动安装
  static Future<void> _markPending(AppUpdate update, String fileName) async {
    if (kIsWeb) return;
    if (!Platform.isAndroid && !Platform.isWindows) return;
    await AutoUpdater.markPending(
      version: update.version,
      fileName: fileName,
    );
  }

  static Future<bool> _isPrompted(String version) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_promptedVersionKey) == version;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _savePrompted(String version) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_promptedVersionKey, version);
    } catch (_) {}
  }

  static Future<bool> _isDeferred(String version) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final v = prefs.getString(_deferredVersionKey);
      final until = prefs.getInt(_deferredUntilKey) ?? 0;
      if (v != version) return false;
      return DateTime.now().millisecondsSinceEpoch < until;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _saveDeferred(String version) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_deferredVersionKey, version);
      await prefs.setInt(
        _deferredUntilKey,
        DateTime.now().add(const Duration(hours: 24)).millisecondsSinceEpoch,
      );
    } catch (_) {}
  }

  static Future<bool> _isSkipped(String version) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_skippedVersionKey) == version;
    } catch (_) {
      return false;
    }
  }

  static Future<void> _saveSkipped(String version) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_skippedVersionKey, version);
    } catch (_) {}
  }

  static String? _normalize(String raw) {
    final value = raw.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final match = RegExp(r'^(\d+)\.(\d+)\.(\d+)').firstMatch(value);
    return match == null ? null : '${match[1]}.${match[2]}.${match[3]}';
  }

  static bool _isNewer(String candidate, String current) {
    final a = candidate.split('.').map(int.parse).toList();
    final b = current.split('.').map(int.parse).toList();
    for (var i = 0; i < 3; i++) {
      if (a[i] != b[i]) return a[i] > b[i];
    }
    return false;
  }
}






