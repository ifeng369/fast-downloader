import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_miuix/miuix.dart';

import 'core/auto_updater.dart';
import 'core/bt_tracker_updater.dart';
import 'core/gopeed/gopeed_boot.dart';
import 'core/gopeed/gopeed_models.dart';
import 'core/notify/download_notifier.dart';
import 'core/update_checker.dart';
import 'pages/downloads/downloads_page.dart';
import 'pages/drive/drive_hub_page.dart';
import 'pages/me/me_page.dart';
import 'pages/parse/parse_page.dart';
import 'state/aliyun_state.dart';
import 'state/app_state.dart';
import 'state/c139_state.dart';
import 'state/tianyi_state.dart';
import 'state/download_manager.dart';
import 'state/netdisk123_state.dart';
import 'state/share_inbox.dart';
import 'state/uc_state.dart';
import 'state/upload_manager.dart';
import 'state/weiyun_state.dart';
import 'state/xunlei_state.dart';
import 'theme/app_theme.dart';
import 'theme/yunget_tokens.dart';
import 'utils/app_logger.dart';
import 'utils/format.dart';
import 'widgets/miuix_common.dart';

class QuarkLiteApp extends StatefulWidget {
  final GlobalKey<NavigatorState>? navigatorKey;

  const QuarkLiteApp({super.key, this.navigatorKey});

  @override
  State<QuarkLiteApp> createState() => _QuarkLiteAppState();
}

class _QuarkLiteAppState extends State<QuarkLiteApp>
    with WidgetsBindingObserver {
  final MiuixSnackbarHostState _snackbarHost = MiuixSnackbarHostState();
  bool _ready = false;
  String? _bootError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bootstrap();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从浏览器「分享」回到前台时，原生侧可能刚收到 ACTION_SEND
    if (state == AppLifecycleState.resumed) {
      unawaited(_consumeSharedText());
      // 从「安装未知应用」授权页返回后，继续安装更新包
      unawaited(AutoUpdater.retryPendingInstall());
      // 后台返回后恢复下载引擎与轮询，避免任务中断/页面重置
      unawaited(_resumeDownloads());
    }
  }

  Future<void> _resumeDownloads() async {
    try {
      await GopeedEngine.ensureStarted();
    } catch (_) {}
    try {
      DownloadManager.I.startPolling();
    } catch (_) {}
  }

  void _minimizeToBackground() {
    if (kIsWeb) return;
    if (Platform.isAndroid) {
      try {
        FlutterForegroundTask.minimizeApp();
      } catch (_) {}
    }
  }

  /// 取走原生侧暂存的分享文本并交给解析页
  Future<void> _consumeSharedText() async {
    try {
      final text = await AppState.I.takeSharedText();
      if (text != null) ShareInbox.push(text);
    } catch (_) {}
  }

  Future<void> _bootstrap() async {
    await AppLogger.I.init();
    AppLogger.I.i('app', '应用启动 bootstrap 开始');
    try {
      await DownloadNotifier.init().timeout(const Duration(seconds: 10));
    } catch (_) {}
    try {
      await AppState.I.init().timeout(const Duration(seconds: 10));
    } catch (e) {
      _bootError = e.toString();
      AppLogger.I.e('app', 'AppState 初始化失败: $e');
    }
    unawaited(XunleiState.I.init());
    unawaited(UcState.I.init());
    unawaited(Netdisk123State.I.init());
    unawaited(C139State.I.init());
    unawaited(AliyunState.I.init());
    unawaited(TianyiState.I.init());
    unawaited(WeiyunState.I.init());
    unawaited(AutoUpdater.init(currentVersion: UpdateChecker.currentVersion));
    unawaited(_bootEngine());
    DownloadManager.I.startPolling();
    if (mounted) {
      setState(() => _ready = true);
      // 冷启动：可能是从浏览器「分享」进来的
      unawaited(_consumeSharedText());
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        // 启动后异步检测更新：延迟一小会儿，避免和首屏加载/引擎启动抢网络
        await Future<void>.delayed(const Duration(seconds: 3));
        if (!mounted) return;
        unawaited(UpdateChecker.checkAndPrompt(context));
      });
    }
  }

  Future<void> _bootEngine() async {
    try {
      await GopeedEngine.start();
      final client = GopeedEngine.client;
      final dir = await AppState.I.effectiveDownloadDir();
      await client.updateConfig(
        downloadDir: dir,
        maxRunning: AppState.I.maxRunning,
        connections: AppState.I.connectionBudget,
      );
      unawaited(BtTrackerUpdater.refreshAndApply());
    } catch (e) {
      AppLogger.I.e('app', '后台启动引擎失败: $e');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    DownloadManager.I.stopPolling();
    _snackbarHost.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 全局 Snackbar：供 pages 通过 MiuixToast.show(context, msg) 调用
    SnackbarRegistry.globalHost = _snackbarHost;
    final mode = AppState.I.themeMode;
    final isDark = switch (mode) {
      'light' => false,
      'dark' => true,
      _ => null, // system：跟随系统亮度
    };
    return MiuixThemeController(
      colorSchemeMode: MiuixColorSchemeMode.monetSystem,
      keyColor: AppColors.accent,
      isDark: isDark,
      textStyles: _appTextStyles,
      child: MaterialApp(
        title: 'fast-downloader',
        debugShowCheckedModeBanner: false,
        navigatorKey: widget.navigatorKey,
        navigatorObservers: [_ToastRouteObserver()],
        // Material 主题提供文字/转场基座 + 暗色模式；Miuix 配色由外层跟随系统
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        builder: (context, child) {
          // 全局兜底：所有 Text / EditableText 继承 decoration:none，彻底消除黄色下划线
          final base = Theme.of(context).textTheme.bodyMedium ?? const TextStyle(fontSize: 14);
          return DefaultTextStyle(
            style: base.copyWith(decoration: TextDecoration.none, decorationColor: Colors.transparent, decorationStyle: TextDecorationStyle.solid),
            child: MediaQuery(
              data: MediaQuery.of(context),
              child: Material(
                type: MaterialType.transparency,
                child: child!,
              ),
            ),
          );
        },
        home: _ready
            ? PopScope(
                canPop: false,
                onPopInvokedWithResult: (didPop, result) {
                  if (didPop) return;
                  // 先退出当前页签内容区里压栈的页面（如网盘），再最小化
                  final contentNav = activeContentNavigatorKey.currentState;
                  if (contentNav != null && contentNav.canPop()) {
                    contentNav.pop();
                    return;
                  }
                  _minimizeToBackground();
                },
                child: RootPage(snackbarHost: _snackbarHost),
              )
            : _BootView(error: _bootError, snackbarHost: _snackbarHost),
      ),
    );
  }
}

