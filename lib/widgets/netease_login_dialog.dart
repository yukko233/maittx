import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:image_gallery_saver_plus/image_gallery_saver_plus.dart';
import 'package:maittx/services/song/full_audio_source_service.dart';
import 'package:maittx/services/song/netease_account_service.dart';
import 'package:qr/qr.dart';

/// 弹出网易云音乐账号登录弹窗（支持扫码登录 + 单机保存二维码相册扫码 + Cookie 导入）。
/// 登录成功返回 [NeteaseAccountProfile]，取消返回 `null`。
Future<NeteaseAccountProfile?> showNeteaseLoginDialog(BuildContext context) {
  return showModalBottomSheet<NeteaseAccountProfile?>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => const _NeteaseLoginSheet(),
  );
}

class _NeteaseLoginSheet extends StatefulWidget {
  const _NeteaseLoginSheet();

  @override
  State<_NeteaseLoginSheet> createState() => _NeteaseLoginSheetState();
}

class _NeteaseLoginSheetState extends State<_NeteaseLoginSheet>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _cookieController = TextEditingController();
  final GlobalKey _qrRepaintKey = GlobalKey();

  String? _unikey;
  String? _qrUrl;
  bool _loadingQr = true;
  bool _qrExpired = false;
  bool _submittingCookie = false;
  String _statusText = '正在生成登录二维码...';
  String? _scannedNickname;
  Timer? _pollTimer;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _refreshQrCode();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _tabController.dispose();
    _cookieController.dispose();
    super.dispose();
  }

  Future<void> _refreshQrCode() async {
    _pollTimer?.cancel();
    setState(() {
      _loadingQr = true;
      _qrExpired = false;
      _scannedNickname = null;
      _statusText = '正在生成登录二维码...';
    });

    final created = await NeteaseAccountService.instance.createQrLoginKey();
    if (!mounted) return;
    if (created == null) {
      setState(() {
        _loadingQr = false;
        _qrExpired = true;
        _statusText = '二维码获取失败，请检查网络后重试';
      });
      return;
    }

    setState(() {
      _unikey = created.unikey;
      _qrUrl = created.qrUrl;
      _loadingQr = false;
      _statusText = '请使用网易云音乐 App 扫码登录';
    });

    _pollTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      _pollOnce();
    });
  }

  Future<void> _pollOnce() async {
    final key = _unikey;
    if (key == null || !mounted) return;
    final res = await NeteaseAccountService.instance.pollQrLoginStatus(key);
    if (!mounted || _unikey != key) return;

    switch (res.state) {
      case NeteaseQrPollState.waitingScan:
        if (_statusText != res.message) {
          setState(() => _statusText = res.message);
        }
      case NeteaseQrPollState.waitingConfirm:
        setState(() {
          _scannedNickname = res.nickname;
          _statusText = res.message;
        });
      case NeteaseQrPollState.expired:
        _pollTimer?.cancel();
        setState(() {
          _qrExpired = true;
          _statusText = res.message;
        });
      case NeteaseQrPollState.authorized:
        _pollTimer?.cancel();
        FullAudioSourceService.instance.clearTransientCache();
        final acc = res.account;
        Fluttertoast.showToast(
          msg: acc != null ? '已登录网易云：${acc.nickname}' : '网易云登录成功',
        );
        Navigator.of(context).pop(acc);
      case NeteaseQrPollState.error:
        setState(() => _statusText = res.message);
    }
  }

  Future<void> _saveQrToGallery() async {
    if (kIsWeb) {
      Fluttertoast.showToast(msg: 'Web 端不支持保存到相册，请直接扫码');
      return;
    }
    try {
      final boundary =
          _qrRepaintKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) return;
      final image = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return;
      final bytes = byteData.buffer.asUint8List();
      final result = await ImageGallerySaverPlus.saveImage(
        bytes,
        quality: 100,
        name: 'maittx_netease_qr_${DateTime.now().millisecondsSinceEpoch}',
      );
      final ok = result is Map && result['isSuccess'] == true;
      Fluttertoast.showToast(
        msg: ok ? '二维码已保存到相册，打开网易云「扫一扫 → 相册」即可登录' : '保存相册失败，请授予存储/相册权限',
        toastLength: Toast.LENGTH_LONG,
      );
    } catch (e) {
      debugPrint('保存登录二维码失败: $e');
      Fluttertoast.showToast(msg: '保存失败，请直接用另一台设备扫码或使用 Cookie 登录');
    }
  }

  Future<void> _submitCookieLogin() async {
    final text = _cookieController.text.trim();
    if (text.isEmpty || _submittingCookie) return;
    FocusScope.of(context).unfocus();
    setState(() => _submittingCookie = true);

    final res = await NeteaseAccountService.instance.loginWithCookie(text);
    if (!mounted) return;
    setState(() => _submittingCookie = false);

    if (res.account == null) {
      Fluttertoast.showToast(msg: res.error ?? '登录失败');
      return;
    }
    FullAudioSourceService.instance.clearTransientCache();
    Fluttertoast.showToast(msg: '已登录网易云：${res.account!.nickname}');
    Navigator.of(context).pop(res.account);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    return Theme(
      data: ThemeData.dark(useMaterial3: true).copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFFE60026),
          brightness: Brightness.dark,
        ),
      ),
      child: Padding(
        padding: EdgeInsets.only(bottom: bottomInset),
      child: Container(
        decoration: const BoxDecoration(
          color: Color(0xFF171A23),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white24,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: const Color(0xFFE60026).withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      alignment: Alignment.center,
                      child: const Icon(
                        Icons.music_note_rounded,
                        color: Color(0xFFFF4B5C),
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '登录网易云音乐账号',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            '使用自有账号解锁 VIP 完整版高音质与同源精准歌词',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Colors.white60,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.07),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: TabBar(
                    controller: _tabController,
                    indicatorSize: TabBarIndicatorSize.tab,
                    dividerColor: Colors.transparent,
                    indicator: BoxDecoration(
                      color: const Color(0xFFE60026).withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    labelColor: Colors.white,
                    unselectedLabelColor: Colors.white60,
                    labelStyle: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                    tabs: const [
                      Tab(height: 36, text: '扫码登录（推荐）'),
                      Tab(height: 36, text: 'Cookie 登录'),
                    ],
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  height: 315,
                  child: TabBarView(
                    controller: _tabController,
                    children: [
                      _buildQrLoginTab(),
                      _buildCookieLoginTab(),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    );
  }

  Widget _buildQrLoginTab() {
    return Column(
      children: [
        RepaintBoundary(
          key: _qrRepaintKey,
          child: Container(
            width: 204,
            height: 204,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: _loadingQr
                ? const Center(child: CircularProgressIndicator())
                : _qrUrl == null
                ? Center(
                    child: TextButton.icon(
                      onPressed: _refreshQrCode,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('重新获取'),
                    ),
                  )
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      CustomPaint(painter: _QrCodePainter(_qrUrl!)),
                      if (_qrExpired)
                        GestureDetector(
                          onTap: _refreshQrCode,
                          child: Container(
                            color: Colors.white.withValues(alpha: 0.90),
                            alignment: Alignment.center,
                            child: const Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.refresh_rounded,
                                  size: 32,
                                  color: Colors.black87,
                                ),
                                SizedBox(height: 4),
                                Text(
                                  '已过期，点击刷新',
                                  style: TextStyle(
                                    color: Colors.black87,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ),
        const SizedBox(height: 12),
        Text(
          _scannedNickname != null
              ? '已识别账号：$_scannedNickname · 请在手机端确认'
              : _statusText,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            fontWeight: _scannedNickname != null
                ? FontWeight.w700
                : FontWeight.w500,
            color: _scannedNickname != null
                ? const Color(0xFF4ADE80)
                : Colors.white70,
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            FilledButton.tonalIcon(
              onPressed: _qrUrl == null ? null : _saveQrToGallery,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF282E40),
                foregroundColor: Colors.white,
                disabledBackgroundColor: Colors.white12,
                disabledForegroundColor: Colors.white38,
              ),
              icon: const Icon(Icons.save_alt_rounded, size: 17),
              label: const Text('保存相册扫码'),
            ),
            OutlinedButton.icon(
              onPressed: _refreshQrCode,
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
              ),
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('刷新二维码'),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCookieLoginTab() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '在浏览器登录 music.163.com 后，复制包含 MUSIC_U 的 Cookie 或直接粘贴 MUSIC_U 值，凭证仅加密保存在本机：',
          style: TextStyle(
            fontSize: 12,
            height: 1.45,
            color: Colors.white.withValues(alpha: 0.65),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _cookieController,
          maxLines: 5,
          minLines: 4,
          style: const TextStyle(color: Colors.white, fontSize: 12.5),
          decoration: InputDecoration(
            hintText: 'MUSIC_U=xxxx... 或直接粘贴完整 Cookie 字符串',
            hintStyle: TextStyle(
              color: Colors.white.withValues(alpha: 0.35),
              fontSize: 12,
            ),
            filled: true,
            fillColor: Colors.white.withValues(alpha: 0.07),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(14),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            OutlinedButton.icon(
              onPressed: () async {
                final data = await Clipboard.getData(Clipboard.kTextPlain);
                if (data?.text != null && data!.text!.isNotEmpty) {
                  _cookieController.text = data.text!.trim();
                }
              },
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
              ),
              icon: const Icon(Icons.paste_rounded, size: 16),
              label: const Text('粘贴'),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton(
                onPressed: _submittingCookie ? null : _submitCookieLogin,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFE60026),
                  foregroundColor: Colors.white,
                  disabledBackgroundColor: Colors.white12,
                  disabledForegroundColor: Colors.white38,
                ),
                child: _submittingCookie
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('验证并登录'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

/// 基于标准 `qr` 包渲染锐利清晰、可被手机相机秒扫的二维码。
class _QrCodePainter extends CustomPainter {
  final QrImage _qrImage;

  _QrCodePainter(String data)
    : _qrImage = QrImage(
        QrCode(
          payload: QrPayload.fromString(data),
          errorCorrectLevel: QrErrorCorrectLevel.medium,
        ),
      );

  @override
  void paint(Canvas canvas, Size size) {
    final count = _qrImage.moduleCount;
    if (count <= 0) return;
    final moduleSize = size.width / count;
    final paint = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.fill
      ..isAntiAlias = false;

    for (int row = 0; row < count; row++) {
      for (int col = 0; col < count; col++) {
        if (_qrImage.isDark(row, col)) {
          canvas.drawRect(
            Rect.fromLTWH(
              col * moduleSize,
              row * moduleSize,
              moduleSize + 0.35,
              moduleSize + 0.35,
            ),
            paint,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _QrCodePainter oldDelegate) => false;
}
