import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'dart:io';
import 'package:maittx/widgets/image_picker_widget.dart';

class UserInfoCard extends StatelessWidget {
  final String? avatarUrl;
  final String? userName;
  final String? userId;
  final int? rating;
  final Color cardColor;
  final bool? isLogin;
  final String? localAvatarPath;
  final Function(String)? onAvatarChanged;
  final VoidCallback? onLogout;
  final ButtonStyle? logoutButtonStyle;
  final int? totalPlayCount;
  final int? currentPlayCount;
  final String? lastLoginTime;
  final String? lastLoginVersion;
  final String? lastLoginArea;
  final String? registerDate;
  final String? registerVersion;
  final int? banState;
  final bool showExtraInfo;
  final VoidCallback? onToggleDetails;
  final bool isExpanded;

  const UserInfoCard({
    super.key,
    this.avatarUrl,
    this.userName,
    this.userId,
    this.rating,
    required this.cardColor,
    this.isLogin,
    this.localAvatarPath,
    this.onAvatarChanged,
    this.onLogout,
    this.logoutButtonStyle,
    this.totalPlayCount,
    this.currentPlayCount,
    this.lastLoginTime,
    this.lastLoginVersion,
    this.lastLoginArea,
    this.registerDate,
    this.registerVersion,
    this.banState,
    this.showExtraInfo = true,
    this.onToggleDetails,
    this.isExpanded = true,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 8,
      shadowColor: cardColor.withValues(alpha: 0.3),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              cardColor.withValues(alpha: 0.98),
              cardColor.withValues(alpha: 0.85),
              cardColor.withValues(alpha: 0.75),
            ],
            stops: const [0.0, 0.6, 1.0],
          ),
          boxShadow: [
            BoxShadow(
              color: cardColor.withValues(alpha: 0.2),
              blurRadius: 20,
              offset: const Offset(0, 8),
              spreadRadius: -4,
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.1),
              blurRadius: 8,
              offset: const Offset(0, 4),
              spreadRadius: -2,
            ),
          ],
        ),
        child: Stack(
          children: [
            // 背景装饰
            Positioned(
              right: -40,
              bottom: -40,
              child: Icon(
                Icons.music_note,
                size: 180,
                color: Colors.white.withValues(alpha: 0.03),
              ),
            ),
            // 顶部光晕效果
            Positioned(
              top: -60,
              right: -60,
              child: Container(
                width: 120,
                height: 120,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      Colors.white.withValues(alpha: 0.1),
                      Colors.white.withValues(alpha: 0),
                    ],
                    stops: const [0.0, 1.0],
                  ),
                ),
              ),
            ),
            // 主要内容
            Padding(
              padding: const EdgeInsets.all(20.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 头像区域
                      Hero(
                        tag: 'user_avatar_${userId ?? "default"}',
                        child: GestureDetector(
                          onTap:
                              onAvatarChanged == null
                                  ? null
                                  : () async {
                                    if (onAvatarChanged != null) {
                                      final String? croppedImagePath =
                                          await ImagePickerWidget.pickAndCropImage(
                                            context,
                                          );
                                      if (croppedImagePath != null) {
                                        onAvatarChanged!(croppedImagePath);
                                      }
                                    }
                                  },
                          child: Container(
                            width: 72,
                            height: 72,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.3),
                                width: 2,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.2),
                                  blurRadius: 12,
                                  offset: const Offset(0, 4),
                                  spreadRadius: -2,
                                ),
                                BoxShadow(
                                  color: Colors.white.withValues(alpha: 0.1),
                                  blurRadius: 8,
                                  offset: const Offset(-2, -2),
                                  spreadRadius: -2,
                                ),
                              ],
                            ),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Stack(
                                children: [
                                  if (localAvatarPath != null &&
                                      localAvatarPath!.isNotEmpty)
                                    Image.file(
                                      File(localAvatarPath!),
                                      width: 72,
                                      height: 72,
                                      fit: BoxFit.cover,
                                      errorBuilder: (
                                        context,
                                        error,
                                        stackTrace,
                                      ) {
                                        debugPrint('加载本地头像失败: $error');
                                        return _buildDefaultAvatar(72, 72);
                                      },
                                    )
                                  else
                                    _buildDefaultAvatar(72, 72),
                                  if (onAvatarChanged != null)
                                    Positioned(
                                      right: 0,
                                      bottom: 0,
                                      child: Container(
                                        padding: const EdgeInsets.all(4),
                                        decoration: BoxDecoration(
                                          color: Colors.black.withValues(
                                            alpha: 0.6,
                                          ),
                                          borderRadius: const BorderRadius.only(
                                            topLeft: Radius.circular(8),
                                            bottomRight: Radius.circular(12),
                                          ),
                                        ),
                                        child: Icon(
                                          Icons.camera_alt,
                                          size: 16,
                                          color: Colors.white.withValues(
                                            alpha: 0.9,
                                          ),
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 20),
                      // 用户信息区域
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 用户名
                            Text(
                              userName ?? 'maimai',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 24,
                                fontWeight: FontWeight.bold,
                                letterSpacing: 0.5,
                                shadows: [
                                  Shadow(
                                    color: Colors.black26,
                                    offset: Offset(0, 1),
                                    blurRadius: 2,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            // Rating信息
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      colors: [
                                        Colors.amber[300]!.withValues(
                                          alpha: 0.25,
                                        ),
                                        Colors.amber[300]!.withValues(
                                          alpha: 0.15,
                                        ),
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: Colors.amber[300]!.withValues(
                                        alpha: 0.4,
                                      ),
                                      width: 1,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.amber[300]!.withValues(
                                          alpha: 0.1,
                                        ),
                                        blurRadius: 8,
                                        offset: const Offset(0, 2),
                                        spreadRadius: -2,
                                      ),
                                    ],
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.star_rounded,
                                        size: 16,
                                        color: Colors.amber[300],
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        'RATING: ${rating?.toInt() ?? 0}',
                                        style: TextStyle(
                                          color: Colors.amber[300],
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                          shadows: [
                                            Shadow(
                                              color: Colors.black.withValues(
                                                alpha: 0.1,
                                              ),
                                              offset: const Offset(0, 1),
                                              blurRadius: 2,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const Spacer(),
                                if (onToggleDetails != null) ...[
                                  Container(
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(
                                        alpha: 0.08,
                                      ),
                                      borderRadius: BorderRadius.circular(16),
                                    ),
                                    child: Material(
                                      color: Colors.transparent,
                                      borderRadius: BorderRadius.circular(16),
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(16),
                                        splashColor: Colors.white.withValues(
                                          alpha: 0.1,
                                        ),
                                        highlightColor: Colors.white.withValues(
                                          alpha: 0.05,
                                        ),
                                        onTap: onToggleDetails,
                                        child: Padding(
                                          padding: const EdgeInsets.all(6.0),
                                          child: TweenAnimationBuilder<double>(
                                            tween: Tween<double>(
                                              begin: isExpanded ? 0.0 : 0.5,
                                              end: isExpanded ? 0.5 : 0.0,
                                            ),
                                            duration: const Duration(
                                              milliseconds: 300,
                                            ),
                                            curve: Curves.easeOutCubic,
                                            builder: (context, value, child) {
                                              return Transform.rotate(
                                                angle: value * 3.14159,
                                                child: Icon(
                                                  Icons.expand_more,
                                                  color: Colors.white
                                                      .withValues(alpha: 0.9),
                                                  size: 20,
                                                ),
                                              );
                                            },
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            AnimatedSize(
                              duration: const Duration(milliseconds: 300),
                              curve: Curves.easeOutCubic,
                              child: SizedBox(
                                width: double.infinity,
                                child:
                                    showExtraInfo
                                        ? Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            const SizedBox(height: 12),
                                            AnimatedOpacity(
                                              duration: const Duration(
                                                milliseconds: 250,
                                              ),
                                              opacity:
                                                  showExtraInfo ? 1.0 : 0.0,
                                              child: _buildInfoWrap(context),
                                            ),
                                          ],
                                        )
                                        : const SizedBox.shrink(),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (onLogout != null) ...[
                    const SizedBox(height: 20),
                    Container(
                      height: 1,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Colors.white.withValues(alpha: 0.1),
                            Colors.white.withValues(alpha: 0.05),
                            Colors.white.withValues(alpha: 0.1),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    // 底部操作栏：ID和退出登录按钮
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        // ID信息（默认全码，长按显示，再次长按复制，短按恢复打码）
                        (() {
                          bool showPlain = false;
                          return StatefulBuilder(
                            builder: (context, setLocalState) {
                              final String? id = userId;
                              final String display =
                                  (id == null || id.isEmpty)
                                      ? '未绑定'
                                      : (showPlain ? id : '*' * id.length);
                              Future<void> handleLongPress() async {
                                if (id == null || id.isEmpty) return;
                                if (!showPlain) {
                                  setLocalState(() {
                                    showPlain = true;
                                  });
                                } else {
                                  await Clipboard.setData(
                                    ClipboardData(text: id),
                                  );
                                  Fluttertoast.showToast(msg: '已复制MAID');
                                }
                              }

                              void handleTap() {
                                if (!showPlain) return;
                                setLocalState(() {
                                  showPlain = false;
                                });
                              }

                              return InkWell(
                                onTap: handleTap,
                                onLongPress: handleLongPress,
                                borderRadius: BorderRadius.circular(6),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.person_outline,
                                      size: 14,
                                      color: Colors.white.withValues(
                                        alpha: 0.5,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      'ID: $display',
                                      style: TextStyle(
                                        color: Colors.white.withValues(
                                          alpha: 0.5,
                                        ),
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          );
                        })(),
                        // 退出登录按钮
                        Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: () {
                              showDialog(
                                context: context,
                                builder:
                                    (context) => AlertDialog(
                                      title: Row(
                                        children: [
                                          Icon(
                                            Icons.logout,
                                            color: Colors.red[400],
                                            size: 24,
                                          ),
                                          const SizedBox(width: 8),
                                          const Text('确认登出'),
                                        ],
                                      ),
                                      content: const Text('确定要退出当前账户吗？'),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed:
                                              () => Navigator.of(context).pop(),
                                          child: const Text('取消'),
                                        ),
                                        FilledButton(
                                          onPressed: () {
                                            onLogout!();
                                            Navigator.of(context).pop();
                                          },
                                          style:
                                              logoutButtonStyle ??
                                              FilledButton.styleFrom(
                                                backgroundColor:
                                                    Colors.red[400],
                                              ),
                                          child: const Text('确认'),
                                        ),
                                      ],
                                    ),
                              );
                            },
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [
                                    Colors.red[400]!.withValues(alpha: 0.2),
                                    Colors.red[400]!.withValues(alpha: 0.15),
                                  ],
                                ),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: Colors.red[400]!.withValues(
                                    alpha: 0.4,
                                  ),
                                  width: 1,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.red[400]!.withValues(
                                      alpha: 0.15,
                                    ),
                                    blurRadius: 8,
                                    offset: const Offset(0, 2),
                                    spreadRadius: -2,
                                  ),
                                ],
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.logout_rounded,
                                    size: 16,
                                    color: Colors.red[400],
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    '退出登录',
                                    style: TextStyle(
                                      color: Colors.red[400],
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      shadows: [
                                        Shadow(
                                          color: Colors.black.withValues(
                                            alpha: 0.1,
                                          ),
                                          offset: const Offset(0, 1),
                                          blurRadius: 2,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // 末尾保留：无额外方法

  // 评分徽章复杂渲染（未使用）

  // 构建默认头像
  Widget _buildDefaultAvatar(double width, double height) {
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.blue.withValues(alpha: 0.7),
            Colors.purple.withValues(alpha: 0.7),
          ],
        ),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(
        Icons.person,
        size: width * 0.6,
        color: Colors.white.withValues(alpha: 0.9),
      ),
    );
  }

  // 构建信息展示
  Widget _buildInfoWrap(BuildContext context) {
    String mapAccountState(int? state) {
      switch (state) {
        case 0:
          return '正常';
        case 1:
          return 'bs1';
        case 2:
          return 'bs2';
        default:
          return '未知状态.$state';
      }
    }

    bool shouldShowRecentLogin(String? time) {
      if (time == null) return false;
      return !time.startsWith('1970-01-01');
    }

    final List<_InfoItem> infoItems = [
      _InfoItem(
        label: '游玩次数',
        value:
            '${(currentPlayCount ?? '--').toString()} | ${(totalPlayCount ?? '--').toString()}',
      ),
      if (shouldShowRecentLogin(lastLoginTime))
        _InfoItem(label: '最近登录', value: lastLoginTime!),
      if (registerDate != null &&
          registerDate!.isNotEmpty &&
          !registerDate!.startsWith('1970-01-01'))
        _InfoItem(label: '入坑日期', value: registerDate!),
      _InfoItem(label: '最近版本', value: lastLoginVersion ?? '--'),
      _InfoItem(label: '最近地区', value: lastLoginArea ?? '--'),
      _InfoItem(label: '注册版本', value: registerVersion ?? '--'),
      _InfoItem(label: '帐号状态', value: mapAccountState(banState)),
    ];

    return Wrap(
      spacing: 8,
      runSpacing: 4,
      children:
          infoItems
              .map(
                (item) => Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${item.label}: ${item.value}',
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              )
              .toList(),
    );
  }
}

class _InfoItem {
  final String label;
  final String? value;
  _InfoItem({required this.label, required this.value});
}
