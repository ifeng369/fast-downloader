import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../api/aliyun_client.dart';
import '../../api/c139_client.dart';
import '../../api/tianyi_client.dart';
import '../../api/netdisk123_client.dart';
import '../../api/uc_client.dart';
import '../../api/uc_models.dart';
import '../../api/weiyun_client.dart';
import '../../api/weiyun_models.dart';
import '../../api/xunlei_client.dart';
import '../../state/aliyun_state.dart';
import '../../state/app_state.dart';
import '../../state/c139_state.dart';
import '../../state/tianyi_state.dart';
import '../../state/download_manager.dart';
import '../../state/download_service.dart';
import '../../state/netdisk123_state.dart';
import '../../state/uc_state.dart';
import '../../state/weiyun_state.dart';
import '../../state/xunlei_state.dart';
import '../../utils/app_logger.dart';
import '../../utils/format.dart';
import '../../utils/permission.dart';
import '../../widgets/empty_view.dart';
import '../../widgets/file_icon.dart';
import '../../widgets/file_list_anim.dart';
import '../../widgets/miuix_common.dart';
import '../../widgets/netdisk_logo.dart';
import 'aliyun_drive_page.dart';
import 'c139_drive_page.dart';
import 'tianyi_drive_page.dart';
import 'netdisk123_drive_page.dart';
import 'uc_drive_page.dart';
import 'weiyun_drive_page.dart';
import 'xunlei_drive_page.dart';

class _SearchEntry {
  final String id;
  final String name;
  final bool isDir;
  final int size;
  final String space;
  final String pdirKey;
  final String ppdirKey;

  const _SearchEntry({
    required this.id,
    required this.name,
    required this.isDir,
    required this.size,
    this.space = '',
    this.pdirKey = '',
    this.ppdirKey = '',
  });
}

/// UC / 迅雷 / 123 网盘的搜索页。
class OtherSearchPage extends StatefulWidget {
  final NetdiskProvider provider;

  const OtherSearchPage({super.key, required this.provider});

  @override
  State<OtherSearchPage> createState() => _OtherSearchPageState();
}

