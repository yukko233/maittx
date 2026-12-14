import 'package:maittx/page/responsive_layout.dart';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:http/http.dart' as http;
import 'package:maittx/models/score_source.dart';
import 'package:maittx/models/user_info.dart';
import 'package:maittx/page/help_page.dart';
import 'package:maittx/services/cache/cache_manager.dart';
import 'package:maittx/services/network/diving_fish_upload_service.dart';
import 'package:maittx/services/network/lxns_score_service.dart';
import 'package:maittx/services/network/score_data_service.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  final TextEditingController _divingFishTokenController =
      TextEditingController();
  final TextEditingController _lxnsTokenController = TextEditingController();

  final UserInfo _userInfo = UserInfo();
  final DivingFishUploadService _divingFishUploadService =
      DivingFishUploadService();
  final LxnsScoreService _lxnsScoreService = LxnsScoreService();

  bool _isLoadingLogin = false;
  bool _isSavingDivingFishToken = false;
  bool _isDivingFishTokenHidden = true;
  bool _isSavingLxns = false;
  bool _isLxnsTokenHidden = true;

  @override
  void initState() {
    super.initState();
    _initUser();
  }

  Future<void> _initUser() async {
    await _userInfo.loadFromStorage();
    _divingFishTokenController.text = _userInfo.divingFishImportToken ?? '';
    _lxnsTokenController.text = _userInfo.lxnsApiToken ?? '';
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _usernameController.dispose();
    _passwordController.dispose();
    _divingFishTokenController.dispose();
    _lxnsTokenController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      body: ResponsivePageFrame(
        maxWidth: 800,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _buildSectionTitle(context, '成绩数据源'),
            _buildScoreSourceCard(context),
            const SizedBox(height: 16),
            _buildSectionTitle(context, '水鱼账号'),
            _buildDivingFishLoginCard(context),
            const SizedBox(height: 16),
            _buildSectionTitle(context, '落雪查分器'),
            _buildLxnsAccountCard(context),
            const SizedBox(height: 16),
            _buildSectionTitle(context, '显示设置'),
            _buildDisplaySettingsCard(context),
            const SizedBox(height: 16),
            _buildSectionTitle(context, '缓存管理'),
            _buildCacheManagementCard(context),
            const SizedBox(height: 16),
            _buildSectionTitle(context, '帮助'),
            _buildHelpCard(context),
          ],
        ),
      ),
    );
  }

  Widget _buildScoreSourceCard(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      elevation: 0,
      color: colorScheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '查询和展示成绩时使用的数据源',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<ScoreSource>(
                segments: const [
                  ButtonSegment(
                    value: ScoreSource.divingFish,
                    label: Text('水鱼'),
                    icon: Icon(Icons.water),
                  ),
                  ButtonSegment(
                    value: ScoreSource.lxns,
                    label: Text('落雪'),
                    icon: Icon(Icons.ac_unit),
                  ),
                ],
                selected: {_userInfo.scoreSource},
                onSelectionChanged: (selection) {
                  _changeScoreSource(selection.first);
                },
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '当前使用${_userInfo.scoreSource.label}；切换后需要重新同步成绩。',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _changeScoreSource(ScoreSource source) async {
    if (source == _userInfo.scoreSource) return;
    setState(() => _userInfo.scoreSource = source);
    await _userInfo.updateScoreSource(source);
    await ScoreDataService.clearLocalRecordsCache();
    if (mounted) {
      Fluttertoast.showToast(msg: '已切换到${source.label}，请重新同步成绩');
    }
  }

  Widget _buildLxnsAccountCard(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final connected = _userInfo.hasLxnsApiToken();
    final playerName = _userInfo.lxnsPlayerName ?? '';
    final friendCode = _userInfo.lxnsFriendCode ?? '';

    return Card(
      elevation: 0,
      color: colorScheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: colorScheme.primaryContainer,
                child: Icon(Icons.cloud, color: colorScheme.onPrimaryContainer),
              ),
              title: const Text('落雪个人 API'),
              subtitle: Text(
                connected
                    ? '已连接${playerName.isEmpty ? '' : '：$playerName'}'
                          '${friendCode.isEmpty ? '' : '（$friendCode）'}'
                    : '在落雪账号详情中生成个人 API 密钥',
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _lxnsTokenController,
              obscureText: _isLxnsTokenHidden,
              enableSuggestions: false,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: '个人 API 密钥',
                prefixIcon: const Icon(Icons.key),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: _isLxnsTokenHidden ? '显示' : '隐藏',
                  icon: Icon(
                    _isLxnsTokenHidden
                        ? Icons.visibility
                        : Icons.visibility_off,
                  ),
                  onPressed: () {
                    setState(() {
                      _isLxnsTokenHidden = !_isLxnsTokenHidden;
                    });
                  },
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (connected)
                  TextButton.icon(
                    onPressed: _isSavingLxns ? null : _clearLxnsAccount,
                    icon: const Icon(Icons.logout),
                    label: const Text('清除'),
                  ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _isSavingLxns ? null : _saveLxnsAccount,
                  icon: _isSavingLxns
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.verified),
                  label: Text(_isSavingLxns ? '验证中...' : '验证并保存'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _saveLxnsAccount() async {
    final token = _lxnsTokenController.text.trim();
    if (token.isEmpty) {
      Fluttertoast.showToast(msg: '请输入落雪个人 API 密钥');
      return;
    }

    setState(() => _isSavingLxns = true);
    try {
      final profile = await _lxnsScoreService.fetchPlayerProfile(token);
      await _userInfo.saveLxnsAccount(
        apiToken: token,
        playerName: profile.name,
        friendCode: profile.friendCode,
        avatarUrl: profile.avatarUrl,
      );
      if (_userInfo.scoreSource == ScoreSource.lxns) {
        await ScoreDataService.clearLocalRecordsCache();
      }
      if (mounted) {
        setState(() {});
        Fluttertoast.showToast(msg: '落雪账号验证成功');
      }
    } catch (e) {
      if (mounted) Fluttertoast.showToast(msg: '落雪账号验证失败: $e');
    } finally {
      if (mounted) setState(() => _isSavingLxns = false);
    }
  }

  Future<void> _clearLxnsAccount() async {
    await _userInfo.clearLxnsAccount();
    _lxnsTokenController.clear();
    if (_userInfo.scoreSource == ScoreSource.lxns) {
      await ScoreDataService.clearLocalRecordsCache();
    }
    if (mounted) {
      setState(() {});
      Fluttertoast.showToast(msg: '已清除落雪账号');
    }
  }

  Widget _buildDisplaySettingsCard(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      elevation: 0,
      color: colorScheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: colorScheme.primaryContainer,
                child: Icon(
                  Icons.visibility,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
              title: const Text('显示设置'),
              subtitle: const Text('控制界面元素的显示'),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('显示游玩次数'),
              subtitle: const Text('在牌子和旧框进度界面显示PC数'),
              value: _userInfo.showPlayCountInProgress,
              onChanged: (bool value) async {
                setState(() {
                  _userInfo.showPlayCountInProgress = value;
                });
                await _userInfo.saveToStorage();
              },
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('歌曲详情页播放控件'),
              subtitle: const Text('在歌曲详情页显示音乐播放控件'),
              value: _userInfo.showMusicPlayerInDetail,
              onChanged: (bool value) async {
                setState(() {
                  _userInfo.showMusicPlayerInDetail = value;
                });
                await _userInfo.saveToStorage();
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCacheManagementCard(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Card(
      elevation: 0,
      color: colorScheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: colorScheme.primaryContainer,
                child: Icon(
                  Icons.storage,
                  color: colorScheme.onPrimaryContainer,
                ),
              ),
              title: const Text('缓存管理'),
              subtitle: const Text('清理已缓存的资源文件'),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _clearMusicCache(context),
                icon: const Icon(Icons.delete_outline),
                label: const Text('清理音乐缓存'),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () => _clearAllCache(context),
                icon: const Icon(Icons.delete_sweep),
                label: const Text('清理所有缓存'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _clearMusicCache(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清理音乐缓存'),
        content: const Text('确定要清理所有已缓存的音乐文件吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确定'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      try {
        await CustomCacheManager.clearMusicCache();
        if (mounted) {
          Fluttertoast.showToast(msg: '音乐缓存已清理');
        }
      } catch (e) {
        if (mounted) {
          Fluttertoast.showToast(msg: '清理失败: $e');
        }
      }
    }
  }

  Future<void> _clearAllCache(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清理所有缓存'),
        content: const Text('确定要清理所有已缓存的文件吗？（包括歌曲封面和音乐）'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确定'),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      try {
        await CustomCacheManager.clearCache();
        if (mounted) {
          Fluttertoast.showToast(msg: '所有缓存已清理');
        }
      } catch (e) {
        if (mounted) {
          Fluttertoast.showToast(msg: '清理失败: $e');
        }
      }
    }
  }

  Widget _buildHelpCard(BuildContext context) {
    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: CircleAvatar(
          backgroundColor: Theme.of(context).colorScheme.primaryContainer,
          child: Icon(
            Icons.help_outline,
            color: Theme.of(context).colorScheme.onPrimaryContainer,
          ),
        ),
        title: const Text('帮助'),
        subtitle: const Text('查看各处长按可用的快捷操作'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () {
          Navigator.of(
            context,
          ).push(MaterialPageRoute(builder: (_) => const HelpPage()));
        },
      ),
    );
  }

  Widget _buildSectionTitle(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Text(
        title,
        style: Theme.of(
          context,
        ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
      ),
    );
  }

  Widget _buildDivingFishLoginCard(BuildContext context) {
    final bool isFishLoggedIn =
        _userInfo.hasDivingFishJwtToken() ||
        _userInfo.hasDivingFishImportToken();
    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: CircleAvatar(
                backgroundColor: Theme.of(context).colorScheme.primaryContainer,
                child: Icon(
                  Icons.account_circle,
                  color: Theme.of(context).colorScheme.onPrimaryContainer,
                ),
              ),
              title: const Text('登录水鱼账号'),
              subtitle: Text(
                _userInfo.hasDivingFishJwtToken()
                    ? '已登录：${_userInfo.divingFishUsername ?? ''}'
                    : _userInfo.hasDivingFishImportToken()
                    ? '已配置 Import-Token'
                    : '未登录',
              ),
            ),
            const SizedBox(height: 8),
            if (!isFishLoggedIn) ...[
              TextField(
                controller: _usernameController,
                decoration: const InputDecoration(
                  labelText: '用户名',
                  prefixIcon: Icon(Icons.person),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _passwordController,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: '密码',
                  prefixIcon: Icon(Icons.lock),
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton.icon(
                  onPressed: _isLoadingLogin ? null : _loginDivingFish,
                  icon: _isLoadingLogin
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.login),
                  label: Text(_isLoadingLogin ? '正在登录...' : '登录'),
                ),
              ),
            ] else ...[
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  onPressed: _logoutDivingFish,
                  icon: const Icon(Icons.logout),
                  label: const Text('退出登录'),
                ),
              ),
            ],
            const Divider(height: 32),
            TextField(
              controller: _divingFishTokenController,
              obscureText: _isDivingFishTokenHidden,
              enableSuggestions: false,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: 'Import-Token',
                prefixIcon: const Icon(Icons.key),
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: _isDivingFishTokenHidden ? '显示' : '隐藏',
                  icon: Icon(
                    _isDivingFishTokenHidden
                        ? Icons.visibility
                        : Icons.visibility_off,
                  ),
                  onPressed: () {
                    setState(() {
                      _isDivingFishTokenHidden = !_isDivingFishTokenHidden;
                    });
                  },
                ),
              ),
            ),
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _isSavingDivingFishToken
                    ? null
                    : _saveDivingFishImportToken,
                icon: _isSavingDivingFishToken
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.verified),
                label: Text(
                  _isSavingDivingFishToken ? '验证中...' : '验证并保存 Token',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _saveDivingFishImportToken() async {
    final token = _divingFishTokenController.text.trim();
    if (token.isEmpty) {
      Fluttertoast.showToast(msg: '请输入水鱼 Import-Token');
      return;
    }
    setState(() => _isSavingDivingFishToken = true);
    try {
      final valid = await _divingFishUploadService.validateImportToken(token);
      if (!valid) throw Exception('Token 无效');
      await _userInfo.updateDivingFishImportToken(token);
      if (_userInfo.scoreSource == ScoreSource.divingFish) {
        await ScoreDataService.clearLocalRecordsCache();
      }
      if (mounted) {
        setState(() {});
        Fluttertoast.showToast(msg: '水鱼 Import-Token 已保存');
      }
    } catch (e) {
      if (mounted) Fluttertoast.showToast(msg: '水鱼 Token 验证失败: $e');
    } finally {
      if (mounted) setState(() => _isSavingDivingFishToken = false);
    }
  }

  Future<void> _loginDivingFish() async {
    setState(() {
      _isLoadingLogin = true;
    });
    try {
      final response = await http.post(
        Uri.parse('https://www.diving-fish.com/api/maimaidxprober/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'username': _usernameController.text,
          'password': _passwordController.text,
        }),
      );

      if (response.statusCode == 200) {
        String? receivedToken;
        final setCookieHeader = response.headers['set-cookie'];
        if (setCookieHeader != null) {
          final tokenMatch = RegExp(
            r'jwt_token=([^;]+)',
          ).firstMatch(setCookieHeader);
          if (tokenMatch != null) {
            receivedToken = tokenMatch.group(1);
          }
        }

        if (receivedToken != null && receivedToken.isNotEmpty) {
          final userData = await _fetchUserInfo(receivedToken);
          if (userData != null) {
            await _userInfo.saveDivingFishLoginInfo(
              username: _usernameController.text,
              password: _passwordController.text,
              jwtToken: receivedToken,
              userId: userData['userid']?.toString() ?? '',
              importToken: userData['import_token']?.toString(),
              avatarUrl: userData['qq'] != null
                  ? 'https://q.qlogo.cn/g?b=qq&nk=${userData['qq']}&s=640'
                  : null,
            );
            _divingFishTokenController.text =
                _userInfo.divingFishImportToken ?? '';
            if (_userInfo.scoreSource == ScoreSource.divingFish) {
              await ScoreDataService.clearLocalRecordsCache();
            }
          }
          if (mounted) {
            Fluttertoast.showToast(msg: '登录成功');
            setState(() {});
          }
          _passwordController.clear();
        } else {
          Fluttertoast.showToast(msg: '登录成功，但无法获取登录凭证');
        }
      } else {
        // 尝试解析后端JSON错误体，优先显示 message 字段（自动解码 \uXXXX）
        String message;
        try {
          final dynamic err = jsonDecode(response.body);
          if (err is Map && err['message'] is String) {
            message = err['message'] as String;
          } else {
            message = response.body;
          }
        } catch (_) {
          message = response.body;
        }
        Fluttertoast.showToast(msg: '登录失败: $message');
      }
    } catch (e) {
      Fluttertoast.showToast(msg: '登录错误: $e');
    } finally {
      if (mounted) setState(() => _isLoadingLogin = false);
    }
  }

  Future<void> _logoutDivingFish() async {
    try {
      await _userInfo.clearDivingFishInfo();
      _divingFishTokenController.clear();
      if (_userInfo.scoreSource == ScoreSource.divingFish) {
        await ScoreDataService.clearLocalRecordsCache();
      }
      if (mounted) {
        Fluttertoast.showToast(msg: '已退出水鱼账号');
        setState(() {});
      }
    } catch (e) {
      Fluttertoast.showToast(msg: '退出失败: $e');
    }
  }

  Future<Map<String, dynamic>?> _fetchUserInfo(String token) async {
    try {
      final response = await http.get(
        Uri.parse(
          'https://www.diving-fish.com/api/maimaidxprober/player/profile',
        ),
        headers: {
          'Cookie': 'jwt_token=$token',
          'Content-Type': 'application/json',
        },
      );
      if (response.statusCode == 200) {
        final userData = jsonDecode(response.body);
        return userData;
      }
    } catch (_) {}
    return null;
  }
}
