import 'package:maittx/page/responsive_layout.dart';
import 'package:flutter/material.dart';

class HelpPage extends StatelessWidget {
  const HelpPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('帮助')),
      body: ResponsivePageFrame(
        maxWidth: 800,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            _buildTip(
              context,
              title: '首页搜索图标',
              lines: const ['单击：展开/收起筛选面板', '长按：一键重置所有筛选条件'],
              leading: Icons.search,
            ),
            const SizedBox(height: 12),
            _buildTip(
              context,
              title: '歌曲详情页 - 封面',
              lines: const ['长按封面：查看大图，并可选择保存到相册'],
              leading: Icons.image,
            ),
            const SizedBox(height: 12),
            _buildTip(
              context,
              title: '歌曲详情页 - 文本复制',
              lines: const ['长按歌曲标题：复制标题', '长按艺术家名称：复制艺术家'],
              leading: Icons.copy_all,
            ),
            const SizedBox(height: 12),
            _buildTip(
              context,
              title: '歌曲详情页 - 别名',
              lines: const [
                '长按任意别名标签：复制该别名',
                '长按“别名:”文字：打开管理自定义别名',
                '在“所有别名”列表中长按某一项也可复制',
                '长按“谱师”文字：打开自定义谱师别名',
              ],
              leading: Icons.label_outline,
            ),
            const SizedBox(height: 12),
            // 个人中心 - MAID 显示/复制 提示已按需求移除
          ],
        ),
      ),
    );
  }

  Widget _buildTip(
    BuildContext context, {
    required String title,
    required List<String> lines,
    required IconData leading,
  }) {
    return Card(
      elevation: 0,
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              backgroundColor: Theme.of(context).colorScheme.primaryContainer,
              child: Icon(
                leading,
                color: Theme.of(context).colorScheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 6),
                  ...lines.map(
                    (l) => Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('• '),
                          Expanded(child: Text(l)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
