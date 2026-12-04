import 'dart:async';

import 'package:flutter/widgets.dart';

import '../state/upload_manager.dart';

/// 上传完成后自动刷新当前网盘目录。
///
/// 页面只需在 [initState] 中调用 [attachUploadRefresh]，并实现
/// [shouldRefreshForUpload] 与 [refreshAfterUpload]。
mixin UploadRefreshMixin<T extends StatefulWidget> on State<T> {
  final Set<String> _seenUploadIds = <String>{};
  Timer? _uploadRefreshTimer;
  bool _attached = false;
  bool _refreshing = false;
  bool _refreshPending = false;

  void attachUploadRefresh() {
    if (_attached) return;
    _attached = true;
    // 页面打开前已经完成的任务不需要再次触发刷新。
    for (final task in UploadManager.I.tasks) {
      if (task.status == UploadStatus.done) {
        _seenUploadIds.add(task.id);
      }
    }
    UploadManager.I.addListener(_onUploadsChanged);
  }

  /// 该上传任务完成后，是否需要刷新当前页面。
  bool shouldRefreshForUpload(UploadTask task);

  /// 执行刷新，通常直接调用页面的 `_load()`。
  Future<void> refreshAfterUpload();

  void _onUploadsChanged() {
    if (!mounted) return;
    var matched = false;
    for (final task in UploadManager.I.tasks) {
      if (task.status != UploadStatus.done) continue;
      if (_seenUploadIds.add(task.id) && shouldRefreshForUpload(task)) {
        matched = true;
      }
    }
    if (!matched) return;
    // 合并同一批上传的完成通知，避免多个文件触发多次请求。
    _uploadRefreshTimer?.cancel();
    _uploadRefreshTimer =
        Timer(const Duration(milliseconds: 600), _runRefresh);
  }

  Future<void> _runRefresh() async {
    if (!mounted) return;
    if (_refreshing) {
      _refreshPending = true;
      return;
    }
    _refreshing = true;
    try {
      await refreshAfterUpload();
    } finally {
      _refreshing = false;
      if (_refreshPending && mounted) {
        _refreshPending = false;
        _uploadRefreshTimer?.cancel();
        _uploadRefreshTimer =
            Timer(const Duration(milliseconds: 600), _runRefresh);
      }
    }
  }

  @override
  void dispose() {
    if (_attached) {
      UploadManager.I.removeListener(_onUploadsChanged);
    }
    _uploadRefreshTimer?.cancel();
    super.dispose();
  }
}
