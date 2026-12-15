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

// 新增：定义筛选类型枚举
enum _FilterType { version, level }

class PlateProgressPage extends StatefulWidget {
  const PlateProgressPage({super.key});

  @override
  State<PlateProgressPage> createState() => _PlateProgressPageState();
}

class _PlateProgressPageState extends State<PlateProgressPage>
    with SingleTickerProviderStateMixin {
  bool _isLoading = true;
  final SongService _songService = SongService();
  final MaimaiRawScoreService _rawScoreService = MaimaiRawScoreService();
  final UserInfo _userInfo = UserInfo();
  List<Song> _allSongs = [];
  List<dynamic> _userRecords = []; // 原始成绩数据
  Map<String, dynamic> _songRecords = {}; // 处理过的成绩数据 <songId, record>
  Map<String, int> _playCounts = {};

  int _displayMode = 0; // 0: Rank, 1: FC, 2: AP, 3: Sync
  bool _filterUnfinished = false; // 新增：是否只显示未完成
  late TabController _tabController;

  // 筛选相关状态
  _FilterType _filterType = _FilterType.version;
  GameVersion? _selectedVersion;
  String? _selectedLevel;
  List<String> _availableLevels = [];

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

  // 版本列表 - 更新为与 music.json 中的名称一致
  final List<GameVersion> _versionList = [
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
    GameVersion("DX2020", "maimaidx_cn.png", "DX2020(熊、华)"),
    GameVersion("DX2021", "maimaidx_2021.png", "DX2021(爽、煌)"),
    GameVersion("DX2022", "maimaidx_2022.png", "DX2022(宙、星)"),
    GameVersion("DX2023", "maimaidx_2023.png", "DX2023(祭、祝)"),
    GameVersion("DX2024", "maimaidx_2024.png", "DX2024(双、宴)"),
    GameVersion("DX2025", "maimaidx_2025.png", "DX2025(镜)"),
    GameVersion("DX2026", "maimaidx_2026.png", "DX2026(彩)"),
    GameVersion("DX2027", "maimaidx_2027.png", "DX2027(丸、廻)"),
  ];

  @override
  void initState() {
    super.initState();
    _selectedVersion = _versionList.first; // 默认选择maimai版本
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
        // 切换难度Tab时，如果是在按版本筛选，则重新处理成绩
        // 按等级筛选时，此处的Tab切换不影响歌曲列表
        if (_filterType == _FilterType.version) {
          _processRecords();
        }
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

      // 加载用户成绩
      final directory = await getApplicationDocumentsDirectory();
      final file = File('${directory.path}/user_records.json');
      if (await file.exists()) {
        final content = await file.readAsString();
        _userRecords = jsonDecode(content);
        _processRecords();
      }
      // 数据加载完成后，更新可用等级列表
      _updateAvailableLevels();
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

  // 新增：更新可用等级列表的方法
  void _updateAvailableLevels() {
    if (_allSongs.isEmpty) return;

    final Set<String> levelSet = {};
    for (var song in _allSongs) {
      // 遍历所有难度来构建完整的等级列表
      for (var difficulty in song.difficulties) {
        final level = _formatLevel(difficulty.value);
        levelSet.add(level);
      }
    }

    final sortedLevels = levelSet.toList()
      ..sort((a, b) => _levelLabelToValue(b).compareTo(_levelLabelToValue(a)));

    if (mounted) {
      setState(() {
        _availableLevels = sortedLevels;
        if (_selectedLevel == null && _availableLevels.isNotEmpty) {
          _selectedLevel = _availableLevels.first; // 默认选择第一个等级
        }
      });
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

  // 辅助方法：格式化等级标签
  String _formatLevel(double value) {
    final int baseLevel = value.floor();
    if (value >= baseLevel + 0.6) {
      return '$baseLevel+';
    }
    return baseLevel.toString();
  }

  // 辅助方法：为等级标签排序提供权重
  double _levelLabelToValue(String label) {
    if (label.endsWith('+')) {
      return double.parse(label.replaceAll('+', '')) + 0.7;
    }
    return double.parse(label);
  }

  // 新增：辅助方法，获取歌曲的完成度评级，用于排序。返回值越小，评级越高。
  int _getCompletionRank(Song song, {int? difficultyIndex}) {
    // 确定要检查的记录
    dynamic record;
    if (_filterType == _FilterType.version) {
      record = _songRecords[song.id];
    } else {
      if (difficultyIndex == null) return 100; // 未找到难度，视为最低评级
      record = _userRecords.firstWhere(
        (r) =>
            r['song_id'].toString() == song.id &&
            r['level_index'] == difficultyIndex,
        orElse: () => null,
      );
    }

    if (record == null) {
      return 100; // 无记录，视为最低评级
    }

    // 根据显示模式返回评级
    switch (_displayMode) {
      case 0: // Rank
        final achievements = (record['achievements'] ?? 0.0) as double;
        if (achievements >= 100.5) return 0; // SSS+
        if (achievements >= 100.0) return 1; // SSS
        if (achievements >= 99.5) return 2; // SS+
        if (achievements >= 99.0) return 3; // SS
        if (achievements >= 98.0) return 4; // S+
        if (achievements >= 97.0) return 5; // S
        return 100;
      case 1: // FC
        final fc = record['fc']?.toString() ?? '';
        if (fc == 'fcp') return 10;
        if (fc == 'fc') return 11;
        // AP/APP也算作FC完成，但评级更低
        if (fc == 'app') return 12;
        if (fc == 'ap') return 13;
        return 100;
      case 2: // AP
        final fc = record['fc']?.toString() ?? '';
        if (fc == 'app') return 20;
        if (fc == 'ap') return 21;
        return 100;
      case 3: // Sync
        final fs = record['fs']?.toString() ?? '';
        if (fs == 'fsdp') return 30;
        if (fs == 'fsd') return 31;
        if (fs == 'fsp') return 32;
        if (fs == 'fs') return 33;
        return 100;
      default:
        return 100;
    }
  }

  // 辅助方法：根据当前显示模式判断歌曲是否"完成"（即是否显示图标）
  bool _isSongCompleted(Song song, {int? difficultyIndex}) {
    // 确定要检查的记录和难度
    dynamic record;

    if (_filterType == _FilterType.version) {
      // 版本模式下，直接从已处理的记录中获取
      record = _songRecords[song.id];
    } else {
      // 等级模式下，需要从完整记录中查找
      if (difficultyIndex == null) return false;
      record = _userRecords.firstWhere(
        (r) =>
            r['song_id'].toString() == song.id &&
            r['level_index'] == difficultyIndex,
        orElse: () => null,
      );
    }

    if (record == null) {
      return false;
    }

    // 根据显示模式判断
    switch (_displayMode) {
      case 0: // Rank
        final achievements = (record['achievements'] ?? 0.0) as double;
        // S评级或以上算作完成
        return achievements >= 97.0;
      case 1: // FC
        final fc = record['fc']?.toString() ?? '';
        return fc.isNotEmpty && fc != ' ';
      case 2: // AP
        final fc = record['fc']?.toString() ?? '';
        return fc.isNotEmpty && fc != ' ';
      case 3: // Sync
        final fs = record['fs']?.toString() ?? '';
        // 修复：只有在fs为特定值时才算作完成，以匹配图标显示逻辑
        return fs == 'fs' || fs == 'fsp' || fs == 'fsd' || fs == 'fsdp';
      default:
        return false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('牌子进度查询'),
        actions: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Checkbox(
                value: _filterUnfinished,
                onChanged: (bool? value) {
                  setState(() {
                    _filterUnfinished = value ?? false;
                  });
                },
                activeColor: Colors.white,
                checkColor: Theme.of(context).primaryColor,
              ),
              const Text('仅显示未完成'),
              const SizedBox(width: 8), // 增加一点右边距
            ],
          ),
        ],
      ),
      body: ResponsivePageFrame(
        maxWidth: 1440,
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  _buildControlPanel(),
                  // 仅在按版本筛选时显示难度TabBar
                  if (_filterType == _FilterType.version)
                    Container(
                      color: Theme.of(
                        context,
                      ).primaryColor.withValues(alpha: 0.1),
                      child: TabBar(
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
                        labelPadding: const EdgeInsets.symmetric(
                          horizontal: 4.0,
                        ),
                      ),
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
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 300),
              transitionBuilder: (Widget child, Animation<double> animation) {
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0.0, 0.1),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                );
              },
              child: _filterType == _FilterType.version
                  ? _buildVersionSelector()
                  : _buildLevelSelector(),
            ),
          ),
          const SizedBox(width: 8),
          // 筛选模式切换按钮
          _buildToggleButton(
            text: _filterType == _FilterType.version ? '版本' : '等级',
            onPressed: () {
              setState(() {
                if (_filterType == _FilterType.version) {
                  _filterType = _FilterType.level;
                } else {
                  _filterType = _FilterType.version;
                  // 重新处理成绩以适应版本筛选模式，因为_songRecords是根据tabIndex构建的
                  _processRecords();
                }
              });
            },
          ),
          const SizedBox(width: 8),
          // 显示模式按钮
          _buildToggleButton(
            icon: [
              Icons.star,
              Icons.music_note,
              Icons.auto_awesome,
              Icons.sync,
            ][_displayMode],
            text: ['评价', 'FC(极)', 'AP(神)', '同步'][_displayMode],
            onPressed: () {
              setState(() {
                _displayMode = (_displayMode + 1) % 4;
              });
            },
          ),
        ],
      ),
    );
  }

  // 新增：构建一个通用样式的切换按钮
  Widget _buildToggleButton({
    IconData? icon,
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
          if (icon != null) Icon(icon, size: 20),
          if (icon != null && text != null) const SizedBox(width: 8),
          if (text != null) Text(text),
        ],
      ),
    );
  }

  // 新增：构建版本选择器
  Widget _buildVersionSelector() {
    return DropdownButtonFormField<GameVersion>(
      key: const ValueKey('version_selector'),
      isExpanded: true,
      initialValue: _selectedVersion,
      decoration: InputDecoration(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16.0,
          vertical: 8.0,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12.0),
          borderSide: BorderSide(color: Theme.of(context).dividerColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12.0),
          borderSide: BorderSide(
            color: Theme.of(context).dividerColor.withValues(alpha: 0.5),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12.0),
          borderSide: BorderSide(color: Theme.of(context).colorScheme.primary),
        ),
        filled: true,
        fillColor: Theme.of(context).colorScheme.surface,
        labelText: '选择版本',
        floatingLabelBehavior: FloatingLabelBehavior.never,
      ),
      icon: Icon(
        Icons.arrow_drop_down,
        color: Theme.of(context).colorScheme.primary,
      ),
      dropdownColor: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(12.0),
      onChanged: (GameVersion? newValue) {
        setState(() {
          _selectedVersion = newValue;
        });
      },
      items: _versionList.map<DropdownMenuItem<GameVersion>>((
        GameVersion version,
      ) {
        return DropdownMenuItem<GameVersion>(
          value: version,
          child: Row(
            children: [
              Image.asset(
                'assets/images/${version.imageName}',
                width: 28,
                height: 28,
              ),
              const SizedBox(width: 12),
              Text(
                version.displayName, // 修改为显示 displayName
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  // 新增：构建等级选择器
  Widget _buildLevelSelector() {
    return DropdownButtonFormField<String>(
      key: const ValueKey('level_selector'),
      isExpanded: true,
      initialValue: _selectedLevel,
      hint: const Text('选择等级'),
      decoration: InputDecoration(
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16.0,
          vertical: 8.0,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12.0),
          borderSide: BorderSide(color: Theme.of(context).dividerColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12.0),
          borderSide: BorderSide(
            color: Theme.of(context).dividerColor.withValues(alpha: 0.5),
          ),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12.0),
          borderSide: BorderSide(color: Theme.of(context).colorScheme.primary),
        ),
        filled: true,
        fillColor: Theme.of(context).colorScheme.surface,
        labelText: '选择等级',
        floatingLabelBehavior: FloatingLabelBehavior.never,
      ),
      icon: Icon(
        Icons.arrow_drop_down,
        color: Theme.of(context).colorScheme.primary,
      ),
      dropdownColor: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(12.0),
      onChanged: (String? newValue) {
        setState(() {
          _selectedLevel = newValue;
        });
      },
      items: _availableLevels.map<DropdownMenuItem<String>>((String level) {
        return DropdownMenuItem<String>(
          value: level,
          child: Text(
            'Level $level',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildSongGrid() {
    if (_filterType == _FilterType.version) {
      if (_selectedVersion == null) {
        return const Center(child: Text('请选择一个版本'));
      }
      var songsInVersion = _allSongs.where((song) {
        return song.gameVersion == _selectedVersion!.name &&
            song.chartType != '宴会场';
      }).toList();

      // 根据勾选状态筛选歌曲
      if (_filterUnfinished) {
        songsInVersion = songsInVersion
            .where((song) => !_isSongCompleted(song))
            .toList();
      }

      if (songsInVersion.isEmpty) {
        return Center(child: Text('没有找到 ${_selectedVersion?.displayName} 的歌曲'));
      }

      // 统计数据（仅统计有当前难度的歌曲）
      int sssCount = 0, fcCount = 0, apCount = 0, fsdCount = 0;
      int songsWithDifficulty = 0;
      for (var song in songsInVersion) {
        if (song.difficulties.length <= _tabController.index) continue;
        songsWithDifficulty++;
        final record = _songRecords[song.id];
        if (record != null) {
          if ((record['achievements'] ?? 0) >= 100.0) sssCount++;
          if (record['fc'] != null &&
              record['fc'].toString().isNotEmpty &&
              record['fc'] != ' ') {
            final fc = record['fc'].toString();
            if (fc == 'fc' || fc == 'fcp' || fc == 'ap' || fc == 'app') {
              fcCount++;
            }
            if (fc == 'ap' || fc == 'app') apCount++;
          }
          if (record['fs'] == 'fsd' || record['fs'] == 'fsdp') fsdCount++;
        }
      }

      // 按当前难度分组和排序
      final groupedSongs = <String, List<Song>>{};
      for (var song in songsInVersion) {
        if (song.difficulties.length > _tabController.index) {
          final double ds = song.difficulties[_tabController.index].value;
          final String levelLabel = _formatLevel(ds);
          if (!groupedSongs.containsKey(levelLabel)) {
            groupedSongs[levelLabel] = [];
          }
          groupedSongs[levelLabel]!.add(song);
        }
      }

      for (final level in groupedSongs.keys) {
        groupedSongs[level]!.sort((a, b) {
          final rankA = _getCompletionRank(a);
          final rankB = _getCompletionRank(b);

          if (rankA != rankB) {
            return rankA.compareTo(rankB); // 按评级排序
          } else {
            // 评级相同，按谱面定数排序
            return b.difficulties[_tabController.index].value.compareTo(
              a.difficulties[_tabController.index].value,
            );
          }
        });
      }

      final sortedLevels = groupedSongs.keys.toList()
        ..sort(
          (a, b) => _levelLabelToValue(b).compareTo(_levelLabelToValue(a)),
        );

      return CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: _buildStatsHeader(
              total: songsWithDifficulty,
              sssCount: sssCount,
              fcCount: fcCount,
              apCount: apCount,
              fsdCount: fsdCount,
            ),
          ),
          ...sortedLevels.expand((level) {
            final songsInLevel = groupedSongs[level]!;
            return [
              SliverToBoxAdapter(child: _buildLevelHeader(level)),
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
                    final song = songsInLevel[index];
                    final record = _songRecords[song.id];
                    return SongPlateItem(
                      song: song,
                      record: record,
                      displayMode: _displayMode,
                      difficulty: _tabController.index,
                      playCount: _playCountFor(song.id, _tabController.index),
                      // 按版本查看时，不显示边框
                      borderColor: null,
                    );
                  }, childCount: songsInLevel.length),
                ),
              ),
            ];
          }),
        ],
      );
    } else {
      // 按等级筛选的逻辑
      if (_selectedLevel == null) {
        return const Center(child: Text('请选择一个等级'));
      }

      var songsToDisplay = _allSongs.where((song) {
        if (song.chartType == '宴会场') return false;
        return song.difficulties.any(
          (d) => _formatLevel(d.value) == _selectedLevel,
        );
      }).toList();

      // 根据勾选状态筛选歌曲
      if (_filterUnfinished) {
        songsToDisplay = songsToDisplay.where((song) {
          final difficulty = song.difficulties.firstWhere(
            (d) => _formatLevel(d.value) == _selectedLevel,
            orElse: () => song.difficulties.first,
          );
          final difficultyIndex = [
            'Basic',
            'Advanced',
            'Expert',
            'Master',
            'Re:Master',
          ].indexOf(difficulty.label);
          return !_isSongCompleted(song, difficultyIndex: difficultyIndex);
        }).toList();
      }

      songsToDisplay.sort((a, b) {
        // 为a和b找到对应的难度
        final difficultyA = a.difficulties.firstWhere(
          (d) => _formatLevel(d.value) == _selectedLevel,
          orElse: () => a.difficulties.first,
        );
        final difficultyB = b.difficulties.firstWhere(
          (d) => _formatLevel(d.value) == _selectedLevel,
          orElse: () => b.difficulties.first,
        );
        final difficultyIndexA = [
          'Basic',
          'Advanced',
          'Expert',
          'Master',
          'Re:Master',
        ].indexOf(difficultyA.label);
        final difficultyIndexB = [
          'Basic',
          'Advanced',
          'Expert',
          'Master',
          'Re:Master',
        ].indexOf(difficultyB.label);

        final rankA = _getCompletionRank(a, difficultyIndex: difficultyIndexA);
        final rankB = _getCompletionRank(b, difficultyIndex: difficultyIndexB);

        if (rankA != rankB) {
          return rankA.compareTo(rankB); // 按评级排序
        } else {
          // 评级相同，按谱面定数排序
          return difficultyB.value.compareTo(difficultyA.value);
        }
      });

      if (songsToDisplay.isEmpty) {
        return Center(child: Text('没有找到 Level $_selectedLevel 的歌曲'));
      }

      int sssCount = 0, fcCount = 0, apCount = 0, fsdCount = 0;
      for (var song in songsToDisplay) {
        final matchingDifficulty = song.difficulties.firstWhere(
          (d) => _formatLevel(d.value) == _selectedLevel,
          orElse: () => song.difficulties.first,
        );
        final difficultyIndex = [
          'Basic',
          'Advanced',
          'Expert',
          'Master',
          'Re:Master',
        ].indexOf(matchingDifficulty.label);

        final record = _userRecords.firstWhere(
          (r) =>
              r['song_id'].toString() == song.id &&
              r['level_index'] == difficultyIndex,
          orElse: () => null,
        );

        if (record != null) {
          if ((record['achievements'] ?? 0) >= 100.0) sssCount++;
          if (record['fc'] != null &&
              record['fc'].toString().isNotEmpty &&
              record['fc'] != ' ') {
            final fc = record['fc'].toString();
            if (fc == 'fc' || fc == 'fcp' || fc == 'ap' || fc == 'app') {
              fcCount++;
            }
            if (fc == 'ap' || fc == 'app') apCount++;
          }
          if (record['fs'] == 'fsd' || record['fs'] == 'fsdp') fsdCount++;
        }
      }

      return CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: _buildStatsHeader(
              total: songsToDisplay.length,
              sssCount: sssCount,
              fcCount: fcCount,
              apCount: apCount,
              fsdCount: fsdCount,
            ),
          ),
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
                final song = songsToDisplay[index];
                final matchingDifficulty = song.difficulties.firstWhere(
                  (d) => _formatLevel(d.value) == _selectedLevel,
                  orElse: () => song.difficulties.first,
                );
                final difficultyIndex = [
                  'Basic',
                  'Advanced',
                  'Expert',
                  'Master',
                  'Re:Master',
                ].indexOf(matchingDifficulty.label);

                final record = _userRecords.firstWhere(
                  (r) =>
                      r['song_id'].toString() == song.id &&
                      r['level_index'] == difficultyIndex,
                  orElse: () => null,
                );

                return SongPlateItem(
                  song: song,
                  record: record,
                  displayMode: _displayMode,
                  difficulty: difficultyIndex,
                  playCount: _playCountFor(song.id, difficultyIndex),
                  borderColor: matchingDifficulty.color,
                );
              }, childCount: songsToDisplay.length),
            ),
          ),
        ],
      );
    }
  }

  Widget _buildStatsHeader({
    required int total,
    required int sssCount,
    required int fcCount,
    required int apCount,
    required int fsdCount,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          _buildStatItem(
            'assets/images/mmd_player_rtsong_sss.png',
            sssCount,
            total,
          ),
          _buildStatItem(
            'assets/images/mmd_player_rtsong_fc.png',
            fcCount,
            total,
          ),
          _buildStatItem(
            'assets/images/mmd_player_rtsong_ap.png',
            apCount,
            total,
          ),
          _buildStatItem(
            'assets/images/mmd_player_rtsong_fsd.png',
            fsdCount,
            total,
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

  Widget _buildStatItem(String iconAsset, int count, int total) {
    return Expanded(
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Image.asset(iconAsset, width: 50, height: 25, fit: BoxFit.contain),
          const SizedBox(width: 2),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                '$count / $total',
                style: const TextStyle(fontSize: 14),
                maxLines: 1,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLevelHeader(String level) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
      child: Text(
        'Level $level',
        style: TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: 16,
          color: Theme.of(context).colorScheme.primary,
        ),
      ),
    );
  }
}

// 4. 单个歌曲的 Widget
class SongPlateItem extends StatelessWidget {
  final Song song;
  final dynamic record;
  final int displayMode;
  final int difficulty;
  final int? playCount;
  final Color? borderColor;

  const SongPlateItem({
    super.key,
    required this.song,
    required this.record,
    required this.displayMode,
    required this.difficulty,
    this.playCount,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    final bool hasRecord = record != null;
    final achievements = (record?['achievements'] ?? 0.0) as double;
    final fc = record?['fc']?.toString() ?? '';
    final fs = record?['fs']?.toString() ?? '';

    // 获取当前难度的颜色
    // 默认为Master颜色
    if (difficulty >= 0 && difficulty < 5) {}

    Widget? markIcon;
    // 标记图标的类型，用于调整大小和位置
    // 0: 评级图标 (长方形 200x89)
    // 1: FC图标 (正方形 48x48)
    // 2: AP图标 (正方形 48x48)
    // 3: 同步图标 (正方形 48x48)
    int iconType = 0;

    if (hasRecord) {
      switch (displayMode) {
        case 0: // Rank - 评级图标
          iconType = 0;
          if (achievements >= 100.5) {
            markIcon = Image.asset('assets/images/mmd_player_rtsong_sssp.png');
          } else if (achievements >= 100.0) {
            markIcon = Image.asset('assets/images/mmd_player_rtsong_sss.png');
          } else if (achievements >= 99.5) {
            markIcon = Image.asset('assets/images/mmd_player_rtsong_ssp.png');
          } else if (achievements >= 99.0) {
            markIcon = Image.asset('assets/images/mmd_player_rtsong_ss.png');
          } else if (achievements >= 98.0) {
            markIcon = Image.asset('assets/images/mmd_player_rtsong_sp.png');
          } else if (achievements >= 97.0) {
            markIcon = Image.asset('assets/images/mmd_player_rtsong_s.png');
          }
          break;
        case 1: // FC - 正方形图标
          iconType = 1;
          if (fc == 'fcp') {
            markIcon = Image.asset('assets/images/mmd_player_rtsong_fcp.png');
          } else if (fc == 'fc') {
            markIcon = Image.asset('assets/images/mmd_player_rtsong_fc.png');
          } else if (fc == 'app') {
            // FC模式下，将 AP/APP 视为“FC及以上”，并显示其原本的 AP/APP 图标
            markIcon = Image.asset('assets/images/mmd_player_rtsong_app.png');
          } else if (fc == 'ap') {
            markIcon = Image.asset('assets/images/mmd_player_rtsong_ap.png');
          }
          break;
        case 2: // AP - 正方形图标
          iconType = 2;
          if (fc == 'app') {
            markIcon = Image.asset('assets/images/mmd_player_rtsong_app.png');
          } else if (fc == 'ap') {
            markIcon = Image.asset('assets/images/mmd_player_rtsong_ap.png');
          }
          break;
        case 3: // Sync - 正方形图标
          iconType = 3;
          if (fs == 'fsdp') {
            markIcon = Image.asset('assets/images/mmd_player_rtsong_fsdp.png');
          } else if (fs == 'fsd') {
            markIcon = Image.asset('assets/images/mmd_player_rtsong_fsd.png');
          } else if (fs == 'fsp') {
            markIcon = Image.asset('assets/images/mmd_player_rtsong_fsp.png');
          } else if (fs == 'fs') {
            markIcon = Image.asset('assets/images/mmd_player_rtsong_fs.png');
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
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8.0),
          border: borderColor != null
              ? Border.all(color: borderColor!, width: 2.5)
              : null,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(borderColor != null ? 5.5 : 8.0),
          child: Stack(
            fit: StackFit.expand,
            children: [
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
              if (markIcon != null)
                Container(color: Colors.black.withValues(alpha: 0.4)),
              if (markIcon != null)
                Positioned.fill(
                  child: Center(
                    child: SizedBox(
                      width: iconType == 0 ? 50 : 35, // 评级图标宽度更大
                      height: iconType == 0 ? 35 : 35, // 评级图标高度更小，保持比例
                      child: markIcon,
                    ),
                  ),
                ),
              if (playCount != null)
                Positioned(
                  right: 4,
                  bottom: 4,
                  child: _PlayCountBadge(playCount: playCount!),
                ),
            ],
          ),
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
