import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../widgets/empty_view.dart';
import '../../widgets/file_icon.dart';
import '../../widgets/file_list_anim.dart';
import '../../widgets/miuix_common.dart';

/// 移动目标目录（各网盘共用）。
class MoveFolder {
  final String id;
  final String name;

  /// 网盘私有字段（迅雷用 space 区分目录空间），其他网盘留空。
  final String extra;

  const MoveFolder(this.id, this.name, {this.extra = ''});
}

typedef MoveFolderLoader = Future<List<MoveFolder>> Function(MoveFolder parent);

/// 选择移动目标目录页：只展示文件夹，禁止进入被移动的文件夹内部，
/// 底部固定「移动到此处」按钮返回目标目录 id（根目录 id 由各网盘传入）。
class MoveTargetPage extends StatefulWidget {
  final MoveFolder root;

  /// 被移动的文件/文件夹 id 集合，用于禁止移入自身
  final Set<String> movedIds;

  final MoveFolderLoader loadFolders;

  const MoveTargetPage({
    super.key,
    required this.root,
    required this.movedIds,
    required this.loadFolders,
  });

  @override
  State<MoveTargetPage> createState() => _MoveTargetPageState();
}

class _MoveTargetPageState extends State<MoveTargetPage> {
  late MoveFolder _current = widget.root;
  late final List<MoveFolder> _crumbs = [widget.root];
  List<MoveFolder> _folders = [];
  bool _loading = false;
  String? _error;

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
      final folders = await widget.loadFolders(_current);
      if (mounted) {
        setState(() {
          _folders = folders;
          _loading = false;
        });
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

  void _enterDir(MoveFolder dir) {
    if (widget.movedIds.contains(dir.id)) return;
    setState(() {
      _crumbs.add(dir);
      _current = dir;
      _folders = [];
      _loading = true;
    });
    _load();
  }

  void _toBreadcrumb(int index) {
    if (index >= _crumbs.length - 1) return;
    setState(() {
      _crumbs.removeRange(index + 1, _crumbs.length);
      _current = _crumbs.last;
      _folders = [];
      _error = null;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return MiuixScaffold(
      topBar: MiuixTopAppBar(
        title: '移动到',
        navigationIcon: MiuixIconButton(
          onPressed: () => Navigator.pop(context),
          child: MiuixIcon(
              icon: Icons.arrow_back_ios_new_rounded,
              tint: colors.onSurfaceContainer,
              size: 20),
        ),
      ),
      content: (padding) => Padding(
        padding: padding,
        child: Column(
          children: [
            _buildBreadcrumb(colors),
            Expanded(child: _buildBody()),
            _buildMoveBar(),
          ],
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
                    _crumbs[i].name,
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

  Widget _buildBody() {
    if (_error != null) {
      return BodySwitcher(
        child: EmptyView(
          icon: Icons.cloud_off_rounded,
          text: '加载失败',
          subText: _error,
          action: MiuixTextButton('重试', onPressed: _load),
        ),
      );
    }
    if (_loading && _folders.isEmpty) {
      return BodySwitcher(
          child: const Center(child: MiuixCircularProgressIndicator()));
    }
    if (_folders.isEmpty) {
      return BodySwitcher(
          child:
              const EmptyView(icon: Icons.folder_open_rounded, text: '这里没有文件夹'));
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      itemCount: _folders.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, i) {
        final dir = _folders[i];
        final blocked = widget.movedIds.contains(dir.id);
        final colors = MiuixTheme.of(context).colors;
        return StaggeredFileItem(
          index: i,
          child: MiuixCard(
            colors: appListCardColors(context),
            onPressed: blocked ? null : () => _enterDir(dir),
            child: Container(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  FileIcon(isDir: true, name: dir.name),
                  const SizedBox(width: 12),
                  Expanded(
                    child: MiuixText(
                      dir.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      color: blocked
                          ? colors.onSurfaceSecondary
                          : colors.onSurfaceContainer,
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                  MiuixIcon(
                      icon: Icons.chevron_right_rounded,
                      tint: colors.onSurfaceSecondary,
                      size: 20),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildMoveBar() {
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
            Expanded(
              child: MiuixText(
                '移动到「${_current.name}」',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                color: colors.onSurfaceContainer,
                fontSize: 14,
              ),
            ),
            const SizedBox(width: 12),
            appCompactTextButton(
              '移动到此处',
              onPressed: () => Navigator.pop(context, _current.id),
              color: colors.primary,
            ),
          ],
        ),
      ),
    );
  }
}
