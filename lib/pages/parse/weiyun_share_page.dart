import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../api/weiyun_client.dart';
import '../../state/app_state.dart';
import '../../state/download_manager.dart';
import '../../state/download_service.dart';
import '../../state/weiyun_state.dart';
import '../../utils/format.dart';
import '../../widgets/file_icon.dart';
import '../../widgets/miuix_common.dart';

class WeiyunSharePage extends StatefulWidget {
  final String shareKey;
  final String sharePwd;

  const WeiyunSharePage({
    super.key,
    required this.shareKey,
    this.sharePwd = '',
  });

  @override
  State<WeiyunSharePage> createState() => _WeiyunSharePageState();
}

class _WeiyunSharePageState extends State<WeiyunSharePage> {
  Map<String, dynamic> _view = <String, dynamic>{};
  List<Map<String, dynamic>> _dirs = [];
  List<Map<String, dynamic>> _files = [];
  String _shareName = '';
  String _fileOwner = '';
  String _currentDirKey = '';
  String _currentDirName = '';
  final List<(String, String)> _stack = [];
  bool _loading = false;
  int _autoDepth = 0;
  String? _error;

  bool _selectMode = false;
  final Set<String> _selected = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final view = await WeiyunState.I.client.getShareView(widget.shareKey,
          pwd: widget.sharePwd);
      final (header, msg) = _parseView(view);
      _checkRetcode(header);
      final needPwd = msg['need_pwd'] == true;
      if (needPwd && widget.sharePwd.isEmpty) {
        throw Exception('该分享需要提取码，请在解析页填写后重试');
      }
      final dirs = _maps(msg['dir_list']);
      final files = _maps(msg['file_list']);
      final pdir = (msg['pdir_key'] ?? '').toString();
      _shareName = (msg['share_name'] ?? '').toString();
      _fileOwner =
          (msg['share_nick_name'] ?? msg['share_uin'] ?? '').toString();
      _currentDirKey = pdir.isNotEmpty
          ? pdir
          : (dirs.isNotEmpty
              ? _dirKey(dirs.first)
              : (files.isNotEmpty
                  ? (files.first['pdir_key'] ?? '').toString()
                  : ''));
      _currentDirName = '';
      _stack.clear();
      if (mounted) {
        setState(() {
          _view = view;
          _dirs = dirs;
          _files = files;
          _loading = false;
        });
      }
      await _autoResolve(dirs, files);
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _loadDir(String dirKey, String dirName) async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final view = await WeiyunState.I.client.getShareDirList(
        widget.shareKey,
        pwd: widget.sharePwd,
        dirKey: dirKey,
        dirName: dirName,
      );
      final (header, msg) = _parseView(view);
      _checkRetcode(header);
      final dirs = _maps(msg['dir_list']);
      final files = _maps(msg['file_list']);
      if (mounted) {
        setState(() {
          _dirs = dirs;
          _files = files;
          _currentDirKey = dirKey;
          _currentDirName = dirName;
          _loading = false;
        });
      }
      await _autoResolve(dirs, files);
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _openDir(Map<String, dynamic> dir) async {
    final key = _dirKey(dir);
    if (key.isEmpty) {
      _toast('无法打开该文件夹');
      return;
    }
    _stack.add((_currentDirKey, _currentDirName));
    await _loadDir(key, _dirName(dir));
  }

  void _back() {
    if (_stack.isEmpty) return;
    final (key, name) = _stack.removeLast();
    _loadDir(key, name);
  }

