import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:pointycastle/export.dart';

import '../utils/app_logger.dart';

/// 移动云盘（139）接口异常。
class C139Exception implements Exception {
  final String message;
  final String code;

  C139Exception(this.message, {this.code = ''});

  @override
  String toString() => message;
}

/// 移动云盘文件/文件夹。
class C139File {
  final String id;
  final String name;
  final int size;
  final bool isDir;
  final String updatedAt;

  const C139File({
    required this.id,
    required this.name,
    required this.size,
    required this.isDir,
    this.updatedAt = '',
  });

  factory C139File.fromJson(Map<String, dynamic> json) {
    return C139File(
      id: (json['fileId'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      size: _asInt(json['size']),
      isDir: (json['type'] ?? '').toString() == 'folder',
      updatedAt: (json['updatedAt'] ?? '').toString(),
    );
  }
}

int _asInt(dynamic v) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

/// 139 个人云盘客户端。
///
/// 登录态只需要 Web 端 Cookie 里的 `authorization`（形如
/// `Basic base64(pc:手机号:authToken)`）；若只有 `auth_token`，会结合
/// `ORCHES-I-ACCOUNT-ENCRYPT` / `Login_UserNumber` 自动合成。
class C139Client {
  static const cloudBase = 'https://personal-kd-njs.yun.139.com';
  static const rootId = '/';

  static const pcUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

  static const downloadReferer = 'https://yun.139.com/';

  static const _channelSource = '10000034';
  static const _mcloudVersion = '7.17.9';
  static const _mcloudClient = '10701';
  static const _mcloudChannel = '1000101';
  static const _moduleType = '100';
  static const _m4cSrc = '10002';
  static const _m4cCaller = 'PC';
  static const _deviceInfo =
      '||9|7.17.9|chrome|116.0.0.0|2cdaf7ada9e353c70eba99092e177991||windows 10||zh-CN|||';
  static const _clientInfo =
      '||9|7.17.9|chrome|116.0.0.0|2cdaf7ada9e353c70eba99092e177991||windows 10||zh-CN|||dW5kZWZpbmVk||';

  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 20),
    receiveTimeout: const Duration(seconds: 60),
  ));

  String _cookie = '';

  bool get hasLogin => _authorization != null;
  String get cookie => _cookie;

  /// 展示用账号：优先脱敏手机号，其次完整手机号。
  String get accountLabel {
    final simplify = _cookieValue('ORCHES-I-ACCOUNT-SIMPLIFY');
    if (simplify != null && simplify.isNotEmpty) return simplify;
    final account = _accountFromAuthorization;
    if (account != null && account.isNotEmpty) return account;
    return '移动云盘账号';
  }

  void setCookie(String cookie) {
    _cookie = _normalizeCookie(cookie);
  }

  void clear() {
    _cookie = '';
  }

  // ---------------- 账号密码登录 ----------------

  static final Uint8List _loginKey1 =
      Uint8List.fromList(utf8.encode('scB5IPbIS1QSsulsNrS0lg=='));
  static final Uint8List _loginKey2 =
      Uint8List.fromList(utf8.encode('qPqDw7263XgFgL3u8'));

  /// 使用移动云盘账号密码直接登录，成功后写入 Cookie 登录态。
  ///
  /// 流程：邮箱登录拿 sid -> 用 sid 换 dycpwd -> thirdlogin 换 authToken。
  /// 服务端若要求短信/图形验证，会抛出提示改用网页登录。
  Future<String> signIn(String account, String password) async {
    final acc = account.trim();
    if (acc.isEmpty || password.isEmpty) {
      throw C139Exception('请填写账号和密码');
    }
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(seconds: 30),
      followRedirects: false,
      validateStatus: (c) => c != null && c < 500,
    ));
    final jar = <String, String>{};
    try {
      // 1. 邮箱登录，拿到 sid / RMKEY
      final pwdHash =
          sha1.convert(utf8.encode('fetion.com.cn:$password')).toString();
      final loginResp = await dio.post<String>(
        'https://mail.10086.cn/Login/Login.ashx',
        data: <String, String>{
          'UserName': acc,
          'passOld': '',
          'auto': 'on',
          'Password': pwdHash,
          'webIndexPagePwdLogin': '1',
          'pwdType': '1',
          'clientId': '1003',
          'authType': '2',
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.plain,
          headers: <String, String>{
            'User-Agent': pcUa,
            'Origin': 'https://mail.10086.cn',
            'Referer': 'https://mail.10086.cn/default.html',
          },
        ),
      );
      _absorbCookies(jar, loginResp);
      final loc = loginResp.headers.value('location') ?? '';
      var sid = Uri.tryParse(loc)?.queryParameters['sid'] ?? '';
      if (sid.isEmpty) sid = jar['Os_SSo_Sid'] ?? jar['sid'] ?? '';
      if (sid.isEmpty) {
        final body = loginResp.data ?? '';
        if (body.contains('PML401010062') ||
            body.contains('MW0016') ||
            body.contains('S025') ||
            body.contains('S035')) {
          throw C139Exception('登录需要短信验证，请改用网页登录');
        }
        throw C139Exception('登录失败，请检查账号密码');
      }
      final rmkey = jar['RMKEY'] ?? '';

      // 2. 用 sid 换取 dycpwd
      final artResp = await dio.post<String>(
        'https://smsrebuild1.mail.10086.cn/setting/s'
        '?func=umc:getArtifact&sid=${Uri.encodeQueryComponent(sid)}'
        '&cguid=${DateTime.now().millisecondsSinceEpoch}',
        options: Options(
          responseType: ResponseType.plain,
          headers: <String, String>{
            'Cookie': 'RMKEY=$rmkey',
            'Content-Type': 'text/xml; charset=utf-8',
            'User-Agent': 'okhttp/4.12.0',
          },
        ),
      );
      final artJson = _tryJson(artResp.data ?? '');
      final artVar = artJson?['var'];
      final dycpwd =
          (artVar is Map ? artVar['artifact'] : null)?.toString() ?? '';
      if (dycpwd.isEmpty) {
        throw C139Exception('获取登录凭据失败，请改用网页登录');
      }

      // 3. thirdlogin 换取 authToken
      final secinfo = sha1
          .convert(utf8.encode('fetion.com.cn:$dycpwd'))
          .toString()
          .toUpperCase();
      final body = <String, dynamic>{
        'clientkey_decrypt': 'l3TryM&Q+X7@dzwk)qP',
        'clienttype': '886',
        'cpid': '507',
        'dycpwd': dycpwd,
        'extInfo': <String, String>{'ifOpenAccount': '0'},
        'loginMode': '0',
        'msisdn': acc,
        'pintype': '13',
        'secinfo': secinfo,
        'version': '20250901',
      };
      final payload = _aesCbcEncrypt(jsonEncode(body), _loginKey1);
      final tlResp = await dio.post<String>(
        'https://user-njs.yun.139.com/user/thirdlogin',
        data: payload,
        options: Options(
          responseType: ResponseType.plain,
          headers: <String, String>{
            'Content-Type': 'application/json',
            'User-Agent': 'okhttp/4.12.0',
            'hcy-cool-flag': '1',
            'x-huawei-channelSrc': '10246600',
            'x-sdk-channelSrc': '',
            'x-MM-Source': '0',
          },
        ),
      );
      final raw = (tlResp.data ?? '').trim();
      if (raw.isEmpty) throw C139Exception('登录失败，请改用网页登录');
      final obj1 = _tryJson(_aesCbcDecrypt(raw, _loginKey1));
      final inner = obj1?['data']?.toString() ?? '';
      if (inner.isEmpty) {
        final msg = obj1?['message'] ?? obj1?['msg'] ?? '登录失败';
        throw C139Exception(msg.toString());
      }
      final obj2 = _tryJson(_aesEcbDecryptHex(inner, _loginKey2));
      final authToken = obj2?['authToken']?.toString() ?? '';
      final realAccount = obj2?['account']?.toString() ?? acc;
      if (authToken.isEmpty) {
        throw C139Exception('登录失败，请改用网页登录');
      }
      final basic = base64Encode(utf8.encode('pc:$realAccount:$authToken'));
      _cookie = 'authorization=Basic $basic; '
          'ORCHES-I-ACCOUNT-SIMPLIFY=$realAccount;';
      return _cookie;
    } on C139Exception {
      rethrow;
    } on DioException catch (e) {
      throw C139Exception('登录失败：${e.message ?? e.type.name}');
    }
  }

  static Map<String, dynamic>? _tryJson(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return null;
    try {
      final v = jsonDecode(s);
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }

  static void _absorbCookies(Map<String, String> jar, Response<dynamic> resp) {
    final list = resp.headers.map['set-cookie'];
    if (list == null) return;
    for (final raw in list) {
      final first = raw.split(';').first.trim();
      final eq = first.indexOf('=');
      if (eq <= 0) continue;
      final k = first.substring(0, eq).trim();
      final v = first.substring(eq + 1).trim();
      if (k.isEmpty || v.isEmpty) continue;
      jar[k] = v;
    }
  }

  static Uint8List _pkcs7Pad(Uint8List data) {
    final pad = 16 - data.length % 16;
    final out = Uint8List(data.length + pad)..setRange(0, data.length, data);
    for (var i = data.length; i < out.length; i++) {
      out[i] = pad;
    }
    return out;
  }

  static Uint8List _pkcs7Unpad(Uint8List data) {
    if (data.isEmpty) return data;
    final pad = data.last;
    if (pad < 1 || pad > 16 || pad > data.length) return data;
    return Uint8List.sublistView(data, 0, data.length - pad);
  }

  static String _aesCbcEncrypt(String plain, Uint8List key) {
    final iv = Uint8List(16);
    final rnd = Random.secure();
    for (var i = 0; i < 16; i++) {
      iv[i] = rnd.nextInt(256);
    }
    final padded = _pkcs7Pad(Uint8List.fromList(utf8.encode(plain)));
    final cipher = CBCBlockCipher(AESEngine())
      ..init(true, ParametersWithIV<KeyParameter>(KeyParameter(key), iv));
    final out = Uint8List(padded.length);
    for (var off = 0; off < padded.length; off += 16) {
      cipher.processBlock(padded, off, out, off);
    }
    final combined = Uint8List(iv.length + out.length)
      ..setRange(0, iv.length, iv)
      ..setRange(iv.length, iv.length + out.length, out);
    return base64Encode(combined);
  }

  static String _aesCbcDecrypt(String b64, Uint8List key) {
    final data = base64Decode(b64.trim());
    if (data.length <= 16) throw C139Exception('登录响应异常');
    final iv = Uint8List.sublistView(data, 0, 16);
    final body = Uint8List.sublistView(data, 16);
    final cipher = CBCBlockCipher(AESEngine())
      ..init(false, ParametersWithIV<KeyParameter>(KeyParameter(key), iv));
    final out = Uint8List(body.length);
    for (var off = 0; off < body.length; off += 16) {
      cipher.processBlock(body, off, out, off);
    }
    return utf8.decode(_pkcs7Unpad(out), allowMalformed: true);
  }

  static String _aesEcbDecryptHex(String hex, Uint8List key) {
    final clean = hex.replaceAll(RegExp(r'\s+'), '');
    if (clean.isEmpty || clean.length.isOdd) {
      throw C139Exception('登录响应异常');
    }
    final data = Uint8List(clean.length ~/ 2);
    for (var i = 0; i < data.length; i++) {
      data[i] = int.parse(clean.substring(i * 2, i * 2 + 2), radix: 16);
    }
    final cipher = ECBBlockCipher(AESEngine())..init(false, KeyParameter(key));
    final out = Uint8List(data.length);
    for (var off = 0; off < data.length; off += 16) {
      cipher.processBlock(data, off, out, off);
    }
    return utf8.decode(_pkcs7Unpad(out), allowMalformed: true);
  }

  // ---------------- Cookie / 签名 ----------------

  static String _normalizeCookie(String raw) {
    var s = raw.trim();
    if (s.toLowerCase().startsWith('cookie:')) {
      s = s.substring(7).trim();
    }
    return s;
  }

  String? _cookieValue(String key) {
    for (final part in _cookie.split(';')) {
      final kv = part.trim();
      final eq = kv.indexOf('=');
      if (eq <= 0) continue;
      final k = kv.substring(0, eq).trim();
      if (k.toLowerCase() != key.toLowerCase()) continue;
      var v = kv.substring(eq + 1).trim();
      if (v.startsWith('"') && v.endsWith('"') && v.length >= 2) {
        v = v.substring(1, v.length - 1);
      }
      if (v.contains('%')) {
        try {
          v = Uri.decodeComponent(v);
        } catch (_) {}
      }
      return v;
    }
    return null;
  }

  String? get _authorization {
    final direct = _cookieValue('authorization');
    if (direct != null && direct.isNotEmpty) return direct;
    final token = _cookieValue('auth_token');
    if (token == null || token.isEmpty) return null;
    final account = _accountFromCookie;
    if (account == null || account.isEmpty) return null;
    final encoded = base64Encode(utf8.encode('pc:$account:$token'));
    return 'Basic $encoded';
  }

  String? get _accountFromCookie {
    final encrypted = _cookieValue('ORCHES-I-ACCOUNT-ENCRYPT');
    if (encrypted != null && encrypted.isNotEmpty) {
      try {
        final decoded = utf8.decode(base64Decode(encrypted));
        if (decoded.isNotEmpty) return decoded.trim();
      } catch (_) {}
    }
    for (final key in ['Login_UserNumber', 'account', 'userNumber', 'mobile']) {
      final v = _cookieValue(key);
      if (v != null && v.isNotEmpty) return v.trim();
    }
    return null;
  }

  String? get _accountFromAuthorization {
    final auth = _authorization;
    if (auth == null || auth.isEmpty) return null;
    try {
      final b64 = auth.replaceFirst(RegExp(r'^Basic\s+', caseSensitive: false), '');
      final parts = utf8.decode(base64Decode(b64)).split(':');
      if (parts.length >= 3) return parts[1];
      if (parts.length == 2) return parts[1];
    } catch (_) {}
    return null;
  }

  static String _md5(String s) => md5.convert(utf8.encode(s)).toString();

  /// 139 的 mcloud-sign：URL 编码后按字符升序排列，base64 后两次 MD5。
  static String _calSign(String body, String ts, String rand) {
    final encoded = Uri.encodeComponent(body);
    final chars = encoded.split('')..sort();
    final b64 = base64Encode(utf8.encode(chars.join()));
    return _md5(_md5(b64) + _md5('$ts:$rand')).toUpperCase();
  }

  static String _signHeader(String body) {
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final ts = '${now.year}-${two(now.month)}-${two(now.day)} '
        '${two(now.hour)}:${two(now.minute)}:${two(now.second)}';
    const pool = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    final r = Random.secure();
    final rand = List.generate(16, (_) => pool[r.nextInt(pool.length)]).join();
    return '$ts,$rand,${_calSign(body, ts, rand)}';
  }

  Map<String, String> _headers(String body) {
    final authorization = _authorization;
    if (authorization == null || authorization.isEmpty) {
      throw C139Exception('登录态缺少 authorization，请重新登录');
    }
    return {
      'Authorization': authorization,
      'mcloud-sign': _signHeader(body),
      'x-yun-channel-source': _channelSource,
      'x-yun-app-channel': _channelSource,
      'x-huawei-channelSrc': _channelSource,
      'mcloud-version': _mcloudVersion,
      'mcloud-client': _mcloudClient,
      'mcloud-channel': _mcloudChannel,
      'mcloud-route': '001',
      'x-yun-module-type': _moduleType,
      'x-yun-api-version': 'v1',
      'x-yun-svc-type': '1',
      'x-SvcType': '1',
      'caller': 'web',
      'x-inner-ntwk': '2',
      'CMS-DEVICE': 'default',
      'x-m4c-src': _m4cSrc,
      'x-m4c-caller': _m4cCaller,
      'X-Deviceinfo': _deviceInfo,
      'x-yun-client-info': _clientInfo,
      'INNER-HCY-ROUTER-HTTPS': '1',
      'Sec-Fetch-Site': 'same-site',
      'Sec-Fetch-Mode': 'cors',
      'Sec-Fetch-Dest': 'empty',
      'X-Requested-With': 'mark.via',
      'Content-Type': 'application/json;charset=UTF-8',
      'User-Agent': pcUa,
      'Origin': 'https://yun.139.com',
      'Referer': downloadReferer,
      'Accept': 'application/json, text/plain, */*',
    };
  }

  Future<Map<String, dynamic>> _post(
    String url,
    Map<String, dynamic> body, {
    CancelToken? cancelToken,
  }) async {
    final plain = jsonEncode(body);
    final resp = await _dio.post<dynamic>(
      url,
      data: plain,
      options: Options(
        headers: _headers(plain),
        validateStatus: (_) => true,
        receiveTimeout: const Duration(seconds: 90),
      ),
      cancelToken: cancelToken,
    );
    final raw = resp.data;
    Map<String, dynamic> map;
    if (raw == null || (raw is String && raw.trim().isEmpty)) {
      // 204 No Content 等空响应视为成功
      if (resp.statusCode != null &&
          resp.statusCode! >= 200 &&
          resp.statusCode! < 300) {
        return <String, dynamic>{};
      }
      throw C139Exception('接口返回异常（HTTP ${resp.statusCode}）');
    }
    if (raw is Map) {
      map = raw.cast<String, dynamic>();
    } else {
      try {
        final decoded = jsonDecode(raw.toString());
        map = decoded is Map ? decoded.cast<String, dynamic>() : {};
      } catch (_) {
        if (resp.statusCode != null &&
            resp.statusCode! >= 200 &&
            resp.statusCode! < 300) {
          return <String, dynamic>{};
        }
        throw C139Exception('接口返回异常（HTTP ${resp.statusCode}）');
      }
    }
    final success = map['success'] != false;
    final code = (map['code'] ?? '').toString();
    if (!success || (code.isNotEmpty && code != '0000' && code != '0')) {
      throw C139Exception(
        (map['message'] ?? '请求失败（code=$code）').toString(),
        code: code,
      );
    }
    final data = map['data'];
    if (data is Map) return data.cast<String, dynamic>();
    return <String, dynamic>{};
  }

  // ---------------- 文件列表 ----------------

  Future<List<C139File>> listFiles(String parentId) async {
    final all = <C139File>[];
    final seen = <String>{};
    String? cursor;
    for (var page = 0; page < 200; page++) {
      final data = await _post('$cloudBase/hcy/file/list', {
        'pageInfo': {
          'pageSize': 100,
          'pageCursor': cursor,
        },
        'orderBy': 'updated_at',
        'orderDirection': 'DESC',
        'parentFileId': parentId,
        'imageThumbnailStyleList': ['Small', 'Large'],
      });
      final items = data['items'];
      if (items is List) {
        for (final item in items.whereType<Map>()) {
          final f = C139File.fromJson(item.cast<String, dynamic>());
          if (f.id.isNotEmpty && seen.add(f.id)) all.add(f);
        }
      }
      final next = data['nextPageCursor'];
      if (next == null) break;
      final nextStr = next.toString();
      if (nextStr.isEmpty || nextStr == 'null' || nextStr == cursor) break;
      cursor = nextStr;
    }
    return all;
  }

  /// 139 没有公开的全局搜索接口；这里递归遍历目录做文件名匹配。
  Future<List<C139File>> searchFiles(
    String keyword, {
    int maxResults = 300,
    int maxFolders = 150,
  }) async {
    final q = keyword.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final results = <C139File>[];
    final queue = <String>[rootId];
    final visited = <String>{rootId};
    var folders = 0;
    while (queue.isNotEmpty &&
        results.length < maxResults &&
        folders < maxFolders) {
      final parent = queue.removeAt(0);
      folders++;
      final files = await listFiles(parent);
      for (final f in files) {
        if (f.name.toLowerCase().contains(q)) {
          results.add(f);
          if (results.length >= maxResults) break;
        }
        if (f.isDir && visited.add(f.id)) queue.add(f.id);
      }
    }
    return results;
  }

  Future<String> createFolder(String parentId, String name) async {
    final data = await _post('$cloudBase/hcy/file/create', {
      'parentFileId': parentId,
      'name': name,
      'description': '',
      'type': 'folder',
      'fileRenameMode': 'force_rename',
    });
    final id = (data['fileId'] ?? '').toString();
    if (id.isEmpty) throw C139Exception('移动云盘未返回文件夹编号');
    return id;
  }

  // ---------------- 上传 ----------------

  Future<void> uploadFile({
    required File file,
    required String fileName,
    required String parentId,
    CancelToken? cancelToken,
    void Function(int sent, int total)? onProgress,
  }) async {
    final size = await file.length();
    onProgress?.call(0, size);
    final digest = await sha256.bind(file.openRead()).first;
    final hash = digest.toString();
    const partSize = 100 * 1024 * 1024;
    final count = max(1, ((size + partSize - 1) ~/ partSize));
    final parts = List.generate(count, (i) {
      final start = i * partSize;
      final len = min(partSize, size - start);
      return {
        'partNumber': i + 1,
        'partSize': len,
        'parallelHashCtx': {'partOffset': start},
      };
    });

    final created = await _post('$cloudBase/hcy/file/create', {
      'contentHash': hash,
      'contentHashAlgorithm': 'SHA256',
      'contentType': 'application/octet-stream',
      'parallelUpload': false,
      'partInfos': parts.take(100).toList(),
      'size': size,
      'parentFileId': parentId,
      'name': fileName,
      'type': 'file',
      'fileRenameMode': 'auto_rename',
    });
    if (created['exist'] == true) {
      throw C139Exception('移动云盘已有同名文件，请重新命名后上传');
    }
    final fileId = (created['fileId'] ?? '').toString();
    if (fileId.isEmpty) throw C139Exception('移动云盘未创建上传任务');
    if (created['rapidUpload'] == true) {
      onProgress?.call(size, size);
      return;
    }
    final uploadId = (created['uploadId'] ?? '').toString();
    if (uploadId.isEmpty) throw C139Exception('移动云盘未返回上传标识');

    var batch = created;
    var first = 0;
    final raf = await file.open();
    try {
      while (first < count) {
        if (cancelToken?.isCancelled == true) return;
        if (first > 0) {
          batch = await _post('$cloudBase/hcy/file/getUploadUrl', {
            'fileId': fileId,
            'uploadId': uploadId,
            'partInfos': parts.skip(first).take(100).toList(),
          });
        }
        final addresses = batch['partInfos'];
        if (addresses is! List || addresses.isEmpty) {
          throw C139Exception('移动云盘未返回上传地址');
        }
        for (var i = 0; i < addresses.length; i++) {
          if (cancelToken?.isCancelled == true) return;
          final part = (addresses[i] as Map).cast<String, dynamic>();
          final index = _asInt(part['partNumber']) - 1;
          final url = (part['uploadUrl'] ?? '').toString();
          if (url.isEmpty) throw C139Exception('移动云盘未返回上传地址');
          final start = index * partSize;
          final len = min(partSize, size - start);
          await raf.setPosition(start);
          final bytes = await raf.read(len);
          final put = await _dio.put<dynamic>(
            url,
            data: Stream.fromIterable([bytes]),
            options: Options(
              headers: {
                'Content-Type': 'application/octet-stream',
                'Origin': 'https://yun.139.com',
                'Referer': downloadReferer,
                'Content-Length': len.toString(),
              },
              validateStatus: (_) => true,
              sendTimeout: const Duration(minutes: 10),
              receiveTimeout: const Duration(minutes: 10),
            ),
            cancelToken: cancelToken,
          );
          if (put.statusCode != 200 && put.statusCode != 201) {
            throw C139Exception('文件上传失败（HTTP ${put.statusCode}）');
          }
          onProgress?.call(start + len, size);
        }
        first += addresses.length;
      }
    } finally {
      await raf.close();
    }

    await _post('$cloudBase/hcy/file/complete', {
      'contentHash': hash,
      'contentHashAlgorithm': 'SHA256',
      'fileId': fileId,
      'uploadId': uploadId,
    });
    onProgress?.call(size, size);
  }

  // ---------------- 管理 ----------------

  Future<void> renameFile(String fileId, String newName) async {
    await _post('$cloudBase/hcy/file/update', {
      'fileId': fileId,
      'name': newName,
      'description': '',
    });
  }

  Future<void> moveFiles(List<String> fileIds, String toParentId) async {
    if (fileIds.isEmpty) return;
    await _post('$cloudBase/hcy/file/batchMove', {
      'fileIds': fileIds,
      'toParentFileId': toParentId,
    });
  }

  Future<void> deleteFiles(List<String> fileIds) async {
    if (fileIds.isEmpty) return;
    await _post('$cloudBase/hcy/recyclebin/batchTrash', {
      'fileIds': fileIds,
    });
  }

  Future<C139File?> getFile(String fileId, {String? name}) async {
    return C139File(
      id: fileId,
      name: name ?? fileId,
      size: 0,
      isDir: false,
    );
  }

  Future<String> getDownloadUrl(C139File file) async {
    final data = await _post('$cloudBase/hcy/file/getDownloadUrl', {
      'fileId': file.id,
    });
    final url = (data['url'] ?? '').toString();
    if (url.isEmpty) throw C139Exception('未获取到下载地址');
    return url;
  }

  /// 仅用于登录校验：能列出根目录即视为有效。
  Future<bool> validate() async {
    if (!hasLogin) return false;
    try {
      await listFiles(rootId);
      return true;
    } catch (e) {
      AppLogger.I.w('c139', '登录态校验失败: $e');
      return false;
    }
  }
}
