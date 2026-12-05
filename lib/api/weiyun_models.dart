import '../utils/types.dart';

/// 腾讯微云用户信息（DiskUserInfoGet 返回）。
class WeiyunUser {
  final String uin;
  final String nickName;
  final int usedSpace;
  final int totalSpace;
  final String rootDirKey;
  final String mainDirKey;

  WeiyunUser({
    required this.uin,
    required this.nickName,
    required this.usedSpace,
    required this.totalSpace,
    required this.rootDirKey,
    required this.mainDirKey,
  });

  factory WeiyunUser.fromJson(Map<String, dynamic> json) {
    return WeiyunUser(
      uin: json['uin']?.toString() ?? '',
      nickName: json['nick_name']?.toString() ?? '',
      usedSpace: toInt(json['used_space']),
      totalSpace: toInt(json['total_space']),
      rootDirKey: json['root_dir_key']?.toString() ?? '',
      mainDirKey: json['main_dir_key']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson() => {
        'uin': uin,
        'nick_name': nickName,
        'used_space': usedSpace,
        'total_space': totalSpace,
        'root_dir_key': rootDirKey,
        'main_dir_key': mainDirKey,
      };

  String get label => nickName.isNotEmpty ? nickName : '腾讯微云';
}

/// 腾讯微云文件 / 文件夹。
///
/// [pdirKey] 是条目所在目录的 key，[ppdirKey] 是所在目录的父目录 key，
/// 用于删除 / 移动 / 重命名时构造 ppdir_key / pdir_key。
class WeiyunEntry {
  final String id;
  final String name;
  final bool isDir;
  final int size;
  final String sha;
  final int mtime;
  final String pdirKey;
  final String ppdirKey;

  WeiyunEntry({
    required this.id,
    required this.name,
    required this.isDir,
    required this.size,
    required this.sha,
    required this.mtime,
    required this.pdirKey,
    required this.ppdirKey,
  });

  factory WeiyunEntry.folder(
    Map<String, dynamic> json, {
    required String pdirKey,
    required String ppdirKey,
  }) {
    return WeiyunEntry(
      id: json['dir_key']?.toString() ?? '',
      name: json['dir_name']?.toString() ?? '',
      isDir: true,
      size: 0,
      sha: '',
      mtime: toInt(json['dir_mtime']),
      pdirKey: pdirKey,
      ppdirKey: ppdirKey,
    );
  }

  factory WeiyunEntry.file(
    Map<String, dynamic> json, {
    required String pdirKey,
    required String ppdirKey,
  }) {
    return WeiyunEntry(
      id: json['file_id']?.toString() ?? '',
      name: json['filename']?.toString() ?? '',
      isDir: false,
      size: toInt(json['file_size']),
      sha: json['file_sha']?.toString() ?? '',
      mtime: toInt(json['file_mtime']),
      pdirKey: pdirKey,
      ppdirKey: ppdirKey,
    );
  }

  String get fileExt {
    final i = name.lastIndexOf('.');
    return i <= 0 || i == name.length - 1 ? '' : name.substring(i + 1);
  }

  Map<String, dynamic> get folderParam => {
        'ppdir_key': ppdirKey,
        'pdir_key': pdirKey,
        'dir_key': id,
        'dir_name': name,
      };

  Map<String, dynamic> get fileParam => {
        'ppdir_key': ppdirKey,
        'pdir_key': pdirKey,
        'file_id': id,
        'filename': name,
      };
}

/// 微云下载直链（DiskFileBatchDownload 返回）。
class WeiyunDownloadInfo {
  final String fileId;
  final String fileName;
  final String url;
  final String cookieName;
  final String cookieValue;
  final int size;

  WeiyunDownloadInfo({
    required this.fileId,
    required this.fileName,
    required this.url,
    required this.cookieName,
    required this.cookieValue,
    required this.size,
  });

  factory WeiyunDownloadInfo.fromJson(
    Map<String, dynamic> json, {
    String? fallbackFileId,
    String? fallbackFileName,
    int? fallbackSize,
  }) {
    return WeiyunDownloadInfo(
      fileId: json['file_id']?.toString() ?? fallbackFileId ?? '',
      fileName:
          json['filename']?.toString() ?? fallbackFileName ?? '',
      url: (json['download_url'] ?? json['https_download_url'] ?? '')
          .toString(),
      cookieName: json['cookie_name']?.toString() ?? '',
      cookieValue: json['cookie_value']?.toString() ?? '',
      size: toInt(json['file_size']) == 0
          ? (fallbackSize ?? 0)
          : toInt(json['file_size']),
    );
  }

  /// 下载时只需要回传接口给的这一条 Cookie；为空时回退到完整账号 Cookie。
  String get downloadCookie => cookieName.isNotEmpty && cookieValue.isNotEmpty
      ? '$cookieName=$cookieValue'
      : '';
}

/// LibDirPathGet 返回的路径节点。
class WeiyunPathItem {
  final String pdirKey;
  final String dirKey;
  final String name;

  WeiyunPathItem({
    required this.pdirKey,
    required this.dirKey,
    required this.name,
  });

  factory WeiyunPathItem.fromJson(Map<String, dynamic> json) {
    return WeiyunPathItem(
      pdirKey: json['pdir_key']?.toString() ?? '',
      dirKey: json['dir_key']?.toString() ?? '',
      name: json['dir_name']?.toString() ?? '',
    );
  }
}
