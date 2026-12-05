import 'package:flutter/material.dart';
import 'package:flutter/widgets.dart';

import 'yunget_tokens.dart';

/// 应用颜色表 — 细节配色（辅助 Miuix 主题的少数强调色）。
///
/// 主体颜色一律取自 `MiuixTheme.of(context).colors`；这里仅保留与原有配色
/// 语义一致的常量，供不方便读取主题的绘制/角标使用。
class AppColors {
  // YunGet / Astryx palette (light). Dark mode uses YunGetColors.*Dark at runtime.
  static const bg = Color(0xFFF3F5F8);
  static const card = Color(0xFFFFFFFF);
  static const cardLight = Color(0xFFE7EDF1);
  static const accent = Color(0xFF2156A3);
  static const accentDeep = Color(0xFFE0EBFC);
  static const textPrimary = Color(0xFF0A1317);
  static const textSecondary = Color(0xFF4E606F);
  static const divider = Color(0xFFD8E0E6);
  static const green = Color(0xFF176946);
  static const orange = Color(0xFFE4623C);
  static const red = Color(0xFFB32637);
  static const bottomBar = Color(0xFFFFFFFF);

  @Deprecated('UI 已全量迁移到 Miuix 主题，AppColors 仅保留细节常量')
  static void apply(UIStyle _) {}
}

// 兼容存根：迁移前的双主题符号，避免历史引用报错。新代码不应使用。
enum UIStyle {
  dark,
  miuix;

  bool get isMiuix => this == UIStyle.miuix;
}

class MiuixColorBridge {
  const MiuixColorBridge();
  Color get seedColor => AppColors.accent;
}

class AppStyleState extends ChangeNotifier {
  AppStyleState._();
  static AppStyleState? _instance;
  static AppStyleState get I => _instance ??= AppStyleState._();

  UIStyle get style => UIStyle.miuix;

  Future<void> init() async {}
  Future<void> setStyle(UIStyle _) async {}
}

/// Miuix 风格页转场：新页面自右下向左上淡入 + 轻微缩放，返回时逆向收束，
/// 复刻 HyperOS 的应用切换过渡。
class MiuixPageTransitionsBuilder extends PageTransitionsBuilder {
  const MiuixPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (route.isFirst) return child;
    final curved = CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    final slide = Tween<Offset>(
      begin: const Offset(0.04, 0.02),
      end: Offset.zero,
    ).animate(curved);
    final fade = Tween<double>(begin: 0.0, end: 1.0).animate(curved);
    final scale = Tween<double>(begin: 0.98, end: 1.0).animate(curved);
    // 下层页面轻微后移淡出，形成视差返回感
    final prev = Tween<double>(begin: 1.0, end: 0.96).animate(
      CurvedAnimation(
        parent: secondaryAnimation,
        curve: Curves.easeOutCubic,
      ),
    );
    return Stack(
      fit: StackFit.passthrough,
      children: [
        // 下层页面
        if (prev.value < 1.0)
          Positioned.fill(
            child: IgnorePointer(
              child: Opacity(
                opacity: 1.0 - secondaryAnimation.value * 0.4,
                child: Transform.scale(scale: prev.value, child: child),
              ),
            ),
          ),
        Transform.translate(
          offset: slide.value,
          child: Opacity(opacity: fade.value, child: child),
        ),
      ],
    );
  }
}

