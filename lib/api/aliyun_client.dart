import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../utils/app_logger.dart';

/// 阿里云盘接口异常。
class AliyunException implements Exception {
  final String message;
  final String code;

  AliyunException(this.message, {this.code = ''});

  @override
  String toString() => message;
}

/// 阿里云盘文件/文件夹。
class AliyunFile {
  final String id;
  final String name;
  final int size;
  final bool isDir;
  final String parentId;
  final String updatedAt;
  final String category;

  const AliyunFile({
    required this.id,
    required this.name,
    required this.size,
    required this.isDir,
    this.parentId = '',
    this.updatedAt = '',
    this.category = '',
  });

  factory AliyunFile.fromJson(Map<String, dynamic> json) {
    return AliyunFile(
      id: (json['file_id'] ?? json['fileId'] ?? '').toString(),
      name: (json['name'] ?? json['file_name'] ?? '').toString(),
      size: _asInt(json['size']),
      isDir: (json['type'] ?? '').toString() == 'folder',
      parentId: (json['parent_file_id'] ?? '').toString(),
      updatedAt: (json['updated_at'] ?? '').toString(),
      category: (json['category'] ?? '').toString(),
    );
  }
}

int _asInt(dynamic v) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? 0;
  return 0;
}

/// 阿里云盘登录凭证。
class AliyunCredential {
  String accessToken;
  String refreshToken;
  String driveId;
  String userId;
  String deviceId;
  String devicePrivateKey;
  String nickName;

  AliyunCredential({
    this.accessToken = '',
    this.refreshToken = '',
    this.driveId = '',
    this.userId = '',
    this.deviceId = '',
    this.devicePrivateKey = '',
    this.nickName = '',
  });

  bool get isValid => accessToken.isNotEmpty && refreshToken.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'access_token': accessToken,
        'refresh_token': refreshToken,
        'drive_id': driveId,
        'user_id': userId,
        'device_id': deviceId,
        'device_private_key': devicePrivateKey,
        'nick_name': nickName,
      };

  factory AliyunCredential.fromJson(Map<String, dynamic> json) {
    return AliyunCredential(
      accessToken:
          (json['access_token'] ?? json['accessToken'] ?? '').toString(),
      refreshToken:
          (json['refresh_token'] ?? json['refreshToken'] ?? '').toString(),
      driveId: (json['drive_id'] ??
              json['driveId'] ??
              json['default_drive_id'] ??
              '')
          .toString(),
      userId:
          (json['user_id'] ?? json['userId'] ?? json['sub'] ?? '').toString(),
      deviceId:
          (json['device_id'] ?? json['deviceId'] ?? '').toString(),
      devicePrivateKey: (json['device_private_key'] ??
              json['devicePrivateKey'] ??
              json['private_key'] ??
              '')
          .toString(),
      nickName:
          (json['nick_name'] ?? json['nickName'] ?? json['user_name'] ?? '')
              .toString(),
    );
  }
}

/// 阿里云盘客户端。
///
/// 支持粘贴网页 localStorage 中的 token JSON，或直接粘贴 Access Token。
/// 设备签名使用 secp256k1 + RFC6979，与官方客户端行为一致。
class AliyunClient {
  static const apiBase = 'https://api.alipan.com';
  static const rootId = 'root';
  static const driveReferer = 'https://www.alipan.com/';
  static const pcUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

