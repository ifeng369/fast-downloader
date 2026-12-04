import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../utils/types.dart';
import 'quark_models.dart';
import 'uc_models.dart';

class UcException implements Exception {
  final int code;
  final String message;

  UcException(this.code, this.message);

  @override
  String toString() => message;
}

/// UC 网盘接口客户端。
///
/// 契约来自对 `drive.uc.cn` 网页端的实测（与夸克同一套 clouddrive 协议，
/// 只是 host / `pr` 参数不同）：
/// - 列表：`GET  {api}/file/sort?pdir_fid=&_page=&_size=&_fetch_total=1&_fetch_sub_dirs=0&_sort=`
/// - 直链：`POST {api}/file/download` body `{fids:[...]}`（支持批量）
/// - 账号：`GET  {api}/member`
///
/// 直链 CDN（dl-pc-*.drive.uc.cn）不带 Cookie 会返回 412，下载时必须把
/// [downloadCookieSnapshot] 一起交给下载引擎，并带 `Referer: https://drive.uc.cn/`。
class UcClient {
  static const api = 'https://pc-api.uc.cn/1/clouddrive';

  /// Referer 用（带结尾斜杠）
  static const referer = 'https://drive.uc.cn/';

  /// Origin 用：UC 的 CORS 白名单按精确值匹配，**不能带结尾斜杠**
  /// （带斜杠会返回 403 Invalid CORS request）
  static const origin = 'https://drive.uc.cn';

  static const rootFid = '0';

  static const uaPc =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  static const _params = {'pr': 'UCBrowser', 'fr': 'pc'};

  final Dio _dio;
  String cookie = '';