class AppTheme {
  /// 构建 Material 主题基座（明/暗共用）。
  /// 颜色/外观由外层 Miuix 主题主导，此处仅配置转场、文字与基础色标，
  /// 使 `MaterialPageRoute` 运行时稳定可用。
  static ThemeData _base(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: dark ? YunGetColors.backgroundDark : YunGetColors.backgroundLight,
      colorScheme: dark
          ? ColorScheme.dark(
              primary: YunGetColors.accentDark,
              onPrimary: YunGetColors.onAccentDark,
              primaryContainer: YunGetColors.accentContainerDark,
              onPrimaryContainer: YunGetColors.onAccentContainerDark,
              secondary: YunGetColors.secondaryDark,
              secondaryContainer: YunGetColors.secondaryContainerDark,
              onSecondaryContainer: YunGetColors.onSurfaceVariantDark,
              tertiary: YunGetColors.successDark,
              tertiaryContainer: YunGetColors.successContainerDark,
              onTertiaryContainer: YunGetColors.onSurfaceDark,
              error: YunGetColors.errorDark,
              errorContainer: YunGetColors.errorContainerDark,
              onErrorContainer: YunGetColors.onSurfaceDark,
              surface: YunGetColors.surfaceDark,
              onSurface: YunGetColors.onSurfaceDark,
              surfaceContainerHighest: YunGetColors.surfaceVariantDark,
              onSurfaceVariant: YunGetColors.onSurfaceVariantDark,
              outline: YunGetColors.outlineDark,
              outlineVariant: YunGetColors.outlineVariantDark,
              scrim: YunGetColors.scrimDark,
            )
          : ColorScheme.light(
              primary: YunGetColors.accentLight,
              onPrimary: YunGetColors.onAccentLight,
              primaryContainer: YunGetColors.accentContainerLight,
              onPrimaryContainer: YunGetColors.onAccentContainerLight,
              secondary: YunGetColors.secondaryLight,
              secondaryContainer: YunGetColors.secondaryContainerLight,
              onSecondaryContainer: YunGetColors.onSurfaceVariantLight,
              tertiary: YunGetColors.successLight,
              tertiaryContainer: YunGetColors.successContainerLight,
              onTertiaryContainer: YunGetColors.onSurfaceLight,
              error: YunGetColors.errorLight,
              errorContainer: YunGetColors.errorContainerLight,
              onErrorContainer: YunGetColors.onSurfaceLight,
              surface: YunGetColors.surfaceLight,
              onSurface: YunGetColors.onSurfaceLight,
              surfaceContainerHighest: YunGetColors.surfaceVariantLight,
              onSurfaceVariant: YunGetColors.onSurfaceVariantLight,
              outline: YunGetColors.outlineLight,
              outlineVariant: YunGetColors.outlineVariantLight,
              scrim: YunGetColors.scrimLight,
            ),
      // 跟随系统默认字体（不强制绑定 MiSansPro，避免包内无该字体出现兜底/异常）
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: MiuixPageTransitionsBuilder(),
          TargetPlatform.iOS: MiuixPageTransitionsBuilder(),
          TargetPlatform.windows: MiuixPageTransitionsBuilder(),
          TargetPlatform.macOS: MiuixPageTransitionsBuilder(),
          TargetPlatform.linux: MiuixPageTransitionsBuilder(),
        },
      ),
      textTheme: TextTheme(
        bodySmall: TextStyle(color: dark ? const Color(0xFFE6E6EB) : AppColors.textPrimary, decoration: TextDecoration.none, decorationColor: Colors.transparent),
        bodyMedium: TextStyle(color: dark ? const Color(0xFFE6E6EB) : AppColors.textPrimary, decoration: TextDecoration.none, decorationColor: Colors.transparent),
        bodyLarge: TextStyle(color: dark ? const Color(0xFFE6E6EB) : AppColors.textPrimary, decoration: TextDecoration.none, decorationColor: Colors.transparent),
        labelMedium: const TextStyle(decoration: TextDecoration.none, decorationColor: Colors.transparent),
        labelSmall: const TextStyle(decoration: TextDecoration.none, decorationColor: Colors.transparent),
        labelLarge: const TextStyle(decoration: TextDecoration.none, decorationColor: Colors.transparent),
        titleSmall: const TextStyle(decoration: TextDecoration.none, decorationColor: Colors.transparent),
        titleMedium: const TextStyle(decoration: TextDecoration.none, decorationColor: Colors.transparent),
        titleLarge: const TextStyle(decoration: TextDecoration.none, decorationColor: Colors.transparent),
        headlineSmall: const TextStyle(decoration: TextDecoration.none, decorationColor: Colors.transparent),
        headlineMedium: const TextStyle(decoration: TextDecoration.none, decorationColor: Colors.transparent),
        displaySmall: const TextStyle(decoration: TextDecoration.none, decorationColor: Colors.transparent),
        displayMedium: const TextStyle(decoration: TextDecoration.none, decorationColor: Colors.transparent),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: dark ? const Color(0xFF1B1B21) : AppColors.card,
      ),
      dividerTheme: DividerThemeData(color: dark ? const Color(0xFF2A2A31) : AppColors.divider),
      inputDecorationTheme: const InputDecorationTheme(
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        disabledBorder: InputBorder.none,
        errorBorder: InputBorder.none,
        focusedErrorBorder: InputBorder.none,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        isDense: true,
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: AppColors.accent,
        selectionColor: AppColors.accentDeep,
        selectionHandleColor: AppColors.accent,
      ),
    );
  }

  static ThemeData light() => _base(Brightness.light);
  static ThemeData dark() => _base(Brightness.dark);
}
