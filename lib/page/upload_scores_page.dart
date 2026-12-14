import 'package:maittx/page/responsive_layout.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:maittx/models/score_source.dart';
import 'package:maittx/services/network/proxy_service.dart';
import 'package:maittx/services/network/diving_fish_upload_service.dart';
import 'package:maittx/services/network/lxns_score_service.dart';
import 'package:maittx/services/network/score_data_service.dart';
import 'package:maittx/services/song/song_service.dart';
import 'package:maittx/models/user_info.dart';

/// 上传阶段
enum _UploadStage {
  idle,
  checkingCa,
  requestingPermission,
  startingVpn,
  waitingWechat,
  capturing,
  uploading,
  done,
  error,
}

class UploadScoresPage extends StatefulWidget {
  const UploadScoresPage({super.key});

  @override
  State<UploadScoresPage> createState() => _UploadScoresPageState();
}

class _UploadScoresPageState extends State<UploadScoresPage> {
  final ProxyService _proxyService = ProxyService();
  final DivingFishUploadService _uploadService = DivingFishUploadService();
  final LxnsScoreService _lxnsScoreService = LxnsScoreService();
  final ScoreDataService _scoreDataService = ScoreDataService();
  final SongService _songService = SongService();
  final UserInfo _userInfo = UserInfo();

  _UploadStage _stage = _UploadStage.idle;
  String _statusMessage = '准备中...';
  String _errorMessage = '';
  String _warningMessage = '';
  List<Map<String, dynamic>> _capturedRecords = [];
  Set<ScoreSource> _targets = {};
  bool _credentialsLoaded = false;

  StreamSubscription<ProxyProgressEvent>? _progressSubscription;

  @override
  void initState() {
    super.initState();
    _loadCredentials();
  }

  Future<void> _loadCredentials() async {
    await _userInfo.loadFromStorage();
    final available = <ScoreSource>{
      if (_userInfo.hasDivingFishImportToken()) ScoreSource.divingFish,
      if (_userInfo.hasLxnsApiToken()) ScoreSource.lxns,
    };
    final preferred = _userInfo.scoreSource;
    if (mounted) {
      setState(() {
        _targets = available.contains(preferred) ? {preferred} : available;
        _credentialsLoaded = true;
      });
    }
  }

  @override
  void dispose() {
    _progressSubscription?.cancel();
    super.dispose();
  }

  /// 执行完整的上传流程
  Future<void> _startUploadFlow() async {
    try {
      await _userInfo.loadFromStorage();
      if (_targets.isEmpty) {
        _setError('请至少选择一个已配置的导入目标');
        return;
      }

      setState(() {
        _capturedRecords = [];
        _errorMessage = '';
        _warningMessage = '';
      });

      if (_targets.contains(ScoreSource.divingFish)) {
        final importToken = _userInfo.divingFishImportToken;
        if (importToken == null || importToken.isEmpty) {
          _setError('未设置水鱼 Import-Token，请先在设置中配置');
          return;
        }
        _setStage(_UploadStage.startingVpn, '正在验证水鱼 Import-Token...');
        final tokenValid = await _uploadService.validateImportToken(
          importToken,
        );
        if (!tokenValid) {
          _setError('水鱼 Import-Token 无效，请重新设置');
          return;
        }
      }

      if (_targets.contains(ScoreSource.lxns)) {
        final apiToken = _userInfo.lxnsApiToken;
        if (apiToken == null || apiToken.isEmpty) {
          _setError('未设置落雪个人 API 密钥，请先在设置中配置');
          return;
        }
        _setStage(_UploadStage.startingVpn, '正在验证落雪个人 API 密钥...');
        await _lxnsScoreService.fetchPlayerProfile(apiToken);
      }

      // 检查 CA 证书
      _setStage(_UploadStage.checkingCa, '检查 CA 证书...');
      final caInstalled = await _proxyService.isCaInstalled();
      if (!caInstalled) {
        if (!mounted) return;
        final shouldContinue = await _showCaInstallDialog();
        if (!shouldContinue) {
          _setError('需要安装 CA 证书才能抓取成绩');
          return;
        }
      }

      // 请求 VPN 权限
      _setStage(_UploadStage.requestingPermission, '请求 VPN 权限...');
      final permissionGranted = await _proxyService.requestVpnPermission();
      if (!permissionGranted) {
        _setError('需要 VPN 权限才能抓取成绩数据');
        return;
      }

      // 启动本地 MITM 代理
      _setStage(_UploadStage.startingVpn, '正在启动本地代理...');
      final proxyStarted = await _proxyService.startProxy();
      if (!proxyStarted) {
        _setError('本地代理启动失败');
        return;
      }

      // 启动内置 VPN
      _setStage(_UploadStage.startingVpn, '正在启动 VPN...');
      final vpnStarted = await _proxyService.startVpn();
      if (!vpnStarted) {
        await _proxyService.stopProxy();
        _setError('VPN 启动失败');
        return;
      }

      // 等待 VPN 建立
      await Future.delayed(const Duration(milliseconds: 500));

      // 监听进度事件
      _listenToProgress();

      // 打开微信
      _setStage(_UploadStage.waitingWechat, '正在打开微信，请在微信中查看成绩...');
      await _openWechat();

      // 流程继续由 progressStream 驱动
    } catch (e) {
      _setError('启动失败: $e');
    }
  }

