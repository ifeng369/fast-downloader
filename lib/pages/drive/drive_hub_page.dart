import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../state/aliyun_state.dart';
import '../../state/app_state.dart';
import '../../state/c139_state.dart';
import '../../state/tianyi_state.dart';
import '../../state/netdisk123_state.dart';
import '../../state/uc_state.dart';
import '../../state/weiyun_state.dart';
import '../../state/xunlei_state.dart';
import '../../theme/app_theme.dart';
import '../../widgets/miuix_common.dart';
import '../../widgets/netdisk_logo.dart';
import '../../widgets/page_title_sliver.dart';
import '../../widgets/storage_capacity.dart';
import '../login/aliyun_login_page.dart';
import '../login/c139_login_page.dart';
import '../login/tianyi_login_page.dart';
import '../login/login_page.dart';
import '../login/netdisk123_login_page.dart';
import '../login/uc_login_page.dart';
import '../login/weiyun_login_page.dart';
import '../login/xunlei_login_page.dart';
import 'aliyun_drive_page.dart';
import 'c139_drive_page.dart';
import 'tianyi_drive_page.dart';
import 'drive_page.dart';
import 'netdisk123_accounts_page.dart';
import 'uc_drive_page.dart';
import 'weiyun_drive_page.dart';
import 'xunlei_drive_page.dart';

