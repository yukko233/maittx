import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:maittx/models/song.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:maittx/widgets/chart_bar_view.dart'; // 导入图表组件
import 'package:maittx/services/storage/charter_alias_service.dart';
import 'package:maittx/services/song/rating_helper.dart'; // 导入Rating计算工具
import 'package:maittx/page/chart_preview_page.dart';
//import 'dart:math'; // 导入 'dart:math' 用于数学计算

class DifficultyDetailView extends StatefulWidget {
  final Song song;
  final Difficulty difficulty;
  // 注意：本视图中的难度索引为"倒序索引"（与 records.level_index 方向相反）
  final int difficultyIndex;
  final Map<String, dynamic>? userRecord; // 添加用户成绩记录
  final ScrollPhysics? scrollPhysics; // 外部传入的滚动物理效果

  const DifficultyDetailView({
    super.key,
    required this.song,
    required this.difficulty,
    required this.difficultyIndex,
    this.userRecord, // 将用户成绩记录设置为可选参数
    this.scrollPhysics,
  });

  @override
  State<DifficultyDetailView> createState() => _DifficultyDetailViewState();
}

class _DifficultyDetailViewState extends State<DifficultyDetailView> {
  @override
  void initState() {
    super.initState();
  }

  // 用于复制内容到剪贴板并显示提示
  void _copyToClipboardAndShowToast(String text, String itemName) {
    Clipboard.setData(ClipboardData(text: text));
    Fluttertoast.showToast(msg: '$itemName 已复制到剪贴板');
  }

