import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../widgets/miuix_common.dart';
import '../../widgets/miuix_label_field.dart';
import 'web_login_page.dart';

/// 账号密码登录：直接调用网盘登录接口，不需要打开网页。
///
/// 账号密码保存在本机安全存储，下次自动带出。
class AccountLoginView extends StatefulWidget {
  const AccountLoginView({
    super.key,
    required this.provider,
    required this.providerName,
    required this.onSubmit,
    this.hint,
  });

  final WebLoginProvider provider;
  final String providerName;
  final Future<String?> Function(String account, String password) onSubmit;
  final String? hint;

  @override
  State<AccountLoginView> createState() => _AccountLoginViewState();
}

class _AccountLoginViewState extends State<AccountLoginView> {
  static const _secure = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  final _account = TextEditingController();
  final _password = TextEditingController();
  bool _obscure = true;
  bool _submitting = false;
  bool _loadingSaved = true;
  String? _error;

  String get _accountKey => 'login_${widget.provider.name}_account';
  String get _passwordKey => 'login_${widget.provider.name}_password';

  @override
  void initState() {
    super.initState();
    _loadSaved();
  }

  @override
  void dispose() {
    _account.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _loadSaved() async {
    try {
      final account = await _secure.read(key: _accountKey) ?? '';
      final password = await _secure.read(key: _passwordKey) ?? '';
      if (!mounted) return;
      if (account.isNotEmpty) _account.text = account;
      if (password.isNotEmpty) _password.text = password;
    } catch (_) {}
    if (mounted) setState(() => _loadingSaved = false);
  }

  Future<void> _save() async {
    try {
      await _secure.write(key: _accountKey, value: _account.text.trim());
      await _secure.write(key: _passwordKey, value: _password.text);
    } catch (_) {}
  }

  Future<void> _clearSaved() async {
    try {
      await _secure.delete(key: _accountKey);
      await _secure.delete(key: _passwordKey);
    } catch (_) {}
    if (!mounted) return;
    _account.clear();
    _password.clear();
    setState(() => _error = null);
    MiuixToast.show('已清除保存的账号密码');
  }

  Future<void> _submit() async {
    final account = _account.text.trim();
    final password = _password.text;
    if (account.isEmpty || password.isEmpty) {
      setState(() => _error = '请填写账号和密码');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    await _save();
    try {
      final err = await widget.onSubmit(account, password);
      if (!mounted) return;
      if (err == null) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() => _error = err);
    } catch (e) {
      if (mounted) setState(() => _error = '登录失败：$e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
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
            widget.hint ??
                '使用${widget.providerName}账号密码直接登录，无需打开网页。\n'
                    '账号密码只保存在本机安全存储。',
            color: colors.onSurfaceSecondary,
            fontSize: 12,
          ),
          const SizedBox(height: 18),
          MiuixLabelField(
            controller: _account,
            singleLine: true,
            label: '账号 / 手机号 / 邮箱',
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.next,
            leadingIcon: MiuixIcon(
              icon: Icons.person_outline_rounded,
              tint: colors.onSurfaceSecondary,
              size: 20,
            ),
          ),
          const SizedBox(height: 12),
          MiuixLabelField(
            controller: _password,
            singleLine: true,
            obscureText: _obscure,
            label: '密码',
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submit(),
            leadingIcon: MiuixIcon(
              icon: Icons.lock_outline_rounded,
              tint: colors.onSurfaceSecondary,
              size: 20,
            ),
            trailingIcon: MiuixPressable(
              onPressed: () => setState(() => _obscure = !_obscure),
              borderRadius: BorderRadius.circular(20),
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: MiuixIcon(
                  icon: _obscure
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  tint: colors.onSurfaceSecondary,
                  size: 20,
                ),
              ),
            ),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            MiuixText(_error!, color: Colors.redAccent, fontSize: 12),
          ],
          const SizedBox(height: 18),
          MiuixButton(
            onPressed: (_submitting || _loadingSaved) ? null : _submit,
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
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.center,
            child: MiuixTextButton(
              '清除已保存的账号密码',
              onPressed: _submitting ? null : _clearSaved,
              insideMargin: const EdgeInsets.symmetric(vertical: 6),
            ),
          ),
          const Spacer(),
          MiuixText(
            '提示：账号密码只保存在本机安全存储中，不会上传到其他地方。',
            color: colors.onSurfaceSecondary,
            fontSize: 11,
            textAlign: TextAlign.center,
          ),
        ],
      ),
    );
  }
}