  UcClient()
      : _dio = Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 30),
        ));

  bool get hasLogin => cookie.isNotEmpty;

  /// 规范化 Cookie：折叠换行/制表符（F12 复制常带），丢弃空段和无 `=` 的段。
  ///
  /// 不处理的话，含换行的 Cookie 作为 HTTP 头会抛 ArgumentError，
  /// 表现为"点了登录没反应"（异常被吞在错误提示里）。
  static String normalizeCookie(String raw) {
    return raw
        .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
        .split(';')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty && e.contains('='))
        .join('; ');
  }

  void setCookie(String c) {
    cookie = normalizeCookie(c);
  }

  String get downloadCookieSnapshot => cookie;

  /// 刷新短期会话 cookie `__puus`。
  ///
  /// 实测：任何已登录请求（`/config`、`/member`、`/file/sort`）都会在响应头
  /// 下发新的 `__puus`（Max-Age=86400，24 小时滑动续期），[mergeSetCookie]
  /// 已自动并入 [cookie]。这里主动打一次轻量 `/config` 做保活。
  /// 只有长期凭据 `__pus` 过期才需要用户重新粘贴 Cookie。
  Future<void> refreshSession() async {
    if (cookie.isEmpty) return;
    try {
      await _request('GET', '$api/config');
    } catch (_) {
      // 刷新失败保留旧 Cookie，下次再试
    }
  }

  /// 登录态失效类错误码（需要重新登录，重试无意义）
  static bool isAuthError(int code) => code == 31001 || code == 401;

  // ---------------- HTTP 基础设施 ----------------

  Future<Response<dynamic>> _request(
    String method,
    String url, {
    Map<String, dynamic>? params,
    Object? data,
    String? userAgent,
    CancelToken? cancelToken,
  }) async {
    final headers = <String, dynamic>{
      'Accept': 'application/json, text/plain, */*',
      'Content-Type': 'application/json',
      'Origin': origin,
      'Referer': referer,
      'User-Agent': userAgent ?? uaPc,
      if (cookie.isNotEmpty) 'Cookie': cookie,
    };
    final resp = await _dio.request(
      url,
      data: data,
      queryParameters: {..._params, ...?params},
      options: Options(
        method: method,
        headers: headers,
        validateStatus: (_) => true,
      ),
      cancelToken: cancelToken,
    );
    _mergeSetCookie(resp);
    return resp;
  }

  /// 合并服务端下发的 Set-Cookie（UC 会在会话刷新时续期 __sdid 等）
  void _mergeSetCookie(Response<dynamic> resp) {
    final setCookies = resp.headers['set-cookie'];
    if (setCookies == null || setCookies.isEmpty) return;
    final entries = <String, String>{};
    for (final raw in setCookies) {
      final seg = raw.split(';').first.trim();
      final eq = seg.indexOf('=');
      if (eq <= 0) continue;
      entries[seg.substring(0, eq).trim()] = seg.substring(eq + 1).trim();
    }
    if (entries.isEmpty) return;
    final kept = <String>[];
    for (final part in cookie.split(';')) {
      final t = part.trim();
      if (t.isEmpty) continue;
      if (entries.containsKey(t.split('=').first)) continue;
      kept.add(t);
    }
    for (final e in entries.entries) {
      kept.add('${e.key}=${e.value}');
    }
    cookie = kept.join('; ');
  }

  Map<String, dynamic> _parseBody(Response<dynamic> resp) {
    final body = resp.data;
    if (body is String) {
      if (body.isEmpty) return {};
      final decoded = jsonDecode(body);
      return decoded is Map ? decoded.cast<String, dynamic>() : {};
    }
    if (body is Map) return body.cast<String, dynamic>();
    return {};
  }

  dynamic _check(Map<String, dynamic> body) {
    final raw = body['code'];
    final code = raw == null ? 0 : toInt(raw, fallback: -1);
    if (code != 0) {
      final msg = body['message']?.toString() ?? '';
      if (isAuthError(code)) {
        throw UcException(
            code, msg.isEmpty ? '登录已失效，请重新登录' : '登录已失效，请重新登录（$msg）');
      }
      throw UcException(code, msg.isEmpty ? '请求失败（$code）' : msg);
    }
    return body['data'];
  }

  Future<dynamic> _get(
    String url, {
    Map<String, dynamic>? params,
    String? userAgent,
    CancelToken? cancelToken,
  }) async {
    final resp = await _request('GET', url,
        params: params, userAgent: userAgent, cancelToken: cancelToken);
    return _check(_parseBody(resp));
  }

  Future<dynamic> _post(
    String url, {
    Map<String, dynamic>? params,
    Object? data,
    String? userAgent,
    CancelToken? cancelToken,
  }) async {
    final resp = await _request('POST', url,
        params: params,
        data: data,
        userAgent: userAgent,
        cancelToken: cancelToken);
    return _check(_parseBody(resp));
  }

  // ---------------- 账号 ----------------

  Future<UcUserInfo> getUserInfo() async {
    final data = await _get('$api/member');
    if (data is! Map) {
      throw UcException(31001, '登录状态无效，请重新登录');
    }
    return UcUserInfo.fromJson({'data': data});
  }

  // ---------------- 我的网盘 ----------------

  /// 列出目录内容（自动翻页拉取全部；根目录 [rootFid] = '0'）
  Future<List<UcFile>> listFiles(String pdirFid,
      {int page = 1, int size = 100}) async {
    final files = <UcFile>[];
    var total = -1;
    while (total < 0 || files.length < total) {
      final resp = await _request('GET', '$api/file/sort', params: {
        'pdir_fid': pdirFid,
        '_page': page,
        '_size': size,
        '_fetch_total': 1,
        '_fetch_sub_dirs': 0,
        '_sort': 'file_type:asc,updated_at:desc',
      });
      final body = _parseBody(resp);
      final data = _check(body);
      if (data is! Map) break;
      final list = data['list'];
      if (list is! List) break;
      files.addAll(list
          .whereType<Map>()
          .map((e) => UcFile.fromJson(e.cast<String, dynamic>())));
      final meta = body['metadata'];
      total = meta is Map ? toInt(meta['_total'], fallback: -1) : -1;
      if (list.isEmpty) break;
      if (total < 0 && list.length < size) break;
      page++;
      if (page > 500) break;
    }
    return files;
  }

  /// 搜索文件（同一套 clouddrive 协议）。
  Future<List<UcFile>> searchFiles(String keyword,
      {int page = 1, int size = 50}) async {
    final resp = await _request('GET', '$api/file/search', params: {
      'q': keyword,
      '_page': page,
      '_size': size,
      '_fetch_total': 1,
      '_sort': 'file_type:asc,updated_at:desc',
      '_is_hl': 1,
    });
    final data = _check(_parseBody(resp));
    final list = data is Map ? data['list'] : null;
    if (list is! List) return [];
    return list
        .whereType<Map>()
        .map((e) => UcFile.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  /// 批量获取下载直链。返回 (直链列表, 含最新 `__puus` 的 cookie)。
  Future<(List<UcDownloadInfo>, String)> getDownloadInfo(
      List<String> fids) async {
    if (fids.isEmpty) return (<UcDownloadInfo>[], downloadCookieSnapshot);
    return _downloadWithRetry({
      'fids': fids,
      'pwd_id': '',
      'stoken': '',
      'fids_token': List<String>.filled(fids.length, ''),
    });
  }

  // ---------------- 删除 ----------------

  /// 删除文件/文件夹（移入回收站）。
  ///
  /// body 形态实测：`{"filelist": [fid, ...]}`（字符串数组；传对象数组会 500）。
  /// 服务端异步执行并返回 task_id，这里稍等后由调用方刷新列表。
  Future<String> deleteFiles(List<String> fids) async {
    if (fids.isEmpty) return '';
    final data = await _post('$api/file/delete', data: {'filelist': fids});
    await Future<void>.delayed(const Duration(milliseconds: 600));
    return data is Map ? (data['task_id']?.toString() ?? '') : '';
  }

  /// 重命名文件/文件夹。
  Future<void> renameFile(String fid, String newName) async {
    await _post('$api/file/rename', data: {
      'fid': fid,
      'file_name': newName,
    });
  }

  /// 新建文件夹，返回新目录 fid。
  Future<String> createFolder(String parentFid, String name) async {
    final data = await _post('$api/file', data: {
      'pdir_fid': parentFid,
      'file_name': name,
      'dir_path': '',
      'dir_init_lock': false,
    });
    final fid = data is Map ? (data['fid']?.toString() ?? '') : '';
    if (fid.isEmpty) throw UcException(-1, '创建文件夹失败');
    return fid;
  }

  /// 批量移动到指定目录（根目录 fid 为 '0'）。
  Future<void> moveFiles(List<String> fids, String toPdirFid) async {
    if (fids.isEmpty) return;
    await _post('$api/file/move', data: {
      'action_type': 1,
      'exclude_fids': <String>[],
      'filelist': fids,
      'to_pdir_fid': toPdirFid,
    });
  }

  // ---------------- 上传 ----------------

  static const _ossUserAgent =
      'aliyun-sdk-js/6.6.1 Chrome 98.0.4758.80 on Windows 10 64-bit';

  /// 上传单个文件（UC 与夸克同一套 OSS 协议）。
  Future<void> uploadFile({
    required File file,
    required String fileName,
    required String pdirFid,
    CancelToken? cancelToken,
    void Function(int sent, int total)? onProgress,
  }) async {
    final size = await file.length();
    onProgress?.call(0, size);
    final md5Hex = (await md5.bind(file.openRead()).first).toString();
    final sha1Hex = (await sha1.bind(file.openRead()).first).toString();
    final stat = await file.stat();
    final created = stat.modified.millisecondsSinceEpoch;
    final resp = await _request('POST', '$api/file/upload/pre',
        data: {
          'ccp_hash_update': true,
          'dir_name': '',
          'file_name': fileName,
          'format_type': 'application/octet-stream',
          'l_created_at': created,
          'l_updated_at': created,
          'pdir_fid': pdirFid,
          'size': size,
        },
        cancelToken: cancelToken);
    final body = _parseBody(resp);
    _check(body);
    final session = QuarkUploadSession.fromJson(body);
    if (session.finish) {
      onProgress?.call(size, size);
      return;
    }
    if (await uploadHash(
        md5: md5Hex, sha1: sha1Hex, taskId: session.taskId)) {
      onProgress?.call(size, size);
      return;
    }
    final partSize =
        session.partSize > 0 ? session.partSize : 10 * 1024 * 1024;
    var offset = 0;
    var partNumber = 1;
    final etags = <String>[];
    final raf = await file.open();
    try {
      while (offset < size) {
        if (cancelToken?.isCancelled == true) return;
        final len = partSize < size - offset ? partSize : size - offset;
        final bytes = await raf.read(len);
        final timeStr = _httpDate();
        final authMeta = 'PUT\n\napplication/octet-stream\n$timeStr\n'
            'x-oss-date:$timeStr\n'
            'x-oss-user-agent:$_ossUserAgent\n'
            '/${session.bucket}/${session.objKey}?partNumber=$partNumber&uploadId=${session.uploadId}';
        final authKey = await _post('$api/file/upload/auth',
            data: {
              'auth_info': session.authInfo,
              'auth_meta': authMeta,
              'task_id': session.taskId,
            },
            cancelToken: cancelToken);
        final key = authKey is Map ? (authKey['auth_key']?.toString() ?? '') : '';
        if (key.isEmpty) throw UcException(-1, '获取上传授权失败');
        final put = await _dio.put(
          _ossBase(session),
          queryParameters: {
            'partNumber': partNumber,
            'uploadId': session.uploadId
          },
          data: bytes,
          options: Options(
            headers: {
              'Authorization': key,
              'Content-Type': 'application/octet-stream',
              'Referer': referer,
              'x-oss-date': timeStr,
              'x-oss-user-agent': _ossUserAgent,
            },
            validateStatus: (_) => true,
            receiveTimeout: const Duration(seconds: 120),
          ),
          cancelToken: cancelToken,
        );
        if (put.statusCode != 200) {
          throw UcException(put.statusCode ?? -1,
              '上传分片 $partNumber 失败 (HTTP ${put.statusCode})');
        }
        final etag = (put.headers.value('etag') ?? '').replaceAll('"', '');
        if (etag.isEmpty) throw UcException(-1, '上传分片 $partNumber 未返回 ETag');
        etags.add(etag);
        offset += len;
        partNumber++;
        onProgress?.call(offset, size);
      }
    } finally {
      await raf.close();
    }
    final xml = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln('<CompleteMultipartUpload>');
    for (var i = 0; i < etags.length; i++) {
      xml
        ..writeln('<Part>')
        ..writeln('<PartNumber>${i + 1}</PartNumber>')
        ..writeln('<ETag>"${etags[i]}"</ETag>')
        ..writeln('</Part>');
    }
    xml.writeln('</CompleteMultipartUpload>');
    final xmlStr = xml.toString();
    final contentMd5 = base64Encode(md5.convert(utf8.encode(xmlStr)).bytes);
    final callback = jsonEncode({
      if (session.callbackUrl.isNotEmpty) 'callbackUrl': session.callbackUrl,
      if (session.callbackBody.isNotEmpty) 'callbackBody': session.callbackBody,
    });
    final callbackBase64 = base64Encode(utf8.encode(callback));
    final timeStr = _httpDate();
    final authMeta = 'POST\n$contentMd5\napplication/xml\n$timeStr\n'
        'x-oss-callback:$callbackBase64\n'
        'x-oss-date:$timeStr\n'
        'x-oss-user-agent:$_ossUserAgent\n'
        '/${session.bucket}/${session.objKey}?uploadId=${session.uploadId}';
    final auth = await _post('$api/file/upload/auth',
        data: {
          'auth_info': session.authInfo,
          'auth_meta': authMeta,
          'task_id': session.taskId,
        },
        cancelToken: cancelToken);
    final authKey = auth is Map ? (auth['auth_key']?.toString() ?? '') : '';
    if (authKey.isEmpty) throw UcException(-1, '获取上传授权失败');
    final complete = await _dio.post(
      _ossBase(session),
      queryParameters: {'uploadId': session.uploadId},
      data: xmlStr,
      options: Options(
        headers: {
          'Authorization': authKey,
          'Content-MD5': contentMd5,
          'Content-Type': 'application/xml',
          'Referer': referer,
          'x-oss-callback': callbackBase64,
          'x-oss-date': timeStr,
          'x-oss-user-agent': _ossUserAgent,
        },
        validateStatus: (_) => true,
        receiveTimeout: const Duration(seconds: 120),
      ),
      cancelToken: cancelToken,
    );
    if (complete.statusCode != 200 && complete.statusCode != 203) {
      throw UcException(complete.statusCode ?? -1,
          '合并分片失败 (HTTP ${complete.statusCode})');
    }
    await _post('$api/file/upload/finish',
        data: {'obj_key': session.objKey, 'task_id': session.taskId},
        cancelToken: cancelToken);
    onProgress?.call(size, size);
  }

  Future<bool> uploadHash({
    required String md5,
    required String sha1,
    required String taskId,
  }) async {
    final data = await _post('$api/file/update/hash',
        data: {'md5': md5, 'sha1': sha1, 'task_id': taskId});
    return data is Map && data['finish'] == true;
  }

  String _ossBase(QuarkUploadSession s) {
    var host = s.uploadUrl;
    if (host.startsWith('https://')) {
      host = host.substring(8);
    } else if (host.startsWith('http://')) {
      host = host.substring(7);
    }
    return 'https://${s.bucket}.$host/${s.objKey}';
  }

  static String _httpDate() => HttpDate.format(DateTime.now().toUtc());

  // ---------------- 分享 ----------------

  static final _shareUrlRe =
      RegExp(r'(?:drive|fast)\.uc\.cn/s/([0-9A-Za-z]+)', caseSensitive: false);
  static final _pwdQueryRe = RegExp(
      r'[?&#](?:pwd|passcode|password|code)=([0-9A-Za-z_-]{2,12})',
      caseSensitive: false);
  static final _pwdCnRe = RegExp(
      r'(?:提取码|提取碼|访问码|訪問碼|密码|密碼|口令)\s*[:：=]?\s*([0-9A-Za-z_-]{2,12})');

  /// 从分享链接/文本里取 (pwdId, passcode)。
  /// 支持 `?pwd=xxxx`、「提取码:xxxx」以及纯 pwd_id（8 位以上字母数字）。
  static ({String pwdId, String passcode}) parseShareUrl(String text) {
    final t = text.trim();
    var pwdId = _shareUrlRe.firstMatch(t)?.group(1) ?? '';
    if (pwdId.isEmpty && RegExp(r'^[0-9A-Za-z]{8,}$').hasMatch(t)) {
      pwdId = t;
    }
    var passcode = '';
    for (final re in [_pwdQueryRe, _pwdCnRe]) {
      final m = re.firstMatch(t);
      if (m != null) {
        passcode = m.group(1) ?? '';
        break;
      }
    }
    return (pwdId: pwdId, passcode: passcode);
  }

  /// 分享令牌（游客/登录都可用；登录态直链速度更快）
  Future<UcShareSession> getShareToken(String pwdId, String passcode) async {
    try {
      final data = await _post('$api/share/sharepage/token',
          data: {'pwd_id': pwdId, 'passcode': passcode});
      final stoken = data is Map ? (data['stoken']?.toString() ?? '') : '';
      if (stoken.isEmpty) throw UcException(-1, '取不到分享令牌');
      return UcShareSession(
          pwdId: pwdId, passcode: passcode, stoken: stoken);
    } on UcException catch (e) {
      throw UcException(e.code, _shareMessage(e));
    }
  }

  /// 列出分享内的目录内容（自动翻页）
  Future<List<UcShareFile>> listShare(UcShareSession session,
      String pdirFid) async {
    final files = <UcShareFile>[];
    var page = 1;
    var total = -1;
    const size = 100;
    while (total < 0 || files.length < total) {
      final resp =
          await _request('GET', '$api/share/sharepage/detail', params: {
        'pwd_id': session.pwdId,
        'stoken': session.stoken,
        'pdir_fid': pdirFid,
        'force': 0,
        '_page': page,
        '_size': size,
        '_fetch_banner': 1,
        '_fetch_share': 1,
        '_fetch_total': 1,
        '_sort': 'file_type:asc,updated_at:desc',
      });
      final body = _parseBody(resp);
      final data = _check(body);
      if (data is! Map) break;
      final list = data['list'];
      if (list is! List) break;
      files.addAll(list
          .whereType<Map>()
          .map((e) => UcShareFile.fromJson(e.cast<String, dynamic>())));
      final meta = body['metadata'];
      total = meta is Map ? toInt(meta['_total'], fallback: -1) : -1;
      if (list.isEmpty) break;
      if (total < 0 && list.length < size) break;
      page++;
      if (page > 500) break;
    }
    return files;
  }

  /// 取分享文件的直链（**无需转存**，与网页端"直接下载"同一路径）。
  /// 需要把每个文件的 [UcShareFile.fidToken] 一并回传。
  Future<(List<UcDownloadInfo>, String)> getShareDownloadInfo(
      UcShareSession session, List<UcShareFile> files) async {
    if (files.isEmpty) return (<UcDownloadInfo>[], downloadCookieSnapshot);
    return _downloadWithRetry({
      'fids': files.map((e) => e.fid).toList(),
      'pwd_id': session.pwdId,
      'stoken': session.stoken,
      'fids_token': files.map((e) => e.fidToken).toList(),
    });
  }

  /// 转存分享文件到自己的网盘（网页端「保存到我的网盘」同一路径）。
  ///
  /// 服务端返回 `task_id` 时轮询 `/task` 直到 status=2（完成）/3（失败）。
  Future<void> saveShare(
    UcShareSession session,
    List<UcShareFile> files,
    String toPdirFid,
  ) async {
    if (files.isEmpty) return;
    final data = await _post('$api/share/sharepage/save', data: {
      'fid_list': files.map((e) => e.fid).toList(),
      'fid_token_list': files.map((e) => e.fidToken).toList(),
      'to_pdir_fid': toPdirFid,
      'pwd_id': session.pwdId,
      'stoken': session.stoken,
      'pdir_fid': '0',
      'scene': 'link',
    });
    final taskId = data is Map ? toStr(data['task_id']) : '';
    if (taskId.isNotEmpty) await _waitTask(taskId);
  }

  /// 等待异步任务（转存/批量操作）完成
  Future<void> _waitTask(String taskId, {int maxRetry = 120}) async {
    for (var i = 0; i < maxRetry; i++) {
      await Future.delayed(const Duration(milliseconds: 800));
      try {
        final data = await _get('$api/task', params: {
          'task_id': taskId,
          'retry_index': i,
        });
        final status = data is Map ? toInt(data['status'], fallback: -1) : -1;
        if (status == 2) return;
        if (status == 3) throw UcException(-1, '转存任务失败');
      } on UcException {
        rethrow;
      } catch (_) {
        // 网络抖动继续等待
      }
    }
    throw UcException(-1, '转存任务超时');
  }

  static String _shareMessage(UcException e) {
    switch (e.code) {
      case 41008:
        return '这个分享需要提取码，请在「提取码」里填上';
      case 41007:
        return '提取码不对，改一下再试';
      case 41006:
        return '分享不存在或已经失效';
      default:
        return e.message;
    }
  }

  /// 统一的直链请求：UC 该接口偶发瞬时 `21001 file not found`
  /// （网页端同样带 retry:4），对非登录类错误重试两次。
  Future<(List<UcDownloadInfo>, String)> _downloadWithRetry(
      Map<String, dynamic> body) async {
    UcException? lastError;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        final data = await _post('$api/file/download', data: body);
        final raw = data is List ? data : (data is Map ? [data] : const []);
        final infos = raw
            .whereType<Map>()
            .map((e) => UcDownloadInfo.fromJson(e.cast<String, dynamic>()))
            .where((e) => e.url.isNotEmpty)
            .toList();
        // 响应头里的 Set-Cookie 已并入 cookie，这里取续期后的快照交给下载引擎
        if (infos.isNotEmpty) return (infos, downloadCookieSnapshot);
        lastError = UcException(-1, '未获取到下载直链（文件可能正在打包）');
      } on UcException catch (e) {
        if (isAuthError(e.code)) rethrow;
        lastError = e;
      }
      if (attempt < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    }
    throw lastError ?? UcException(-1, '获取下载直链失败');
  }
}