class _OtherSearchPageState extends State<OtherSearchPage> {
  final _controller = TextEditingController();
  Timer? _debounce;
  bool _searching = false;
  String _keyword = '';
  String? _error;
  List<_SearchEntry> _results = [];

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 450), () => _search(text));
  }

  Future<void> _search(String keyword) async {
    keyword = keyword.trim();
    if (keyword.isEmpty) {
      setState(() {
        _keyword = '';
        _results = [];
        _searching = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _keyword = keyword;
      _searching = true;
      _error = null;
    });
    try {
      List<_SearchEntry> results;
      switch (widget.provider) {
        case NetdiskProvider.uc:
          final ucFiles = await UcState.I.client.searchFiles(keyword);
          results = ucFiles
              .map((f) => _SearchEntry(
                    id: f.fid,
                    name: f.fileName,
                    isDir: f.isDir,
                    size: f.size,
                  ))
              .toList();
          break;
        case NetdiskProvider.xunlei:
          final xunleiFiles = await XunleiState.I.client.searchFiles(keyword);
          results = xunleiFiles
              .map((f) => _SearchEntry(
                    id: f.id,
                    name: f.name,
                    isDir: f.isDir,
                    size: f.size,
                    space: f.space,
                  ))
              .toList();
          break;
        case NetdiskProvider.netdisk123:
          final n123Files = await Netdisk123State.I.client.searchFiles(keyword);
          results = n123Files
              .map((f) => _SearchEntry(
                    id: f.id,
                    name: f.name,
                    isDir: f.isDir,
                    size: f.size,
                  ))
              .toList();
          break;
        case NetdiskProvider.c139:
          final c139Files = await C139State.I.client.searchFiles(keyword);
          results = c139Files
              .map((f) => _SearchEntry(
                    id: f.id,
                    name: f.name,
                    isDir: f.isDir,
                    size: f.size,
                  ))
              .toList();
          break;

        case NetdiskProvider.tianyi:
          final tianyiFiles = await TianyiState.I.client.searchFiles(keyword);
          results = tianyiFiles
              .map((f) => _SearchEntry(
                    id: f.id,
                    name: f.name,
                    isDir: f.isDir,
                    size: f.size,
                  ))
              .toList();
          break;
        case NetdiskProvider.aliyun:
          final aliyunFiles = await AliyunState.I.client.searchFiles(keyword);
          results = aliyunFiles
              .map((f) => _SearchEntry(
                    id: f.id,
                    name: f.name,
                    isDir: f.isDir,
                    size: f.size,
                  ))
              .toList();
          break;
        case NetdiskProvider.weiyun:
          final weiyunFiles = await WeiyunState.I.client.searchFiles(keyword);
          results = weiyunFiles
              .map((f) => _SearchEntry(
                    id: f.id,
                    name: f.name,
                    isDir: f.isDir,
                    size: f.size,
                    pdirKey: f.pdirKey,
                    ppdirKey: f.ppdirKey,
                  ))
              .toList();
          break;
        case NetdiskProvider.quark:
          results = [];
          break;
      }
      if (!mounted || keyword != _keyword) return;
      setState(() {
        _results = results;
        _searching = false;
      });
    } catch (e) {
      if (!mounted || keyword != _keyword) return;
      setState(() {
        _searching = false;
        _error = e.toString();
      });
    }
  }

  String get _providerName => switch (widget.provider) {
        NetdiskProvider.uc => 'UC 网盘',
        NetdiskProvider.xunlei => '迅雷云盘',
        NetdiskProvider.netdisk123 => '123 网盘',
        NetdiskProvider.c139 => '移动云盘',
        NetdiskProvider.tianyi => '天翼云盘',
        NetdiskProvider.aliyun => '阿里云盘',
        NetdiskProvider.weiyun => '腾讯微云',
        NetdiskProvider.quark => '夸克网盘',
      };

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return MiuixScaffold(
      topBar: MiuixTopAppBar(
        title: '搜索',
        navigationIcon: MiuixIconButton(
          onPressed: () => Navigator.of(context).maybePop(),
          child: MiuixIcon(
              icon: Icons.arrow_back_ios_new_rounded,
              tint: colors.onSurfaceContainer,
              size: 20),
        ),
        bottomContent: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Row(
            children: [
              Expanded(
                child: SizedBox(
                  height: 52,
                  child: MiuixLabelField(
                    controller: _controller,
                    onChanged: _onChanged,
                    onSubmitted: _search,
                    label: '搜索 $_providerName 文件名',
                    singleLine: true,
                    leadingIcon: MiuixIcon(
                        icon: Icons.search_rounded,
                        tint: colors.onSurfaceSecondary,
                        size: 18),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              MiuixIconButton(
                onPressed: () {
                  _controller.clear();
                  _search('');
                },
                child: MiuixIcon(icon: Icons.close_rounded, tint: colors.primary),
              ),
            ],
          ),
        ),
      ),
      content: (padding) => Padding(
        padding: padding,
        child: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (_searching) {
      return const Center(child: MiuixCircularProgressIndicator());
    }
    if (_error != null) {
      return EmptyView(
        icon: Icons.cloud_off_rounded,
        text: '搜索失败',
        subText: _error,
        action: MiuixTextButton('重试',
            onPressed: () => _search(_controller.text)),
      );
    }
    if (_keyword.isEmpty) {
      return EmptyView(
        icon: Icons.search_rounded,
        text: '输入关键词搜索',
        subText: '在 $_providerName 中按文件名搜索',
      );
    }
    if (_results.isEmpty) {
      return const EmptyView(
        icon: Icons.search_off_rounded,
        text: '没有找到相关内容',
      );
    }
    return MiuixPullToRefresh(
      isRefreshing: _searching,
      onRefresh: () => _search(_keyword),
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        itemCount: _results.length,
        separatorBuilder: (_, _) => const SizedBox(height: 10),
        itemBuilder: (_, i) => StaggeredFileItem(
          index: i,
          child: _buildItem(_results[i]),
        ),
      ),
    );
  }

  Widget _buildItem(_SearchEntry item) {
    final colors = MiuixTheme.of(context).colors;
    return AppCard(
      colors: appListCardColors(context),
      onPressed: () {
        if (item.isDir) {
          _openFolder(item);
        } else {
          _showFileActions(item);
        }
      },
      child: Container(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            FileIcon(isDir: item.isDir, name: item.name),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  MiuixText(
                    item.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    color: colors.onSurfaceContainer,
                    fontSize: 14,
                    fontWeight: FontWeight.w400,
                  ),
                  const SizedBox(height: 4),
                  MiuixText(
                    item.isDir ? '文件夹' : formatBytes(item.size),
                    color: colors.onSurfaceSecondary,
                    fontSize: 12,
                  ),
                ],
              ),
            ),
            MiuixIcon(
                icon: Icons.chevron_right_rounded,
                tint: colors.onSurfaceSecondary,
                size: 20),
          ],
        ),
      ),
    );
  }

  void _openFolder(_SearchEntry item) {
    final page = switch (widget.provider) {
      NetdiskProvider.uc => UcDrivePage(
          initialDirFid: item.id,
          initialName: item.name,
        ),
      NetdiskProvider.xunlei => XunleiDrivePage(
          initialId: item.id,
          initialSpace: item.space,
          initialName: item.name,
        ),
      NetdiskProvider.netdisk123 => Netdisk123DrivePage(
          initialId: item.id,
          initialName: item.name,
        ),
      NetdiskProvider.c139 => C139DrivePage(
          initialId: item.id,
          initialName: item.name,
        ),
      NetdiskProvider.tianyi => TianyiDrivePage(
          initialId: item.id,
          initialName: item.name,
        ),
      NetdiskProvider.aliyun => AliyunDrivePage(
          initialId: item.id,
          initialName: item.name,
        ),
      NetdiskProvider.weiyun => WeiyunDrivePage(
          initialDirKey: item.id,
          initialName: item.name,
        ),
      NetdiskProvider.quark => null,
    };
    if (page == null) return;
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
  }

  void _showFileActions(_SearchEntry item) {
    MiuixActionSheet.show<String>(
      context,
      title: item.name,
      actions: [
        (icon: Icons.download_rounded, text: '立即下载', value: 'download', color: null),
      ],
    ).then((v) {
      if (v == 'download') _download(item);
    });
  }

  Future<void> _download(_SearchEntry item) async {
    final ok = await ensureStoragePermission(context);
    if (!ok || !mounted) return;
    try {
      final app = AppState.I;
      final base = await app.effectiveDownloadDir();
      String? err;
      switch (widget.provider) {
        case NetdiskProvider.uc:
          final (infos, cookie) =
              await UcState.I.client.getDownloadInfo([item.id]);
          if (infos.isEmpty || infos.first.url.isEmpty) {
            throw Exception('未获取到下载地址');
          }
          err = await DownloadService.addDirectUrl(
            url: infos.first.url,
            fileName: infos.first.fileName.isNotEmpty
                ? infos.first.fileName
                : item.name,
            cookie: cookie,
            path: base,
            batchTotal: 1,
            maxConnections: app.ucConnections,
            referer: UcClient.referer,
            userAgent: UcClient.uaPc,
          );
          break;
        case NetdiskProvider.xunlei:
          final detail = await XunleiState.I.client
              .getFileDetail(item.id, space: item.space);
          final xunleiUrl = detail.downloadUrlFor();
          if (xunleiUrl.isEmpty) throw Exception('未获取到下载地址');
          err = await DownloadService.addDirectUrl(
            url: xunleiUrl,
            fileName: detail.name,
            cookie: '',
            path: base,
            maxConnections: app.xunleiConnections,
            referer: 'https://pan.xunlei.com/',
            userAgent: XunleiClient.downloadUa,
          );
          break;
        case NetdiskProvider.netdisk123:
          final f = Netdisk123File(
            id: item.id,
            name: item.name,
            size: item.size,
            isDir: false,
          );
          final n123Url = await Netdisk123State.I.client.getDownloadUrl(f);
          if (n123Url.isEmpty) throw Exception('未获取到下载地址');
          err = await DownloadService.addDirectUrl(
            url: n123Url,
            fileName: item.name,
            cookie: '',
            path: base,
            maxConnections: app.netdisk123Connections,
            referer: 'https://www.123pan.com/',
            userAgent: Netdisk123Client.ua,
          );
          break;
        case NetdiskProvider.c139:
          final c139File = C139File(
            id: item.id,
            name: item.name,
            size: item.size,
            isDir: false,
          );
          final c139Url =
              await C139State.I.client.getDownloadUrl(c139File);
          if (c139Url.isEmpty) throw Exception('未获取到下载地址');
          err = await DownloadService.addDirectUrl(
            url: c139Url,
            fileName: item.name,
            cookie: '',
            path: base,
            maxConnections: 32,
            referer: C139Client.downloadReferer,
            userAgent: C139Client.pcUa,
          );
          break;

        case NetdiskProvider.tianyi:
          final tianyiUrl = await TianyiState.I.client.getDownloadUrl(item.id, item.name);
          if (tianyiUrl.isEmpty) throw Exception('未获取到下载地址');
          err = await DownloadService.addDirectUrl(
            url: tianyiUrl,
            fileName: item.name,
            cookie: '',
            path: base,
            maxConnections: AppState.I.tianyiConnections,
            referer: 'https://cloud.189.cn/',
            userAgent: TianyiClient.pcUa,
          );
          break;
        case NetdiskProvider.aliyun:
          final aliyunFile = AliyunFile(
            id: item.id,
            name: item.name,
            size: item.size,
            isDir: false,
          );
          final aliyunUrl =
              await AliyunState.I.client.getDownloadUrl(aliyunFile);
          if (aliyunUrl.isEmpty) throw Exception('未获取到下载地址');
          err = await DownloadService.addDirectUrl(
            url: aliyunUrl,
            fileName: item.name,
            cookie: '',
            path: base,
            maxConnections: app.aliyunConnections,
            referer: AliyunClient.driveReferer,
            userAgent: AliyunClient.pcUa,
          );
          break;
        case NetdiskProvider.weiyun:
          final entry = WeiyunEntry(
            id: item.id,
            name: item.name,
            isDir: false,
            size: item.size,
            sha: '',
            mtime: 0,
            pdirKey: item.pdirKey,
            ppdirKey: item.ppdirKey,
          );
          final infos = await WeiyunState.I.client.getDownloadInfo([entry]);
          if (infos.isEmpty || infos.first.url.isEmpty) {
            throw Exception('未获取到下载地址');
          }
          final info = infos.first;
          err = await DownloadService.addDirectUrl(
            url: info.url,
            fileName: info.fileName.isNotEmpty ? info.fileName : item.name,
            cookie: info.downloadCookie.isEmpty
                ? WeiyunState.I.client.cookie
                : info.downloadCookie,
            path: base,
            batchTotal: 1,
            maxConnections: app.weiyunConnections,
            referer: WeiyunClient.referer,
            userAgent: WeiyunClient.uaPc,
          );
          break;
        case NetdiskProvider.quark:
          return;
      }
      if (err != null) throw Exception(err);
      if (!mounted) return;
      MiuixToast.show('已加入下载队列');
      DownloadManager.I.startPolling();
    } catch (e) {
      AppLogger.I.e('search', '下载失败 ${item.name}: $e');
      if (mounted) MiuixToast.show('下载失败: $e');
    }
  }
}
