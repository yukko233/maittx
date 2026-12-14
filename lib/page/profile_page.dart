import 'package:maittx/page/responsive_layout.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:maittx/page/b50_page.dart';
import 'dart:io';
import 'package:maittx/widgets/image_picker_widget.dart'; // 导入新的图片选择器组件
import 'package:maittx/models/score_source.dart';
import 'package:maittx/models/user_info.dart'; // 1. 导入UserInfo模型
import 'package:maittx/page/custom_alias_manager_page.dart'; // 导入自定义别名管理页面
import 'package:maittx/page/plate_progress_page.dart'; // 导入牌子进度查询页面
import 'package:maittx/page/old_version_progress_page.dart'; // 导入旧框进度查询页面
import 'package:maittx/services/song/song_service.dart'; // 导入歌曲服务
import 'package:maittx/services/cache/cache_manager.dart'; // 导入缓存管理器
import 'package:maittx/models/song.dart'; // 导入歌曲模型
import 'package:maittx/services/network/token_manager.dart'; // 导入Token管理器
import 'package:maittx/services/network/score_data_service.dart';
import 'package:fluttertoast/fluttertoast.dart'; // 添加FlutterToast导入
import 'package:flutter/services.dart';
import 'package:maittx/services/navigation/route_observer.dart';
import 'package:maittx/page/upload_scores_page.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> with RouteAware {
  bool _isLoggedIn = false;
  String _username = '';
  String _avatarUrl = '';
  String _userId = '';
  bool _isLoading = false; // 全局加载状态，主要用于登录/初始化
  bool _isInitializing = true;

  // 新增独立的加载状态变量
  bool _isQueryB50Loading = false; // B50查询加载状态
  bool _isRefreshScoresLoading = false;
  bool _isCachingCovers = false; // 缓存封面的加载状态
  int _cachingProgress = 0; // 缓存进度
  int _cachingTotal = 0; // 缓存总数
  int _cachingFailed = 0; // 缓存失败数量
  int _cachingSkipped = 0; // 已缓存跳过的数量

  final UserInfo _userInfo = UserInfo();
  final SongService _songService = SongService(); // 新增：歌曲服务实例
  final ScoreDataService _scoreDataService = ScoreDataService();

  // 文本控制器
  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _checkLoginStatus();
  }

  // 清理 user_records.json 文件
  Future<void> _clearUserRecordsFile() async {
    try {
      await ScoreDataService.clearLocalRecordsCache();
      debugPrint('ProfilePage: 已清除本地成绩缓存');
    } catch (e) {
      debugPrint('ProfilePage: 删除 user_records.json 失败: $e');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    routeObserver.subscribe(this, ModalRoute.of(context)!);
  }

  // 检查登录状态
  Future<void> _checkLoginStatus() async {
    await _userInfo.loadFromStorage();
    if (_userInfo.scoreSource == ScoreSource.divingFish) {
      // 自动检查并刷新水鱼 JWT Token
      debugPrint('ProfilePage: 启动时检查并刷新水鱼 JWT Token...');
      await TokenManager().checkAndRefreshToken();
      await _userInfo.loadFromStorage();
    }

    bool isLoggedInUpdate = false;
    String usernameUpdate = '';
    String avatarUrlUpdate = '';
    String userIdUpdate = '';

    switch (_userInfo.scoreSource) {
      case ScoreSource.divingFish:
        if (_userInfo.hasDivingFishImportToken()) {
          isLoggedInUpdate = true;
          usernameUpdate = _userInfo.divingFishUsername ?? '';
          avatarUrlUpdate = _userInfo.divingFishAvatarUrl ?? '';
          userIdUpdate = _userInfo.divingFishUserId ?? '';
        }
      case ScoreSource.lxns:
        if (_userInfo.hasLxnsApiToken()) {
          isLoggedInUpdate = true;
          usernameUpdate = _userInfo.lxnsPlayerName ?? '';
          avatarUrlUpdate = _userInfo.lxnsAvatarUrl ?? '';
          userIdUpdate = _userInfo.lxnsFriendCode ?? '';
        }
    }

    if (mounted) {
      setState(() {
        _isLoggedIn = isLoggedInUpdate;
        _username = usernameUpdate;
        _avatarUrl = avatarUrlUpdate;
        _userId = userIdUpdate;
        _isInitializing = false;
      });
    }
  }

  // 登录方法
  Future<void> _login() async {
    setState(() {
      _isLoading = true;
    });

    try {
      // 打印登录请求信息
      debugPrint('=== 登录请求 ===');
      debugPrint('URL: https://www.diving-fish.com/api/maimaidxprober/login');
      debugPrint(
        'Body: {"username": "${_usernameController.text}", "password": "***隐藏***"}',
      );

      final response = await http.post(
        Uri.parse('https://www.diving-fish.com/api/maimaidxprober/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'username': _usernameController.text,
          'password': _passwordController.text,
        }),
      );

      // 打印登录响应信息
      debugPrint('=== 登录响应 ===');
      debugPrint('状态码: ${response.statusCode}');
      debugPrint('响应体长度: ${response.body.length}');
      debugPrint('响应体: ${response.body}');

      if (response.statusCode == 200) {
        // 登录成功，尝试从响应头获取token
        String? receivedToken;
        final setCookieHeader = response.headers['set-cookie'];
        if (setCookieHeader != null) {
          final tokenMatch = RegExp(
            r'jwt_token=([^;]+)',
          ).firstMatch(setCookieHeader);
          if (tokenMatch != null) {
            receivedToken = tokenMatch.group(1); // 提取jwt_token的值
          }
        }

        if (receivedToken != null && receivedToken.isNotEmpty) {
          // 获取用户信息（包含Import-Token）
          final userData = await _fetchUserInfo(
            receivedToken,
          ); // 使用获取到的token获取用户信息

          // 保存完整的水鱼账号信息到UserInfo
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
          }

          setState(() {
            _isLoggedIn = true;
            _username = _usernameController.text;
            _isLoading = false;
          });

          // 登录成功后清理旧的本地成绩文件
          await _clearUserRecordsFile();

          // 清空密码控制器（但密码已保存到SharedPreferences）
          _passwordController.clear();

          // 显示成功消息
          if (mounted) {
            Fluttertoast.showToast(msg: '登录成功');
          }
        } else {
          // 登录成功，但未在响应头中找到token
          debugPrint('=== 登录成功，但未在响应头中找到token ===');
          debugPrint('响应体: ${response.body}');
          debugPrint('响应头: ${response.headers}'); // 打印所有响应头用于调试
          if (mounted) {
            Fluttertoast.showToast(msg: '登录成功，但无法获取登录凭证。请联系管理员或确认API文档。');
          }
          setState(() {
            _isLoading = false;
          });
        }
      } else {
        // 登录失败，尽可能解析 JSON 错误体显示 message
        debugPrint('=== 登录失败 ===');
        debugPrint('错误状态码: ${response.statusCode}');
        debugPrint('错误信息: ${response.body}');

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

        if (mounted) {
          Fluttertoast.showToast(msg: '登录失败: $message');
        }
        setState(() {
          _isLoading = false;
        });
      }
    } catch (e, stackTrace) {
      debugPrint('=== 登录异常 ===');
      debugPrint('异常: $e');
      debugPrint('堆栈: $stackTrace');

      if (mounted) {
        Fluttertoast.showToast(msg: '登录错误: $e');
      }
      setState(() {
        _isLoading = false;
      });
    }
  }

  // 获取用户信息
  Future<Map<String, dynamic>?> _fetchUserInfo(String token) async {
    try {
      // 打印获取用户信息请求
      debugPrint('=== 获取用户信息请求 ===');
      debugPrint(
        'URL: https://www.diving-fish.com/api/maimaidxprober/player/profile',
      );
      debugPrint(
        'Headers: {Cookie: jwt_token=${token.substring(0, 10)}...(隐藏部分), Content-Type: application/json}',
      );

      final response = await http.get(
        Uri.parse(
          'https://www.diving-fish.com/api/maimaidxprober/player/profile',
        ),
        headers: {
          'Cookie': 'jwt_token=$token',
          'Content-Type': 'application/json',
        },
      );

      // 打印获取用户信息响应
      debugPrint('=== 获取用户信息响应 ===');
      debugPrint('状态码: ${response.statusCode}');
      debugPrint('响应体长度: ${response.body.length}');
      debugPrint(
        '响应体预览: ${response.body.length > 100 ? '${response.body.substring(0, 100)}...' : response.body}',
      );

      if (response.statusCode == 200) {
        final userData = jsonDecode(response.body);

        // 打印解析的用户数据
        debugPrint('=== 解析的用户数据 ===');
        userData.forEach((key, value) {
          if (key != 'additional_rating') {
            // 这个字段太长，不打印
            debugPrint('$key: $value');
          }
        });

        // 设置UI状态（用于显示）
        if (userData['userid'] != null) {
          setState(() {
            _userId = userData['userid'].toString();
          });
        }

        // 打印Import-Token状态
        if (userData['import_token'] != null &&
            userData['import_token'].toString().isNotEmpty) {
          debugPrint('=== 获取到现有Import-Token ===');
          debugPrint(
            'Import-Token: ${userData['import_token'].toString().substring(0, 10)}...(隐藏部分)',
          );
        } else {
          debugPrint('=== 用户暂无Import-Token ===');
          debugPrint('用户可以在水鱼查分器官网生成Import-Token');
        }

        // 设置头像URL（用于显示）
        if (userData['qq'] != null) {
          final avatarUrl =
              'https://q.qlogo.cn/g?b=qq&nk=${userData['qq']}&s=640';
          setState(() {
            _avatarUrl = avatarUrl;
          });
        }

        return userData; // 返回用户数据
      } else {
        debugPrint('=== 获取用户信息失败 ===');
        debugPrint('错误状态码: ${response.statusCode}');
        debugPrint('错误信息: ${response.body}');
        return null;
      }
    } catch (e, stackTrace) {
      debugPrint('=== 获取用户信息异常 ===');
      debugPrint('异常: $e');
      debugPrint('堆栈: $stackTrace');
      return null;
    }
  }

  // 退出登录
  Future<void> _logout() async {
    await UserInfo().clearStorage();
    await ScoreDataService.clearLocalRecordsCache();

    setState(() {
      _isLoggedIn = false;
      _username = '';
      _avatarUrl = '';
      _userId = '';
    });
  }

  // 手动更新所有成绩缓存的方法
  Future<void> _refreshAllScoresCache() async {
    setState(() {
      _isRefreshScoresLoading = true; // 启用独立的加载状态
    });

    try {
      await _userInfo.loadFromStorage();
      final result = await _scoreDataService.refreshSelectedRecords(_userInfo);
      if (mounted) {
        Fluttertoast.showToast(
          msg: '已从${result.source.label}同步 ${result.recordCount} 条成绩。',
        );
      }
    } catch (e, stackTrace) {
      debugPrint('ProfilePage: 更新成绩异常: $e\n$stackTrace');
      if (mounted) {
        Fluttertoast.showToast(msg: '网络请求失败: $e');
      }
    } finally {
      setState(() {
        _isRefreshScoresLoading = false; // 隐藏独立的加载指示器
      });
    }
  }

  // 查询B50
  Future<void> _queryLocalB50() async {
    setState(() {
      _isQueryB50Loading = true;
    });

    try {
      debugPrint('ProfilePage: 开始生成本地B50数据...');

      if (mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (context) => B50Page(
              username: _username.isNotEmpty ? _username : '本地用户',
              userId: _userId,
              avatarUrl: _avatarUrl,
              localAvatarPath: _userInfo.localAvatarPath,
            ),
          ),
        );
      }
    } catch (e) {
      debugPrint('ProfilePage: 本地B50查询失败: $e');
      if (mounted) {
        Fluttertoast.showToast(msg: '本地B50生成失败: $e');
      }
    } finally {
      setState(() {
        _isQueryB50Loading = false;
      });
    }
  }

  // 6. 新增处理头像更改的方法
  Future<void> _handleAvatarChanged(String path) async {
    try {
      await _userInfo.saveAvatarPath(path);
      setState(() {
        // UI会自动更新，因为build方法会读取_userInfo.localAvatarPath
      });
      Fluttertoast.showToast(msg: '头像已更新');
    } catch (e) {
      Fluttertoast.showToast(msg: '头像更新失败: $e');
    }
  }

  // 复制公众号与MAID绑定等逻辑已迁移至设置页

  // 导航到上传成绩页面
  Future<void> _navigateToUploadScores() async {
    await _userInfo.loadFromStorage();

    if (mounted) {
      final result = await Navigator.push<bool>(
        context,
        MaterialPageRoute(builder: (context) => const UploadScoresPage()),
      );
      if (result == true && mounted) {
        Fluttertoast.showToast(msg: '成绩上传成功');
      }
    }
  }

  // 掩码显示MAID
  // 该方法目前未直接使用，掩码在组件内实现

  // 缓存所有歌曲封面的方法
  Future<void> _cacheAllSongCovers({
    List<Song>? songsToCache,
    bool isRetry = false,
  }) async {
    // 如果是重试模式，直接使用提供的歌曲列表
    if (isRetry && songsToCache != null) {
      _startCaching(songsToCache, 16);
      return;
    }

    // 显示确认对话框
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('缓存确认'),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('这将下载并缓存所有歌曲封面，可能需要较长时间且消耗较多流量和存储空间。'),
            SizedBox(height: 16),
            Text('是否继续？'),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('开始缓存'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    try {
      // 加载所有歌曲
      final songs = await _songService.loadSongs();

      // 如果在加载过程中页面已经销毁，则不继续
      if (!mounted) return;

      // 开始缓存，使用固定的16线程
      _startCaching(songs, 16);
    } catch (e) {
      // 在更新状态前检查组件是否仍然挂载
      if (mounted) {
        setState(() {
          _isCachingCovers = false;
        });
        Fluttertoast.showToast(msg: '加载歌曲数据失败: $e');
      }
    }
  }

  // 开始缓存过程
  Future<void> _startCaching(List<Song> songs, int threads) async {
    // 重置缓存状态
    setState(() {
      _isCachingCovers = true;
      _cachingProgress = 0;
      _cachingTotal = songs.length;
      _cachingSkipped = 0;
      _cachingFailed = 0;
    });

    try {
      // 开始缓存
      await CustomCacheManager.precacheSongCovers(
        songs,
        concurrentTasks: threads,
        skipCached: true,
        onProgress: (current, total, skipped, failed) {
          if (mounted) {
            setState(() {
              _cachingProgress = current;
              _cachingSkipped = skipped;
              _cachingFailed = failed;
            });
          }
        },
        onComplete: (result) {
          if (mounted) {
            setState(() {
              _isCachingCovers = false;
            });

            // 如果有失败的项目，显示重试对话框
            if (result.failed.isNotEmpty) {
              _showRetryDialog(result.failed);
            } else {
              Fluttertoast.showToast(
                msg:
                    '所有封面缓存完成！共 ${result.total} 首歌曲，跳过已缓存: ${result.skipped}，成功: ${result.succeeded}',
              );
            }
          }
        },
        onError: (error) {
          if (mounted) {
            setState(() {
              _isCachingCovers = false;
            });
            Fluttertoast.showToast(msg: '缓存过程中发生错误: $error');
          }
        },
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _isCachingCovers = false;
        });
        Fluttertoast.showToast(msg: '缓存过程中发生错误: $e');
      }
    }
  }

  // 显示重试对话框
  Future<void> _showRetryDialog(List<Song> failedSongs) async {
    final shouldRetry = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('缓存结果'),
        content: Container(
          width: double.maxFinite,
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${failedSongs.length} 首歌曲缓存失败：',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: failedSongs.length,
                  itemBuilder: (context, index) {
                    final song = failedSongs[index];
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4.0),
                      child: Row(
                        children: [
                          Container(
                            width: 30,
                            height: 30,
                            decoration: BoxDecoration(
                              color: Colors.grey[200],
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Center(
                              child: Text(
                                '${index + 1}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  song.title,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  'ID: ${song.id}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.grey[600],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),
              const Text('可能的原因：网络问题、服务器无响应或封面图片不可用。'),
              const SizedBox(height: 16),
              const Text('是否要重试这些歌曲？'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('跳过'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('重试'),
          ),
        ],
      ),
    );

    if (shouldRetry == true && mounted) {
      // 重新尝试缓存失败的歌曲
      _cacheAllSongCovers(songsToCache: failedSongs, isRetry: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ResponsivePageFrame(maxWidth: 760, child: _buildBody()),
    );
  }

  Widget _buildBody() {
    if (_isInitializing) {
      return const Center(child: CircularProgressIndicator());
    }
    // 移除全局的 _isLoading 判断，因为我们现在有独立的加载状态
    if (_isLoggedIn) return _buildProfileView();
    if (_userInfo.scoreSource == ScoreSource.lxns) {
      return _buildLxnsSetupView();
    }
    return _buildLoginView();
  }

  // 已登录视图
  Widget _buildProfileView() {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 24.0, vertical: 32.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // 头像
          GestureDetector(
            onTap: () async {
              final newPath = await ImagePickerWidget.pickAndCropImage(context);
              if (newPath != null) {
                _handleAvatarChanged(newPath);
              }
            },
            child: CircleAvatar(
              radius: 60,
              backgroundImage:
                  (_userInfo.localAvatarPath != null &&
                      _userInfo.localAvatarPath!.isNotEmpty)
                  ? FileImage(File(_userInfo.localAvatarPath!))
                  : (_avatarUrl.isNotEmpty ? NetworkImage(_avatarUrl) : null)
                        as ImageProvider?,
              child:
                  (_userInfo.localAvatarPath == null ||
                          _userInfo.localAvatarPath!.isEmpty) &&
                      _avatarUrl.isEmpty
                  ? const Icon(Icons.person, size: 60)
                  : null,
            ),
          ),
          const SizedBox(height: 24),

          // 用户名
          Text(
            _username,
            style: const TextStyle(fontSize: 28, fontWeight: FontWeight.bold),
          ),
          if (_userId.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'ID: $_userId',
              style: TextStyle(fontSize: 18, color: Colors.grey[700]),
            ),
          ],
          const SizedBox(height: 48),

          // 功能按钮组
          // B50查询按钮
          _buildActionButton(
            onPressed: _queryLocalB50,
            icon: Icons.bar_chart,
            label: 'B50成绩',
            isLoading: _isQueryB50Loading,
          ),
          const SizedBox(height: 16),
          // 同步成绩与导入成绩，在同一行展示
          Row(
            children: [
              Expanded(
                child: _buildActionButton(
                  onPressed: _refreshAllScoresCache,
                  icon: Icons.download_rounded,
                  label: '从${_userInfo.scoreSource.label}同步',
                  isLoading: _isRefreshScoresLoading,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildActionButton(
                  onPressed: _navigateToUploadScores,
                  icon: Icons.upload_rounded,
                  label: '导入成绩',
                  isLoading: false,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // 牌子进度和旧框进度按钮，在同一行展示
          Row(
            children: [
              Expanded(
                child: _buildActionButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const PlateProgressPage(),
                      ),
                    );
                  },
                  icon: Icons.emoji_events_outlined,
                  label: '牌子进度',
                  isLoading: false,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _buildActionButton(
                  onPressed: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const OldVersionProgressPage(),
                      ),
                    );
                  },
                  icon: Icons.archive_outlined,
                  label: '旧框进度',
                  isLoading: false,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _buildActionButton(
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const CustomAliasManagerPage(),
                ),
              );
            },
            icon: Icons.label_outline,
            label: '管理自定义别名',
            isLoading: false,
          ),
          const SizedBox(height: 16),
          // 新增：缓存所有封面按钮
          _isCachingCovers
              ? _buildCachingProgressIndicator()
              : _buildActionButton(
                  onPressed: () => _cacheAllSongCovers(),
                  icon: Icons.download_for_offline,
                  label: '缓存所有封面',
                  isLoading: false,
                ),
          const SizedBox(height: 32),

          // 退出登录按钮
          OutlinedButton(
            onPressed: _isLoading ? null : _logout,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(double.infinity, 50),
              side: BorderSide(color: Theme.of(context).colorScheme.primary),
              textStyle: TextStyle(
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
            child: const Text('退出登录'),
          ),
        ],
      ),
    );
  }

  // 构建缓存进度指示器
  Widget _buildCachingProgressIndicator() {
    final double progress = _cachingTotal > 0
        ? _cachingProgress / _cachingTotal
        : 0.0;
    final int percentage = (progress * 100).round();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16.0),
      decoration: BoxDecoration(
        color: Colors.grey[100],
        borderRadius: BorderRadius.circular(12.0),
        border: Border.all(color: Colors.grey[300]!),
      ),
      child: Column(
        children: [
          Row(
            children: [
              const Icon(Icons.downloading, color: Colors.blue),
              const SizedBox(width: 12.0),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '正在缓存封面',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16.0,
                      ),
                    ),
                    const SizedBox(height: 4.0),
                    Text(
                      '进度: $_cachingProgress / $_cachingTotal',
                      style: TextStyle(color: Colors.grey[700], fontSize: 14.0),
                    ),
                    if (_cachingSkipped > 0)
                      Text(
                        '已跳过: $_cachingSkipped (已缓存)',
                        style: TextStyle(
                          color: Colors.green[700],
                          fontSize: 12.0,
                        ),
                      ),
                    if (_cachingFailed > 0)
                      Text(
                        '失败: $_cachingFailed (将在完成后提示重试)',
                        style: TextStyle(
                          color: Colors.orange[700],
                          fontSize: 12.0,
                        ),
                      ),
                  ],
                ),
              ),
              Text(
                '$percentage%',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 16.0,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12.0),
          LinearProgressIndicator(
            value: progress,
            backgroundColor: Colors.grey[300],
            valueColor: AlwaysStoppedAnimation<Color>(
              Theme.of(context).colorScheme.primary,
            ),
            minHeight: 8.0,
          ),
          const SizedBox(height: 8.0),
          Text(
            '并发任务数: 16',
            style: TextStyle(color: Colors.grey[600], fontSize: 12.0),
          ),
        ],
      ),
    );
  }

  // 辅助方法，用于构建统一风格的ElevatedButton
  Widget _buildActionButton({
    required VoidCallback onPressed,
    required IconData icon,
    required String label,
    required bool isLoading, // 新增加载状态参数
  }) {
    return ElevatedButton.icon(
      onPressed: isLoading ? null : onPressed, // 根据isloading决定是否禁用按钮
      icon:
          isLoading // 根据加载状态显示加载指示器或图标
          ? const SizedBox(
              width: 24.0, // 加载指示器宽度
              height: 24.0, // 加载指示器高度
              child: CircularProgressIndicator(
                strokeWidth: 3.0,
                color: Colors.white, // 加载指示器颜色
              ),
            )
          : Icon(icon),
      label: isLoading ? const Text('请稍候...') : Text(label), // 加载时显示"请稍候..."
      style: ElevatedButton.styleFrom(
        minimumSize: const Size(double.infinity, 50),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(30), // 增大圆角
        ),
        padding: const EdgeInsets.symmetric(vertical: 15),
        textStyle: const TextStyle(fontSize: 16),
      ),
    );
  }

  // 登录视图
  Widget _buildLxnsSetupView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_outlined, size: 88, color: Colors.blue),
            const SizedBox(height: 20),
            const Text(
              '尚未配置落雪查分器',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            const Text('请在设置中填写并验证落雪个人 API 密钥。', textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }

  Widget _buildLoginView() {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          const SizedBox(height: 50),
          const Icon(Icons.account_circle, size: 100, color: Colors.blue),
          const SizedBox(height: 24),
          const Text(
            '舞萌DX查分器登录',
            style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 32),

          // 用户名输入框
          TextField(
            controller: _usernameController,
            decoration: const InputDecoration(
              labelText: '用户名',
              prefixIcon: Icon(Icons.person),
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),

          // 密码输入框
          TextField(
            controller: _passwordController,
            decoration: const InputDecoration(
              labelText: '密码',
              prefixIcon: Icon(Icons.lock),
              border: OutlineInputBorder(),
            ),
            obscureText: true,
          ),
          const SizedBox(height: 24),

          // 登录按钮
          ElevatedButton.icon(
            onPressed: _isLoading ? null : _login,
            icon: const Icon(Icons.login),
            label: const Text('登录'),
            style: ElevatedButton.styleFrom(
              minimumSize: const Size(double.infinity, 50),
            ),
          ),

          const SizedBox(height: 16),

          // 注册链接
          TextButton(
            onPressed: () {
              // 跳转到浏览器注册
              Fluttertoast.showToast(
                msg: '请前往 https://www.diving-fish.com/maimaidx/prober/ 注册账号',
              );
            },
            child: const Text('没有账号？点此注册'),
          ),

          if (_isLoading)
            const Padding(
              padding: EdgeInsets.only(top: 24),
              child: CircularProgressIndicator(),
            ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    routeObserver.unsubscribe(this);
    // 取消正在进行的缓存操作
    if (_isCachingCovers) {
      CustomCacheManager.cancelCaching();
      debugPrint('ProfilePage: 页面销毁，取消缓存操作');
    }
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  @override
  void didPopNext() {
    _checkLoginStatus();
  }
}

class _MaidMaskedSubtitle extends StatefulWidget {
  final String? maid;
  const _MaidMaskedSubtitle({required this.maid});

  @override
  State<_MaidMaskedSubtitle> createState() => _MaidMaskedSubtitleState();
}

class _MaidMaskedSubtitleState extends State<_MaidMaskedSubtitle> {
  bool _showPlain = false;

  @override
  Widget build(BuildContext context) {
    final String? id = widget.maid;
    if (id == null || id.isEmpty) {
      return const Text('在公众号获取绑定二维码并识别后，粘贴完整字符串进行绑定');
    }

    final String display = _showPlain ? id : '*' * id.length;

    Future<void> handleLongPress() async {
      if (!_showPlain) {
        setState(() => _showPlain = true);
      } else {
        await Clipboard.setData(ClipboardData(text: id));
        if (!mounted) return;
        Fluttertoast.showToast(msg: '已复制MAID');
      }
    }

    void handleTap() {
      if (_showPlain) setState(() => _showPlain = false);
    }

    return GestureDetector(
      onTap: handleTap,
      onLongPress: handleLongPress,
      behavior: HitTestBehavior.opaque,
      child: Text('已绑定 MAID: $display'),
    );
  }
}
