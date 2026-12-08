import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/gopeed/gopeed_boot.dart';
import '../utils/app_logger.dart';

/// BT tracker 自动更新：按镜像优先级拉取公共 tracker 列表并写入 Gopeed 配置。
class BtTrackerUpdater {
  static const _cacheKey = 'bt_trackers_cache';
  static const _timeKey = 'bt_trackers_updated_at';
  static const _updateInterval = Duration(hours: 24);

  /// 镜像优先级：jsDelivr -> ghproxy -> ifeng369 -> 源地址
  static const _urls = <String>[
    'https://cdn.jsdelivr.net/gh/ngosang/trackerslist@master/trackers_all.txt',
    'https://mirror.ghproxy.com/https://raw.githubusercontent.com/ngosang/trackerslist/master/trackers_all.txt',
    'https://gh.ifeng369.top/https://raw.githubusercontent.com/ngosang/trackerslist/master/trackers_all.txt',
    'https://raw.githubusercontent.com/ngosang/trackerslist/master/trackers_all.txt',
  ];

  static Future<void> refreshAndApply() async {
    try {
      final trackers = await _getTrackers();
      if (trackers.isEmpty) return;
      if (!GopeedEngine.started) return;
      await GopeedEngine.client.updateConfig(btTrackers: trackers);
      AppLogger.I.i('bt', '已应用 ${trackers.length} 条 tracker');
    } catch (e) {
      AppLogger.I.w('bt', '应用 tracker 失败: $e');
    }
  }

  static Future<List<String>> _getTrackers() async {
    final prefs = await SharedPreferences.getInstance();
    final cached = prefs.getStringList(_cacheKey) ?? <String>[];
    final lastMs = prefs.getInt(_timeKey) ?? 0;
    final stale = DateTime.now().millisecondsSinceEpoch - lastMs >
        _updateInterval.inMilliseconds;

    if (!stale && cached.isNotEmpty) {
      return cached;
    }

    final fetched = await _fetch();
    if (fetched != null && fetched.isNotEmpty) {
      await prefs.setStringList(_cacheKey, fetched);
      await prefs.setInt(_timeKey, DateTime.now().millisecondsSinceEpoch);
      return fetched;
    }
    return cached;
  }

  static Future<List<String>?> _fetch() async {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
    ));
    for (final url in _urls) {
      try {
        final resp = await dio.get<String>(url);
        if (resp.statusCode == 200 && resp.data != null) {
          final lines = resp.data!.split(RegExp(r'\r?\n'));
          final trackers = lines
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty && !e.startsWith('#'))
              .toSet()
              .toList();
          if (trackers.isNotEmpty) {
            AppLogger.I.i('bt', '从 $url 获取 ${trackers.length} 条 tracker');
            return trackers;
          }
        }
      } catch (e) {
        AppLogger.I.w('bt', '拉取 tracker 失败 $url: $e');
      }
    }
    return null;
  }
}
