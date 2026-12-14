import 'package:maittx/page/responsive_layout.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/models/user_info.dart';
import 'package:maittx/page/song_detail_page.dart';
import 'package:maittx/services/maimai/maimai_raw_score_service.dart';
import 'package:maittx/services/song/song_service.dart';
import 'package:path_provider/path_provider.dart';
import 'package:maittx/widgets/cached_cover_image.dart';
import 'package:fluttertoast/fluttertoast.dart';

// 定义版本模型
class GameVersion {
  final String name; // 用于数据映射和搜索
  final String imageName;
  final String displayName; // 新增：用于界面显示

  GameVersion(this.name, this.imageName, this.displayName);
}

// 定义旧框歌曲进度状态枚举
enum OldVersionSongState {
  notPlayed, // 未游玩
  cleared, // 已通关（80分以上）
  fcOrAbove, // FC或以上
  fdx, // FDX
}

class OldVersionProgressPage extends StatefulWidget {
  const OldVersionProgressPage({super.key});

  @override
  State<OldVersionProgressPage> createState() => _OldVersionProgressPageState();
}

class _OldVersionProgressPageState extends State<OldVersionProgressPage>
    with SingleTickerProviderStateMixin {
  bool _isLoading = true;
  final SongService _songService = SongService();
  final MaimaiRawScoreService _rawScoreService = MaimaiRawScoreService();
  final UserInfo _userInfo = UserInfo();
  List<Song> _allSongs = [];
  List<Song> _oldVersionSongs = []; // 旧框歌曲列表
  List<dynamic> _userRecords = []; // 原始成绩数据
  Map<String, dynamic> _songRecords = {}; // 处理过的成绩数据 <songId, record>
  Map<String, int> _playCounts = {};

  int _displayState = 0; // 0: 通关, 1: FC, 2: SSS, 3: AP, 4: FDX
  bool _filterUnfinished = false; // 是否只显示未完成的歌曲
  late TabController _tabController;

  // 难度名称和颜色
  final List<String> _difficultyNames = [
    'Basic',
    'Advanced',
    'Expert',
    'Master',
    'Re:Master',
  ];
  final List<Color> _difficultyColors = [
    Colors.green,
    Colors.orange,
    Colors.red,
    Colors.purple,
    Color(0xFFB476DB), // 浅紫色
  ];

  // 旧框版本列表 - DX版本之前的版本
  final List<GameVersion> _oldVersionList = [
    GameVersion("maimai", "maimai.png", "maimai(真)"),
    GameVersion("maimai+", "maimai_plus.png", "maimai+(真)"),
    GameVersion("Green", "maimai_green.png", "Green(超)"),
    GameVersion("Green+", "maimai_green_plus.png", "Green+(檄)"),
    GameVersion("Orange", "maimai_orange.png", "Orange(橙)"),
    GameVersion("Orange+", "maimai_orange_plus.png", "Orange+(晓)"),
    GameVersion("Pink", "maimai_pink.png", "Pink(桃)"),
    GameVersion("Pink+", "maimai_pink_plus.png", "Pink+(樱)"),
    GameVersion("Murasaki", "maimai_murasaki.png", "Murasaki(紫)"),
    GameVersion("Murasaki+", "maimai_murasaki_plus.png", "Murasaki+(堇)"),
    GameVersion("Milk", "maimai_milk.png", "Milk(白)"),
    GameVersion("Milk+", "maimai_milk_plus.png", "Milk+(雪)"),
    GameVersion("Finale", "maimai_finale.png", "Finale(辉)"),
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: 5,
      vsync: this,
      initialIndex: 3,
    ); // 默认选择 Master
    _tabController.addListener(_handleTabChange);
    _loadData();
  }

  @override
  void dispose() {
    _tabController.removeListener(_handleTabChange);
    _tabController.dispose();
    super.dispose();
  }

  void _handleTabChange() {
    if (!_tabController.indexIsChanging) {
      setState(() {
        _processRecords();
      });
    }
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
    });

    try {
      await _userInfo.loadFromStorage();

      // 加载歌曲数据
      _allSongs = await _songService.loadSongs();
      _playCounts = await _rawScoreService.loadPlayCounts();

      // 过滤出旧框歌曲（非DX版本的歌曲）
      _oldVersionSongs = _allSongs.where((song) {
        // 判断是否为旧框歌曲（DX版本之前）
        bool isOldVersion = _oldVersionList.any(
          (version) => version.name == song.gameVersion,
        );
        return isOldVersion && song.chartType != '宴会场';
      }).toList();

      // 加载用户成绩
      final directory = await getApplicationDocumentsDirectory();
      final file = File('${directory.path}/user_records.json');
      if (await file.exists()) {
        final content = await file.readAsString();
        _userRecords = jsonDecode(content);
        _processRecords();
      }
    } catch (e) {
      if (mounted) {
        Fluttertoast.showToast(msg: '加载数据失败: $e');
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  // 从全部成绩中提取当前选择难度的成绩
  void _processRecords() {
    _songRecords = {};
    for (var record in _userRecords) {
      if (record['level_index'] == _tabController.index) {
        _songRecords[record['song_id'].toString()] = record;
      }
    }
  }

  // 获取歌曲的状态
  OldVersionSongState _getSongState(dynamic record) {
    if (record == null) return OldVersionSongState.notPlayed;

    final achievements = (record['achievements'] ?? 0.0) as double;
    final fc = record['fc']?.toString() ?? '';
    final fs = record['fs']?.toString() ?? '';

    // FDX判断
    if (fs == 'fsd' || fs == 'fsdp') {
      return OldVersionSongState.fdx;
    }

    // FC或以上判断
    if (fc.isNotEmpty && fc != ' ') {
      return OldVersionSongState.fcOrAbove;
    }

    // 已通关判断（80分以上）
    if (achievements >= 80.0) {
      return OldVersionSongState.cleared;
    }

    return OldVersionSongState.notPlayed;
  }

  // 判断歌曲在当前显示模式下是否"已完成"
  bool _isSongFinished(Song song) {
    final record = _songRecords[song.id];
    if (record == null) return false;
    final achievements = (record['achievements'] ?? 0.0) as double;
    final fc = record['fc']?.toString() ?? '';
    final fs = record['fs']?.toString() ?? '';
    switch (_displayState) {
      case 0: // 通关
        return achievements >= 80.0;
      case 1: // FC
        return fc == 'fc' || fc == 'fcp';
      case 2: // SSS
        return achievements > 100.0;
      case 3: // AP
        return fc == 'ap' || fc == 'app';
      case 4: // FDX
        return fs == 'fsd' || fs == 'fsdp';
      default:
        return false;
    }
  }

  // 获取歌曲列表，应用排序和筛选
  List<Song> _getFilteredSongs() {
    final difficultyIndex = _tabController.index;

    // 根据当前显示模式和筛选状态处理歌曲
    // 过滤掉没有当前难度的歌曲（如部分歌曲没有 Re:Master）
    var songs = _oldVersionSongs.where((song) {
      return song.difficulties.length > difficultyIndex;
    }).toList();

    // 如果启用了未完成筛选，过滤出未完成的歌曲
    if (_filterUnfinished) {
      songs = songs.where((song) => !_isSongFinished(song)).toList();
    }

    // 按完成状态排序：已完成的在前面
    songs.sort((a, b) {
      final aFinished = _isSongFinished(a);
      final bFinished = _isSongFinished(b);

      if (aFinished && !bFinished) {
        return -1; // a完成了，b没完成，a排前面
      } else if (!aFinished && bFinished) {
        return 1; // a没完成，b完成了，b排前面
      } else {
        // 相同完成状态下，按版本排序
        final aVersionIndex = _oldVersionList.indexWhere(
          (v) => v.name == a.gameVersion,
        );
        final bVersionIndex = _oldVersionList.indexWhere(
          (v) => v.name == b.gameVersion,
        );
        return aVersionIndex.compareTo(bVersionIndex);
      }
    });

    return songs;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('旧框进度查询')),
      body: ResponsivePageFrame(
        maxWidth: 1440,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  _buildControlPanel(),
                  TabBar(
                    controller: _tabController,
                    tabs: List.generate(_difficultyNames.length, (index) {
                      return Tab(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            _difficultyNames[index],
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: _difficultyColors[index],
                              fontWeight: FontWeight.bold,
                              fontSize: 14,
                            ),
                          ),
                        ),
                      );
                    }),
                    indicatorColor: _difficultyColors[_tabController.index],
                    onTap: (index) {
                      setState(() {
                        _processRecords();
                      });
                    },
                    isScrollable: false,
                    labelColor: Colors.black,
                    unselectedLabelColor: Colors.grey,
                    indicatorSize: TabBarIndicatorSize.tab,
                    labelPadding: const EdgeInsets.symmetric(horizontal: 4.0),
                  ),
                  Expanded(child: _buildSongGrid()),
                ],
              ),
      ),
    );
  }

  Widget _buildControlPanel() {
    return Padding(
      padding: const EdgeInsets.all(12.0),
      child: Row(
        children: [
          // 勾选框：筛选未完成歌曲
          Row(
            children: [
              Checkbox(
                value: _filterUnfinished,
                onChanged: (bool? value) {
                  setState(() {
                    _filterUnfinished = value ?? false;
                  });
                },
              ),
              const Text('仅显示未完成', style: TextStyle(fontSize: 14)),
              const SizedBox(width: 8),
            ],
          ),

          const Spacer(),

          // 显示模式按钮 - 切换不同状态的图标显示
          _buildToggleButton(
            icon: [
              Icons.check_circle, // 通关
              Icons.military_tech, // FC
              Icons.star, // SSS
              Icons.auto_awesome, // AP
              Icons.verified, // FDX
            ][_displayState],
            text: [
              '通关(霸者)',
              'FC(舞极)',
              'SSS(舞将)',
              'AP(舞神)',
              'FDX(舞舞舞)',
            ][_displayState],
            onPressed: () {
              setState(() {
                _displayState = (_displayState + 1) % 5;
              });
            },
          ),
        ],
      ),
    );
  }

  // 构建一个通用样式的切换按钮
  Widget _buildToggleButton({
    required IconData icon,
    String? text,
    required VoidCallback onPressed,
  }) {
    return ElevatedButton(
      onPressed: onPressed,
      style: ElevatedButton.styleFrom(
        padding: text != null
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 12)
            : const EdgeInsets.all(12),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12.0),
        ),
        elevation: 0,
        minimumSize: const Size(56, 48), // 给图标按钮一个合适的大小
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 20),
          if (text != null) ...[const SizedBox(width: 8), Text(text)],
        ],
      ),
    );
  }

  Widget _buildSongGrid() {
    final filteredSongs = _getFilteredSongs();
    if (filteredSongs.isEmpty) {
      return const Center(child: Text('没有找到符合条件的旧框歌曲'));
    }
    // 统计数据（基于当前难度有谱面的歌曲）
    int totalCount = filteredSongs.length;
    int clearedCount = 0, fcCount = 0, fdxCount = 0, sssCount = 0, apCount = 0;
    for (var song in filteredSongs) {
      final record = _songRecords[song.id];
      final state = _getSongState(record);
      final achievements = (record?['achievements'] ?? 0.0) as double;
      if (state != OldVersionSongState.notPlayed) clearedCount++;
      // FC计数包含 fc/fcp 以及 ap/app
      if (record != null) {
        final fc = record['fc']?.toString() ?? '';
        if (fc == 'fc' || fc == 'fcp' || fc == 'ap' || fc == 'app') {
          fcCount++;
        }
        if (fc == 'ap' || fc == 'app') {
          apCount++;
        }
      }
      if (state == OldVersionSongState.fdx) fdxCount++;
      if (achievements > 100.0) sssCount++;
    }
    // 按版本分组和排序
    final groupedSongs = <String, List<Song>>{};
    for (var song in filteredSongs) {
      if (!groupedSongs.containsKey(song.gameVersion)) {
        groupedSongs[song.gameVersion] = [];
      }
      groupedSongs[song.gameVersion]!.add(song);
    }

    // 按版本排序
    final sortedVersions = groupedSongs.keys.toList()
      ..sort((a, b) {
        final indexA = _oldVersionList.indexWhere((v) => v.name == a);
        final indexB = _oldVersionList.indexWhere((v) => v.name == b);
        return indexA.compareTo(indexB);
      });

    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: _buildStatsHeader(
            total: totalCount,
            clearedCount: clearedCount,
            fcCount: fcCount,
            fdxCount: fdxCount,
            filteredCount: filteredSongs.length,
            sssCount: sssCount,
            apCount: apCount,
          ),
        ),
        ...sortedVersions.expand((version) {
          final songsInVersion = groupedSongs[version]!;

          // 进一步按完成状态排序：已完成的在前面
          songsInVersion.sort((a, b) {
            final aFinished = _isSongFinished(a);
            final bFinished = _isSongFinished(b);

            if (aFinished && !bFinished) {
              return -1; // a完成了，b没完成，a排前面
            } else if (!aFinished && bFinished) {
              return 1; // a没完成，b完成了，b排前面
            } else {
              // 相同完成状态下，保持原顺序
              return 0;
            }
          });

          return [
            SliverToBoxAdapter(child: _buildVersionHeader(version)),
            SliverPadding(
              padding: const EdgeInsets.all(8.0),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 100,
                  childAspectRatio: 1.0,
                  crossAxisSpacing: 8,
                  mainAxisSpacing: 8,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final song = songsInVersion[index];
                  final record = _songRecords[song.id];
                  final state = _getSongState(record);
                  return OldVersionSongItem(
                    song: song,
                    record: record,
                    state: state,
                    difficulty: _tabController.index,
                    displayState: _displayState,
                    isFinished: _isSongFinished(song),
                    playCount: _playCountFor(song.id, _tabController.index),
                  );
                }, childCount: songsInVersion.length),
              ),
            ),
          ];
        }),
      ],
    );
  }

  Widget _buildStatsHeader({
    required int total,
    required int clearedCount,
    required int fcCount,
    required int fdxCount,
    required int filteredCount,
    required int sssCount,
    required int apCount,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Column(
        children: [
          if (_filterUnfinished)
            Padding(
              padding: const EdgeInsets.only(bottom: 4.0),
              child: Text(
                '当前显示: $filteredCount/$total首歌曲',
                style: TextStyle(
                  fontSize: 14,
                  color: Colors.grey[600],
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          // 使用Table替代Row，以确保完全均分宽度
          Table(
            columnWidths: const {
              0: FractionColumnWidth(0.2),
              1: FractionColumnWidth(0.2),
              2: FractionColumnWidth(0.2),
              3: FractionColumnWidth(0.2),
              4: FractionColumnWidth(0.2),
            },
            children: [
              TableRow(
                children: [
                  _buildStatItem(
                    'assets/images/Clear.png',
                    clearedCount,
                    total,
                  ),
                  // FC计数包含 ap/app，因此不再减去 apCount
                  _buildStatItem(
                    'assets/images/mmd_player_rtsong_fc.png',
                    fcCount,
                    total,
                  ),
                  _buildStatItem(
                    'assets/images/mmd_player_rtsong_sss.png',
                    sssCount,
                    total,
                  ),
                  _buildStatItem(
                    'assets/images/mmd_player_rtsong_ap.png',
                    apCount,
                    total,
                  ),
                  _buildStatItem(
                    'assets/images/mmd_player_rtsong_fsd.png',
                    fdxCount,
                    total,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildStatItem(String iconAsset, int count, int total) {
    double iconWidth = 40;
    double iconHeight = 20;
    // FC、AP、FDX图标宽高一致
    if (iconAsset.contains('fc.png') ||
        iconAsset.contains('ap.png') ||
        iconAsset.contains('fsd.png')) {
      iconWidth = iconHeight;
    }
    return Container(
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(vertical: 2.0),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Image.asset(
            iconAsset,
            width: iconWidth,
            height: iconHeight,
            fit: BoxFit.contain,
          ),
          SizedBox(width: 0.5),
          Text(
            '$count/$total',
            style: const TextStyle(fontSize: 12),
            maxLines: 1,
          ),
        ],
      ),
    );
  }

  Widget _buildVersionHeader(String version) {
    final versionObj = _oldVersionList.firstWhere((v) => v.name == version);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
      child: Row(
        children: [
          Image.asset('assets/images/${versionObj.imageName}', height: 24),
          const SizedBox(width: 8),
          Text(
            versionObj.displayName, // 用 displayName 展示
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 16,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        ],
      ),
    );
  }

  int? _playCountFor(String songId, int difficultyIndex) {
    if (!_userInfo.showPlayCountInProgress) {
      return null;
    }
    return _playCounts[_rawScoreService.keyFor(songId, difficultyIndex)];
  }
}

// 旧框歌曲项目Widget
class OldVersionSongItem extends StatelessWidget {
  final Song song;
  final dynamic record;
  final OldVersionSongState state;
  final int difficulty;
  final int displayState;
  final bool isFinished; // 在当前显示模式下是否已完成
  final int? playCount;

  const OldVersionSongItem({
    super.key,
    required this.song,
    required this.record,
    required this.state,
    required this.difficulty,
    required this.displayState,
    required this.isFinished,
    this.playCount,
  });

  @override
  Widget build(BuildContext context) {
    Widget? stateIcon;
    bool showIcon = false;
    if (record != null) {
      final achievements = (record['achievements'] ?? 0.0) as double;
      final fc = record['fc']?.toString() ?? '';
      final fs = record['fs']?.toString() ?? '';
      switch (displayState) {
        case 0:
          showIcon = achievements >= 80.0;
          if (showIcon) {
            stateIcon = Image.asset('assets/images/Clear.png');
          }
          break;
        case 1:
          // 在“FC”显示模式下，FC/FCP 以及 AP/APP 均视为“FC及以上”，同时显示其原本图标
          showIcon = fc == 'fc' || fc == 'fcp' || fc == 'ap' || fc == 'app';
          if (showIcon) {
            if (fc == 'fcp') {
              stateIcon = Image.asset(
                'assets/images/mmd_player_rtsong_fcp.png',
              );
            } else if (fc == 'fc') {
              stateIcon = Image.asset('assets/images/mmd_player_rtsong_fc.png');
            } else if (fc == 'app') {
              stateIcon = Image.asset(
                'assets/images/mmd_player_rtsong_app.png',
              );
            } else if (fc == 'ap') {
              stateIcon = Image.asset('assets/images/mmd_player_rtsong_ap.png');
            }
          }
          break;
        case 2:
          showIcon = achievements > 100.0;
          if (showIcon) {
            stateIcon = Image.asset('assets/images/mmd_player_rtsong_sss.png');
          }
          break;
        case 3:
          showIcon = fc == 'ap' || fc == 'app';
          if (showIcon) {
            stateIcon = Image.asset('assets/images/mmd_player_rtsong_ap.png');
          }
          break;
        case 4:
          showIcon = fs == 'fsd' || fs == 'fsdp';
          if (showIcon) {
            stateIcon = Image.asset('assets/images/mmd_player_rtsong_fsd.png');
          }
          break;
      }
    }

    return GestureDetector(
      onTap: () {
        // 统一映射逻辑：
        // SongDetailPage中的难度是倒序的 (Re:Master -> Basic)。
        // 此页面中我们得到的difficulty索引是正序的 (Basic -> Re:Master)。
        // 因此，我们需要根据歌曲实际的难度数量进行倒序映射。
        final int actualDifficultiesCount = song.difficulties.length;
        final int mappedDifficultyIndex =
            actualDifficultiesCount - 1 - difficulty;

        Navigator.push(
          context,
          PageRouteBuilder(
            pageBuilder: (context, animation, secondaryAnimation) {
              return SongDetailPage(
                song: song,
                initialDifficultyIndex: mappedDifficultyIndex,
              );
            },
            transitionsBuilder:
                (context, animation, secondaryAnimation, child) {
                  const begin = Offset(1.0, 0.0);
                  const end = Offset.zero;
                  const curve = Curves.ease;
                  var tween = Tween(
                    begin: begin,
                    end: end,
                  ).chain(CurveTween(curve: curve));
                  return SlideTransition(
                    position: animation.drive(tween),
                    child: child,
                  );
                },
          ),
        );
      },
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8.0),
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 歌曲封面 - 使用标准缓存管理器而非懒加载实例
            CachedCoverImage(
              imageUrl: song.imageUrl,
              fit: BoxFit.cover,
              memCacheWidth: 200,
              memCacheHeight: 200,
              placeholder: Container(
                color: Colors.grey[300],
                child: const Icon(Icons.music_note, color: Colors.grey),
              ),
              errorWidget: const Icon(Icons.music_note),
            ),
            // 显示状态图标和黑色遮罩（只在有图标时显示遮罩）
            if (showIcon && stateIcon != null) ...[
              Container(color: Colors.black.withValues(alpha: 0.4)),
              Positioned.fill(
                child: Center(
                  child: SizedBox(width: 35, height: 35, child: stateIcon),
                ),
              ),
            ],
            if (playCount != null)
              Positioned(
                right: 4,
                bottom: 4,
                child: _PlayCountBadge(playCount: playCount!),
              ),
          ],
        ),
      ),
    );
  }
}

class _PlayCountBadge extends StatelessWidget {
  final int playCount;

  const _PlayCountBadge({required this.playCount});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.68),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        '${playCount}PC',
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w700,
          height: 1,
        ),
      ),
    );
  }
}
