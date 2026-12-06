import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../api/tianyi_client.dart';
import '../../state/tianyi_state.dart';
import '../../state/app_state.dart';
import '../../state/download_manager.dart';
import '../../state/download_service.dart';
import '../../utils/format.dart';
import '../../widgets/file_icon.dart';
import '../../widgets/miuix_common.dart';

/// 天翼云盘分享文件浏览页。
class TianyiSharePage extends StatefulWidget {
  final String shareCode;
  final String accessCode;

  const TianyiSharePage({
    super.key,
    required this.shareCode,
    this.accessCode = '',
  });

  @override
  State<TianyiSharePage> createState() => _TianyiSharePageState();
}

class _TianyiSharePageState extends State<TianyiSharePage> {
  String _shareId = '';
  String _shareMode = '1';
  bool _isFolder = true;
  String _shareName = '';
  String _currentFileId = '';
  final List<String> _stack = [];

  List<TianyiFile> _files = [];
  bool _loading = false;
  String? _error;

  bool _selectMode = false;
  final Set<String> _selected = {};
  bool _busy = false;
  int _autoDepth = 0;

  TianyiClient get _client => TianyiState.I.client;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final info = await _client.getShareInfo(widget.shareCode,
          accessCode: widget.accessCode);
      _shareId = info['shareId'] ?? '';
      _shareMode = (info['shareMode'] ?? '1').toString();
      _isFolder = info['isFolder'] == true;
      _shareName = (info['fileName'] ?? '').toString();
      _currentFileId = (info['fileId'] ?? '').toString();
      if (_currentFileId.isEmpty) {
        throw TianyiException('分享信息缺少 fileId');
      }
      await _load(_currentFileId, _isFolder);
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _load(String fileId, bool isFolder) async {
    if (_shareId.isEmpty) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final files = await _client.listShare(
        _shareId,
        fileId,
        isFolder,
        accessCode: widget.accessCode,
        shareMode: _shareMode,
      );
      if (mounted) {
        setState(() {
          _files = files;
          _currentFileId = fileId;
          _loading = false;
        });
        await _autoResolve(
          files.where((f) => f.isDir).toList(),
          files.where((f) => !f.isDir).toList(),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _openDir(TianyiFile dir) async {
    setState(() {
      _loading = true;
      _error = null;
      _stack.add(_currentFileId);
    });
    await _load(dir.id, true);
  }

  void _back() {
    if (_stack.isEmpty) return;
    final prev = _stack.removeLast();
    _load(prev, true);
  }

  Future<void> _downloadSelected() async {
    if (_selected.isEmpty) return;
    final targets =
        _files.where((f) => _selected.contains(f.id) && !f.isDir).toList();
    if (targets.isEmpty) {
      _toast('没有可下载的文件');
      return;
    }
    setState(() => _busy = true);
    try {
      final app = AppState.I;
      int ok = 0;
      for (final f in targets) {
        try {
          final url = await _client.getShareDownloadUrl(f.id, _shareId);
          if (url.isEmpty) throw TianyiException('未获取到下载地址');
          await DownloadService.addDirectUrl(
            url: url,
            fileName: f.name,
            cookie: TianyiState.I.client.credential?.cookie ?? '',
            batchTotal: targets.length,
            maxConnections: app.tianyiConnections,
            referer: 'https://cloud.189.cn/',
            userAgent: TianyiClient.desktopUa,
          );
          ok++;
        } catch (e) {
          _toast('下载失败: $e');
        }
      }
      if (ok > 0) {
        DownloadManager.I.startPolling();
        _toast('已加入 $ok 个下载任务');
      }
      _exitSelectMode();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 单文件分享（或文件夹里只有一个文件）直接下载，不再停留在预览页。
  Future<void> _autoResolve(
    List<TianyiFile> dirs,
    List<TianyiFile> files,
  ) async {
    if (files.length == 1 && dirs.isEmpty) {
      await _downloadOne(files.first);
      if (mounted) Navigator.of(context).maybePop();
      return;
    }
    if (dirs.length == 1 && files.isEmpty && _autoDepth < 5) {
      _autoDepth++;
      await _openDir(dirs.first);
      // 自动进入的文件夹就是新的根目录，清空返回栈，避免要按两次返回才退出页面
      _stack.clear();
    }
  }

  Future<void> _downloadOne(TianyiFile file) async {
    setState(() {
      _selectMode = true;
      _selected
        ..clear()
        ..add(file.id);
    });
    await _downloadSelected();
  }

  void _enterSelectMode(TianyiFile file) {
    setState(() {
      _selectMode = true;
      _selected.add(file.id);
    });
  }

  void _toggleSelect(TianyiFile file) {
    setState(() {
      if (_selected.contains(file.id)) {
        _selected.remove(file.id);
      } else {
        _selected.add(file.id);
      }
      if (_selected.isEmpty) _selectMode = false;
    });
  }

  void _exitSelectMode() {
    setState(() {
      _selectMode = false;
      _selected.clear();
    });
  }

  void _selectAll() {
    setState(() {
      final ids = _files.where((f) => !f.isDir).map((f) => f.id).toSet();
      if (_selected.length == ids.length) {
        _selected.clear();
      } else {
        _selected.addAll(ids);
      }
    });
  }

  void _toast(String msg) {
    if (mounted) MiuixToast.show(msg);
  }

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return MiuixScaffold(
      topBar: MiuixTopAppBar(
        title: _selected.isNotEmpty
            ? '已选 ${_selected.length} 项'
            : (_shareName.isNotEmpty ? _shareName : '天翼云盘分享'),
        navigationIcon: MiuixIconButton(
          onPressed: () {
            if (_stack.isNotEmpty) {
              _back();
            } else {
              Navigator.of(context).pop();
            }
          },
          child: MiuixIcon(
            icon: Icons.arrow_back_ios_new_rounded,
            tint: colors.onSurfaceContainer,
            size: 20,
          ),
        ),
        actions: _selected.isNotEmpty
            ? [
                MiuixIconButton(
                  onPressed: _selectAll,
                  child: MiuixIcon(
                    icon: Icons.checklist_rounded,
                    tint: colors.onSurfaceContainer,
                    size: 20,
                  ),
                ),
                MiuixIconButton(
                  onPressed: _exitSelectMode,
                  child: MiuixIcon(
                    icon: Icons.close_rounded,
                    tint: colors.onSurfaceContainer,
                    size: 20,
                  ),
                ),
              ]
            : null,
      ),
      content: (padding) => Padding(
        padding: padding,
        child: _buildBody(colors),
      ),
    );
  }

  Widget _buildBody(MiuixColors colors) {
    if (_loading && _files.isEmpty) {
      return const Center(child: MiuixCircularProgressIndicator());
    }
    if (_error != null && _files.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              MiuixText(_error!, color: colors.error),
              const SizedBox(height: 12),
              MiuixButton(
                onPressed: () => _init(),
                child: const MiuixText('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (_files.isEmpty) {
      return const Center(child: MiuixText('这里空空如也'));
    }
    return Column(
      children: [
        Expanded(
          child: MiuixPullToRefresh(
            isRefreshing: _loading,
            onRefresh: () => _load(_currentFileId, true),
            child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        itemCount: _files.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (context, index) {
          final f = _files[index];
          final selected = _selected.contains(f.id);
          return AppCard(
            colors: appListCardColors(context),
            onPressed: () {
              if (f.isDir) {
                _openDir(f);
              } else {
                _toggleSelect(f);
              }
            },
            child: Container(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  FileIcon(isDir: f.isDir, name: f.name),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MiuixText(
                          f.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          color: colors.onSurfaceContainer,
                          fontSize: 14,
                          fontWeight: FontWeight.w400,
                        ),
                        const SizedBox(height: 4),
                        MiuixText(
                          f.isDir ? '文件夹' : formatBytes(f.size),
                          fontSize: 12,
                          color: colors.onSurfaceSecondary,
                        ),
                      ],
                    ),
                  ),
                  MiuixIcon(
                    icon: f.isDir
                        ? Icons.chevron_right_rounded
                        : (selected
                            ? Icons.check_circle_rounded
                            : Icons.radio_button_unchecked_rounded),
                    tint: !f.isDir && selected
                        ? colors.primary
                        : colors.onSurfaceSecondary,
                    size: f.isDir ? 20 : 22,
                  ),
                ],
              ),
            ),
          );
        },
            ),
          ),
        ),
        if (_selected.isNotEmpty) _buildSelectBar(),
      ],
    );
  }

  Widget _buildSelectBar() {
    final colors = MiuixTheme.of(context).colors;
    final count = _selected.length;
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
            MiuixButton(
              onPressed: _busy || count == 0 ? null : _downloadSelected,
              colors: MiuixButtonColors(
                color: colors.primary,
                disabledColor: colors.primaryVariant,
                contentColor: Colors.white,
                disabledContentColor: Colors.white,
              ),
              child: MiuixLoadingSwitcher(
                loading: _busy,
                child: MiuixText('下载($count)', color: Colors.white, fontSize: 14),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
