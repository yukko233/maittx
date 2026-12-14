import 'package:flutter/material.dart';

class ChartBarView extends StatelessWidget {
  final List<int>
  values; // 当前谱面的音符数量列表 [总量, TAP, HOLD, SLIDE, TOUCH(仅DX), BREAK]
  final Color barColor; // 进度条基础颜色

  const ChartBarView({super.key, required this.values, required this.barColor});

  @override
  Widget build(BuildContext context) {
    // 确保values至少有6个元素（总量, TAP, HOLD, SLIDE, TOUCH, BREAK）
    final List<int> safeValues =
        values.length >= 6
            ? values
            : List.generate(
              6,
              (index) => index < values.length ? values[index] : 0,
            );

    // 计算总音符数量（不包括总量本身，所以从索引1开始）
    final int totalNotes = safeValues[0];

    // 准备音符类型及其对应的颜色
    final List<MapEntry<String, Color>> noteTypes = [
      MapEntry('TAP', Colors.blue),
      MapEntry('HOLD', Colors.green),
      MapEntry('SLIDE', Colors.orange),
      MapEntry('TOUCH', Colors.purple),
      MapEntry('BREAK', Colors.red),
    ];

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                '谱面组成',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
              ),
              Text(
                '总物量: ${safeValues[0]}',
                style: const TextStyle(fontSize: 14),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // 为每种音符类型构建一个进度条
          for (int i = 0; i < noteTypes.length; i++)
            _buildProgressItem(
              context,
              noteTypes[i].key, // 音符类型名称
              safeValues[i + 1], // 对应的音符数量
              totalNotes, // 总音符数量
              noteTypes[i].value, // 音符类型对应的颜色
            ),
        ],
      ),
    );
  }

  // 构建单个进度条项
  Widget _buildProgressItem(
    BuildContext context,
    String label,
    int value,
    int totalNotes,
    Color color,
  ) {
    // 计算占比（防止除以0）
    final double percentage = totalNotes > 0 ? value / totalNotes : 0;
    final String percentageText = '${(percentage * 100).toStringAsFixed(1)}%';

    return Padding(
      padding: const EdgeInsets.only(bottom: 12.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 标签和数值
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('$label ($value)', style: const TextStyle(fontSize: 14)),
              Text(percentageText, style: const TextStyle(fontSize: 14)),
            ],
          ),
          const SizedBox(height: 4),
          // 进度条
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: percentage,
              backgroundColor: Colors.grey[200],
              color: color,
              minHeight: 10,
            ),
          ),
        ],
      ),
    );
  }
}
