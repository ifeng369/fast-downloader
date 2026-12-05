import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:pointycastle/export.dart';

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
    return _decodeResponse(resp);
  }

  Future<Map<String, dynamic>> _postForm(String url, Map<String, dynamic> data, {String? referer, String ua = desktopUa}) async {
    final resp = await _dio.post(url,
        data: FormData.fromMap(data),
        options: Options(headers: _headers(referer: referer, ua: ua), contentType: 'application/x-www-form-urlencoded', responseType: ResponseType.plain));
    return _decodeResponse(resp);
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

  /// 账号密码直接登录（天翼统一登录 open.e.189.cn）。
  ///
  /// 返回的 Cookie 已包含登录态，可直接用于后续云盘接口。
  Future<TianyiCredential> signIn(String account, String password) async {
    final acc = account.trim();
    if (acc.isEmpty || password.isEmpty) {
      throw TianyiException('请输入账号和密码');
    }
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
      sendTimeout: const Duration(seconds: 30),
      followRedirects: false,
      validateStatus: (c) => c != null && c < 500,
    ));
    final jar = <String, String>{};

    // 1. 打开登录页，拿到 lt / reqId
    const loginUrl =
        'https://cloud.189.cn/api/portal/loginUrl.action?pageId=1&redirectURL=cloud.189.cn%2Fmain.action';
    final pageResp = await _followGet(dio, loginUrl, jar);
    final qp = pageResp.realUri.queryParameters;
    final lt = qp['lt'] ?? '';
    final reqId = qp['reqId'] ?? '';
    if (lt.isEmpty || reqId.isEmpty) {
      throw TianyiException('天翼登录页解析失败，请改用网页登录');
    }

    // 2. 登录参数
    final confResp = await _loginPost(
      dio,
      'https://open.e.189.cn/api/logbox/oauth2/appConf.do',
      jar,
      'version=2.0&appKey=cloud',
      extraHeaders: {'lt': lt, 'reqId': reqId},
    );
    final confObj = _tryJson(confResp.data ?? '');
    final confData =
        (confObj?['data'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    if (confData.isEmpty) {
      throw TianyiException('天翼登录配置获取失败，请改用网页登录');
    }

    // 3. 加密公钥
    final encResp = await _loginPost(
      dio,
      'https://open.e.189.cn/api/logbox/config/encryptConf.do',
      jar,
      'appId=cloud',
    );
    final encObj = _tryJson(encResp.data ?? '');
    final encData =
        (encObj?['data'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{};
    final pubKey = (encData['pubKey'] ?? '').toString();
    final pre = (encData['pre'] ?? '').toString();
    if (pubKey.isEmpty) {
      throw TianyiException('天翼登录公钥获取失败，请改用网页登录');
    }

    final form = <String, String>{
      'version': 'v2.0',
      'apToken': '',
      'appKey': (confData['appKey'] ?? 'cloud').toString(),
      'pageKey': (confData['pageKey'] ?? 'normal').toString(),
      'accountType': (confData['accountType'] ?? '01').toString(),
      'userName': _rsaEncrypt(acc, pubKey, pre),
      'epd': _rsaEncrypt(password, pubKey, pre),
      'captchaType': '',
      'validateCode': '',
      'smsValidateCode': '',
      'captchaToken': '',
      'returnUrl': (confData['returnUrl'] ?? '').toString(),
      'mailSuffix': (confData['mailSuffix'] ?? '@189.cn').toString(),
      'dynamicCheck': '',
      'clientType': (confData['clientType'] ?? 1).toString(),
      'cb_SaveName': '3',
      'isOauth2': (confData['isOauth2'] ?? true).toString(),
      'state': (confData['state'] ?? '').toString(),
      'paramId': (confData['paramId'] ?? '').toString(),
    };

    // 4. 提交登录
    final submitResp = await _loginPost(
      dio,
      'https://open.e.189.cn/api/logbox/oauth2/loginSubmit.do',
      jar,
      Uri(queryParameters: form).query,
      extraHeaders: {'lt': lt, 'reqId': reqId},
    );
    final submitObj = _tryJson(submitResp.data ?? '');
    if (submitObj == null) {
      throw TianyiException('天翼登录响应异常，请改用网页登录');
    }
    final result = submitObj['result'];
    final ok = result == 0 || result == '0';
    if (!ok) {
      final msg = (submitObj['msg'] ?? submitObj['message'] ?? '登录失败').toString();
      throw TianyiException(msg, code: '$result');
    }

    // 5. 跟随 toUrl 建立会话
    final toUrl = (submitObj['toUrl'] ?? '').toString();
    if (toUrl.isNotEmpty) {
      final resolved = Uri.parse('https://cloud.189.cn/').resolve(toUrl).toString();
      await _followGet(dio, resolved, jar);
    }

    final cookie = jar.entries.map((e) => '${e.key}=${e.value}').join('; ');
    if (cookie.isEmpty) {
      throw TianyiException('天翼登录未获取到 Cookie，请改用网页登录');
    }
    _credential = TianyiCredential(cookie: cookie);
    final nick = await getUserInfo();
    final merged = TianyiCredential(cookie: cookie, nickname: nick);
    _credential = merged;
    await listFiles(rootId);
    return merged;
  }

  static String _rsaEncrypt(String input, String pubKeyBase64, String pre) {
    final asn1 = ASN1Parser(base64Decode(pubKeyBase64));
    final seq = asn1.nextObject() as ASN1Sequence;
    final modulus = (seq.elements[0] as ASN1Integer).integer!;
    final exponent = (seq.elements[1] as ASN1Integer).integer!;
    final engine = PKCS1Encoding(RSAEngine())
      ..init(true, PublicKeyParameter<RSAPublicKey>(RSAPublicKey(modulus, exponent)));
    final encrypted = engine.process(Uint8List.fromList(utf8.encode(input)));
    return '$pre${base64Encode(encrypted)}';
  }

  Map<String, String> _loginHeaders(Map<String, String> jar) => {
        'User-Agent': desktopUa,
        'Accept': 'application/json, text/plain, */*',
        if (jar.isNotEmpty)
          'Cookie': jar.entries.map((e) => '${e.key}=${e.value}').join('; '),
      };

  static void _absorbCookies(Map<String, String> jar, Response resp) {
    final raw = resp.headers.map['set-cookie'];
    if (raw == null) return;
    for (final line in raw) {
      for (final part in line.split(RegExp(r',(?=\s*[A-Za-z0-9_\-]+=)'))) {
        final first = part.split(';').first.trim();
        final eq = first.indexOf('=');
        if (eq <= 0) continue;
        jar[first.substring(0, eq).trim()] = first.substring(eq + 1).trim();
      }
    }
  }

  Future<Response<String>> _followGet(
    Dio dio,
    String url,
    Map<String, String> jar,
  ) async {
    var current = url;
    for (var i = 0; i < 12; i++) {
      final resp = await dio.get<String>(
        current,
        options: Options(
          headers: _loginHeaders(jar),
          responseType: ResponseType.plain,
        ),
      );
      _absorbCookies(jar, resp);
      final code = resp.statusCode ?? 0;
      final loc = resp.headers.value('location');
      if (code >= 300 && code < 400 && loc != null && loc.isNotEmpty) {
        current = Uri.parse(current).resolve(loc).toString();
        continue;
      }
      return resp;
    }
    throw TianyiException('天翼登录跳转次数过多，请改用网页登录');
  }

  Future<Response<String>> _loginPost(
    Dio dio,
    String url,
    Map<String, String> jar,
    String body, {
    Map<String, String>? extraHeaders,
  }) async {
    final resp = await dio.post<String>(
      url,
      data: body,
      options: Options(
        headers: {
          ..._loginHeaders(jar),
          'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
          ...?extraHeaders,
        },
        responseType: ResponseType.plain,
      ),
    );
    _absorbCookies(jar, resp);
    return resp;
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
