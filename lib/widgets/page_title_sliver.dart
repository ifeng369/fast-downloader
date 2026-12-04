import 'package:flutter/material.dart';

/// 页面大标题 sliver。
///
/// 标题直接作为滚动内容的一部分，不再使用 `SliverAppBar.large` 的固定大标题
/// 区域。四周统一使用 [padding]（默认 20），保证标题距离顶部、左侧和下方
/// 内容一致；标题会随页面一起滚走。
class PageTitleSliver extends StatelessWidget {
  const PageTitleSliver({
    super.key,
    required this.title,
    this.trailing = const <Widget>[],
    this.padding = const EdgeInsets.fromLTRB(20, 20, 20, 20),
  });

  final Widget title;
  final List<Widget> trailing;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return SliverToBoxAdapter(
      child: Padding(
        padding: padding,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: <Widget>[
            title,
            ...trailing,
            const Spacer(),
          ],
        ),
      ),
    );
  }
}
