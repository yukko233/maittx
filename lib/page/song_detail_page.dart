import 'package:maittx/page/responsive_layout.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart'; // 导入 services 包用于访问剪贴板
import 'package:maittx/models/song.dart'; // 导入 Song 模型
import 'package:maittx/models/user_info.dart'; // 导入 UserInfo 模型
import 'package:fluttertoast/fluttertoast.dart'; // 导入 fluttertoast
import 'package:maittx/widgets/difficulty_detail_view.dart'; // 导入自定义难度详情视图
import 'package:maittx/services/storage/favorite_service.dart'; // 导入 FavoriteService
import 'dart:io'; // 导入 dart:io 用于 Platform 和 File

import 'package:photo_view/photo_view.dart';
import 'package:dio/dio.dart';
import 'package:image_gallery_saver_plus/image_gallery_saver_plus.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:maittx/services/storage/custom_alias_service.dart'; // 导入自定义别名服务
import 'package:maittx/services/cache/cache_manager.dart'; // 导入自定义缓存管理器
import 'package:maittx/services/maimai/maimai_raw_score_service.dart';
import 'package:maittx/services/network/score_data_service.dart';
import 'package:maittx/widgets/music_player_widget.dart'; // 导入音乐播放器
import 'package:maittx/services/song/song_parser_service.dart'; // 导入歌曲解析服务
import 'package:maittx/widgets/cached_cover_image.dart';

// 将 StatelessWidget 改为 StatefulWidget
class SongDetailPage extends StatefulWidget {
  final Song song; // 接收 Song 对象
  final int initialDifficultyIndex; // 初始难度索引

  const SongDetailPage({
    super.key,
    required this.song,
    this.initialDifficultyIndex = -1, // 默认值为-1，表示不指定初始难度
  });

  @override
  State<SongDetailPage> createState() => _SongDetailPageState();
}

