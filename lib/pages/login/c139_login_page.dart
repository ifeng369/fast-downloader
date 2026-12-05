import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../state/c139_state.dart';
import '../../widgets/miuix_common.dart';
import 'account_login_view.dart';
import 'web_login_page.dart';

/// 移动云盘登录页：网页登录（默认）+ Cookie 登录。
class C139LoginPage extends StatefulWidget {
  const C139LoginPage({super.key});

  @override
  State<C139LoginPage> createState() => _C139LoginPageState();
}

class _C139LoginPageState extends State<C139LoginPage> {
  /// 默认选中“账号密码”。
  int _tabIndex = 0;

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return MiuixScaffold(
      topBar: MiuixTopAppBar(
        title: '登录移动云盘',
        navigationIcon: MiuixIconButton(
          onPressed: () => Navigator.of(context).maybePop(),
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
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 8),
              child: MiuixTabRow(
                tabs: const ['账号密码', '网页登录', 'Cookie 登录'],
                selectedTabIndex: _tabIndex,
                onTabSelected: (i) => setState(() => _tabIndex = i),
              ),
            ),
            Expanded(
              child: IndexedStack(
                index: _tabIndex,
                children: [
                  AccountLoginView(
                    provider: WebLoginProvider.c139,
                    providerName: '移动云盘',
                    onSubmit: C139State.I.loginPassword,
                    hint: '使用移动云盘账号密码直接登录，无需打开网页。\n'
                        '账号密码只保存在本机安全存储；若服务端要求短信验证，请改用网页登录。',
                  ),
                  const _WebLoginEntry(),
                  const _CookieLoginView(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CookieLoginView extends StatefulWidget {
  const _CookieLoginView();

  @override
  State<_CookieLoginView> createState() => _CookieLoginViewState();
}

class _CookieLoginViewState extends State<_CookieLoginView> {
  final _controller = TextEditingController();
  bool _submitting = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MiuixText(
            '从浏览器登录 yun.139.com 后，按 F12 在 Application / Cookies '
            '复制全部 Cookie 粘贴到这里（网页登录失败时的备用方式）。',
            color: colors.onSurfaceSecondary,
            fontSize: 12,
          ),
          const SizedBox(height: 14),
          Expanded(
            child: MiuixLabelField(
              controller: _controller,
              maxLines: null,
              minLines: 6,
              label: '粘贴 Cookie，例如 authorization=xxx; ...',
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            MiuixText(
              _error!,
              color: Colors.redAccent,
              fontSize: 12,
            ),
          ],
          const SizedBox(height: 16),
          MiuixButton(
            onPressed: _submitting ? null : _submit,
            colors: MiuixButtonColors(
              color: colors.primary,
              disabledColor: colors.primary,
              contentColor: Colors.white,
              disabledContentColor: Colors.white,
            ),
            child: MiuixLoadingSwitcher(
              loading: _submitting,
              child: MiuixText('登录', color: Colors.white, fontSize: 15),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _submit() async {
    final raw = _controller.text;
    if (raw.trim().isEmpty) {
      setState(() => _error = '请先粘贴 Cookie');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final err = await C139State.I.login(raw);
      if (!mounted) return;
      if (err == null) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() => _error = err);
      MiuixToast.show('登录失败: $err');
    } catch (e) {
      if (mounted) setState(() => _error = '登录异常: $e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }
}

/// 打开网页登录入口：在应用内打开移动云盘网页登录页，登录后自动提取 Cookie。
class _WebLoginEntry extends StatelessWidget {
  const _WebLoginEntry();

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    final supported = !kIsWeb && (Platform.isAndroid || Platform.isWindows);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MiuixText(
              supported
                  ? '在应用内打开移动云盘网页登录页，登录成功后会自动提取 Cookie。\n'
                      '相比手动粘贴更方便，退出账号也不会影响应用内的登录态。'
                  : '当前平台不支持自动提取 Cookie，请使用“Cookie 登录”。',
              color: colors.onSurfaceSecondary,
              fontSize: 12,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 18),
            if (supported)
              MiuixButton(
                onPressed: () async {
                  final ok = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                        builder: (_) =>
                            const WebLoginPage(provider: WebLoginProvider.c139)),
                  );
                  if (ok == true && context.mounted) {
                    Navigator.of(context).pop(true);
                  }
                },
                colors: MiuixButtonColors(
                  color: colors.primary,
                  disabledColor: colors.primary,
                  contentColor: Colors.white,
                  disabledContentColor: Colors.white,
                ),
                child: MiuixText('打开网页登录', color: Colors.white, fontSize: 15),
              ),
          ],
        ),
      ),
    );
  }
}
