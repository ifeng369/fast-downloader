import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../app.dart';
import '../theme/app_theme.dart';
import 'miuix_label_field.dart';

export 'miuix_label_field.dart';

/// 列表/内容卡片统一配色：浅色模式纯白，深色模式沿用 Miuix 的容器色。
///
/// 直接用 [Theme.of] 判断亮度会和 Miuix 主题不一致（例如系统深色、App 浅色），
/// 导致浅色下卡片退回 `surfaceContainer`（#EDEDF4）。
MiuixCardColors appListCardColors(BuildContext context) {
  final theme = MiuixTheme.of(context);
  return MiuixCardColors(
    color: theme.brightness == Brightness.dark
        ? theme.colors.surfaceContainer
        : Colors.white,
    contentColor: theme.colors.onSurfaceContainer,
  );
}

/// 紧凑文本按钮：网盘多选操作栏用，避免默认 40 高按钮占满一行。
MiuixTextButton appCompactTextButton(
  String text, {
  required VoidCallback? onPressed,
  Color? color,
  Color? contentColor,
  double cornerRadius = 8,
}) {
  final fg = contentColor ?? Colors.white;
  return MiuixTextButton(
    text,
    onPressed: onPressed,
    minWidth: 0,
    minHeight: 32,
    cornerRadius: cornerRadius,
    insideMargin: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    colors: color == null
        ? null
        : MiuixButtonColors(
            color: color,
            disabledColor: color,
            contentColor: fg,
            disabledContentColor: fg,
          ),
  );
}

/// 可点击卡片：悬停时用主题强调色容器，避免灰色 hover 与页面背景同色。
class AppCard extends StatefulWidget {
  const AppCard({
    super.key,
    this.cornerRadius = MiuixCardDefaults.cornerRadius,
    this.insideMargin = MiuixCardDefaults.insideMargin,
    this.colors,
    this.onPressed,
    this.onLongPress,
    this.feedbackType = MiuixPressFeedbackType.none,
    this.child,
  });

  final double cornerRadius;
  final EdgeInsetsGeometry insideMargin;
  final MiuixCardColors? colors;
  final VoidCallback? onPressed;
  final VoidCallback? onLongPress;
  final MiuixPressFeedbackType feedbackType;
  final Widget? child;

  @override
  State<AppCard> createState() => _AppCardState();
}

class _AppCardState extends State<AppCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final cardColors = widget.colors ?? MiuixCardDefaults.defaultColors(context);
    final shape = MiuixSquircleBorder(
      cornerRadius: widget.cornerRadius,
      enabled: widget.cornerRadius > 0,
    );
    final interactive = widget.onPressed != null || widget.onLongPress != null;
    final background = _hovered && interactive
        ? theme.colors.primaryContainer
        : cardColors.color;

    Widget content = Padding(
      padding: widget.insideMargin,
      child: widget.child,
    );
    content = MiuixContentColor(
      color: cardColors.contentColor,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        clipBehavior: Clip.antiAlias,
        decoration: ShapeDecoration(color: background, shape: shape),
        child: content,
      ),
    );

    if (interactive) {
      content = MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: MiuixPressable(
          onPressed: widget.onPressed,
          onLongPress: widget.onLongPress,
          feedbackType: widget.feedbackType,
          borderRadius: BorderRadius.circular(widget.cornerRadius),
          overlayColor: theme.colors.primary,
          child: content,
        ),
      );
    }
    return content;
  }
}

