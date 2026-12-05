import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../state/weiyun_state.dart';
import '../../widgets/miuix_common.dart';
import 'web_login_page.dart';

/// 腾讯微云登录页：网页登录（默认）+ Cookie 登录。
class WeiyunLoginPage extends StatefulWidget {
  const WeiyunLoginPage({super.key});

  @override
  State<WeiyunLoginPage> createState() => _WeiyunLoginPageState();
}

class _WeiyunLoginPageState extends State<WeiyunLoginPage> {
  int _tabIndex = 0;

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return MiuixScaffold(
      topBar: MiuixTopAppBar(
        title: '登录腾讯微云',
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
                tabs: const ['网页登录', 'Cookie 登录'],
                selectedTabIndex: _tabIndex,
                onTabSelected: (i) => setState(() => _tabIndex = i),
              ),
            ),
            Expanded(
              child: IndexedStack(
                index: _tabIndex,
                children: const [
                  _WebLoginEntry(),
                  _CookieLoginView(),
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
            '从电脑浏览器登录 weiyun.com，按 F12 → Application → Cookies '
            '复制全部 Cookie 粘贴到这里（网页登录失败时的备用方式）',
            color: colors.onSurfaceSecondary,
            fontSize: 12,
          ),
          const SizedBox(height: 14),
          Expanded(
            child: MiuixLabelField(
              controller: _controller,
              maxLines: null,
              minLines: 6,
              label: '粘贴微云 Cookie，至少包含 wyctoken=... 和 p_skey=...',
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
      final err = await WeiyunState.I.login(raw);
      if (!mounted) return;
      if (err == null) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() => _error = err);
      _toast('登录失败: $err');
    } catch (e) {
      if (mounted) setState(() => _error = '登录异常: $e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    MiuixToast.show(msg);
  }
}

/// 「网页登录」入口：在应用内打开微云电脑版登录页，登录后自动读取 Cookie。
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
                  ? '在应用内打开腾讯微云电脑版登录页，登录成功后自动读取 Cookie。\n'
                      '支持 QQ / 微信扫码或账号登录。'
                  : '当前平台不支持自动读取 Cookie，请使用「Cookie 登录」。',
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
                            const WebLoginPage(provider: WebLoginProvider.weiyun)),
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
