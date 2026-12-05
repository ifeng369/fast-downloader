import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../api/netdisk123_client.dart';
import '../../state/app_state.dart';
import '../../state/download_manager.dart';
import '../../state/download_service.dart';
import '../../state/netdisk123_state.dart';
import '../../state/upload_manager.dart';
import '../../utils/upload_refresh_mixin.dart';
import '../../theme/app_theme.dart';
import '../../utils/upload_picker.dart';
import 'move_target_page.dart';
import 'netdisk123_diag_page.dart';
import 'netdisk123_pay_page.dart';
import '../../utils/app_logger.dart';
import '../../utils/format.dart';
import '../../utils/permission.dart';
import '../../widgets/empty_view.dart';
import '../../widgets/file_icon.dart';
import '../../widgets/file_list_anim.dart';
import '../../widgets/miuix_common.dart';
import '../../widgets/netdisk_logo.dart';
import '../login/netdisk123_login_page.dart';
import 'other_search_page.dart';
import 'drive_nav.dart';

/// 123 网盘文件浏览页（面包屑导航 + 多选批量下载）
class Netdisk123DrivePage extends StatefulWidget {
  final String? initialId;
  final String? initialName;

  const Netdisk123DrivePage({super.key, this.initialId, this.initialName});

  @override
  State<Netdisk123DrivePage> createState() => _Netdisk123DrivePageState();
}

