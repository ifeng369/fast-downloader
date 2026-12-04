import '../../utils/types.dart';

/// Gopeed 的时间字段是 RFC3339 字符串，兼容数字时间戳。
int _toMillis(dynamic v) {
  if (v is num) return v.toInt();
  if (v is String) {
    final n = int.tryParse(v);
    if (n != null) return n;
    return DateTime.tryParse(v)?.millisecondsSinceEpoch ?? 0;
  }
  return 0;
}

enum GopeedStatus {
  ready,
  running,
  pause,
  wait,
  error,
  done;

  static GopeedStatus from(String? name) {
    switch (name) {
      case 'ready':
        return GopeedStatus.ready;
      case 'running':
        return GopeedStatus.running;
      case 'pause':
        return GopeedStatus.pause;
      case 'wait':
        return GopeedStatus.wait;
      case 'error':
        return GopeedStatus.error;
      case 'done':
        return GopeedStatus.done;
      default:
        return GopeedStatus.wait;
    }
  }

  String get label {
    switch (this) {
      case GopeedStatus.ready:
        return '等待中';
      case GopeedStatus.running:
        return '下载中';
      case GopeedStatus.pause:
        return '已暂停';
      case GopeedStatus.wait:
        return '排队中';
      case GopeedStatus.error:
        return '失败';
      case GopeedStatus.done:
        return '已完成';
    }
  }

  bool get isActive =>
      this == GopeedStatus.ready ||
      this == GopeedStatus.running ||
      this == GopeedStatus.wait;
}

class GopeedTask {
  final String id;
  final String name;
  final GopeedStatus status;
  final int size;
  final int downloaded;
  final int speed;
  final int createdAt;

  /// 任务最后一次状态更新时间；已完成任务即为下载完成时间。
  final int updatedAt;

  /// 下载文件的绝对路径（来自 Gopeed meta.opts.path + name；未知时为空）
  final String filePath;

  /// 原始下载地址（取自 Gopeed meta.req.url，用于判断来源站点）
  final String url;

  GopeedTask({
    required this.id,
    required this.name,
    required this.status,
    required this.size,
    required this.downloaded,
    required this.speed,
    required this.createdAt,
    this.updatedAt = 0,
    this.filePath = '',
    this.url = '',
  });

  double get progress =>
      size <= 0 ? 0 : (downloaded / size).clamp(0.0, 1.0);

  factory GopeedTask.fromJson(Map<String, dynamic> json) {
    final progress = json['progress'] as Map<String, dynamic>? ?? const {};
    final meta = json['meta'] as Map<String, dynamic>? ?? const {};
    final res = meta['res'] as Map<String, dynamic>? ?? const {};
    final opts = meta['opts'] as Map<String, dynamic>? ?? const {};
    final req = meta['req'] as Map<String, dynamic>? ?? const {};
    final dir = opts['path']?.toString() ?? '';
    final optName = opts['name']?.toString() ?? '';
    final filePath = dir.isEmpty
        ? ''
        : (optName.isEmpty ? dir : '$dir/$optName');
    return GopeedTask(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      status: GopeedStatus.from(json['status']?.toString()),
      size: toInt(res['size']),
      downloaded: toInt(progress['downloaded']),
      speed: toInt(progress['speed']),
      createdAt: _toMillis(json['createdAt']),
      updatedAt: _toMillis(json['updatedAt']),
      filePath: filePath,
      url: (req['url'] ?? '').toString(),
    );
  }
}
