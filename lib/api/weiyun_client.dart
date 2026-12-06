import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import '../utils/types.dart';
import 'weiyun_models.dart';

/// 腾讯微云接口异常。
class WeiyunException implements Exception {
  final String message;
  final int? code;
  final int? statusCode;

  WeiyunException(this.message, {this.code, this.statusCode});

  @override
  String toString() => message;
}

/// 腾讯微云客户端。
///
/// 微云使用 Cookie 登录 + JSON-RPC（`webapp/json/{protocol}/{name}`），
/// 请求头/请求体里的 `req_header`、`req_body` 都是 JSON 字符串。
class WeiyunClient {
  static const apiBase = 'https://www.weiyun.com';
  static const referer = 'https://www.weiyun.com/';
  static const origin = 'https://www.weiyun.com';
  static const uaPc =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static const _appId = 30013;
  static const _preUploadUrl = 'https://www.weiyun.com/api/v3/ftn_pre_upload';
  static const _uploadUrl = 'https://upload.weiyun.com/ftnup_v2/weiyun';

  final Dio _dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 20),
    receiveTimeout: const Duration(seconds: 60),
    validateStatus: (_) => true,
    followRedirects: false,
  ));

  final Dio _uploadDio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 20),
    sendTimeout: const Duration(minutes: 5),
    receiveTimeout: const Duration(minutes: 5),
    validateStatus: (_) => true,
  ));

  String _cookie = '';
  String _rootKey = '';
  String _rootParentKey = '';
  final Set<String> _shareBootstrapped = <String>{};

  String get cookie => _cookie;
  bool get hasLogin => _cookie.isNotEmpty;
  String get rootKey => _rootKey;
  String get rootParentKey => _rootParentKey;

  void setCookie(String raw) => _cookie = normalizeCookie(raw);
  void setRootKey(String key) => _rootKey = key;
  void setRootParentKey(String key) => _rootParentKey = key;

  void clear() {
    _cookie = '';
    _rootKey = '';
    _rootParentKey = '';
    _shareBootstrapped.clear();
  }

  static bool isAuthError(WeiyunException e) {
    if (e.statusCode == 403) return true;
    final code = e.code;
    if (code == null) return false;
    return code == 10001 ||
        code == 10002 ||
        code == 10003 ||
        code == 10004 ||
        code == 10005 ||
        code == 10006;
  }

  static String normalizeCookie(String raw) {
    var text = raw.trim();
    if (text.toLowerCase().startsWith('cookie:')) {
      text = text.substring(7).trim();
    }
    text = text.replaceAll(RegExp(r'[\r\n\t]'), ' ');
    final parts = <String>[];
    for (final segment in text.split(';')) {
      final s = segment.trim();
      if (s.isEmpty) continue;
      final eq = s.indexOf('=');
      if (eq <= 0) continue;
      final key = s.substring(0, eq).trim();
      final value = s.substring(eq + 1).trim();
      if (key.isEmpty) continue;
      parts.add('$key=$value');
    }
    return parts.join('; ');
  }

  String cookieValue(String name) {
    for (final part in _cookie.split(';')) {
      final s = part.trim();
      final eq = s.indexOf('=');
      if (eq <= 0) continue;
      if (s.substring(0, eq).trim() == name) {
        return s.substring(eq + 1).trim();
      }
    }
    return '';
  }

  /// 微云网页请求的 g_tk：优先 wyctoken，否则对 p_skey/skey 做 djb2。
  String get gtk {
    final wyc = cookieValue('wyctoken');
    if (wyc.isNotEmpty) return wyc;
    var skey = cookieValue('p_skey');
    if (skey.isEmpty) skey = cookieValue('skey');
    if (skey.isEmpty) return '5381';
    var hash = 5381;
    for (final c in skey.codeUnits) {
      hash = (hash + (hash << 5) + c) & 0x7fffffff;
    }
    return hash.toString();
  }

  Map<String, dynamic> get _tokenInfo {
    final uf = cookieValue('wy_uf');
    if (uf == '2') {
      final qq = cookieValue('weiyun_qq_openid');
      final wx = cookieValue('weiyun_wx_openid');
      return {
        'token_type': 3,
        'login_key_type': 1540,
        if (qq.isNotEmpty) 'qq_openid': qq,
        if (wx.isNotEmpty) 'openid': wx,
      };
    }
    if (uf == '1') {
      final at = cookieValue('access_token');
      return {
        'token_type': 1,
        'openid': cookieValue('openid'),
        'open_appid': cookieValue('wy_appid'),
        'access_token': at,
        'login_key_type': 192,
        'login_key_value': at,
      };
    }
    return {
      'token_type': 0,
      'login_key_type': 27,
      'login_key_value': cookieValue('p_skey'),
      'openid': '',
    };
  }

  Map<String, dynamic> _header(int cmd) {
    final ti = _tokenInfo;
    return {
      'seq': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'cmd': cmd,
      'wx_openid': ti['openid']?.toString() ?? '',
      'qq_openid': ti['qq_openid']?.toString() ?? '',
      'user_flag': ti['token_type'] ?? 0,
      'type': 1,
      'appid': _appId,
      'version': 3,
      'major_version': 3,
      'minor_version': 3,
      'fix_version': 3,
    };
  }

  Map<String, dynamic> _normalBody(String name, Map<String, dynamic> data) {
    return {
      'ReqMsg_body': {
        'ext_req_head': {
          'token_info': _tokenInfo,
          'language_info': {'language_type': 2052},
        },
        '.weiyun.${name}MsgReq_body': data,
      },
    };
  }

  /// 上传协议的 JSON 体：req_header / req_body 必须是 JSON 对象。
  /// 预上传接口直接发送该对象；分片接口把它 jsonEncode 后放进 multipart 的 json 字段。
  Map<String, dynamic> _uploadBody(String name, int cmd, Map<String, dynamic> data) {
    final header = {
      'cmd': cmd,
      'appid': _appId,
      'major_version': 3,
      'minor_version': 0,
      'fix_version': 0,
      'version': 3,
      'user_flag': 0,
    };
    return {
      'req_header': header,
      'req_body': {
        'ReqMsg_body': {
          'weiyun.${name}MsgReq_body': data,
        },
      },
    };
  }

  Map<String, String> _headers() => {
        'Accept': 'application/json, text/plain, */*',
        'Content-Type': 'application/json; charset=utf-8',
        'Origin': origin,
        'Referer': '$apiBase/disk',
        'User-Agent': uaPc,
        'Cookie': _cookie,
      };

  Map<String, String> _uploadHeaders() => {
        'Accept': 'application/json, text/plain, */*',
        'Origin': origin,
        'Referer': '$apiBase/disk',
        'User-Agent': uaPc,
        'Cookie': _cookie,
      };

  Future<Map<String, dynamic>> _rpc({
    required String protocol,
    required String name,
    required int cmd,
    required Map<String, dynamic> data,
  }) async {
    final url =
        '$apiBase/webapp/json/$protocol/$name?g_tk=$gtk&cmd=$cmd';
    final body = jsonEncode({
      'req_header': jsonEncode(_header(cmd)),
      'req_body': jsonEncode(_normalBody(name, data)),
    });
    final resp = await _dio.post(
      url,
      data: body,
      options: Options(headers: _headers()),
    );
    return _unwrap(resp, name);
  }

  /// 解析 RspMsg_body；不同接口的响应层级略有差异，这里做兼容。
  Map<String, dynamic> _unwrap(
    Response resp,
    String name, {
    List<String>? extraKeys,
  }) {
    if (resp.statusCode == 403) {
      throw WeiyunException(
        '登录已失效，请重新登录',
        statusCode: resp.statusCode,
      );
    }
    if (resp.statusCode != 200) {
      throw WeiyunException('HTTP ${resp.statusCode}',
          statusCode: resp.statusCode);
    }
    dynamic body = resp.data;
    if (body is String) {
      // 上传接口在参数不完整时会返回 200 + 空 body，按成功处理，
      // 真正的失败会体现在 rsp_header.retcode 里。
      if (body.trim().isEmpty) return <String, dynamic>{};
      try {
        body = jsonDecode(body);
      } catch (_) {
        throw WeiyunException('响应格式异常', statusCode: resp.statusCode);
      }
    }
    if (body is! Map) {
      throw WeiyunException('响应格式异常', statusCode: resp.statusCode);
    }
    final map = body.cast<String, dynamic>();
    final ret = map['ret'];
    if (ret != null && toInt(ret) != 0) {
      throw WeiyunException(
        map['msg']?.toString() ?? '请求失败',
        code: toInt(ret),
        statusCode: resp.statusCode,
      );
    }
    final env = map['data'] ?? map['result'] ?? map;
    if (env is! Map) return <String, dynamic>{};
    final envMap = env.cast<String, dynamic>();
    final header = envMap['rsp_header'];
    if (header is Map) {
      final retcode = toInt(header['retcode']);
      if (retcode != 0) {
        throw WeiyunException(
          header['retmsg']?.toString() ?? '请求失败',
          code: retcode,
          statusCode: resp.statusCode,
        );
      }
    }
    final rspBody = envMap['rsp_body'];
    if (rspBody is! Map) return <String, dynamic>{};
    final rspMap = rspBody.cast<String, dynamic>();
    // 普通接口是 rsp_body.RspMsg_body；上传接口直接把命名 body 放在 rsp_body 下。
    final wrapped = rspMap['RspMsg_body'];
    final msgMap =
        wrapped is Map ? wrapped.cast<String, dynamic>() : rspMap;
    final keys = <String>[
      if (extraKeys != null) ...extraKeys,
      'weiyun.${name}MsgRsp_body',
      'weiyun${name}MsgRsp_body',
    ];
    for (final key in keys) {
      final inner = msgMap[key];
      if (inner is Map) return inner.cast<String, dynamic>();
    }
    // 有的接口把命名 body 放在唯一字段里（如 weiyun.UploadPieceMsgRsp_body），
    // 没在 extraKeys 里列全时直接取出该字段。
    if (msgMap.length == 1) {
      final only = msgMap.values.first;
      if (only is Map) return only.cast<String, dynamic>();
    }
    return msgMap;
  }

  Future<WeiyunUser> getUserInfo() async {
    final data = await _rpc(
      protocol: 'weiyunQdiskClient',
      name: 'DiskUserInfoGet',
      cmd: 2201,
      data: {
        'is_get_upload_flow_flag': false,
        'is_get_high_speed_flow_info': false,
        'is_get_weiyun_flag': false,
        'is_get_space_clean_info': false,
        'is_get_user_reward_info': false,
      },
    );
    return WeiyunUser.fromJson(data);
  }

  /// 列出目录；返回条目和该目录的父目录 key。
  Future<(List<WeiyunEntry>, String)> listEntries(String dirKey) async {
    final data = await _rpc(
      protocol: 'weiyunQdisk',
      name: 'DiskDirList',
      cmd: 2208,
      data: {
        'dir_key': dirKey,
        'start': 0,
        'count': 500,
        'sort_field': 2,
        'reverse_order': false,
        'get_type': 0,
        'get_abstract_url': false,
        'get_dir_detail_info': false,
      },
    );
    final pdirKey = data['pdir_key']?.toString() ?? '';
    final entries = <WeiyunEntry>[];
    final dirs = data['dir_list'];
    if (dirs is List) {
      for (final item in dirs) {
        if (item is Map) {
          entries.add(WeiyunEntry.folder(
            item.cast<String, dynamic>(),
            pdirKey: dirKey,
            ppdirKey: pdirKey,
          ));
        }
      }
    }
    final files = data['file_list'];
    if (files is List) {
      for (final item in files) {
        if (item is Map) {
          entries.add(WeiyunEntry.file(
            item.cast<String, dynamic>(),
            pdirKey: dirKey,
            ppdirKey: pdirKey,
          ));
        }
      }
    }
    return (entries, pdirKey);
  }

  Future<List<WeiyunPathItem>> getDirPath(String dirKey) async {
    final data = await _rpc(
      protocol: 'weiyunFileLibClient',
      name: 'LibDirPathGet',
      cmd: 26150,
      data: {'dir_key': dirKey},
    );
    final items = data['items'];
    if (items is! List) return [];
    return items
        .whereType<Map>()
        .map((e) => WeiyunPathItem.fromJson(e.cast<String, dynamic>()))
        .toList();
  }

  Future<WeiyunEntry> createFolder(
    String parentKey,
    String parentParentKey,
    String name,
  ) async {
    final data = await _rpc(
      protocol: 'weiyunQdiskClient',
      name: 'DiskDirCreate',
      cmd: 2614,
      data: {
        'ppdir_key': parentParentKey,
        'pdir_key': parentKey,
        'dir_name': name,
        'file_exist_option': 2,
        'create_type': 1,
      },
    );
    final folder = data['folder'] is Map
        ? (data['folder'] as Map).cast<String, dynamic>()
        : data;
    return WeiyunEntry.folder(
      folder,
      pdirKey: parentKey,
      ppdirKey: parentParentKey,
    );
  }

  Future<void> renameEntry(WeiyunEntry entry, String newName) async {
    if (entry.isDir) {
      await _rpc(
        protocol: 'weiyunQdiskClient',
        name: 'DiskDirAttrModify',
        cmd: 2615,
        data: {
          'ppdir_key': entry.ppdirKey,
          'pdir_key': entry.pdirKey,
          'dir_key': entry.id,
          'src_dir_name': entry.name,
          'dst_dir_name': newName,
        },
      );
      return;
    }
    await _rpc(
      protocol: 'weiyunQdiskClient',
      name: 'DiskFileRename',
      cmd: 2605,
      data: {
        'ppdir_key': entry.ppdirKey,
        'pdir_key': entry.pdirKey,
        'file_id': entry.id,
        'src_filename': entry.name,
        'filename': newName,
      },
    );
  }

  Future<void> deleteEntries(List<WeiyunEntry> entries) async {
    final dirs = entries.where((e) => e.isDir).map((e) => e.folderParam).toList();
    final files =
        entries.where((e) => !e.isDir).map((e) => e.fileParam).toList();
    await _rpc(
      protocol: 'weiyunQdiskClient',
      name: 'DiskDirFileBatchDeleteEx',
      cmd: 2509,
      data: {
        if (dirs.isNotEmpty) 'dir_list': dirs,
        if (files.isNotEmpty) 'file_list': files,
      },
    );
  }

  Future<void> moveEntries(
    List<WeiyunEntry> entries,
    String dstKey,
    String dstParentKey,
  ) async {
    if (entries.isEmpty) return;
    final dirs = entries.where((e) => e.isDir).map((e) => e.folderParam).toList();
    final files =
        entries.where((e) => !e.isDir).map((e) => e.fileParam).toList();
    await _rpc(
      protocol: 'weiyunQdiskClient',
      name: 'DiskDirFileBatchMove',
      cmd: 2618,
      data: {
        'src_ppdir_key': entries.first.ppdirKey,
        'src_pdir_key': entries.first.pdirKey,
        if (dirs.isNotEmpty) 'dir_list': dirs,
        if (files.isNotEmpty) 'file_list': files,
        'dst_ppdir_key': dstParentKey,
        'dst_pdir_key': dstKey,
      },
    );
  }

  Future<List<WeiyunDownloadInfo>> getDownloadInfo(
    List<WeiyunEntry> entries,
  ) async {
    final data = await _rpc(
      protocol: 'weiyunQdiskClient',
      name: 'DiskFileBatchDownload',
      cmd: 2402,
      data: {
        'file_list': entries
            .map((e) => {
                  'ppdir_key': e.ppdirKey,
                  'pdir_key': e.pdirKey,
                  'file_id': e.id,
                  'filename': e.name,
                })
            .toList(),
        'download_type': 0,
      },
    );
    final list = data['file_list'];
    if (list is! List) return [];
    final result = <WeiyunDownloadInfo>[];
    for (var i = 0; i < list.length; i++) {
      final item = list[i];
      if (item is! Map) continue;
      final entry = i < entries.length ? entries[i] : null;
      final info = WeiyunDownloadInfo.fromJson(
        item.cast<String, dynamic>(),
        fallbackFileId: entry?.id,
        fallbackFileName: entry?.name,
        fallbackSize: entry?.size,
      );
      if (info.url.isNotEmpty) result.add(info);
    }
    return result;
  }

  /// 微云没有公开搜索接口，这里递归遍历目录做本地匹配。
  /// 解析微云分享链接，返回 (shareKey, password)。
  static (String, String) parseShareUrl(String url) {
    final decoded = Uri.decodeComponent(url);
    final m = RegExp(r'share\\.weiyun\\.com/([A-Za-z0-9]+)', caseSensitive: false).firstMatch(decoded) ??
        RegExp(r'share_key=([A-Za-z0-9]+)', caseSensitive: false).firstMatch(decoded);
    String shareKey = m?.group(1) ?? '';
    if (shareKey.isEmpty) {
      final uri = Uri.tryParse(url);
      final segs = uri?.pathSegments ?? const [];
      if (segs.isNotEmpty) shareKey = segs.last;
    }
    String pwd = '';
    final pm = RegExp(r'[?&#]pwd=([^&#]+)', caseSensitive: false).firstMatch(decoded);
    if (pm != null) pwd = pm.group(1)!;
    return (shareKey, pwd);
  }

  /// 首次访问分享页时补齐 share.weiyun.com 的匿名 Cookie（wyctoken/TOK 等）。
  Future<void> _ensureShareCookie(String shareKey) async {
    if (_shareBootstrapped.contains(shareKey)) return;
    try {
      final resp = await _dio.get(
        'https://share.weiyun.com/$shareKey',
        options: Options(
          followRedirects: true,
          headers: <String, String>{
            'User-Agent': uaPc,
            if (_cookie.isNotEmpty) 'Cookie': _cookie,
            'Accept':
                'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          },
        ),
      );
      final setCookies = resp.headers['set-cookie'] ?? const <String>[];
      if (setCookies.isNotEmpty) {
        final map = <String, String>{};
        for (final part in _cookie.split(';')) {
          final s = part.trim();
          final eq = s.indexOf('=');
          if (eq > 0) map[s.substring(0, eq).trim()] = s.substring(eq + 1).trim();
        }
        for (final sc in setCookies) {
          final first = sc.split(';').first;
          final eq = first.indexOf('=');
          if (eq <= 0) continue;
          final k = first.substring(0, eq).trim();
          final v = first.substring(eq + 1).trim();
          if (k.isNotEmpty && v.isNotEmpty) map[k] = v;
        }
        if (map.isNotEmpty) {
          _cookie = map.entries.map((e) => '${e.key}=${e.value}').join('; ');
        }
      }
    } catch (_) {}
    _shareBootstrapped.add(shareKey);
  }

  Map<String, String> _shareHeaders(String shareKey) => <String, String>{
        'Content-Type': 'application/json;charset=UTF-8',
        'Accept': 'application/json, text/plain, */*',
        'Origin': 'https://share.weiyun.com',
        'Referer': 'https://share.weiyun.com/$shareKey',
        'User-Agent': uaPc,
        if (_cookie.isNotEmpty) 'Cookie': _cookie,
      };

  /// 获取微云分享信息（文件列表）。
  Future<Map<String, dynamic>> getShareView(String shareKey, {String pwd = ''}) async {
    await _ensureShareCookie(shareKey);
    final gtk = this.gtk;
    final data = <String, dynamic>{
      'req_header': jsonEncode(<String, dynamic>{
        'seq': DateTime.now().millisecondsSinceEpoch,
        'type': 1,
        'cmd': 12002,
        'appid': 30113,
        'version': 3,
        'major_version': 3,
        'minor_version': 3,
        'fix_version': 3,
        'user_flag': 0,
        'env_id': '',
      }),
      'req_body': jsonEncode(<String, dynamic>{
        'ReqMsg_body': <String, dynamic>{
          'ext_req_head': <String, dynamic>{
            'token_info': <String, dynamic>{
              'token_type': 0,
              'login_key_type': 27,
              'login_key_value': '',
            },
            'language_info': <String, dynamic>{'language_type': 2052},
          },
          '.weiyun.WeiyunShareViewMsgReq_body': <String, dynamic>{
            'share_pwd': pwd,
            'share_key': shareKey,
          },
        },
      }),
    };
    final resp = await _dio.post(
      'https://share.weiyun.com/webapp/json/weiyunShareNoLogin/WeiyunShareView?refer=chrome_windows&g_tk=$gtk&r=${math.Random().nextDouble()}',
      data: data,
      options: Options(headers: _shareHeaders(shareKey)),
    );
    if (resp.data is Map) return Map<String, dynamic>.from(resp.data as Map);
    if (resp.data is String) {
      final decoded = jsonDecode(resp.data as String);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    }
    return <String, dynamic>{};
  }

  /// 获取微云分享目录内容（文件夹分享）。
  Future<Map<String, dynamic>> getShareDirList(
    String shareKey, {
    String pwd = '',
    required String dirKey,
    String dirName = '',
    int start = 0,
    int count = 100,
  }) async {
    await _ensureShareCookie(shareKey);
    final gtk = this.gtk;
    final data = <String, dynamic>{
      'req_header': jsonEncode(<String, dynamic>{
        'seq': DateTime.now().millisecondsSinceEpoch,
        'type': 1,
        'cmd': 12031,
        'appid': 30113,
        'version': 3,
        'major_version': 3,
        'minor_version': 3,
        'fix_version': 3,
        'user_flag': 0,
        'env_id': '',
      }),
      'req_body': jsonEncode(<String, dynamic>{
        'ReqMsg_body': <String, dynamic>{
          'ext_req_head': <String, dynamic>{
            'token_info': <String, dynamic>{
              'token_type': 0,
              'login_key_type': 27,
              'login_key_value': '',
            },
            'language_info': <String, dynamic>{'language_type': 2052},
          },
          '.weiyun.WeiyunShareDirListMsgReq_body': <String, dynamic>{
            'share_key': shareKey,
            'share_pwd': pwd,
            'dir_key': dirKey,
            'dir_name': dirName,
            'get_type': 0,
            'start': start,
            'count': count,
            'get_abstract_url': true,
          },
        },
      }),
    };
    final resp = await _dio.post(
      'https://share.weiyun.com/webapp/json/weiyunShareNoLogin/WeiyunShareDirList?refer=chrome_windows&g_tk=$gtk&r=${math.Random().nextDouble()}',
      data: data,
      options: Options(headers: _shareHeaders(shareKey)),
    );
    if (resp.data is Map) return Map<String, dynamic>.from(resp.data as Map);
    if (resp.data is String) {
      final decoded = jsonDecode(resp.data as String);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    }
    return <String, dynamic>{};
  }

  /// 获取微云分享文件下载地址。
  Future<(String url, String cookieName, String cookieValue)> getShareDownloadUrl(
    String shareKey, {
    String pwd = '',
    required String fileId,
    required String fileName,
    required int fileSize,
    required String pdirKey,
    String fileOwner = '',
  }) async {
    await _ensureShareCookie(shareKey);
    final gtk = this.gtk;
    final body = <String, dynamic>{
      'req_header': jsonEncode(<String, dynamic>{
        'seq': 1,
        'type': 1,
        'cmd': 12023,
        'appid': 30113,
        'version': 3,
        'major_version': 3,
        'minor_version': 3,
        'fix_version': 3,
        'user_flag': 0,
        'env_id': '',
      }),
      'req_body': jsonEncode(<String, dynamic>{
        'ReqMsg_body': <String, dynamic>{
          'ext_req_head': <String, dynamic>{
            'token_info': <String, dynamic>{
              'token_type': 0,
              'login_key_type': 27,
              'login_key_value': '',
            },
            'language_info': <String, dynamic>{'language_type': 2052},
          },
          '.weiyun.WeiyunSharePartDownloadMsgReq_body': <String, dynamic>{
            'os_info': 'windows',
            'browser': 'chrome',
            'share_key': shareKey,
            'pwd': pwd,
            'file_owner': fileOwner,
            'download_type': 20,
            'pack_name': fileName,
            'pdir_key': pdirKey,
            'dir_list': <dynamic>[],
            'file_list': <Map<String, dynamic>>[
              <String, dynamic>{
                'file_id': fileId,
                'file_name': fileName,
                'file_size': fileSize,
                'pdir_key': pdirKey,
              },
            ],
          },
        },
      }),
    };
    final resp = await _dio.post(
      'https://share.weiyun.com/webapp/json/weiyunShareNoLogin/WeiyunSharePartDownload?refer=chrome_windows&g_tk=$gtk&r=${math.Random().nextDouble()}',
      data: body,
      options: Options(headers: _shareHeaders(shareKey)),
    );
    Map<String, dynamic> json = <String, dynamic>{};
    if (resp.data is Map) json = Map<String, dynamic>.from(resp.data as Map);
    if (resp.data is String) {
      final decoded = jsonDecode(resp.data as String);
      if (decoded is Map) json = Map<String, dynamic>.from(decoded);
    }
    final data = (json['data'] is Map) ? json['data'] as Map<String, dynamic> : json;
    final rspBody = (data['rsp_body'] is Map) ? data['rsp_body'] as Map<String, dynamic> : <String, dynamic>{};
    final msg = (rspBody['RspMsg_body'] is Map) ? rspBody['RspMsg_body'] as Map<String, dynamic> : rspBody;
    final url = (msg['https_download_url'] ?? msg['download_url'] ?? '').toString();
    final cookieName = (msg['cookie_name'] ?? '').toString();
    final cookieValue = (msg['cookie_value'] ?? '').toString();
    return (url, cookieName, cookieValue);
  }

  Future<List<WeiyunEntry>> searchFiles(String keyword) async {
    final q = keyword.trim().toLowerCase();
    if (q.isEmpty) return [];
    final root = _rootKey;
    if (root.isEmpty) return [];
    final result = <WeiyunEntry>[];
    final queue = <(String, int)>[(root, 0)];
    final visited = <String>{};
    while (queue.isNotEmpty && result.length < 500) {
      final (key, depth) = queue.removeAt(0);
      if (!visited.add(key)) continue;
      final (entries, _) = await listEntries(key);
      for (final e in entries) {
        if (e.name.toLowerCase().contains(q)) result.add(e);
        if (e.isDir && depth < 8) queue.add((e.id, depth + 1));
      }
    }
    return result;
  }

  // ---------------- 上传 ----------------

  /// 上传文件。微云是 1MB 分块 + 多通道上传。
  Future<void> uploadFile({
    required File file,
    required String fileName,
    required String parentId,
    CancelToken? cancelToken,
    void Function(int sent, int total)? onProgress,
  }) async {
    final total = await file.length();
    final path = await getDirPath(parentId);
    final ppdirKey = path.isNotEmpty ? path.last.pdirKey : _rootParentKey;
    final hash = await _hashFile(file, cancelToken: cancelToken);

    final preData = {
      'common_upload_req': {
        'ppdir_key': ppdirKey,
        'pdir_key': parentId,
        'file_size': total,
        'filename': fileName,
        'file_exist_option': 1,
        'use_mutil_channel': true,
      },
      'upload_scr': 0,
      'channel_count': 4,
      'block_size': 1048576,
      'check_sha': hash.checkSha,
      'check_data': hash.checkData,
      'block_info_list': hash.blocks,
    };
    final preResp = await _dio.post(
      _preUploadUrl,
      data: _uploadBody('PreUpload', 247120, preData),
      options: Options(headers: _headers()),
      cancelToken: cancelToken,
    );
    final pre = _unwrap(
      preResp,
      'PreUpload',
      extraKeys: [
        'weiyunPreUploadMsgRsp_body',
        'weiyun.PreUploadMsgRsp_body',
      ],
    );
    final existed = pre['file_exist'] == true || toInt(pre['file_exist']) == 1;
    if (existed) {
      onProgress?.call(total, total);
      return;
    }
    final uploadKey = pre['upload_key']?.toString() ?? '';
    final ex = pre['ex']?.toString() ?? '';
    if (uploadKey.isEmpty) {
      throw WeiyunException('上传初始化失败：缺少 upload_key');
    }
    final rawChannels = pre['channel_list'];
    var channels = <Map<String, dynamic>>[];
    if (rawChannels is List) {
      for (final c in rawChannels) {
        if (c is Map) channels.add(Map<String, dynamic>.from(c));
      }
    }
    if (channels.isEmpty) {
      channels = [
        {'id': 1, 'offset': 0, 'len': total},
      ];
    }
    if (channels.length < 4) {
      try {
        final added = await _addChannels(
          uploadKey: uploadKey,
          ex: ex,
          origCount: channels.length,
          destCount: 4,
          cancelToken: cancelToken,
        );
        if (added.isNotEmpty) channels = added;
      } catch (_) {
        // 加通道失败时继续用现有通道。
      }
    }

    var sent = 0;
    Future<void> runChannel(Map<String, dynamic> channel) async {
      final raf = await file.open();
      try {
        var current = Map<String, dynamic>.from(channel);
        var currentEx = ex;
        while (true) {
          if (cancelToken?.isCancelled == true) return;
          var offset = toInt(current['offset']);
          var len = toInt(current['len']);
          if (len <= 0 || offset >= total) break;
          if (offset + len > total) len = total - offset;
          await raf.setPosition(offset);
          final bytes = await raf.read(len);
          if (bytes.isEmpty) break;
          final next = await _uploadPieceWithRetry(
            uploadKey: uploadKey,
            ex: currentEx,
            channelId: toInt(current['id']),
            offset: offset,
            len: bytes.length,
            bytes: bytes,
            cancelToken: cancelToken,
          );
          sent += bytes.length;
          onProgress?.call(sent, total);
          final nextEx = (next['ex'] ?? '').toString();
          if (nextEx.isNotEmpty) currentEx = nextEx;
          final state = toInt(next['upload_state']);
          final nextChannel = next['channel'];
          if (state != 1 || nextChannel is! Map) break;
          current = Map<String, dynamic>.from(nextChannel);
        }
      } finally {
        await raf.close();
      }
    }

    await Future.wait(channels.map(runChannel));
    onProgress?.call(total, total);
  }

  Future<List<Map<String, dynamic>>> _addChannels({
    required String uploadKey,
    required String ex,
    required int origCount,
    required int destCount,
    CancelToken? cancelToken,
  }) async {
    final json = jsonEncode(_uploadBody('AddChannel', 247122, {
      'upload_key': uploadKey,
      'ex': ex,
      'orig_channel_count': origCount,
      'dest_channel_count': destCount,
      'speed': 4303,
    }));
    final resp = await _uploadDio.post(
      '$_uploadUrl?cmd=247122&g_tk=$gtk',
      data: FormData.fromMap({'json': json}),
      options: Options(headers: _uploadHeaders()),
      cancelToken: cancelToken,
    );
    final data = _unwrap(
      resp,
      'AddChannel',
      extraKeys: ['weiyun.AddChannelMsgRsp_body'],
    );
    final list = data['channels'];
    if (list is! List) return [];
    return list
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<Map<String, dynamic>> _uploadPieceWithRetry({
    required String uploadKey,
    required String ex,
    required int channelId,
    required int offset,
    required int len,
    required Uint8List bytes,
    CancelToken? cancelToken,
  }) async {
    Object? last;
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        return await _uploadPiece(
          uploadKey: uploadKey,
          ex: ex,
          channelId: channelId,
          offset: offset,
          len: len,
          bytes: bytes,
          cancelToken: cancelToken,
        );
      } catch (e) {
        last = e;
        if (cancelToken?.isCancelled == true) rethrow;
        await Future<void>.delayed(Duration(milliseconds: 600 * (attempt + 1)));
      }
    }
    throw WeiyunException('上传分片失败: $last');
  }

  Future<Map<String, dynamic>> _uploadPiece({
    required String uploadKey,
    required String ex,
    required int channelId,
    required int offset,
    required int len,
    required Uint8List bytes,
    CancelToken? cancelToken,
  }) async {
    final json = jsonEncode(_uploadBody('UploadPiece', 247121, {
      'upload_key': uploadKey,
      'ex': ex,
      'channel': {'id': channelId, 'offset': offset, 'len': len},
    }));
    final form = FormData.fromMap({
      'json': json,
      'upload': MultipartFile.fromBytes(bytes, filename: 'blob'),
    });
    final resp = await _uploadDio.post(
      '$_uploadUrl?cmd=247121&g_tk=$gtk',
      data: form,
      options: Options(headers: _uploadHeaders()),
      cancelToken: cancelToken,
    );
    return _unwrap(
      resp,
      'UploadPiece',
      extraKeys: ['weiyun.UploadPieceMsgRsp_body'],
    );
  }

  Future<_WeiyunHash> _hashFile(
    File file, {
    CancelToken? cancelToken,
  }) async {
    const blockSize = 1024 * 1024;
    final total = await file.length();
    if (total == 0) {
      final empty = sha1.convert(const <int>[]).toString();
      return _WeiyunHash(
        checkSha: empty,
        checkData: '',
        blocks: [
          {'sha': empty, 'offset': 0, 'size': 0}
        ],
      );
    }
    final lastBlockSize = total % blockSize == 0 ? blockSize : total % blockSize;
    var checkBlockSize = lastBlockSize % 128;
    if (checkBlockSize == 0) checkBlockSize = 128;
    if (checkBlockSize > lastBlockSize) checkBlockSize = lastBlockSize;
    final checkBytesToHash = total - checkBlockSize;

    final wholeOut = _DigestSink();
    final wholeSink = sha1.startChunkedConversion(wholeOut);
    final checkOut = _DigestSink();
    final checkSink = sha1.startChunkedConversion(checkOut);
    final blocks = <Map<String, dynamic>>[];
    Uint8List lastBlock = Uint8List(0);

    final raf = await file.open();
    try {
      var offset = 0;
      while (offset < total) {
        if (cancelToken?.isCancelled == true) {
          throw WeiyunException('上传已取消');
        }
        final len = math.min(blockSize, total - offset);
        final bytes = await raf.read(len);
        if (bytes.isEmpty) break;
        wholeSink.add(bytes);
        final take = math.min(bytes.length, checkBytesToHash - offset);
        if (take > 0) checkSink.add(bytes.sublist(0, take));
        blocks.add({
          'sha': sha1.convert(bytes).toString(),
          'offset': offset,
          'size': bytes.length,
        });
        lastBlock = bytes;
        offset += bytes.length;
      }
    } finally {
      await raf.close();
      wholeSink.close();
      checkSink.close();
    }
    final wholeHash = wholeOut.value?.toString() ?? '';
    final checkSha = checkOut.value?.toString() ?? '';
    if (blocks.isNotEmpty && wholeHash.isNotEmpty) {
      blocks.last['sha'] = wholeHash;
    }
    final checkStart = lastBlock.length - checkBlockSize;
    final checkData = checkStart >= 0 && lastBlock.isNotEmpty
        ? base64Encode(lastBlock.sublist(checkStart))
        : '';
    return _WeiyunHash(
      checkSha: checkSha,
      checkData: checkData,
      blocks: blocks,
    );
  }
}

class _WeiyunHash {
  final String checkSha;
  final String checkData;
  final List<Map<String, dynamic>> blocks;

  _WeiyunHash({
    required this.checkSha,
    required this.checkData,
    required this.blocks,
  });
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}
