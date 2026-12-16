import 'package:maittx/page/responsive_layout.dart';
import 'package:flutter/material.dart';
import 'package:fluttertoast/fluttertoast.dart'; // 添加Fluttertoast导入
import 'package:maittx/models/song.dart';
import 'package:maittx/services/song/song_service.dart';
import 'package:maittx/services/song/local_b50_service.dart'; // 导入本地B50服务
import 'package:maittx/services/song/rating_helper.dart';
import 'package:maittx/page/song_detail_page.dart'; // 导入歌曲详情页
import 'dart:io'; // 导入dart:io
import 'package:maittx/widgets/cached_cover_image.dart';

class B50Page extends StatefulWidget {
  final String username;
  final String userId;
  final String avatarUrl;
  final String? localAvatarPath; // 添加本地头像路径

  const B50Page({
    super.key,
    required this.username,
    required this.userId,
    required this.avatarUrl,
    this.localAvatarPath, // 设为可选
  });

  @override
  State<B50Page> createState() => _B50PageState();
}

enum ScoreMode { b50, ap50, pc50 }

class _B50PageState extends State<B50Page> {
  final SongService _songService = SongService();
  final LocalB50Service _localB50Service = LocalB50Service();
  List<Song> _allSongs = [];
  Map<String, dynamic>? _b50Data;
  bool _isLoading = true;
  ScoreMode _currentMode = ScoreMode.b50; // 当前模式

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
    });

    try {
      // 加载歌曲数据
      _allSongs = await _songService.loadSongs();

      // 根据当前模式生成数据
      Map<String, dynamic>? data;
      data = switch (_currentMode) {
        ScoreMode.b50 => await _localB50Service.generateLocalB50(),
        ScoreMode.ap50 => await _localB50Service.generateLocalAP50(),
        ScoreMode.pc50 => await _localB50Service.generateLocalPC50(),
      };
      debugPrint('B50Page: 使用本地数据生成${_getModeTitle()}');
      _b50Data = data;
    } catch (e) {
      debugPrint('加载数据失败: $e');
      _b50Data = null;
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  // 切换模式
  Future<void> _switchMode() async {
    setState(() {
      switch (_currentMode) {
        case ScoreMode.b50:
          _currentMode = ScoreMode.ap50;
          break;
        case ScoreMode.ap50:
          _currentMode = ScoreMode.pc50;
          break;
        case ScoreMode.pc50:
          _currentMode = ScoreMode.b50;
          break;
      }
    });
    await _loadData();
  }

  // 根据songId查找歌曲
  Song? _findSongById(String songId) {
    return _allSongs.firstWhere(
      (song) => song.id == songId,
      orElse: () => Song(
        id: songId,
        title: '未知歌曲',
        artist: '未知艺术家',
        imageUrl: '',
        category: '未知分类',
        gameVersion: '未知版本',
        difficulties: const [],
        chartType: '未知',
        alias: const [],
        bpm: '0',
      ),
    );
  }

  // 获取难度颜色
  Color _getDifficultyColor(String levelLabel) {
    return RatingHelper.getDifficultyColor(levelLabel);
  }

  // 获取评级图片资源路径
  String _getRateImagePath(double achievements) {
    return RatingHelper.getRateImagePath(achievements);
  }

  // 根据难度标签查找对应的难度索引
  int? _findDifficultyIndexByLabel(Song song, String levelLabel) {
    for (int i = 0; i < song.difficulties.length; i++) {
      if (song.difficulties[i].label.toLowerCase() ==
          levelLabel.toLowerCase()) {
        return i;
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    // 添加调试输出
    debugPrint('=== B50Page数据 ===');
    debugPrint('Rating: ${_b50Data?['rating']}');
    debugPrint('Charts类型: ${_b50Data?['charts']?.runtimeType}');
    debugPrint('Charts长度: ${(_b50Data?['charts'] as dynamic)?.length ?? 0}个');

    final rating = _b50Data?['rating'] ?? 0;

    // 获取dx和sd谱面数据
    List<dynamic> dxCharts = [];
    List<dynamic> sdCharts = [];

    try {
      final chartsData = _b50Data?['charts'];
      if (chartsData is Map<String, dynamic>) {
        // 检查dx键
        if (chartsData.containsKey('dx') && chartsData['dx'] is List) {
          dxCharts = chartsData['dx'] as List<dynamic>;
          debugPrint('DX谱面数: ${dxCharts.length}');
        }

        // 检查sd键
        if (chartsData.containsKey('sd') && chartsData['sd'] is List) {
          sdCharts = chartsData['sd'] as List<dynamic>;
          debugPrint('SD谱面数: ${sdCharts.length}');
        }
      } else if (chartsData is List) {
        // 如果charts直接是一个列表，则根据is_dx属性分类
        dxCharts = chartsData.where((chart) => chart['is_dx'] == true).toList();
        sdCharts = chartsData
            .where((chart) => chart['is_dx'] == false)
            .toList();
      }
    } catch (e) {
      debugPrint('处理charts数据结构时出错: $e');
    }

    // 为每个谱面计算DX Rating值
    for (var chart in dxCharts) {
      final double ds = _safeParseDouble(chart['ds']);
      final double achievements = _safeParseDouble(chart['achievements']);
      chart['dx_rating'] = RatingHelper.calculateDxRating(
        ds,
        achievements,
        fc: chart['fc']?.toString() ?? '',
      );
    }

    for (var chart in sdCharts) {
      final double ds = _safeParseDouble(chart['ds']);
      final double achievements = _safeParseDouble(chart['achievements']);
      chart['dx_rating'] = RatingHelper.calculateDxRating(
        ds,
        achievements,
        fc: chart['fc']?.toString() ?? '',
      );
    }

    int compareCharts(dynamic a, dynamic b) {
      if (_currentMode == ScoreMode.pc50) {
        final playCountComparison = _safeParseInt(
          b['play_count'],
        ).compareTo(_safeParseInt(a['play_count']));
        if (playCountComparison != 0) {
          return playCountComparison;
        }
      }
      final int aDxRating = a['dx_rating'] as int? ?? 0;
      final int bDxRating = b['dx_rating'] as int? ?? 0;
      return bDxRating.compareTo(aDxRating);
    }

    dxCharts.sort(compareCharts);
    sdCharts.sort(compareCharts);

    // 限制数量
    final List<dynamic> b15 = dxCharts.take(15).toList();
    final List<dynamic> b35 = sdCharts.take(35).toList();

    // 计算总Rating
    final int totalRating =
        b15.fold<int>(
          0,
          (sum, chart) => sum + (chart['dx_rating'] as int? ?? 0),
        ) +
        b35.fold<int>(
          0,
          (sum, chart) => sum + (chart['dx_rating'] as int? ?? 0),
        );

    // 尝试从dx和sd列表中输出样例数据
    final mode = _modePrefix;
    if (b15.isNotEmpty) {
      debugPrint('=== ${mode}15样例 ===');
      debugPrint(b15.first.toString());
      final double ds = _safeParseDouble(b15.first['ds']);
      final double achievements = _safeParseDouble(b15.first['achievements']);
      debugPrint(
        '定数: $ds, 达成率: $achievements%, 计算得DX Rating: ${b15.first['dx_rating']}',
      );
    }

    if (b35.isNotEmpty) {
      debugPrint('=== ${mode}35样例 ===');
      debugPrint(b35.first.toString());
      final double ds = _safeParseDouble(b35.first['ds']);
      final double achievements = _safeParseDouble(b35.first['achievements']);
      debugPrint(
        '定数: $ds, 达成率: $achievements%, 计算得DX Rating: ${b35.first['dx_rating']}',
      );
    }

    // 计算出总分
    debugPrint('计算得总Rating: $totalRating, 数据源Rating: $rating');

    return Scaffold(
      appBar: AppBar(
        title: Text(_getModeTitle()),
        actions: [
          IconButton(
            onPressed: _isLoading ? null : _switchMode,
            icon: Icon(_getModeIcon()),
            tooltip: _getSwitchTooltip(),
          ),
        ],
      ),
      body: ResponsivePageFrame(
        maxWidth: 1440,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : CustomScrollView(
                slivers: [
                  // 用户信息卡片
                  SliverToBoxAdapter(child: _buildUserInfoCard(rating)),

                  // B35部分 (标准谱面)
                  SliverToBoxAdapter(
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(8.0),
                      color: Colors.blue[100],
                      child: Text(
                        '${_modePrefix}35',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16.0,
                        ),
                      ),
                    ),
                  ),

                  // B35成绩列表
                  _buildSliverScoreList(b35, false),

                  // B15部分 (DX谱面)
                  SliverToBoxAdapter(
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(8.0),
                      color: Colors.pink[100],
                      child: Text(
                        '${_modePrefix}15',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16.0,
                        ),
                      ),
                    ),
                  ),

                  // B15成绩列表
                  _buildSliverScoreList(b15, true),
                  // 增加底部填充，避免被全面屏小白条遮挡
                  SliverToBoxAdapter(child: SizedBox(height: 12.0)),
                ],
              ),
      ),
    );
  }

  // 构建用户信息卡片
  Widget _buildUserInfoCard(int rating) {
    return Card(
      margin: const EdgeInsets.all(8.0),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Row(
          children: [
            // 用户头像 - 优先显示本地头像
            CircleAvatar(
              radius: 40,
              backgroundImage:
                  (widget.localAvatarPath != null &&
                      widget.localAvatarPath!.isNotEmpty)
                  ? FileImage(File(widget.localAvatarPath!))
                  : (widget.avatarUrl.isNotEmpty
                            ? NetworkImage(widget.avatarUrl)
                            : null)
                        as ImageProvider?,
              child:
                  (widget.localAvatarPath == null ||
                          widget.localAvatarPath!.isEmpty) &&
                      widget.avatarUrl.isEmpty
                  ? const Icon(Icons.person, size: 40)
                  : null,
            ),

            const SizedBox(width: 16.0),

            // 用户信息
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.username,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (widget.userId.isNotEmpty) Text('ID: ${widget.userId}'),
                  const SizedBox(height: 8.0),
                  _buildRatingDisplay(rating),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // 新增：构建 Rating 显示
  Widget _buildRatingDisplay(int rating) {
    String plateName;
    if (rating < 1000) {
      plateName = 'normal';
    } else if (rating < 2000) {
      plateName = 'blue';
    } else if (rating < 4000) {
      plateName = 'green';
    } else if (rating < 7000) {
      plateName = 'orange';
    } else if (rating < 10000) {
      plateName = 'red';
    } else if (rating < 12000) {
      plateName = 'purple';
    } else if (rating < 13000) {
      plateName = 'bronze';
    } else if (rating < 14000) {
      plateName = 'silver';
    } else if (rating < 14500) {
      plateName = 'gold';
    } else if (rating < 15000) {
      plateName = 'platinum';
    } else {
      plateName = 'rainbow';
    }

    final String plateImagePath =
        'assets/images/mmd_rating_plate_$plateName.png';

    // 将 rating 数字转换为图片列表
    List<Widget> numberImages = rating.toString().split('').map((digit) {
      return Image.asset(
        'assets/images/mmd_player_num_drating_$digit.png',
        height: 12, // 减小数字大小
        fit: BoxFit.contain,
        errorBuilder: (context, error, stackTrace) {
          // 如果数字图片加载失败，可以显示一个占位符或原始数字
          return Text(
            digit,
            style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.bold,
              fontSize: 12,
            ),
          );
        },
      );
    }).toList();

    return Stack(
      alignment: Alignment.centerRight, // 整体靠右对齐
      children: [
        // 背景板
        Image.asset(
          plateImagePath,
          height: 30, // 根据实际图片调整
          fit: BoxFit.contain,
          errorBuilder: (context, error, stackTrace) {
            // 如果背景板图片加载失败，使用备用背景
            return Image.asset(
              'assets/images/mmd_player_rating_box.png',
              height: 30,
              fit: BoxFit.contain,
            );
          },
        ),
        // 数字图片
        Padding(
          padding: const EdgeInsets.only(right: 6.0), // 添加右边距，微调位置
          child: Row(mainAxisSize: MainAxisSize.min, children: numberImages),
        ),
      ],
    );
  }

  // 构建成绩列表
  Widget _buildSliverScoreList(List<dynamic> charts, bool isDx) {
    if (charts.isEmpty) {
      return SliverToBoxAdapter(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(20.0),
            child: Text(switch (_currentMode) {
              ScoreMode.b50 => isDx ? '无DX谱面成绩数据' : '无标准谱面成绩数据',
              ScoreMode.ap50 => isDx ? '无AP新歌成绩数据' : '无AP旧歌成绩数据',
              ScoreMode.pc50 => isDx ? '无PC新歌成绩数据' : '无PC旧歌成绩数据',
            }, style: const TextStyle(fontSize: 16, color: Colors.grey)),
          ),
        ),
      );
    }

    return SliverPadding(
      padding: const EdgeInsets.fromLTRB(8.0, 8.0, 8.0, 0.0), // 添加顶部边距
      sliver: ResponsiveSliverCards(
        delegate: SliverChildBuilderDelegate((context, index) {
          final chart = charts[index];

          // 添加调试输出
          if (index == 0) {
            final mode = _modePrefix;
            debugPrint('=== ${isDx ? '${mode}15' : '${mode}35'}成绩数据结构 ===');
            chart.forEach((key, value) {
              debugPrint('$key: ${value.runtimeType}');
            });
          }

          // 安全获取字段，处理可能的不同数据结构
          String songId = '';
          String levelLabel = '';
          double achievements = 0.0;
          double ds = 0.0;
          String title = '';
          int rank = 0; // 排名
          String fc = ''; // FC状态
          String fs = ''; // FS状态
          int playCount = 0;

          try {
            // 根据API返回的实际数据结构提取信息
            songId =
                chart['song_id']?.toString() ??
                chart['id']?.toString() ??
                chart['cid']?.toString() ??
                '0';

            // 尝试获取难度标签
            if (chart['level_label'] != null) {
              levelLabel = chart['level_label'];
            } else if (chart['level'] != null) {
              levelLabel = chart['level'].toString();
            } else if (chart['level_index'] != null) {
              // 根据level_index映射到难度标签
              int levelIndex = _safeParseInt(chart['level_index']);
              levelLabel = _levelIndexToLabel(levelIndex);
            } else {
              levelLabel = '未知';
            }

            // 尝试获取成绩
            achievements = _safeParseDouble(chart['achievements']);

            // 尝试获取定数
            ds = _safeParseDouble(chart['ds']);

            // 尝试获取评级
            if (chart['rate'] != null) {
            } else {}

            // 尝试获取标题
            title = chart['song_name'] ?? chart['title'] ?? '未知歌曲';

            // 尝试获取FC状态
            fc = chart['fc'] ?? '';

            // 尝试获取FS状态
            fs = chart['fs'] ?? '';

            playCount = _safeParseInt(chart['play_count']);

            // 排名
            rank = index + 1;
          } catch (e) {
            debugPrint('解析第${index + 1}个成绩数据出错: $e');
            if (e is FormatException) {
              debugPrint(
                '错误数据: level_index=${chart['level_index']}, rate=${chart['rate']}',
              );
            }
          }

          // 查找歌曲信息
          final Song? song = _findSongById(songId);

          // 获取歌曲封面URL
          final String imageUrl = song?.imageUrl ?? '';

          // 获取评级图片资源路径
          final String rateImagePath = _getRateImagePath(achievements);

          return InkWell(
            onTap: () {
              if (song != null) {
                // 查找该成绩对应的难度索引
                int? targetDifficultyIndex = _findDifficultyIndexByLabel(
                  song,
                  levelLabel,
                );

                // SongDetailPage中的难度是倒序的，需要进行映射
                int? mappedDifficultyIndex;
                if (targetDifficultyIndex != null) {
                  final int actualDifficultiesCount = song.difficulties.length;
                  mappedDifficultyIndex =
                      actualDifficultiesCount - 1 - targetDifficultyIndex;
                }

                // 导航到歌曲详情页（添加动画效果）
                Navigator.push(
                  context,
                  PageRouteBuilder(
                    pageBuilder: (context, animation, secondaryAnimation) =>
                        SongDetailPage(
                          song: song,
                          initialDifficultyIndex: mappedDifficultyIndex ?? -1,
                        ),
                    transitionsBuilder:
                        (context, animation, secondaryAnimation, child) {
                          // 从右向左滑动进入，退出时从左向右滑动退出
                          const begin = Offset(1.0, 0.0); // 页面从右侧开始
                          const end = Offset.zero; // 页面最终位置
                          const curve = Curves.easeInOut; // 动画曲线

                          var tween = Tween(
                            begin: begin,
                            end: end,
                          ).chain(CurveTween(curve: curve));

                          return SlideTransition(
                            position: animation.drive(tween),
                            child: child,
                          );
                        },
                    transitionDuration: const Duration(
                      milliseconds: 300,
                    ), // 设置动画持续时间
                  ),
                );
              } else {
                // 如果找不到歌曲信息，显示一个提示
                Fluttertoast.showToast(msg: '找不到该歌曲的详细信息');
              }
            },
            child: Card(
              margin: const EdgeInsets.only(bottom: 8.0),
              color: isDx ? Colors.pink[50] : Colors.blue[50],
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              child: Padding(
                padding: const EdgeInsets.all(12.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 第一行：序号+标题+游玩次数（PC50模式下）
                    Row(
                      children: [
                        // 排名
                        Container(
                          width: 24,
                          height: 24,
                          alignment: Alignment.center,
                          margin: const EdgeInsets.only(right: 8),
                          decoration: BoxDecoration(
                            color: _getRankColor(rank),
                            shape: BoxShape.circle,
                          ),
                          child: Text(
                            rank.toString(),
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                              color: Colors.white,
                            ),
                          ),
                        ),

                        // 标题
                        Expanded(
                          child: Text(
                            song?.title ?? title,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 1,
                          ),
                        ),
                        if (playCount > 0)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6.0,
                              vertical: 2.0,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.lightGreen[100],
                              borderRadius: BorderRadius.circular(4.0),
                            ),
                            child: Text(
                              '游玩 $playCount 次',
                              style: TextStyle(
                                color: Colors.green[800],
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                              ),
                            ),
                          ),
                      ],
                    ),

                    const SizedBox(height: 8),

                    // 第二行：歌曲封面（左）+ 达成率和Rating（右）
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 歌曲封面
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: Container(
                            width: 85,
                            height: 85,
                            color: Colors.grey[300],
                            child: imageUrl.isNotEmpty
                                ? CachedCoverImage(
                                    imageUrl: imageUrl,
                                    fit: BoxFit.cover,
                                    errorWidget: const Icon(
                                      Icons.music_note,
                                      size: 30,
                                    ),
                                  )
                                : const Icon(Icons.music_note, size: 30),
                          ),
                        ),

                        const SizedBox(width: 12),

                        // 右侧信息区域
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // 达成率和Rating
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  // 达成率（左）
                                  Text(
                                    '${achievements.toStringAsFixed(4)}%',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 16,
                                      color: Colors.deepPurple,
                                    ),
                                  ),

                                  // Rating（右）
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6.0,
                                      vertical: 2.0,
                                    ),
                                    decoration: BoxDecoration(
                                      color: Colors.grey[800],
                                      borderRadius: BorderRadius.circular(4.0),
                                    ),
                                    child: Text(
                                      'Rating: ${chart['dx_rating']}',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.bold,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                ],
                              ),

                              const SizedBox(height: 8),

                              // FC/FS/评级图标行
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  // FC/FS图标组（左）
                                  Row(
                                    children: [
                                      // FC图标 - 根据fc状态显示不同图标
                                      if (fc.isNotEmpty) _buildFcBadge(fc),

                                      const SizedBox(width: 6),

                                      // FS图标 - 根据fs状态显示不同图标
                                      if (fs.isNotEmpty &&
                                          (fs.toLowerCase() == 'fs' ||
                                              fs.toLowerCase() == 'fsp' ||
                                              fs.toLowerCase() == 'fsd' ||
                                              fs.toLowerCase() == 'fsdp'))
                                        _buildFsBadge(fs),
                                    ],
                                  ),

                                  // 评级图标（右）
                                  SizedBox(
                                    height: 24,
                                    child: Image.asset(
                                      rateImagePath,
                                      fit: BoxFit.contain,
                                    ),
                                  ),
                                ],
                              ),

                              const SizedBox(height: 8),

                              // 难度标签+定数+谱面类型
                              Row(
                                children: [
                                  // 难度标签
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6.0,
                                      vertical: 3.0,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _getDifficultyColor(levelLabel),
                                      borderRadius: BorderRadius.circular(4.0),
                                    ),
                                    child: Text(
                                      levelLabel,
                                      style: TextStyle(
                                        color: levelLabel == 'Re:MASTER'
                                            ? Colors.black
                                            : Colors.white,
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),

                                  const SizedBox(width: 8.0),

                                  // 定数
                                  Text(
                                    (song?.isUtage ?? false)
                                        ? formatUtageDifficultyValue(ds)
                                        : ds.toStringAsFixed(1),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),

                                  const Spacer(),

                                  // 谱面类型图标
                                  if (song?.chartType == '标准谱面')
                                    Image.asset(
                                      'assets/images/ic_standard.png',
                                      height: 18,
                                    )
                                  else if (song?.chartType == 'DX谱面')
                                    Image.asset(
                                      'assets/images/ic_deluxe.png',
                                      height: 18,
                                    )
                                  else if (song?.chartType == '宴会场')
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6.0,
                                        vertical: 2.0,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.brown[100],
                                        borderRadius: BorderRadius.circular(
                                          10.0,
                                        ),
                                      ),
                                      child: const Text(
                                        '宴会场',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    )
                                  else
                                    Image.asset(
                                      isDx
                                          ? 'assets/images/ic_deluxe.png'
                                          : 'assets/images/ic_standard.png',
                                      height: 18,
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        }, childCount: charts.length),
      ),
    );
  }

  // 构建FC状态徽章
  Widget _buildFcBadge(String fcStatus) {
    // 根据FC状态设置颜色和文本
    Color bgColor;
    Color textColor;
    String displayText;

    switch (fcStatus.toLowerCase()) {
      case 'fc':
        displayText = 'FC';
        bgColor = Colors.green[100]!;
        textColor = Colors.green;
        break;
      case 'fcp':
        displayText = 'FC+';
        bgColor = Colors.green[200]!;
        textColor = Colors.green[800]!;
        break;
      case 'ap':
        displayText = 'AP';
        bgColor = Colors.amber[100]!;
        textColor = Colors.amber[800]!;
        break;
      case 'app':
        displayText = 'AP+';
        bgColor = Colors.amber[200]!;
        textColor = Colors.amber[900]!;
        break;
      default:
        displayText = fcStatus.toUpperCase();
        bgColor = Colors.green[50]!;
        textColor = Colors.green;
    }

    // 使用统一的小标签样式
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        displayText,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: textColor,
        ),
      ),
    );
  }

  // 构建FS状态徽章
  Widget _buildFsBadge(String fsStatus) {
    // 根据FS状态设置颜色和文本
    Color bgColor;
    Color textColor;
    String displayText;

    switch (fsStatus.toLowerCase()) {
      case 'fs':
        displayText = 'FS';
        bgColor = Colors.blue[100]!;
        textColor = Colors.blue;
        break;
      case 'fsp':
        displayText = 'FS+';
        bgColor = Colors.blue[200]!;
        textColor = Colors.blue[800]!;
        break;
      case 'fsd':
        displayText = 'FDX';
        bgColor = Colors.indigo[100]!;
        textColor = Colors.indigo[800]!;
        break;
      case 'fsdp':
        displayText = 'FDX+';
        bgColor = Colors.indigo[200]!;
        textColor = Colors.indigo[900]!;
        break;
      default:
        return const SizedBox.shrink(); // 不显示其他状态
    }

    // 使用统一的小标签样式
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        displayText,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.bold,
          color: textColor,
        ),
      ),
    );
  }

  // 将level_index转换为level_label
  String _levelIndexToLabel(int levelIndex) {
    switch (levelIndex) {
      case 0:
        return 'Basic';
      case 1:
        return 'Advanced';
      case 2:
        return 'Expert';
      case 3:
        return 'Master';
      case 4:
        return 'Re:MASTER';
      default:
        return '未知';
    }
  }

  // 安全解析double值
  double _safeParseDouble(dynamic value) {
    if (value == null) return 0.0;
    if (value is num) return value.toDouble();
    if (value is String) {
      try {
        return double.parse(value);
      } catch (_) {
        return 0.0;
      }
    }
    return 0.0;
  }

  // 安全解析int值
  int _safeParseInt(dynamic value, {int defaultValue = 0}) {
    if (value == null) return defaultValue;
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) {
      try {
        return int.parse(value);
      } catch (_) {
        try {
          return double.parse(value).toInt();
        } catch (_) {
          return defaultValue;
        }
      }
    }
    return defaultValue;
  }

  // 获取排名颜色
  Color _getRankColor(int rank) {
    if (rank <= 3) {
      return Colors.deepOrange;
    } else if (rank <= 10) {
      return Colors.orange;
    } else if (rank <= 20) {
      return Colors.green;
    }
    return Colors.blue;
  }

  // 获取当前模式的标题
  String _getModeTitle() {
    switch (_currentMode) {
      case ScoreMode.b50:
        return 'B50成绩';
      case ScoreMode.ap50:
        return 'AP50成绩';
      case ScoreMode.pc50:
        return 'PC50成绩';
    }
  }

  // 获取当前模式的图标
  IconData _getModeIcon() {
    switch (_currentMode) {
      case ScoreMode.b50:
        return Icons.star;
      case ScoreMode.ap50:
        return Icons.star_border;
      case ScoreMode.pc50:
        return Icons.play_arrow;
    }
  }

  // 获取切换按钮的提示文本
  String _getSwitchTooltip() {
    switch (_currentMode) {
      case ScoreMode.b50:
        return '切换到AP50';
      case ScoreMode.ap50:
        return '切换到PC50';
      case ScoreMode.pc50:
        return '切换到B50';
    }
  }

  String get _modePrefix => switch (_currentMode) {
    ScoreMode.b50 => 'B',
    ScoreMode.ap50 => 'AP',
    ScoreMode.pc50 => 'PC',
  };
}
