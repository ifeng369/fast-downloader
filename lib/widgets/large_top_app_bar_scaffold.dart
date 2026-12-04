import 'package:flutter/material.dart';

/// 基于 Material 3 `SliverAppBar.large` 的可折叠大标题页面骨架。
///
/// [slivers] 为页面内容 sliver 列表；标题会随这些内容滚动而折叠。
class LargeTopAppBarPage extends StatelessWidget {
  const LargeTopAppBarPage({
    super.key,
    required this.title,
    required this.slivers,
    this.actions = const <Widget>[],
    this.leading,
    this.backgroundColor,
    this.foregroundColor,
  });

  final String title;
  final List<Widget> slivers;
  final List<Widget> actions;
  final Widget? leading;
  final Color? backgroundColor;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = backgroundColor ?? Theme.of(context).scaffoldBackgroundColor;
    final fg = foregroundColor ?? scheme.onSurface;
    return Scaffold(
      backgroundColor: bg,
      body: CustomScrollView(
        slivers: <Widget>[
          SliverAppBar.large(
            pinned: false,
            title: Text(title),
            leading: leading,
            actions: actions,
            backgroundColor: bg,
            foregroundColor: fg,
            surfaceTintColor: Colors.transparent,
            scrolledUnderElevation: 0,
          ),
          ...slivers,
        ],
      ),
    );
  }
}
