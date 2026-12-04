import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../core/gopeed/gopeed_boot.dart';
import '../../core/gopeed/gopeed_models.dart';
import '../../core/update_checker.dart';
import '../../state/app_state.dart';
import '../../state/download_manager.dart';
import '../../state/download_service.dart';
import '../../theme/app_theme.dart';
import '../../utils/app_logger.dart';
import '../../utils/format.dart';
import '../../utils/link_utils.dart';
import '../../widgets/empty_view.dart';
import '../../widgets/file_icon.dart';
import '../../widgets/file_list_anim.dart';
import '../../widgets/miuix_common.dart';
import '../../widgets/page_title_sliver.dart';

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key});

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage>
    with AutomaticKeepAliveClientMixin {
  int _filter = 0;
  bool _selectMode = false;
  final Set<String> _selected = {};
  bool _busy = false;

  @override
  bool get wantKeepAlive => true;

  /// 桌面端（Windows/macOS/Linux）才支持「打开文件夹 / 打开文件」
  bool get _isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  List<GopeedTask> _applyFilter(List<GopeedTask> all) {
    return switch (_filter) {
      1 => all
          .where((t) =>
              t.status != GopeedStatus.done &&
              t.status != GopeedStatus.error)
          .toList(),
      2 => all.where((t) => t.status == GopeedStatus.done).toList(),
      3 => all.where((t) => t.status == GopeedStatus.error).toList(),
      _ => all,
    };
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ListenableBuilder(
      listenable: DownloadManager.I,
      builder: (context, _) {
        final dm = DownloadManager.I;
        final all = dm.tasks;
        final done = dm.countOf(GopeedStatus.done);
        final failed = dm.countOf(GopeedStatus.error);
        final active = all.length - done - failed;

        final filtered = _applyFilter(all);
        final colors = MiuixTheme.of(context).colors;

        return SafeArea(
          top: true,
          child: MiuixContentColor(
            color: colors.onSurfaceContainer,
            child: CustomScrollView(
              slivers: <Widget>[
                PageTitleSliver(
                  title: MiuixText(_selectMode ? '批量操作' : '下载管理',
                      color: colors.onSurfaceContainer,
                      fontSize: 30,
                      fontWeight: FontWeight.w400),
                  trailing: <Widget>[
                    if (!_selectMode) ...<Widget>[
                      const SizedBox(width: 4),
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () async {
                          final dm = DownloadManager.I;
                          await dm.pauseAllActive();
                          _toast('已全部暂停');
                        },
                        child: const Text('全部暂停'),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => _clearCompleted(),
                        child: const Text('清除已完成'),
                      ),
                    ] else ...<Widget>[
                      const SizedBox(width: 4),
                      TextButton(
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 32),
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        onPressed: () => setState(() {
                          final allIds = filtered.map((t) => t.id).toSet();
                          if (_selected.length == allIds.length &&
                              allIds.isNotEmpty) {
                            _selected.clear();
                          } else {
                            _selected
                              ..clear()
                              ..addAll(allIds);
                          }
                        }),
                        child: Text(_isAllSelected(filtered) ? '全不选' : '全选'),
                      ),
                      IconButton(
                        onPressed: _exitSelectMode,
                        icon: const Icon(Icons.close_rounded),
                        iconSize: 20,
                        visualDensity: VisualDensity.compact,
                        constraints:
                            const BoxConstraints.tightFor(width: 32, height: 32),
                        padding: EdgeInsets.zero,
                      ),
                    ],
                    if (!_selectMode && dm.hasEngineError)
                      IconButton(
                        onPressed: _retryEngine,
                        icon: const Icon(Icons.error_outline,
                            color: AppColors.red),
                        iconSize: 20,
                        visualDensity: VisualDensity.compact,
                        constraints:
                            const BoxConstraints.tightFor(width: 32, height: 32),
                        padding: EdgeInsets.zero,
                      ),
                  ],
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                    child: Row(
                      children: [
                        _buildFilterChip(0, '全部', all.length),
                        const SizedBox(width: 8),
                        _buildFilterChip(1, '进行中', active),
                        const SizedBox(width: 8),
                        _buildFilterChip(2, '已完成', done),
                        const SizedBox(width: 8),
                        _buildFilterChip(3, '失败', failed),
                      ],
                    ),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 8)),
                if (all.isEmpty)
                  const SliverToBoxAdapter(
                    child: EmptyView(
                      icon: Icons.inventory_2_outlined,
                      text: '暂无任务',
                      subText: '去网盘或解析页添加下载任务吧',
                    ),
                  )
                else if (filtered.isEmpty)
                  const SliverToBoxAdapter(
                    child: EmptyView(
                      icon: Icons.inbox_outlined,
                      text: '没有符合条件的任务',
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverList.separated(
                      itemCount: filtered.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 10),
                      itemBuilder: (_, i) => StaggeredFileItem(
                        index: i,
                        child: _buildTaskCard(filtered[i]),
                      ),
                    ),
                  ),
                if (_selectMode)
                  SliverToBoxAdapter(child: _buildSelectBar(filtered)),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showActionsMenu(DownloadManager dm) {
    MiuixActionSheet.show<String>(
      context,
      title: '下载管理',
      actions: [
        (icon: Icons.pause_rounded, text: '全部暂停', value: 'pauseAll', color: null),
        (icon: Icons.cleaning_services_rounded, text: '清除已完成', value: 'clearDone', color: null),
      ],
    ).then((v) async {
      if (v == null || !mounted) return;
      switch (v) {
        case 'pauseAll':
          await dm.pauseAllActive();
          _toast('已全部暂停');
        case 'clearDone':
          final doneCount = dm.byStatus(GopeedStatus.done).length;
          if (doneCount == 0) {
            _toast('没有已完成的任务');
            break;
          }
          final r = await confirmMiuixCheck(
            context,
            title: '清除已完成',
            content: '将清除 $doneCount 个已完成任务；勾选后同时删除已下载的文件。',
            checkText: '同时删除已下载的文件',
            checkInitial: true,
            confirmText: '清除',
            danger: true,
          );
          if (!r.$1) break;
          await dm.clearDone(deleteFile: r.$2);
          _toast(r.$2 ? '已清除任务并删除文件' : '已清除已完成任务');
      }
    });
  }

  Future<void> _clearCompleted() async {
    final dm = DownloadManager.I;
    final doneCount = dm.byStatus(GopeedStatus.done).length;
    if (doneCount == 0) {
      _toast('没有已完成的任务');
      return;
    }
    final r = await confirmMiuixCheck(
      context,
      title: '清除已完成',
      content: '将清除 $doneCount 个已完成任务；勾选后同时删除已下载的文件。',
      checkText: '同时删除已下载的文件',
      checkInitial: true,
      confirmText: '清除',
      danger: true,
    );
    if (r.$1 != true || !mounted) return;
    await dm.clearDone(deleteFile: r.$2);
    _toast(r.$2 ? '已清除任务并删除文件' : '已清除已完成任务');
  }

  Widget _buildFilterChip(int index, String label, int count) {
    final selected = _filter == index;
    final colors = MiuixTheme.of(context).colors;
    return MiuixPressable(
      onPressed: () => setState(() => _filter = index),
      borderRadius: BorderRadius.circular(20),
      feedbackType: MiuixPressFeedbackType.sink,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? AppColors.accent : colors.surface,
          borderRadius: BorderRadius.circular(20),
        ),
        child: MiuixText(
          selected ? '$label $count' : label,
          fontSize: 13,
          color: selected ? Colors.white : colors.onSurfaceSecondary,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
    );
  }

  bool _isAllSelected(List<GopeedTask> list) {
    return list.isNotEmpty && list.every((t) => _selected.contains(t.id));
  }

  // ---------------- 多选 ----------------

  void _enterSelectMode(GopeedTask task) {
    setState(() {
      _selectMode = true;
      _selected.add(task.id);
    });
  }

  void _toggleSelect(GopeedTask task) {
    setState(() {
      if (!_selected.remove(task.id)) {
        _selected.add(task.id);
      }
    });
  }

  void _exitSelectMode() {
    setState(() {
      _selectMode = false;
      _selected.clear();
    });
  }

  List<GopeedTask> _selectedTasks() =>
      DownloadManager.I.tasks.where((t) => _selected.contains(t.id)).toList();

  void _afterBatch(String msg) {
    setState(() {
      _exitSelectMode();
      _busy = false;
    });
    _toast(msg);
  }

  Future<void> _batchPause() async {
    if (_selected.isEmpty) return;
    setState(() => _busy = true);
    try {
      final list = _selectedTasks()
          .where((t) => t.status.isActive)
          .toList();
      if (list.isEmpty) return;
      for (final t in list) {
        await DownloadManager.I.pauseTask(t);
      }
      _afterBatch('已暂停 ${list.length} 个任务');
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast('批量暂停失败: $e');
      }
    }
  }

  Future<void> _batchResume() async {
    if (_selected.isEmpty) return;
    setState(() => _busy = true);
    try {
      final list = _selectedTasks()
          .where((t) => t.status == GopeedStatus.pause)
          .toList();
      if (list.isEmpty) return;
      for (final t in list) {
        await DownloadManager.I.resumeTask(t);
      }
      _afterBatch('已恢复 ${list.length} 个任务');
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast('批量继续失败: $e');
      }
    }
  }

  Future<void> _batchDelete({bool deleteFile = false}) async {
    if (_selected.isEmpty) return;
    final count = _selected.length;
    final ok = await _confirmDeleteBatch(count, deleteFile: deleteFile);
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final list = _selectedTasks();
      for (final t in list) {
        await DownloadManager.I.removeTask(t, deleteFile: deleteFile);
      }
      _afterBatch('已删除 $count 个任务${deleteFile ? '及文件' : ''}');
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _toast('批量删除失败: $e');
      }
    }
  }

  Widget _buildSelectBar(List<GopeedTask> filtered) {
    final count = _selected.length;
    final hasPause = _selectedTasks().any((t) => t.status.isActive);
    final hasResume =
        _selectedTasks().any((t) => t.status == GopeedStatus.pause);
    final colors = MiuixTheme.of(context).colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border(top: BorderSide(color: colors.dividerLine, width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            MiuixText('已选 $count 项',
                fontSize: 14, color: colors.onSurfaceContainer),
            const Spacer(),
            MiuixIconButton(
              onPressed: _busy || !hasPause ? null : _batchPause,
              child: MiuixIcon(
                  icon: Icons.pause_rounded,
                  tint: hasPause && !_busy
                      ? AppColors.orange
                      : colors.onSurfaceSecondary,
                  size: 24),
            ),
            MiuixIconButton(
              onPressed: _busy || !hasResume ? null : _batchResume,
              child: MiuixIcon(
                  icon: Icons.play_arrow_rounded,
                  tint: hasResume && !_busy
                      ? colors.primary
                      : colors.onSurfaceSecondary,
                  size: 24),
            ),
            MiuixIconButton(
              onPressed: _busy || count == 0 ? null : () => _batchDelete(),
              child: MiuixIcon(
                  icon: Icons.delete_outline_rounded,
                  tint: _busy || count == 0
                      ? colors.onSurfaceSecondary
                      : AppColors.red,
                  size: 24),
            ),
            MiuixIconButton(
              onPressed: _busy || count == 0 ? null : () => _batchDelete(deleteFile: true),
              child: MiuixIcon(
                  icon: Icons.delete_forever_outlined,
                  tint: _busy || count == 0
                      ? colors.onSurfaceSecondary
                      : AppColors.red,
                  size: 24),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------- 列表项 ----------------

  Widget _buildTaskCard(GopeedTask task) {
    final done = task.status == GopeedStatus.done;
    final failed = task.status == GopeedStatus.error;
    final paused = task.status == GopeedStatus.pause;
    final selected = _selected.contains(task.id);
    final colors = MiuixTheme.of(context).colors;

    final card = MiuixCard(
      colors: appListCardColors(context),
      // 非多选态不挂 onPressed：否则卡片的 Tap 手势会在手势竞技场里先赢，
      // 外层 GestureDetector 的 onDoubleTap 永远收不到事件（表现为双击没反应）
      onPressed: _selectMode ? () => _toggleSelect(task) : null,
      onLongPress: _selectMode ? null : () => _enterSelectMode(task),
      child: Container(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                FileIcon(
                  isDir: false,
                  name: task.name,
                  size: 36,
                  showBackground: false,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MiuixText(
                        task.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        color: colors.onSurfaceContainer,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                      const SizedBox(height: 3),
                      MiuixText(
                        _subtitle(task),
                        color: colors.onSurfaceSecondary,
                        fontSize: 11,
                      ),
                    ],
                  ),
                ),
                _buildStatusBadge(task),
                if (_selectMode)
                  MiuixIcon(
                    icon: selected
                        ? Icons.check_circle_rounded
                        : Icons.radio_button_unchecked_rounded,
                    tint: selected ? colors.primary : colors.onSurfaceSecondary,
                    size: 22,
                  )
                else
                  MiuixIconButton(
                    onPressed: () => _showTaskMenu(task),
                    child: MiuixIcon(
                        icon: Icons.more_vert_rounded,
                        tint: colors.onSurfaceSecondary,
                        size: 18),
                  ),
              ],
            ),
            if (!done && !failed) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: MiuixLinearProgressIndicator(
                  progress: task.progress,
                  height: 5,
                  colors: MiuixProgressIndicatorColors(
                    foregroundColor: colors.primary,
                    disabledForegroundColor: colors.primary,
                    backgroundColor: colors.surfaceContainer,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  SizedBox(
                    width: 120,
                    child: MiuixText(
                      '${formatBytes(task.downloaded)}/${formatBytes(task.size)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      color: colors.onSurfaceSecondary,
                      fontSize: 11,
                    ),
                  ),
                  Expanded(
                    child: Center(
                      child: task.status == GopeedStatus.running
                          ? MiuixText(
                              formatEta(
                                task.size - task.downloaded,
                                task.speed,
                              ),
                              color: colors.onSurfaceSecondary,
                              fontSize: 11,
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                  SizedBox(
                    width: 70,
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: task.status == GopeedStatus.running
                          ? MiuixText(
                              formatSpeed(task.speed),
                              color: colors.primary,
                              fontSize: 11,
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );

    if (_selectMode || !_isDesktop) return card;
    // 桌面端双击已完成的任务 → 用系统默认程序打开文件
    return GestureDetector(
      onDoubleTap: () => _openFile(task),
      child: card,
    );
  }

  void _showTaskMenu(GopeedTask task) {
    final done = task.status == GopeedStatus.done;
    final failed = task.status == GopeedStatus.error;
    final paused = task.status == GopeedStatus.pause;
    final isApk = done && task.name.toLowerCase().endsWith('.apk');
    final actions = <({IconData icon, String text, String value, Color? color})>[
      if (!kIsWeb &&
          (Platform.isWindows || Platform.isMacOS || Platform.isLinux))
        (icon: Icons.folder_open_rounded, text: '打开文件夹', value: 'folder', color: null),
      if (isApk)
        (icon: Icons.android_rounded, text: '安装 APK', value: 'install', color: null),
      if (isGithubUrl(task.url))
        (icon: Icons.cloud_download_rounded, text: '代理下载', value: 'proxy', color: null),
      if (!done && !failed && !paused)
        (icon: Icons.pause_rounded, text: '暂停', value: 'pause', color: null),
      if (paused)
        (icon: Icons.play_arrow_rounded, text: '继续下载', value: 'resume', color: null),
      (icon: Icons.delete_outline_rounded, text: '删除任务', value: 'delete', color: AppColors.red),
      (icon: Icons.delete_forever_outlined, text: '删除任务和文件', value: 'deleteFile', color: AppColors.red),
    ];
    MiuixActionSheet.show<String>(context, title: task.name, actions: actions)
        .then((v) async {
      if (v == null) return;
      switch (v) {
        case 'folder':
          await _openFolder(task);
        case 'install':
          await _installApk(task);
        case 'proxy':
          await _proxyDownload(task);
        case 'pause':
          await DownloadManager.I.pauseTask(task);
        case 'resume':
          await DownloadManager.I.resumeTask(task);
        case 'delete':
          await _confirmDelete(task);
        case 'deleteFile':
          await _confirmDelete(task, deleteFile: true);
      }
    });
  }

  /// 任务文件的真实路径：任务记录路径优先，其次「下载目录 + 任务名」
  Future<String?> _resolveTaskFile(GopeedTask task) async {
    final path = task.filePath;
    if (path.isNotEmpty) {
      try {
        if (await File(path).exists()) return path;
      } catch (_) {}
    }
    if (task.name.isNotEmpty) {
      try {
        final dir = await AppState.I.effectiveDownloadDir();
        final guess = '$dir${Platform.pathSeparator}${task.name}';
        if (await File(guess).exists()) return guess;
      } catch (_) {}
    }
    return null;
  }

  /// 双击已完成的任务：交给系统默认程序打开文件（仅桌面端）
  Future<void> _openFile(GopeedTask task) async {
    if (kIsWeb || !_isDesktop || task.status != GopeedStatus.done) return;
    final filePath = await _resolveTaskFile(task);
    if (filePath == null) {
      _toast('文件不存在，可能已被移动或删除');
      return;
    }
    // 引擎在 Windows 上回传的是正斜杠路径，cmd/explorer 会解析失败，先统一
    final p = Platform.isWindows ? filePath.replaceAll('/', '\\') : filePath;
    AppLogger.I.i('download', '打开文件: $p');
    try {
      if (Platform.isWindows) {
        // 等价于在资源管理器里双击：start 会把文件交给 ShellExecute 的关联程序
        await Process.start('cmd.exe', ['/c', 'start', '', p]);
      } else if (Platform.isMacOS) {
        await Process.start('open', [p]);
      } else {
        await Process.start('xdg-open', [p]);
      }
    } catch (e) {
      _toast('打开文件失败: $e');
    }
  }

  /// 在系统文件管理器里直接打开任务所在目录（不选中文件）
  ///
  /// 之前用 `explorer.exe /select,<完整路径>` 选中文件，实测在部分机器上
  /// explorer 会忽略 `/select` 退回默认文件夹（表现为「打开了桌面」）。
  /// 现在只把目录交给 explorer，最稳。
  Future<void> _openFolder(GopeedTask task) async {
    final downloadDir = await AppState.I.effectiveDownloadDir();
    final filePath = await _resolveTaskFile(task);

    // 目录：优先文件所在目录，其次下载目录本身
    var dir = filePath != null ? File(filePath).parent.path : downloadDir;
    try {
      final d = Directory(dir);
      if (!await d.exists()) {
        if (await Directory(downloadDir).exists()) {
          dir = downloadDir;
        } else {
          await Directory(downloadDir).create(recursive: true);
          dir = downloadDir;
        }
      }
    } catch (_) {
      dir = downloadDir;
    }
    AppLogger.I.i('download',
        '打开文件夹: 文件=${filePath ?? "未找到"} 目录=$dir 下载目录=$downloadDir');
    try {
      if (Platform.isWindows) {
        // 统一反斜杠：引擎回传的路径是正斜杠，explorer 解析不了
        final d = dir.replaceAll('/', '\\');
        try {
          await Process.start('explorer.exe', [d]);
        } catch (_) {
          await Process.start('cmd.exe', ['/c', 'start', '', d]);
        }
      } else if (Platform.isMacOS) {
        await Process.start('open', filePath != null ? ['-R', filePath] : [dir]);
      } else if (Platform.isLinux) {
        await Process.start('xdg-open', [dir]);
      } else {
        _toast('当前平台不支持打开文件夹');
      }
    } catch (e) {
      _toast('打开文件夹失败: $e');
    }
  }

  /// 已完成的 APK 交给系统安装器；首次会跳转「安装未知应用」授权页
  Future<void> _installApk(GopeedTask task) async {
    if (kIsWeb || !Platform.isAndroid) {
      _toast('仅 Android 支持直接安装 APK');
      return;
    }
    final path = task.filePath;
    if (path.isEmpty) {
      _toast('找不到文件路径，请到下载目录手动安装');
      return;
    }
    final r = await AppState.I.installApk(path);
    switch (r) {
      case 'started':
        _toast('已交给系统安装器');
      case 'needPermission':
        _toast('请允许「安装未知应用」，返回后再次点击「安装 APK」');
      default:
        _toast('安装失败: ${r ?? '未知错误'}');
    }
  }

  /// 用 gh.ifeng369.top 代理重新添加该 GitHub 任务
  Future<void> _proxyDownload(GopeedTask task) async {
    if (task.url.isEmpty) {
      _toast('该任务没有可用的下载地址');
      return;
    }
    try {
      final proxy = UpdateChecker.proxyUrl(Uri.parse(task.url)).toString();
      await DownloadService.addDirectUrl(
        url: proxy,
        fileName: task.name,
        cookie: '',
        referer: 'https://github.com/',
      );
      DownloadManager.I.startPolling();
      _toast('已添加代理下载任务');
    } catch (e) {
      _toast('代理下载失败: $e');
    }
  }

  String _subtitle(GopeedTask task) {
    switch (task.status) {
      case GopeedStatus.done:
        return '${formatBytes(task.size)}  ·  已完成';
      case GopeedStatus.error:
        return '下载出错，可删除后重试';
      case GopeedStatus.running:
        return '${formatPercent(task.downloaded, task.size)}  ·  ${formatSpeed(task.speed)}';
      case GopeedStatus.pause:
        return '已暂停  ·  ${formatPercent(task.downloaded, task.size)}';
      default:
        return '排队中  ·  ${formatPercent(task.downloaded, task.size)}';
    }
  }

  Widget _buildStatusBadge(GopeedTask task) {
    final neutral = MiuixTheme.of(context).colors.onSurfaceSecondary;
    final (color, text) = switch (task.status) {
      GopeedStatus.done => (AppColors.green, '完成'),
      GopeedStatus.error => (AppColors.red, '失败'),
      GopeedStatus.pause => (AppColors.orange, '暂停'),
      GopeedStatus.running => (AppColors.accent, '下载中'),
      _ => (neutral, '排队'),
    };
    return MiuixStatusChip(text, color);
  }

  Future<void> _confirmDelete(GopeedTask task,
      {bool deleteFile = false}) async {
    final ok = await confirmMiuix(
      context,
      title: deleteFile ? '删除任务和文件' : '删除任务',
      content: deleteFile
          ? '将删除下载任务和已下载的文件，确定？'
          : '将删除「${task.name}」任务，确定？',
      confirmText: '删除',
      danger: true,
    );
    if (ok == true) {
      await DownloadManager.I.removeTask(task, deleteFile: deleteFile);
    }
  }

  Future<bool?> _confirmDeleteBatch(int count, {bool deleteFile = false}) {
    return confirmMiuix(
      context,
      title: deleteFile ? '删除任务和文件' : '删除任务',
      content: deleteFile
          ? '将删除选中的 $count 个下载任务及其已下载的文件，确定？'
          : '将删除选中的 $count 个下载任务，确定？',
      confirmText: '删除',
      danger: true,
    );
  }

  Future<void> _retryEngine() async {
    try {
      await GopeedEngine.start();
      DownloadManager.I.engineError = null;
      await DownloadManager.I.refresh();
      _toast('下载引擎已启动');
    } catch (e) {
      final detail = GopeedEngine.lastError ?? e.toString();
      if (!mounted) return;
      final isKilled = detail.contains('立即退出') || detail.contains('code=-1');
      await confirmMiuix(
        context,
        title: '下载引擎启动失败',
        content: isKilled
            ? '$detail\n\n引擎进程被系统直接终止，最常见原因是杀毒软件拦截未签名的引擎程序。请：\n'
                '1. 打开 Windows 安全中心 → 病毒和威胁防护 → 保护历史记录\n'
                '2. 找到被阻止的 gopeed.exe，选择「允许」\n'
                '3. 或将 fast-downloader 安装目录加入排除项后重新打开软件'
            : detail,
        confirmText: '知道了',
      );
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    MiuixToast.show(msg);
  }
}
