import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:url_launcher/url_launcher.dart';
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
import '../../state/weiyun_state.dart';
import '../../widgets/miuix_common.dart';

enum WebLoginProvider { quark, uc, netdisk123, c139, aliyun, tianyi, weiyun }

const _desktopUa =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

/// 天翼 / 微云使用手机 UA 打开 H5 登录页。
const _mobileUa =
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';

/// 应用内打开网盘 PC 登录页，登录成功后自动读取 Cookie 并校验、保存。
///
/// - Android：`webview_flutter` + `AndroidWebViewCookieManager.getCookies`
/// - Windows：`webview_flutter_windows`（WebView2）+ `WebviewController.getCookies`
/// - iOS：WebView 拿不到 Cookie，只保留粘贴方式
class WebLoginPage extends StatefulWidget {
  final WebLoginProvider provider;

  /// 账号密码登录时传入：打开登录页后自动填充。
  final String? account;
  final String? password;

  /// 自动填充后是否自动点击「登录」按钮。
  final bool autoSubmit;

  const WebLoginPage({
    super.key,
    required this.provider,
    this.account,
    this.password,
    this.autoSubmit = false,
  });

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
  String _lastAutofillUrl = '';
  String _currentUrl = '';

  /// 页面缩放（登录页是桌面版，手机上偏小）
  double _zoom = 1.0;
  static const double _zoomMin = 0.6;
  static const double _zoomMax = 3.0;
  static const double _zoomStep = 0.2;

  /// 终端模式：true = 手机端 H5 登录页，false = PC 端登录页。
  /// 默认统一使用 PC 登录页（兼容性最好），需要时可在右上角切换到手机端。
  bool _mobileMode = false;

  bool get _isUc => widget.provider == WebLoginProvider.uc;
  bool get _isPan123 => widget.provider == WebLoginProvider.netdisk123;
  bool get _isC139 => widget.provider == WebLoginProvider.c139;
  bool get _isAliyun => widget.provider == WebLoginProvider.aliyun;
  bool get _isTianyi => widget.provider == WebLoginProvider.tianyi;
  bool get _isWeiyun => widget.provider == WebLoginProvider.weiyun;
  bool get _useStorageToken => _isPan123 || _isAliyun;

  /// 夸克/UC 走 cookie；123 的登录态是页面里的 token
  bool get _useCookie => !_useStorageToken;

  String get _title => switch (widget.provider) {
    WebLoginProvider.quark => '网页登录夸克网盘',
    WebLoginProvider.uc => '网页登录 UC 网盘',
    WebLoginProvider.netdisk123 => '网页登录 123 网盘',
    WebLoginProvider.c139 => '网页登录移动云盘',
    WebLoginProvider.aliyun => '网页登录阿里云盘',
    WebLoginProvider.tianyi => '网页登录天翼云盘',
    WebLoginProvider.weiyun => '网页登录腾讯微云',
  };

  String get _ua {
    if (_mobileMode) return _mobileUa;
    return switch (widget.provider) {
      WebLoginProvider.quark => QuarkClient.uaPc,
      WebLoginProvider.uc => UcClient.uaPc,
      WebLoginProvider.netdisk123 => _desktopUa,
      WebLoginProvider.c139 => _desktopUa,
      WebLoginProvider.aliyun => _desktopUa,
      WebLoginProvider.tianyi => _desktopUa,
      WebLoginProvider.weiyun => _desktopUa,
    };
  }

  String get _loginUrl {
    if (_isWeiyun) {
      return _mobileMode
          ? 'https://h5.weiyun.com/wy_login?go_url=https%3A%2F%2Fwww.weiyun.com%2Fdisk'
          : 'https://www.weiyun.com/disk';
    }
    return switch (widget.provider) {
      WebLoginProvider.quark => 'https://pan.quark.cn/',
      WebLoginProvider.uc => 'https://drive.uc.cn/',
      WebLoginProvider.netdisk123 => 'https://user.123pan.cn/centerlogin',
      WebLoginProvider.c139 => 'https://yun.139.com/w/#/',
      WebLoginProvider.aliyun => 'https://www.alipan.com/sign/in',
      WebLoginProvider.tianyi =>
        'https://cloud.189.cn/api/portal/loginUrl.action?pageId=1&redirectURL=cloud.189.cn%2Fmain.action',
      WebLoginProvider.weiyun => 'https://www.weiyun.com/disk',
    };
  }

