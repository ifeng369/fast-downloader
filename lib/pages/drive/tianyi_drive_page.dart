import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/flutter_miuix.dart';

import '../../api/tianyi_client.dart';
import '../../app.dart' show appNavigatorKey;
import '../../state/download_manager.dart';
import '../../state/download_service.dart';
import '../../state/tianyi_state.dart';
import '../../state/upload_manager.dart';
import '../../utils/download_path.dart';
import '../../utils/format.dart';
import '../../utils/permission.dart';
import '../../utils/upload_picker.dart';
import '../../utils/upload_refresh_mixin.dart';
import '../../widgets/body_switcher.dart';
import '../../widgets/drive_error.dart';
import '../../widgets/file_icon.dart';
import '../../widgets/large_top_app_bar_scaffold.dart';
import '../../widgets/miuix_common.dart';
import '../../widgets/netdisk_logo.dart';
import '../../widgets/staggered_file_item.dart';
import '../login/tianyi_login_page.dart';
import 'move_target_page.dart';
import 'other_search_page.dart';

class TianyiDrivePage extends StatefulWidget {
  final String? initialId;
  final String? initialName;

  const TianyiDrivePage({super.key, this.initialId, this.initialName});

  @override
  State<TianyiDrivePage> createState() => _TianyiDrivePageState();
}