// 创建对应的 State 类
class _SongDetailPageState extends State<SongDetailPage>
    with SingleTickerProviderStateMixin {
  // 添加 TabController
  late TabController _tabController;
  // 添加一个变量来存储排序后的难度列表
  late List<Difficulty> _sortedDifficulties;
  // 添加收藏状态
  bool _isFavorite = false;
  // 添加 FavoriteService
  final FavoriteService _favoriteService = FavoriteService();
  // 添加 CustomAliasService
  final CustomAliasService _customAliasService = CustomAliasService();
  final MaimaiRawScoreService _rawScoreService = MaimaiRawScoreService();
  // 新增：用于存储自定义别名的状态列表
  List<String> _customAliases = [];

  // 用户成绩相关状态变量
  List<Map<String, dynamic>> _userSongRecords = []; // 存储该歌曲的用户成绩

  // 定义难度排序的映射关系
  static const Map<String, int> _difficultyOrder = {
    'Re:Master': 0,
    'Master': 1,
    'Expert': 2,
    'Advanced': 3,
    'Basic': 4,
  };

  // 显示所有别名的弹窗
  void _showAllAliasesDialog(BuildContext context) {
    // 合并官方别名和自定义别名，并去重
    final allAliases = {...widget.song.alias, ..._customAliases}.toList();

    showDialog(
      context: context,
      builder: (BuildContext context) {
        Theme.of(context);

        return AlertDialog(
          title: const Text('所有别名'), // 弹窗标题
          content: SizedBox(
            // 使用 SizedBox 限制内容区域高度，使其可滚动
            width: double.maxFinite, // 允许弹窗宽度最大化
            child: ListView.builder(
              // 使用 ListView.builder 显示别名列表
              shrinkWrap: true, // 根据内容调整高度
              itemCount: allAliases.length,
              itemBuilder: (context, index) {
                final alias = allAliases[index]; // 获取当前别名
                final isCustom = _customAliases.contains(alias); // 判断是否是自定义别名

                return GestureDetector(
                  // 在这里包裹 GestureDetector
                  onLongPress: () {
                    // 长按复制当前别名并提示
                    _copyToClipboardAndShowSnackBar(context, alias, '别名');
                  },
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 4.0),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8.0,
                      vertical: 6.0,
                    ),
                    decoration: BoxDecoration(
                      color: isCustom ? Colors.green[100] : Colors.grey[200],
                      borderRadius: BorderRadius.circular(6.0),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            alias,
                            style: TextStyle(
                              color: isCustom
                                  ? Colors.green[800]
                                  : Colors.black87,
                            ),
                          ),
                        ),
                        if (isCustom)
                          const Padding(
                            padding: EdgeInsets.only(left: 8.0),
                            child: Icon(
                              Icons.person,
                              size: 16,
                              color: Colors.green,
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          actions: <Widget>[
            TextButton(
              child: const Text('关闭'),
              onPressed: () {
                Navigator.of(context).pop(); // 关闭弹窗
              },
            ),
          ],
        );
      },
    );
  }

  // 修改方法：复制文本到剪贴板并显示 Toast
  void _copyToClipboardAndShowSnackBar(
    BuildContext context,
    String textToCopy,
    String copiedItemName,
  ) {
    Clipboard.setData(ClipboardData(text: textToCopy));

    // 限制显示长度，如果太长则截断
    String displayText = textToCopy;
    if (displayText.length > 20) {
      displayText = '${displayText.substring(0, 17)}...';
    }

    // 使用 Fluttertoast 显示 Toast
    Fluttertoast.showToast(msg: '"$displayText" 已复制到剪贴板');
  }

  // 升级为"管理别名"对话框
  void _showManageAliasesDialog(BuildContext context) {
    final TextEditingController aliasController = TextEditingController();

    // 提取添加逻辑为内部辅助方法，避免重复代码
    void handleAddAlias(
      TextEditingController controller,
      StateSetter setStateInDialog,
    ) {
      final newAlias = controller.text.trim();
      if (newAlias.isEmpty) {
        Fluttertoast.showToast(msg: '别名不能为空');
        return;
      }

      if (newAlias.length > 15) {
        Fluttertoast.showToast(msg: '别名不能超过15个字符');
        return;
      }

      _addCustomAlias(newAlias).then((_) {
        controller.clear();
        // 仅重新渲染对话框UI，但不再重复添加别名
        // 因为别名已经在_addCustomAlias方法中添加到_customAliases列表中
        setStateInDialog(() {});
      });
    }

    showDialog(
      context: context,
      // 使用 barrierDismissible: false 避免点击外部关闭，让用户通过按钮关闭
      barrierDismissible: false,
      builder: (BuildContext context) {
        // 使用StatefulBuilder，以便在对话框内部更新状态，而无需关闭
        return StatefulBuilder(
          builder: (context, setStateInDialog) {
            final theme = Theme.of(context);
            final colorScheme = theme.colorScheme;

            return AlertDialog(
              // M3 风格的标题
              title: const Text('管理自定义别名'),
              contentPadding: const EdgeInsets.only(top: 20.0), // 调整内边距
              content: SizedBox(
                width: double.maxFinite,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 添加别名的输入框和按钮
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24.0),
                      child: Row(
                        // 使用 Row 包裹输入框和按钮
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: TextField(
                              controller: aliasController,
                              autofocus: true,
                              maxLength: 15,
                              buildCounter:
                                  (
                                    context, {
                                    required currentLength,
                                    required isFocused,
                                    maxLength,
                                  }) => null, // 隐藏默认的计数器
                              decoration: InputDecoration(
                                labelText: '添加新别名 (最多15字)',
                                filled: true,
                                fillColor: colorScheme.surfaceContainerHighest
                                    .withValues(alpha: 0.5),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12.0),
                                  borderSide: BorderSide.none,
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  vertical: 16.0,
                                  horizontal: 16.0,
                                ),
                              ),
                              onSubmitted: (value) {
                                // 支持回车添加
                                handleAddAlias(
                                  aliasController,
                                  setStateInDialog,
                                );
                              },
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            icon: const Icon(Icons.check_circle_outline),
                            color: colorScheme.primary,
                            iconSize: 30,
                            tooltip: '确认添加',
                            onPressed: () {
                              handleAddAlias(aliasController, setStateInDialog);
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    // 自定义别名列表
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24.0),
                      child: Text(
                        '已添加的别名',
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _customAliases.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(vertical: 32.0),
                            child: Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.bookmark_add_outlined,
                                    size: 48,
                                    color: colorScheme.onSurfaceVariant
                                        .withValues(alpha: 0.5),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    '还没有自定义别名',
                                    style: TextStyle(
                                      color: colorScheme.onSurfaceVariant
                                          .withValues(alpha: 0.7),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : Flexible(
                            child: ListView.builder(
                              shrinkWrap: true,
                              itemCount: _customAliases.length,
                              itemBuilder: (context, index) {
                                final alias = _customAliases[index];
                                return ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 24.0,
                                  ),
                                  title: Text(alias),
                                  trailing: IconButton(
                                    icon: Icon(
                                      Icons.delete_outline,
                                      color: colorScheme.error,
                                    ),
                                    tooltip: '删除别名',
                                    onPressed: () {
                                      _removeCustomAlias(alias).then((_) {
                                        setStateInDialog(() {}); // 更新对话框UI
                                      });
                                    },
                                  ),
                                  dense: true,
                                );
                              },
                            ),
                          ),
                  ],
                ),
              ),
              actions: <Widget>[
                TextButton(
                  child: const Text('取消'),
                  onPressed: () {
                    Navigator.of(context).pop();
                  },
                ),
                TextButton(
                  child: const Text('完成'),
                  onPressed: () {
                    // 检查输入框是否有内容
                    final inputText = aliasController.text.trim();
                    if (inputText.isNotEmpty) {
                      // 有内容就先添加别名
                      handleAddAlias(aliasController, setStateInDialog);
                      // 短暂延迟后关闭，确保别名添加操作完成
                      Future.delayed(const Duration(milliseconds: 150), () {
                        if (!context.mounted) {
                          return;
                        }
                        if (Navigator.canPop(context)) {
                          Navigator.of(context).pop();
                        }
                      });
                    } else {
                      // 没有内容直接关闭
                      Navigator.of(context).pop();
                    }
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  // 修改：添加自定义别名的方法
  Future<void> _addCustomAlias(String alias) async {
    // 检查别名是否已存在（包括官方别名和自定义别名）
    final allAliases = [...widget.song.alias, ..._customAliases];
    if (allAliases.any((a) => a.toLowerCase() == alias.toLowerCase())) {
      Fluttertoast.showToast(msg: '别名 "$alias" 已存在');
      return;
    }

    await _customAliasService.addCustomAlias(widget.song.id, alias);
    if (mounted) {
      // 在添加别名前先检查列表中是否已有该别名，避免重复添加
      if (!_customAliases.contains(alias)) {
        setState(() {
          _customAliases.add(alias);
        });
      }
      Fluttertoast.showToast(msg: '别名添加成功');
    }
  }

  // 新增：删除自定义别名的方法
  Future<void> _removeCustomAlias(String alias) async {
    await _customAliasService.removeCustomAlias(widget.song.id, alias);
    if (mounted) {
      setState(() {
        _customAliases.remove(alias);
      });
      Fluttertoast.showToast(msg: '别名已删除');
    }
  }

  // 处理收藏/取消收藏的方法
  Future<void> _toggleFavorite() async {
    final result = await _favoriteService.toggleFavorite(widget.song.id);
    if (result) {
      setState(() {
        _isFavorite = !_isFavorite;
        // 更新Song对象的isFavorite属性，确保返回列表页时收藏状态保持一致
        widget.song.isFavorite = _isFavorite;
      });
    }
  }

  // 查看大图
  void _showFullImageViewer(BuildContext context) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(
            backgroundColor: Colors.black,
            elevation: 0,
            iconTheme: const IconThemeData(color: Colors.white),
          ),
          body: Stack(
            children: [
              FutureBuilder<ImageProvider>(
                future: CustomCacheManager.getCoverImageProvider(
                  widget.song.imageUrl,
                ),
                builder: (context, snapshot) {
                  if (!snapshot.hasData) {
                    return Container(color: Colors.black);
                  }
                  return PhotoView(
                    imageProvider: snapshot.data!,
                    minScale: PhotoViewComputedScale.contained,
                    maxScale: PhotoViewComputedScale.covered * 2,
                  );
                },
              ),
              Positioned(
                bottom: 20,
                left: 20,
                right: 20,
                child: Center(
                  child: ElevatedButton.icon(
                    icon: const Icon(Icons.save_alt),
                    label: const Text('保存到相册'),
                    onPressed: () => _saveImage(context),
                    style: ElevatedButton.styleFrom(
                      foregroundColor: Colors.black,
                      backgroundColor: Colors.white.withValues(alpha: 0.8),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // 保存图片到相册
  Future<void> _saveImage(BuildContext context) async {
    try {
      // 1. 根据平台和版本请求正确的权限
      bool granted = false;
      if (Platform.isAndroid) {
        final androidInfo = await DeviceInfoPlugin().androidInfo;
        if (androidInfo.version.sdkInt >= 33) {
          // Android 13+
          final photoStatus = await Permission.photos.request();
          granted = photoStatus.isGranted || photoStatus.isLimited;
        } else {
          // Android 12 及以下
          final storageStatus = await Permission.storage.request();
          granted = storageStatus.isGranted;
        }
      } else if (Platform.isIOS) {
        final photoStatus = await Permission.photos.request();
        granted = photoStatus.isGranted || photoStatus.isLimited;
      } else {
        granted = true; // 其他平台默认允许
      }

      if (granted) {
        // 2. 下载图片
        Fluttertoast.showToast(msg: '正在开始下载...');
        final dio = Dio();
        final response = await dio.get(
          widget.song.imageUrl,
          options: Options(responseType: ResponseType.bytes),
        );
        final bytes = response.data;

        // 3. 保存图片
        final result = await ImageGallerySaverPlus.saveImage(
          Uint8List.fromList(bytes),
          quality: 100,
          name: "cover_${widget.song.id}",
        );

        if (result['isSuccess']) {
          Fluttertoast.showToast(msg: '图片已保存到相册');
        } else {
          Fluttertoast.showToast(msg: '保存失败: ${result['errorMessage']}');
        }
      } else {
        Fluttertoast.showToast(msg: '需要相册权限才能保存图片');
        // 提示用户可以去设置中手动开启
        await openAppSettings();
      }
    } catch (e) {
      Fluttertoast.showToast(msg: '保存图片时发生错误: $e');
    }
  }

  // 检查歌曲是否已收藏
  Future<void> _checkIfFavorite() async {
    final isFav = await _favoriteService.isFavorite(widget.song.id);

    setState(() {
      _isFavorite = isFav;
      // 同步更新Song对象的收藏状态
      widget.song.isFavorite = isFav;
    });
  }

  // 修改：加载自定义别名的方法，不再合并到主列表
  Future<void> _loadCustomAliases() async {
    final customAliases = await _customAliasService.getCustomAliases(
      widget.song.id,
    );
    if (mounted) {
      // 确保加载的别名没有重复
      final uniqueAliases = customAliases.toSet().toList();
      setState(() {
        _customAliases = uniqueAliases;
      });
    }
  }

  @override
  void initState() {
    super.initState();
    // 在 initState 中对难度列表进行排序并初始化 TabController
    _sortedDifficulties = List<Difficulty>.from(widget.song.difficulties);

    // 输出原始难度列表，用于调试
    final originalDifficulties = widget.song.difficulties
        .map((d) => d.label)
        .join(", ");
    debugPrint(
      'SongDetailPage: 歌曲 ${widget.song.id} 的原始难度列表: $originalDifficulties',
    );

    _sortedDifficulties.sort((a, b) {
      // 确保排序是基于 difficulty.label (难度名称)
      final aOrder = _difficultyOrder[a.label] ?? 99; // 如果找不到难度标签，给一个很大的值
      final bOrder = _difficultyOrder[b.label] ?? 99;
      return aOrder.compareTo(bOrder);
    });

    // 初始化 TabController，长度为排序后的难度数量
    // 如果指定了有效的初始难度索引，则在创建时直接设置
    int initialIndex = 0; // 默认为第一个难度
    if (widget.initialDifficultyIndex >= 0 &&
        widget.initialDifficultyIndex < _sortedDifficulties.length) {
      initialIndex = widget.initialDifficultyIndex;

      // 输出难度信息，用于调试
      final difficultiesInfo = _sortedDifficulties
          .asMap()
          .entries
          .map((entry) {
            return "${entry.key}: ${entry.value.label}";
          })
          .join(", ");

      debugPrint(
        'SongDetailPage: 设置初始难度索引为 $initialIndex (从 ${widget.initialDifficultyIndex})',
      );
      debugPrint(
        'SongDetailPage: 歌曲 ${widget.song.id} 的难度列表: $difficultiesInfo',
      );
    } else {
      debugPrint(
        'SongDetailPage: 使用默认难度索引 0，因为传入的索引 ${widget.initialDifficultyIndex} 无效',
      );
    }
    _tabController = TabController(
      length: _sortedDifficulties.length,
      vsync: this,
      initialIndex: initialIndex,
    );

    // 使用 WidgetsBinding.instance.addPostFrameCallback 确保在第一帧渲染完成后再次设置索引
    // 这是为了确保在某些情况下 TabController 的初始索引设置生效
    if (widget.initialDifficultyIndex >= 0 &&
        widget.initialDifficultyIndex < _sortedDifficulties.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          debugPrint(
            'SongDetailPage: 在第一帧渲染后再次设置难度索引为 ${widget.initialDifficultyIndex}',
          );
          _tabController.animateTo(widget.initialDifficultyIndex);
        }
      });
    }

    // 检查歌曲是否已收藏
    _checkIfFavorite();

    // 获取用户该歌曲的成绩
    _fetchUserSongRecords();

    // 加载自定义别名
    _loadCustomAliases();
  }

  // 获取用户单曲成绩的方法
  Future<void> _fetchUserSongRecords() async {
    setState(() {});

    try {
      final userInfo = UserInfo();
      await userInfo.loadFromStorage();

      final scoreDataService = ScoreDataService();
      final hasCache = await scoreDataService.hasCurrentSourceCache(
        userInfo.scoreSource,
      );
      if (!hasCache) {
        debugPrint('SongDetailPage: ${userInfo.scoreSource.label}成绩缓存无效，正在刷新。');
        await scoreDataService.refreshSelectedRecords(userInfo);
      }
      final allRecords = await scoreDataService.loadCachedRecords();
      debugPrint('SongDetailPage: 已加载 ${allRecords.length} 条成绩记录。');

      final playCounts = await _rawScoreService.loadPlayCounts();

      // 3. 过滤出当前歌曲的成绩
      final List<Map<String, dynamic>> currentSongRecords = allRecords
          .whereType<Map>()
          .where((record) => record['song_id']?.toString() == widget.song.id)
          .map((record) {
            final mappedRecord = Map<String, dynamic>.from(record);
            final levelIndex = _toInt(mappedRecord['level_index']);
            if (levelIndex != null) {
              final playCount =
                  playCounts[_rawScoreService.keyFor(
                    widget.song.id,
                    levelIndex,
                  )];
              if (playCount != null) {
                mappedRecord['playCount'] = playCount;
              }
            }
            return mappedRecord;
          })
          .toList();
      debugPrint(
        'SongDetailPage: 过滤出当前歌曲 ${widget.song.id} 的 ${currentSongRecords.length} 条成绩。',
      );

      setState(() {
        _userSongRecords = currentSongRecords;
      });
    } catch (e, stackTrace) {
      debugPrint('SongDetailPage: 获取用户成绩异常: $e\n$stackTrace');
      setState(() {});
    }
  }

  int? _toInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  Map<String, dynamic>? _findUserRecordByLevelLabel(String levelLabel) {
    final normalizedLevelLabel = levelLabel.toLowerCase();
    for (final record in _userSongRecords) {
      if (record['level_label']?.toString().toLowerCase() ==
          normalizedLevelLabel) {
        return record;
      }
    }

    // 落雪的宴谱只有整张谱面的一条成绩，level_index 固定为 0，无法区分
    // 1P/2P。双人宴谱的两个页签应共用该成绩，同时兼容旧版缓存的 Basic 标签。
    final isUtageSong =
        widget.song.category == '宴会场' || widget.song.chartType == '宴会场';
    if (isUtageSong) {
      for (final record in _userSongRecords) {
        final type = record['type']?.toString().toLowerCase();
        if (type == 'utage' || type == '宴会场') {
          return record;
        }
      }
    }
    return null;
  }

  @override
  void dispose() {
    // 释放 TabController
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 输出当前TabController的索引，用于调试
    debugPrint(
      'SongDetailPage build: 当前TabController索引为 ${_tabController.index}，总共 ${_sortedDifficulties.length} 个难度',
    );

    // 定义一个别名显示数量的限制，超过这个数量则最后一个显示为"更多"按钮
    // 这个数字是根据屏幕宽度和标签大小估算的，旨在让"更多"按钮通常落在第二行
    const int aliasDisplayLimit = 10; // 可以根据测试调整这个值

    // 构建别名标签列表
    // 使用集合去重，然后转为列表，确保显示所有别名且无重复
    final allAliases = {...widget.song.alias, ..._customAliases}.toList();

    final List<Widget> aliasWidgets = [];

    // 确定实际要添加到 aliasWidgets 的别名数量
    // 如果别名总数超过显示限制，则添加 limit-1 个别名标签 + 1个"更多"按钮
    // 否则，添加所有别名标签
    final int actualAliasesToAdd = allAliases.length > aliasDisplayLimit
        ? aliasDisplayLimit -
              1 // 保留一个位置给"更多"按钮
        : allAliases.length; // 添加所有别名

    for (int i = 0; i < actualAliasesToAdd; i++) {
      final alias = allAliases[i];
      // 判断是否是自定义别名
      final bool isCustom = _customAliases.contains(alias);

      aliasWidgets.add(
        GestureDetector(
          // 包裹 GestureDetector 以支持长按复制
          onLongPress: () {
            _copyToClipboardAndShowSnackBar(context, alias, '别名');
          },
          child: Container(
            // 使用 Container 创建标签外观
            padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 3.0),
            margin: const EdgeInsets.only(right: 4.0, bottom: 4.0), // 标签之间的间隔
            decoration: BoxDecoration(
              // 根据是否为自定义别名设置不同颜色
              color: isCustom ? Colors.green[100] : Colors.grey[300], // 标签背景色
              borderRadius: BorderRadius.circular(8.0), // 圆角
            ),
            child: Text(
              alias,
              style: TextStyle(
                fontSize: 12,
                // 自定义别名使用深绿色文字以保证可读性
                color: isCustom ? Colors.green[800] : Colors.black87,
              ),
            ),
          ),
        ),
      );
    }

    // 如果别名总数超过显示限制，在列表末尾添加"更多"按钮
    if (allAliases.length > aliasDisplayLimit) {
      aliasWidgets.add(
        GestureDetector(
          // 包裹 GestureDetector 支持点击
          onTap: () {
            _showAllAliasesDialog(context); // 点击显示所有别名弹窗
          },
          child: Container(
            // 使用 Container 创建按钮外观
            padding: const EdgeInsets.symmetric(horizontal: 6.0, vertical: 3.0),
            margin: const EdgeInsets.only(right: 4.0, bottom: 4.0), // 与其他标签间隔
            decoration: BoxDecoration(
              color: Colors.blue[100], // 按钮背景色
              borderRadius: BorderRadius.circular(8.0), // 圆角
            ),
            child: const Text(
              '更多...',
              style: TextStyle(fontSize: 12, color: Colors.blue), // 按钮文字样式
            ),
          ),
        ),
      );
    }

    // 在 build 方法中使用已经排序好的 _sortedDifficulties 列表
    final sortedDifficulties = _sortedDifficulties; // 直接使用在 initState 中排序好的列表

    return Scaffold(
      appBar: AppBar(
        scrolledUnderElevation: 0.0,
        surfaceTintColor: Colors.transparent,
        backgroundColor: Theme.of(context).scaffoldBackgroundColor,
        title: GestureDetector(
          onLongPress: () {
            _copyToClipboardAndShowSnackBar(context, widget.song.title, '歌曲标题');
          },
          child: Text(widget.song.title),
        ),
        leading: IconButton(
          // 添加返回按钮
          icon: const Icon(Icons.arrow_back),
          onPressed: () {
            Navigator.pop(context); // 返回上一页
          },
        ),
        actions: [
          IconButton(
            // 添加收藏按钮
            icon: Icon(_isFavorite ? Icons.favorite : Icons.favorite_border),
            color: _isFavorite ? Colors.red : null,
            onPressed: _toggleFavorite,
          ),
        ],
      ),
      body: ResponsivePageFrame(
        maxWidth: 1440,
        child: ResponsiveMasterDetail(
          header: // 歌曲信息区域 - 固定在顶部
          Container(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                // 基本信息区域 (封面、艺术家、BPM等)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 歌曲封面图片
                    GestureDetector(
                      onLongPress: () => _showFullImageViewer(context),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8.0),
                        child: CachedCoverImage(
                          imageUrl: widget.song.imageUrl,
                          width: 115,
                          height: 115,
                          fit: BoxFit.cover,
                          memCacheWidth: 230,
                          memCacheHeight: 230,
                          placeholder: Container(
                            width: 100,
                            height: 100,
                            color: Colors.grey[300],
                          ),
                          errorWidget: Container(
                            width: 100,
                            height: 100,
                            color: Colors.grey[300],
                            child: const Icon(Icons.error),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),

                    // 右侧的文本信息列
                    Expanded(
                      child: SizedBox(
                        height: 115,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            GestureDetector(
                              onLongPress: () {
                                _copyToClipboardAndShowSnackBar(
                                  context,
                                  widget.song.artist,
                                  '艺术家名称',
                                );
                              },
                              child: Text(
                                widget.song.artist,
                                style: const TextStyle(
                                  fontSize: 15,
                                  color: Colors.grey,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            Row(
                              children: [
                                const Text(
                                  'ID: ',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                  ),
                                ),
                                Flexible(
                                  child: Text(
                                    widget.song.id,
                                    style: const TextStyle(fontSize: 13),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                const Text(
                                  'BPM: ',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                  ),
                                ),
                                Text(
                                  widget.song.bpm ?? "未知",
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                const Text(
                                  '分类: ',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                  ),
                                ),
                                Flexible(
                                  child: Text(
                                    widget.song.category,
                                    style: const TextStyle(fontSize: 13),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                const Text(
                                  '版本: ',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                  ),
                                ),
                                Flexible(
                                  child: Text(
                                    widget.song.gameVersion,
                                    style: const TextStyle(fontSize: 13),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          body:
              (widget.song.category == '宴会场' && _sortedDifficulties.length == 1)
              ? Column(
                  children: [
                    // 宴会场单难度：别名直接显示
                    if (aliasWidgets.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16.0),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            GestureDetector(
                              onLongPress: () =>
                                  _showManageAliasesDialog(context),
                              child: const Text(
                                '别名: ',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Wrap(
                                spacing: 4.0,
                                runSpacing: 4.0,
                                children: aliasWidgets,
                              ),
                            ),
                          ],
                        ),
                      ),
                    Expanded(
                      child: DifficultyDetailView(
                        song: widget.song,
                        difficulty: sortedDifficulties.first,
                        difficultyIndex: 0,
                        userRecord: _findUserRecordByLevelLabel(
                          sortedDifficulties.first.label,
                        ),
                      ),
                    ),
                  ],
                )
              : NestedScrollView(
                  headerSliverBuilder: (context, innerBoxIsScrolled) => [
                    SliverOverlapAbsorber(
                      handle: NestedScrollView.sliverOverlapAbsorberHandleFor(
                        context,
                      ),
                      sliver: SliverToBoxAdapter(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // 别名区域 - 滚动时收起
                            if (aliasWidgets.isNotEmpty)
                              Container(
                                padding: const EdgeInsets.only(
                                  left: 16.0,
                                  right: 16.0,
                                  top: 0.0,
                                  bottom: 8.0,
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    GestureDetector(
                                      onLongPress: () =>
                                          _showManageAliasesDialog(context),
                                      child: const Text(
                                        '别名: ',
                                        style: TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    Expanded(
                                      child: Wrap(
                                        spacing: 4.0,
                                        runSpacing: 4.0,
                                        children: aliasWidgets,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    // 音乐播放器 - 固定在TabBar上方
                    if (UserInfo().showMusicPlayerInDetail)
                      SliverPersistentHeader(
                        pinned: true,
                        delegate: _MusicPlayerSliverDelegate(
                          musicPlayer: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16.0,
                            ),
                            child: MusicPlayerWidget(
                              musicUrl: SongParserService.buildMusicUrl(
                                widget.song.id,
                                widget.song.gameVersion,
                              ),
                              songTitle: widget.song.title,
                              songArtist: widget.song.artist,
                              artworkUrl: widget.song.imageUrl,
                            ),
                          ),
                        ),
                      ),
                    // TabBar - 固定在顶部
                    SliverPersistentHeader(
                      pinned: true,
                      delegate: _TabBarSliverDelegate(
                        tabBar: Theme(
                          data: Theme.of(context).copyWith(
                            tabBarTheme: TabBarThemeData(
                              indicatorColor: sortedDifficulties.isNotEmpty
                                  ? sortedDifficulties[_tabController.index]
                                        .color
                                  : Theme.of(context).colorScheme.primary,
                            ),
                          ),
                          child: TabBar(
                            controller: _tabController,
                            tabs: sortedDifficulties.map((difficulty) {
                              return Tab(
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    difficulty.label,
                                    maxLines: 1,
                                    softWrap: false,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: difficulty.color,
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                            isScrollable: false,
                            labelColor: Colors.black,
                            unselectedLabelColor: Colors.grey,
                            indicatorSize: TabBarIndicatorSize.tab,
                            labelPadding: const EdgeInsets.symmetric(
                              horizontal: 4.0,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                  body: TabBarView(
                    controller: _tabController,
                    children: sortedDifficulties.asMap().entries.map((entry) {
                      final int index = entry.key;
                      final Difficulty difficulty = entry.value;

                      return Builder(
                        builder: (context) {
                          return CustomScrollView(
                            key: PageStorageKey('difficulty_$index'),
                            slivers: [
                              SliverOverlapInjector(
                                handle:
                                    NestedScrollView.sliverOverlapAbsorberHandleFor(
                                      context,
                                    ),
                              ),
                              SliverToBoxAdapter(
                                child: DifficultyDetailView(
                                  song: widget.song,
                                  difficulty: difficulty,
                                  difficultyIndex: index,
                                  userRecord: _findUserRecordByLevelLabel(
                                    difficulty.label,
                                  ),
                                  scrollPhysics:
                                      const NeverScrollableScrollPhysics(),
                                ),
                              ),
                            ],
                          );
                        },
                      );
                    }).toList(),
                  ),
                ),
        ),
      ),
    );
  }
}

// TabBar SliverPersistentHeaderDelegate
class _TabBarSliverDelegate extends SliverPersistentHeaderDelegate {
  final Widget tabBar;

  _TabBarSliverDelegate({required this.tabBar});

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: tabBar,
    );
  }

  @override
  double get maxExtent => 48.0;

  @override
  double get minExtent => 48.0;

  @override
  bool shouldRebuild(covariant _TabBarSliverDelegate oldDelegate) {
    return tabBar != oldDelegate.tabBar;
  }
}

class _MusicPlayerSliverDelegate extends SliverPersistentHeaderDelegate {
  final Widget musicPlayer;

  _MusicPlayerSliverDelegate({required this.musicPlayer});

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Container(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: musicPlayer,
    );
  }

  @override
  double get maxExtent => 40.0;

  @override
  double get minExtent => 40.0;

  @override
  bool shouldRebuild(covariant _MusicPlayerSliverDelegate oldDelegate) {
    return musicPlayer != oldDelegate.musicPlayer;
  }
}