  static const _appId = '5dde4e1bdf9e4966b387ba58f4b3fdc3';
  static const _canary = 'client=Android,app=adrive,version=v4.1.0';

  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 20),
    receiveTimeout: const Duration(seconds: 60),
  ));

  AliyunCredential _cred = AliyunCredential();
  String _signature = '';
  String _deviceSessionKey = '';
  bool _sessionRegistered = false;
  Future<void>? _registering;

  void Function(AliyunCredential credential)? onCredentialChanged;

  bool get hasLogin => _cred.accessToken.isNotEmpty;
  AliyunCredential get credential => _cred;

  String get accountLabel {
    if (_cred.nickName.isNotEmpty) return _cred.nickName;
    if (_cred.userId.isNotEmpty) return _cred.userId;
    return '阿里云盘账号';
  }

  void setCredential(AliyunCredential credential) {
    _cred = credential;
    _signature = '';
    _deviceSessionKey = '';
    _sessionRegistered = false;
    _registering = null;
    if (_cred.deviceId.isEmpty) {
      _cred.deviceId = _randomHex(16);
    }
    if (_cred.devicePrivateKey.isEmpty) {
      _cred.devicePrivateKey = _randomPrivateKey();
    }
  }

  void clear() {
    _cred = AliyunCredential();
    _signature = '';
    _deviceSessionKey = '';
    _sessionRegistered = false;
  }

  // ---------------- 登录 / Token ----------------

  /// 接受 token JSON、裸 Access Token、或 `access_token=...; refresh_token=...`。
  static AliyunCredential parseCredential(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return AliyunCredential();
    if (text.toLowerCase().startsWith('cookie:')) {
      text = text.substring(7).trim();
    }
    if (text.startsWith('{')) {
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map) {
          var cred =
              AliyunCredential.fromJson(decoded.cast<String, dynamic>());
          if (cred.refreshToken.isEmpty) {
            final nested = decoded['token'] ?? decoded['data'];
            if (nested is Map) {
              cred = AliyunCredential.fromJson(nested.cast<String, dynamic>());
            }
          }
          return cred;
        }
      } catch (_) {}
    }
    if (text.contains('=')) {
      final map = <String, String>{};
      for (final part in text.split(RegExp(r'[;\n]'))) {
        final i = part.indexOf('=');
        if (i <= 0) continue;
        map[part.substring(0, i).trim()] = part.substring(i + 1).trim();
      }
      if (map.isNotEmpty) {
        return AliyunCredential.fromJson(map);
      }
    }
    return AliyunCredential(accessToken: text);
  }

  Future<String?> login(String raw) async {
    final cred = parseCredential(raw);
    if (cred.accessToken.isEmpty && cred.refreshToken.isEmpty) {
      return '请粘贴 token JSON 或 Access Token';
    }
    setCredential(cred);
    try {
      if (_cred.accessToken.isEmpty && _cred.refreshToken.isNotEmpty) {
        await _refreshToken();
      }
      final user = await _post('/v2/user/get', const {});
      if (_cred.driveId.isEmpty) {
        _cred.driveId =
            (user['resource_drive_id'] ?? user['default_drive_id'] ?? '')
                .toString();
      }
      if (_cred.userId.isEmpty) {
        _cred.userId = (user['user_id'] ?? user['id'] ?? '').toString();
      }
      _cred.nickName =
          (user['nick_name'] ?? user['name'] ?? _cred.nickName).toString();
      if (_cred.deviceId.isEmpty) _cred.deviceId = _randomHex(16);
      if (_cred.devicePrivateKey.isEmpty) {
        _cred.devicePrivateKey = _randomPrivateKey();
      }
      await _ensureDeviceSession(force: true);
      await listFiles(rootId);
      _notifyChanged();
      return null;
    } catch (e) {
      AppLogger.I.e('aliyun', '登录失败: $e');
      clear();
      return '登录失败: $e';
    }
  }

  Future<void> _refreshToken() async {
    final resp = await _dio.post<dynamic>(
      'https://auth.aliyundrive.com/v2/account/token',
      data: jsonEncode({
        'grant_type': 'refresh_token',
        'refresh_token': _cred.refreshToken,
      }),
      options: Options(
        headers: {'Content-Type': 'application/json'},
        validateStatus: (_) => true,
      ),
    );
    final map = _asMap(resp.data);
    final token = (map['access_token'] ?? '').toString();
    if (token.isEmpty) {
      throw AliyunException(
          (map['message'] ?? '刷新 token 失败（HTTP ${resp.statusCode}）')
              .toString());
    }
    _cred.accessToken = token;
    final rt = (map['refresh_token'] ?? '').toString();
    if (rt.isNotEmpty) _cred.refreshToken = rt;
    final did =
        (map['default_drive_id'] ?? map['resource_drive_id'] ?? '').toString();
    if (did.isNotEmpty) _cred.driveId = did;
    _notifyChanged();
  }

  void _notifyChanged() {
    onCredentialChanged?.call(_cred);
  }

  // ---------------- 设备签名 ----------------

  static const _pHex =
      'FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F';
  static const _nHex =
      'FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141';
  static const _gxHex =
      '79BE667EF9DCBBAC55A06295CE870B07029BFCDB2DCE28D959F2815B16F81798';
  static const _gyHex =
      '483ADA7726A3C4655DA4FBFC0E1108A8FD17B448A68554199C47D08FFB10D4B8';

  static final BigInt _p = BigInt.parse(_pHex, radix: 16);
  static final BigInt _n = BigInt.parse(_nHex, radix: 16);
  static final BigInt _gx = BigInt.parse(_gxHex, radix: 16);
  static final BigInt _gy = BigInt.parse(_gyHex, radix: 16);

  static String _sign(String privateKeyHex, String deviceId, String userId) {
    final d = BigInt.parse(privateKeyHex, radix: 16);
    if (d <= BigInt.zero || d >= _n) {
      throw AliyunException('设备私钥无效');
    }
    final digest = sha256
        .convert(utf8.encode('$_appId:$deviceId:$userId:0'))
        .bytes;
    final z = BigInt.parse(_hex(digest), radix: 16) % _n;
    final k = _rfc6979(d, digest);
    final rp = _multiply(_EcPoint(_gx, _gy), k);
    if (rp.infinity) throw AliyunException('设备签名失败');
    final r = rp.x! % _n;
    var s = (k.modInverse(_n) * ((z + r * d) % _n)) % _n;
    var recId = (rp.y!.isOdd ? 1 : 0) | (rp.x! >= _n ? 2 : 0);
    if (s > _n ~/ BigInt.two) {
      s = _n - s;
      recId ^= 1;
    }
    return '${_hex64(r)}${_hex64(s)}${recId.toRadixString(16).padLeft(2, '0')}';
  }

  static BigInt _rfc6979(BigInt privateKey, List<int> digest) {
    final x = _int2octets(privateKey);
    final h = _int2octets(
        BigInt.parse(_hex(digest), radix: 16) % _n);
    var v = List<int>.filled(32, 0x01);
    var k = List<int>.filled(32, 0x00);
    k = _hmac(k, [...v, 0x00, ...x, ...h]);
    v = _hmac(k, v);
    k = _hmac(k, [...v, 0x01, ...x, ...h]);
    v = _hmac(k, v);
    while (true) {
      v = _hmac(k, v);
      final candidate = BigInt.parse(_hex(v), radix: 16);
      if (candidate > BigInt.zero && candidate < _n) return candidate;
      k = _hmac(k, [...v, 0x00]);
      v = _hmac(k, v);
    }
  }

  static List<int> _hmac(List<int> key, List<int> data) =>
      Hmac(sha256, key).convert(data).bytes;

  static List<int> _int2octets(BigInt v) {
    final hexStr = v.toRadixString(16).padLeft(64, '0');
    return List<int>.generate(
        32, (i) => int.parse(hexStr.substring(i * 2, i * 2 + 2), radix: 16));
  }

  static _EcPoint _multiply(_EcPoint point, BigInt scalar) {
    var result = const _EcPoint(null, null);
    var addend = point;
    var k = scalar;
    while (k > BigInt.zero) {
      if (k.isOdd) result = _add(result, addend);
      addend = _add(addend, addend);
      k = k >> 1;
    }
    return result;
  }

  static _EcPoint _add(_EcPoint a, _EcPoint b) {
    if (a.infinity) return b;
    if (b.infinity) return a;
    if (a.x == b.x) {
      if ((a.y! + b.y!) % _p == BigInt.zero) {
        return const _EcPoint(null, null);
      }
      return _double(a);
    }
    final dx = _mod(b.x! - a.x!, _p);
    final dy = _mod(b.y! - a.y!, _p);
    final lambda = _mod(dy * dx.modInverse(_p), _p);
    final x = _mod(lambda * lambda - a.x! - b.x!, _p);
    final y = _mod(lambda * (a.x! - x) - a.y!, _p);
    return _EcPoint(x, y);
  }

  static _EcPoint _double(_EcPoint a) {
    final num = _mod(BigInt.from(3) * a.x! * a.x!, _p);
    final den = _mod(BigInt.two * a.y!, _p);
    final lambda = _mod(num * den.modInverse(_p), _p);
    final x = _mod(lambda * lambda - BigInt.two * a.x!, _p);
    final y = _mod(lambda * (a.x! - x) - a.y!, _p);
    return _EcPoint(x, y);
  }

  static BigInt _mod(BigInt a, BigInt m) {
    final r = a % m;
    return r.isNegative ? r + m : r;
  }

  static String _hex(List<int> bytes) =>
      bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  static String _hex64(BigInt v) => v.toRadixString(16).padLeft(64, '0');

  static String _randomHex(int bytes) {
    final r = Random.secure();
    return List<int>.generate(bytes, (_) => r.nextInt(256))
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  static String _randomPrivateKey() {
    final r = Random.secure();
    while (true) {
      final bytes = List<int>.generate(32, (_) => r.nextInt(256));
      final v = BigInt.parse(_hex(bytes), radix: 16);
      if (v > BigInt.zero && v < _n) return _hex(bytes);
    }
  }

  static String _uuid() {
    final h = _randomHex(16);
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-'
        '${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }

  Future<void> _ensureDeviceSession({bool force = false}) async {
    if (_cred.accessToken.isEmpty || _cred.userId.isEmpty) return;
    final key = '${_cred.userId}:${_cred.deviceId}:${_cred.accessToken}';
    if (!force && _deviceSessionKey == key) return;
    if (_registering != null) {
      await _registering;
      if (!force && _deviceSessionKey == key) return;
    }
    final future = _registerDeviceSession(key);
    _registering = future;
    try {
      await future;
    } finally {
      _registering = null;
    }
  }

  Future<void> _registerDeviceSession(String key) async {
    final publicKey = _publicKey(_cred.devicePrivateKey);
    final resp = await _dio.post<dynamic>(
      '$apiBase/users/v1/users/device/create_session',
      data: jsonEncode({
        'deviceName': 'Chrome浏览器',
        'modelName': 'Windows网页版',
        'nonce': 0,
        'pubKey': publicKey,
        'refreshToken': _cred.refreshToken,
      }),
      options: Options(
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer\t${_cred.accessToken}',
          'Origin': 'https://www.aliyundrive.com',
          'Referer': 'https://www.aliyundrive.com/',
          'User-Agent': pcUa,
          'X-Device-Id': _cred.deviceId,
          'X-Signature': _sign(_cred.devicePrivateKey, _cred.deviceId,
              _cred.userId),
          'X-Canary': 'client=web,app=adrive,version=v6.8.12',
        },
        validateStatus: (_) => true,
      ),
    );
    final map = _asMap(resp.data);
    final code = (map['code'] ?? '').toString();
    if (resp.statusCode == 401) {
      throw AliyunException('登录已过期', code: 'AccessTokenInvalid');
    }
    if (resp.statusCode != 200 || (code.isNotEmpty && code != 'Success')) {
      throw AliyunException(
          (map['message'] ?? '设备会话注册失败（HTTP ${resp.statusCode}）')
              .toString(),
          code: code);
    }
    _deviceSessionKey = key;
    _sessionRegistered = true;
  }

  static String _publicKey(String privateKeyHex) {
    final d = BigInt.parse(privateKeyHex, radix: 16);
    final p = _multiply(_EcPoint(_gx, _gy), d);
    return '04${_hex64(p.x!)}${_hex64(p.y!)}';
  }

  // ---------------- 请求 ----------------

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body, {
    CancelToken? cancelToken,
    bool retry = true,
    String? canary,
  }) async {
    if (_cred.accessToken.isEmpty) {
      throw AliyunException('未登录阿里云盘');
    }
    if (_cred.userId.isNotEmpty && _cred.deviceId.isNotEmpty) {
      await _ensureDeviceSession();
    }
    if (_signature.isEmpty && _cred.userId.isNotEmpty) {
      _signature = _sign(_cred.devicePrivateKey, _cred.deviceId, _cred.userId);
    }
    final resp = await _dio.post<dynamic>(
      '$apiBase$path',
      data: jsonEncode(body),
      options: Options(
        headers: {
          'Content-Type': 'application/json',
          'Authorization': 'Bearer\t${_cred.accessToken}',
          'Origin': 'https://www.alipan.com',
          'Referer': driveReferer,
          'User-Agent': pcUa,
          'X-Canary': canary ?? _canary,
          'X-Device-Id': _cred.deviceId,
          'X-Signature': _signature,
          'x-request-id': _uuid(),
        },
        validateStatus: (_) => true,
        receiveTimeout: const Duration(seconds: 90),
      ),
      cancelToken: cancelToken,
    );
    final map = _asMap(resp.data);
    final code = (map['code'] ?? '').toString();
    if (resp.statusCode == 401 ||
        code == 'AccessTokenInvalid' ||
        code == 'AccessTokenExpired') {
      if (retry) {
        await _refreshToken();
        return _post(path, body, cancelToken: cancelToken, retry: false);
      }
      throw AliyunException('登录已过期，请重新登录', code: code);
    }
    if (resp.statusCode == 429 || resp.statusCode == 503) {
      throw AliyunException('请求过于频繁，请稍后再试', code: code);
    }
    const sessionErrors = {
      'DeviceSessionSignatureInvalid',
      'UserDeviceOffline',
      'DeviceSessionNotFound',
      'SignatureInvalid',
      'InvalidDeviceSession',
    };
    if (retry &&
        _cred.userId.isNotEmpty &&
        (sessionErrors.contains(code) ||
            (resp.statusCode == 400 && code.isNotEmpty))) {
      _deviceSessionKey = '';
      _signature = '';
      await _ensureDeviceSession(force: true);
      return _post(path, body, cancelToken: cancelToken, retry: false);
    }
    if (resp.statusCode == null ||
        resp.statusCode! < 200 ||
        resp.statusCode! >= 300 ||
        code.isNotEmpty) {
      throw AliyunException(
          (map['message'] ?? '请求失败（HTTP ${resp.statusCode}）').toString(),
          code: code);
    }
    return map;
  }

  static Map<String, dynamic> _asMap(dynamic raw) {
    if (raw is Map) return raw.cast<String, dynamic>();
    if (raw is String && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return decoded.cast<String, dynamic>();
      } catch (_) {}
    }
    return <String, dynamic>{};
  }

  // ---------------- 文件列表 / 搜索 ----------------

  Future<List<AliyunFile>> listFiles(String parentId) async {
    final all = <AliyunFile>[];
    final seen = <String>{};
    String marker = '';
    for (var page = 0; page < 200; page++) {
      final data = await _post('/adrive/v3/file/list', {
        'drive_id': _cred.driveId,
        'parent_file_id': parentId,
        'limit': 200,
        'all': false,
        'fields': '*',
        'order_by': 'updated_at',
        'order_direction': 'DESC',
        'marker': marker,
        'url_expire_sec': 14400,
      });
      final items = data['items'];
      if (items is List) {
        for (final item in items.whereType<Map>()) {
          final f = AliyunFile.fromJson(item.cast<String, dynamic>());
          if (f.id.isNotEmpty && seen.add(f.id)) all.add(f);
        }
      }
      final next = (data['next_marker'] ?? '').toString();
      if (next.isEmpty || next == marker) break;
      marker = next;
    }
    return all;
  }

  Future<List<AliyunFile>> searchFiles(
    String keyword, {
    int maxResults = 300,
  }) async {
    final q = keyword.trim();
    if (q.isEmpty) return const [];
    final escaped = q.replaceAll('\\', '\\\\').replaceAll('"', '\\"');
    final all = <AliyunFile>[];
    final seen = <String>{};
    String marker = '';
    try {
      for (var page = 0; page < 10 && all.length < maxResults; page++) {
        final data = await _post('/adrive/v3/file/search', {
          'drive_id': _cred.driveId,
          'query': 'name match "$escaped"',
          'limit': 100,
          'marker': marker,
          'order_by': 'name',
        });
        final items = data['items'];
        if (items is List) {
          for (final item in items.whereType<Map>()) {
            final f = AliyunFile.fromJson(item.cast<String, dynamic>());
            if (f.id.isNotEmpty && seen.add(f.id)) {
              all.add(f);
              if (all.length >= maxResults) break;
            }
          }
        }
        final next = (data['next_marker'] ?? '').toString();
        if (next.isEmpty || next == marker) break;
        marker = next;
      }
      if (all.isNotEmpty) return all;
    } catch (e) {
      AppLogger.I.w('aliyun', '服务端搜索失败，回退递归搜索: $e');
    }
    return _recursiveSearch(q, maxResults: maxResults);
  }

  Future<List<AliyunFile>> _recursiveSearch(
    String keyword, {
    int maxResults = 300,
    int maxFolders = 120,
  }) async {
    final q = keyword.toLowerCase();
    final results = <AliyunFile>[];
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

  // ---------------- 管理 ----------------

  Future<String> createFolder(String parentId, String name) async {
    final data = await _post('/adrive/v2/file/createWithFolders', {
      'check_name_mode': 'refuse',
      'drive_id': _cred.driveId,
      'name': name,
      'parent_file_id': parentId,
      'type': 'folder',
    });
    final id = (data['file_id'] ?? data['fileId'] ?? '').toString();
    if (id.isEmpty) throw AliyunException('阿里云盘未返回文件夹编号');
    return id;
  }

  Future<void> renameFile(String fileId, String newName) async {
    await _post('/v3/file/update', {
      'check_name_mode': 'refuse',
      'drive_id': _cred.driveId,
      'file_id': fileId,
      'name': newName,
    });
  }

  Future<void> moveFiles(List<String> fileIds, String toParentId) async {
    for (final id in fileIds) {
      await _post('/v3/file/move', {
        'drive_id': _cred.driveId,
        'file_id': id,
        'to_parent_file_id': toParentId,
        'check_name_mode': 'refuse',
      });
    }
  }

  Future<void> deleteFiles(List<String> fileIds) async {
    for (final id in fileIds) {
      await _post('/v2/recyclebin/trash', {
        'drive_id': _cred.driveId,
        'file_id': id,
      });
    }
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
    const partSize = 10 * 1024 * 1024;
    final count = max(1, ((size + partSize - 1) ~/ partSize));
    final partInfos = List.generate(count, (i) => {'part_number': i + 1});

    final created = await _post('/adrive/v2/file/createWithFolders', {
      'check_name_mode': 'auto_rename',
      'drive_id': _cred.driveId,
      'name': fileName,
      'parent_file_id': parentId,
      'part_info_list': partInfos,
      'size': size,
      'type': 'file',
      'content_hash_name': 'none',
      'proof_version': 'v1',
    });

    final fileId = (created['file_id'] ?? created['fileId'] ?? '').toString();
    if (fileId.isEmpty) throw AliyunException('阿里云盘未创建上传任务');
    if (created['rapid_upload'] == true) {
      onProgress?.call(size, size);
      return;
    }
    final uploadId = (created['upload_id'] ?? created['uploadId'] ?? '').toString();
    final urls = created['part_info_list'];
    if (uploadId.isEmpty || urls is! List || urls.isEmpty) {
      throw AliyunException('阿里云盘未返回上传地址');
    }

    final raf = await file.open();
    try {
      for (var i = 0; i < urls.length; i++) {
        if (cancelToken?.isCancelled == true) return;
        final part = (urls[i] as Map).cast<String, dynamic>();
        final url =
            (part['upload_url'] ?? part['internal_upload_url'] ?? '').toString();
        if (url.isEmpty) throw AliyunException('上传地址为空');
        final start = i * partSize;
        final len = min(partSize, size - start);
        await raf.setPosition(start);
        final bytes = await raf.read(len);
        final put = await _dio.put<dynamic>(
          url,
          data: Stream.fromIterable([bytes]),
          options: Options(
            contentType: '',
            headers: {
              'Content-Length': len.toString(),
            },
            validateStatus: (_) => true,
            sendTimeout: const Duration(minutes: 10),
            receiveTimeout: const Duration(minutes: 10),
          ),
          cancelToken: cancelToken,
        );
        if (put.statusCode != 200 && put.statusCode != 201) {
          throw AliyunException('分片上传失败（HTTP ${put.statusCode}）');
        }
        onProgress?.call(start + len, size);
      }
    } finally {
      await raf.close();
    }

    final complete = await _post('/v2/file/complete', {
      'drive_id': _cred.driveId,
      'file_id': fileId,
      'upload_id': uploadId,
    });
    final doneId =
        (complete['file_id'] ?? complete['fileId'] ?? '').toString();
    if (doneId.isNotEmpty && doneId != fileId) {
      throw AliyunException('文件合并失败');
    }
    onProgress?.call(size, size);
  }

  // ---------------- 下载 ----------------

  Future<String> getDownloadUrl(AliyunFile file) async {
    try {
      final data = await _post('/v2/file/get_download_url', {
        'drive_id': _cred.driveId,
        'file_id': file.id,
        'expire_sec': 14400,
      });
      // 与 YunGet/Alist 保持一致：优先直连地址，其次 CDN，最后才是网关 url。
      // 部分被限速的文件（punish_flag=1）只有 url，单连接会被压到 ~28KB/s，
      // 需要靠多线程叠加带宽。
      final url = (data['download_url'] ??
              data['cdn_url'] ??
              data['url'] ??
              data['internal_url'] ??
              '')
          .toString();
      if (url.isNotEmpty) return url;
    } catch (e) {
      AppLogger.I.w('aliyun', '获取下载地址失败，尝试 file/get: $e');
    }
    final data = await _post('/v2/file/get', {
      'drive_id': _cred.driveId,
      'file_id': file.id,
      'fields': '*',
      'url_expire_sec': 14400,
    });
    final url = (data['download_url'] ??
            data['cdn_url'] ??
            data['url'] ??
            '')
        .toString();
    if (url.isEmpty) throw AliyunException('未获取到下载地址');
    return url;
  }

  /// 轻量保活：请求一次用户信息，401 时自动用 refresh_token 续期并持久化。
  Future<bool> keepAlive() async {
    if (!hasLogin) return false;
    try {
      await _post('/v2/user/get', const {});
      return true;
    } catch (e) {
      AppLogger.I.w('aliyun', '保活失败: $e');
      return false;
    }
  }

  Future<bool> validate() async {
    if (!hasLogin) return false;
    try {
      await listFiles(rootId);
      return true;
    } catch (e) {
      AppLogger.I.w('aliyun', '登录态校验失败: $e');
      return false;
    }
  }

  // ---------------- 分享链接解析 ----------------

  /// 从分享链接中提取 share_id 和密码。
  static (String, String) parseShareUrl(String url) {
    final u = Uri.tryParse(url.trim());
    String shareId = '';
    String pwd = '';
    if (u != null) {
      // 路径形如 /s/<share_id>
      final segs = u.pathSegments;
      for (var i = 0; i < segs.length - 1; i++) {
        if (segs[i] == 's') {
          shareId = segs[i + 1];
          break;
        }
      }
      if (shareId.isEmpty && segs.isNotEmpty) {
        shareId = segs.last;
      }
      pwd = u.queryParameters['pwd'] ?? u.queryParameters['password'] ?? '';
    }
    if (shareId.isEmpty) {
      // 兜底：正则提取
      final m = RegExp(r'/s/([A-Za-z0-9]+)').firstMatch(url);
      if (m != null) shareId = m.group(1) ?? '';
    }
    return (shareId, pwd);
  }

  final Dio _shareDio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 20),
    receiveTimeout: const Duration(seconds: 60),
  ));

  /// 匿名获取分享信息（含 drive_id、分享名等）。
  Future<Map<String, dynamic>> getShareByAnonymous(String shareId) async {
    final resp = await _shareDio.post<dynamic>(
      'https://api.aliyundrive.com/adrive/v3/share_link/get_share_by_anonymous',
      data: jsonEncode({'share_id': shareId}),
      options: Options(headers: {'Content-Type': 'application/json'}),
    );
    if (resp.statusCode != 200) {
      throw AliyunException('获取分享信息失败: HTTP ${resp.statusCode}');
    }
    final data = resp.data;
    if (data is String) {
      final decoded = jsonDecode(data);
      if (decoded is Map) return decoded.cast<String, dynamic>();
    }
    if (data is Map) return data.cast<String, dynamic>();
    return {};
  }

  /// 获取分享 token（需要密码时传入）。
  Future<String> getShareToken(String shareId, String sharePwd) async {
    final resp = await _shareDio.post<dynamic>(
      'https://api.aliyundrive.com/v2/share_link/get_share_token',
      data: jsonEncode({'share_id': shareId, 'share_pwd': sharePwd}),
      options: Options(headers: {'Content-Type': 'application/json'}),
    );
    if (resp.statusCode != 200) {
      throw AliyunException('获取分享 token 失败: HTTP ${resp.statusCode}');
    }
    final data = resp.data is String ? jsonDecode(resp.data) : resp.data;
    if (data is Map) {
      return (data['share_token'] ?? '').toString();
    }
    return '';
  }

  /// 列出分享目录内容。
  Future<List<AliyunFile>> listShare(
    String shareId,
    String shareToken, {
    String parentId = 'root',
  }) async {
    final resp = await _shareDio.post<dynamic>(
      'https://api.aliyundrive.com/adrive/v2/file/list_by_share',
      data: jsonEncode({
        'limit': 100,
        'order_by': 'updated_at',
        'order_direction': 'DESC',
        'parent_file_id': parentId,
        'share_id': shareId,
      }),
      options: Options(headers: {
        'Content-Type': 'application/json',
        'x-share-token': shareToken,
      }),
    );
    if (resp.statusCode != 200) {
      throw AliyunException('列出分享文件失败: HTTP ${resp.statusCode}');
    }
    final data = resp.data is String ? jsonDecode(resp.data) : resp.data;
    final files = <AliyunFile>[];
    if (data is Map) {
      final list = data['files'] ?? data['items'] ?? [];
      if (list is List) {
        for (final e in list) {
          if (e is Map) files.add(AliyunFile.fromJson(e.cast<String, dynamic>()));
        }
      }
    }
    return files;
  }

  /// 获取分享文件下载链接。
  Future<String> getShareDownloadUrl(
    String shareId,
    String shareToken,
    String driveId,
    String fileId,
  ) async {
    final resp = await _shareDio.post<dynamic>(
      'https://api.alipan.com/v2/file/get_share_link_download_url',
      data: jsonEncode({
        'drive_id': driveId,
        'file_id': fileId,
        'expire_sec': 14400,
        'share_id': shareId,
      }),
      options: Options(headers: {
        'Content-Type': 'application/json',
        'x-share-token': shareToken,
      }),
    );
    if (resp.statusCode != 200) {
      throw AliyunException('获取分享下载链接失败: HTTP ${resp.statusCode}');
    }
    final data = resp.data is String ? jsonDecode(resp.data) : resp.data;
    if (data is Map) {
      final url = data['download_url'] ?? data['url'] ?? data['cdn_url'];
      if (url is String && url.isNotEmpty) return url;
    }
    throw AliyunException('未获取到分享下载链接');
  }
}

class _EcPoint {
  final BigInt? x;
  final BigInt? y;

  const _EcPoint(this.x, this.y);

  bool get infinity => x == null || y == null;
}