class _TianyiDrivePageState extends State<TianyiDrivePage>
    with AutomaticKeepAliveClientMixin, UploadRefreshMixin<TianyiDrivePage> {
  late String _parentId;
  late String _currentName;
  List<TianyiFile> _files = [];
  List<_TianyiCrumb> _crumbs = [];

  bool _loading = true;
  String? _error;

  final Set<String> _selected = {};
  bool _downloading = false;
  bool _deleting = false;
  bool _deleteConfirming = false;
  bool _managing = false;

  @override
  bool get wantKeepAlive => true;

  bool get _selectMode => _selected.isNotEmpty;

  @override
  void initState() {
    super.initState();
    _parentId = widget.initialId ?? TianyiClient.rootId;
    _currentName = widget.initialName ?? '天翼云盘';
    _crumbs = [
      const _TianyiCrumb(TianyiClient.rootId, '天翼云盘'),
      if (widget.initialId != null && widget.initialId != TianyiClient.rootId)
        _TianyiCrumb(widget.initialId!, widget.initialName ?? '文件夹'),
    ];
    attachUploadRefresh();
    _load();
  }

  @override
  bool shouldRefreshForUpload(UploadTask task) {
    return task.provider == UploadProvider.tianyi && task.targetId == _parentId;
  }

  @override
  Future<void> refreshAfterUpload() => _load();

  TianyiClient get _client => TianyiState.I.client;

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final files = await _client.listFiles(_parentId);
      if (!mounted) return;
      setState(() {
        _files = files;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _enterDir(TianyiFile dir) {
    if (_selectMode) return;
    _crumbs.add(_TianyiCrumb(dir.id, dir.name));
    _parentId = dir.id;
    _currentName = dir.name;
    _selected.clear();
    _load();
  }

  void _goCrumb(int index) {
    if (index == _crumbs.length - 1) return;
    _crumbs = _crumbs.sublist(0, index + 1);
    final c = _crumbs.last;
    _parentId = c.id;
    _currentName = c.name;
    _selected.clear();
    _load();
  }

  void _goUp() {
    if (_crumbs.length <= 1) return;
    _goCrumb(_crumbs.length - 2);
  }

  void _toggleSelect(String id) {
    setState(() {
      if (_selected.contains(id)) {
        _selected.remove(id);
      } else {
        _selected.add(id);
      }
    });
  }

  void _selectAll() {
    setState(() {
      _selected
        ..clear()
        ..addAll(_files.map((e) => e.id));
    });
  }

  void _clearSelect() => setState(_selected.clear);

  Map<String, bool> _isDirByIds(Iterable<String> ids) {
    final map = <String, bool>{};
    for (final f in _files) {
      if (ids.contains(f.id)) map[f.id] = f.isDir;
    }
    return map;
  }

  Future<void> _showFileActions(TianyiFile file) async {
    await MiuixActionSheet.show<String>(
      context,
      title: file.name,
      actions: [
        if (!file.isDir)
          MiuixSheetAction(label: '下载', value: 'download', icon: MiuixIcons.download),
        MiuixSheetAction(label: '重命名', value: 'rename', icon: MiuixIcons.edit),
        MiuixSheetAction(label: '移动到', value: 'move', icon: MiuixIcons.folder),
        MiuixSheetAction(
          label: '删除',
          value: 'delete',
          icon: MiuixIcons.delete,
          isDestructive: true,
        ),
      ],
      onAction: (v) {
        switch (v) {
          case 'download':
            _downloadFile(file);
            break;
          case 'rename':
            _renameFile(file);
            break;
          case 'move':
            _moveFiles({file.id});
            break;
          case 'delete':
            _deleteFiles({file.id});
            break;
        }
      },
    );
  }

  Future<void> _downloadFile(TianyiFile file) async {
    if (file.isDir) return;
    setState(() => _downloading = true);
    try {
      final url = await _client.getDownloadUrl(file.id, file.name);
      if (url.isEmpty) throw Exception('未获取到下载地址');
      if (!await ensureStoragePermission(context)) return;
      final dir = await defaultDownloadDir();
      final err = await DownloadService.addDirectUrl(
        url: url,
        fileName: file.name,
        cookie: '',
        path: dir,
        maxConnections: 8,
        referer: 'https://cloud.189.cn/',
        userAgent: TianyiClient.pcUa,
      );
      if (!mounted) return;
      MiuixToast.show(err ?? '已加入下载队列');
      if (err == null) {
        DownloadManager.I.startPolling();
      }
    } catch (e) {
      if (mounted) MiuixToast.show('下载失败: $e');
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<void> _downloadSelected() async {
    if (_selected.isEmpty) return;
    setState(() => _downloading = true);
    try {
      final selected = _files.where((f) => _selected.contains(f.id)).toList();
      final files = await _expandSelection(selected);
      if (!await ensureStoragePermission(context)) return;
      final dir = await defaultDownloadDir();
      var ok = 0;
      for (final f in files) {
        try {
          final url = await _client.getDownloadUrl(f.id, f.name);
          if (url.isEmpty) continue;
          final err = await DownloadService.addDirectUrl(
            url: url,
            fileName: f.name,
            cookie: '',
            path: dir,
            maxConnections: 8,
            referer: 'https://cloud.189.cn/',
            userAgent: TianyiClient.pcUa,
          );
          if (err == null) ok++;
        } catch (_) {}
      }
      if (!mounted) return;
      MiuixToast.show(ok > 0 ? '已添加 $ok 个下载任务' : '未能添加下载任务');
      if (ok > 0) DownloadManager.I.startPolling();
      _clearSelect();
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  Future<List<TianyiFile>> _expandSelection(List<TianyiFile> selected) async {
    final out = <TianyiFile>[];
    for (final item in selected) {
      if (!item.isDir) {
        out.add(item);
      } else {
        await _collectFiles(item.id, out);
      }
      if (out.length >= 500) break;
    }
    return out;
  }

  Future<void> _collectFiles(String parentId, List<TianyiFile> out) async {
    if (out.length >= 500) return;
    final children = await _client.listFiles(parentId);
    for (final c in children) {
      if (c.isDir) {
        await _collectFiles(c.id, out);
      } else {
        out.add(c);
      }
      if (out.length >= 500) return;
    }
  }

  Future<void> _renameFile(TianyiFile file) async {
    final controller = TextEditingController(text: file.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '输入新名称'),
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty || name == file.name) return;
    setState(() => _managing = true);
    try {
      await _client.renameFile(file.id, name, file.isDir);
      if (!mounted) return;
      MiuixToast.show('已重命名');
      _load();
    } catch (e) {
      if (mounted) MiuixToast.show('重命名失败: $e');
    } finally {
      if (mounted) setState(() => _managing = false);
    }
  }

  Future<void> _moveFiles(Set<String> ids) async {
    if (ids.isEmpty) return;
    final isDirs = _isDirByIds(ids);
    final dest = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => MoveTargetPage(
          root: const MoveFolder(TianyiClient.rootId, '天翼云盘'),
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
    if (dest == null || dest.isEmpty) return;
    setState(() => _managing = true);
    try {
      await _client.moveFiles(
        ids.toList(),
        fromParentId: _parentId,
        toParentId: dest,
        isDirsById: isDirs,
      );
      if (!mounted) return;
      MiuixToast.show('移动成功');
      _selected.clear();
      _load();
    } catch (e) {
      if (mounted) MiuixToast.show('移动失败: $e');
    } finally {
      if (mounted) setState(() => _managing = false);
    }
  }

  Future<void> _deleteFiles(Set<String> ids) async {
    if (ids.isEmpty || _deleting || _deleteConfirming) return;
    _deleteConfirming = true;
    try {
      final ok = await confirmMiuix(
        context,
        title: '删除文件',
        content: '确定删除选中的 ${ids.length} 项吗？此操作不可恢复。',
        okText: '删除',
        destructive: true,
      );
      if (!ok || !mounted) return;
      setState(() => _deleting = true);
      try {
        await _client.deleteFiles(ids.toList(), _isDirByIds(ids));
        if (!mounted) return;
        MiuixToast.show('已删除');
        _selected.clear();
        _load();
      } catch (e) {
        if (mounted) MiuixToast.show('删除失败: $e');
      } finally {
        if (mounted) setState(() => _deleting = false);
      }
    } finally {
      _deleteConfirming = false;
    }
  }

  Future<void> _createFolder() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建文件夹'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: '文件夹名称'),
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    try {
      await _client.createFolder(_parentId, name);
      if (!mounted) return;
      MiuixToast.show('文件夹已创建');
      _load();
    } catch (e) {
      if (mounted) MiuixToast.show('创建失败: $e');
    }
  }

  Future<void> _pickFiles() async {
    final sources = await UploadPicker.pickFiles();
    if (sources.isEmpty) return;
    UploadManager.I.addFiles(
      sources,
      _parentId,
      provider: UploadProvider.tianyi,
    );
    if (mounted) MiuixToast.show('已加入上传队列');
  }

  Future<void> _pickFolder() async {
    if (!await ensureStoragePermission(context)) return;
    final result = await UploadPicker.pickFolder();
    if (result.canceled) return;
    if (result.needPermission) {
      if (mounted) MiuixToast.show('请先授予存储权限');
      return;
    }
    if (result.error != null) {
      if (mounted) MiuixToast.show('选择文件夹失败: ${result.error}');
      return;
    }
    if (result.files.isEmpty && result.emptyDirs.isEmpty) {
      if (mounted) MiuixToast.show('文件夹为空');
      return;
    }
    UploadManager.I.addFolderBatch(
      files: result.files,
      emptyDirs: result.emptyDirs,
      targetDirFid: _parentId,
      rootFolderName: result.rootName,
      provider: UploadProvider.tianyi,
    );
    if (mounted) MiuixToast.show('已加入上传队列');
  }

  void _showUploadMenu() {
    MiuixActionSheet.show<String>(
      context,
      title: '上传到当前目录',
      actions: const [
        MiuixSheetAction(label: '新建文件夹', value: 'folder', icon: MiuixIcons.folder),
        MiuixSheetAction(label: '上传文件', value: 'files', icon: MiuixIcons.upload),
        MiuixSheetAction(label: '上传文件夹', value: 'dir', icon: MiuixIcons.folder),
      ],
      onAction: (v) {
        switch (v) {
          case 'folder':
            _createFolder();
            break;
          case 'files':
            _pickFiles();
            break;
          case 'dir':
            _pickFolder();
            break;
        }
      },
    );
  }

  void _openSearch() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => const OtherSearchPage(provider: NetdiskProvider.tianyi),
      ),
    );
  }

  Future<void> _logout() async {
    final ok = await confirmMiuix(
      context,
      title: '退出登录',
      content: '确定退出天翼云盘账号吗？',
      okText: '退出',
      destructive: true,
    );
    if (!ok) return;
    await TianyiState.I.logout();
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = MiuixTheme.of(context).colors;

    return MiuixScaffold(
      containerColor: colors.surface,
      topBar: MiuixTopAppBar(
        title: _selectMode ? '已选 ${_selected.length} 项' : _currentName,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
          onPressed: () {
            if (_selectMode) {
              _clearSelect();
            } else if (_crumbs.length > 1) {
              _goUp();
            } else {
              Navigator.of(context).maybePop();
            }
          },
        ),
        actions: _selectMode
            ? [
                appCompactTextButton('全选', onPressed: _files.isEmpty ? null : _selectAll),
                appCompactTextButton('取消', onPressed: _clearSelect),
              ]
            : [
                IconButton(icon: const Icon(MiuixIcons.search), onPressed: _openSearch),
                IconButton(icon: const Icon(MiuixIcons.upload), onPressed: _showUploadMenu),
                IconButton(icon: const Icon(MiuixIcons.refresh), onPressed: _load),
                IconButton(
                  icon: const Icon(Icons.logout_rounded, size: 20),
                  onPressed: _logout,
                ),
              ],
      ),
      child: Column(
        children: [
          if (_crumbs.length > 1) _buildBreadcrumbs(colors),
          Expanded(
            child: BodySwitcher(
              loading: _loading,
              error: _error,
              isEmpty: _files.isEmpty,
              onRetry: _load,
              onErrorAction: () => handleDriveErrorAction(
                context,
                _error,
                onRelogin: () async {
                  await TianyiState.I.logout();
                  if (!context.mounted) return;
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const TianyiLoginPage()),
                  );
                },
              ),
              emptyTitle: '文件夹为空',
              child: MiuixPullToRefresh(
                onRefresh: _load,
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 100),
                  itemCount: _files.length,
                  itemBuilder: (context, index) {
                    final file = _files[index];
                    return StaggeredFileItem(
                      index: index,
                      child: _buildFileRow(file, colors),
                    );
                  },
                ),
              ),
            ),
          ),
          if (_selectMode) _buildSelectBar(colors),
        ],
      ),
    );
  }

  Widget _buildBreadcrumbs(MiuixColors colors) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < _crumbs.length; i++) ...[
              GestureDetector(
                onTap: () => _goCrumb(i),
                child: Text(
                  _crumbs[i].name,
                  style: TextStyle(
                    fontSize: 12,
                    color: i == _crumbs.length - 1
                        ? colors.onSurface
                        : colors.primary,
                  ),
                ),
              ),
              if (i != _crumbs.length - 1)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text('/',
                      style: TextStyle(fontSize: 12, color: colors.onSurfaceSecondary)),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildFileRow(TianyiFile file, MiuixColors colors) {
    final selected = _selected.contains(file.id);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: AppCard(
        insideMargin: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        colors: appListCardColors(context),
        onPressed: () {
          if (_selectMode) {
            _toggleSelect(file.id);
          } else if (file.isDir) {
            _enterDir(file);
          } else {
            _showFileActions(file);
          }
        },
        onLongPress: () => _toggleSelect(file.id),
        child: Row(
          children: [
            if (_selectMode)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Icon(
                  selected ? MiuixIcons.checkCircle : MiuixIcons.circle,
                  color: selected ? colors.primary : colors.onSurfaceSecondary,
                  size: 20,
                ),
              ),
            FileIcon(isDir: file.isDir, name: file.name),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                      color: colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    file.isDir ? '文件夹' : formatBytes(file.size),
                    style: TextStyle(fontSize: 12, color: colors.onSurfaceSecondary),
                  ),
                ],
              ),
            ),
            if (!_selectMode)
              IconButton(
                icon: Icon(MiuixIcons.more, size: 18, color: colors.onSurfaceSecondary),
                onPressed: () => _showFileActions(file),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildSelectBar(MiuixColors colors) {
    final busy = _downloading || _deleting || _managing;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border(top: BorderSide(color: colors.dividerLine, width: 0.5)),
      ),
      child: SafeArea(
        top: false,
        child: busy
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(8),
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              )
            : Row(
                children: [
                  Expanded(
                    child: appCompactTextButton(
                      '重命名',
                      onPressed: _selected.length == 1
                          ? () {
                              final id = _selected.first;
                              final f = _files.where((e) => e.id == id).firstOrNull;
                              if (f != null) _renameFile(f);
                            }
                          : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: appCompactTextButton(
                      '移动到',
                      onPressed: _selected.isNotEmpty
                          ? () => _moveFiles(Set<String>.from(_selected))
                          : null,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: appCompactTextButton(
                      '下载(${_selected.length})',
                      onPressed: _selected.isNotEmpty ? _downloadSelected : null,
                      color: colors.primary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: appCompactTextButton(
                      '删除',
                      onPressed: _selected.isNotEmpty
                          ? () => _deleteFiles(Set<String>.from(_selected))
                          : null,
                      color: Colors.redAccent,
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _TianyiCrumb {
  final String id;
  final String name;
  const _TianyiCrumb(this.id, this.name);
}