/// 全局 Snackbar 注册表：让业务代码不依赖页面直接拿到 host。
/// 全局文本样式：跟随系统默认字体，不含任何装饰（下划线等），
/// 供 MiuixThemeController 注入，消除个别平台出现的默认下划线。
final MiuixTextStyles _appTextStyles = MiuixTextStyles(
  main: const TextStyle(fontSize: 17, decoration: TextDecoration.none, decorationColor: Colors.transparent),
  paragraph: const TextStyle(fontSize: 17, height: 1.2, decoration: TextDecoration.none, decorationColor: Colors.transparent),
  body1: const TextStyle(fontSize: 16, decoration: TextDecoration.none, decorationColor: Colors.transparent),
  body2: const TextStyle(fontSize: 14, decoration: TextDecoration.none, decorationColor: Colors.transparent),
  button: const TextStyle(fontSize: 17, decoration: TextDecoration.none, decorationColor: Colors.transparent),
  footnote1: const TextStyle(fontSize: 13, decoration: TextDecoration.none, decorationColor: Colors.transparent),
  footnote2: const TextStyle(fontSize: 11, decoration: TextDecoration.none, decorationColor: Colors.transparent),
  headline1: const TextStyle(fontSize: 17, decoration: TextDecoration.none, decorationColor: Colors.transparent),
  headline2: const TextStyle(fontSize: 16, decoration: TextDecoration.none, decorationColor: Colors.transparent),
  subtitle: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, decoration: TextDecoration.none, decorationColor: Colors.transparent),
  title1: const TextStyle(fontSize: 32, decoration: TextDecoration.none, decorationColor: Colors.transparent),
  title2: const TextStyle(fontSize: 24, decoration: TextDecoration.none, decorationColor: Colors.transparent),
  title3: const TextStyle(fontSize: 20, decoration: TextDecoration.none, decorationColor: Colors.transparent),
  title4: const TextStyle(fontSize: 18, decoration: TextDecoration.none, decorationColor: Colors.transparent),
);