  /// 单文件分享（或文件夹里只有一个文件）直接下载，不再停留在预览页。
  Future<void> _autoResolve(
    List<Map<String, dynamic>> dirs,
    List<Map<String, dynamic>> files,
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

  String _fileId(Map<String, dynamic> f) =>
      (f['file_id'] ?? f['file_path'] ?? '').toString();
  String _fileName(Map<String, dynamic> f) {
    final direct = (f['file_name'] ??
            f['filename'] ??
            f['file_nickname'] ??
            f['name'] ??
            '')
        .toString();
    if (direct.isNotEmpty) return direct;
    // 个别接口只给 file_path，用最后一段兜底
    final path = (f['file_path'] ?? '').toString();
    if (path.isEmpty) return '未命名文件';
    final idx = path.lastIndexOf('/');
    return idx >= 0 ? path.substring(idx + 1) : path;
  }
  String _displayName(Map<String, dynamic> f) {
    final name = _fileName(f);
    final path = (f['file_path'] ?? '').toString();
    return path.isEmpty ? name : '$path/$name';
  }

  int _fileSize(Map<String, dynamic> f) => (f['file_size'] is num)
      ? (f['file_size'] as num).toInt()
      : int.tryParse('${f['file_size']}') ?? 0;

  String _pdirKey(Map<String, dynamic> f) {
    final key = (f['pdir_key'] ?? '').toString();
    return key.isNotEmpty ? key : _currentDirKey;
  }

  List<Map<String, dynamic>> _maps(dynamic value) =>
      (value as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();

  String _dirKey(Map<String, dynamic> d) {
    final direct = (d['dir_key'] ?? '').toString();
    if (direct.isNotEmpty) return direct;
    final name = (d['dir_name'] ?? d['file_name'] ?? '').toString();
    final path = (d['dir_path'] ?? '').toString();
    if (name.isEmpty) return (d['pdir_key'] ?? d['file_id'] ?? '').toString();
    return path.isEmpty ? name : '$path/$name';
  }

  String _dirName(Map<String, dynamic> d) =>
      (d['dir_name'] ?? d['file_name'] ?? d['name'] ?? '文件夹').toString();

  (Map<String, dynamic>, Map<String, dynamic>) _parseView(
      Map<String, dynamic> view) {
    final data = (view['data'] is Map)
        ? view['data'] as Map<String, dynamic>
        : view;
    final body = (data['rsp_body'] is Map)
        ? data['rsp_body'] as Map<String, dynamic>
        : data;
    final msg = (body['RspMsg_body'] is Map)
        ? body['RspMsg_body'] as Map<String, dynamic>
        : body;
    final header = (data['rsp_header'] is Map)
        ? Map<String, dynamic>.from(data['rsp_header'] as Map)
        : <String, dynamic>{};
    return (header, msg);
  }

  void _checkRetcode(Map<String, dynamic> header) {
    final retcode = header['retcode'];
    if (retcode != null && int.tryParse(retcode.toString()) != 0) {
      final retmsg = (header['retmsg'] ?? '分享解析失败').toString();
      throw Exception(retmsg);
    }
  }

  Future<void> _downloadSelected() async {
    if (_selected.isEmpty) return;
    final targets =
        _files.where((f) => _selected.contains(_fileId(f))).toList();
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
          final fileId = _fileId(f);
          final fileName = _fileName(f);
          final fileSize = _fileSize(f);
          final pdirKey = _pdirKey(f);
          if (fileId.isEmpty) throw Exception('文件 ID 为空');
          final (url, cookieName, cookieValue) = await WeiyunState.I.client.getShareDownloadUrl(
            widget.shareKey,
            pwd: widget.sharePwd,
            fileId: fileId,
            fileName: fileName,
            fileSize: fileSize,
            pdirKey: pdirKey,
            fileOwner: _fileOwner,
          );
          if (url.isEmpty) throw Exception('未获取到下载地址');
          final cookie = (cookieName.isNotEmpty && cookieValue.isNotEmpty)
              ? '$cookieName=$cookieValue'
              : WeiyunState.I.client.cookie;
          final err = await DownloadService.addDirectUrl(
            url: url,
            fileName: fileName,
            cookie: cookie,
            batchTotal: targets.length,
            maxConnections: app.weiyunConnections,
            referer: WeiyunClient.referer,
            userAgent: WeiyunClient.uaPc,
          );
          if (err != null) throw Exception(err);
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

  Future<void> _downloadOne(Map<String, dynamic> file) async {
    setState(() {
      _selectMode = true;
      _selected
        ..clear()
        ..add(_fileId(file));
    });
    await _downloadSelected();
  }

  void _enterSelectMode(Map<String, dynamic> file) {
    setState(() {
      _selectMode = true;
      _selected.add(_fileId(file));
    });
  }

  void _toggleSelect(Map<String, dynamic> file) {
    final id = _fileId(file);
    setState(() {
      if (_selected.contains(id)) {
        _selected.remove(id);
      } else {
        _selected.add(id);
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
      if (_selected.length == _files.length) {
        _selected.clear();
      } else {
        _selected.addAll(_files.map(_fileId));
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
            : (_currentDirName.isNotEmpty
                ? _currentDirName
                : (_shareName.isNotEmpty ? _shareName : '腾讯微云分享')),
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
                onPressed: _load,
                child: const MiuixText('重试'),
              ),
            ],
          ),
        ),
      );
    }
    if (_dirs.isEmpty && _files.isEmpty) {
      return const Center(child: MiuixText('这里空空如也'));
    }
    return Column(
      children: [
        Expanded(
          child: MiuixPullToRefresh(
            isRefreshing: _loading,
            onRefresh: () =>
                _stack.isEmpty ? _load() : _loadDir(_currentDirKey, _currentDirName),
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              itemCount: _dirs.length + _files.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (context, index) {
                final isDirItem = index < _dirs.length;
                final f = isDirItem ? _dirs[index] : _files[index - _dirs.length];
                final name = isDirItem ? _dirName(f) : _displayName(f);
                final id = isDirItem ? _dirKey(f) : _fileId(f);
                final selected = _selected.contains(id);
                return AppCard(
                  colors: appListCardColors(context),
                  onPressed: () {
                    if (isDirItem) {
                      _openDir(f);
                    } else {
                      _toggleSelect(f);
                    }
                  },
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        FileIcon(
                          isDir: isDirItem,
                          name: isDirItem ? _dirName(f) : _fileName(f),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              MiuixText(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                color: colors.onSurfaceContainer,
                                fontSize: 14,
                                fontWeight: FontWeight.w400,
                              ),
                              const SizedBox(height: 4),
                              MiuixText(
                                isDirItem
                                    ? '文件夹'
                                    : formatBytes(_fileSize(f)),
                                fontSize: 12,
                                color: colors.onSurfaceSecondary,
                              ),
                            ],
                          ),
                        ),
                        MiuixIcon(
                          icon: isDirItem
                              ? Icons.chevron_right_rounded
                              : (selected
                                  ? Icons.check_circle_rounded
                                  : Icons.radio_button_unchecked_rounded),
                          tint: !isDirItem && selected
                              ? colors.primary
                              : colors.onSurfaceSecondary,
                          size: isDirItem ? 20 : 22,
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