  /// 登录态 cookie 名（夸克/UC 都是 Alibaba 系，均用 __pus）
  String? get _sessionCookie => switch (widget.provider) {
        WebLoginProvider.quark => '__puus',
        WebLoginProvider.uc => '__pus',
        WebLoginProvider.c139 => 'authorization',
        WebLoginProvider.tianyi => 'COOKIE_LOGIN_USER',
        _ => null,
      };

  List<String> get _cookieHosts => switch (widget.provider) {
    WebLoginProvider.uc => ['https://drive.uc.cn', 'https://pc-api.uc.cn'],
    WebLoginProvider.quark => [
      'https://pan.quark.cn',
      'https://drive.quark.cn',
      'https://pc-api.quark.cn',
    ],
    WebLoginProvider.netdisk123 => [
      'https://user.123pan.cn',
      'https://www.123pan.cn',
      'https://www.123pan.com',
      'https://123pan.cn',
      'https://api.123278.com',
    ],
    WebLoginProvider.c139 => [
      'https://yun.139.com',
      'https://caiyun.feixin.10086.cn',
      'https://e.189.cn',
    ],
    WebLoginProvider.aliyun => [
      'https://www.alipan.com',
      'https://www.aliyundrive.com',
      'https://api.alipan.com',
    ],
    WebLoginProvider.tianyi => [
      'https://cloud.189.cn',
      'https://e.189.cn',
      'https://api.cloud.189.cn',
    ],
    WebLoginProvider.weiyun => [
      'https://www.weiyun.com',
      'https://weiyun.com',
      'https://h5.weiyun.com',
      'https://share.weiyun.com',
      'https://www.qq.com',
      'https://qq.com',
      'https://ssl.ptlogin2.weiyun.com',
      'https://xui.ptlogin2.weiyun.com',
      'https://open.weixin.qq.com',
      'https://weixin.qq.com',
    ],
  };

  List<String> get _domainSuffixes => switch (widget.provider) {
    WebLoginProvider.uc => ['uc.cn'],
    WebLoginProvider.quark => ['quark.cn'],
    WebLoginProvider.netdisk123 => ['123pan.cn', '123pan.com', '123278.com'],
    WebLoginProvider.c139 => ['10086.cn', '139.com', 'feixin.10086.cn'],
    WebLoginProvider.aliyun => ['alipan.com', 'aliyundrive.com'],
    WebLoginProvider.tianyi => ['189.cn', 'cloud.189.cn'],
    WebLoginProvider.weiyun => ['weiyun.com', 'qq.com', 'weixin.qq.com'],
  };

