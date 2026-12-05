import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../api/aliyun_client.dart';
import '../../state/app_state.dart';
import '../../state/aliyun_state.dart';
import '../../state/download_manager.dart';
import '../../state/download_service.dart';
import '../../state/upload_manager.dart';
import '../../theme/app_theme.dart';
import '../../utils/app_logger.dart';
import '../../utils/format.dart';
import '../../utils/permission.dart';
import '../../utils/upload_picker.dart';
import '../../utils/upload_refresh_mixin.dart';
import '../../widgets/empty_view.dart';
import '../../widgets/file_icon.dart';
import '../../widgets/file_list_anim.dart';
import '../../widgets/miuix_common.dart';
import '../../widgets/netdisk_logo.dart';
import '../login/aliyun_login_page.dart';
import '../login/web_login_page.dart';
import 'move_target_page.dart';
import 'other_search_page.dart';
import 'drive_nav.dart';

/// 阿里云盘（139）文件浏览页。
class AliyunDrivePage extends StatefulWidget {
  final String? initialId;
  final String? initialName;

  const AliyunDrivePage({super.key, this.initialId, this.initialName});

  @override
  State<AliyunDrivePage> createState() => _AliyunDrivePageState();
}

class _AliyunDrivePageState extends State<AliyunDrivePage>
    with UploadRefreshMixin<AliyunDrivePage> {
  List<AliyunFile> _files = [];
  late String _parentId;
  late String _currentName;
  final List<(String, String)> _crumbs = [];
  bool _loading = false;
  String? _error;

  bool _selectMode = false;
  final Set<String> _selected = {};
  bool _downloading = false;
  bool _deleting = false;
  bool _deleteConfirming = false;
  bool _logoutConfirming = false;
  bool _managing = false;

  AliyunClient get _client => AliyunState.I.client;

  @override
  void initState() {
    super.initState();
    _parentId = widget.initialId ?? AliyunClient.rootId;
    _currentName = widget.initialName ?? '全部文件';
    _crumbs.add((AliyunClient.rootId, '全部文件'));
    if (_parentId != AliyunClient.rootId) {
      _crumbs.add((_parentId, _currentName));
    }
    attachUploadRefresh();
    _load();
  }

  @override
  bool shouldRefreshForUpload(UploadTask task) =>
      task.provider == UploadProvider.aliyun && task.targetId == _parentId;

  @override
  Future<void> refreshAfterUpload() => _load();

  void _openSearch() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => const OtherSearchPage(provider: NetdiskProvider.aliyun),
    ));
  }

  Future<void> _load() async {
    if (!AliyunState.I.isLoggedIn) {
      // 登录态已过期：自动打开网页登录并尝试从网页同步 token
      if (mounted) {
        final ok = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => const WebLoginPage(provider: WebLoginProvider.aliyun),
          ),
        );
        if (ok == true && mounted) {
          await AliyunState.I.init();
          await _load();
          return;
        }
      }
      if (!mounted) return;
      setState(() {
        _files = [];
        _error = '未登录';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final files = await _client.listFiles(_parentId);
      if (mounted) {
        setState(() {
          _files = files;
          _loading = false;
        });
      }
    } catch (e) {
      AppLogger.I.e('aliyun', '文件列表失败: $e');
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  void _enterDir(AliyunFile dir) {
    setState(() {
      _crumbs.add((dir.id, dir.name));
      _parentId = dir.id;
      _currentName = dir.name;
      _files = [];
      _loading = true;
    });
    _load();
  }

  void _toBreadcrumb(int index) {
    if (index >= _crumbs.length - 1) return;
    setState(() {
      _crumbs.removeRange(index + 1, _crumbs.length);
      _parentId = _crumbs.last.$1;
      _currentName = _crumbs.last.$2;
      _files = [];
      _error = null;
      _selectMode = false;
      _selected.clear();
    });
    _load();
  }

  // ---------------- 多选 ----------------

  void _enterSelectMode(AliyunFile file) {
    setState(() {
      _selectMode = true;
      _selected.add(file.id);
    });
  }

  void _toggleSelect(AliyunFile file) {
    setState(() {
      if (!_selected.remove(file.id)) {
        _selected.add(file.id);
      }
    });
  }

  void _exitSelectMode() {
    setState(() {
      _selectMode = false;
      _selected.clear();
    });
  }

  void _selectAllFiles() {
    final ids = _files.map((f) => f.id).toSet();
    setState(() {
      if (_selected.length == ids.length) {
        _selected.clear();
      } else {
        _selected
          ..clear()
          ..addAll(ids);
      }
    });
  }

  String? _validateName(String name) {
    if (name.isEmpty) return '名称不能为空';
    if (name.contains('/') || name.contains('\\')) return '名称不能包含 / 或 \\';
    return null;
  }

  Future<void> _renameFile(AliyunFile file) async {
    final newName = await miuixInputDialog(
      context,
      title: '重命名',
      hint: '输入新名称',
      initialText: file.name,
    );
    if (newName == null || !mounted) return;
    final trimmed = newName.trim();
    if (trimmed == file.name) return;
    final err = _validateName(trimmed);
    if (err != null) {
      _toast(err);
      return;
    }
    if (_managing) return;
    setState(() => _managing = true);
    try {
      await _client.renameFile(file.id, trimmed);
      _toast('已重命名');
      await _load();
    } catch (e) {
      AppLogger.I.e('aliyun', '重命名失败: $e');
      _toast('重命名失败: $e');
    } finally {
      if (mounted) setState(() => _managing = false);
    }
  }

  Future<void> _moveFiles(Set<String> ids) async {
    if (ids.isEmpty || _managing) return;
    setState(() => _managing = true);
    try {
      final toId = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => MoveTargetPage(
            root: const MoveFolder(AliyunClient.rootId, '全部文件'),
            movedIds: ids,
            loadFolders: (parent) async {
              final files = await _client.listFiles(parent.id);
              return files
                  .where((f) => f.isDir)
                  .map((f) => MoveFolder(f.id, f.name))
                  .toList();
            },
          ),
        ),
      );
      if (!mounted || toId == null) return;
      if (toId == _parentId) {
        _toast('目标目录与当前目录相同');
        return;
      }
      await _client.moveFiles(ids.toList(), toId);
      _toast('已移动 ${ids.length} 项');
      _exitSelectMode();
      await _load();
    } catch (e) {
      AppLogger.I.e('aliyun', '移动失败: $e');
      _toast('移动失败: $e');
    } finally {
      if (mounted) setState(() => _managing = false);
    }
  }

  Future<void> _deleteFiles(Set<String> ids) async {
    if (ids.isEmpty || _deleting || _deleteConfirming) return;
    final targets = ids.toList();
    final targetSet = targets.toSet();
    if (!targets.any((id) => _files.any((f) => f.id == id))) return;
    _deleteConfirming = true;
    if (mounted) setState(() {});
    try {
      final count = targets.length;
      final ok = await confirmMiuix(
        context,
        title: '删除文件',
        content: '将选中的 $count 项移入回收站，确定？',
        confirmText: '删除',
        danger: true,
      );
      if (ok != true || !mounted) return;
      setState(() => _deleting = true);
      var success = false;
      try {
        await _client.deleteFiles(targets);
        success = true;
      } catch (e) {
        AppLogger.I.e('aliyun', '删除失败: $e');
        _toast('删除失败: $e');
      }
      if (!mounted) return;
      _exitSelectMode();
      await _load();
      if (success && mounted) {
        setState(() {
          _files.removeWhere((f) => targetSet.contains(f.id));
        });
        _toast('已移入回收站 $count 个');
      }
    } finally {
      _deleteConfirming = false;
      if (mounted) setState(() => _deleting = false);
    }
  }


  // ---------------- 下载 ----------------

  Future<void> _batchDownload() async {
    if (_selected.isEmpty || _downloading) return;
    setState(() => _downloading = true);
    _toast('正在扫描文件夹…');
    try {
      final items = await _expandSelection(_selected);
      if (items.isEmpty) {
        _toast('没有可下载的文件');
        return;
      }
      final added = await _downloadFileList(items);
      _toast('已添加 $added 个下载任务');
      DownloadManager.I.startPolling();
      _exitSelectMode();
    } catch (e) {
      _toast('批量下载失败: $e');
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<void> _downloadFile(AliyunFile file) async {
    try {
      final url = await _client.getDownloadUrl(file);
      final app = AppState.I;
      final base = await app.effectiveDownloadDir();
      final err = await DownloadService.addDirectUrl(
        url: url,
        fileName: file.name,
        cookie: '',
        path: base,
        maxConnections: AppState.I.aliyunConnections,
        referer: AliyunClient.driveReferer,
        userAgent: AliyunClient.pcUa,
      );
      if (err != null) throw Exception(err);
      _toast('已加入下载队列');
      DownloadManager.I.startPolling();
    } catch (e) {
      AppLogger.I.e('aliyun', '下载失败 ${file.name}: $e');
      _toast('下载失败: $e');
    }
  }

  Future<List<(AliyunFile, String)>> _expandSelection(
      Set<String> selected) async {
    final result = <(AliyunFile, String)>[];
    for (final f in _files) {
      if (!selected.contains(f.id)) continue;
      if (f.isDir) {
        result.addAll(await _collectFiles(f.id, '${f.name}/'));
      } else {
        result.add((f, ''));
      }
    }
    return result;
  }

  Future<List<(AliyunFile, String)>> _collectFiles(
      String parentId, String relPath,
      {int depth = 0}) async {
    if (depth > 8) return [];
    final files = await _client.listFiles(parentId);
    final result = <(AliyunFile, String)>[];
    for (final f in files) {
      if (result.length >= 500) break;
      if (f.isDir) {
        result.addAll(await _collectFiles(
            f.id, '$relPath${f.name}/',
            depth: depth + 1));
      } else {
        result.add((f, relPath));
      }
    }
    return result;
  }

  Future<int> _downloadFileList(List<(AliyunFile, String)> items) async {
    final app = AppState.I;
    final base = await app.effectiveDownloadDir();
    var added = 0;
    const batchSize = 20;
    for (var i = 0; i < items.length; i += batchSize) {
      final end = (i + batchSize) > items.length ? items.length : (i + batchSize);
      final batch = items.sublist(i, end);
      for (final (f, rel) in batch) {
        try {
          final url = await _client.getDownloadUrl(f);
          final path = rel.isEmpty ? base : '$base/$rel';
          final err = await DownloadService.addDirectUrl(
            url: url,
            fileName: f.name,
            cookie: '',
            path: path,
            maxConnections: AppState.I.aliyunConnections,
            batchTotal: items.length,
            referer: AliyunClient.driveReferer,
            userAgent: AliyunClient.pcUa,
          );
          if (err == null) added++;
        } catch (e) {
          AppLogger.I.e('aliyun', '取直链失败 ${f.name}: $e');
        }
      }
    }
    return added;
  }

  // ---------------- 上传 ----------------

  Future<void> _showUploadMenu() async {
    final action = await MiuixActionSheet.show<String>(
      context,
      title: '上传到「$_currentName」',
      actions: [
        (
          icon: Icons.create_new_folder_rounded,
          text: '新建文件夹',
          value: 'newfolder',
          color: null
        ),
        (
          icon: Icons.upload_file_rounded,
          text: '上传文件',
          value: 'file',
          color: null
        ),
        (
          icon: Icons.drive_folder_upload_rounded,
          text: '上传文件夹',
          value: 'dir',
          color: null
        ),
      ],
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'newfolder':
        await _createFolder();
      case 'file':
        await _pickFiles();
      case 'dir':
        await _pickFolder();
    }
  }

  Future<void> _createFolder() async {
    final name = await miuixInputDialog(
      context,
      title: '新建文件夹',
      hint: '输入文件夹名称',
    );
    if (name == null || !mounted) return;
    final trimmed = name.trim();
    final err = _validateName(trimmed);
    if (err != null) {
      _toast(err);
      return;
    }
    try {
      await _client.createFolder(_parentId, trimmed);
      _toast('已创建文件夹');
      await _load();
    } catch (e) {
      _toast('创建失败: $e');
    }
  }

  Future<void> _pickFiles() async {
    try {
      final sources = await UploadPicker.pickFiles();
      if (!mounted || sources.isEmpty) return;
      UploadManager.I.addFiles(
        sources,
        _parentId,
        provider: UploadProvider.aliyun,
      );
      _toast('已加入 ${sources.length} 个上传任务，可在「上传」页查看');
    } catch (e) {
      _toast('选择文件失败: $e');
    }
  }

  Future<void> _pickFolder() async {
    final FolderPickResult result;
    try {
      result = await UploadPicker.pickFolder();
    } catch (e) {
      _toast('选择文件夹失败: $e');
      return;
    }
    if (!mounted) return;
    if (result.canceled) return;
    if (result.needPermission) {
      await ensureStoragePermission(context, purpose: '上传文件夹');
      if (mounted) _toast('授权完成后请重新选择文件夹');
      return;
    }
    if (result.error != null) {
      _toast(result.error!);
      return;
    }
    if (result.files.isEmpty && result.emptyDirs.isEmpty) {
      _toast('所选文件夹为空');
      return;
    }
    UploadManager.I.addFolderBatch(
      files: result.files,
      emptyDirs: result.emptyDirs,
      targetDirFid: _parentId,
      rootFolderName: result.rootName,
      provider: UploadProvider.aliyun,
    );
    _toast('已加入 ${result.files.length} 个上传任务，可在「上传」页查看');
  }

  // ---------------- UI ----------------

  bool _handleBack() {
    if (_selectMode) {
      _exitSelectMode();
      return true;
    }
    if (_crumbs.length <= 1) return false;
    final prev = _crumbs[_crumbs.length - 2];
    setState(() {
      _crumbs.removeLast();
      _parentId = prev.$1;
      _currentName = prev.$2;
      _error = null;
    });
    _load();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_handleBack()) return;
        Navigator.of(context).pop();
      },
      child: MiuixScaffold(
      topBar: MiuixTopAppBar(
        title: _selectMode ? '已选 ${_selected.length} 项' : '阿里云盘',
        navigationIcon: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            MiuixIconButton(
              onPressed: () {
                if (_handleBack()) return;
                Navigator.of(context).pop();
              },
              child: MiuixIcon(
                  icon: Icons.arrow_back_ios_new_rounded,
                  tint: colors.onSurfaceContainer,
                  size: 20),
            ),
            MiuixIconButton(
              onPressed: () => goToDriveHub(context),
              child: MiuixIcon(
                  icon: Icons.home_rounded,
                  tint: colors.onSurfaceContainer,
                  size: 20),
            ),
          ],
        ),
        actions: _selectMode
            ? [
                appCompactTextButton('全选', onPressed: _selectAllFiles),
                const SizedBox(width: 4),
                appCompactTextButton('取消', onPressed: _exitSelectMode),
              ]
            : [
                MiuixIconButton(
                  onPressed: _openSearch,
                  child: MiuixIcon(
                      icon: Icons.search_rounded, tint: colors.primary),
                ),
                MiuixIconButton(
                  onPressed: _showUploadMenu,
                  child: MiuixIcon(
                      icon: Icons.upload_rounded, tint: colors.primary),
                ),
                MiuixIconButton(
                  onPressed: _load,
                  child: MiuixIcon(
                      icon: Icons.refresh_rounded, tint: colors.primary),
                ),
                MiuixIconButton(
                  onPressed: _logoutConfirming ? null : _confirmLogout,
                  child: MiuixIcon(
                      icon: Icons.logout_rounded, tint: colors.primary),
                ),
              ],
      ),
      content: (padding) => Padding(
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_crumbs.length > 1) _buildBreadcrumb(colors),
            Expanded(child: _buildBody()),
            if (_selectMode) _buildSelectBar(),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildBreadcrumb(MiuixColors colors) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < _crumbs.length; i++) ...[
              if (i > 0)
                MiuixIcon(
                    icon: Icons.chevron_right_rounded,
                    size: 16,
                    tint: colors.onSurfaceSecondary),
              MiuixPressable(
                onPressed: () => _toBreadcrumb(i),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                  child: MiuixText(
                    _crumbs[i].$2,
                    fontSize: 13,
                    color: i == _crumbs.length - 1
                        ? colors.primary
                        : colors.onSurfaceSecondary,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSelectBar() {
    final count = _selected.length;
    final colors = MiuixTheme.of(context).colors;
    final busy = _deleting || _managing;
    final actions = <Widget>[
      if (count == 1)
        appCompactTextButton(
          '重命名',
          onPressed: _downloading
              ? null
              : () {
                  final file =
                      _files.firstWhere((f) => f.id == _selected.first);
                  _renameFile(file);
                },
          color: colors.primary,
        ),
      appCompactTextButton(
        '删除',
        onPressed: (_downloading || _deleting || _deleteConfirming) ? null : () => _deleteFiles(_selected),
        color: Colors.redAccent,
      ),
      appCompactTextButton(
        '移动到',
        onPressed: _downloading ? null : () => _moveFiles(_selected),
        color: colors.primary,
      ),
      appCompactTextButton(
        _downloading ? '下载中' : '下载($count)',
        onPressed: _downloading || count == 0 ? null : _batchDownload,
        color: colors.primary,
      ),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        border: Border(top: BorderSide(color: colors.dividerLine, width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        child: busy
            ? Row(
                children: [
                  Expanded(
                    child: Center(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 8),
                          MiuixText('处理中…',
                              fontSize: 13,
                              color: colors.onSurfaceSecondary),
                        ],
                      ),
                    ),
                  ),
                ],
              )
            : Row(
                children: [
                  for (var i = 0; i < actions.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    Expanded(child: actions[i]),
                  ],
                ],
              ),
      ),
    );
  }

  Future<void> _relogin() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => const AliyunLoginPage(),
    ));
    if (!mounted) return;
    _error = null;
    await _load();
  }

  Widget _buildBody() {
    if (!AliyunState.I.isLoggedIn) {
      return const BodySwitcher(
          child: EmptyView(
              icon: Icons.lock_outline_rounded,
              text: '未登录阿里云盘',
              subText: '请在网盘首页点击阿里云盘登录'));
    }

    if (_error != null && _files.isEmpty) {
      return BodySwitcher(
          child: EmptyView(
              icon: Icons.cloud_off_rounded,
              text: '加载失败',
              subText: _error,
              action: driveErrorAction(
                  onRetry: _load, onRelogin: () => _relogin())));
    }
    if (_loading && _files.isEmpty) {
      return const BodySwitcher(
          child: Center(child: MiuixCircularProgressIndicator()));
    }
    if (_files.isEmpty) {
      return const BodySwitcher(
          child: EmptyView(
              icon: Icons.folder_open_rounded, text: '这里空空如也'));
    }
    final content = MiuixPullToRefresh(
      isRefreshing: _loading,
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        itemCount: _files.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, i) =>
            StaggeredFileItem(index: i, child: _buildItem(_files[i])),
      ),
    );
    return BodySwitcher(child: content);
  }

  Widget _buildItem(AliyunFile file) {
    final selected = _selected.contains(file.id);
    final colors = MiuixTheme.of(context).colors;
    return AppCard(
      colors: appListCardColors(context),
      onPressed: () {
        if (_deleting || _deleteConfirming) return;
        if (_selectMode) {
          _toggleSelect(file);
        } else if (file.isDir) {
          _enterDir(file);
        } else {
          _showFileActions(file);
        }
      },
      onLongPress: _selectMode ? null : () => _enterSelectMode(file),
      child: Container(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            FileIcon(isDir: file.isDir, name: file.name),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MiuixText(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    color: colors.onSurfaceContainer,
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                  ),
                  const SizedBox(height: 4),
                  MiuixText(
                    file.isDir ? '文件夹' : formatBytes(file.size),
                    color: colors.onSurfaceSecondary,
                    fontSize: 12,
                  ),
                ],
              ),
            ),
            if (_selectMode)
              MiuixIcon(
                icon: selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                tint: selected ? colors.primary : colors.onSurfaceSecondary,
                size: 22,
              )
            else
              MiuixIcon(
                  icon: Icons.chevron_right_rounded,
                  tint: colors.onSurfaceSecondary,
                  size: 20),
          ],
        ),
      ),
    );
  }

  void _showFileActions(AliyunFile file) {
    if (_deleting || _deleteConfirming) return;
    MiuixActionSheet.show<String>(
      context,
      title: file.name,
      actions: [
        (
          icon: Icons.download_rounded,
          text: '立即下载',
          value: 'download',
          color: null
        ),
        (
          icon: Icons.drive_file_move_rounded,
          text: '移动到',
          value: 'move',
          color: null
        ),
        (
          icon: Icons.drive_file_rename_outline_rounded,
          text: '重命名',
          value: 'rename',
          color: null
        ),
        (
          icon: Icons.delete_outline_rounded,
          text: '删除',
          value: 'delete',
          color: AppColors.red
        ),
      ],
    ).then((v) {
      if (v == null) return;
      switch (v) {
        case 'download':
          _downloadFile(file);
        case 'move':
          _moveFiles({file.id});
        case 'rename':
          _renameFile(file);
        case 'delete':
          _deleteFiles({file.id});
      }
    });
  }

  Future<void> _confirmLogout() async {
    if (_logoutConfirming) return;
    _logoutConfirming = true;
    try {
    final ok = await confirmMiuix(
      context,
      title: '退出阿里云盘',
      content: '确定退出登录吗？退出后需要重新登录才能访问网盘文件。',
      confirmText: '退出',
      danger: true,
    );
    if (ok == true) {
      await AliyunState.I.logout();
      if (mounted) {
        setState(() {
          _files = [];
          _parentId = AliyunClient.rootId;
          _currentName = '全部文件';
          _crumbs
            ..clear()
            ..add((AliyunClient.rootId, '全部文件'));
        });
        Navigator.of(context).pop();
      }
    }
  
    } finally {
      _logoutConfirming = false;
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    MiuixToast.show(msg);
  }
}

