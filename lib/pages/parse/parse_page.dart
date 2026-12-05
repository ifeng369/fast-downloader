import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../api/aliyun_client.dart';
import '../../api/c139_client.dart';
import '../../api/netdisk123_client.dart';
import '../../api/weiyun_client.dart';
import '../../api/quark_client.dart';
import '../../api/xunlei_client.dart';
import '../../api/uc_client.dart';
import '../../state/app_state.dart';
import '../../state/download_manager.dart';
import '../../state/download_service.dart';
import '../../state/share_inbox.dart';
import '../../state/c139_state.dart';
import '../../state/uc_state.dart';
import '../../state/weiyun_state.dart';
import '../../theme/app_theme.dart';
import '../../utils/link_utils.dart';
import '../../widgets/file_list_anim.dart';
import '../../widgets/miuix_common.dart';
import '../../widgets/page_title_sliver.dart';
import '../drive/netdisk123_accounts_page.dart';
import '../drive/xunlei_drive_page.dart';
import 'aliyun_share_page.dart';
import 'c139_share_page.dart';
import 'tianyi_share_page.dart';
import 'weiyun_share_page.dart';
import '../../api/tianyi_client.dart';
import 'netdisk123_share_page.dart';
import 'share_files_page.dart';
import 'uc_share_page.dart';

enum ShareType { quark, uc, netdisk123, xunlei, aliyun, tianyi, c139, weiyun, magnet, direct, unknown }



class ParsePage extends StatefulWidget {
  const ParsePage({super.key});

  @override
  State<ParsePage> createState() => _ParsePageState();
}

class _ParsePageState extends State<ParsePage> {
  final _urlController = TextEditingController();
  final _pwdController = TextEditingController();
  final _btController = TextEditingController();

  bool _btMode = false;
  bool _parsing = false;
  List<Map<String, String>> _history = [];
  ShareType _detected = ShareType.unknown;
  String _detectedUrl = '';

