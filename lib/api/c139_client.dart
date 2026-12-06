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

  /// 分享链接解析：返回 (shareId, password)。
  /// 支持：
  /// - https://yun.139.com/shareweb/#/w/i/<id>
  /// - https://yun.139.com/shareweb/#/w/group/i/<id>
  /// - https://yun.139.com/sharewap/#/m/i?<id>
  /// - https://yun.139.com/w/#/share/<id>
  /// - <id>@<pwd>（App 分享文本）
  static (String, String?) parseShareUrl(String url) {
    final raw = url.trim();
    final decoded = Uri.decodeComponent(raw);

    // App 分享文本：id@pwd
    if (!decoded.contains('://')) {
      final bare = RegExp(r'^([A-Za-z0-9]{6,})@(\S+)$').firstMatch(decoded);
      if (bare != null) return (bare.group(1)!, bare.group(2));
    }

    String shareId = '';
    final patterns = <RegExp>[
      RegExp(r'/(?:i|share)/?\??([A-Za-z0-9]{6,})', caseSensitive: false),
      RegExp(r'[?&#](?:id|shareId|share_key|linkId|linkID)=([A-Za-z0-9]{6,})',
          caseSensitive: false),
      RegExp(r'share/([A-Za-z0-9]{6,})', caseSensitive: false),
    ];
    for (final re in patterns) {
      final m = re.firstMatch(decoded);
      if (m != null && (m.group(1) ?? '').isNotEmpty) {
        shareId = m.group(1)!;
        break;
      }
    }

    String? pwd;
    final pm = RegExp(r'[?&#](?:pwd|password|passwd|code)=([^&#\s]+)',
            caseSensitive: false)
        .firstMatch(decoded);
    if (pm != null) pwd = pm.group(1);
    if (pwd != null && pwd.isEmpty) pwd = null;
    return (shareId, pwd);
  }

  String get accountForShare => _accountFromAuthorization ?? _accountFromCookie ?? '';

  /// 列出 139 分享目录内容（匿名即可，带提取码 passwd）。
  Future<List<C139File>> listShare(
    String shareId, {
    String pCaID = 'root',
    String passwd = '',
  }) async {
    final account = accountForShare;
    final files = <C139File>[];
    const pageSize = 100;
    for (var page = 0; page < 50; page++) {
      final bNum = page * pageSize + 1;
      final data = <String, dynamic>{
        'getOutLinkInfoReq': <String, dynamic>{
          if (account.isNotEmpty) 'account': account,
          'linkID': shareId,
          'passwd': passwd,
          'pCaID': pCaID,
          'bNum': bNum,
          'eNum': bNum + pageSize - 1,
          'srtDr': 1,
          'caSrt': '',
          'coSrt': '',
        },
      };
      final encrypted = _yunEncrypt(data);
      final resp = await _dio.post(
        'https://share-kd-njs.yun.139.com/yun-share/richlifeApp/devapp/IOutLink/getOutLinkInfoV6',
        data: encrypted,
        options: Options(headers: _shareHeaders()),
      );
      String decrypted;
      try {
        decrypted = _yunDecrypt(resp.data?.toString() ?? '');
      } catch (_) {
        throw C139Exception('分享接口返回异常（HTTP ${resp.statusCode}）');
      }
      if (decrypted.isEmpty) break;
      final json = jsonDecode(decrypted);
      final body = (json is Map) ? (json['Data'] ?? json['data'] ?? json) : json;
      if (body is! Map) break;
      final map = body.cast<String, dynamic>();
      final folders = (map['CaLst'] ?? map['caLst'] ?? const []) as List;
      final contents = (map['CoLst'] ?? map['coLst'] ?? const []) as List;
      for (final item in folders) {
        if (item is! Map) continue;
        final m = Map<String, dynamic>.from(item);
        files.add(C139File(
          id: (m['CaID'] ?? m['caID'] ?? '').toString(),
          name: (m['CaName'] ?? m['caName'] ?? '').toString(),
          size: 0,
          isDir: true,
          updatedAt: (m['UdTime'] ?? m['udTime'] ?? '').toString(),
        ));
      }
      for (final item in contents) {
        if (item is! Map) continue;
        final m = Map<String, dynamic>.from(item);
        files.add(C139File(
          id: (m['CoID'] ?? m['coID'] ?? '').toString(),
          name: (m['CoName'] ?? m['coName'] ?? '').toString(),
          size: _asInt(m['CoSize'] ?? m['coSize']),
          isDir: false,
          updatedAt: (m['UdTime'] ?? m['udTime'] ?? '').toString(),
        ));
      }
      if (folders.length + contents.length < pageSize) break;
    }
    return files;
  }

  /// 获取 139 分享文件下载地址。
  Future<String> getShareDownloadUrl(String shareId, String contentId) async {
    final account = accountForShare;
    final data = <String, dynamic>{
      'getContentInfoFromOutLinkReq': <String, dynamic>{
        'contentId': contentId,
        'linkID': shareId,
        'account': account,
      },
    };
    final encrypted = _yunEncrypt(data);
    final resp = await _dio.post(
      'https://share-kd-njs.yun.139.com/yun-share/richlifeApp/devapp/IOutLink/getContentInfoFromOutLink',
      data: encrypted,
      options: Options(headers: _shareHeaders()),
    );
    String decrypted;
    try {
      decrypted = _yunDecrypt(resp.data?.toString() ?? '');
    } catch (_) {
      throw C139Exception('分享接口返回异常（HTTP ${resp.statusCode}）');
    }
    if (decrypted.isEmpty) return '';
    final json = jsonDecode(decrypted);
    final body = (json is Map) ? (json['Data'] ?? json['data'] ?? json) : json;
    if (body is! Map) return '';
    final map = body.cast<String, dynamic>();
    final info = (map['ContentInfo'] ?? map['contentInfo'] ?? map);
    if (info is Map) {
      final m = info.cast<String, dynamic>();
      final url = (m['DownloadURL'] ?? m['downloadURL'] ?? m['downloadUrl'] ?? m['PresentURL'] ?? m['presentURL'] ?? '').toString();
      if (url.isNotEmpty) return url;
    }
    return '';
  }

  Map<String, String> _shareHeaders() {
    final headers = <String, String>{
      'User-Agent': pcUa,
      'Accept': 'application/json, text/plain, */*',
      'Content-Type': 'application/json;charset=UTF-8',
      'X-Deviceinfo': '||9|12.27.0|chrome|140.0|12b780037221ab547c682223327dc9cd||linux unknow|1920X526|zh-CN|||',
      'hcy-cool-flag': '1',
      'CMS-DEVICE': 'default',
      'x-m4c-caller': 'PC',
      'X-Yun-Api-Version': 'v1',
      'Origin': 'https://yun.139.com',
      'Referer': 'https://yun.139.com/',
    };
    final auth = _authorization;
    if (auth != null && auth.isNotEmpty) headers['Authorization'] = auth;
    return headers;
  }

  static String _yunEncrypt(Map<String, dynamic> data) {
    final plain = utf8.encode(jsonEncode(data));
    final iv = List<int>.generate(16, (_) => Random().nextInt(256));
    final keyBytes = utf8.encode('PVGDwmcvfs1uV3d1');
    final cipher = PaddedBlockCipherImpl(
      PKCS7Padding(),
      CBCBlockCipher(AESEngine()),
    );
    cipher.init(
      true,
      PaddedBlockCipherParameters<CipherParameters?, CipherParameters?>(
        ParametersWithIV<KeyParameter>(
          KeyParameter(Uint8List.fromList(keyBytes)),
          Uint8List.fromList(iv),
        ),
        null,
      ),
    );
    final encrypted = cipher.process(Uint8List.fromList(plain));
    final out = Uint8List(iv.length + encrypted.length);
    out.setAll(0, iv);
    out.setAll(iv.length, encrypted);
    return base64Encode(out);
  }

  static String _yunDecrypt(String b64) {
    final raw = base64Decode(b64.trim());
    if (raw.length < 16) return '';
    final iv = raw.sublist(0, 16);
    final cipherText = raw.sublist(16);
    final keyBytes = utf8.encode('PVGDwmcvfs1uV3d1');
    final cipher = PaddedBlockCipherImpl(
      PKCS7Padding(),
      CBCBlockCipher(AESEngine()),
    );
    cipher.init(
      false,
      PaddedBlockCipherParameters<CipherParameters?, CipherParameters?>(
        ParametersWithIV<KeyParameter>(
          KeyParameter(Uint8List.fromList(keyBytes)),
          Uint8List.fromList(iv),
        ),
        null,
      ),
    );
    final decrypted = cipher.process(Uint8List.fromList(cipherText));
    if (decrypted.length > 2 && decrypted[0] == 0x1f && decrypted[1] == 0x8b) {
      try {
        return utf8.decode(gzip.decode(decrypted));
      } catch (_) {}
    }
    return utf8.decode(decrypted);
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
    _mergeSetCookie(resp);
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

  /// 是否为登录态失效类错误（需要用户重新登录）。
  static bool isAuthError(Object error) {
    if (error is! C139Exception) return false;
    final code = error.code;
    if (code == '200000401' || code == '200000403' || code == '401' || code == '403') {
      return true;
    }
    final msg = error.message;
    return msg.contains('登录态') || msg.contains('登录已过期') || msg.contains('重新登录');
  }

  /// 服务端可能在访问时刷新 Cookie（如 authorization / auth_token），
  /// 合并 Set-Cookie 以便定时保活真正延长登录态。
  void _mergeSetCookie(Response resp) {
    final raw = resp.headers['set-cookie'];
    if (raw == null || raw.isEmpty) return;
    final map = <String, String>{};
    for (final part in _cookie.split(';')) {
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
    _cookie = map.entries.map((e) => '${e.key}=${e.value}').join('; ');
  }
}
