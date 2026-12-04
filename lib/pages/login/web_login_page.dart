import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:webview_flutter_windows/webview_flutter_windows.dart';

import '../../api/quark_client.dart';
import '../../api/uc_client.dart';
import '../../core/web_cookies.dart';
import '../../state/app_state.dart';
import '../../state/netdisk123_state.dart';
import '../../state/uc_state.dart';
import '../../state/aliyun_state.dart';
import '../../state/c139_state.dart';
import '../../state/tianyi_state.dart';

enum WebLoginProvider { quark, uc, netdisk123, c139, aliyun, tianyi }

const _desktopUa =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

/// 应用内打开网盘 PC 登录页，登录成功后自动读取 Cookie 并校验、保存。
///
/// - Android：`webview_flutter` + `AndroidWebViewCookieManager.getCookies`
/// - Windows：`webview_flutter_windows`（WebView2）+ `WebviewController.getCookies`
/// - iOS：WebView 拿不到 Cookie，只保留粘贴方式
class WebLoginPage extends StatefulWidget {
  final WebLoginProvider provider;

  const WebLoginPage({super.key, required this.provider});

  @override
  State<WebLoginPage> createState() => _WebLoginPageState();
}

class _WebLoginPageState extends State<WebLoginPage> {
  WebViewController? _androidController;
  WebviewController? _winController;
  Timer? _poll;
  String _status = '正在打开登录页…';
  bool _submitting = false;
  bool _done = false;
  String _lastTried = '';

  /// 读取当前页可用的网页登录凭据（JSON 字符串）；没有可用凭据时返回空串。
  /// 123：localStorage authorToken / sso-token cookie；阿里云盘：localStorage token JSON。
  Future<String> _readCredential() async {
    final map = <String, dynamic>{..._decode(await _readStorage())};
    if (_isPan123) {
      if ((map['token'] ?? '').toString().isEmpty) {
        // 登录域只把 token 写入 cookie，www 页才会写 localStorage.authorToken
        final sso = _cookieValue(await _readCookieHeader(), 'sso-token');
        if (sso.isNotEmpty) map['token'] = sso;
      }
      if ((map['token'] ?? '').toString().isEmpty) return '';
      return jsonEncode(map);
    }
    if (_isAliyun) {
      final token = (map['token'] ?? '').toString().trim();
      if (token.isEmpty) return '';
      // token 可能是 JSON 字符串，也可能是原始值；统一交给 AliyunState.login 解析。
      return token;
    }
    return '';
  }

  /// 在页面里读 token（迅雷/123），返回页面脚本给出的 JSON 字符串
  Future<String> _readStorage() async {
    if (_useCookie) return '';
    try {
      if (!kIsWeb && Platform.isWindows) {
        final value = await _winController?.executeScript(_storageScript);
        return _unwrap(value);
      }
      final value = await _androidController?.runJavaScriptReturningResult(
        _storageScript,
      );
      return _unwrap(value);
    } catch (_) {
      return '';
    }
  }

  /// Android 的 runJavaScriptReturningResult 可能把字符串再包一层引号
  String _unwrap(Object? raw) {
    var text = raw?.toString() ?? '';
    if (text.length >= 2 && text.startsWith('"') && text.endsWith('"')) {
      try {
        text = jsonDecode(text) as String;
      } catch (_) {}
    }
    return text;
  }

  Map<String, dynamic> _decode(String raw) {
    if (raw.isEmpty) return const {};
    try {
      final value = jsonDecode(raw);
      return value is Map ? value.cast<String, dynamic>() : const {};
    } catch (_) {
      return const {};
    }
  }

  /// 读取并拼接 Cookie 请求头（只保留目标网盘域名下的 cookie）
  Future<String> _readCookieHeader() async {
    final byName = <String, String>{};
    if (!kIsWeb && Platform.isAndroid) {
      // 通过原生通道读 CookieManager（与 WebView 共享同一 cookie 存储）
      for (final host in _cookieHosts) {
        final header = await AppState.I.webViewCookies(host);
        if (header == null || header.isEmpty) continue;
        for (final part in header.split(';')) {
          final idx = part.indexOf('=');
          if (idx <= 0) continue;
          byName[part.substring(0, idx).trim()] = part
              .substring(idx + 1)
              .trim();
        }
      }
    } else if (!kIsWeb && Platform.isWindows) {
      final controller = _winController;
      if (controller == null) return '';
      // 空 uri = 返回整个 profile 的 cookie
      final list = await controller.getCookies();
      for (final c in list) {
        final domain = c.domain.replaceFirst(RegExp(r'^\.'), '');
        if (!_domainSuffixes.any(domain.endsWith)) continue;
        if (c.name.isNotEmpty) byName[c.name] = c.value;
      }
    }
    return byName.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }

