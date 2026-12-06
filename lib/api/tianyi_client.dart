import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

class TianyiException implements Exception {
  TianyiException(this.message, {this.code});
  final String message;
  final String? code;
  @override
  String toString() => 'TianyiException($code): $message';
}

class TianyiFile {
  TianyiFile({
    required this.id,
    required this.name,
    required this.size,
    required this.isDir,
    this.lastOpTime = '',
  });

  final String id;
  final String name;
  final int size;
  final bool isDir;
  final String lastOpTime;

  factory TianyiFile.fromJson(Map<String, dynamic> json, {required bool isDir}) {
    return TianyiFile(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      size: _toInt(json['size']),
      isDir: isDir,
      lastOpTime: (json['lastOpTime'] ?? json['createDate'] ?? '').toString(),
    );
  }

  static int _toInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }
}

class TianyiCredential {
  TianyiCredential({required this.cookie, this.browserId = '', this.nickname = ''});
  final String cookie;
  final String browserId;
  final String nickname;

  Map<String, dynamic> toJson() => {
        'cookie': cookie,
        'browserId': browserId,
        'nickname': nickname,
      };

  factory TianyiCredential.fromJson(Map<String, dynamic> json) {
    return TianyiCredential(
      cookie: (json['cookie'] ?? '').toString(),
      browserId: (json['browserId'] ?? '').toString(),
      nickname: (json['nickname'] ?? json['nickName'] ?? '').toString(),
    );
  }
}

