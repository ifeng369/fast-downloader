import 'package:flutter/material.dart';

import '../../state/share_inbox.dart';

/// 返回网盘列表：切到「网盘」标签页，并弹出所有网盘内的路由。
void goToDriveHub(BuildContext context) {
  ShareInbox.tabRequest.value = 1;
  Navigator.of(context).popUntil((route) => route.isFirst);
}