  bool _hasSessionCookie(String header) {
    if (header.contains('$_sessionCookie=')) return true;
    if (_isC139) {
      return header.contains('OS_SSO_COOKIE=') ||
          header.contains('cookie_login_user=');
    }
    if (_isTianyi) {
      return header.contains('COOKIE_LOGIN_USER=');
    }
    return false;
  }

  Future<void> _checkLogin() async {
    if (_done || _submitting) return;
    try {
      if (_useCookie) {
        final header = await _readCookieHeader();
        if (!_hasSessionCookie(header)) return;
        if (header == _lastTried) return; // cookie 没变就不重复校验
        _lastTried = header;
        await _submit(header);
      } else {
        final cred = await _readCredential();
        if (cred.isEmpty || cred == _lastTried) return;
        _lastTried = cred;
        await _submit(cred);
      }
    } catch (_) {}
  }


  Future<String?> _loginTianyi(String cookie) async {
    try {
      await TianyiState.I.login(cookie);
      return null;
    } catch (e) {
      return e.toString();
    }
  }
  Future<void> _submit([String? credential]) async {
    if (_submitting || _done) return;
    setState(() => _submitting = true);
    try {
      String? err;
      if (_useCookie) {
        final cookie = credential ?? await _readCookieHeader();
        if (cookie.isEmpty) {
          _setStatus('还没读到 Cookie，请先在网页中完成登录');
          return;
        }
        err = switch (widget.provider) {
          WebLoginProvider.uc => await UcState.I.login(cookie),
          WebLoginProvider.quark => await AppState.I.login(cookie),
          WebLoginProvider.c139 => await C139State.I.login(cookie),
          WebLoginProvider.tianyi => await _loginTianyi(cookie),
          WebLoginProvider.aliyun => await AliyunState.I.login(cookie),
          WebLoginProvider.netdisk123 => '当前 provider 不支持 Cookie 登录',
        };
      } else {
        final raw = credential ?? await _readStorage();
        if (_isAliyun) {
          final token = raw.trim();
          if (token.isEmpty) {
            _setStatus('还没读到阿里云盘登录凭据，请先在网页中完成登录');
            return;
          }
          err = await AliyunState.I.login(token);
        } else {
          final token = (_decode(raw)['token'] ?? '').toString();
          if (token.isEmpty) {
            _setStatus('还没读到 123 网盘登录凭据，请先在网页中完成登录');
            return;
          }
          err = await Netdisk123State.I.loginByWebToken(token);
        }
      }
      if (err == null) {
        _done = true;
        _poll?.cancel();
        if (mounted) Navigator.of(context).maybePop(true);
        return;
      }
      _setStatus('已读取登录凭据，但校验失败：$err');
    } catch (e) {
      _setStatus('读取登录凭据失败：$e');
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  static String _cookieValue(String header, String name) {
    for (final part in header.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      if (part.substring(0, idx).trim() == name) {
        return part.substring(idx + 1).trim();
      }
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return MiuixScaffold(
      topBar: MiuixTopAppBar(
        title: _title,
        navigationIcon: MiuixIconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: MiuixIcon(
            icon: Icons.arrow_back_ios_new_rounded,
            tint: colors.onSurfaceContainer,
            size: 20,
          ),
        ),
        actions: [
          MiuixIconButton(
            onPressed: () => _changeZoom(-_zoomStep),
            child: MiuixIcon(
              icon: Icons.zoom_out_rounded,
              tint: colors.primary,
            ),
          ),
          MiuixText(
            '${(_zoom * 100).round()}%',
            fontSize: 12,
            color: colors.onSurfaceSecondary,
          ),
          MiuixIconButton(
            onPressed: () => _changeZoom(_zoomStep),
            child: MiuixIcon(icon: Icons.zoom_in_rounded, tint: colors.primary),
          ),
        ],
      ),
      content: (padding) => Padding(
        padding: padding,
        child: Column(
          children: [
            Expanded(child: _buildWebView()),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(color: colors.dividerLine, width: 0.5),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Row(
                  children: [
                    Expanded(
                      child: MiuixText(
                        _status,
                        fontSize: 12,
                        color: colors.onSurfaceSecondary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (_submitting)
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 16),
                        child: SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    else
                      MiuixTextButton(
                        '完成登录',
                        onPressed: () => _submit(),
                        colors: MiuixButtonColors(
                          color: colors.primary,
                          disabledColor: colors.primary,
                          contentColor: Colors.white,
                          disabledContentColor: Colors.white,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildWebView() {
    if (!kIsWeb && Platform.isWindows) {
      final controller = _winController;
      if (controller == null) {
        return const Center(child: MiuixCircularProgressIndicator());
      }
      return Webview(controller);
    }
    final controller = _androidController;
    if (controller == null) {
      return const Center(child: MiuixCircularProgressIndicator());
    }
    return WebViewWidget(controller: controller);
  }
}