class SnackbarRegistry {
  SnackbarRegistry._();
  static MiuixSnackbarHostState globalHost = MiuixSnackbarHostState();
}

/// 内容区中「当前页签」的嵌套导航器：
/// 每个页签各自保留一条路由栈，进入网盘/文件夹后再切到其他页签，
/// 切回来仍停留在原来的路径（左侧导航栏也始终可见）。
GlobalKey<NavigatorState> activeContentNavigatorKey = GlobalKey<NavigatorState>();

/// 路由切换时关掉顶部提示，保证提示只停留在触发操作的那个页面。
class _ToastRouteObserver extends NavigatorObserver {
  _ToastRouteObserver();

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    MiuixToast.dismiss();
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    MiuixToast.dismiss();
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    MiuixToast.dismiss();
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    MiuixToast.dismiss();
  }
}

class _BootView extends StatelessWidget {
  final String? error;
  final MiuixSnackbarHostState snackbarHost;

  const _BootView({this.error, required this.snackbarHost});

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: MiuixScaffold(
        snackbarHost: MiuixSnackbarHost(state: snackbarHost),
        content: (_) => Center(
          child: error == null
              ? const MiuixCircularProgressIndicator()
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const MiuixIcon(
                        icon: Icons.error_outline,
                        tint: AppColors.red,
                        size: 48),
                    const SizedBox(height: 16),
                    MiuixText('下载引擎启动失败',
                        fontSize: 16, fontWeight: FontWeight.w600),
                    const SizedBox(height: 8),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 32),
                      child: MiuixText(
                        error!,
                        textAlign: TextAlign.center,
                        color: MiuixTheme.of(context).colors.onSurfaceSecondary,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class RootPage extends StatefulWidget {
  final MiuixSnackbarHostState snackbarHost;

  const RootPage({super.key, required this.snackbarHost});

  @override
  State<RootPage> createState() => _RootPageState();
}

class _RootPageState extends State<RootPage> {
  int _index = 0;

  /// 每个页签独立的嵌套导航器：切换页签时各自保留路由栈，
  /// 从网盘进入文件夹再切到「下载」，切回「网盘」仍停留在原目录。
  final List<GlobalKey<NavigatorState>> _tabNavKeys =
      List<GlobalKey<NavigatorState>>.generate(4, (_) => GlobalKey<NavigatorState>());
  final _ToastRouteObserver _contentObserver = _ToastRouteObserver();

  static const _pages = [
    ParsePage(),
    DriveHubPage(),
    DownloadsPage(),
    MePage(),
  ];

  @override
  void initState() {
    super.initState();
    activeContentNavigatorKey = _tabNavKeys[0];
    ShareInbox.tabRequest.addListener(_onTabRequest);
  }

  @override
  void dispose() {
    ShareInbox.tabRequest.removeListener(_onTabRequest);
    super.dispose();
  }

  /// 切页签：只切换显示层，保留各页签自己的路由栈；
  /// 再次点击当前页签才回到该页签的根页面。
  void _selectTab(int i) {
    MiuixToast.dismiss();
    if (i == _index) {
      final nav = _tabNavKeys[i].currentState;
      if (nav != null && nav.canPop()) {
        nav.popUntil((route) => route.isFirst);
      }
      return;
    }
    setState(() => _index = i);
    activeContentNavigatorKey = _tabNavKeys[i];
  }

  /// 外部（分享接收）请求切换页签
  void _onTabRequest() {
    final i = ShareInbox.tabRequest.value;
    if (i != _index && mounted) {
      MiuixToast.dismiss();
      setState(() => _index = i);
      activeContentNavigatorKey = _tabNavKeys[i];
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = isDark ? YunGetColors.accentDark : YunGetColors.accentLight;
    final surface = isDark ? YunGetColors.surfaceDark : YunGetColors.surfaceLight;
    final onSurfaceVariant =
        isDark ? YunGetColors.onSurfaceVariantDark : YunGetColors.onSurfaceVariantLight;
    final outlineVariant =
        isDark ? YunGetColors.outlineVariantDark : YunGetColors.outlineVariantLight;

    final yungetBg = isDark ? YunGetColors.backgroundDark : YunGetColors.backgroundLight;
    return MiuixScaffold(
      containerColor: yungetBg,
      snackbarHost: MiuixSnackbarHost(state: widget.snackbarHost),
      content: (_) => LayoutBuilder(
      builder: (context, constraints) {
        final useRail = usesNavigationRail(
          constraints.maxWidth,
          constraints.maxHeight,
        );
        final navItems = const [
          (Icons.link_rounded, '解析'),
          (Icons.folder_rounded, '网盘'),
          (Icons.download_rounded, '下载'),
          (Icons.person_outline_rounded, '我的'),
        ];

        // IndexedStack 保留所有页签状态，切换 Tab 不会重置页面（等价 SaveableStateHolder）
        final content = IndexedStack(index: _index, children: _pages);

        if (useRail) {
          return Material(
            type: MaterialType.transparency,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Row(
                  children: [
                    NavigationRail(
                      selectedIndex: _index,
                      onDestinationSelected: _selectTab,
                      backgroundColor: surface,
                      indicatorColor: primary.withValues(alpha: 0.12),
                      selectedIconTheme: IconThemeData(color: primary),
                      unselectedIconTheme: IconThemeData(color: onSurfaceVariant),
                      selectedLabelTextStyle: TextStyle(color: primary, fontWeight: FontWeight.w600),
                      unselectedLabelTextStyle: TextStyle(color: onSurfaceVariant),
                      labelType: NavigationRailLabelType.all,
                      // 让第一个导航项与右侧页面大标题（PageTitleSliver 顶部 20 内边距）对齐
                      leading: const SizedBox(height: 12),
                      destinations: [
                        for (var i = 0; i < navItems.length; i++)
                          NavigationRailDestination(
                            icon: _navIcon(i, navItems[i].$1, false),
                            selectedIcon: _navIcon(i, navItems[i].$1, true),
                            label: Text(navItems[i].$2),
                          ),
                      ],
                    ),
                    VerticalDivider(width: 1, color: outlineVariant),
                    Expanded(child: _buildTabStack()),
                  ],
                ),
                if (defaultTargetPlatform == TargetPlatform.windows)
                  _WindowsStatusCorner(bottom: 12, showVersion: useRail),
              ],
            ),
          );
        }

        return Material(
          type: MaterialType.transparency,
          child: Scaffold(
            backgroundColor: Colors.transparent,
            body: Stack(
              fit: StackFit.expand,
              children: [
                content,
                if (defaultTargetPlatform == TargetPlatform.windows)
                  _WindowsStatusCorner(bottom: 12, showVersion: useRail),
              ],
            ),
            bottomNavigationBar: Container(
              decoration: const BoxDecoration(
                border: Border(
                  top: BorderSide(color: Color(0xFFD8E0E6), width: 1),
                ),
              ),
              child: NavigationBar(
                selectedIndex: _index,
                onDestinationSelected: _selectTab,
                backgroundColor: surface,
                indicatorColor: primary.withValues(alpha: 0.12),
                destinations: [
                  for (var i = 0; i < navItems.length; i++)
                    NavigationDestination(
                      icon: _navIcon(i, navItems[i].$1, false),
                      selectedIcon: _navIcon(i, navItems[i].$1, true),
                      label: navItems[i].$2,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
  }

  /// 内容区：四个页签各自一个 Navigator，所有 push（网盘、登录页、分享页）
  /// 都落在当前页签的栈里，切换页签只换 IndexedStack 的下标，不销毁路由。
  Widget _buildTabStack() {
    return IndexedStack(
      index: _index,
      children: [
        for (var i = 0; i < _pages.length; i++)
          Navigator(
            key: _tabNavKeys[i],
            observers: [_contentObserver],
            onGenerateRoute: (settings) => MaterialPageRoute<void>(
              settings: settings,
              builder: (_) => _pages[i],
            ),
          ),
      ],
    );
  }

  Widget _navIcon(int index, IconData icon, bool selected) {
    if (index != 3) return Icon(icon);
    return ListenableBuilder(
      listenable: UploadManager.I,
      builder: (context, _) => Stack(
        clipBehavior: Clip.none,
        children: [
          Icon(icon),
          if (UploadManager.I.hasActive)
            Positioned(
              right: -4,
              top: -4,
              child: Container(
                width: 9,
                height: 9,
                decoration: BoxDecoration(
                  color: AppColors.red,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 1.5),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Windows 左下角状态：下载速度 + 版本号。
/// 版本号固定在底部；有下载速度时，速度显示在版本号上方 5 行处。
class _WindowsStatusCorner extends StatelessWidget {
  final double bottom;
  final bool showVersion;

  const _WindowsStatusCorner({
    required this.bottom,
    this.showVersion = true,
  });

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return Positioned(
      left: 14,
      bottom: bottom,
      child: IgnorePointer(
        child: ListenableBuilder(
          listenable: DownloadManager.I,
          builder: (context, _) {
            final running = DownloadManager.I.tasks
                .where((task) => task.status == GopeedStatus.running)
                .toList();
            final speed =
                running.fold<int>(0, (sum, task) => sum + task.speed);
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (running.isNotEmpty) ...[
                  MiuixText(
                    formatSpeed(speed),
                    fontSize: 11,
                    textAlign: TextAlign.center,
                    color: colors.primary,
                  ),
                  if (showVersion)
                    // 与版本号之间留两行间距。
                    const SizedBox(height: 28),
                ],
                if (showVersion)
                  MiuixText(
                    'v${UpdateChecker.currentVersion}',
                    fontSize: 11,
                    textAlign: TextAlign.center,
                    color: colors.onSurfaceSecondary,
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _AnimatedPageView extends StatelessWidget {
  final int index;
  final List<Widget> children;

  const _AnimatedPageView({required this.index, required this.children});

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        for (var i = 0; i < children.length; i++)
          AnimatedOpacity(
            opacity: i == index ? 1 : 0,
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeOutCubic,
            child: AnimatedSlide(
              offset: i == index ? Offset.zero : const Offset(0, 0.04),
              duration: const Duration(milliseconds: 280),
              curve: Curves.easeOutCubic,
              child: IgnorePointer(
                ignoring: i != index,
                child: TickerMode(
                  enabled: i == index,
                  child: children[i],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ActiveDot extends StatelessWidget {
  const _ActiveDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        color: AppColors.red,
        shape: BoxShape.circle,
        border: Border.all(color: AppColors.bottomBar, width: 1.5),
      ),
    );
  }
}

class _MiuixBottomBar extends StatelessWidget {
  final int index;
  final ValueChanged<int> onTap;

  const _MiuixBottomBar({required this.index, required this.onTap});

  Widget _tabIcon(int i, IconData icon) {
    // 上传已移到「我的」页：有上传任务时在「我的」上显示小红点
    if (i != 3) return MiuixIcon(icon: icon, size: 26);
    return ListenableBuilder(
      listenable: UploadManager.I,
      builder: (context, _) => Stack(
        clipBehavior: Clip.none,
        children: [
          MiuixIcon(icon: icon, size: 26),
          if (UploadManager.I.hasActive)
            const Positioned(
              right: -4,
              top: -4,
              child: _ActiveDot(),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final items = [
      (Icons.link_rounded, '解析'),
      (Icons.folder_rounded, '网盘'),
      (Icons.download_rounded, '下载'),
      (Icons.person_outline_rounded, '我的'),
    ];
    return MiuixNavigationBar(
      children: [
        for (var i = 0; i < items.length; i++)
          MiuixNavigationBarItem(
            selected: i == index,
            onPressed: () => onTap(i),
            icon: _tabIcon(i, items[i].$1),
            label: items[i].$2,
          ),
      ],
    );
  }
}
