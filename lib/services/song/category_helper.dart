// 分类处理工具类，包含分类映射和排序逻辑

class CategoryHelper {
  // 将API返回的原始类别名称映射到简化的显示名称
  static const Map<String, String> rawToSimplifiedCategoryMap = {
    '舞萌': '舞萌',
    'maimai': '舞萌',
    '流行&动漫': '流行&动漫',
    'POPSアニメ': '流行&动漫',
    'niconico & VOCALOID': 'niconico & VOCALOID',
    'niconicoボーカロイド': 'niconico & VOCALOID',
    '其他游戏': '其他游戏',
    'ゲームバラエティ': '其他游戏',
    '东方Project': '东方Project',
    '東方Project': '东方Project',
    '音击&中二节奏': '音击&中二节奏',
    'オンゲキCHUNITHM': '音击&中二节奏',
    '宴会场': '宴会场',
    '宴会場': '宴会场',
    'UTAGE': '宴会场',
  };

  // 歌曲类别列表，用于筛选选项的显示和排序
  static const List<String> simplifiedCategoryOrder = [
    '任意类别',
    '舞萌',
    '流行&动漫',
    'niconico & VOCALOID',
    '其他游戏',
    '东方Project',
    '音击&中二节奏',
    '宴会场',
    '未知分类',
  ];

  // 转换原始分类名称为简化分类名称
  static String simplifyCategory(String rawCategory) {
    return rawToSimplifiedCategoryMap[rawCategory] ?? '未知分类';
  }

  // 按预设顺序排序分类列表
  static List<String> sortCategories(List<String> categories) {
    categories.sort((a, b) {
      int indexA = simplifiedCategoryOrder.indexOf(a);
      int indexB = simplifiedCategoryOrder.indexOf(b);
      if (indexA == -1 && indexB == -1) return a.compareTo(b);
      if (indexA == -1) return 1;
      if (indexB == -1) return -1;
      return indexA.compareTo(indexB);
    });
    return categories;
  }
}