/// 可点击的自定义行：悬停时使用强调色容器背景，和 [AppCard] 保持一致。
///
/// 用于 [MiuixBasicComponent] 这类内部自带灰色 hover 的组件：外层负责
/// 点击与高亮，内层不再传 onClick，避免再叠一层灰色遮罩。
class AppHover extends StatefulWidget {
  const AppHover({
    super.key,
    required this.child,
    this.onTap,
    this.borderRadius,
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final BorderRadius? borderRadius;
  final bool enabled;

  @override
  State<AppHover> createState() => _AppHoverState();
}

class _AppHoverState extends State<AppHover> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final active = widget.enabled && widget.onTap != null;
    // 退出时渐隐到同色透明，避免 Color.lerp 经过透明黑产生灰色残影。
    final background = _hovered && active
        ? theme.colors.primaryContainer
        : theme.colors.primaryContainer.withValues(alpha: 0);

    final body = AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
      decoration: BoxDecoration(
        color: background,
        borderRadius: widget.borderRadius,
      ),
      child: widget.child,
    );

    if (!active) return body;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: body,
      ),
    );
  }
}

/// 全局 Miuix Snackbar 便捷入口。
///
/// 普通提示统一改为窗口顶部浮层：底部 Snackbar 会挡住底部导航按钮。
class MiuixToast {
  MiuixToast._();

  /// 由 main.dart 注入根导航 key，供顶部提示浮层使用。
  static GlobalKey<NavigatorState>? navigatorKey;

  /// 关闭当前顶部提示；页面切换时调用，避免提示跟到别的页面。
  static void dismiss() => _TopToast.dismiss();

  static void show(String msg, {String? actionLabel, VoidCallback? onAction}) {
    if (actionLabel == null) {
      _TopToast.show(msg);
      return;
    }
    final host = SnackbarRegistry.globalHost;
    if (actionLabel != null && onAction != null) {
      host.showSnackbar(msg, actionLabel: actionLabel).then((r) {
        if (r == MiuixSnackbarResult.actionPerformed) onAction();
      });
    } else {
      host.showSnackbar(msg);
    }
  }
}

/// 顶部提示浮层，显示在根 Navigator 的 Overlay 上。
class _TopToast {
  static OverlayEntry? _entry;

  static void show(String message) {
    final overlay = MiuixToast.navigatorKey?.currentState?.overlay;
    if (overlay == null) {
      SnackbarRegistry.globalHost.showSnackbar(message);
      return;
    }

    if (_entry?.mounted ?? false) {
      _entry!.remove();
    }
    _entry = null;

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (_) => _TopToastView(
        message: message,
        onDismissed: () {
          if (identical(_entry, entry)) {
            if (entry.mounted) entry.remove();
            _entry = null;
          }
        },
      ),
    );
    _entry = entry;
    overlay.insert(entry);
  }

  static void dismiss() {
    if (_entry?.mounted ?? false) {
      _entry!.remove();
    }
    _entry = null;
  }
}

class _TopToastView extends StatefulWidget {
  final String message;
  final VoidCallback onDismissed;

  const _TopToastView({
    required this.message,
    required this.onDismissed,
  });

  @override
  State<_TopToastView> createState() => _TopToastViewState();
}

