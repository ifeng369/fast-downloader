import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../state/c139_state.dart';
import '../../widgets/miuix_common.dart';

/// 移动云盘（139）登录页：粘贴网页 Cookie。
class C139LoginPage extends StatefulWidget {
  const C139LoginPage({super.key});

  @override
  State<C139LoginPage> createState() => _C139LoginPageState();
}

class _C139LoginPageState extends State<C139LoginPage> {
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
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MiuixText(
                '1. 在电脑浏览器打开 yun.139.com 并登录\n'
                '2. 按 F12 → Application → Cookies，复制 yun.139.com 下的全部 Cookie\n'
                '3. 粘贴到下方，至少需要包含 authorization 字段',
                color: colors.onSurfaceSecondary,
                fontSize: 12,
              ),
              const SizedBox(height: 14),
              SizedBox(
                height: 220,
                child: MiuixLabelField(
                  controller: _controller,
                  maxLines: null,
                  minLines: 8,
                  label: '粘贴 Cookie，形如 authorization=Basic xxx; ...',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 12),
                MiuixText(_error!, color: Colors.redAccent, fontSize: 12),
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
        ),
      ),
    );
  }

  Future<void> _submit() async {
    if (_controller.text.trim().isEmpty) {
      setState(() => _error = '请先粘贴 Cookie');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final err = await C139State.I.login(_controller.text);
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
