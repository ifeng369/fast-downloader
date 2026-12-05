import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../../utils/format.dart';
import '../gopeed/gopeed_models.dart';

/// 下载通知：前台服务（后台保活 + 实时进度）+ Android 16 实时动态 + 完成/失败提醒。
/// 前台服务与实时动态为 Android 特性，Windows 仅使用完成/失败系统通知。
class DownloadNotifier {
  static const _liveChannel = MethodChannel('quarklite.com/live');
  static final FlutterLocalNotificationsPlugin _local =
      FlutterLocalNotificationsPlugin();
  static bool _init = false;
  static int _lastLiveTs = 0;
  static int _notifId = 1000;

  /// 前台服务通知 ID：必须与 MainActivity 里的 LIVE_NOTIF_ID 保持一致。
  /// 实时进度卡片用同一 ID 覆盖前台服务通知，通知栏只保留一条。
  static const int _serviceNotificationId = 210;
  static final Map<String, GopeedStatus> _prevStatus = {};
  static int _doneCount = 0;

  /// 实时动态（Live Updates）在当前设备上的可用性诊断
  static Map<String, dynamic>? liveUpdateStatus;

  static bool get _isAndroid => !kIsWeb && Platform.isAndroid;
  static bool get _isIOS => !kIsWeb && Platform.isIOS;

  static Future<void> init() async {
    if (_init) return;
    _init = true;

    if (_isAndroid) {
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'quarklite_service',
          channelName: 'fast-downloader 后台下载服务',
          channelImportance: NotificationChannelImportance.LOW,
          showWhen: true,
          priority: NotificationPriority.LOW,
        ),
        iosNotificationOptions: const IOSNotificationOptions(
          showNotification: true,
          playSound: false,
        ),
        foregroundTaskOptions: ForegroundTaskOptions(
          eventAction: ForegroundTaskEventAction.repeat(5000),
          autoRunOnBoot: false,
          allowWakeLock: true,
          allowWifiLock: true,
        ),
      );
    }

    await _local.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('ic_stat_notifications'),
        iOS: DarwinInitializationSettings(),
        windows: WindowsInitializationSettings(
          appName: 'fast-downloader',
          appUserModelId: 'com.quarklite.quarklite',
          guid: 'com.quarklite.quarklite',
        ),
      ),
    );
    await _local.getNotificationAppLaunchDetails();
    if (_isAndroid) {
      await _local
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.requestNotificationsPermission();
    } else if (_isIOS) {
      await _local
          .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    }
    if (_isAndroid) {
      _refreshLiveStatus();
    }
  }

  /// 查询实时动态在当前设备上的可用性（sdk/是否支持/权限/资格）
  static Future<void> _refreshLiveStatus() async {
    try {
      final r = await _liveChannel.invokeMethod('check');
      if (r is Map) {
        liveUpdateStatus = r.cast<String, dynamic>();
      }
    } catch (_) {
      // 旧版本无此接口，忽略
    }
  }

  /// 每次轮询任务列表后调用：更新前台服务通知 + 发送完成/失败提醒
  static Future<void> update(List<GopeedTask> tasks) async {
    if (!_init) return;
    try {
      await _updateProgress(tasks);
      _checkCompletions(tasks);
    } catch (_) {
      // 通知失败不影响下载
    }
  }

  static Future<void> _updateProgress(List<GopeedTask> tasks) async {
    final active = tasks.where((t) => t.status.isActive).toList();
    final now = DateTime.now().millisecondsSinceEpoch;
    final isRunning =
        _isAndroid ? await FlutterForegroundTask.isRunningService : false;

    if (active.isNotEmpty) {
      final total = active.fold<int>(0, (s, t) => s + t.size);
      final done = active.fold<int>(0, (s, t) => s + t.downloaded);
      final speed = active.fold<int>(0, (s, t) => s + t.speed);
      final pct =
          total > 0 ? ((done / total) * 100).clamp(0, 100).toStringAsFixed(0) : '0';
      final title = '下载中 ${active.length} 个任务  ·  $pct%';
      final text = '${formatSpeed(speed)}  ·  已下载 ${formatBytes(done)}';

      if (_isAndroid) {
        // 前台服务通知与进度卡片共用同一个通知 ID：
        // 只启动/更新服务本身，进度一律走实时动态通知，避免通知栏出现两条。
        if (!isRunning) {
          await FlutterForegroundTask.startService(
            serviceId: _serviceNotificationId,
            notificationTitle: title,
            notificationText: text,
          );
          // 等服务把前台通知贴上后再用进度卡片接管（同 ID 覆盖）
          Future<void>.delayed(const Duration(milliseconds: 400), () {
            _updateLive(title, text, done, total, total > 0 ? '$pct%' : '');
          });
          _lastLiveTs = now;
        } else if (now - _lastLiveTs >= 3000) {
          _lastLiveTs = now;
          _updateLive(title, text, done, total, total > 0 ? '$pct%' : '');
        }
      }
    } else {
      if (_isAndroid) {
        _cancelLive();
        if (isRunning) {
          FlutterForegroundTask.stopService();
        }
      }
    }
  }

  /// Android 16+ 实时动态（主屏 / 锁屏 / 状态栏常驻进度），低版本自动回退为普通常驻通知
  static void _updateLive(
      String title, String text, int done, int total, String chip) {
    _liveChannel
        .invokeMethod('show', {
          'title': title,
          'text': text,
          'done': done,
          'total': total,
          'chip': chip,
        })
        .catchError((_) {
          // 实时动态不可用时忽略
        });
  }

  static void _cancelLive() {
    _liveChannel.invokeMethod('cancel').catchError((_) {});
  }

  static void _checkCompletions(List<GopeedTask> tasks) {
    final activeIds = <String>{};
    for (final t in tasks) {
      activeIds.add(t.id);
      final prev = _prevStatus[t.id];
      if (prev != null &&
          prev != t.status &&
          (t.status == GopeedStatus.done || t.status == GopeedStatus.error)) {
        _doneCount++;
        _showCompletion(t, _doneCount);
      }
      _prevStatus[t.id] = t.status;
    }
    _prevStatus.removeWhere((id, _) => !activeIds.contains(id));
  }

  static Future<void> _showCompletion(GopeedTask t, int seq) async {
    if (_isIOS) return;
    final done = t.status == GopeedStatus.done;
    await _local.show(
      id: _notifId++,
      title: done ? '下载完成' : '下载失败',
      body: '${t.name}\n${done ? '已保存 ${formatBytes(t.size)}' : '任务出错，可删除后重试'}',
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'quarklite_downloads',
          '下载任务',
          channelDescription: '下载完成与失败提醒',
          importance: Importance.high,
          priority: Priority.high,
          category: done
              ? AndroidNotificationCategory.status
              : AndroidNotificationCategory.error,
        ),
        windows: const WindowsNotificationDetails(
          duration: WindowsNotificationDuration.long,
        ),
      ),
    );
  }
}
