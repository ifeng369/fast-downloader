import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../api/weiyun_client.dart';
import '../../api/weiyun_models.dart';
import '../../state/app_state.dart';
import '../../state/download_manager.dart';
import '../../state/download_service.dart';
import '../../state/upload_manager.dart';
import '../../state/weiyun_state.dart';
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
import '../login/weiyun_login_page.dart';
import 'drive_nav.dart';
import 'move_target_page.dart';
import 'other_search_page.dart';

/// 腾讯微云文件浏览页（面包屑导航 + 多选批量下载）。
class WeiyunDrivePage extends StatefulWidget {
  final String? initialDirKey;
  final String? initialName;

  const WeiyunDrivePage({super.key, this.initialDirKey, this.initialName});

  @override
  State<WeiyunDrivePage> createState() => _WeiyunDrivePageState();
}

class _WeiyunDrivePageState extends State<WeiyunDrivePage>
    with UploadRefreshMixin<WeiyunDrivePage> {
  List<WeiyunEntry> _files = [];
  String _currentKey = '';
  String _currentParentKey = '';
  String _currentName = '全部文件';

  /// (目录 key, 目录名, 该目录的父目录 key)
  final List<(String, String, String)> _crumbs = [];

  bool _loading = false;
  String? _error;
  bool _authExpired = false;

  bool _selectMode = false;
  final Set<String> _selected = {};
  bool _downloading = false;
  bool _deleting = false;
  bool _deleteConfirming = false;
  bool _logoutConfirming = false;
  bool _managing = false;

  WeiyunClient get _client => WeiyunState.I.client;

  @override
  void initState() {
    super.initState();
    _currentKey = widget.initialDirKey ?? '';
    _currentName = widget.initialName ?? '全部文件';
    attachUploadRefresh();
    _load();
  }

  @override
  bool shouldRefreshForUpload(UploadTask task) =>
      task.provider == UploadProvider.weiyun && task.targetId == _currentKey;

  @override
  Future<void> refreshAfterUpload() => _load();

  void _openSearch() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => const OtherSearchPage(provider: NetdiskProvider.weiyun),
    ));
  }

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
    if (trimmed.isEmpty) {
      _toast('名称不能为空');
      return;
    }
    try {
      await _client.createFolder(_currentKey, _currentParentKey, trimmed);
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
      UploadManager.I.addFiles(sources, _currentKey,
          provider: UploadProvider.weiyun);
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
      targetDirFid: _currentKey,
      rootFolderName: result.rootName,
      provider: UploadProvider.weiyun,
    );
    _toast('已加入 ${result.files.length} 个上传任务，可在「上传」页查看');
  }

  Future<void> _load() async {
    if (!WeiyunState.I.isLoggedIn) {
      setState(() {
        _files = [];
        _error = '未登录';
        _authExpired = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
      _authExpired = false;
    });
    try {
      await WeiyunState.I.ensureRoot();
      if (!mounted) return;
      if (_currentKey.isEmpty) {
        _currentKey = WeiyunState.I.rootKey;
        _currentParentKey = WeiyunState.I.rootParentKey;
      }
      if (_crumbs.isEmpty) {
        _crumbs.add((
          WeiyunState.I.rootKey,
          '全部文件',
          WeiyunState.I.rootParentKey
        ));
        if (_currentKey != WeiyunState.I.rootKey) {
          _crumbs.add((_currentKey, _currentName, _currentParentKey));
        }
      }
      final (entries, pdirKey) = await _client.listEntries(_currentKey);
      if (mounted) {
        setState(() {
          if (pdirKey.isNotEmpty) _currentParentKey = pdirKey;
          _files = entries;
          _loading = false;
        });
      }
    } on WeiyunException catch (e) {
      AppLogger.I.e('weiyun', '文件列表失败: $e');
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
          _authExpired = WeiyunClient.isAuthError(e);
        });
      }
    } catch (e) {
      AppLogger.I.e('weiyun', '文件列表失败: $e');
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  void _enterDir(WeiyunEntry dir) {
    setState(() {
      _crumbs.add((dir.id, dir.name, _currentKey));
      _currentParentKey = _currentKey;
      _currentKey = dir.id;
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
      final crumb = _crumbs.last;
      _currentKey = crumb.$1;
      _currentName = crumb.$2;
      _currentParentKey = crumb.$3;
      _files = [];
      _error = null;
      _selectMode = false;
      _selected.clear();
    });
    _load();
  }

  // ---------------- 多选下载 ----------------

  void _enterSelectMode(WeiyunEntry file) {
    setState(() {
      _selectMode = true;
      _selected.add(file.id);
    });
  }

  void _toggleSelect(WeiyunEntry file) {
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

  Future<void> _renameFile(WeiyunEntry file) async {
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
      await _client.renameEntry(file, trimmed);
      _toast('已重命名');
      await _load();
    } catch (e) {
      AppLogger.I.e('weiyun', '重命名失败: $e');
      _toast('重命名失败: $e');
    } finally {
      if (mounted) setState(() => _managing = false);
    }
  }

  Future<void> _moveFiles(Set<String> ids) async {
    if (ids.isEmpty || _managing) return;
    final targets = _files.where((f) => ids.contains(f.id)).toList();
    if (targets.isEmpty) return;
    setState(() => _managing = true);
    try {
      final toKey = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => MoveTargetPage(
            root: MoveFolder(WeiyunState.I.rootKey, '全部文件'),
            movedIds: ids,
            loadFolders: (parent) async {
              final (entries, _) = await _client.listEntries(parent.id);
              return entries
                  .where((f) => f.isDir)
                  .map((f) => MoveFolder(f.id, f.name))
                  .toList();
            },
          ),
        ),
      );
      if (!mounted || toKey == null) return;
      if (toKey == _currentKey) {
        _toast('目标目录与当前目录相同');
        return;
      }
      final path = await _client.getDirPath(toKey);
      final dstParent = path.isNotEmpty
          ? path.last.pdirKey
          : WeiyunState.I.rootParentKey;
      await _client.moveEntries(targets, toKey, dstParent);
      _toast('已移动 ${targets.length} 项');
      _exitSelectMode();
      await _load();
    } catch (e) {
      AppLogger.I.e('weiyun', '移动失败: $e');
      _toast('移动失败: $e');
    } finally {
      if (mounted) setState(() => _managing = false);
    }
  }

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
      if (added == 0) {
        _toast('没有成功添加下载任务');
      } else {
        _toast('已添加 $added 个下载任务');
        DownloadManager.I.startPolling();
        _exitSelectMode();
      }
    } catch (e) {
      AppLogger.I.e('weiyun', '批量下载失败: $e');
      _toast('批量下载失败: $e');
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  /// 把选中项移入回收站
  Future<void> _deleteFiles(Set<String> ids) async {
    if (ids.isEmpty || _deleting || _deleteConfirming) return;
    final targets = _files.where((f) => ids.contains(f.id)).toList();
    if (targets.isEmpty) return;
    final targetSet = targets.map((e) => e.id).toSet();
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
        await _client.deleteEntries(targets);
        success = true;
      } catch (e) {
        AppLogger.I.e('weiyun', '删除失败: $e');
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

  /// 展开选中项为 (文件, 相对路径) 列表（文件夹递归，限制层数与数量）
  Future<List<(WeiyunEntry, String)>> _expandSelection(
      Set<String> selected) async {
    final result = <(WeiyunEntry, String)>[];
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

  Future<List<(WeiyunEntry, String)>> _collectFiles(String dirKey,
      String relPath,
      {int depth = 0}) async {
    if (depth > 8) return [];
    final (entries, _) = await _client.listEntries(dirKey);
    final result = <(WeiyunEntry, String)>[];
    for (final f in entries) {
      if (result.length >= 500) break;
      if (f.isDir) {
        result.addAll(
            await _collectFiles(f.id, '$relPath${f.name}/', depth: depth + 1));
      } else {
        result.add((f, relPath));
      }
    }
    return result;
  }

  /// 分批取直链并加入下载队列（每批 50 个，减轻接口压力）
  Future<int> _downloadFileList(List<(WeiyunEntry, String)> items) async {
    final app = AppState.I;
    final base = await app.effectiveDownloadDir();
    var added = 0;
    const batchSize = 50;
    final total = items.length;
    for (var i = 0; i < items.length; i += batchSize) {
      final end =
          (i + batchSize) > items.length ? items.length : (i + batchSize);
      final batch = items.sublist(i, end);
      final infos = await _client.getDownloadInfo(batch.map((e) => e.$1).toList());
      final relById = {for (final e in batch) e.$1.id: e.$2};
      for (final info in infos) {
        if (info.url.isEmpty) continue;
        final rel = relById[info.fileId] ?? '';
        final path = rel.isEmpty ? base : '$base/$rel';
        final err = await DownloadService.addDirectUrl(
          url: info.url,
          fileName: info.fileName,
          path: path,
          cookie: info.downloadCookie.isEmpty
              ? WeiyunState.I.client.cookie
              : info.downloadCookie,
          batchTotal: total,
          maxConnections: app.weiyunConnections,
          referer: WeiyunClient.referer,
          userAgent: WeiyunClient.uaPc,
        );
        if (err == null) added++;
      }
    }
    return added;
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
      _currentKey = prev.$1;
      _currentName = prev.$2;
      _currentParentKey = prev.$3;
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
          title: _selectMode ? '已选 ${_selected.length} 项' : '腾讯微云',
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
                    onPressed:
                        _logoutConfirming ? null : () => _confirmLogout(),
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
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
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
        onPressed: (_downloading || _deleting || _deleteConfirming)
            ? null
            : () => _deleteFiles(_selected),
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

  /// 重新登录：跳到对应网盘的登录页，返回后重新加载目录
  Future<void> _relogin() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => const WeiyunLoginPage(),
    ));
    if (!mounted) return;
    _error = null;
    await _load();
  }

  Widget _buildBody() {
    if (_authExpired) {
      return BodySwitcher(
        child: EmptyView(
          icon: Icons.lock_outline_rounded,
          text: '腾讯微云登录已失效',
          subText: '请重新登录腾讯微云',
          action: MiuixTextButton('重新登录', onPressed: _openLogin),
        ),
      );
    }
    if (!WeiyunState.I.isLoggedIn) {
      return BodySwitcher(
        child: EmptyView(
          icon: Icons.lock_outline_rounded,
          text: '未登录腾讯微云',
          subText: '请在网盘首页点击腾讯微云登录',
          action: MiuixTextButton('去登录', onPressed: _openLogin),
        ),
      );
    }

    if (_error != null && _files.isEmpty) {
      return BodySwitcher(
        child: EmptyView(
          icon: Icons.cloud_off_rounded,
          text: '加载失败',
          subText: _error,
          action: driveErrorAction(onRetry: _load, onRelogin: () => _relogin()),
        ),
      );
    }
    if (_loading && _files.isEmpty) {
      return BodySwitcher(
          child: const Center(child: MiuixCircularProgressIndicator()));
    }
    if (_files.isEmpty) {
      return BodySwitcher(
          child: const EmptyView(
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

  Widget _buildItem(WeiyunEntry file) {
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

  void _showFileActions(WeiyunEntry file) {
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

  Future<void> _downloadFile(WeiyunEntry file) async {
    try {
      final infos = await _client.getDownloadInfo([file]);
      if (infos.isEmpty || infos.first.url.isEmpty) {
        throw Exception('未获取到下载地址');
      }
      final info = infos.first;
      final base = await AppState.I.effectiveDownloadDir();
      final err = await DownloadService.addDirectUrl(
        url: info.url,
        fileName: info.fileName.isNotEmpty ? info.fileName : file.name,
        cookie: info.downloadCookie.isEmpty
            ? WeiyunState.I.client.cookie
            : info.downloadCookie,
        path: base,
        batchTotal: 1,
        maxConnections: AppState.I.weiyunConnections,
        referer: WeiyunClient.referer,
        userAgent: WeiyunClient.uaPc,
      );
      if (err != null) throw Exception(err);
      _toast('已加入下载队列');
      DownloadManager.I.startPolling();
    } catch (e) {
      AppLogger.I.e('weiyun', '下载失败 ${file.name}: $e');
      _toast('下载失败: $e');
    }
  }

  Future<void> _openLogin() async {
    final ok = await Navigator.of(context)
        .push(MaterialPageRoute(builder: (_) => const WeiyunLoginPage()));
    if (ok == true && mounted) {
      _load();
    }
  }

  Future<void> _confirmLogout() async {
    if (_logoutConfirming) return;
    _logoutConfirming = true;
    try {
      final ok = await confirmMiuix(
        context,
        title: '退出腾讯微云',
        content: '确定退出登录吗？退出后需要重新登录才能访问网盘文件。',
        confirmText: '退出',
        danger: true,
      );
      if (ok == true) {
        await WeiyunState.I.logout();
        if (mounted) Navigator.of(context).pop();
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