  /// 显示 CA 证书安装引导对话框
  /// 返回 true 表示用户选择继续
  Future<bool> _showCaInstallDialog() async {
    if (!mounted) return false;

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('需要安装 CA 证书'),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('抓取成绩数据需要安装 CA 证书到系统信任存储中。'),
            SizedBox(height: 12),
            Text('点击"保存证书"将证书文件保存到 Download 文件夹，然后：'),
            SizedBox(height: 4),
            Text(
              '1. 打开手机 设置 → 安全 → 加密与凭据 → 安装证书',
              style: TextStyle(fontSize: 13),
            ),
            Text('2. 选择"CA 证书"', style: TextStyle(fontSize: 13)),
            Text(
              '3. 找到并选择 Download/maittx_ca_cert.pem',
              style: TextStyle(fontSize: 13),
            ),
            SizedBox(height: 12),
            Text(
              '提示：可以 AI 搜索"手机品牌+怎么安装CA证书"以获取教程',
              style: TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () async {
              final path = await _proxyService.saveCaCertToDownloads();
              if (ctx.mounted) {
                if (path != null) {
                  final msg = path.startsWith('content://')
                      ? '证书已保存'
                      : '证书已保存到 $path';
                  Fluttertoast.showToast(msg: msg);
                } else {
                  Fluttertoast.showToast(msg: '保存证书失败，请重试');
                }
              }
            },
            child: const Text('保存证书'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('已安装，继续'),
          ),
        ],
      ),
    );

    return result ?? false;
  }

  /// 监听代理进度事件
  void _listenToProgress() {
    _progressSubscription?.cancel();
    _progressSubscription = _proxyService.progressStream.listen(
      (event) {
        if (!mounted) return;

        switch (event) {
          case ProxyProgressStart(:final message):
            _setStage(_UploadStage.capturing, message);
            // 更新前台通知，用于后台保活
            _proxyService.updateVpnNotification('正在抓取成绩数据...');

          case ProxyProgressStep(:final message):
            setState(() {
              _stage = _UploadStage.capturing;
              _statusMessage = message;
            });
            // 更新前台通知，用于后台保活
            _proxyService.updateVpnNotification(message);

          case ProxyProgressData(:final html, :final difficulty):
            final records = _uploadService.parseHtml(
              html,
              difficultyIndex: difficulty,
            );
            setState(() {
              _capturedRecords.addAll(records);
            });

          case ProxyProgressDone(:final message):
            _uploadCapturedRecords(message);

          case ProxyProgressError(:final message):
            _setError(message);
        }
      },
      onError: (error) {
        if (mounted) {
          _setError('进度监听错误: $error');
        }
      },
    );
  }

  /// 将抓取到的记录上传到用户选择的查分器
  Future<void> _uploadCapturedRecords(String doneMessage) async {
    if (_capturedRecords.isEmpty) {
      _setError('未抓取到任何成绩记录');
      await _stopAll();
      return;
    }

    _setStage(_UploadStage.uploading, '正在导入 ${_capturedRecords.length} 条记录...');
    // 更新前台通知，用于后台保活
    _proxyService.updateVpnNotification(
      '正在导入 ${_capturedRecords.length} 条成绩记录...',
    );

    final successes = <ScoreSource>{};
    final summaries = <String>[];
    final errors = <String>[];

    if (_targets.contains(ScoreSource.divingFish)) {
      try {
        _setStage(_UploadStage.uploading, '正在上传成绩到水鱼...');
        final result = await _uploadService.uploadRecords(
          records: _capturedRecords,
          importToken: _userInfo.divingFishImportToken!,
        );
        successes.add(ScoreSource.divingFish);
        summaries.add('水鱼：新增 ${result['creates']} 条，更新 ${result['updates']} 条');
      } catch (e) {
        errors.add('水鱼：$e');
      }
    }

    if (_targets.contains(ScoreSource.lxns)) {
      try {
        _setStage(_UploadStage.uploading, '正在上传成绩到落雪...');
        final songs = await _songService.loadSongs();
        final result = await _lxnsScoreService.uploadCapturedRecords(
          apiToken: _userInfo.lxnsApiToken!,
          records: _capturedRecords,
          songs: songs,
        );
        successes.add(ScoreSource.lxns);
        summaries.add(
          '落雪：上传 ${result.uploadedCount} 条'
          '${result.skippedCount > 0 ? '，跳过 ${result.skippedCount} 条' : ''}',
        );
      } catch (e) {
        errors.add('落雪：$e');
      }
    }

    if (successes.isEmpty) {
      final message = errors.join('\n');
      await _proxyService.notifyUploadError('导入失败: $message');
      await _stopAll();
      _setError('导入失败：\n$message');
      return;
    }

    await _proxyService.notifyUploadComplete();
    if (successes.contains(_userInfo.scoreSource)) {
      try {
        await _scoreDataService.refreshSelectedRecords(_userInfo);
      } catch (e) {
        errors.add('${_userInfo.scoreSource.label}本地成绩刷新失败：$e');
      }
    }

    await _stopAll();
    if (!mounted) return;
    setState(() {
      _stage = _UploadStage.done;
      _statusMessage = '导入完成\n${summaries.join('\n')}';
      _warningMessage = errors.join('\n');
    });
  }

  bool _targetAvailable(ScoreSource source) {
    return switch (source) {
      ScoreSource.divingFish => _userInfo.hasDivingFishImportToken(),
      ScoreSource.lxns => _userInfo.hasLxnsApiToken(),
    };
  }

  void _toggleTarget(ScoreSource source, bool selected) {
    setState(() {
      if (selected) {
        _targets.add(source);
      } else {
        _targets.remove(source);
      }
    });
  }

  Widget _buildTargetSelection() {
    if (!_credentialsLoaded) {
      return const Center(child: CircularProgressIndicator());
    }

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        const Icon(Icons.cloud_upload_outlined, size: 72, color: Colors.blue),
        const SizedBox(height: 20),
        const Text(
          '选择导入目标',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        const Text('可以只导入一个查分器，也可以同时导入两个。', textAlign: TextAlign.center),
        const SizedBox(height: 24),
        _buildTargetTile(
          source: ScoreSource.divingFish,
          credentialName: 'Import-Token',
        ),
        const SizedBox(height: 8),
        _buildTargetTile(source: ScoreSource.lxns, credentialName: '个人 API 密钥'),
        const SizedBox(height: 12),
        if (_targets.isEmpty)
          const Text(
            '请先在设置中配置至少一个查分器账号。',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.orange),
          ),
        const SizedBox(height: 24),
        FilledButton.icon(
          onPressed: _targets.isEmpty ? null : _startUploadFlow,
          icon: const Icon(Icons.play_arrow),
          label: const Text('开始导分'),
          style: FilledButton.styleFrom(
            minimumSize: const Size(double.infinity, 50),
          ),
        ),
      ],
    );
  }

  Widget _buildTargetTile({
    required ScoreSource source,
    required String credentialName,
  }) {
    final available = _targetAvailable(source);
    return Card(
      child: CheckboxListTile(
        value: _targets.contains(source),
        onChanged: available
            ? (value) => _toggleTarget(source, value ?? false)
            : null,
        title: Text(source.label),
        subtitle: Text(
          available ? '已配置 $credentialName' : '未配置 $credentialName',
        ),
        secondary: Icon(
          source == ScoreSource.divingFish ? Icons.water : Icons.ac_unit,
        ),
      ),
    );
  }

  /// 打开微信
  Future<void> _openWechat() async {
    final wechatUrl = Uri.parse('weixin://');
    try {
      final launched = await launchUrl(
        wechatUrl,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        if (mounted) {
          Fluttertoast.showToast(msg: '无法打开微信，请确保已安装微信');
        }
      } else {
        if (mounted) {
          Fluttertoast.showToast(
            msg: '请点开"舞萌|中二"公众号 → 我的记录 → 舞萌DX',
            toastLength: Toast.LENGTH_LONG,
          );
        }
      }
    } on PlatformException {
      if (mounted) {
        Fluttertoast.showToast(msg: '无法打开微信，请确保已安装微信');
      }
    }
  }

  /// 停止代理和 VPN
  Future<void> _stopAll() async {
    try {
      await _proxyService.stopProxy();
      await _proxyService.stopVpn();
    } catch (e) {
      debugPrint('UploadScoresPage: 停止失败: $e');
    }
  }

  void _setStage(_UploadStage stage, String message) {
    if (mounted) {
      setState(() {
        _stage = stage;
        _statusMessage = message;
      });
    }
  }

  void _setError(String message) {
    if (mounted) {
      setState(() {
        _stage = _UploadStage.error;
        _errorMessage = message;
      });
    }
  }

  /// 停止并返回
  Future<void> _stopAndReturn() async {
    _progressSubscription?.cancel();
    await _stopAll();
    if (mounted) {
      Navigator.of(context).pop(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop:
          _stage == _UploadStage.idle ||
          _stage == _UploadStage.done ||
          _stage == _UploadStage.error,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _stopAndReturn();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('导入成绩'),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: _stopAndReturn,
          ),
        ),
        body: ResponsivePageFrame(
          maxWidth: 800,
          child: !ProxyService.isSupported
              ? _buildUnsupportedPlatformView()
              : _stage == _UploadStage.idle
              ? _buildTargetSelection()
              : Padding(
                  padding: const EdgeInsets.all(24.0),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _buildStageIcon(),
                      const SizedBox(height: 32),
                      _buildStatusMessage(),
                      if (_stage == _UploadStage.error) ...[
                        const SizedBox(height: 16),
                        _buildErrorMessage(),
                      ],
                      if (_stage == _UploadStage.done) ...[
                        const SizedBox(height: 16),
                        _buildDoneInfo(),
                      ],
                      const SizedBox(height: 32),
                      _buildActionButton(),
                    ],
                  ),
                ),
        ),
      ),
    );
  }

  Widget _buildUnsupportedPlatformView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.phonelink_erase_rounded,
              size: 64,
              color: Colors.orange,
            ),
            const SizedBox(height: 20),
            const Text(
              '当前平台暂不支持内置代理导分',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 12),
            Text(
              '由于 iOS 系统网络扩展限制，内置 VPN 抓取微信成绩功能目前仅支持 Android。\n'
              '您可以在其他工具完成水鱼 / 落雪导分后，直接在本应用「设置」中配置账号并同步最新成绩。',
              style: TextStyle(
                fontSize: 14,
                height: 1.5,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('返回'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStageIcon() {
    return Center(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 300),
        child: switch (_stage) {
          _UploadStage.idle => const Icon(
            Icons.hourglass_empty,
            key: ValueKey('idle'),
            size: 64,
            color: Colors.grey,
          ),
          _UploadStage.checkingCa => const Icon(
            Icons.verified_user,
            key: ValueKey('ca'),
            size: 64,
            color: Colors.orange,
          ),
          _UploadStage.requestingPermission => const Icon(
            Icons.vpn_key,
            key: ValueKey('permission'),
            size: 64,
            color: Colors.orange,
          ),
          _UploadStage.startingVpn => const Icon(
            Icons.vpn_lock,
            key: ValueKey('vpn'),
            size: 64,
            color: Colors.orange,
          ),
          _UploadStage.waitingWechat => const Icon(
            Icons.smartphone,
            key: ValueKey('wechat'),
            size: 64,
            color: Colors.green,
          ),
          _UploadStage.capturing => const Icon(
            Icons.download_rounded,
            key: ValueKey('capture'),
            size: 64,
            color: Colors.blue,
          ),
          _UploadStage.uploading => const Icon(
            Icons.cloud_upload,
            key: ValueKey('upload'),
            size: 64,
            color: Colors.purple,
          ),
          _UploadStage.done => const Icon(
            Icons.check_circle,
            key: ValueKey('done'),
            size: 64,
            color: Colors.green,
          ),
          _UploadStage.error => const Icon(
            Icons.error,
            key: ValueKey('error'),
            size: 64,
            color: Colors.red,
          ),
        },
      ),
    );
  }

  Widget _buildStatusMessage() {
    return Center(
      child: Text(
        _statusMessage,
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w500),
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _buildErrorMessage() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.red.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.red.withValues(alpha: 0.3)),
      ),
      child: Text(
        _errorMessage,
        style: const TextStyle(color: Colors.red, fontSize: 14),
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _buildDoneInfo() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.green.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.green.withValues(alpha: 0.3)),
      ),
      child: Column(
        children: [
          Text(
            _statusMessage,
            style: const TextStyle(color: Colors.green, fontSize: 14),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          Text(
            '共抓取 ${_capturedRecords.length} 条记录',
            style: TextStyle(color: Colors.green[700], fontSize: 12),
          ),
          if (_warningMessage.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              _warningMessage,
              style: const TextStyle(color: Colors.orange, fontSize: 12),
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildActionButton() {
    return switch (_stage) {
      _UploadStage.idle => const SizedBox.shrink(),
      _UploadStage.done => ElevatedButton.icon(
        onPressed: () => Navigator.of(context).pop(true),
        icon: const Icon(Icons.check),
        label: const Text('完成'),
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(double.infinity, 50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(30),
          ),
        ),
      ),
      _UploadStage.error => ElevatedButton.icon(
        onPressed: () {
          setState(() {
            _stage = _UploadStage.idle;
            _statusMessage = '准备中...';
            _errorMessage = '';
            _warningMessage = '';
            _capturedRecords = [];
          });
        },
        icon: const Icon(Icons.refresh),
        label: const Text('重新选择'),
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(double.infinity, 50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(30),
          ),
        ),
      ),
      _ => OutlinedButton.icon(
        onPressed: _stopAndReturn,
        icon: const Icon(Icons.stop),
        label: const Text('停止'),
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(double.infinity, 50),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(30),
          ),
        ),
      ),
    };
  }
}
