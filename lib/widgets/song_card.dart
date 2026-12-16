import 'package:flutter/material.dart';
import 'package:maittx/models/song.dart'; // 导入歌曲数据模型
import 'package:maittx/widgets/cached_cover_image.dart';

class SongCard extends StatelessWidget {
  final Song song; // SongCard 现在接收一个 Song 对象
  final VoidCallback? onTap; // 使用 VoidCallback? 表示可选的无参数函数

  const SongCard({
    super.key,
    required this.song,
    this.onTap, // 在构造函数中接收 onTap 参数
  });

  @override
  Widget build(BuildContext context) {
    // 获取设备的像素比例
    final double devicePixelRatio = MediaQuery.of(context).devicePixelRatio;
    // 计算图片在内存缓存中应有的物理像素尺寸，四舍五入到整数
    // 这里的 80 是 SongCard 中图片显示区域的逻辑像素宽度/高度
    // 计算的是为了清晰显示 80x80 逻辑像素所需的大约物理像素数
    final int targetImagePixelSize = (80.0 * devicePixelRatio).round();

    return LayoutBuilder(
      builder: (context, constraints) {
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: constraints.maxHeight),
          child: InkWell(
            onTap: onTap, // 将接收到的 onTap 回调函数传递给 InkWell
            child: Card(
              margin: const EdgeInsets.symmetric(
                horizontal: 16.0,
                vertical: 8.0,
              ), // 使用 const
              child: Padding(
                padding: const EdgeInsets.all(12.0), // 使用 const
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 顶部的分类标签
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6.0,
                        vertical: 3.0,
                      ), // 使用 const
                      decoration: BoxDecoration(
                        color: Colors.blueAccent, // TODO: 可以根据分类调整颜色
                        borderRadius: BorderRadius.circular(8.0),
                      ),
                      child: Text(
                        song.category, // 显示歌曲分类
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          height: 1.4, // 设置行高为1.4，使文本高度约为14像素
                        ), // 使用 const
                      ),
                    ),
                    const Divider(
                      height: 8.0,
                      thickness: 1.0,
                      color: Colors.transparent,
                    ), // 使用 const
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // 左侧的专辑封面图
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8.0), // 设置圆角半径
                          child: CachedCoverImage(
                            imageUrl: song.imageUrl,
                            width: 109,
                            height: 109,
                            fit: BoxFit.cover,
                            memCacheWidth: targetImagePixelSize,
                            memCacheHeight: targetImagePixelSize,
                            placeholder: Container(
                              width: 80,
                              height: 80,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(4.0),
                                color: Colors.grey[300],
                              ),
                            ),
                            errorWidget: Container(
                              width: 80,
                              height: 80,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(4.0),
                                color: Colors.grey,
                              ),
                              child: const Icon(
                                Icons.broken_image,
                                size: 40,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12.0), // 使用 const
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // 歌曲标题和右侧内容 (版本和谱面类型)
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                crossAxisAlignment:
                                    CrossAxisAlignment
                                        .start, // 添加 crossAxisAlignment 使内容顶部对齐
                                children: [
                                  Expanded(
                                    child: Column(
                                      // 将标题包裹在 Column 中以在下方添加 ID
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Container(
                                          height: 19.0, // 为标题强制设置一个固定的高度
                                          alignment:
                                              Alignment.centerLeft, // 确保文本垂直居中
                                          child: Text(
                                            song.title, // 显示歌曲标题
                                            style: const TextStyle(
                                              // 使用 const for TextStyle
                                              fontSize: 16,
                                              fontWeight: FontWeight.bold,
                                            ),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const SizedBox(
                                          height: 2.0,
                                        ), // 使用 const，在标题和 ID 之间添加小空间
                                        Text(
                                          'ID: ${song.id}', // 显示歌曲 ID
                                          style: const TextStyle(
                                            // 使用 const for TextStyle
                                            fontSize: 10,
                                            color: Colors.grey,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8.0), // 使用 const
                                  // 右侧显示谱面类型和版本 (上下排列)
                                  Column(
                                    // 使用 Column 进行垂直布局
                                    crossAxisAlignment:
                                        CrossAxisAlignment.end, // 将标签右对齐
                                    children: [
                                      // 显示谱面类型图标或文本
                                      if (song.chartType == '标准谱面')
                                        Image.asset(
                                          'assets/images/ic_standard.png',
                                          height: 18,
                                        ) // 标准谱面图标
                                      else if (song.chartType == 'DX谱面')
                                        Image.asset(
                                          'assets/images/ic_deluxe.png',
                                          height: 18,
                                        ) // DX谱面图标
                                      else if (song.chartType ==
                                          '宴会场') // 添加宴会场条件
                                        Container(
                                          height: 18, // 明确设置高度为18px，与图片图标保持一致
                                          alignment:
                                              Alignment.center, // 使文本垂直居中
                                          // 将 Text 包裹在 Container 中添加边框样式
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6.0,
                                            vertical: 2.0,
                                          ), // 与版本标签相同的内边距
                                          decoration: BoxDecoration(
                                            color:
                                                Colors
                                                    .brown[100], // 为宴会场设置一个背景颜色，例如浅棕色
                                            borderRadius: BorderRadius.circular(
                                              8.0,
                                            ), // 与版本标签相同的圆角
                                          ),
                                          child: const Text(
                                            // 使用 const Text
                                            '宴会场',
                                            style: TextStyle(
                                              fontSize: 9,
                                              fontWeight: FontWeight.bold,
                                            ), // 使用合适的样式
                                          ),
                                        )
                                      else
                                        const SizedBox.shrink(), // 如果是未知类型，显示一个空的占位符
                                      // 显示游戏版本标签 (现有逻辑)
                                      if (song.gameVersion.isNotEmpty &&
                                          song.gameVersion != '未知版本')
                                        Container(
                                          // 根据是否显示谱面类型图标/文本来调整顶部 margin
                                          // 只有当上面显示了图标或文本时，才添加顶部间距
                                          // 包含了标准/DX图标和宴会场文本的高度
                                          margin: EdgeInsets.only(
                                            top:
                                                (song.chartType == '标准谱面' ||
                                                        song.chartType ==
                                                            'DX谱面' ||
                                                        song.chartType == '宴会场')
                                                    ? 4.0
                                                    : 0.0,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6.0,
                                            vertical: 2.0,
                                          ), // 使用 const
                                          decoration: BoxDecoration(
                                            color:
                                                Colors
                                                    .cyan[100], // TODO: 可以根据版本调整颜色
                                            borderRadius: BorderRadius.circular(
                                              8.0,
                                            ), // 更小的边框半径
                                          ),
                                          child: Text(
                                            song.gameVersion, // 显示游戏版本
                                            style: const TextStyle(
                                              fontSize: 9,
                                            ), // 使用 const
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(
                                height: 4.0,
                              ), // 使用 const，标题/版本行下方空间
                              // 艺术家信息
                              Column(
                                // 使用 Column 将 ARTIST 和艺术家名称分开显示
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    // 使用 const
                                    '曲师',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey,
                                    ), // 与之前相同的样式
                                  ),
                                  Container(
                                    height: 15.0, // 为曲师名强制设置一个固定的高度
                                    alignment: Alignment.centerLeft, // 确保文本垂直居中
                                    child: Text(
                                      song.artist, // 显示艺术家名称
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey,
                                      ), // 使用 const
                                      maxLines: 1, // 限制最多显示一行，防止换行
                                      overflow:
                                          TextOverflow.ellipsis, // 如果文本溢出，显示省略号
                                    ),
                                  ),
                                ],
                              ),
                              const Divider(
                                height: 8.0,
                                thickness: 1.0,
                                color: Colors.transparent,
                              ), // 使用 const，艺术家信息下方空间
                              // 难度/分数标签行
                              Row(
                                children: List.generate(
                                  song.difficulties.length,
                                  (index) {
                                    final difficulty = song.difficulties[index];
                                    return Expanded(
                                      child: Padding(
                                        padding: EdgeInsets.only(
                                          right:
                                              index <
                                                      song.difficulties.length -
                                                          1
                                                  ? 4.0
                                                  : 0.0,
                                        ),
                                        child: _buildDifficultyChip(
                                          context,
                                          song.difficultyDisplayValue(
                                            difficulty,
                                          ),
                                          difficulty.color,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(
                      height: 1.0,
                    ), // 使用 const，添加一个微小的高度缓冲 (用于解决1像素溢出)
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    // 使用 InkWell 包裹 Card，使其可点击并有水波纹效果
  }

  // 构建难度标签的小部件
  Widget _buildDifficultyChip(BuildContext context, String level, Color color) {
    return Container(
      // 移除固定宽度，让它能够适应Expanded的宽度
      height: 26,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(4.0),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          level,
          style: TextStyle(
            color:
                color.computeLuminance() > 0.5
                    ? Colors.black
                    : Colors.white, // 根据背景亮度选择文本颜色
            fontSize: 12,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}