class _Netdisk123DrivePageState extends State<Netdisk123DrivePage>
    with UploadRefreshMixin<Netdisk123DrivePage> {
  List<Netdisk123File> _files = [];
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

  Netdisk123Client get _client => Netdisk123State.I.client;

  @override
  void initState() {
    super.initState();
    _parentId = widget.initialId ?? Netdisk123Client.rootParentId;
    _currentName = widget.initialName ?? '全部文件';
    _crumbs.add((Netdisk123Client.rootParentId, '全部文件'));
    if (_parentId != Netdisk123Client.rootParentId) {
      _crumbs.add((_parentId, _currentName));
    }
    attachUploadRefresh();
    _load();
  }

  @override
  bool shouldRefreshForUpload(UploadTask task) =>
      task.provider == UploadProvider.netdisk123 &&
      task.targetId == _parentId;

  @override
  Future<void> refreshAfterUpload() => _load();

  void _openSearch() {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) =>
          const OtherSearchPage(provider: NetdiskProvider.netdisk123),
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
        provider: UploadProvider.netdisk123,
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
      provider: UploadProvider.netdisk123,
    );
    _toast('已加入 ${result.files.length} 个上传任务，可在「上传」页查看');
  }

  Future<void> _load({bool retried = false}) async {
    if (!Netdisk123State.I.isLoggedIn) {
      // 登录态已过期：先用记住的账号密码静默重登，成功则继续加载
      final ok = await Netdisk123State.I.tryAutoLogin();
      if (!ok) {
        if (!mounted) return;
        setState(() {
          _files = [];
          _error = '未登录';
        });
        return;
      }
    }
    if (!mounted) return;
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
      AppLogger.I.e('netdisk123', '文件列表失败: $e');
      // 运行中 token 失效：静默重登后重试一次
      if (!retried && Netdisk123State.isSessionError(e)) {
        final ok = await Netdisk123State.I.recoverSession();
        if (ok && mounted) {
          await _load(retried: true);
          return;
        }
      }
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  void _enterDir(Netdisk123File dir) {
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

  // ---------------- 多选下载 ----------------

  void _enterSelectMode(Netdisk123File file) {
    setState(() {
      _selectMode = true;
      _selected.add(file.id);
    });
  }

  void _toggleSelect(Netdisk123File file) {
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

  Future<void> _renameFile(Netdisk123File file) async {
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
      AppLogger.I.e('netdisk123', '重命名失败: $e');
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
            root: const MoveFolder(
              Netdisk123Client.rootParentId,
              '全部文件',
            ),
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
      AppLogger.I.e('netdisk123', '移动失败: $e');
      _toast('移动失败: $e');
    } finally {
      if (mounted) setState(() => _managing = false);
    }
  }

  Future<Netdisk123Account?> _pickAccountForDownload() async {
    final s = Netdisk123State.I;
    if (s.accounts.isEmpty) {
      _toast('未登录');
      return null;
    }
    if (s.accounts.length == 1) return s.active ?? s.accounts.first;
    final picked = await MiuixActionSheet.show<Netdisk123Account>(
      context,
      title: '选择下载账号',
      actions: [
        for (final a in s.accounts)
          (
            icon: s.activeId == a.id
                ? Icons.check_circle_rounded
                : Icons.account_circle_rounded,
            text: s.activeId == a.id ? '${a.username}（当前活跃）' : a.username,
            value: a,
            color: s.activeId == a.id ? AppColors.accent : null,
          ),
      ],
    );
    return picked;
  }

  /// 打开通道诊断：优先用选中的文件，否则取当前目录第一个文件
  Future<void> _openDiag() async {
    Netdisk123File? target;
    if (_selected.isNotEmpty) {
      final id = _selected.first;
      for (final f in _files) {
        if (f.id == id) {
          target = f;
          break;
        }
      }
    }
    if (target == null) {
      for (final f in _files) {
        if (!f.isDir) {
          target = f;
          break;
        }
      }
    }
    if (target == null) {
      _toast('当前目录没有可诊断的文件');
      return;
    }
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => Netdisk123DiagPage(client: _client, file: target!),
    ));
  }

  /// 精确提示：告诉用户是「这一单」超了，而不是笼统的「流量用完」。
  ///
  /// 注意：服务端返回的 originalRemainTraffic 在大文件场景下不可信
  /// （实测等于「文件大小 − 10GiB」，不是真实剩余），所以这里只展示
  /// 文件大小和档位，不展示剩余额度。
  Future<void> _showTrafficDetail(Netdisk123Traffic t) async {
    final go = await confirmMiuix(
      context,
      title: '这一单超出本月免费流量',
      content: '文件大小 ${formatBytes(t.fileSize)}\n'
          '免费账号每月下载额度为 10 GB，当前额度不足以完成这一单。\n\n'
          '可选流量包：${t.tier1} / ${t.tier2} / ${t.tier3}\n'
          '也可以等下月额度刷新，或换个小号下载。',
      confirmText: '去充值',
    );
    if (go == true && mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const Netdisk123PayPage()),
      );
    }
  }

  Future<void> _showTrafficExhausted(Netdisk123Account acc) async {
    final go = await confirmMiuix(
      context,
      title: '流量不足',
      content: '账号「${acc.username}」本月免费流量已用完，是否购买流量包（0.5 元起）？\n\n可先用右上角「通道诊断」看各接口返回，可能还有不计流量的通道。',
      confirmText: '去充值',
    );
    if (go == true && mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const Netdisk123PayPage()),
      );
    }
  }

  bool _isTrafficExhausted(Object e) =>
      e is Netdisk123Exception && e.code == 5113;

  Future<void> _batchDownload() async {
    if (_selected.isEmpty || _downloading) return;
    final picked = await _pickAccountForDownload();
    if (picked == null) return;
    if (picked.id != Netdisk123State.I.activeId) {
      await Netdisk123State.I.setActive(picked.id);
    }
    setState(() => _downloading = true);
    _toast('正在扫描文件夹…');
    try {
      final items = await _expandSelection(_selected);
      if (items.isEmpty) {
        _toast('没有可下载的文件');
        return;
      }
      final added = await _downloadFileList(items, picked);
      if (added == -1) return; // 已弹流量不足
      _toast('已添加 $added 个下载任务');
      DownloadManager.I.startPolling();
      _exitSelectMode();
    } catch (e) {
      if (_isTrafficExhausted(e)) {
        await _showTrafficExhausted(picked);
      } else {
        _toast('批量下载失败: $e');
      }
    } finally {
      if (mounted) setState(() => _downloading = false);
    }
  }

  /// 把选中项移入回收站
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
        AppLogger.I.e('netdisk123', '删除失败: $e');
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


  /// 展开选中项为 (file, 相对路径) 列表
  Future<List<(Netdisk123File, String)>> _expandSelection(
      Set<String> selected) async {
    final result = <(Netdisk123File, String)>[];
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

  Future<List<(Netdisk123File, String)>> _collectFiles(
      String parentId, String relPath,
      {int depth = 0}) async {
    if (depth > 8) return [];
    final files = await _client.listFiles(parentId);
    final result = <(Netdisk123File, String)>[];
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

  /// 分批取直链并加入下载队列；返回 -1 表示遇到 5113 已弹窗
  Future<int> _downloadFileList(List<(Netdisk123File, String)> items,
      Netdisk123Account picked) async {
    final app = AppState.I;
    final base = await app.effectiveDownloadDir();

    // 下载前先问服务端这一单的额度：文件大于剩余流量会被整单拒（5113），
    // 提前拦下并给出具体差额，比下载到一半才报错清楚。
    final traffic =
        await _client.checkTraffic(items.map((e) => e.$1.id).toList());
    if (traffic != null && traffic.exceeded) {
      await _showTrafficDetail(traffic);
      return -1;
    }

    var added = 0;
    const batchSize = 20;
    for (var i = 0; i < items.length; i += batchSize) {
      final end = (i + batchSize) > items.length ? items.length : (i + batchSize);
      final batch = items.sublist(i, end);
      for (final (f, rel) in batch) {
        try {
          final url = await _client.getDownloadUrl(f);
          if (url.isEmpty) continue;
          final path = rel.isEmpty ? base : '$base/$rel';
          final err = await DownloadService.addDirectUrl(
            url: url,
            fileName: f.name,
            cookie: '',
            path: path,
            maxConnections: app.netdisk123Connections,
            batchTotal: items.length,
            referer: 'https://www.123pan.com/',
            userAgent: Netdisk123Client.ua,
          );
          if (err == null) added++;
        } catch (e) {
          if (_isTrafficExhausted(e)) {
            await _showTrafficExhausted(picked);
            return -1;
          }
          AppLogger.I.e('netdisk123', '取直链失败 ${f.name}: $e');
        }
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
        title: _selectMode ? '已选 ${_selected.length} 项' : '123 网盘',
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
                  onPressed: _openDiag,
                  child: MiuixIcon(
                      icon: Icons.monitor_heart_rounded, tint: colors.primary),
                ),
                MiuixIconButton(
                  onPressed: _load,
                  child: MiuixIcon(
                      icon: Icons.refresh_rounded, tint: colors.primary),
                ),
                MiuixIconButton(
                  onPressed: _logoutConfirming ? null : () => _confirmLogout(),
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

  /// 重新登录：跳到对应网盘的登录页，返回后重新加载目录
  Future<void> _relogin() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => const Netdisk123LoginPage(),
    ));
    if (!mounted) return;
    _error = null;
    await _load();
  }

  Widget _buildBody() {
    if (!Netdisk123State.I.isLoggedIn) {
      return BodySwitcher(child: const EmptyView(icon: Icons.lock_outline_rounded, text: '未登录 123 网盘', subText: '请在网盘首页点击 123 网盘登录'));
    }

    if (_error != null && _files.isEmpty) {
      return BodySwitcher(child: EmptyView(icon: Icons.cloud_off_rounded, text: '加载失败', subText: _error, action: driveErrorAction(onRetry: _load, onRelogin: () => _relogin())));
    }
    if (_loading && _files.isEmpty) {
      return BodySwitcher(child: const Center(child: MiuixCircularProgressIndicator()));
    }
    if (_files.isEmpty) {
      return BodySwitcher(child: const EmptyView(icon: Icons.folder_open_rounded, text: '这里空空如也'));
    }
    final content = MiuixPullToRefresh(
      isRefreshing: _loading,
      onRefresh: _load,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        itemCount: _files.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, i) => StaggeredFileItem(index: i, child: _buildItem(_files[i])),
      ),
    );
    return BodySwitcher(child: content);
  }

  Widget _buildItem(Netdisk123File file) {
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
                    file.isDir ? '文件夹' : '${formatBytes(file.size)}',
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

  void _showFileActions(Netdisk123File file) {
    if (_deleting || _deleteConfirming) return;
    MiuixActionSheet.show<String>(
      context,
      title: file.name,
      actions: [
        (icon: Icons.download_rounded, text: '立即下载', value: 'download', color: null),
        (icon: Icons.drive_file_move_rounded, text: '移动到', value: 'move', color: null),
        (icon: Icons.drive_file_rename_outline_rounded, text: '重命名', value: 'rename', color: null),
        (icon: Icons.delete_outline_rounded, text: '删除', value: 'delete', color: AppColors.red),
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

  Future<void> _downloadFile(Netdisk123File file) async {
    final picked = await _pickAccountForDownload();
    if (picked == null) return;
    if (picked.id != Netdisk123State.I.activeId) {
      await Netdisk123State.I.setActive(picked.id);
    }
    try {
      final url = await _client.getDownloadUrl(file);
      if (url.isEmpty) {
        throw Exception('未获取到下载地址');
      }
      final app = AppState.I;
      final base = await app.effectiveDownloadDir();
      final err = await DownloadService.addDirectUrl(
        url: url,
        fileName: file.name,
        cookie: '',
        path: base,
        maxConnections: app.netdisk123Connections,
        referer: 'https://www.123pan.com/',
        userAgent: Netdisk123Client.ua,
      );
      if (err != null) throw Exception(err);
      _toast('已加入下载队列');
      DownloadManager.I.startPolling();
    } catch (e) {
      if (_isTrafficExhausted(e)) {
        await _showTrafficExhausted(picked);
        return;
      }
      AppLogger.I.e('netdisk123', '下载失败 ${file.name}: $e');
      _toast('下载失败: $e');
    }
  }

  Future<void> _confirmLogout() async {
    if (_logoutConfirming) return;
    _logoutConfirming = true;
    try {
    final s = Netdisk123State.I;
    if (s.accounts.length > 1) {
      final choice = await MiuixActionSheet.show<String>(
        context,
        title: '退出 123 网盘',
        actions: [
          (icon: Icons.account_circle_rounded, text: '退出当前（${s.active?.username ?? ''}）', value: 'active', color: null),
          (icon: Icons.logout_rounded, text: '退出全部账号', value: 'all', color: AppColors.red),
        ],
      );
      if (choice == 'active') {
        await s.logoutActive();
        if (s.accounts.isEmpty && mounted) Navigator.of(context).pop();
        if (mounted) setState(() {});
      } else if (choice == 'all') {
        await s.logout();
        if (mounted) {
          setState(() {
            _files = [];
            _parentId = Netdisk123Client.rootParentId;
            _currentName = '全部文件';
            _crumbs..clear()..add((Netdisk123Client.rootParentId, '全部文件'));
          });
          Navigator.of(context).pop();
        }
      }
      return;
    }
    final ok = await confirmMiuix(
      context,
      title: '退出 123 网盘',
      content: '确定退出登录吗？退出后需要重新登录才能访问网盘文件。',
      confirmText: '退出',
      danger: true,
    );
    if (ok == true) {
      await Netdisk123State.I.logout();
      if (mounted) {
        setState(() {
          _files = [];
          _parentId = Netdisk123Client.rootParentId;
          _currentName = '全部文件';
          _crumbs
            ..clear()
            ..add((Netdisk123Client.rootParentId, '全部文件'));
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
