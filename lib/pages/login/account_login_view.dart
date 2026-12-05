import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../widgets/miuix_common.dart';
import '../../widgets/miuix_label_field.dart';
import 'web_login_page.dart';

/// 账号密码登录：保存账号密码，打开官方网页登录页并自动填充。
///
/// 天翼 / 移动 / 阿里云盘都没有稳定可用的「纯接口密码登录」：
/// 官方登录页会做人机验证（验证码 / 滑块），所以这里复用应用内网页登录，
/// 由 JS 自动填好账号密码，用户只需完成验证码并点登录。
class AccountLoginView extends StatefulWidget {
  const AccountLoginView({
    super.key,
    required this.provider,
    required this.providerName,
  });

  final WebLoginProvider provider;
  final String providerName;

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
    if (!kIsWeb && !Platform.isAndroid && !Platform.isWindows) {
      setState(() => _error = '当前平台不支持网页登录，请改用其他登录方式');
      return;
    }
    setState(() {
      _submitting = true;
      _error = null;
    });
    await _save();
    try {
      final ok = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => WebLoginPage(
            provider: widget.provider,
            account: account,
            password: password,
            autoSubmit: true,
          ),
        ),
      );
      if (!mounted) return;
      if (ok == true) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() => _error = '未完成登录，可在网页中完成验证码后点击「完成登录」');
    } catch (e) {
      if (mounted) setState(() => _error = '打开登录页失败：$e');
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
            '使用${widget.providerName}账号密码登录。\n'
            '应用会自动打开官方登录页并填好账号密码；'
            '如出现验证码/滑块，请完成验证后登录。',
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