class _TopToastViewState extends State<_TopToastView>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _opacity;
  late final Animation<double> _scale;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 160),
    );
    final curved = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    _opacity = curved;
    _scale = Tween<double>(begin: 0.94, end: 1).animate(curved);
    _controller.forward();
    _timer = Timer(const Duration(milliseconds: 1800), _dismiss);
  }

  void _dismiss() {
    if (!mounted) return;
    _controller.reverse().whenComplete(() {
      if (mounted) widget.onDismissed();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = MiuixTheme.of(context).brightness == Brightness.dark;
    return Positioned.fill(
      child: IgnorePointer(
        child: SafeArea(
          minimum: const EdgeInsets.only(top: 12),
          child: Align(
            alignment: Alignment.topCenter,
            child: FadeTransition(
              opacity: _opacity,
              child: ScaleTransition(
                scale: _scale,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 320),
                  margin: const EdgeInsets.symmetric(horizontal: 40),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xF21B1B21)
                        : const Color(0xF2333333),
                    borderRadius: BorderRadius.circular(14),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0x33000000),
                        blurRadius: 18,
                        offset: Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Text(
                    widget.message,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      height: 1.35,
                      decoration: TextDecoration.none,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 按钮内的 loading 内容。
///
/// 旧写法在 loading 时用 `Padding + 进度圈` 替换掉文字，内容尺寸从「文字」
/// 变成「14*2 + 圈」，按钮会因此变大变小。这里改为文字占位（透明）+
/// 进度圈居中叠加，Stack 尺寸始终由文字决定，按钮尺寸不变。
class MiuixLoadingSwitcher extends StatelessWidget {
  const MiuixLoadingSwitcher({
    super.key,
    required this.loading,
    required this.child,
    this.indicatorSize = 16,
    this.indicatorColor = Colors.white,
    this.indicator,
  });

  final bool loading;
  final Widget child;
  final double indicatorSize;
  final Color indicatorColor;
  final Widget? indicator;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.center,
      children: [
        Opacity(opacity: loading ? 0 : 1, child: child),
        if (loading)
          indicator ??
              MiuixCircularProgressIndicator(
                size: indicatorSize,
                colors: MiuixProgressIndicatorColors(
                  foregroundColor: indicatorColor,
                  disabledForegroundColor: indicatorColor,
                  backgroundColor: indicatorColor.withValues(alpha: 0.24),
                ),
              ),
      ],
    );
  }
}

/// 弹出层必备的 Material 祖先：Flutter 的 Text/TextField 在找不到
/// `Material` 祖先时会画出黄色双下划线（debug 兜底）。所有经 Overlay
/// 插入的内容都必须包一层，与库内 MiuixPopupHost 的 _MiuixHostedEntry、
/// MiuixOverlayDialog 的做法保持一致。
Widget _overlayMaterial(Widget child) => Material(
      type: MaterialType.transparency,
      child: child,
    );

/// 基于根级 [Overlay] 的命令式 Miuix 弹层。
///
/// 每个面板都建立自己的 `MiuixPopupScope + MiuixPopupHost`。这样内容里的
/// `MiuixOverlayDialog`/`MiuixOverlayBottomSheet` 会注册到实际可绘制的宿主，
/// 不会再落入无宿主的后备注册表，也不会出现双重 DialogLayout。
class MiuixOverlayPanel {
  MiuixOverlayPanel._();

  static OverlayEntry? _entry;
  static MiuixPopupRegistry? _registry;
  static Completer<void>? _closeCompleter;
  static Future<void>? _lastClosed;
  static bool _closing = false;
  static bool _removalScheduled = false;

  /// 最近一次弹层完全关闭的 Future（用于调用方等待关闭动画结束，避免关闭瞬间再次弹出）。
  static Future<void> get lastClosed =>
      _lastClosed ?? Future<void>.value();

  static Future<void> show({
    required BuildContext context,
    required Widget Function(BuildContext dialogContext) builder,
  }) {
    return showInOverlay(Overlay.of(context, rootOverlay: true), builder);
  }

  /// 没有可用页面 context 时（如原生窗口关闭回调），直接挂在 Navigator 的 Overlay 上。
  static Future<void> showInOverlay(
    OverlayState overlay,
    Widget Function(BuildContext dialogContext) builder,
  ) async {
    await _dismissActive();
    final completer = Completer<void>();
    _lastClosed = completer.future;
    final registry = MiuixPopupRegistry();
    late OverlayEntry entry;
    entry = OverlayEntry(
      opaque: false,
      builder: (overlayContext) => _overlayMaterial(
        MiuixPopupScope(
          registry: registry,
          establishRoot: true,
          child: MiuixPopupHost(
            registry: registry,
            child: Builder(builder: builder),
          ),
        ),
      ),
    );
    _entry = entry;
    _registry = registry;
    _closeCompleter = completer;
    _closing = false;
    _removalScheduled = false;
    registry.addListener(_registryChanged);
    overlay.insert(entry);
    await completer.future;
  }

  static void hide() {
    final registry = _registry;
    if (registry == null) {
      _removeActive();
      return;
    }
    _closing = true;
    final entries = registry.entries.toList();
    if (entries.isEmpty) {
      _removeActive();
      return;
    }
    for (final entry in entries) {
      entry.controller.dismiss();
    }
  }

  static Future<void> _dismissActive() async {
    if (_entry == null) return;
    final closeCompleter = _closeCompleter;
    hide();
    if (closeCompleter != null && !closeCompleter.isCompleted) {
      await closeCompleter.future;
    }
  }

  static void _registryChanged() {
    if (!_closing || _registry == null || !_registry!.isEmpty) return;
    if (_removalScheduled) return;
    _removalScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _removalScheduled = false;
      if (_closing && _registry != null && _registry!.isEmpty) {
        _removeActive();
      }
    });
  }

  static void _removeActive() {
    final entry = _entry;
    final registry = _registry;
    final completer = _closeCompleter;
    _entry = null;
    _registry = null;
    _closeCompleter = null;
    _closing = false;
    _removalScheduled = false;
    registry?.removeListener(_registryChanged);
    if (entry != null && entry.mounted) {
      entry.remove();
    }
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }
}

/// 弹窗去重：确认框/选择框同一时间只允许一个，避免连点或异步回调
/// 在同一帧内重复调用导致弹窗叠加、关闭后又被重新弹出。
bool _confirmDialogOpen = false;
bool _confirmDialogBusy = false;
bool _choiceDialogOpen = false;
bool _choiceDialogBusy = false;

/// 上一次 [miuixChoiceDialog] 是否因为已有弹窗而直接返回。
bool get miuixChoiceDialogWasBusy => _choiceDialogBusy;

/// 便捷确认对话框：返回 [Future<bool>]，true 表示用户确认。
Future<bool> confirmMiuix(
  BuildContext context, {
  required String title,
  required String content,
  String confirmText = '确定',
  bool danger = false,
}) async {
  final r = await confirmMiuixCheck(
    context,
    title: title,
    content: content,
    confirmText: confirmText,
    danger: danger,
  );
  return r.$1;
}

/// 带可勾选项的确认框：返回 (是否确认, 是否勾选)。
Future<(bool, bool)> confirmMiuixCheck(
  BuildContext context, {
  required String title,
  required String content,
  String checkText = '',
  bool checkInitial = false,
  String confirmText = '确定',
  bool danger = false,
}) async {
  if (_confirmDialogOpen) {
    _confirmDialogBusy = true;
    return (false, false);
  }
  _confirmDialogBusy = false;
  _confirmDialogOpen = true;
  final completer = Completer<(bool, bool)>();
  final closed = MiuixOverlayPanel.show(
    context: context,
    builder: (_) => _MiuixConfirmDialog(
      title: title,
      content: content,
      confirmText: confirmText,
      danger: danger,
      checkText: checkText,
      checkInitial: checkInitial,
      completer: completer,
    ),
  );
  final result = await completer.future;
  // 等遮罩关闭动画结束再释放防重入，避免关闭瞬间被再次触发导致弹窗重复
  try {
    await closed.timeout(const Duration(seconds: 5));
  } catch (_) {}
  _confirmDialogOpen = false;
  return result;
}

/// 确认框内容；挂载在 MiuixOverlayPanel 之上（MiuixOverlayDialog show:true）。
/// 仅在确认/取消或点遮罩关闭时返回。
class _MiuixConfirmDialog extends StatefulWidget {
  final String title;
  final String content;
  final String confirmText;
  final bool danger;
  final String checkText;
  final bool checkInitial;
  final Completer<(bool, bool)> completer;

  const _MiuixConfirmDialog({
    super.key,
    required this.title,
    required this.content,
    required this.confirmText,
    required this.danger,
    this.checkText = '',
    this.checkInitial = false,
    required this.completer,
  });

  @override
  State<_MiuixConfirmDialog> createState() => _MiuixConfirmDialogState();
}

class _MiuixConfirmDialogState extends State<_MiuixConfirmDialog> {
  bool _closed = false;
  late bool _checked = widget.checkInitial;

  void _finish(bool ok) {
    if (_closed) {
      // 兜底：重复点击时也要保证遮罩被移除，避免 overlay 残留导致整页点不动
      MiuixOverlayPanel.hide();
      return;
    }
    _closed = true;
    widget.completer.complete((ok, _checked));
    MiuixOverlayPanel.hide();
  }

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    final dangerColor = widget.danger ? AppColors.red : colors.primary;
    final confirmColors = MiuixButtonColors(
      color: dangerColor,
      disabledColor: dangerColor,
      contentColor: Colors.white,
      disabledContentColor: Colors.white,
    );
    return MiuixOverlayDialog(
      show: true,
      onDismissRequest: () => _finish(false),
      title: widget.title,
      content: MiuixDismissScope(
        onDismissRequest: () => _finish(false),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MiuixText(
              widget.content,
              textAlign: TextAlign.center,
              color: colors.onSurfaceSecondary,
              fontSize: 14,
            ),
            if (widget.checkText.isNotEmpty) ...[
              const SizedBox(height: 16),
              MiuixPressable(
                onPressed: () => setState(() => _checked = !_checked),
                borderRadius: BorderRadius.circular(10),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  child: Row(
                    children: [
                      MiuixCheckbox(
                        value: _checked,
                        onChanged: (v) => setState(() => _checked = v ?? !_checked),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: MiuixText(
                          widget.checkText,
                          color: colors.onSurfaceSecondary,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: MiuixTextButton(
                    '取消',
                    onPressed: () => _finish(false),
                    insideMargin: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: MiuixTextButton(
                    widget.confirmText,
                    onPressed: () => _finish(true),
                    colors: confirmColors,
                    insideMargin: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Miuix 底部操作菜单（替代 showModalBottomSheet + ListTile）。
/// 内容由 [MiuixActionItem] 组成；返回后由调用方决定关闭方式。
class MiuixActionSheet {
  MiuixActionSheet._();

  /// 弹出底部操作单。返回所选动作值；取消返回 null。
  /// [actions] 为 (icon, text, value, {color}) 列表。
  ///
  /// 与对话框共用 MiuixOverlayPanel 的独立 popup host，避免多个根级遮罩
  /// 互相覆盖并拦截按钮点击。
  static Future<T?> show<T>(
    BuildContext context, {
    required String title,
    required List<({IconData icon, String text, T value, Color? color})> actions,
  }) {
    final completer = Completer<T?>();
    // 弹出后立即返回 future；关闭时由 _showImpl 里的 onDismissFinished/onPick
    // 完成 completer（异步调用不阻塞调用方，也不 await）。
    _showImpl(context, title: title, actions: actions, completer: completer);
    return completer.future;
  }

  static Future<void> _showImpl<T>(
    BuildContext context, {
    required String title,
    required List<({IconData icon, String text, T value, Color? color})> actions,
    required Completer<T?> completer,
  }) async {
    await MiuixOverlayPanel.show(
      context: context,
      builder: (_) => MiuixOverlayBottomSheet(
        show: true,
        title: title,
        allowDismiss: true,
        onDismissRequest: () => MiuixOverlayPanel.hide(),
        onDismissFinished: () {
          if (!completer.isCompleted) completer.complete(null);
        },
        content: MiuixActionSheetView(
          title: title,
          actions: actions,
          onPick: (v) {
            if (!completer.isCompleted) completer.complete(v);
            MiuixOverlayPanel.hide();
          },
        ),
      ),
    );
    if (!completer.isCompleted) completer.complete(null);
  }
}

/// 底部操作单内容。行间用主题分隔线隔开；文字/图标默认取
/// `onSurfaceContainer`（明暗自适应，暗色下不再是黑字）。
class MiuixActionSheetView<T> extends StatelessWidget {
  final String title;
  final List<({IconData icon, String text, T value, Color? color})> actions;
  final ValueChanged<T>? onPick;

  const MiuixActionSheetView({
    super.key,
    required this.title,
    required this.actions,
    this.onPick,
  });

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 4),
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0)
            MiuixHorizontalDivider(
                color: colors.dividerLine.withValues(alpha: 0.6)),
          MiuixPressable(
            onPressed: onPick == null ? null : () => onPick!(actions[i].value),
            borderRadius: BorderRadius.circular(10),
            feedbackType: MiuixPressFeedbackType.sink,
            child: Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
              child: Row(
                children: [
                  MiuixIcon(
                      icon: actions[i].icon,
                      size: 22,
                      tint: actions[i].color ?? colors.onSurfaceContainer),
                  const SizedBox(width: 16),
                  Expanded(
                    child: MiuixText(actions[i].text,
                        fontSize: 15,
                        color: actions[i].color ?? colors.onSurfaceContainer),
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
      ],
    );
  }
}

/// 带单行输入的确认框（重命名/新建文件夹/下载目录等）。
/// 返回 [Future<String?>]：确认返回输入文本（已 trim），取消/关闭返回 null。
Future<String?> miuixInputDialog(
  BuildContext context, {
  required String title,
  String? hint,
  String confirmText = '确定',
  String initialText = '',
}) async {
  final completer = Completer<String?>();
  final closed = MiuixOverlayPanel.show(
    context: context,
    builder: (_) => _MiuixInputDialog(
      title: title,
      hint: hint,
      confirmText: confirmText,
      initialText: initialText,
      completer: completer,
    ),
  );
  final result = await completer.future;
  // 等遮罩关闭动画结束再返回，避免调用方在关闭瞬间再次触发
  try {
    await closed.timeout(const Duration(seconds: 5));
  } catch (_) {}
  return result;
}

class _MiuixInputDialog extends StatefulWidget {
  final String title;
  final String? hint;
  final String confirmText;
  final String initialText;
  final Completer<String?> completer;

  const _MiuixInputDialog({
    super.key,
    required this.title,
    required this.hint,
    required this.confirmText,
    required this.initialText,
    required this.completer,
  });

  @override
  State<_MiuixInputDialog> createState() => _MiuixInputDialogState();
}

class _MiuixInputDialogState extends State<_MiuixInputDialog> {
  late final TextEditingController _field =
      TextEditingController(text: widget.initialText);
  bool _closed = false;

  @override
  void dispose() {
    _field.dispose();
    super.dispose();
  }

  void _finish(String? value) {
    if (_closed) return;
    _closed = true;
    widget.completer.complete(value);
    MiuixOverlayPanel.hide();
  }

  @override
  Widget build(BuildContext context) {
    return MiuixOverlayDialog(
      show: true,
      title: widget.title,
      onDismissRequest: () => _finish(null),
      content: MiuixDismissScope(
        onDismissRequest: () => _finish(null),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MiuixLabelField(
              controller: _field,
              label: widget.hint ?? widget.title,
              singleLine: true,
              autofocus: true,
              onSubmitted: (_) =>
                  _finish(_field.text.trim().isEmpty ? null : _field.text.trim()),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: MiuixTextButton(
                    '取消',
                    onPressed: () => _finish(null),
                    insideMargin: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: MiuixTextButton(
                    widget.confirmText,
                    onPressed: () => _finish(
                        _field.text.trim().isEmpty ? null : _field.text.trim()),
                    insideMargin: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 单选列表选择框（线程数/并发数/关闭方式等），替代旧 `SimpleDialog`。
/// 返回所选值 [T]；取消返回 null。
Future<T?> miuixChoiceDialog<T>(
  BuildContext context, {
  required String title,
  required List<T> options,
  required String Function(T) labelOf,
  required T current,
  String? hint,
}) async {
  if (_choiceDialogOpen) {
    _choiceDialogBusy = true;
    return null;
  }
  _choiceDialogBusy = false;
  _choiceDialogOpen = true;
  final completer = Completer<T?>();
  final closed = MiuixOverlayPanel.show(
    context: context,
    builder: (_) => _MiuixChoiceDialog(
      title: title,
      options: options,
      labelOf: labelOf,
      current: current,
      hint: hint,
      completer: completer,
    ),
  );
  final result = await completer.future;
  // 等遮罩关闭动画结束再释放防重入，避免关闭瞬间被再次触发导致弹窗重复
  try {
    await closed.timeout(const Duration(seconds: 5));
  } catch (_) {}
  _choiceDialogOpen = false;
  return result;
}

class _MiuixChoiceDialog<T> extends StatefulWidget {
  final String title;
  final List<T> options;
  final String Function(T) labelOf;
  final T current;
  final String? hint;
  final Completer<T?> completer;

  const _MiuixChoiceDialog({
    super.key,
    required this.title,
    required this.options,
    required this.labelOf,
    required this.current,
    required this.hint,
    required this.completer,
  });

  @override
  State<_MiuixChoiceDialog<T>> createState() => _MiuixChoiceDialogState<T>();
}

class _MiuixChoiceDialogState<T> extends State<_MiuixChoiceDialog<T>> {
  bool _closed = false;

  void _finish(T? value) {
    if (_closed) return;
    _closed = true;
    widget.completer.complete(value);
    MiuixOverlayPanel.hide();
  }

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return MiuixOverlayDialog(
      show: true,
      title: widget.title,
      onDismissRequest: () => _finish(null),
      content: MiuixDismissScope(
        onDismissRequest: () => _finish(null),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.hint != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: MiuixText(
                  widget.hint!,
                  color: AppColors.orange,
                  fontSize: 12,
                  textAlign: TextAlign.center,
                ),
              ),
            for (final o in widget.options)
              MiuixPressable(
                onPressed: () => _finish(o),
                borderRadius: BorderRadius.circular(10),
                feedbackType: MiuixPressFeedbackType.sink,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                  child: Row(
                    children: [
                      MiuixIcon(
                        icon: o == widget.current
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_off_rounded,
                        size: 20,
                        tint: o == widget.current
                            ? colors.primary
                            : colors.onSurfaceSecondary,
                      ),
                      const SizedBox(width: 12),
                      MiuixText(widget.labelOf(o),
                          fontSize: 14, color: colors.onSurfaceContainer),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}

/// 状态角标（普通胶囊），风格对齐 MiuixBadge。
Widget MiuixStatusChip(String text, Color color) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(12),
    ),
    child: MiuixText(text, fontSize: 11, color: color),
  );
}

/// 筛选 Tab（Miuix 风格胶囊）。
Widget MiuixFilterTabs({
  required List<String> tabs,
  required int selectedIndex,
  required ValueChanged<int> onSelected,
}) {
  return MiuixTabRow(
    tabs: tabs,
    selectedTabIndex: selectedIndex,
    onTabSelected: onSelected,
  );
}

/// 阻塞式进度弹窗已移除：删除进度改为选栏内联显示，避免与 MiuixOverlayPanel 遮罩混用。

/// 网盘目录加载失败时的操作区：重试 + 重新登录
Widget driveErrorAction({
  required VoidCallback onRetry,
  required VoidCallback onRelogin,
}) {
  return Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      MiuixTextButton('重试', onPressed: onRetry),
      const SizedBox(width: 4),
      MiuixTextButton('重新登录', onPressed: onRelogin),
    ],
  );
}
