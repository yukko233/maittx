import 'package:maittx/page/responsive_layout.dart';
import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';
import 'dart:io';
import 'dart:typed_data';
import 'package:image_cropper/image_cropper.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:fluttertoast/fluttertoast.dart';

/// 图片选择器组件
///
/// 提供全屏图片选择功能，支持按相册/文件夹查看，
/// 按日期排序图片，支持分页加载更多图片。
class ImagePickerWidget extends StatefulWidget {
  /// 创建图片选择器
  const ImagePickerWidget({super.key});

  /// 打开图片选择器并返回所选图片
  ///
  /// 返回值为所选的[AssetEntity]，如果用户取消选择则返回null
  static Future<AssetEntity?> pickImage(BuildContext context) async {
    // 请求权限
    final PermissionState result = await PhotoManager.requestPermissionExtend();

    // 判断权限状态并处理
    if (result.isAuth) {
      // 权限已授予，打开全屏图片选择页面
      if (context.mounted) {
        return await Navigator.push<AssetEntity>(
          context,
          MaterialPageRoute(
            builder: (context) => const ImagePickerWidget(),
            fullscreenDialog: true,
          ),
        );
      }
    } else if (result.hasAccess) {
      // 部分权限（通常是iOS上的有限访问）
      if (context.mounted) {
        bool continueWithLimited =
            await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('有限访问权限'),
                content: const Text('您只允许应用访问部分照片。您想要继续选择照片还是修改权限设置？'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('继续选择'),
                  ),
                  TextButton(
                    onPressed: () async {
                      Navigator.of(context).pop(false);
                      await PhotoManager.openSetting(); // 打开系统设置
                    },
                    child: const Text('修改权限'),
                  ),
                ],
              ),
            ) ??
            false;

        if (continueWithLimited && context.mounted) {
          return await Navigator.push<AssetEntity>(
            context,
            MaterialPageRoute(
              builder: (context) => const ImagePickerWidget(),
              fullscreenDialog: true,
            ),
          );
        }
      }
    } else {
      // 权限被拒绝
      if (context.mounted) {
        bool openSettings =
            await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('相册访问权限'),
                content: const Text('需要相册访问权限才能选择图片。请在设置中授予此权限。'),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('取消'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('打开设置'),
                  ),
                ],
              ),
            ) ??
            false;

        if (openSettings) {
          await PhotoManager.openSetting(); // 打开系统设置

          // 用户可能已在设置中更改了权限，重新检查
          if (context.mounted) {
            return await pickImage(context); // 递归调用自身重新检查权限
          }
        }
      }
    }

    return null;
  }

  /// 打开图片选择器，并在选择后提供剪裁功能
  ///
  /// 返回剪裁后图片的文件路径，如果用户取消选择或剪裁则返回null
  static Future<String?> pickAndCropImage(BuildContext context) async {
    try {
      debugPrint("开始pickAndCropImage流程");
      // 选择图片
      final AssetEntity? selectedAsset = await pickImage(context);
      debugPrint("选择结果: ${selectedAsset != null ? '已选择图片' : '未选择图片'}");

      if (selectedAsset == null) {
        debugPrint("用户未选择图片，返回null");
        return null;
      }

      // 获取图片文件
      debugPrint("开始获取图片文件");
      final File? imageFile = await selectedAsset.file;

      if (imageFile == null) {
        debugPrint("获取图片文件失败，返回null");
        return null;
      }

      debugPrint("成功获取图片文件: ${imageFile.path}");

      // 剪裁图片
      if (context.mounted) {
        debugPrint("开始调用剪裁功能");
        final String? croppedTempPath = await cropImage(
          context,
          imageFile.path,
        );

        if (croppedTempPath == null) {
          debugPrint("用户取消了剪裁，或剪裁失败");
          return null;
        }

        debugPrint("剪裁完成，临时路径: $croppedTempPath");

        // 核心修复：将临时文件复制到永久目录
        final Directory appDocDir = await getApplicationDocumentsDirectory();
        final String fileName =
            'avatar_${DateTime.now().millisecondsSinceEpoch}.jpg';
        final String permanentPath = p.join(appDocDir.path, fileName);

        final File tempFile = File(croppedTempPath);
        final File newFile = await tempFile.copy(permanentPath);

        debugPrint("头像已复制到永久路径: ${newFile.path}");

        return newFile.path; // 返回永久路径
      } else {
        debugPrint("context已不再挂载，剪裁取消");
        return null;
      }
    } catch (e) {
      debugPrint("pickAndCropImage过程中出错: $e");
      return null;
    }
  }

  /// 剪裁图片
  ///
  /// 输入图片路径，返回剪裁后图片的路径
  static Future<String?> cropImage(
    BuildContext context,
    String imagePath,
  ) async {
    try {
      // 获取主题颜色，用于自定义剪裁界面
      final ThemeData theme = Theme.of(context);

      debugPrint("开始剪裁图片: $imagePath");

      // 使用ImageCropper进行剪裁
      final CroppedFile? croppedFile = await ImageCropper().cropImage(
        sourcePath: imagePath,
        aspectRatio: const CropAspectRatio(ratioX: 1, ratioY: 1), // 强制1:1比例
        compressQuality: 90, // 压缩质量
        compressFormat: ImageCompressFormat.jpg,
        uiSettings: [
          // Android设置
          AndroidUiSettings(
            toolbarTitle: '剪裁头像',
            toolbarColor: theme.colorScheme.primary,
            toolbarWidgetColor: theme.colorScheme.onPrimary,
            activeControlsWidgetColor: theme.colorScheme.primary,
            initAspectRatio: CropAspectRatioPreset.original,
            lockAspectRatio: true,
            cropStyle: CropStyle.circle,
            hideBottomControls: false,
            showCropGrid: false,
            cropFrameColor: theme.colorScheme.primary,
            cropGridColor: theme.colorScheme.primary.withValues(alpha: 0.5),
            statusBarColor: theme.colorScheme.primary, // 设置状态栏颜色
            dimmedLayerColor: Colors.black.withValues(alpha: 0.5), // 设置背景层颜色
            backgroundColor: theme.scaffoldBackgroundColor,
          ),
          // iOS设置
          IOSUiSettings(
            title: '剪裁头像',
            cancelButtonTitle: '取消',
            doneButtonTitle: '完成',
            aspectRatioLockEnabled: true,
            resetAspectRatioEnabled: false,
            aspectRatioPickerButtonHidden: true,
            rotateButtonsHidden: false,
            rotateClockwiseButtonHidden: false,
            minimumAspectRatio: 1.0, // 最小比例为1:1
            cropStyle: CropStyle.circle,
            // 确保iOS界面不会被状态栏遮挡
            hidesNavigationBar: false, // 显示导航栏，避免全屏模式
          ),
        ],
      );

      debugPrint("剪裁结果: ${croppedFile?.path}");

      return croppedFile?.path;
    } catch (e) {
      debugPrint("剪裁过程出错: $e");
      // 显示错误信息
      if (context.mounted) {
        Fluttertoast.showToast(msg: '图片剪裁失败: $e');
      }
      return null;
    }
  }

  @override
  State<ImagePickerWidget> createState() => _ImagePickerWidgetState();
}

