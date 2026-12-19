import 'package:maittx/page/responsive_layout.dart';
import 'package:flutter/material.dart';
import 'package:maittx/widgets/song_card.dart'; // 引入 SongCard
import 'package:maittx/models/song.dart'; // 导入 Song 模型
import 'package:maittx/page/song_detail_page.dart'; // Import SongDetailPage
import 'package:maittx/page/photo_song_search_page.dart';
import 'package:maittx/services/song/song_search_service.dart';
import 'package:maittx/services/song/song_service.dart'; // 导入 SongService
import 'package:maittx/services/storage/favorite_service.dart'; // 导入 FavoriteService
import 'package:maittx/services/storage/custom_alias_service.dart'; // 导入 CustomAliasService
import 'package:maittx/services/storage/charter_alias_service.dart';
import 'package:fluttertoast/fluttertoast.dart';

// 定义数据状态枚举
enum DataStatus {
  initial,
  noData, // 无本地数据
  checkingCache, // 正在检查本地缓存
  loadingFromCache, // 正在加载本地数据
  checkingUpdate, // 正在检查更新 (后台检查)
  updateAvailable, // 有更新可用
  downloading, // 正在下载新数据
  loaded, // 数据已加载并显示
  error, // 发生错误
}

// 将 StatelessWidget 改为 StatefulWidget
class SongListPage extends StatefulWidget {
  final Function(String)? onSearchStateChanged; // 搜索状态改变回调

  const SongListPage({super.key, this.onSearchStateChanged}); // 使用 const

  @override
  State<SongListPage> createState() => SongListPageState();
}

// 使状态类公开
class SongListPageState extends State<SongListPage> {
  List<Song> _songs = []; // 存储原始歌曲列表
  List<Song> _filteredSongs = []; // 用于存放过滤后的歌曲列表
  DataStatus _dataStatus = DataStatus.initial; // 数据状态
  String? _error; // 存储错误信息

  final TextEditingController _searchController =
      TextEditingController(); // 搜索文本框控制器
  bool _filterOptionsVisible = false; // 控制筛选选项的可见性 (现在也控制搜索字段的可见性)
  int? _outsideFilterPointer;
  Offset? _outsideFilterDragOrigin;

  // 过滤选项相关的状态变量
  final List<String> _selectedCategories = [];
  final List<String> _selectedVersions = [];
  bool _showFavoriteSongsOnly = false; // 是否只显示收藏歌曲
  bool _filterByDs = false; // 是否启用定数筛选

  List<String> _availableVersions = []; // 存储从加载的数据中提取的唯一游戏版本 (现在由 Service 提供)
  List<String> _availableCategories = []; // 存储从加载的数据中提取的可用分类 (现在由 Service 提供)

  // 用于离散等级筛选的状态变量
  final List<String> _discreteDsLevels = const [
    'ALL',
    '1',
    '2',
    '3',
    '4',
    '5',
    '6',
    '7',
    '7+',
    '8',
    '8+',
    '9',
    '9+',
    '10',
    '10+',
    '11',
    '11+',
    '12',
    '12+',
    '13',
    '13+',
    '14',
    '14+',
    '15',
  ]; // 使用 const
  int _selectedDiscreteLevelIndex = 0; // 默认选中 'ALL'

  // 用于连续数值筛选的状态变量
  int _dsIntegerPart = 7; // 默认整数部分
  int _dsDecimalPart = 0; // 默认小数部分 (.0)

  // 实例化 SongService
  final SongService _songService = SongService();
  // 实例化 FavoriteService
  final FavoriteService _favoriteService = FavoriteService();
  // 实例化 CustomAliasService
  final CustomAliasService _customAliasService = CustomAliasService();
  // 实例化 CharterAliasService（谱师别名服务）
  final CharterAliasService _charterAliasService = CharterAliasService();

  // 添加一个 ScrollController
  final ScrollController _scrollController = ScrollController();

  // 当前的难度搜索条件（用于点击跳转）
  List<String> _currentDifficultySearch = [];