  @override
  void initState() {
    super.initState();
    _loadHistory();
    _urlController.addListener(_onInputChanged);
    _btController.addListener(_onInputChanged);
    // 系统分享进来的链接（冷启动/热启动都可能到达）
    ShareInbox.pending.addListener(_onSharedInbox);
    final shared = ShareInbox.take();
    if (shared != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _applyShared(shared));
    }
  }

  @override
  void dispose() {
    ShareInbox.pending.removeListener(_onSharedInbox);
    _urlController.dispose();
    _pwdController.dispose();
    _btController.dispose();
    super.dispose();
  }

  void _onSharedInbox() {
    final shared = ShareInbox.take();
    if (shared != null) _applyShared(shared);
  }

  /// 把外部分享的文本填进输入框（保留整段文本，提取码会在解析时自动识别）
  void _applyShared(String text) {
    if (!mounted) return;
    setState(() => _btMode = text.trim().startsWith('magnet:'));
    if (_btMode) {
      _btController.text = text;
    } else {
      _urlController.text = text;
      _urlController.selection =
          TextSelection.collapsed(offset: _urlController.text.length);
    }
    _toast('已填入分享链接，点击「解析」开始');
  }

  void _onInputChanged() {
    final raw = _btMode ? _btController.text : _urlController.text;
    final urls = _extractUrls(raw);
    final first = urls.isNotEmpty ? urls.first : raw.trim();
    final ty = _detectType(first);
    if (ty != _detected || first != _detectedUrl) setState(() { _detected = ty; _detectedUrl = first; });
  }
  ShareType _detectType(String s) {
    final v = s.trim().toLowerCase();
    if (v.startsWith('magnet:')) return ShareType.magnet;
    if (isDirectFileUrl(v)) return ShareType.direct;
    if (v.contains('drive.uc.cn/s/') || v.contains('fast.uc.cn/s/')) {
      return ShareType.uc;
    }
    if (v.contains('quark.cn') || v.contains('pan.quark')) return ShareType.quark;
    if (v.contains('123pan') || v.contains('123865') || v.contains('123912') || v.contains('123684') || v.contains('www.123pan.com')) return ShareType.netdisk123;
    if (v.contains('xunlei') || v.contains('pan.xunlei')) return ShareType.xunlei;
    if (v.contains('alipan') || v.contains('aliyundrive')) return ShareType.aliyun;
    if (v.contains('cloud.189.cn') || v.contains('189.cn')) return ShareType.tianyi;
    if (v.contains('yun.139.com') || v.contains('139.com')) return ShareType.c139;
    if (v.contains('weiyun.com')) return ShareType.weiyun;
    if (v.isEmpty) return ShareType.unknown;
    if (v.startsWith('http')) return ShareType.quark;
    return ShareType.unknown;
  }
  String _typeLabel(ShareType t) { switch(t){ case ShareType.quark: return '夸克分享'; case ShareType.uc: return 'UC 分享'; case ShareType.netdisk123: return '123 网盘'; case ShareType.xunlei: return '迅雷分享'; case ShareType.aliyun: return '阿里云盘'; case ShareType.tianyi: return '天翼云盘'; case ShareType.c139: return '移动云盘'; case ShareType.weiyun: return '腾讯微云'; case ShareType.magnet: return '磁力/BT'; case ShareType.direct: return '直链下载'; case ShareType.unknown: return '自动识别'; } }
  IconData _typeIcon(ShareType t) { switch(t){ case ShareType.quark: return Icons.cloud_rounded; case ShareType.uc: return Icons.cloud_done_rounded; case ShareType.netdisk123: return Icons.cloud_upload_rounded; case ShareType.xunlei: return Icons.bolt_rounded; case ShareType.aliyun: return Icons.cloud_rounded; case ShareType.tianyi: return Icons.cloud_rounded; case ShareType.c139: return Icons.cloud_rounded; case ShareType.weiyun: return Icons.cloud_rounded; case ShareType.magnet: return Icons.wifi_tethering_rounded; case ShareType.direct: return Icons.link_rounded; case ShareType.unknown: return Icons.search_rounded; } }
  Future<void> _loadHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('parse_history');
    if (raw != null) {
      final list = (raw.split('\n'))
          .where((e) => e.isNotEmpty)
          .map((e) {
            final parts = e.split('\u0001');
            return {
              'url': parts.isNotEmpty ? parts[0] : '',
              'pwd': parts.length > 1 ? parts[1] : '',
              'time': parts.length > 2 ? parts[2] : '',
            };
          })
          .toList();
      if (mounted) setState(() => _history = list);
    }
  }

  Future<void> _saveHistory(String url, String pwd) async {
    final time = DateTime.now().millisecondsSinceEpoch.toString();
    _history.removeWhere((e) => e['url'] == url);
    _history.insert(0, {'url': url, 'pwd': pwd, 'time': time});
    if (_history.length > 30) _history = _history.sublist(0, 30);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'parse_history', _history.map((e) => e.values.join('\u0001')).join('\n'));
    if (mounted) setState(() {});
  }

  Future<void> _parse() async {
    if (_parsing) return;
    final app = AppState.I;
    if (_btMode) {
      final magnet = _btController.text.trim();
      if (magnet.isEmpty) {
        _toast('请输入磁力链接或种子地址');
        return;
      }
      await _addBt(magnet);
      return;
    }

    final text = _urlController.text.trim();
    if (text.isEmpty) {
      _toast('请粘贴分享链接');
      return;
    }
    final urls = _extractUrls(text);
    if (urls.isEmpty) {
      _toast('未识别到有效链接');
      return;
    }

    final url = urls.first;
    if (url.startsWith('magnet:')) {
      await _addBt(url);
      return;
    }

    // GitHub / 普通直链：直接入队下载（GitHub 可在下载管理里换代理重下）
    if (isDirectFileUrl(url)) {
      await _addDirect(url);
      return;
    }

    // 123 网盘分享：走免登录通道，不依赖夸克账号
    if (_detectType(url) == ShareType.netdisk123) {
      final uniId = Netdisk123Share.parseUniId(url);
      if (uniId.isEmpty) {
        _toast('无法识别的 123 分享链接');
        return;
      }
      final pwd = _pwdController.text.trim().isNotEmpty
          ? _pwdController.text.trim()
          : Netdisk123Share.parsePwd(url);
      await _saveHistory(url, pwd);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => Netdisk123SharePage(
          uniId: uniId,
          pwd: pwd,
          shareUrl: url,
        ),
      ));
      return;
    }

    // UC 分享：直接取直链下载（**无需转存**）。单文件直接入队，文件夹进列表多选。
    if (_detectType(url) == ShareType.uc) {
      if (!UcState.I.isLoggedIn) {
        _toast('请先登录 UC 网盘（网盘 → UC 网盘 → 登录）');
        return;
      }
      final parsed = UcClient.parseShareUrl(url);
      if (parsed.pwdId.isEmpty) {
        _toast('无法识别的 UC 分享链接');
        return;
      }
      final pwd = _pwdController.text.trim().isNotEmpty
          ? _pwdController.text.trim()
          : parsed.passcode;
      setState(() => _parsing = true);
      try {
        final client = UcState.I.client;
        final session = await client.getShareToken(parsed.pwdId, pwd);
        final files = await client.listShare(session, '0');
        if (files.isEmpty) {
          _toast('分享里没有可下载文件');
          return;
        }
        await _saveHistory(url, pwd);
        if (!mounted) return;
        final onlyFiles = files.where((f) => !f.isDir).toList();
        final hasDirs = files.any((f) => f.isDir);
        if (!hasDirs && onlyFiles.length == 1) {
          // 单文件分享：直接解析直链入队，不落盘到网盘
          final f = onlyFiles.first;
          final (infos, cookie) =
              await client.getShareDownloadInfo(session, [f]);
          if (infos.isEmpty) throw Exception('未获取到下载地址');
          final base = await AppState.I.effectiveDownloadDir();
          final info = infos.first;
          final err = await DownloadService.addDirectUrl(
            url: info.url,
            fileName: info.fileName.isNotEmpty ? info.fileName : f.fileName,
            cookie: cookie,
            path: base,
            batchTotal: 1,
            referer: UcClient.referer,
            userAgent: UcClient.uaPc,
          );
          if (err != null) throw Exception(err);
          _toast('已加入下载队列（未转存）');
          DownloadManager.I.startPolling();
        } else {
          await Navigator.of(context).push(MaterialPageRoute(
            builder: (_) =>
                UcSharePage(session: session, initialFiles: files),
          ));
        }
      } catch (e) {
        _toast('解析失败: $e');
      } finally {
        if (mounted) setState(() => _parsing = false);
      }
      return;
    }

    if (_detectType(url) == ShareType.xunlei) {
      final parsed = XunleiClient.parseShareUrl(url);
      if (parsed.shareId.isEmpty) {
        _toast('无法识别的迅雷分享链接');
        return;
      }
      _toast('迅雷分享已识别（分享 ID: ${parsed.shareId}），浏览/下载能力待接入');
      return;
    }

    if (_detectType(url) == ShareType.aliyun) {
      final (shareId, pwd) = AliyunClient.parseShareUrl(url);
      if (shareId.isEmpty) {
        _toast('无法识别的阿里云盘分享链接');
        return;
      }
      setState(() => _parsing = true);
      try {
        await AliyunClient().getShareByAnonymous(shareId);
        final token = await AliyunClient().getShareToken(shareId, pwd);
        if (token.isEmpty) {
          _toast('获取分享 token 失败');
          return;
        }
        if (!mounted) return;
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => AliyunSharePage(shareId: shareId, sharePwd: pwd),
        ));
      } catch (e) {
        _toast('阿里云盘分享解析失败: $e');
      } finally {
        if (mounted) setState(() => _parsing = false);
      }
      return;
    }
    if (_detectType(url) == ShareType.tianyi) {
      final (shareCode, accessCode) = TianyiClient.parseShareUrl(url);
      if (shareCode.isEmpty) {
        _toast('无法识别的天翼云盘分享链接');
        return;
      }
      setState(() => _parsing = true);
      try {
        final info = await TianyiClient().getShareInfo(shareCode, accessCode: accessCode);
        if (info['fileId']?.toString().isEmpty ?? true) {
          _toast('获取天翼云盘分享信息失败');
          return;
        }
        if (!mounted) return;
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => TianyiSharePage(
            shareCode: shareCode,
            accessCode: accessCode,
          ),
        ));
      } catch (e) {
        _toast('天翼云盘分享解析失败: $e');
      } finally {
        if (mounted) setState(() => _parsing = false);
      }
      return;
    }
    if (_detectType(url) == ShareType.c139) {
      final (shareId, parsedPwd) = C139Client.parseShareUrl(url);
      if (shareId.isEmpty) {
        _toast('无法识别的移动云盘分享链接');
        return;
      }
      final pwd = _pwdController.text.trim().isNotEmpty
          ? _pwdController.text.trim()
          : (parsedPwd ?? '');
      await _saveHistory(url, pwd);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => C139SharePage(shareId: shareId, sharePwd: pwd),
      ));
      return;
    }
    if (_detectType(url) == ShareType.weiyun) {
      final (shareKey, parsedPwd) = WeiyunClient.parseShareUrl(url);
      if (shareKey.isEmpty) {
        _toast('无法识别的腾讯微云分享链接');
        return;
      }
      final pwd = _pwdController.text.trim().isNotEmpty
          ? _pwdController.text.trim()
          : parsedPwd;
      await _saveHistory(url, pwd);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => WeiyunSharePage(shareKey: shareKey, sharePwd: pwd),
      ));
      return;
    }

    if (!app.isLoggedIn) {
      _toast('请先登录夸克账号');
      return;
    }
    final parsed = QuarkClient.parseShareUrl(url);
    if (parsed.pwdId.isEmpty) {
      _toast('无法识别的分享链接');
      return;
    }
    final pwd = _pwdController.text.trim().isEmpty
        ? parsed.passcode
        : _pwdController.text.trim();

    setState(() => _parsing = true);
    try {
      final session = await app.quark.getShareToken(parsed.pwdId, pwd);
      final files = await app.quark.listShare(session, '0');
      await _saveHistory(url, pwd);
      if (!mounted) return;
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => ShareFilesPage(
          session: session,
          initialFiles: files,
          initialName: '分享内容',
        ),
      ));
    } catch (e) {
      _toast('解析失败: $e');
    } finally {
      if (mounted) setState(() => _parsing = false);
    }
  }

  /// 直链（含 GitHub）直接入队
  Future<void> _addDirect(String url) async {
    setState(() => _parsing = true);
    try {
      final name = fileNameOfUrl(url);
      final err = await DownloadService.addDirectUrl(
        url: url,
        fileName: name,
        cookie: '',
        referer: isGithubUrl(url) ? 'https://github.com/' : null,
      );
      if (err != null) throw Exception(err);
      _toast('已加入下载队列：$name');
      DownloadManager.I.startPolling();
    } catch (e) {
      _toast('添加失败: $e');
    } finally {
      if (mounted) setState(() => _parsing = false);
    }
  }

  Future<void> _addBt(String magnet) async {
    setState(() => _parsing = true);
    try {
      final err = await DownloadService.addMagnet(url: magnet);
      if (err != null) throw Exception(err);
      _toast('已添加到下载队列');
    } catch (e) {
      _toast('添加失败: $e');
    } finally {
      if (mounted) setState(() => _parsing = false);
    }
  }

  List<String> _extractUrls(String text) {
    final re = RegExp(r'''https?://[^\s<>"'，。]+''');
    return re.allMatches(text).map((m) => m.group(0)!).toList();
  }

  void _toast(String msg) {
    if (!mounted) return;
    MiuixToast.show(msg);
  }

  Future<void> _pasteFromClipboard() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text?.trim() ?? '';
      if (text.isEmpty) {
        _toast('剪贴板没有文本');
        return;
      }
      _urlController.text = text;
      _urlController.selection =
          TextSelection.collapsed(offset: text.length);
      _toast('已粘贴到输入框');
    } catch (_) {
      _toast('读取剪贴板失败');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    final now = DateTime.now();
    const months = ['一月', '二月', '三月', '四月', '五月', '六月', '七月', '八月', '九月', '十月', '十一月', '十二月'];
    return SafeArea(
      top: true,
      child: MiuixContentColor(
        color: colors.onSurfaceContainer,
        child: CustomScrollView(
          slivers: <Widget>[
            PageTitleSliver(
              title: MiuixText('解析',
                  color: colors.onSurfaceContainer,
                  fontSize: 30,
                  fontWeight: FontWeight.w400),
              trailing: <Widget>[
                const SizedBox(width: 8),
                IconButton(
                  onPressed: () => _showHistory(),
                  icon: const Icon(Icons.history_rounded),
                  iconSize: 22,
                  visualDensity: VisualDensity.compact,
                  constraints: const BoxConstraints.tightFor(
                      width: 36, height: 36),
                  padding: EdgeInsets.zero,
                ),
              ],
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          MiuixText('${now.day} / ${months[now.month - 1]}',
                              fontSize: 30, fontWeight: FontWeight.w800),
                          const SizedBox(height: 2),
                          MiuixText('下午好，解析分享链接',
                              color: colors.primary, fontSize: 14),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              sliver: SliverList(
                delegate: SliverChildListDelegate(<Widget>[
                  _buildInputCard(),
                  if (_history.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Padding(
                      padding: const EdgeInsets.only(left: 4, bottom: 10),
                      child: MiuixText('解析记录',
                          color: colors.onSurfaceSecondary, fontSize: 13),
                    ),
                    ..._history.map(_buildHistoryItem),
                  ],
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInputCard() {
    final colors = MiuixTheme.of(context).colors;
    return AppCard(
      colors: appListCardColors(context),
      child: Padding(padding: const EdgeInsets.all(16), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              MouseRegion(
                cursor: SystemMouseCursors.click,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _pasteFromClipboard,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: AppColors.accentDeep,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: MiuixIcon(icon: Icons.paste_rounded,
                            tint: colors.primary, size: 19),
                      ),
                      const SizedBox(width: 10),
                      MiuixText('粘贴内容',
                          color: colors.onSurfaceContainer,
                          fontSize: 15,
                          fontWeight: FontWeight.w600),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              MiuixText('等待粘贴链接',
                  color: colors.onSurfaceSecondary, fontSize: 12),
            ],
          ),
          const SizedBox(height: 14),
          MiuixLabelField(
            controller: _urlController,
            maxLines: 3,
            minLines: 2,
            label: '粘贴夸克分享链接或包含链接的文本',
            labelFontWeight: FontWeight.w400,
          ),
          const SizedBox(height: 10),
          MiuixLabelField(
            controller: _pwdController,
            label: '提取码（自动识别，可手动修改）',
            singleLine: true,
            labelFontWeight: FontWeight.w400,
          ),
          if (_btMode) ...[
            const SizedBox(height: 10),
            MiuixLabelField(
              controller: _btController,
              maxLines: 2,
              minLines: 1,
              label: '磁力链接或种子文件地址（magnet: 开头）',
              labelFontWeight: FontWeight.w400,
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: MiuixTextButton(
                  _btMode ? '关闭 BT 输入' : '+ 添加BT',
                  onPressed: () => setState(() => _btMode = !_btMode),
                  colors: _btMode
                      ? MiuixButtonColors(color: colors.primary, disabledColor: colors.primary, contentColor: Colors.white, disabledContentColor: Colors.white)
                      : MiuixButtonColors(color: colors.onSurfaceSecondary, disabledColor: colors.onSurfaceSecondary, contentColor: Colors.white, disabledContentColor: Colors.white),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: MiuixButton(
                  onPressed: _parsing ? null : _parse,
                  colors: MiuixButtonColors(
                    color: _parsing ? colors.primaryVariant : colors.primary,
                    disabledColor: _parsing ? colors.primaryVariant : colors.primary,
                    contentColor: Colors.white,
                    disabledContentColor: Colors.white,
                  ),
                  child: MiuixLoadingSwitcher(
                    loading: _parsing,
                    indicatorSize: 18,
                    child: MiuixText('开始解析', color: Colors.white, fontSize: 14),
                  ),
                ),
              ),
            ],
          ),
        ],
        ),
      ),
    );
  }

  Widget _buildHistoryItem(Map<String, String> item) {
    final url = item['url'] ?? '';
    final pwd = item['pwd'] ?? '';
    final colors = MiuixTheme.of(context).colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AppCard(
        colors: appListCardColors(context),
        onPressed: () async {
          _urlController.text = url;
          _pwdController.text = pwd;
          await _parse();
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.accentDeep,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: MiuixIcon(icon: Icons.link_rounded,
                    tint: colors.primary, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MiuixText(url,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        color: colors.onSurfaceContainer, fontSize: 13),
                    const SizedBox(height: 3),
                    MiuixText(
                      pwd.isEmpty ? '无提取码' : '提取码: $pwd',
                      color: colors.onSurfaceSecondary,
                      fontSize: 11,
                    ),
                  ],
                ),
              ),
              MiuixIconButton(
                onPressed: () => _removeHistory(url),
                child: MiuixIcon(icon: Icons.close_rounded,
                    tint: colors.onSurfaceSecondary, size: 18),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _removeHistory(String url) async {
    setState(() {
      _history.removeWhere((e) => e['url'] == url);
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
        'parse_history', _history.map((e) => e.values.join('\u0001')).join('\n'));
  }

  void _showHistory() {
    if (_history.isEmpty) {
      _toast('暂无解析记录');
      return;
    }
    MiuixActionSheet.show<String>(
      context,
      title: '解析记录',
      actions: [
        for (final e in _history)
          (
            icon: Icons.link_rounded,
            text: e['url'] ?? '',
            value: e['url'] ?? '',
            color: null,
          ),
      ],
    ).then((url) {
      if (url == null) return;
      _urlController.text = url;
      _pwdController.text = _history
          .firstWhere((e) => e['url'] == url,
              orElse: () => {'url': url, 'pwd': '', 'time': ''})['pwd'] ??
          '';
      _parse();
    });
  }
}
