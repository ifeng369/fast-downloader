import 'package:flutter/material.dart';

/// 网盘品牌标识。这里用一个枚举统一指代各接入的网盘，
/// 方便在「网盘」首页与「我的」页复用官方彩色 logo。
enum NetdiskProvider { quark, uc, xunlei, netdisk123, c139, aliyun, tianyi }

/// 官方彩色 logo 展示组件：白底图 + 圆角裁切。
/// 白色背景通过叠加一层白色打底，避免透明底 logo 透出卡片底色。
class NetdiskLogo extends StatelessWidget {
  final NetdiskProvider provider;
  final double size;
  final double radius;

  const NetdiskLogo({
    super.key,
    required this.provider,
    this.size = 40,
    this.radius = 12,
  });

  String get _asset {
    switch (provider) {
      case NetdiskProvider.quark:
        return 'assets/icons/quark.png';
      case NetdiskProvider.uc:
        return 'assets/icons/uc.png';
      case NetdiskProvider.xunlei:
        return 'assets/icons/xunlei.png';
      case NetdiskProvider.netdisk123:
        return 'assets/icons/netdisk123.png';
      case NetdiskProvider.c139:
      case NetdiskProvider.aliyun:
      case NetdiskProvider.tianyi:
        return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    if (provider == NetdiskProvider.tianyi) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF2D8CFF), Color(0xFF1A5FD0)],
          ),
          borderRadius: BorderRadius.circular(radius),
        ),
        alignment: Alignment.center,
        child: Text(
          '天翼',
          style: TextStyle(
            color: Colors.white,
            fontSize: size * 0.27,
            fontWeight: FontWeight.w700,
            height: 1,
          ),
        ),
      );
    }
    if (provider == NetdiskProvider.aliyun) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFFF7A45), Color(0xFF6C5CE7)],
          ),
          borderRadius: BorderRadius.circular(radius),
        ),
        alignment: Alignment.center,
        child: Text(
          '阿里',
          style: TextStyle(
            color: Colors.white,
            fontSize: size * 0.27,
            fontWeight: FontWeight.w700,
            height: 1,
          ),
        ),
      );
    }
    if (provider == NetdiskProvider.c139) {
      return Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1677FF), Color(0xFF0A4FCC)],
          ),
          borderRadius: BorderRadius.circular(radius),
        ),
        alignment: Alignment.center,
        child: Text(
          '139',
          style: TextStyle(
            color: Colors.white,
            fontSize: size * 0.34,
            fontWeight: FontWeight.w700,
            height: 1,
          ),
        ),
      );
    }
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Image.asset(
          _asset,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
    );
  }
}