  /// 打开拍照 / 识图搜歌页面
  Future<void> openPhotoSongSearch() async {
    if (_songs.isEmpty) {
      Fluttertoast.showToast(msg: '曲库尚未加载完成，请稍后再试');
      return;
    }
    final customAliases = await _customAliasService.getAllCustomAliases();
    if (!mounted) return;
    final selectedQuery = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => PhotoSongSearchPage(
          songs: _songs,
          customAliasesBySongId: customAliases,
        ),
      ),
    );
    if (!mounted || selectedQuery == null || selectedQuery.trim().isEmpty) {
      return;
    }
    setState(() {
      _searchController.text = selectedQuery.trim();
      _filterOptionsVisible = false;
    });
  }

  // 生成搜索状态描述
  String _generateSearchDescription() {
    // 如果搜索框有内容，直接显示搜索框的内容
    if (_searchController.text.isNotEmpty) {
      return '"${_searchController.text.trim()}"的搜索结果';
    }

    // 如果搜索框为空，始终显示默认标题
    return '歌曲列表';
  }

  @override
  void initState() {
    super.initState();
    _loadData(); // 页面初始化时加载数据 (重命名函数)
    _searchController.addListener(_applyFilters); // 添加监听器，搜索文本变化时应用过滤
  }

  // 新的加载数据方法，使用 SongService
  Future<void> _loadData() async {
    setState(() {
      _dataStatus = DataStatus.checkingCache; // 初始化状态为检查缓存 (或加载中)
      _error = null;
    });

    try {
      // 尝试从缓存或网络加载歌曲数据
      final fetchedSongs = await _songService.loadSongs();

      if (mounted) {
        // 更新歌曲收藏状态
        await _favoriteService.updateSongsFavoriteStatus(fetchedSongs);

        setState(() {
          _songs = fetchedSongs;
          _dataStatus = DataStatus.loaded;
          // 数据加载成功后，提取可用版本和分类，并应用初始过滤器
          _availableVersions = _songService.extractAvailableVersions(_songs);
          _availableCategories = _songService.extractAvailableCategories(
            _songs,
          );
          _applyFilters(); // 加载数据后立即应用初始过滤器
        });
        debugPrint('歌曲数据加载成功 (来自缓存或网络)');

        // 在后台检查更新
        _checkForUpdatesInBackground();
      }
    } catch (e) {
      debugPrint('加载歌曲数据失败: $e');
      if (mounted) {
        setState(() {
          _error = '加载歌曲数据失败: $e';
          _dataStatus = DataStatus.error;
        });
        // 如果加载失败（包括首次下载失败），显示下载弹窗
        _showDownloadDialog();
      }
    }
  }

  // 在后台检查歌曲数据是否有更新 (使用 SongService)
  Future<void> _checkForUpdatesInBackground() async {
    // 不改变当前 UI 状态，静默检查更新
    debugPrint('正在后台检查歌曲数据更新...');
    try {
      final isUpdateAvailable = await _songService.checkForUpdates();
      // 检测到更新，自动后台下载更新
      if (isUpdateAvailable && mounted) {
        debugPrint('检测到新数据，开始自动后台下载...');
        // 直接下载数据而不显示弹窗
        await _downloadDataSilently();
      } else if (!isUpdateAvailable) {
        debugPrint('歌曲数据已是最新版本或检查更新失败');
        // 如果检查更新失败且当前状态不是 Loaded，或者本来就是最新，保持 Loaded 状态
        if (mounted &&
            _dataStatus != DataStatus.error &&
            _dataStatus != DataStatus.noData) {
          setState(() {
            _dataStatus = DataStatus.loaded; // 确保状态回到 loaded
          });
        }
      }
    } catch (e) {
      debugPrint('后台检查更新失败: $e');
      // 后台检查更新失败，不改变当前已加载的状态
    }
  }

  // 显示首次下载或检查失败时的下载提示弹窗
  void _showDownloadDialog() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (BuildContext context) {
          return AlertDialog(
            title: const Text('下载歌曲数据'),
            content: Text(_error ?? '首次使用或加载数据失败，需要下载歌曲数据。'),
            actions: <Widget>[
              TextButton(
                child: const Text('取消'),
                onPressed: () {
                  Navigator.of(context).pop();
                  if (mounted) {
                    setState(() {
                      _dataStatus = DataStatus.noData; // 用户取消，设置为无数据状态
                    });
                  }
                },
              ),
              TextButton(
                child: const Text('下载'),
                onPressed: () {
                  Navigator.of(context).pop();
                  _downloadData(); // 调用新的下载方法
                },
              ),
            ],
          );
        },
      );
    });
  }

  // 静默下载数据方法，用于后台自动更新
  Future<void> _downloadDataSilently() async {
    try {
      final fetchedSongs = await _songService.downloadAndUpdateSongs();
      if (mounted) {
        // 更新歌曲收藏状态
        await _favoriteService.updateSongsFavoriteStatus(fetchedSongs);

        setState(() {
          _songs = fetchedSongs;
          _dataStatus = DataStatus.loaded;
          // 数据更新成功后，重新提取可用版本和分类，并应用过滤器
          _availableVersions = _songService.extractAvailableVersions(_songs);
          _availableCategories = _songService.extractAvailableCategories(
            _songs,
          );
          _applyFilters(); // 应用过滤器
        });
        debugPrint('歌曲数据后台下载并更新成功');
      }
    } catch (e) {
      debugPrint('后台下载歌曲数据失败: $e');
      // 下载失败时保持当前状态
      if (mounted &&
          _dataStatus != DataStatus.error &&
          _dataStatus != DataStatus.noData) {
        setState(() {
          _dataStatus = DataStatus.loaded; // 保持 loaded 状态
        });
      }
    }
  }

  // 新的下载数据方法，使用 SongService（用户主动触发时使用）
  Future<void> _downloadData() async {
    if (!mounted) return;
    setState(() {
      _dataStatus = DataStatus.downloading;
      _error = null;
    });

    try {
      final fetchedSongs = await _songService.downloadAndUpdateSongs();
      if (mounted) {
        // 更新歌曲收藏状态
        await _favoriteService.updateSongsFavoriteStatus(fetchedSongs);

        setState(() {
          _songs = fetchedSongs;
          _dataStatus = DataStatus.loaded;
          // 数据更新成功后，重新提取可用版本和分类，并应用过滤器
          _availableVersions = _songService.extractAvailableVersions(_songs);
          _availableCategories = _songService.extractAvailableCategories(
            _songs,
          );
          _applyFilters(); // 应用过滤器
        });
        debugPrint('歌曲数据下载并更新成功');
      }
    } catch (e) {
      debugPrint('下载歌曲数据失败: $e');
      if (mounted) {
        setState(() {
          _error = '下载歌曲数据失败: $e';
          _dataStatus = DataStatus.error;
        });
        // 如果下载失败，再次显示下载弹窗
        _showDownloadDialog();
      }
    }
  }

  // 根据搜索文本和过滤选项更新 _filteredSongs (过滤逻辑暂时保留在 State 中)
  void _applyFilters() async {
    // 过滤操作不涉及 UI 状态改变，不需要检查 mounted
    List<Song> currentSongs = List.from(_songs); // 创建 _songs 的副本进行过滤

    // 统一的 BPM 条件正则（大小写不敏感，允许空格与小数）
    final bpmCondRegex = RegExp(
      r'\bbpm\s*(>=|<=|=|>|<)\s*(\d+(?:\.\d+)?)',
      caseSensitive: false,
    );
    // 额外支持"bpm: 120"、"bpm：120"或"bpm.120"写法，等价于"bpm=120"
    final bpmEqRegex = RegExp(
      r'\bbpm\s*[:：.]\s*(\d+(?:\.\d+)?)',
      caseSensitive: false,
    );
    // 谱师条件正则（仅支持 c.名称 简洁语法；名称取到下一个分隔符或空白）
    final charterCondRegex = RegExp(r'c\.([^\s,，;；]+)', caseSensitive: false);
    // 难度条件正则（仅支持 d.名称 简洁语法；名称取到下一个分隔符或空白）
    final difficultyCondRegex = RegExp(
      r'd\.([^\s,，;；]+)',
      caseSensitive: false,
    );

    // 应用搜索过滤器（先移除 BPM 和谱师条件，避免关键词过滤把结果清空）
    if (_searchController.text.isNotEmpty) {
      final rawQuery = _searchController.text;
      final queryWithoutSpecialConditions = rawQuery
          .replaceAll(bpmCondRegex, '')
          .replaceAll(bpmEqRegex, '')
          .replaceAll(charterCondRegex, '')
          .replaceAll(difficultyCondRegex, '')
          .trim()
          .toLowerCase();

      if (queryWithoutSpecialConditions.isNotEmpty) {
        // 获取所有自定义别名
        final customAliases = await _customAliasService.getAllCustomAliases();

        currentSongs = currentSongs.where((song) {
          return songMatchesKeyword(
            song,
            queryWithoutSpecialConditions,
            customAliases: customAliases[song.id] ?? const [],
          );
        }).toList();
      }
    }

    // 应用分类过滤器
    if (_selectedCategories.isNotEmpty &&
        !_selectedCategories.contains('任意类别')) {
      currentSongs = currentSongs.where((song) {
        return _selectedCategories.contains(song.category);
      }).toList();
    }

    // 应用版本过滤器
    if (_selectedVersions.isNotEmpty) {
      currentSongs = currentSongs.where((song) {
        return _selectedVersions.contains(song.gameVersion);
      }).toList();
    }

    // 应用收藏过滤器
    if (_showFavoriteSongsOnly) {
      currentSongs = currentSongs.where((song) => song.isFavorite).toList();
    }

    // 根据开关状态应用定数过滤器
    if (_filterByDs) {
      // 连续定数范围过滤
      double lowerBound =
          _dsIntegerPart.toDouble() + _dsDecimalPart.toDouble() * 0.1;
      double upperBound = lowerBound + 0.099;

      currentSongs = currentSongs.where((song) {
        return song.difficulties.any(
          (d) => d.value >= lowerBound && d.value <= upperBound,
        );
      }).toList();
    } else {
      // 离散等级过滤
      final selectedLevel = _discreteDsLevels[_selectedDiscreteLevelIndex];

      if (selectedLevel != 'ALL') {
        double lowerBound;
        double upperBound;

        if (selectedLevel.endsWith('+')) {
          int integerPart = int.parse(selectedLevel.replaceAll('+', ''));
          lowerBound = integerPart.toDouble() + 0.6;
          upperBound = integerPart.toDouble() + 0.9;
        } else {
          int integerPart = int.parse(selectedLevel);
          lowerBound = integerPart.toDouble();
          upperBound = integerPart.toDouble() + 0.5;
        }

        currentSongs = currentSongs.where((song) {
          return song.difficulties.any(
            (d) => d.value >= lowerBound && d.value <= upperBound,
          );
        }).toList();
      }
    }

    // 应用 BPM 过滤器（支持多个条件，按 AND 组合；支持“bpm: 120”视为“=120”）
    final bpmMatches = bpmCondRegex.allMatches(_searchController.text).toList();
    final bpmEqMatches = bpmEqRegex.allMatches(_searchController.text).toList();
    if (bpmMatches.isNotEmpty || bpmEqMatches.isNotEmpty) {
      final unifiedConds = <Map<String, dynamic>>[
        ...bpmMatches.map(
          (m) => {'op': m.group(1)!, 'val': double.parse(m.group(2)!)},
        ),
        ...bpmEqMatches.map(
          (m) => {'op': '=', 'val': double.parse(m.group(1)!)},
        ),
      ];

      for (final cond in unifiedConds) {
        final op = cond['op'] as String;
        final val = cond['val'] as double;
        currentSongs = currentSongs
            .where((song) => _bpmMatches(song.bpm, op, val))
            .toList();
        if (currentSongs.isEmpty) break;
      }
    }

    // 应用谱师和难度过滤器（支持多个条件，按 AND 组合）
    final charterMatches = charterCondRegex
        .allMatches(_searchController.text)
        .toList();
    final difficultyMatches = difficultyCondRegex
        .allMatches(_searchController.text)
        .toList();

    if (charterMatches.isNotEmpty || difficultyMatches.isNotEmpty) {
      // 预加载谱师别名映射（小写规范化）
      Map<String, List<String>> charterAliasesMapLower = {};
      if (charterMatches.isNotEmpty) {
        final Map<String, List<String>> charterAliasesRaw =
            await _charterAliasService.getAllCharterAliases();
        charterAliasesRaw.forEach((key, list) {
          charterAliasesMapLower[key.toLowerCase()] = list
              .map((e) => e.toLowerCase())
              .toList();
        });
      }

      // 难度名称映射（支持英文名、中文名、颜色名）
      final Map<String, List<String>> difficultyAliases = {
        'basic': ['basic', '绿', '初级'],
        'advanced': ['advanced', '黄', '高级'],
        'expert': ['expert', '红', '专家'],
        'master': ['master', '紫', '大师'],
        're:master': ['re:master', 'remaster', '白', '宗师'],
      };

      final charterValues = charterMatches
          .map((m) => m.group(1)!.toLowerCase())
          .where((v) => v.isNotEmpty)
          .toList();

      final difficultyValues = difficultyMatches
          .map((m) => m.group(1)!.toLowerCase())
          .where((v) => v.isNotEmpty)
          .toList();

      // 更新当前难度搜索条件
      _currentDifficultySearch = List.from(difficultyValues);

      currentSongs = currentSongs.where((song) {
        return song.difficulties.any((d) {
          // 检查谱师条件
          bool charterMatch = true;
          if (charterValues.isNotEmpty) {
            charterMatch = false;
            final c = d.charter;
            if (c != null) {
              final cLower = c.toLowerCase();
              for (final cv in charterValues) {
                if (cLower.contains(cv)) {
                  charterMatch = true;
                  break;
                }
                final aliases =
                    charterAliasesMapLower[cLower] ?? const <String>[];
                if (aliases.any((a) => a.contains(cv))) {
                  charterMatch = true;
                  break;
                }
              }
            }
          }

          // 检查难度条件
          bool difficultyMatch = true;
          if (difficultyValues.isNotEmpty) {
            difficultyMatch = false;
            final diffLabel = d.label.toLowerCase();
            for (final dv in difficultyValues) {
              // 直接匹配难度标签
              if (diffLabel.contains(dv)) {
                difficultyMatch = true;
                break;
              }
              // 检查难度别名
              for (final entry in difficultyAliases.entries) {
                if (entry.value.any(
                  (alias) => alias.toLowerCase().contains(dv),
                )) {
                  if (diffLabel.contains(entry.key)) {
                    difficultyMatch = true;
                    break;
                  }
                }
              }
              if (difficultyMatch) break;
            }
          }

          // 只有当谱师和难度都匹配时，该难度条目才符合条件
          return charterMatch && difficultyMatch;
        });
      }).toList();
    } else {
      // 没有难度搜索时清空难度搜索条件
      _currentDifficultySearch.clear();
    }

    // 过滤完成后更新 UI
    if (mounted) {
      setState(() {
        _filteredSongs = currentSongs;
      });

      // 通知主页面搜索状态变化
      final searchDescription = _generateSearchDescription();
      widget.onSearchStateChanged?.call(searchDescription);
    }
  }

  // 解析 BPM 字符串并依据操作符与目标值判断是否匹配
  bool _bpmMatches(String? bpmStr, String operator, double target) {
    if (bpmStr == null || bpmStr.isEmpty) return false;

    final numberReg = RegExp(r'\d+(?:\.\d+)?');
    final matches = numberReg.allMatches(bpmStr).toList();
    if (matches.isEmpty) return false;

    final values = <double>[];
    for (final m in matches) {
      final v = double.tryParse(m.group(0)!);
      if (v != null) values.add(v);
    }
    if (values.isEmpty) return false;

    double minBpm = values.first;
    double maxBpm = values.first;
    for (final v in values) {
      if (v < minBpm) minBpm = v;
      if (v > maxBpm) maxBpm = v;
    }

    switch (operator) {
      case '>':
        return maxBpm >= target; // 大于视为大于等于
      case '<':
        return minBpm <= target; // 小于视为小于等于
      case '=':
        return target >= minBpm && target <= maxBpm;
      case '>=':
        return maxBpm >= target;
      case '<=':
        return minBpm <= target;
      default:
        return false;
    }
  }

  // 构建 UI 的部分，根据 _dataStatus 显示不同内容
  @override
  Widget build(BuildContext context) {
    Widget pageContent;

    switch (_dataStatus) {
      case DataStatus.initial:
      case DataStatus.checkingCache:
      case DataStatus.loadingFromCache:
        pageContent = const Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircularProgressIndicator(), // Removed const from CircularProgressIndicator
              SizedBox(height: 16.0),
              Text(
                '正在加载数据...',
                style: TextStyle(fontSize: 16),
              ), // Simplified text
            ],
          ),
        );
        break;
      case DataStatus.downloading:
        pageContent = const Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CircularProgressIndicator(), // Removed const
              SizedBox(height: 16.0),
              Text(
                '正在下载数据...',
                style: TextStyle(fontSize: 16),
              ), // Simplified text
            ],
          ),
        );
        break;
      case DataStatus.noData:
        pageContent = Center(
          child: Text(
            _error ?? '无本地数据，请下载.',
            style: const TextStyle(fontSize: 16),
          ),
        );
        break;
      case DataStatus.updateAvailable:
        pageContent = const Center(
          child: Text('有新的歌曲数据可用，请更新.', style: TextStyle(fontSize: 16)),
        );
        break;
      case DataStatus.loaded:
      case DataStatus.checkingUpdate: // 后台检查更新时显示正常内容
        // 数据已加载或在后台检查更新时的内容
        pageContent = ResponsiveMasterDetail(
          sidebarWidth: 320,
          showSidebar: _filterOptionsVisible,
          header: // Wrap search field and filter options in AnimatedSize for expansion animation
          AnimatedSize(
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOut,
            child: Column(
              children: [
                // Search Text Field (conditionally displayed)
                if (_filterOptionsVisible)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12.0,
                      vertical: 8.0,
                    ),
                    child: TextField(
                      controller: _searchController,
                      style: const TextStyle(fontSize: 13),
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: '输入关键词搜索歌曲',
                        prefixIcon: const Icon(Icons.search, size: 18),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.camera_alt_outlined, size: 18),
                          tooltip: '拍照 / 识图搜歌',
                          onPressed: openPhotoSongSearch,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(20.0),
                          borderSide: BorderSide.none,
                        ),
                        filled: true,
                        fillColor: Colors.grey[200],
                        contentPadding: const EdgeInsets.symmetric(
                          vertical: 0.0,
                          horizontal: 12.0,
                        ),
                        isDense: true,
                      ),
                      onSubmitted: (value) => _hideFilterOptions(),
                      // onChanged is no longer needed because we use addListener in initState
                      // onChanged: (value) {
                      //   _applyFilters();
                      // },
                    ),
                  ),
                // Filter Options Section (conditionally displayed)
                if (_filterOptionsVisible) // Show filter options when visible
                  SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 10.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Filter widgets (Sliders, Wrap, etc.)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            const Text(
                              '定数筛选',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Switch(
                              value: _filterByDs,
                              onChanged: (value) {
                                setState(() {
                                  _filterByDs = value;
                                  _applyFilters();
                                });
                              },
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                            ),
                          ],
                        ),
                        if (_filterByDs) // 只有在定数筛选启用时显示滑块
                          // 显示两个滑块用于连续定数过滤
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '整数部分: $_dsIntegerPart',
                                style: const TextStyle(fontSize: 12),
                              ),
                              SizedBox(
                                height: 24,
                                child: Slider(
                                  value: _dsIntegerPart.toDouble(),
                                  min: 1.0,
                                  max: 15.0,
                                  divisions: 14,
                                  label: _dsIntegerPart.toString(),
                                  onChanged: (value) {
                                    setState(() {
                                      _dsIntegerPart = value.round();
                                      _applyFilters();
                                    });
                                  },
                                ),
                              ),
                              Text(
                                '小数部分: .$_dsDecimalPart',
                                style: const TextStyle(fontSize: 12),
                              ),
                              SizedBox(
                                height: 24,
                                child: Slider(
                                  value: _dsDecimalPart.toDouble(),
                                  min: 0.0,
                                  max: 9.0,
                                  divisions: 9,
                                  label: '.$_dsDecimalPart',
                                  onChanged: (value) {
                                    setState(() {
                                      _dsDecimalPart = value.round();
                                      _applyFilters();
                                    });
                                  },
                                ),
                              ),
                            ],
                          )
                        else
                          // 显示单个滑块用于离散等级过滤
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '当前定数等级: ${_discreteDsLevels[_selectedDiscreteLevelIndex]}',
                                style: const TextStyle(fontSize: 12),
                              ),
                              SizedBox(
                                height: 24,
                                child: Slider(
                                  value: _selectedDiscreteLevelIndex.toDouble(),
                                  min: 0.0,
                                  max: (_discreteDsLevels.length - 1)
                                      .toDouble(),
                                  divisions: _discreteDsLevels.length - 1,
                                  label:
                                      _discreteDsLevels[_selectedDiscreteLevelIndex],
                                  onChanged: (value) {
                                    setState(() {
                                      _selectedDiscreteLevelIndex = value
                                          .round();
                                      _applyFilters();
                                    });
                                  },
                                ),
                              ),
                            ],
                          ),
                        const SizedBox(height: 6.0), // 减小下方空间
                        // 分类筛选部分
                        const Text(
                          '分类',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4.0),
                        Wrap(
                          spacing: 4.0, // 减小 Chip 之间的水平间距
                          runSpacing: 1.0, // 减小 Chip 行之间的垂直间距
                          children: [
                            // 为每个可用分类动态生成 FilterChip
                            for (var category in _availableCategories)
                              FilterChip(
                                label: Text(
                                  category,
                                  style: const TextStyle(fontSize: 11),
                                ),
                                selected:
                                    _selectedCategories.contains(category) ||
                                    (_selectedCategories.isEmpty &&
                                        category == '任意类别'),
                                onSelected: (selected) {
                                  setState(() {
                                    if (category == '任意类别') {
                                      _selectedCategories.clear();
                                    } else {
                                      if (selected) {
                                        _selectedCategories.remove(
                                          '任意类别',
                                        ); // 选择其他类别时，移除"任意类别"
                                        _selectedCategories.add(category);
                                      } else {
                                        _selectedCategories.remove(category);
                                        if (_selectedCategories.isEmpty) {
                                          // 如果取消选择后，_selectedCategories变为空，逻辑上视为选中"任意类别"
                                          // The selection logic in `selected` handles the visual state.
                                        }
                                      }
                                    }
                                    _applyFilters();
                                  });
                                },
                                labelPadding: const EdgeInsets.symmetric(
                                  horizontal: 3.0,
                                  vertical: 0.0,
                                ),
                                visualDensity: VisualDensity.compact,
                                showCheckmark: false,
                                selectedColor: Colors.blueAccent[400],
                              ),
                          ],
                        ),

                        const SizedBox(height: 6.0), // 减小下方空间
                        // 版本筛选部分
                        const Text(
                          '版本',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4.0),
                        Wrap(
                          spacing: 4.0, // 减小 Chip 之间的水平间距
                          runSpacing: 1.0, // 减小 Chip 行之间的垂直间距
                          children: [
                            for (var version in _availableVersions)
                              FilterChip(
                                label: Text(
                                  version,
                                  style: const TextStyle(fontSize: 11),
                                ),
                                selected: _selectedVersions.contains(version),
                                onSelected: (selected) {
                                  setState(() {
                                    if (selected) {
                                      _selectedVersions.add(version);
                                    } else {
                                      _selectedVersions.remove(version);
                                    }
                                    _applyFilters();
                                  });
                                },
                                labelPadding: const EdgeInsets.symmetric(
                                  horizontal: 3.0,
                                  vertical: 0.0,
                                ),
                                visualDensity: VisualDensity.compact,
                                showCheckmark: false,
                                selectedColor: Colors.cyan[400],
                              ),
                          ],
                        ),

                        const SizedBox(height: 6.0), // 减小下方空间
                        // 收藏歌曲筛选部分
                        const Text(
                          '收藏',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 4.0),
                        FilterChip(
                          label: const Text(
                            '收藏的歌曲',
                            style: TextStyle(fontSize: 11),
                          ),
                          selected: _showFavoriteSongsOnly,
                          onSelected: (selected) {
                            setState(() {
                              _showFavoriteSongsOnly = selected;
                              _applyFilters();
                            });
                          },
                          labelPadding: const EdgeInsets.symmetric(
                            horizontal: 3.0,
                            vertical: 0.0,
                          ),
                          visualDensity: VisualDensity.compact,
                          showCheckmark: false,
                          selectedColor: Colors.redAccent[400],
                        ),

                        const SizedBox(height: 10.0), // 减小下方空间
                        // 按钮行：重置选项和搜索提示
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            ElevatedButton(
                              onPressed: () {
                                // 重置所有筛选选项
                                setState(() {
                                  _selectedCategories.clear();
                                  _selectedVersions.clear();
                                  _showFavoriteSongsOnly = false;
                                  _filterByDs = false;
                                  _selectedDiscreteLevelIndex = 0; // 重置离散等级
                                  _dsIntegerPart = 7; // 重置连续定数部分
                                  _dsDecimalPart = 0;
                                  _searchController.clear(); // 清空搜索框
                                });
                                _applyFilters(); // 重置后应用过滤器
                              },
                              style: ElevatedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 20.0,
                                  vertical: 4.0,
                                ),
                                textStyle: const TextStyle(fontSize: 12),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: const Text('重置选项'),
                            ),
                            ElevatedButton.icon(
                              onPressed: _showSearchHelpDialog,
                              style: ElevatedButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16.0,
                                  vertical: 4.0,
                                ),
                                textStyle: const TextStyle(fontSize: 12),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                backgroundColor: Colors.blue[50],
                                foregroundColor: Colors.blue[700],
                              ),
                              icon: const Icon(Icons.help_outline, size: 16),
                              label: const Text('搜索帮助'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          body: Listener(
            key: const Key('song-list-outside-filter-area'),
            behavior: HitTestBehavior.translucent,
            onPointerDown: _handleOutsideFilterPointerDown,
            onPointerMove: _handleOutsideFilterPointerMove,
            onPointerUp: _clearOutsideFilterPointer,
            onPointerCancel: _clearOutsideFilterPointer,
            child: _buildSongList(), // 使用单独的方法构建歌曲列表
          ),
        );
        break;
      case DataStatus.error:
        pageContent = Center(
          child: Text(
            '加载失败: ${_error ?? "未知错误"}',
            style: const TextStyle(fontSize: 16, color: Colors.red),
          ),
        );
        break;
    }

    return ResponsivePageFrame(child: pageContent);
  }

  // 构建过滤后的歌曲列表 (保留在 State 中，因为它直接使用 _filteredSongs 列表)
  Widget _buildSongList() {
    if (_filteredSongs.isEmpty) {
      return const Center(child: Text('没有找到匹配的歌曲'));
    }

    // 创建一个代表性的 Song 对象用于原型测量
    // 使用一个较长的标题和艺术家名称，以及所有难度条目，以便原型能测量出最坏情况下的高度
    // 将 chartType 设置为 '宴会场' 来模拟可能的最大高度
    final dummySong = Song(
      // 移除 const
      id: '0',
      // 使用一个较长的标题来模拟可能的多行情况
      title: '这是一个非常非常非常非常长的歌曲标题用来测试布局',
      // 使用一个足够长的艺术家名称来模拟多行情况 (即使艺术家限制一行，模拟最长单行也有用)
      artist: '一个非常非常非常非常非常非常非常非常长的艺术家名字',
      imageUrl: '', // 图片 URL 不影响布局测量
      category: '示例分类',
      gameVersion: '示例版本',
      // 包含所有可能的难度条目，以确保难度标签行的高度被计算在内
      difficulties: const [
        // 使用 const
        Difficulty(label: 'Basic', value: 1.0, color: Colors.green, type: 'SD'),
        Difficulty(
          label: 'Advanced',
          value: 5.0,
          color: Colors.orange,
          type: 'SD',
        ),
        Difficulty(
          label: 'Expert',
          value: 10.0,
          color: Colors.pinkAccent,
          type: 'SD',
        ),
        Difficulty(
          label: 'Master',
          value: 13.0,
          color: Colors.purple,
          type: 'SD',
        ),
        Difficulty(
          label: 'Re:Master',
          value: 14.0,
          color: Color(0xFFB476DB),
          type: 'SD',
        ), // Removed const from Color
      ],
      chartType: '宴会场', // 将 prototypeItem 的 chartType 设置为 '宴会场' 以模拟可能的最大高度
      alias: const [], // 使用 const
      bpm: null, // Add bpm
      isFavorite: false, // Add isFavorite
    );

    // 使用 Scrollbar 包裹 ListView.builder
    return Scrollbar(
      // 将 ScrollController 关联到 Scrollbar
      controller: _scrollController,
      // 始终显示滚动条
      thumbVisibility: true,
      // 显式启用拖动交互
      interactive: true,
      // 调整厚度
      thickness: 10.0,
      child: ResponsiveCardList(
        // 将 ScrollController 关联到 ListView.builder
        controller: _scrollController,
        physics:
            _filterOptionsVisible &&
                MediaQuery.sizeOf(context).width < ResponsiveBreakpoints.tablet
            ? const NeverScrollableScrollPhysics()
            : null,
        itemCount: _filteredSongs.length,
        // 提供一个原型项目，帮助 Flutter 估计项目高度以优化滚动性能
        // RepaintBoundary 也应用于原型项目，以确保测量的是隔离后的渲染边界
        prototypeItem: RepaintBoundary(child: SongCard(song: dummySong)),

        // itemExtent 参数将被忽略，因为同时设置了 prototypeItem
        // itemExtent: 164.0,
        itemBuilder: (context, index) {
          final song = _filteredSongs[index];
          // 将每个 SongCard 包裹在 RepaintBoundary 中
          return RepaintBoundary(
            child: SongCard(
              song: song,
              onTap: () {
                // 检查是否有难度搜索条件，如果有则直接跳转到对应难度
                final targetDifficultyIndex = _findMatchingDifficultyIndex(
                  song,
                );

                // SongDetailPage中的难度是倒序的，需要进行映射
                int? mappedDifficultyIndex;
                if (targetDifficultyIndex != null) {
                  final int actualDifficultiesCount = song.difficulties.length;
                  mappedDifficultyIndex =
                      actualDifficultiesCount - 1 - targetDifficultyIndex;
                }

                // 点击歌曲卡片时导航到歌曲详情页
                Navigator.push(
                  context,
                  PageRouteBuilder(
                    // 使用PageRouteBuilder实现自定义过渡动画
                    pageBuilder: (context, animation, secondaryAnimation) =>
                        SongDetailPage(
                          song: song,
                          initialDifficultyIndex: mappedDifficultyIndex ?? -1,
                        ), // 目标页面是SongDetailPage
                    transitionsBuilder:
                        (context, animation, secondaryAnimation, child) {
                          // 从右向左滑动进入，退出时从左向右滑动退出
                          const begin = Offset(1.0, 0.0); // 页面从右侧开始
                          const end = Offset.zero; // 页面最终位置
                          const curve = Curves.ease; // 动画曲线

                          var tween = Tween(
                            begin: begin,
                            end: end,
                          ).chain(CurveTween(curve: curve)); // 创建Tween和Curve链

                          return SlideTransition(
                            position: animation.drive(tween), // 应用滑动动画
                            child: child,
                          );
                        },
                  ),
                ).then((_) {
                  // 从详情页返回时更新列表
                  if (_showFavoriteSongsOnly) {
                    _applyFilters();
                  }
                });
              },
            ),
          );
        },
      ),
    );
  }

  // 用于带动画切换过滤选项和搜索字段的可见性
  void toggleFilterOptionsVisibility() {
    if (!mounted) return;

    if (_filterOptionsVisible) {
      _hideFilterOptions();
      return;
    }

    setState(() {
      _filterOptionsVisible = true;
    });
  }

  void _hideFilterOptions() {
    if (!mounted || !_filterOptionsVisible) return;

    FocusScope.of(context).unfocus();
    setState(() {
      _filterOptionsVisible = false;
      _outsideFilterPointer = null;
      _outsideFilterDragOrigin = null;
    });
    _applyFilters();
  }

  void _handleOutsideFilterPointerDown(PointerDownEvent event) {
    // Keep wide-screen filters visible while scrolling the adjacent results.
    if (MediaQuery.sizeOf(context).width >= ResponsiveBreakpoints.tablet) {
      return;
    }
    if (!_filterOptionsVisible || _outsideFilterPointer != null) return;
    _outsideFilterPointer = event.pointer;
    _outsideFilterDragOrigin = event.position;
  }

  void _handleOutsideFilterPointerMove(PointerMoveEvent event) {
    if (!_filterOptionsVisible ||
        event.pointer != _outsideFilterPointer ||
        _outsideFilterDragOrigin == null) {
      return;
    }

    final delta = event.position - _outsideFilterDragOrigin!;
    if (delta.dy <= -24 && delta.dy.abs() > delta.dx.abs()) {
      _outsideFilterPointer = null;
      _outsideFilterDragOrigin = null;
      _hideFilterOptions();
    }
  }

  void _clearOutsideFilterPointer(PointerEvent event) {
    if (event.pointer != _outsideFilterPointer) return;
    _outsideFilterPointer = null;
    _outsideFilterDragOrigin = null;
  }

  // 用于应用当前过滤器 (可从外部调用)
  void applyCurrentFilters() {
    _applyFilters();
  }

  // 根据难度搜索条件找到匹配的难度索引
  int? _findMatchingDifficultyIndex(Song song) {
    if (_currentDifficultySearch.isEmpty) return null;

    // 难度名称映射（支持英文名、中文名、颜色名）
    final Map<String, List<String>> difficultyAliases = {
      'basic': ['basic', '绿', '初级'],
      'advanced': ['advanced', '黄', '高级'],
      'expert': ['expert', '红', '专家'],
      'master': ['master', '紫', '大师'],
      're:master': ['re:master', 'remaster', '白', '宗师'],
    };

    for (int i = 0; i < song.difficulties.length; i++) {
      final d = song.difficulties[i];
      final diffLabel = d.label.toLowerCase();

      for (final dv in _currentDifficultySearch) {
        // 直接匹配难度标签
        if (diffLabel.contains(dv)) {
          return i;
        }
        // 检查难度别名
        for (final entry in difficultyAliases.entries) {
          if (entry.value.any((alias) => alias.toLowerCase().contains(dv))) {
            if (diffLabel.contains(entry.key)) {
              return i;
            }
          }
        }
      }
    }
    return null;
  }

  // 显示搜索提示弹窗
  void _showSearchHelpDialog() {
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: const Row(
            children: [
              Icon(Icons.search, color: Colors.blue),
              SizedBox(width: 8),
              Text('搜索使用方法'),
            ],
          ),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '🎵 关键词搜索',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                const SizedBox(height: 4),
                const Text(
                  '• 直接输入歌曲名、艺术家名进行搜索\n'
                  '• 支持歌曲ID和别名搜索',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 12),

                const Text(
                  '🎼 谱师搜索',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                const SizedBox(height: 4),
                const Text(
                  '• 语法：c.谱师名\n'
                  '• 示例：c.Jack、c.哈皮',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 12),

                const Text(
                  '🎯 难度搜索',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                const SizedBox(height: 4),
                const Text(
                  '• 语法：d.难度名\n'
                  '• 支持：绿/初级/basic、黄/高级/advanced\n'
                  '  红/专家/expert、紫/大师/master\n'
                  '  白/宗师/re:master',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 12),

                const Text(
                  '🎶 BPM搜索',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                const SizedBox(height: 4),
                const Text(
                  '• 比较：bpm>120、bpm>=140、bpm<180\n'
                  '• 等于：bpm=128、bpm:120、bpm.120',
                  style: TextStyle(fontSize: 12),
                ),
                const SizedBox(height: 12),

                const Text(
                  '🔀 组合搜索',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                ),
                const SizedBox(height: 4),
                const Text(
                  '• 东方 c.xi d.红 bpm>=140\n'
                  '• c.削月 d.白\n'
                  '• bpm>130 bpm<180',
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('知道了'),
            ),
          ],
        );
      },
    );
  }

  // _parseSongFromJson 已经移到 SongService 中

  @override
  void dispose() {
    // 在 State 对象被销毁时释放资源
    _scrollController.dispose();
    _searchController.removeListener(_applyFilters); // 移除监听器
    _searchController.dispose();
    super.dispose();
  }

  void resetAllSearchOptions() {
    setState(() {
      // 重置所有筛选选项
      _selectedCategories.clear();
      _selectedVersions.clear();
      _showFavoriteSongsOnly = false;
      _filterByDs = false;
      _selectedDiscreteLevelIndex = 0; // 重置离散等级
      _dsIntegerPart = 7; // 重置连续定数部分
      _dsDecimalPart = 0;
      _searchController.clear(); // 清空搜索框
    });
    _applyFilters(); // 重置后应用过滤器

    // 使用 fluttertoast 提示用户
    Fluttertoast.showToast(msg: '搜索选项已重置');
  }
}
