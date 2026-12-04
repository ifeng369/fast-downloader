import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/flutter_miuix.dart';

import '../../state/tianyi_state.dart';
import '../../widgets/miuix_common.dart';

class TianyiLoginPage extends StatefulWidget {
  const TianyiLoginPage({super.key});

  @override
  State<TianyiLoginPage> createState() => _TianyiLoginPageState();
}

class _TianyiLoginPageState extends State<TianyiLoginPage> {
  final _controller = TextEditingController();
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    final raw = _controller.text.trim();
    if (raw.isEmpty) {
      setState(() => _error = '请粘贴天翼云盘 Cookie');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      await TianyiState.I.login(raw);
      if (!mounted) return;
      MiuixToast.show('天翼云盘登录成功');
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('TianyiException', '').trim());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return MiuixScaffold(
      appBar: MiuixTopAppBar(title: const Text('登录天翼云盘')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          MiuixCard(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Cookie 登录', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: colors.onSurface)),
                const SizedBox(height: 8),
                Text('在浏览器登录 cloud.189.cn 后，复制 Cookie（建议包含 COOKIE_LOGIN_USER）。可直接粘贴 Cookie，或 JSON {"cookie":"...","browserId":"..."}。',
                    style: TextStyle(fontSize: 13, color: colors.onSurfaceSecondary)),
                const SizedBox(height: 12),
                MiuixLabelField(
                  controller: _controller,
                  label: 'Cookie',
                  hintText: '粘贴天翼云盘 Cookie',
                  maxLines: 6,
                ),
                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Text(_error!, style: TextStyle(color: colors.error, fontSize: 13)),
                ],
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: MiuixButton(
                    onPressed: _loading ? null : _login,
                    child: MiuixLoadingSwitcher(loading: _loading, child: const Text('登录')),
                  ),
                ),
              ]),
            ),
          ),
        ],
      ),
    );
  }
}