  void _openChartPreview() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder:
            (context) => ChartPreviewPage(
              song: widget.song,
              difficulty: widget.difficulty,
            ),
      ),
    );
  }

  // 谱师别名管理对话框（参照“管理自定义别名”样式）
  Future<void> _showManageCharterAliasesDialog(
    BuildContext context,
    String charterName,
  ) async {
    final CharterAliasService service = CharterAliasService();
    final TextEditingController aliasController = TextEditingController();
    final List<String> charterAliases = await service.getAliasesForCharter(
      charterName,
    );
    if (!context.mounted) {
      return;
    }

    void handleAddAlias(StateSetter setStateInDialog) async {
      final newAlias = aliasController.text.trim();
      if (newAlias.isEmpty) {
        Fluttertoast.showToast(msg: '别名不能为空');
        return;
      }
      if (newAlias.length > 15) {
        Fluttertoast.showToast(msg: '别名不能超过15个字符');
        return;
      }
      // 重复检测（不区分大小写）
      if (charterAliases.any(
        (a) => a.toLowerCase() == newAlias.toLowerCase(),
      )) {
        Fluttertoast.showToast(msg: '别名 "$newAlias" 已存在');
        return;
      }
      await service.addAliasForCharter(charterName, newAlias);
      aliasController.clear();
      setStateInDialog(() {
        // 在添加别名前先检查列表中是否已有该别名，避免重复添加
        if (!charterAliases.contains(newAlias)) {
          charterAliases.add(newAlias);
        }
      });
      Fluttertoast.showToast(msg: '别名添加成功');
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext context) {
        return StatefulBuilder(
          builder: (context, setStateInDialog) {
            final theme = Theme.of(context);
            final colorScheme = theme.colorScheme;
            return AlertDialog(
              title: Text('管理谱师别名'),
              contentPadding: const EdgeInsets.only(top: 20.0),
              content: SizedBox(
                width: double.maxFinite,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 输入 + 按钮
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24.0),
                      child: Row(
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
                                  }) => null,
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
                              onSubmitted:
                                  (_) => handleAddAlias(setStateInDialog),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            icon: const Icon(Icons.check_circle_outline),
                            color: colorScheme.primary,
                            iconSize: 30,
                            tooltip: '确认添加',
                            onPressed: () => handleAddAlias(setStateInDialog),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    // 列表标题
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
                    // 别名列表或空态
                    charterAliases.isEmpty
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
                            itemCount: charterAliases.length,
                            itemBuilder: (context, index) {
                              final alias = charterAliases[index];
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
                                  onPressed: () async {
                                    await service.removeAliasForCharter(
                                      charterName,
                                      alias,
                                    );
                                    setStateInDialog(() {
                                      // 通过别名查找索引，避免因列表变化导致的索引问题
                                      final currentIndex = charterAliases
                                          .indexOf(alias);
                                      // 检查索引是否在有效范围内，避免RangeError
                                      if (currentIndex >= 0 &&
                                          currentIndex <
                                              charterAliases.length) {
                                        charterAliases.removeAt(currentIndex);
                                      }
                                    });
                                    Fluttertoast.showToast(msg: '别名已删除');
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
                  onPressed: () async {
                    final inputText = aliasController.text.trim();
                    if (inputText.isNotEmpty) {
                      // 复用添加逻辑
                      handleAddAlias(setStateInDialog);
                      // 短暂延迟后关闭
                      await Future.delayed(const Duration(milliseconds: 150));
                    }
                    if (!context.mounted) {
                      return;
                    }
                    if (Navigator.canPop(context)) {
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

  @override
  Widget build(BuildContext context) {
    // 从difficulty获取charter信息（谱师）
    final String charter = widget.difficulty.charter ?? '未知';

    // 准备谱面音符数据用于柱状图
    final List<int> noteValues = [];
    if (widget.difficulty.notes != null) {
      // 总物量
      noteValues.add(widget.difficulty.notes!.total ?? 0);
      // TAP数量
      noteValues.add(widget.difficulty.notes!.tap ?? 0);
      // HOLD数量
      noteValues.add(widget.difficulty.notes!.hold ?? 0);
      // SLIDE数量
      noteValues.add(widget.difficulty.notes!.slide ?? 0);
      // TOUCH数量 (DX谱面特有)
      noteValues.add(widget.difficulty.notes!.touch ?? 0);
      // BREAK数量
      noteValues.add(widget.difficulty.notes!.breakNote ?? 0);
    } else {
      // 如果没有音符数据，使用默认值
      noteValues.addAll([0, 0, 0, 0, 0, 0]);
    }

    return SingleChildScrollView(
      physics: widget.scrollPhysics,
      padding: const EdgeInsets.all(10.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 基本信息区域
          _buildInfoSection(context, charter),

          // 显示用户成绩的区域
          _buildUserScoreSection(context, widget.userRecord ?? {}),

          const SizedBox(height: 6.0), // 调整间距
          // 谱面数据可视化区域
          Card(
            margin: const EdgeInsets.only(bottom: 6.0), // 调整底部边距
            elevation: 2, // 调整阴影
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ), // 调整圆角
            child: Padding(
              padding: const EdgeInsets.all(10.0),
              child:
                  widget.difficulty.notes != null
                      ? ChartBarView(
                        values: noteValues,
                        barColor: widget.difficulty.color, // 使用难度对应的颜色
                      )
                      : const Center(
                        child: Padding(
                          padding: EdgeInsets.all(20.0),
                          child: Text(
                            '暂无谱面数据',
                            style: TextStyle(fontSize: 16, color: Colors.grey),
                          ),
                        ),
                      ),
            ),
          ),

          const SizedBox(height: 6.0), // 调整间距
          // 得分细节区域
          _buildScoreDetailsSection(context),

          const SizedBox(height: 6.0),
        ],
      ),
    );
  }

  // 基本信息区域
  Widget _buildInfoSection(BuildContext context, String charter) {
    final int? playCount = _toNullableInt(widget.userRecord?['playCount']);

    // 计算官方定数与拟合定数的差值（如果有拟合定数）
    String diffText = '';
    Color diffColor = Colors.grey;

    // 如果是宴会场，不显示拟合定数
    final bool isUtage = widget.song.category == '宴会场';
    // 协力宴会场谱面的新判断逻辑：是宴会场且只有两个难度
    final bool isCoopUtage = isUtage && widget.song.difficulties.length == 2;

    // 打印调试信息
    debugPrint(
      '难度类型: ${widget.difficulty.type}, 定数: ${widget.difficulty.value}, 拟合定数: ${widget.difficulty.fitValue}',
    );
    debugPrint(
      '歌曲ID: ${widget.song.id}, 难度索引: ${widget.difficultyIndex}, 难度数量: ${widget.song.difficulties.length}',
    );
    debugPrint('是否为宴会场: $isUtage'); // 新增调试信息
    debugPrint('是否为协力宴会场: $isCoopUtage'); // 新增调试信息

    if (widget.difficulty.fitValue != null && !isUtage) {
      // 只有非宴会场才计算拟合定数差值
      double diff = widget.difficulty.fitValue! - widget.difficulty.value;
      // 保留两位小数，并添加+/-号
      diffText =
          diff >= 0 ? '+${diff.toStringAsFixed(2)}' : diff.toStringAsFixed(2);
      // 如果差值大于原定数，显示为红色（更难）；如果差值原定数，显示为绿色（更简单）；一样的话为灰色
      if (diff > 0.01) {
        diffColor = Colors.red;
      } else if (diff < -0.01) {
        diffColor = Colors.green;
      }
    }

    Widget previewButton() {
      return InkWell(
        onTap: _openChartPreview,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.deepPurple[100],
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.play_circle_outline,
                size: 16,
                color: Colors.deepPurple[800],
              ),
              const SizedBox(width: 4),
              Text(
                '谱面预览',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Colors.deepPurple[800],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 6.0), // 调整底部边距
      elevation: 2, // 调整阴影
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
      ), // 调整圆角
      child: Padding(
        padding: const EdgeInsets.all(10.0),
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // 难度标签和定数
                Row(
                  children: [
                    const Text(
                      '定数:',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      widget.song.difficultyDisplayValue(widget.difficulty),
                      style: TextStyle(
                        color: widget.difficulty.color,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),

                // 谱面类型及预览入口
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color:
                            isCoopUtage
                                ? Colors.lightGreen[100]
                                : (isUtage
                                    ? Colors.brown[100]
                                    : (widget.difficulty.type == 'SD'
                                        ? Colors.blue[100]
                                        : Colors.pink[100])),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Builder(
                        builder: (BuildContext context) {
                          if (isCoopUtage) {
                            return const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('🤝', style: TextStyle(fontSize: 14)),
                                SizedBox(width: 4),
                                Text(
                                  '协力谱面',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: Colors.black87,
                                  ),
                                ),
                              ],
                            );
                          } else if (isUtage) {
                            final rawContent =
                                widget.song.title.length >= 3
                                    ? widget.song.title.substring(0, 3)
                                    : widget.song.title;
                            return Text(
                              rawContent
                                  .replaceAll('[', '')
                                  .replaceAll(']', ''),
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: Colors.brown,
                              ),
                            );
                          }
                          return Text(
                            widget.difficulty.type == 'SD'
                                ? '标准谱面'
                                : (widget.difficulty.type == 'DX'
                                    ? 'DX谱面'
                                    : widget.difficulty.type),
                            style: TextStyle(
                              fontSize: 12,
                              color:
                                  widget.difficulty.type == 'SD'
                                      ? Colors.blue[800]
                                      : (widget.difficulty.type == 'DX'
                                          ? Colors.pink[800]
                                          : Colors.black87),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),

            // 拟合定数行，只有非宴会场时才显示
            if (!isUtage) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        const Text(
                          '拟合定数:',
                          style: TextStyle(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          widget.difficulty.fitValue != null
                              ? widget.difficulty.fitValue!.toStringAsFixed(2)
                              : '无数据',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color:
                                widget.difficulty.fitValue != null
                                    ? widget.difficulty.color
                                    : Colors.grey,
                          ),
                        ),
                        if (widget.difficulty.fitValue != null) ...[
                          const SizedBox(width: 4),
                          Text(
                            '($diffText)',
                            style: TextStyle(
                              color: diffColor,
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  previewButton(),
                ],
              ),
            ],

            if (isUtage) ...[
              const SizedBox(height: 8),
              Align(alignment: Alignment.centerRight, child: previewButton()),
            ],

            // 添加谱师信息
            const SizedBox(height: 8),
            Row(
              crossAxisAlignment: CrossAxisAlignment.center, // 垂直居中
              children: [
                GestureDetector(
                  onLongPress:
                      () => _showManageCharterAliasesDialog(context, charter),
                  child: const Text(
                    '谱师:',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: GestureDetector(
                    onLongPress:
                        () => _copyToClipboardAndShowToast(charter, '谱师'),
                    child: Text(
                      charter,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 14),
                    ),
                  ),
                ),
                if (playCount != null) ...[
                  const SizedBox(width: 8),
                  Text(
                    '游玩次数：$playCount',
                    style: TextStyle(fontSize: 13, color: Colors.grey[700]),
                  ),
                ],
                // 移除按钮
              ],
            ),
          ],
        ),
      ),
    );
  }

  // 得分细节区域
  Widget _buildScoreDetailsSection(BuildContext context) {
    // 获取各类型音符数量
    final int tapCount = widget.difficulty.notes?.tap ?? 0;
    final int holdCount = widget.difficulty.notes?.hold ?? 0;
    final int slideCount = widget.difficulty.notes?.slide ?? 0;
    final int touchCount = widget.difficulty.notes?.touch ?? 0;
    final int breakCount = widget.difficulty.notes?.breakNote ?? 0;

    // 计算总分
    int totalScore = 0;
    if (widget.difficulty.type == 'DX') {
      totalScore =
          (tapCount + touchCount) +
          (holdCount * 2) +
          (slideCount * 3) +
          (breakCount * 5);
    } else {
      totalScore =
          tapCount + (holdCount * 2) + (slideCount * 3) + (breakCount * 5);
    }

    totalScore = totalScore > 0 ? totalScore : 1;
    final double breakTotal = breakCount > 0 ? breakCount.toDouble() : 1.0;

    // 参照Kotlin代码更新计算逻辑(已废弃)
    //final String breakGreatScore = _formatPercentage((5.0 * 0.2 / totalScore) + ((0.01 / breakTotal) * 0.6));
    //final String breakGoodScore = _formatPercentage((5.0 * 0.5 / totalScore) + ((0.01 / breakTotal) * 0.7)); // 这里的逻辑参照了Kotlin的 breakGoodScore 和 breakGreat*Score
    //final String breakMissScore = _formatPercentage(5.0 / totalScore + 0.01 / breakTotal);

    final List<Map<String, dynamic>> scoreData = [
      {
        'type': 'TAP',
        'count': tapCount,
        'great': _formatPercentage(1.0 * 0.2 / totalScore),
        'good': _formatPercentage(1.0 * 0.5 / totalScore),
        'miss': _formatPercentage(1.0 / totalScore),
        'color': Colors.blue,
      },
      {
        'type': 'HOLD',
        'count': holdCount,
        'great': _formatPercentage(2.0 * 0.2 / totalScore),
        'good': _formatPercentage(2.0 * 0.5 / totalScore),
        'miss': _formatPercentage(2.0 / totalScore),
        'color': Colors.green,
      },
      {
        'type': 'SLIDE',
        'count': slideCount,
        'great': _formatPercentage(3.0 * 0.2 / totalScore),
        'good': _formatPercentage(3.0 * 0.5 / totalScore),
        'miss': _formatPercentage(3.0 / totalScore),
        'color': Colors.orange,
      },
    ];

    if (widget.difficulty.type == 'DX') {
      scoreData.insert(3, {
        // 插入到Slide和Break之间
        'type': 'TOUCH',
        'count': touchCount,
        'great': _formatPercentage(1.0 * 0.2 / totalScore),
        'good': _formatPercentage(1.0 * 0.5 / totalScore),
        'miss': _formatPercentage(1.0 / totalScore),
        'color': Colors.purple,
      });
    }

    if (breakCount > 0) {
      scoreData.add({
        'type': 'BREAK',
        'count': breakCount,
        // 参照Kotlin代码，添加三种Great失分和修正后的Good失分
        'great_1': _formatPercentage(
          5.0 * 0.2 / totalScore + (0.01 / breakTotal) * 0.6,
        ),
        'great_2': _formatPercentage(
          5.0 * 0.4 / totalScore + (0.01 / breakTotal) * 0.6,
        ),
        'great_3': _formatPercentage(
          5.0 * 0.5 / totalScore + (0.01 / breakTotal) * 0.6,
        ),
        'good': _formatPercentage(
          5.0 * 0.6 / totalScore + (0.01 / breakTotal) * 0.7,
        ), // 修正GOOD失分
        'miss': _formatPercentage(5.0 / totalScore + 0.01 / breakTotal),
        'color': Colors.red,
        'isBreak': true,
      });
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '得分数据',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 12),
            _buildScoreTable(context, scoreData, breakCount, breakTotal),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(8.0),
              decoration: BoxDecoration(
                color: Colors.grey[100],
                borderRadius: BorderRadius.circular(8.0),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    '得分说明:',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    '• 普通音符: GREAT扣分为基础分的20%, GOOD扣分为基础分的50%, MISS扣分为全部基础分。',
                    style: TextStyle(fontSize: 11),
                  ),
                  if (breakCount > 0) ...[
                    const SizedBox(height: 2),
                    const Text(
                      '• BREAK音符: 有三种PERFECT判定(2600/2550/2500)，其中2550和2500显示为小P。',
                      style: TextStyle(fontSize: 11),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '• 50落: 指所有BREAK中有一个打出2550的情况，达成率减少 ${_formatPercentage(0.01 / breakTotal * 0.25)}。',
                      style: const TextStyle(fontSize: 11),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '• 100落: 指所有BREAK中有一个打出2500的情况，达成率减少 ${_formatPercentage(0.01 / breakTotal * 0.5)}。',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // 统一的表格布局 - 恢复原有风格，但采用新的排版
  Widget _buildScoreTable(
    BuildContext context,
    List<Map<String, dynamic>> scoreData,
    int breakCount,
    double breakTotal,
  ) {
    final breakData = scoreData.firstWhere(
      (d) => d['isBreak'] == true,
      orElse: () => {},
    );
    final otherData = scoreData.where((d) => d['isBreak'] != true).toList();

    // 文本单元格的辅助函数
    Widget buildTextCell(
      String text, {
      FontWeight fontWeight = FontWeight.normal,
      Color color = Colors.black87,
      TextAlign textAlign = TextAlign.center,
    }) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6.0),
        child: Text(
          text,
          textAlign: textAlign,
          style: TextStyle(fontSize: 11, fontWeight: fontWeight, color: color),
        ),
      );
    }

    // 类型单元格的辅助函数
    Widget buildTypeCell(String text) {
      return Center(
        child: Text(
          text,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 11),
        ),
      );
    }

    return Column(
      children: [
        // 表头
        Container(
          padding: const EdgeInsets.symmetric(vertical: 6.0, horizontal: 8.0),
          decoration: BoxDecoration(
            color: Colors.grey[200],
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(8.0),
              topRight: Radius.circular(8.0),
            ),
          ),
          child: Row(
            children: [
              const Expanded(
                flex: 2,
                child: Text(
                  '类型',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                ),
              ),
              Expanded(
                flex: 3,
                child: Center(
                  child: Text(
                    'Great',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      color: Colors.pink.shade400,
                    ),
                  ),
                ),
              ),
              Expanded(
                flex: 3,
                child: Center(
                  child: Text(
                    'Good',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      color: Colors.green.shade600,
                    ),
                  ),
                ),
              ),
              Expanded(
                flex: 3,
                child: Center(
                  child: Text(
                    'Miss',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        ),

        // 普通音符行
        ...otherData.map(
          (data) => Container(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: Colors.grey[300]!)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8.0),
            child: Row(
              children: [
                Expanded(flex: 2, child: buildTypeCell(data['type'])),
                Expanded(
                  flex: 3,
                  child: buildTextCell(
                    data['great'],
                    color: Colors.pink.shade400,
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: buildTextCell(
                    data['good'],
                    color: Colors.green.shade600,
                  ),
                ),
                Expanded(
                  flex: 3,
                  child: buildTextCell(
                    data['miss'],
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
        ),

        // BREAK 音符特殊行
        if (breakCount > 0 && breakData.isNotEmpty)
          Container(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: Colors.grey[300]!)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8.0),
            child: IntrinsicHeight(
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: Center(child: buildTypeCell('BREAK')),
                  ),
                  Expanded(
                    flex: 3,
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        buildTextCell(
                          breakData['great_1'],
                          color: Colors.pink.shade400,
                        ),
                        buildTextCell(
                          breakData['great_2'],
                          color: Colors.pink.shade400,
                        ),
                        buildTextCell(
                          breakData['great_3'],
                          color: Colors.pink.shade400,
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    flex: 3,
                    child: Center(
                      child: buildTextCell(
                        breakData['good'],
                        color: Colors.green.shade600,
                      ),
                    ),
                  ),
                  Expanded(
                    flex: 3,
                    child: Center(
                      child: buildTextCell(
                        breakData['miss'],
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

        // 50落/100落行
        if (breakCount > 0)
          Container(
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: Colors.grey[300]!)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 8.0),
            child: Row(
              children: [
                Expanded(flex: 2, child: buildTypeCell('50落')),
                Expanded(
                  flex: 3,
                  child: buildTextCell(
                    _formatPercentage(0.01 / breakTotal * 0.25),
                  ),
                ),
                Expanded(flex: 2, child: buildTypeCell('100落')),
                Expanded(
                  flex: 4,
                  child: buildTextCell(
                    _formatPercentage(0.01 / breakTotal * 0.5),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  // 1. 创建新的格式化方法，实现向下取整
  String _formatPercentage(double value) {
    if (value.isNaN || value.isInfinite) {
      return '0.00000%';
    }
    // 将数字乘以10000000，取整，然后除以100000，得到保留5位小数的向下取整结果
    double truncated = (value * 10000000).floor() / 100000.0;
    return '${truncated.toStringAsFixed(5)}%';
  }

  // 新增：构建用户成绩显示区域
  Widget _buildUserScoreSection(
    BuildContext context,
    Map<String, dynamic> record,
  ) {
    final double achievements = record['achievements'] ?? 0.0;
    final String fc = record['fc'] ?? '';
    final String fs = record['fs'] ?? '';
    final String rate = record['rate'] ?? '';
    final int ra = record['ra'] ?? 0;
    final int dxScore = record['dxScore'] ?? 0;
    // final String levelLabel = record['level_label'] ?? '未知难度';
    // 统一难度标签显示
    String levelLabel = record['level_label'] ?? '未知难度';
    if (levelLabel.toLowerCase() == 're:master') {
      levelLabel = 'Re:Master';
    }

    return Card(
      margin: const EdgeInsets.only(top: 6.0, bottom: 6.0), // 调整顶部和底部边距
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      child: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        '达成率: ${achievements.toStringAsFixed(4)}%',
                        style: const TextStyle(
                          fontSize: 14,
                          color: Colors.deepPurple,
                        ),
                      ),
                    ),
                    Text(
                      'DX分数: $dxScore',
                      style: TextStyle(fontSize: 14, color: Colors.grey[700]),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        _buildFcImage(fc),
                        const SizedBox(width: 8),
                        _buildFsImage(fs),
                      ],
                    ),
                    Text(
                      'Rating: $ra',
                      style: TextStyle(fontSize: 14, color: Colors.blue[700]),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                // 将文本评级替换为图片评级
                Row(
                  children: [
                    const Text('评级: ', style: TextStyle(fontSize: 14)),
                    _buildRateImage(rate),
                  ],
                ),
              ],
            ),
            // 右下角按钮
            Positioned(
              right: 0,
              bottom: 0,
              child: Container(
                constraints: const BoxConstraints(minHeight: 28, maxHeight: 28),
                decoration: BoxDecoration(
                  color: Colors.lightBlueAccent,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: TextButton(
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 0,
                    ),
                    minimumSize: const Size(0, 28),
                    maximumSize: const Size(double.infinity, 28),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    backgroundColor: Colors.transparent,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(4),
                    ),
                    foregroundColor: Colors.white,
                    alignment: Alignment.center,
                  ),
                  child: const Text(
                    'Rating计算器',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                      height: 1,
                    ),
                  ),
                  onPressed: () async {
                    final TextEditingController controller =
                        TextEditingController();
                    double? previewValue;
                    bool previewAp = false;
                    String? errorText;
                    await showDialog(
                      context: context,
                      builder: (context) {
                        return StatefulBuilder(
                          builder: (context, setState) {
                            String titleText = '输入达成率';
                            int? previewRating;
                            if (previewValue != null) {
                              final ds = widget.difficulty.value;
                              previewRating = RatingHelper.calculateDxRating(
                                ds,
                                previewValue!,
                                fc: previewAp ? 'ap' : null,
                              );
                              titleText =
                                  '定数$ds\n达成率${previewValue!.toStringAsFixed(4)}%\nRating: $previewRating';
                            }
                            return AlertDialog(
                              title: Text(titleText, textAlign: TextAlign.left),
                              content: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  TextField(
                                    controller: controller,
                                    keyboardType:
                                        const TextInputType.numberWithOptions(
                                          decimal: true,
                                        ),
                                    decoration: const InputDecoration(
                                      hintText: '请输入达成率（0~101，支持小数）',
                                    ),
                                    autofocus: true,
                                    onChanged: (text) {
                                      final value = double.tryParse(
                                        text.trim(),
                                      );
                                      if (value != null &&
                                          value >= 0 &&
                                          value <= 101) {
                                        setState(() {
                                          previewValue = value;
                                          errorText = null;
                                        });
                                      } else {
                                        setState(() {
                                          previewValue = null;
                                          errorText = '请输入0~101之间的数字';
                                        });
                                      }
                                    },
                                  ),
                                  if (errorText != null)
                                    Padding(
                                      padding: const EdgeInsets.only(top: 8.0),
                                      child: Text(
                                        errorText!,
                                        style: const TextStyle(
                                          color: Colors.red,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  CheckboxListTile(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    controlAffinity:
                                        ListTileControlAffinity.leading,
                                    title: const Text(
                                      'AP / AP+（+1 Rating）',
                                      style: TextStyle(fontSize: 13),
                                    ),
                                    value: previewAp,
                                    onChanged: (value) =>
                                        setState(() => previewAp = value ?? false),
                                  ),
                                ],
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () {
                                    Navigator.of(context).pop();
                                  },
                                  child: const Text('关闭'),
                                ),
                              ],
                            );
                          },
                        );
                      },
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  int? _toNullableInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    return int.tryParse(value.toString());
  }

  // 新增：构建评级图片显示
  Widget _buildRateImage(String rate) {
    // 将评级转为小写并去除任何空格
    final String normalizedRate = rate.toLowerCase().trim();
    String imagePath;

    // 根据评级选择对应的图片
    switch (normalizedRate) {
      case 'd':
        imagePath = 'assets/images/mmd_player_rtsong_d.png';
        break;
      case 'c':
        imagePath = 'assets/images/mmd_player_rtsong_c.png';
        break;
      case 'b':
        imagePath = 'assets/images/mmd_player_rtsong_b.png';
        break;
      case 'bb':
        imagePath = 'assets/images/mmd_player_rtsong_bb.png';
        break;
      case 'bbb':
        imagePath = 'assets/images/mmd_player_rtsong_bbb.png';
        break;
      case 'a':
        imagePath = 'assets/images/mmd_player_rtsong_a.png';
        break;
      case 'aa':
        imagePath = 'assets/images/mmd_player_rtsong_aa.png';
        break;
      case 'aaa':
        imagePath = 'assets/images/mmd_player_rtsong_aaa.png';
        break;
      case 's':
        imagePath = 'assets/images/mmd_player_rtsong_s.png';
        break;
      case 'sp':
        imagePath = 'assets/images/mmd_player_rtsong_sp.png';
        break;
      case 'ss':
        imagePath = 'assets/images/mmd_player_rtsong_ss.png';
        break;
      case 'ssp':
        imagePath = 'assets/images/mmd_player_rtsong_ssp.png';
        break;
      case 'sss':
        imagePath = 'assets/images/mmd_player_rtsong_sss.png';
        break;
      case 'sssp':
        imagePath = 'assets/images/mmd_player_rtsong_sssp.png';
        break;
      default:
        // 如果没有匹配的评级，显示文本
        return Text(
          rate.toUpperCase(),
          style: TextStyle(fontSize: 14, color: Colors.green[700]),
        );
    }

    return Image.asset(imagePath, height: 24, fit: BoxFit.contain);
  }

  // 新增：构建FC图片
  Widget _buildFcImage(String fcStatus) {
    // 将fc状态转为小写并去除空格
    final String normalizedFc = fcStatus.toLowerCase().trim();
    String imagePath;

    // 定义有效的FC状态值
    final validFcStatuses = {'fc', 'fcp', 'ap', 'app'};
    final bool isAchieved = validFcStatuses.contains(normalizedFc);

    // 根据FC状态选择对应的图片
    switch (normalizedFc) {
      case 'fc':
        imagePath = 'assets/images/mmd_player_rtsong_fc.png';
        break;
      case 'fcp':
        imagePath = 'assets/images/mmd_player_rtsong_fcp.png';
        break;
      case 'ap':
        imagePath = 'assets/images/mmd_player_rtsong_ap.png';
        break;
      case 'app':
        imagePath = 'assets/images/mmd_player_rtsong_app.png';
        break;
      default:
        // 默认使用FC图标，但应用黑白滤镜
        imagePath = 'assets/images/mmd_player_rtsong_fc.png';
    }

    // 创建图片组件
    final image = Image.asset(imagePath, height: 25, fit: BoxFit.contain);

    // 如果未达成（不是有效的FC状态），应用黑白滤镜
    if (!isAchieved) {
      return ColorFiltered(
        colorFilter: const ColorFilter.matrix([
          0.299,
          0.587,
          0.114,
          0,
          0,
          0.299,
          0.587,
          0.114,
          0,
          0,
          0.299,
          0.587,
          0.114,
          0,
          0,
          0,
          0,
          0,
          1,
          0,
        ]),
        child: image,
      );
    }

    return image;
  }

  // 新增：构建FS图片
  Widget _buildFsImage(String fsStatus) {
    // 将fs状态转为小写并去除空格
    final String normalizedFs = fsStatus.toLowerCase().trim();
    String imagePath;

    // 定义有效的FS状态值
    final validFsStatuses = {'fs', 'fsp', 'fsd', 'fsdp'};
    final bool isAchieved = validFsStatuses.contains(normalizedFs);

    // 根据FS状态选择对应的图片
    switch (normalizedFs) {
      case 'fs':
        imagePath = 'assets/images/mmd_player_rtsong_fs.png';
        break;
      case 'fsp':
        imagePath = 'assets/images/mmd_player_rtsong_fsp.png';
        break;
      case 'fsd':
        imagePath = 'assets/images/mmd_player_rtsong_fsd.png';
        break;
      case 'fsdp':
        imagePath = 'assets/images/mmd_player_rtsong_fsdp.png';
        break;
      default:
        // 默认使用FS图标，但应用黑白滤镜
        imagePath = 'assets/images/mmd_player_rtsong_fs.png';
    }

    // 创建图片组件
    final image = Image.asset(imagePath, height: 25, fit: BoxFit.contain);

    // 如果未达成（不是有效的FS状态），应用黑白滤镜
    if (!isAchieved) {
      return ColorFiltered(
        colorFilter: const ColorFilter.matrix([
          0.299,
          0.587,
          0.114,
          0,
          0,
          0.299,
          0.587,
          0.114,
          0,
          0,
          0.299,
          0.587,
          0.114,
          0,
          0,
          0,
          0,
          0,
          1,
          0,
        ]),
        child: image,
      );
    }

    return image;
  }
}