class _ImagePickerWidgetState extends State<ImagePickerWidget> {
  List<AssetPathEntity> _albums = [];
  AssetPathEntity? _selectedAlbum;
  List<AssetEntity> _assets = [];
  bool _isLoading = true;
  int _currentPage = 0;
  final int _pageSize = 80;
  bool _hasMore = true;
  final ScrollController _scrollController = ScrollController();
  // 用于存储相册显示名称的映射
  final Map<String, String> _albumDisplayNames = {};

  @override
  void initState() {
    super.initState();
    _fetchAlbums();

    // 添加滚动监听，实现滚动到底部加载更多
    _scrollController.addListener(() {
      if (_scrollController.position.pixels >=
              _scrollController.position.maxScrollExtent - 200 &&
          !_isLoading &&
          _hasMore) {
        _loadMoreAssets();
      }
    });
  }

  // 获取相册列表
  Future<void> _fetchAlbums() async {
    setState(() {
      _isLoading = true;
    });

    try {
      // 获取所有相册
      final List<AssetPathEntity> albums = await PhotoManager.getAssetPathList(
        type: RequestType.image,
      );

      if (albums.isNotEmpty) {
        // 修改相册名称，将"Recent"改为"所有图片"
        for (var i = 0; i < albums.length; i++) {
          if (albums[i].name == "Recent" ||
              albums[i].name == "Recents" ||
              albums[i].name == "最近项目") {
            // 注意：这里不能直接修改相册名称，创建一个展示名称的映射
            _albumDisplayNames[albums[i].id] = "所有图片";
          }
        }

        setState(() {
          _albums = albums;
          _selectedAlbum = albums.first; // 默认选择第一个相册
        });

        // 加载选中相册的图片
        await _loadAssetsForAlbum(_selectedAlbum!);
      } else {
        setState(() {
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('获取相册列表出错: $e');
      setState(() {
        _isLoading = false;
      });
    }
  }

  // 加载选中相册的图片
  Future<void> _loadAssetsForAlbum(AssetPathEntity album) async {
    setState(() {
      _isLoading = true;
      _currentPage = 0;
      _assets = [];
    });

    try {
      // 按日期排序（从新到旧）获取图片
      final List<AssetEntity> assets = await album.getAssetListPaged(
        page: _currentPage,
        size: _pageSize,
      );

      setState(() {
        _assets = assets;
        _currentPage++;
        _hasMore = assets.length >= _pageSize;
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('加载相册图片出错: $e');
      setState(() {
        _isLoading = false;
      });
    }
  }

  // 加载更多图片
  Future<void> _loadMoreAssets() async {
    if (_selectedAlbum == null || _isLoading || !_hasMore) return;

    setState(() {
      _isLoading = true;
    });

    try {
      final List<AssetEntity> assets = await _selectedAlbum!.getAssetListPaged(
        page: _currentPage,
        size: _pageSize,
      );

      setState(() {
        _assets.addAll(assets);
        _currentPage++;
        _hasMore = assets.length >= _pageSize;
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('加载更多图片出错: $e');
      setState(() {
        _isLoading = false;
      });
    }
  }

  // 切换相册
  void _changeAlbum(AssetPathEntity? album) {
    if (album != null && album != _selectedAlbum) {
      setState(() {
        _selectedAlbum = album;
      });
      _loadAssetsForAlbum(album);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: _buildAlbumDropdown(context),
        centerTitle: true,
        elevation: 0, // 移除阴影，符合现代Material设计
        backgroundColor: Theme.of(context).colorScheme.surface, // 使用主题颜色
        foregroundColor: Theme.of(context).colorScheme.onSurface, // 使用主题颜色
        iconTheme: IconThemeData(
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
      body: _isLoading && _assets.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : ResponsivePageFrame(child: _buildGridView()),
    );
  }

  // 构建相册下拉菜单
  Widget _buildAlbumDropdown(BuildContext context) {
    final TextStyle titleStyle = Theme.of(
      context,
    ).textTheme.titleMedium!.copyWith(fontWeight: FontWeight.bold);

    // 设置下拉菜单的圆角半径 - 可以根据需要调整这个值
    // 数值越大，圆角越圆
    // 常见值:
    // - 0: 无圆角 (直角)
    // - 4: 轻微圆角
    // - 8: 中等圆角 (常用)
    // - 12: 较大圆角
    // - 16: 大圆角
    // - 24: 很大的圆角
    const double menuBorderRadius = 16.0; // 修改这个值来调整圆角大小

    if (_selectedAlbum == null) {
      return Text('加载中...', style: titleStyle);
    }

    return Theme(
      // 创建一个本地主题以确保下拉菜单样式正确
      data: Theme.of(context).copyWith(
        splashColor: Colors.transparent,
        highlightColor: Colors.transparent,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<AssetPathEntity>(
          value: _selectedAlbum,
          icon: Icon(
            Icons.arrow_drop_down,
            color: Theme.of(context).colorScheme.onSurface,
          ),
          style: titleStyle,
          dropdownColor: Theme.of(context).colorScheme.surface,
          borderRadius: BorderRadius.circular(menuBorderRadius), // 使用定义的圆角半径
          elevation: 3,
          isExpanded: false,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          onChanged: _changeAlbum,
          items: _albums.map<DropdownMenuItem<AssetPathEntity>>((
            AssetPathEntity album,
          ) {
            return DropdownMenuItem<AssetPathEntity>(
              value: album,
              child: FutureBuilder<int>(
                future: album.assetCountAsync,
                builder: (context, snapshot) {
                  final count = snapshot.data ?? 0;
                  // 获取显示名称，如果有自定义名称则使用，否则使用原始名称
                  final displayName =
                      _albumDisplayNames[album.id] ?? album.name;

                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          displayName,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurface,
                            fontWeight: album == _selectedAlbum
                                ? FontWeight.bold
                                : FontWeight.normal,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '($count)',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                          fontSize: 14,
                        ),
                      ),
                    ],
                  );
                },
              ),
            );
          }).toList(),
        ),
      ),
    );
  }

  // 构建图片网格视图
  Widget _buildGridView() {
    return LayoutBuilder(
      builder: (context, constraints) => Stack(
        children: [
          GridView.builder(
            controller: _scrollController,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount:
                  constraints.maxWidth < ResponsiveBreakpoints.tablet
                  ? 3
                  : (constraints.maxWidth / 160).floor().clamp(3, 9),
              crossAxisSpacing: 2.0,
              mainAxisSpacing: 2.0,
            ),
            itemCount: _assets.length,
            itemBuilder: (context, index) {
              final AssetEntity asset = _assets[index];
              return GestureDetector(
                onTap: () {
                  // 选择图片后返回
                  Navigator.of(context).pop(asset);
                },
                child: AssetThumbnail(asset: asset),
              );
            },
          ),
          if (_isLoading && _assets.isNotEmpty)
            const Positioned(
              bottom: 20,
              left: 0,
              right: 0,
              child: Center(child: CircularProgressIndicator()),
            ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }
}

/// 图片缩略图组件
class AssetThumbnail extends StatelessWidget {
  final AssetEntity asset;

  const AssetThumbnail({super.key, required this.asset});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: asset.thumbnailData,
      builder: (_, snapshot) {
        final bytes = snapshot.data;

        if (bytes == null) {
          // 加载中时仅显示占位，不再显示转圈
          return Container(color: Colors.grey[300]);
        }

        // 加载完成后淡入显示缩略图
        return TweenAnimationBuilder<double>(
          tween: Tween<double>(begin: 0.0, end: 1.0),
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          builder: (context, opacity, child) =>
              Opacity(opacity: opacity, child: child),
          child: Image.memory(bytes, fit: BoxFit.cover),
        );
      },
    );
  }
}