  String get _storageScript {
    if (_isAliyun) {
      return "(function(){try{var t=localStorage.getItem('token')||localStorage.getItem('refresh_token')||'';return JSON.stringify({token:t});}catch(e){return '{}';}})()";
    }
    return "(function(){try{var t='';for(var i=0;i<localStorage.length;i++){var k=localStorage.key(i);if(k&&k.toLowerCase()==='authortoken'){t=String(localStorage.getItem(k)||'');}}return JSON.stringify({token:t});}catch(e){return '{}';}})()";
  }

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _poll?.cancel();
    // Windows：把 controller 交给 WebCookies 持有，退出登录时用它清 cookie
    final win = _winController;
    if (win != null) {
      WebCookies.retain(win);
    }
    super.dispose();
  }

  Future<void> _init() async {
    if (kIsWeb) {
      _setStatus('当前平台不支持自动读取 Cookie，请返回使用「Cookie 登录」');
      return;
    }
    if (Platform.isWindows) {
      await _initWindows();
    } else if (Platform.isAndroid) {
      await _initAndroid();
    } else {
      _setStatus('当前平台不支持自动读取 Cookie，请返回使用「Cookie 登录」');
      return;
    }
    _poll = Timer.periodic(const Duration(seconds: 2), (_) => _checkLogin());
  }

  Future<void> _initAndroid() async {
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted);
    // 123 的阿里云验证码会做环境指纹校验：Android 上强改桌面 Windows UA
    // 会和 UA-CH / navigator.platform 冲突，被判异常环境（验证码登录报「无痕验证失败」）。
    // 这里改用与设备自洽的 UA，站点会走官方 H5 登录页（同样支持验证码登录）。
    var ua = _ua;
    if (_isPan123) {
      final real = await _deviceConsistentUa(controller);
      if (real != null) ua = real;
    }
    controller
      ..setUserAgent(ua)
      // 允许双指缩放
      ..enableZoom(true)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageFinished: (_) {
            _applyZoom();
            _maybeAutofill();
            _checkLogin();
          },
          onNavigationRequest: (request) {
            final scheme =
                (Uri.tryParse(request.url)?.scheme ?? '').toLowerCase();
            const allowed = {
              'http',
              'https',
              'about',
              'data',
              'blob',
              'javascript',
              'file',
            };
            if (scheme.isEmpty || allowed.contains(scheme)) {
              return NavigationDecision.navigate;
            }
            // QQ/微信快捷登录会跳 wtloginmqq://、mqqapi://、weixin:// 等自定义 scheme，
            // WebView 本身打不开（ERR_UNKNOWN_URL_SCHEME），这里捕获后转交系统 App。
            // 微云例外：外部授权完成后回调会落到浏览器，本页拿不到登录态，直接拦截并引导网页内登录。
            if (_externalSchemes.contains(scheme)) {
              _handleExternalScheme(request.url);
              return NavigationDecision.prevent;
            }
            // 其它未知 scheme 直接拦截，避免 WebView 报错。
            _setStatus('已拦截未知链接：$scheme://');
            return NavigationDecision.prevent;
          },
          onWebResourceError: (e) {
            if (e.isForMainFrame ?? true) {
              _setStatus('加载失败：${e.description}');
            }
          },
        ),
      )
      ..loadRequest(Uri.parse(_loginUrl));
    if (!mounted) return;
    setState(() {
      _androidController = controller;
      _status = '请在页面中完成登录，成功后会自动返回';
    });
  }

  /// 取 WebView 真实 UA 并去掉 `; wv` / `Version/4.0`（WebView 标记），
  /// 让 UA 与设备指纹保持一致，避免被风控当成伪造环境
  Future<String?> _deviceConsistentUa(WebViewController controller) async {
    try {
      final real = await controller.getUserAgent() ?? '';
      final cleaned = real
          .replaceAll('; wv', '')
          .replaceAll('Version/4.0 ', '')
          .trim();
      return cleaned.isEmpty ? null : cleaned;
    } catch (_) {
      return null;
    }
  }

  Future<void> _initWindows() async {
    final controller = WebviewController();
    try {
      await controller.initialize();
      await controller.setUserAgent(_ua);
      await controller.setZoomFactor(_zoom);
      await controller.loadUrl(_loginUrl);
      // 页面跳转后 WebView2 会重置缩放，这里跟随 url 变化重新应用
      controller.url.listen((url) {
        _currentUrl = url;
        // Windows WebView2 同样打不开自定义 scheme，这里一并转交系统 App。
        final scheme = (Uri.tryParse(url)?.scheme ?? '').toLowerCase();
        if (_externalSchemes.contains(scheme)) {
          _handleExternalScheme(url);
          return;
        }
        Future<void>.delayed(const Duration(milliseconds: 300), _applyZoom);
        Future<void>.delayed(const Duration(milliseconds: 600), _maybeAutofill);
      });
      if (!mounted) return;
      setState(() {
        _winController = controller;
        _status = '请在页面中完成登录，成功后会自动返回';
      });
    } catch (e) {
      _setStatus('打开登录页失败：$e');
    }
  }

  /// 应用当前缩放到页面
  Future<void> _applyZoom() async {
    if (kIsWeb) return;
    try {
      if (Platform.isWindows) {
        await _winController?.setZoomFactor(_zoom);
      } else if (Platform.isAndroid) {
        // Android WebView 没有统一 zoomFactor，用 CSS zoom 控制（Chromium 支持）
        await _androidController?.runJavaScript(
          "document.body.style.zoom = '${_zoom.toStringAsFixed(2)}';",
        );
      }
    } catch (_) {}
  }

  /// 允许转交给系统 App 的自定义 scheme（QQ / 微信 / 支付宝快捷登录）。
  static const Set<String> _externalSchemes = <String>{
    'wtloginmqq',
    'mqqapi',
    'mqqapiv2',
    'mqqwpa',
    'mqq',
    'qqconnect',
    'weixin',
    'weixinbridge',
    'wxpay',
    'alipays',
    'alipay',
  };

  /// 最近一次被拦截的 QQ 登录链接（诊断探针用）
  String _lastQqUrl = '';

  /// 诊断探针通道：用 startActivityForResult 唤起 QQ，验证 QQ 是否会把
  /// 登录结果回传给调用方（回传则说明可继续做「QQ token → 微云登录态」）。
  static const MethodChannel _qqChannel =
      MethodChannel('quarklite.com/qqlogin');

  /// 外部 App 快捷登录统一入口。
  ///
  /// 微云例外：QQ/微信授权完成后系统会用默认浏览器打开回调页，
  /// WebView 和 App 都拿不到登录态（Cookie 在浏览器里），所以这里不转交，
  /// 直接提示用户改用页面内的手机号验证码 / 账号密码登录。
  void _handleExternalScheme(String url) {
    if (_isWeiyun) {
      _lastQqUrl = url;
      _setStatus('QQ/微信快捷登录会跳到浏览器并丢失登录态，已拦截：请改用手机号验证码或账号密码登录');
      MiuixToast.show('请使用手机号验证码或账号密码登录');
      return;
    }
    _forwardExternal(url);
  }

  /// 诊断用：长按「完成登录」触发。仅在 Android 上有效。
  Future<void> _probeQqLogin() async {
    if (_lastQqUrl.isEmpty) {
      _setStatus('请先在页面中点击 QQ 登录图标，再长按「完成登录」进行诊断');
      return;
    }
    if (kIsWeb || !Platform.isAndroid) {
      _setStatus('诊断探针仅在 Android 端可用');
      return;
    }
    _setStatus('正在唤起 QQ 并等待回传结果…');
    try {
      final res = await _qqChannel.invokeMapMethod<String, dynamic>(
        'startLogin',
        <String, dynamic>{'url': _lastQqUrl},
      );
      if (res == null || res.isEmpty) {
        _setStatus('QQ 未回传任何数据');
        return;
      }
      final keys =
          res.keys.where((k) => k != 'resultCode').take(6).join(', ');
      final hasToken =
          res.containsKey('access_token') || res.containsKey('openid');
      _setStatus(hasToken
          ? 'QQ 回传成功（$keys），可继续接入微云登录态换取'
          : 'QQ 回传结果码 ${res['resultCode']}，未包含 token');
    } catch (e) {
      _setStatus('QQ 诊断失败：$e');
    }
  }

  /// 把 WebView 无法处理的自定义 scheme 转交系统，由 QQ / 微信等 App 接管。
  Future<void> _forwardExternal(String url) async {
    try {
      final ok = await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      );
      _setStatus(ok
          ? '已转交给外部 App，完成授权后请返回本页继续'
          : '未找到可处理该登录方式的应用，请改用账号密码或扫码登录');
    } catch (_) {
      _setStatus('未找到可处理该登录方式的应用，请改用账号密码或扫码登录');
    }
  }

  void _changeZoom(double delta) {
    final next = (_zoom + delta).clamp(_zoomMin, _zoomMax);
    if ((next - _zoom).abs() < 0.001) return;
    setState(() => _zoom = next);
    _applyZoom();
  }

  /// 切换手机端 / PC 端登录页（首页重载，避免同一页面里混用两种 UA）
  Future<void> _switchMode(bool mobile) async {
    if (_mobileMode == mobile) return;
    setState(() => _mobileMode = mobile);
    final android = _androidController;
    final win = _winController;
    try {
      if (android != null) {
        var ua = _ua;
        if (_isPan123) {
          final real = await _deviceConsistentUa(android);
          if (real != null) ua = real;
        }
        await android.setUserAgent(ua);
        await android.loadRequest(Uri.parse(_loginUrl));
      } else if (win != null) {
        await win.setUserAgent(_ua);
        await win.loadUrl(_loginUrl);
      }
    } catch (e) {
      _setStatus('切换失败：$e');
      return;
    }
    _setStatus(mobile ? '已切换到手机端登录页' : '已切换到 PC 端登录页');
  }

  /// 账号密码登录：在登录页自动填充账号密码，可选自动点击登录。
  Future<void> _maybeAutofill() async {
    final account = widget.account;
    final password = widget.password;
    if (account == null || account.isEmpty) return;
    if (password == null || password.isEmpty) return;
    if (_done || _submitting) return;
    try {
      String url;
      if (!kIsWeb && Platform.isWindows) {
        url = _currentUrl;
      } else {
        url = await _androidController?.currentUrl() ?? '';
      }
      // 同一页面只自动填充一次，避免覆盖用户手动修改
      if (url.isNotEmpty && url == _lastAutofillUrl) return;
      _lastAutofillUrl = url;
      final js = _autofillScript(account, password, widget.autoSubmit);
      if (!kIsWeb && Platform.isWindows) {
        await _winController?.executeScript(js);
      } else {
        await _androidController?.runJavaScript(js);
      }
    } catch (_) {}
  }

  static String _autofillScript(
    String account,
    String password,
    bool autoSubmit,
  ) {
    final acc = jsonEncode(account);
    final pwd = jsonEncode(password);
    final auto = autoSubmit ? 'true' : 'false';
    return r'''
(function(){
  var ACC = __ACC__;
  var PWD = __PWD__;
  var AUTO = __AUTO__;
  function vis(el){
    try { return !!(el && (el.offsetWidth || el.offsetHeight || el.getClientRects().length)); }
    catch (e) { return false; }
  }
  function clickText(re){
    var els = Array.prototype.slice.call(document.querySelectorAll('a,button,div,span,li,p'));
    for (var i = 0; i < els.length; i++) {
      var el = els[i];
      if (!vis(el)) continue;
      var t = (el.innerText || el.textContent || '').replace(/\s+/g, '');
      if (t.length > 0 && t.length < 20 && re.test(t)) {
        try { el.click(); return true; } catch (e) {}
      }
    }
    return false;
  }
  function setVal(el, v){
    if (!el) return false;
    try {
      var proto = el.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
      var d = Object.getOwnPropertyDescriptor(proto, 'value');
      if (d && d.set) d.set.call(el, v); else el.value = v;
    } catch (e) {
      try { el.value = v; } catch (e2) { return false; }
    }
    try { el.dispatchEvent(new Event('input', { bubbles: true })); } catch (e) {}
    try { el.dispatchEvent(new Event('change', { bubbles: true })); } catch (e) {}
    return true;
  }
  function fill(){
    var inputs = Array.prototype.slice.call(document.querySelectorAll('input')).filter(vis);
    var user = inputs.filter(function(i){
      return i.type !== 'password' && i.type !== 'hidden' &&
        (i.type === 'text' || i.type === 'tel' || i.type === 'email' || i.type === 'number' || !i.type);
    })[0];
    var pass = inputs.filter(function(i){ return i.type === 'password'; })[0];
    var a = setVal(user, ACC), b = setVal(pass, PWD);
    if (a && b && AUTO) {
      setTimeout(function(){
        var els = Array.prototype.slice.call(document.querySelectorAll('button,a,input[type=submit],div[role=button],span'));
        for (var i = 0; i < els.length; i++) {
          var el = els[i];
          if (!vis(el)) continue;
          var t = (el.innerText || el.value || el.textContent || '').replace(/\s+/g, '');
          if (/^(登录|登陆|立即登录|下一步|确定)$/.test(t)) {
            try { el.click(); } catch (e) {}
            break;
          }
        }
      }, 350);
    }
    return a && b;
  }
  var hasPwd = !!document.querySelector('input[type=password]');
  if (!hasPwd) {
    clickText(/账号密码登录|账号登录|密码登录/);
    setTimeout(fill, 900);
  } else {
    fill();
  }
  return 'ok';
})()
'''
        .replaceFirst('__ACC__', acc)
        .replaceFirst('__PWD__', pwd)
        .replaceFirst('__AUTO__', auto);
  }

  void _setStatus(String msg) {
    if (!mounted) return;
    setState(() => _status = msg);
  }

  /// 读当前页面可用的登录凭据（JSON 字符串）；没有可用凭据时返回空串。
  /// 123：localStorage `authorToken`，登录中心(user.123pan.cn)回退到 cookie `sso-token`
  Future<String> _readCredential() async {
    final map = <String, dynamic>{..._decode(await _readStorage())};
    if (_isPan123) {
      if ((map['token'] ?? '').toString().isEmpty) {
        final sso = _cookieValue(await _readCookieHeader(), 'sso-token');
        if (sso.isNotEmpty) map['token'] = sso;
      }
      if ((map['token'] ?? '').toString().isEmpty) return '';
      return jsonEncode(map);
    }
    if (_isAliyun) {
      final token = (map['token'] ?? '').toString().trim();
      if (token.isEmpty) return '';
      return token;
    }
    return '';
  }

  /// 在页面里读 token（迅雷/123），返回页面脚本给出的 JSON 字符串
  Future<String> _readStorage() async {
    if (!_useStorageToken) return '';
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

  Future<void> _checkLogin() async {
    if (_done || _submitting) return;
    try {
      if (_useCookie) {
        final header = await _readCookieHeader();
        final session = _sessionCookie;
        if (session != null) {
          if (!header.contains('$session=')) return;
        } else {
          if (!_hasSessionCookie(header)) return;
        }
        if (header == _lastTried) return;
        await _submit(header);
      } else {
        final cred = await _readCredential();
        if (cred.isEmpty) return;
        if (cred == _lastTried) return;
        await _submit(cred);
      }
    } catch (_) {}
  }

  Future<void> _submit([String? credential]) async {
    if (_submitting || _done) return;
    setState(() => _submitting = true);
    try {
      String? err;
      if (_useCookie) {
        final cookie = credential ?? await _readCookieHeader();
        if (cookie.isEmpty) {
          _setStatus('未读取到 Cookie，请在网页中完成登录');
          return;
        }
        if (_isUc) {
          err = await UcState.I.login(cookie);
        } else if (_isC139) {
          err = await C139State.I.login(cookie);
        } else if (_isTianyi) {
          err = await TianyiState.I.login(cookie);
        } else if (_isWeiyun) {
          if (!_hasSessionCookie(cookie)) {
            _setStatus('未检测到微云登录态，请在网页中完成登录（支持 QQ / 微信 / 扫码）');
            return;
          }
          err = await WeiyunState.I.login(cookie);
        } else {
          err = await AppState.I.login(cookie);
        }
      } else {
        final raw = credential ?? await _readCredential();
        if (raw.isEmpty) {
          _setStatus('未读取到登录凭据，请在网页中完成登录');
          return;
        }
        if (_isAliyun) {
          err = await AliyunState.I.login(raw);
        } else {
          final token = (_decode(raw)['token'] ?? '').toString();
          if (token.isEmpty) {
            _setStatus('未读取到 123 网盘登录凭据，请在网页中完成登录');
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

  bool _hasSessionCookie(String cookieHeader) {
    if (_isC139) {
      return cookieHeader.contains('authorization=') ||
          cookieHeader.toLowerCase().contains('os_sso_cookie=') ||
          cookieHeader.toLowerCase().contains('cookie_login_user=');
    }
    if (_isTianyi) {
      return cookieHeader.toUpperCase().contains('COOKIE_LOGIN_USER=');
    }
    if (_isWeiyun) {
      final lower = cookieHeader.toLowerCase();
      // 注意：匿名访问分享页也会下发 wyctoken，不能作为已登录依据，
      // 否则会拿着匿名 Cookie 去校验（返回 -3000 无登录态）。
      final uin = _cookieValue(cookieHeader, 'wy_uin').isNotEmpty;
      final uf = _cookieValue(cookieHeader, 'wy_uf').isNotEmpty;
      return lower.contains('p_skey=') ||
          lower.contains('weiyun_qq_openid=') ||
          lower.contains('weiyun_wx_openid=') ||
          (lower.contains('access_token=') && lower.contains('openid=')) ||
          (uin && uf);
    }
    return false;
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
          MiuixTextButton(
            _mobileMode ? '手机端' : 'PC端',
            onPressed: () => _switchMode(!_mobileMode),
            minWidth: 0,
            minHeight: 30,
            cornerRadius: 10,
            insideMargin: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            colors: MiuixButtonColors(
              color: colors.surfaceContainer,
              disabledColor: colors.surfaceContainer,
              contentColor: colors.primary,
              disabledContentColor: colors.primary,
            ),
          ),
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
                      GestureDetector(
                        onLongPress: _isWeiyun ? _probeQqLogin : null,
                        child: MiuixTextButton(
                          '完成登录',
                          onPressed: () => _submit(),
                          colors: MiuixButtonColors(
                            color: colors.primary,
                            disabledColor: colors.primary,
                            contentColor: Colors.white,
                            disabledContentColor: Colors.white,
                          ),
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