class DriveHubPage extends StatelessWidget {
  const DriveHubPage({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        AppState.I,
        UcState.I,
        XunleiState.I,
        Netdisk123State.I,
        C139State.I,
        AliyunState.I,
        TianyiState.I,
        WeiyunState.I,
      ]),
      builder: (context, _) {
        final colors = MiuixTheme.of(context).colors;
        return SafeArea(
          top: true,
          child: CustomScrollView(
            slivers: <Widget>[
              PageTitleSliver(
                title: MiuixText('网盘',
                    color: colors.onSurfaceContainer,
                    fontSize: 30,
                    fontWeight: FontWeight.w400),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                sliver: SliverList(
                  delegate: SliverChildListDelegate(<Widget>[
                    _buildQuarkCard(context),
                    const SizedBox(height: 14),
                    _buildUcCard(context),
                    const SizedBox(height: 14),
                    _buildXunleiCard(context),
                    const SizedBox(height: 14),
                    _buildNetdisk123Card(context),
                    const SizedBox(height: 14),
                    _buildC139Card(context),
                    const SizedBox(height: 14),
                    _buildAliyunCard(context),
                    const SizedBox(height: 14),
                    _buildTianyiCard(context),
                    const SizedBox(height: 14),
                    _buildWeiyunCard(context),
                  ]),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildQuarkCard(BuildContext context) {
    final app = AppState.I;
    final logged = app.isLoggedIn;
    final nickname = app.user?.nickname ?? '';
    return _DriveCard(
      iconWidget: const NetdiskLogo(
          provider: NetdiskProvider.quark, size: 52, radius: 14),
      title: '夸克网盘',
      subtitle: logged ? (nickname.isNotEmpty ? '$nickname · 已连接' : '已连接') : '未登录，点击登录',
      statusColor: logged ? AppColors.green : MiuixTheme.of(context).colors.onSurfaceSecondary,
      trailing: logged && app.user != null && app.user!.totalSize > 0
          ? Padding(
              padding: const EdgeInsets.only(top: 8),
              child: StorageCapacityRow(totalSize: app.user!.totalSize, usedSize: app.user!.usedSize),
            )
          : null,
      onTap: () {
        if (!logged) {
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LoginPage()));
          return;
        }
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DrivePage()));
      },
    );
  }

  Widget _buildUcCard(BuildContext context) {
    final uc = UcState.I;
    final logged = uc.isLoggedIn;
    final label = uc.user?.label ?? '';
    return _DriveCard(
      iconWidget: const NetdiskLogo(
          provider: NetdiskProvider.uc, size: 52, radius: 14),
      title: 'UC 网盘',
      subtitle: logged ? (label.isNotEmpty ? '$label · 已连接' : '已连接') : '未登录，点击登录',
      statusColor: logged ? AppColors.green : MiuixTheme.of(context).colors.onSurfaceSecondary,
      onTap: () {
        if (!logged) {
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => const UcLoginPage()));
          return;
        }
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const UcDrivePage()));
      },
      onLongPress: logged
          ? () async {
              final ok = await confirmMiuix(
                context,
                title: '退出 UC 网盘',
                content: '确定退出登录吗？退出后需要重新粘贴 Cookie。',
                confirmText: '退出',
                danger: true,
              );
              if (ok == true) await UcState.I.logout();
            }
          : null,
    );
  }

  Widget _buildXunleiCard(BuildContext context) {
    final x = XunleiState.I;
    final logged = x.isLoggedIn;
    final account = x.username ?? '';
    return _DriveCard(
      iconWidget: const NetdiskLogo(
          provider: NetdiskProvider.xunlei, size: 52, radius: 14),
      title: '迅雷云盘',
      subtitle: logged ? (account.isNotEmpty ? '$account · 已连接' : '已连接') : '未登录，点击登录',
      statusColor: logged ? AppColors.green : MiuixTheme.of(context).colors.onSurfaceSecondary,
      trailing: logged && x.hasQuota
          ? Padding(
              padding: const EdgeInsets.only(top: 8),
              child: StorageCapacityRow(totalSize: x.totalSize, usedSize: x.usedSize),
            )
          : null,
      onTap: () {
        if (!logged) {
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => const XunleiLoginPage()));
          return;
        }
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const XunleiDrivePage()));
      },
      onLongPress: logged
          ? () async {
              final ok = await confirmMiuix(
                context,
                title: '退出迅雷云盘',
                content: '确定退出账号${account.isEmpty ? '' : '「$account」'}吗？',
                confirmText: '退出',
                danger: true,
              );
              if (ok == true) await XunleiState.I.logout();
            }
          : null,
    );
  }

  Widget _buildNetdisk123Card(BuildContext context) {
    final n = Netdisk123State.I;
    final logged = n.isLoggedIn;
    final count = n.accounts.length;
    final activeName = n.active?.username ?? n.username ?? '';
    final subtitle = !logged
        ? '未登录，点击登录'
        : count > 1
            ? '已登录 $count 个账号 · 点击选择账号进入'
            : (activeName.isNotEmpty ? '$activeName · 点击选择账号进入' : '已登录 · 点击选择账号');
    return _DriveCard(
      iconWidget: const NetdiskLogo(
          provider: NetdiskProvider.netdisk123, size: 52, radius: 14),
      title: '123 网盘',
      subtitle: subtitle,
      statusColor: logged ? AppColors.green : MiuixTheme.of(context).colors.onSurfaceSecondary,
      trailing: logged && n.hasQuota
          ? Padding(
              padding: const EdgeInsets.only(top: 8),
              child: StorageCapacityRow(totalSize: n.totalSize, usedSize: n.usedSize),
            )
          : null,
      onTap: () {
        if (!logged) {
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => const Netdisk123LoginPage()));
          return;
        }
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const Netdisk123AccountsPage()));
      },
    );
  }

  Widget _buildAliyunCard(BuildContext context) {
    final s = AliyunState.I;
    final logged = s.isLoggedIn;
    final name = s.username;
    return _DriveCard(
      iconWidget: const NetdiskLogo(
          provider: NetdiskProvider.aliyun, size: 52, radius: 14),
      title: '阿里云盘',
      subtitle: logged ? (name.isNotEmpty ? '$name · 已连接' : '已连接') : '未登录，点击登录',
      statusColor:
          logged ? AppColors.green : MiuixTheme.of(context).colors.onSurfaceSecondary,
      onTap: () {
        if (!logged) {
          Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const AliyunLoginPage()));
          return;
        }
        Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const AliyunDrivePage()));
      },
      onLongPress: logged
          ? () async {
              final ok = await confirmMiuix(
                context,
                title: '退出阿里云盘',
                content: '确定退出账号「$name」吗？',
                confirmText: '退出',
                danger: true,
              );
              if (ok == true) await AliyunState.I.logout();
            }
          : null,
    );
  }

  Widget _buildWeiyunCard(BuildContext context) {
    final s = WeiyunState.I;
    final logged = s.isLoggedIn;
    final name = s.username;
    return _DriveCard(
      iconWidget: const NetdiskLogo(
          provider: NetdiskProvider.weiyun, size: 52, radius: 14),
      title: '腾讯微云',
      subtitle: logged ? (name.isNotEmpty ? '$name · 已登录' : '已登录') : '未登录，点击登录',
      statusColor:
          logged ? AppColors.green : MiuixTheme.of(context).colors.onSurfaceSecondary,
      onTap: () {
        if (!logged) {
          Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const WeiyunLoginPage()));
          return;
        }
        Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const WeiyunDrivePage()));
      },
      onLongPress: logged
          ? () async {
              final ok = await confirmMiuix(
                context,
                title: '退出腾讯微云',
                content: '确定退出账号「$name」？',
                confirmText: '退出',
                danger: true,
              );
              if (ok == true) await WeiyunState.I.logout();
            }
          : null,
    );
  }

  Widget _buildTianyiCard(BuildContext context) {
    final s = TianyiState.I;
    final logged = s.isLoggedIn;
    final name = s.username;
    return _DriveCard(
      iconWidget: const NetdiskLogo(
          provider: NetdiskProvider.tianyi, size: 52, radius: 14),
      title: '天翼云盘',
      subtitle: logged ? (name.isNotEmpty ? '$name · 已登录' : '已登录') : '未登录，点击登录',
      statusColor: logged ? AppColors.green : MiuixTheme.of(context).colors.onSurfaceSecondary,
      onTap: () {
        if (!logged) {
          Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const TianyiLoginPage()));
          return;
        }
        Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const TianyiDrivePage()));
      },
      onLongPress: logged
          ? () async {
              final ok = await confirmMiuix(
                context,
                title: '退出天翼云盘',
                content: '确定退出账号“$name”吗？',
                confirmText: '退出',
                danger: true,
              );
              if (ok == true) await TianyiState.I.logout();
            }
          : null,
    );
  }

  Widget _buildC139Card(BuildContext context) {
    final s = C139State.I;
    final logged = s.isLoggedIn;
    final name = s.username;
    return _DriveCard(
      iconWidget: const NetdiskLogo(
          provider: NetdiskProvider.c139, size: 52, radius: 14),
      title: '移动云盘',
      subtitle: logged ? (name.isNotEmpty ? '$name · 已连接' : '已连接') : '未登录，点击登录',
      statusColor: logged ? AppColors.green : MiuixTheme.of(context).colors.onSurfaceSecondary,
      onTap: () {
        if (!logged) {
          Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const C139LoginPage()));
          return;
        }
        Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const C139DrivePage()));
      },
      onLongPress: logged
          ? () async {
              final ok = await confirmMiuix(
                context,
                title: '退出移动云盘',
                content: '确定退出账号「$name」吗？',
                confirmText: '退出',
                danger: true,
              );
              if (ok == true) await C139State.I.logout();
            }
          : null,
    );
  }
}

class _DriveCard extends StatelessWidget {
  final Widget iconWidget;
  final String title;
  final String subtitle;
  final Color statusColor;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget? trailing;

  const _DriveCard({
    required this.iconWidget,
    required this.title,
    required this.subtitle,
    required this.statusColor,
    required this.onTap,
    this.onLongPress,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    final titleWidget = MiuixText(title,
        color: colors.onSurfaceContainer, fontSize: 16, fontWeight: FontWeight.w700);
    final subtitleWidget = MiuixText(subtitle,
        maxLines: 1, overflow: TextOverflow.ellipsis, color: statusColor, fontSize: 12);
    final iconBox = iconWidget;
    final chevron = MiuixIcon(
        icon: Icons.chevron_right_rounded,
        tint: colors.onSurfaceSecondary,
        size: 22);
    return AppCard(
      colors: appListCardColors(context),
      onPressed: onTap,
      onLongPress: onLongPress,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            iconBox,
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                titleWidget,
                const SizedBox(height: 4),
                subtitleWidget,
                if (trailing != null) ...[const SizedBox(height: 10), trailing!],
              ]),
            ),
            chevron,
          ],
        ),
      ),
    );
  }
}