class TianyiClient {
  TianyiClient({TianyiCredential? credential, Dio? dio})
      : _credential = credential,
        _dio = dio ?? Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 30),
          sendTimeout: const Duration(seconds: 60),
          followRedirects: false,
          validateStatus: (c) => c != null && c < 500,
        ));

  static const String rootId = '-11';
  static const String desktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
  static const String mobileUa =
      'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36';
  static const String pcUa = desktopUa;
  static const String _appKey = '600100422';

  TianyiCredential? _credential;
  final Dio _dio;

  TianyiCredential? get credential => _credential;
  bool get hasCredential => (_credential?.cookie ?? '').isNotEmpty;

  void updateCredential(TianyiCredential credential) {
    _credential = credential;
  }

  static TianyiCredential parseCredential(String raw) {
    final trimmed = raw.trim();
    final obj = _tryJson(trimmed);
    if (obj != null) {
      final cookie = (obj['cookie'] ?? '').toString().trim();
      final browserId = (obj['browserId'] ?? '').toString().trim();
      final nickname = (obj['nickname'] ?? obj['nickName'] ?? '').toString().trim();
      if (cookie.isNotEmpty) {
        return TianyiCredential(cookie: cookie, browserId: browserId, nickname: nickname);
      }
    }
    // raw cookie or key=value pairs
    if (trimmed.contains(';') || trimmed.toLowerCase().contains('cookie_login_user=')) {
      return TianyiCredential(cookie: trimmed);
    }
    throw TianyiException('未识别到天翼云盘 Cookie，请粘贴 cloud.189.cn 的 Cookie');
  }

  static Map<String, dynamic>? _tryJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  Map<String, String> _headers({String? referer, String ua = desktopUa, bool jsonAccept = true}) {
    final c = _credential;
    if (c == null || c.cookie.isEmpty) {
      throw TianyiException('天翼云盘未登录，请先导入 Cookie');
    }
    return {
      'Cookie': c.cookie,
      'User-Agent': ua,
      'Accept': jsonAccept ? 'application/json;charset=UTF-8' : '*/*',
      'Referer': referer ?? 'https://cloud.189.cn/',
      'Sign-Type': '1',
      if (c.browserId.isNotEmpty) 'Browser-Id': c.browserId,
    };
  }

  Future<Map<String, dynamic>> _getJson(String url, {Map<String, dynamic>? query, String? referer, String ua = desktopUa}) async {
    final q = <String, dynamic>{...?query};
    q.putIfAbsent('noCache', () => '0.${DateTime.now().millisecondsSinceEpoch}');
    final resp = await _dio.get(url,
        queryParameters: q,
        options: Options(headers: _headers(referer: referer, ua: ua), responseType: ResponseType.plain));
    _mergeSetCookie(resp);
    return _decodeResponse(resp);
  }

  Future<Map<String, dynamic>> _postForm(String url, Map<String, dynamic> data, {String? referer, String ua = desktopUa}) async {
    final resp = await _dio.post(url,
        data: FormData.fromMap(data),
        options: Options(headers: _headers(referer: referer, ua: ua), contentType: 'application/x-www-form-urlencoded', responseType: ResponseType.plain));
    _mergeSetCookie(resp);
    return _decodeResponse(resp);
  }

  /// 服务端在保活/访问时可能续期 `COOKIE_LOGIN_USER` 等 Cookie，
  /// 把 Set-Cookie 合并回凭据，配合定时保活实现真正的「自动续期」。
  void _mergeSetCookie(Response resp) {
    final raw = resp.headers['set-cookie'];
    if (raw == null || raw.isEmpty) return;
    final cred = _credential;
    if (cred == null || cred.cookie.isEmpty) return;
    final map = <String, String>{};
    for (final part in cred.cookie.split(';')) {
      final t = part.trim();
      if (t.isEmpty) continue;
      final i = t.indexOf('=');
      if (i <= 0) continue;
      map[t.substring(0, i).trim()] = t.substring(i + 1);
    }
    var changed = false;
    for (final line in raw) {
      final first = line.split(';').first.trim();
      final i = first.indexOf('=');
      if (i <= 0) continue;
      final key = first.substring(0, i).trim();
      final value = first.substring(i + 1).trim();
      if (key.isEmpty) continue;
      if (map[key] != value) {
        map[key] = value;
        changed = true;
      }
    }
    if (!changed) return;
    _credential = TianyiCredential(
      cookie: map.entries.map((e) => '${e.key}=${e.value}').join('; '),
      browserId: cred.browserId,
      nickname: cred.nickname,
    );
  }

  /// 是否为登录态失效类错误（需要用户重新登录）。
  static bool isAuthError(Object error) {
    if (error is! TianyiException) return false;
    final code = error.code ?? '';
    if (code == '401' || code == '403' || code == 'InvalidSessionKey') {
      return true;
    }
    final msg = error.message;
    return msg.contains('登录已过期') || msg.contains('未登录');
  }

  Map<String, dynamic> _decodeResponse(Response resp) {
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw TianyiException('天翼云盘登录已过期，请重新登录', code: '${resp.statusCode}');
    }
    final raw = resp.data?.toString() ?? '';
    final obj = _tryJson(raw);
    if (obj == null) {
      if (resp.statusCode != null && resp.statusCode! >= 400) {
        throw TianyiException('天翼云盘接口异常（HTTP ${resp.statusCode}）', code: '${resp.statusCode}');
      }
      // 204 No Content / 空响应视为成功
      if (raw.trim().isEmpty && (resp.statusCode == null || resp.statusCode! < 400)) {
        return {'res_code': 0};
      }
      // some APIs return plain text "success"
      if (raw.trim().toLowerCase() == 'success') return {'res_code': 0};
      throw TianyiException('天翼云盘返回异常（HTTP ${resp.statusCode}）');
    }
    final errCode = (obj['errorCode'] ?? '').toString();
    if (errCode == 'InvalidSessionKey' || errCode == 'InvalidParentFolderId' && (obj['res_message'] ?? '').toString().contains('登录')) {
      throw TianyiException('天翼云盘登录已过期，请重新登录', code: errCode);
    }
    final resCode = obj['res_code'];
    if (resCode is int && resCode != 0) {
      final msg = (obj['res_message'] ?? obj['errorMsg'] ?? '天翼云盘请求失败（$resCode）').toString();
      throw TianyiException(msg, code: '$resCode');
    }
    if (resCode is String && resCode.isNotEmpty && resCode != '0') {
      final msg = (obj['res_message'] ?? obj['errorMsg'] ?? '天翼云盘请求失败（$resCode）').toString();
      throw TianyiException(msg, code: resCode);
    }
    return obj;
  }

  Future<TianyiCredential> login(String raw) async {
    final parsed = parseCredential(raw);
    _credential = parsed;
    final info = await getUserInfo();
    final merged = TianyiCredential(cookie: parsed.cookie, browserId: parsed.browserId, nickname: info);
    _credential = merged;
    await listFiles(rootId);
    return merged;
  }

  Future<String> getUserInfo() async {
    try {
      final portal = await _getJson('https://cloud.189.cn/api/open/user/getUserInfoForPortal.action');
      final nick = (((portal['userExtResp'] as Map?)?['nickName']) ?? portal['loginName'] ?? '').toString();
      if (nick.isNotEmpty) return nick;
    } catch (_) {}
    try {
      final brief = await _getJson('https://cloud.189.cn/api/portal/v2/getUserBriefInfo.action');
      final nick = (brief['nickname'] ?? brief['loginName'] ?? '').toString();
      if (nick.isNotEmpty) return nick;
    } catch (_) {}
    return _credential?.nickname.isNotEmpty == true ? _credential!.nickname : '天翼云盘用户';
  }

  Future<List<TianyiFile>> listFiles(String folderId) async {
    final fid = folderId.isEmpty ? rootId : folderId;
    final out = <TianyiFile>[];
    final seen = <String>{};
    for (var page = 1; page <= 100; page++) {
      final json = await _getJson('https://cloud.189.cn/api/open/file/listFiles.action', query: {
        'pageSize': '100',
        'pageNum': '$page',
        'mediaType': '0',
        'folderId': fid,
        'iconOption': '5',
        'orderBy': 'lastOpTime',
        'descending': 'true',
      });
      final data = (json['fileListAO'] as Map?)?.cast<String, dynamic>() ?? json;
      var added = 0;
      final folders = (data['folderList'] as List?) ?? const [];
      for (final item in folders) {
        if (item is! Map) continue;
        final f = TianyiFile.fromJson(Map<String, dynamic>.from(item), isDir: true);
        if (f.id.isEmpty || f.name.isEmpty || !seen.add('d:${f.id}')) continue;
        out.add(f);
        added++;
      }
      final files = (data['fileList'] as List?) ?? const [];
      for (final item in files) {
        if (item is! Map) continue;
        final f = TianyiFile.fromJson(Map<String, dynamic>.from(item), isDir: false);
        if (f.id.isEmpty || f.name.isEmpty || !seen.add('f:${f.id}')) continue;
        out.add(f);
        added++;
      }
      if (added == 0) break;
      final count = _asInt(data['count']);
      if (count > 0 && out.length >= count) break;
      if (folders.isEmpty && files.isEmpty) break;
    }
    return out;
  }

  static int _asInt(dynamic v) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? 0;
  }

  /// 解析天翼云盘分享链接，返回 (shareCode, accessCode)。
  static (String, String) parseShareUrl(String url) {
    final decoded = Uri.decodeComponent(url);
    final patterns = <RegExp>[
      RegExp(r'cloud\.189\.cn/web/share\?code=([A-Za-z0-9]+)', caseSensitive: false),
      RegExp(r'cloud\.189\.cn/t/([A-Za-z0-9]+)', caseSensitive: false),
      RegExp(r'h5\.cloud\.189\.cn/share\.html#/t/([A-Za-z0-9]+)', caseSensitive: false),
    ];
    String shareCode = '';
    for (final p in patterns) {
      final m = p.firstMatch(decoded);
      if (m != null && (m.group(1) ?? '').isNotEmpty) {
        shareCode = m.group(1)!;
        break;
      }
    }
    if (shareCode.isEmpty) {
      final uri = Uri.tryParse(url);
      shareCode = uri?.queryParameters['code'] ?? '';
    }
    String accessCode = '';
    final pwdMatch = RegExp(r'[?&]pwd=([^&]+)', caseSensitive: false).firstMatch(decoded);
    if (pwdMatch != null) accessCode = pwdMatch.group(1)!;
    final inline1 = RegExp(r'[（(]\s*访问码[：:]\s*([A-Za-z0-9]+)\s*[）)]').firstMatch(decoded);
    if (inline1 != null) accessCode = inline1.group(1)!;
    final inline2 = RegExp(r'\s+访问码[：:]\s*([A-Za-z0-9]+)').firstMatch(decoded);
    if (inline2 != null) accessCode = inline2.group(1)!;
    return (shareCode, accessCode);
  }

  /// 获取分享信息。
  Future<Map<String, dynamic>> getShareInfo(String shareCode, {String accessCode = ''}) async {
    if (accessCode.isNotEmpty) {
      try {
        await _getJson('https://cloud.189.cn/api/open/share/checkAccessCode.action', query: {
          'shareCode': shareCode,
          'accessCode': accessCode,
        });
      } catch (_) {}
    }
    final json = await _getJson('https://api.cloud.189.cn/open/share/getShareInfoByCodeV2.action', query: {
      'noCache': '${DateTime.now().millisecondsSinceEpoch}',
      'shareCode': shareCode,
    });
    return <String, dynamic>{
      'fileId': (json['fileId'] ?? json['fileID'] ?? '').toString(),
      'shareId': (json['shareId'] ?? '').toString(),
      'shareMode': (json['shareMode'] ?? '').toString(),
      'isFolder': json['isFolder'] == true || json['isFolder'] == 1 || json['isFolder'] == '1',
      'fileName': (json['fileName'] ?? json['name'] ?? '').toString(),
    };
  }

  /// 列出分享目录内容。
  Future<List<TianyiFile>> listShare(String shareId, String fileId, bool isFolder,
      {String accessCode = '', String shareMode = '1', int page = 1}) async {
    final query = <String, String>{
      'pageNum': '$page',
      'pageSize': '60',
      'fileId': fileId,
      'shareDirFileId': fileId,
      'isFolder': isFolder ? '1' : '0',
      'shareId': shareId,
      'shareMode': shareMode,
      'iconOption': '5',
      'orderBy': 'lastOpTime',
      'descending': 'true',
    };
    if (accessCode.isNotEmpty) query['accessCode'] = accessCode;
    final json = await _getJson('https://cloud.189.cn/api/open/share/listShareDir.action', query: query);
    final data = (json['fileListAO'] as Map?)?.cast<String, dynamic>() ?? json;
    final out = <TianyiFile>[];
    final folders = (data['folderList'] as List?) ?? const [];
    for (final item in folders) {
      if (item is! Map) continue;
      out.add(TianyiFile.fromJson(Map<String, dynamic>.from(item), isDir: true));
    }
    final files = (data['fileList'] as List?) ?? const [];
    for (final item in files) {
      if (item is! Map) continue;
      out.add(TianyiFile.fromJson(Map<String, dynamic>.from(item), isDir: false));
    }
    return out;
  }

  /// 获取分享文件下载地址。
  Future<String> getShareDownloadUrl(String fileId, String shareId) async {
    final json = await _getJson('https://api.cloud.189.cn/open/file/getFileDownloadUrl.action', query: {
      'fileId': fileId,
      'shareId': shareId,
      'dt': '1',
    });
    return (json['fileDownloadUrl'] ?? json['downloadUrl'] ?? json['url'] ?? '').toString();
  }

  Future<List<TianyiFile>> searchFiles(String keyword, {bool recursive = true}) async {
    final q = keyword.trim();
    if (q.isEmpty) return const [];
    final out = <TianyiFile>[];
    final seen = <String>{};
    for (var page = 1; page <= 50; page++) {
      final json = await _getJson('https://cloud.189.cn/api/open/file/searchFiles.action', query: {
        'folderId': rootId,
        'filename': q,
        'mediaType': '0',
        'recursive': recursive ? '1' : '0',
        'iconOption': '5',
        'orderBy': 'lastOpTime',
        'descending': 'true',
        'pageNum': '$page',
        'pageSize': '60',
      });
      final data = (json['fileListAO'] as Map?)?.cast<String, dynamic>() ?? json;
      var added = 0;
      final folders = (data['folderList'] as List?) ?? const [];
      for (final item in folders) {
        if (item is! Map) continue;
        final f = TianyiFile.fromJson(Map<String, dynamic>.from(item), isDir: true);
        if (f.id.isEmpty || !seen.add('d:${f.id}')) continue;
        out.add(f);
        added++;
      }
      final files = (data['fileList'] as List?) ?? const [];
      for (final item in files) {
        if (item is! Map) continue;
        final f = TianyiFile.fromJson(Map<String, dynamic>.from(item), isDir: false);
        if (f.id.isEmpty || !seen.add('f:${f.id}')) continue;
        out.add(f);
        added++;
      }
      if (added == 0) break;
      final count = _asInt(data['count']);
      if (count > 0 && out.length >= count) break;
    }
    return out;
  }

  Future<String> createFolder(String parentId, String name) async {
    final json = await _postForm('https://cloud.189.cn/api/open/file/createFolder.action', {
      'parentFolderId': parentId.isEmpty ? rootId : parentId,
      'folderName': name,
    });
    final id = (json['id'] ?? ((json['file'] as Map?)?['id']) ?? '').toString();
    if (id.isEmpty) {
      // some responses return success with no id; caller will refresh
      return '';
    }
    return id;
  }

  Future<void> renameFile(String id, String newName, bool isDir) async {
    if (isDir) {
      await _postForm('https://cloud.189.cn/api/open/file/renameFolder.action', {
        'folderId': id,
        'destFolderName': newName,
      });
    } else {
      await _postForm('https://cloud.189.cn/api/open/file/renameFile.action', {
        'fileId': id,
        'destFileName': newName,
      });
    }
  }

  Future<void> deleteFiles(List<String> ids, Map<String, bool> isDirsById) async {
    if (ids.isEmpty) return;
    final taskInfos = ids.map((id) => ({
      'fileId': id,
      'fileName': '',
      'isFolder': (isDirsById[id] ?? false) ? 1 : 0,
    })).toList();
    await _postForm('https://cloud.189.cn/api/open/batch/createBatchTask.action', {
      'type': 'DELETE',
      'taskInfos': jsonEncode(taskInfos),
      'targetFolderId': '',
    });
  }

  Future<void> moveFiles(
    List<String> ids, {
    required String fromParentId,
    required String toParentId,
    required Map<String, bool> isDirsById,
  }) async {
    if (ids.isEmpty) return;
    final taskInfos = ids.map((id) => ({
      'fileId': id,
      'srcParentId': fromParentId,
      'fileName': '',
      'isFolder': (isDirsById[id] ?? false) ? 1 : 0,
    })).toList();
    await _postForm('https://cloud.189.cn/api/open/batch/createBatchTask.action', {
      'type': 'MOVE',
      'taskInfos': jsonEncode(taskInfos),
      'targetFolderId': toParentId.isEmpty ? rootId : toParentId,
    });
  }

  Future<String> getDownloadUrl(String fileId, [String? _fileName]) async {
    try {
      final json = await _getJson('https://cloud.189.cn/api/open/file/getFileDownloadUrl.action', query: {
        'fileId': fileId,
      });
      final url = (json['fileDownloadUrl'] ?? '').toString().trim();
      final normalized = _normalizeUrl(url);
      if (normalized.isNotEmpty) return normalized;
    } on TianyiException catch (e) {
      if (!(e.message.contains('FileTooLarge') || (e.code ?? '').contains('FileTooLarge'))) {
        rethrow;
      }
    } catch (e) {
      final msg = e.toString();
      if (!msg.contains('FileTooLarge')) rethrow;
    }
    return _fetchH5SignedDownloadUrl(fileId);
  }

  String _normalizeUrl(String raw) {
    final unescaped = raw.trim().replaceAll('&amp;', '&');
    if (unescaped.startsWith('http://download.cloud.189.cn')) {
      return 'https://${unescaped.substring('http://'.length)}';
    }
    return unescaped;
  }

  Future<String> _fetchH5SignedDownloadUrl(String fileId) async {
    final brief = await _getJson('https://cloud.189.cn/api/portal/v2/getUserBriefInfo.action');
    final sessionKey = (brief['sessionKey'] ?? '').toString();
    if (sessionKey.isEmpty) {
      throw TianyiException('天翼云盘大文件下载失败：缺少 sessionKey');
    }
    final ts1 = DateTime.now().millisecondsSinceEpoch.toString();
    final sig1 = _signature({'AppKey': _appKey, 'Timestamp': ts1, 'sessionKey': sessionKey});
    final tokenResp = await _dio.get(
      'https://cloud.189.cn/api/open/oauth2/getAccessTokenBySsKey.action',
      queryParameters: {'sessionKey': sessionKey},
      options: Options(headers: {
        ..._headers(),
        'AppKey': _appKey,
        'Timestamp': ts1,
        'Signature': sig1,
      }, responseType: ResponseType.plain),
    );
    final tokenJson = _decodeResponse(tokenResp);
    final accessToken = (tokenJson['accessToken'] ?? '').toString();
    if (accessToken.isEmpty) {
      throw TianyiException('天翼云盘大文件下载失败：获取 AccessToken 失败');
    }

    final ts2 = DateTime.now().millisecondsSinceEpoch.toString();
    final sig2 = _signature({'AccessToken': accessToken, 'Timestamp': ts2, 'fileId': fileId});
    final dlResp = await _dio.get(
      'https://api.cloud.189.cn/open/file/getFileDownloadUrl.action',
      queryParameters: {'fileId': fileId},
      options: Options(headers: {
        'User-Agent': mobileUa,
        'Accept': 'application/json;charset=UTF-8',
        'Origin': 'https://h5.cloud.189.cn',
        'Referer': 'https://h5.cloud.189.cn/',
        'AccessToken': accessToken,
        'Timestamp': ts2,
        'Signature': sig2,
        'Sign-Type': '1',
        'X-Request-ID': _randomId(32),
      }, responseType: ResponseType.plain),
    );
    final dlJson = _decodeResponse(dlResp);
    final url = (dlJson['fileDownloadUrl'] ?? '').toString();
    if (url.isEmpty) {
      throw TianyiException((dlJson['res_message'] ?? '天翼云盘大文件暂不支持下载').toString());
    }
    return _normalizeUrl(url);
  }

  static String _signature(Map<String, String> params) {
    final keys = params.keys.toList()..sort();
    final canonical = keys.map((k) => '$k=${params[k] ?? ''}').join('&');
    return md5.convert(utf8.encode(canonical)).toString();
  }

  static String _randomId(int len) {
    const chars = 'abcdef0123456789';
    final r = Random.secure();
    return List.generate(len, (_) => chars[r.nextInt(chars.length)]).join();
  }

  Future<void> validate() async {
    await listFiles(rootId);
  }

  Future<void> uploadFile({
    required File file,
    required String fileName,
    required String parentId,
    CancelToken? cancelToken,
    void Function(int uploaded, int total)? onProgress,
  }) async {
    final size = await file.length();
    const sliceSize = 10 * 1024 * 1024;
    final fid = parentId.isEmpty ? rootId : parentId;

    final initResp = await _dio.post(
      'https://upload.cloud.189.cn/person/initMultiUpload',
      data: FormData.fromMap({
        'parentFolderId': fid,
        'fileName': fileName,
        'fileSize': '$size',
        'sliceSize': '$sliceSize',
        'lazyCheck': '1',
      }),
      options: Options(
        headers: _headers(referer: 'https://cloud.189.cn/'),
        contentType: 'application/x-www-form-urlencoded',
        responseType: ResponseType.plain,
      ),
      cancelToken: cancelToken,
    );
    final init = _decodeUploadResponse(initResp);
    final uploadFileId = (init['uploadFileId'] ?? '').toString();
    if (uploadFileId.isEmpty) {
      throw TianyiException('天翼云盘上传初始化失败：缺少 uploadFileId');
    }
    final fileDataExists = (init['fileDataExists'] ?? 0).toString() == '1';
    if (fileDataExists) {
      await _commitUpload(uploadFileId, fileName, cancelToken: cancelToken);
      onProgress?.call(size, size);
      return;
    }

    final raf = await file.open();
    var uploaded = 0;
    try {
      var part = 1;
      while (uploaded < size) {
        final end = min(uploaded + sliceSize, size);
        final len = end - uploaded;
        final partInfo = '$part-$uploaded-${end - 1}';
        final urlResp = await _dio.get(
          'https://upload.cloud.189.cn/person/getMultiUploadUrls',
          queryParameters: {
            'partInfo': partInfo,
            'uploadFileId': uploadFileId,
          },
          options: Options(
            headers: _headers(referer: 'https://cloud.189.cn/'),
            responseType: ResponseType.plain,
          ),
          cancelToken: cancelToken,
        );
        final urlJson = _decodeUploadResponse(urlResp);
        final uploadData = (urlJson['uploadUrls'] as Map?)?.cast<String, dynamic>() ?? {};
        var uploadUrl = (uploadData[partInfo] ?? uploadData.values.firstOrNull ?? '').toString();
        if (uploadUrl.isEmpty) {
          throw TianyiException('天翼云盘获取上传地址失败');
        }
        if (uploadUrl.startsWith('//')) uploadUrl = 'https:$uploadUrl';

        final bytes = await raf.read(len);
        final putResp = await _dio.put(
          uploadUrl,
          data: Stream.fromIterable([bytes]),
          options: Options(
            headers: {
              'User-Agent': desktopUa,
              'Content-Type': 'application/octet-stream',
              'Content-Length': '$len',
              'Referer': 'https://cloud.189.cn/',
            },
            responseType: ResponseType.plain,
            validateStatus: (c) => c != null && c < 500,
          ),
          cancelToken: cancelToken,
        );
        if ((putResp.statusCode ?? 500) >= 300) {
          throw TianyiException('天翼云盘分片上传失败（HTTP ${putResp.statusCode}）');
        }
        uploaded = end;
        onProgress?.call(uploaded, size);
        part++;
      }
    } finally {
      await raf.close();
    }

    await _commitUpload(uploadFileId, fileName, cancelToken: cancelToken);
  }

  Future<void> _commitUpload(String uploadFileId, String fileName, {CancelToken? cancelToken}) async {
    final resp = await _dio.post(
      'https://upload.cloud.189.cn/person/commitMultiUploadFile',
      data: FormData.fromMap({
        'uploadFileId': uploadFileId,
        'isLog': '0',
        'opertype': '3',
        'lazyCheck': '1',
        'fileName': fileName,
      }),
      options: Options(
        headers: _headers(referer: 'https://cloud.189.cn/'),
        contentType: 'application/x-www-form-urlencoded',
        responseType: ResponseType.plain,
      ),
      cancelToken: cancelToken,
    );
    _decodeUploadResponse(resp);
  }

  Map<String, dynamic> _decodeUploadResponse(Response resp) {
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw TianyiException('天翼云盘登录已过期，请重新登录', code: '${resp.statusCode}');
    }
    final raw = resp.data?.toString() ?? '';
    final obj = _tryJson(raw);
    if (obj == null) {
      if ((resp.statusCode ?? 500) >= 400) {
        throw TianyiException('天翼云盘上传接口异常（HTTP ${resp.statusCode}）');
      }
      // 空响应视为成功
      if (raw.trim().isEmpty) return {'code': 'SUCCESS', 'res_code': 0};
      throw TianyiException('天翼云盘上传返回异常（HTTP ${resp.statusCode}）');
    }
    final code = (obj['code'] ?? obj['res_code'] ?? '').toString();
    if (code.isNotEmpty && code != 'SUCCESS' && code != '0') {
      final msg = (obj['msg'] ?? obj['res_message'] ?? obj['message'] ?? '天翼云盘上传失败（$code）').toString();
      throw TianyiException(msg, code: code);
    }
    return obj;
  }
}
