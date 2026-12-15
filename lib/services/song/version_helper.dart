// 版本处理工具类，包含版本映射和排序逻辑

class VersionHelper {
  // 将API返回的原始版本名称映射到简化的显示名称
  static const Map<String, String> rawToSimplifiedVersionMap = {
    'maimai': 'maimai',
    'maimai PLUS': 'maimai+',
    'maimai GreeN': 'Green',
    'maimai GreeN PLUS': 'Green+',
    'maimai ORANGE': 'Orange',
    'maimai ORANGE PLUS': 'Orange+',
    'maimai PiNK': 'Pink',
    'maimai PiNK PLUS': 'Pink+',
    'maimai MURASAKi': 'Murasaki',
    'maimai MURASAKi PLUS': 'Murasaki+',
    'maimai MiLK': 'Milk',
    'MiLK PLUS': 'Milk+',
    'maimai FiNALE': 'Finale',

    // 新框体版本映射
    'maimai でらっくす': 'DX2020',
    'maimai でらっくす Splash': 'DX2021',
    'maimai でらっくす UNiVERSE': 'DX2022',
    'maimai でらっくす FESTiVAL': 'DX2023',
    'maimai でらっくす BUDDiES': 'DX2024',
    'maimai でらっくす PRiSM': 'DX2025',
    'maimai でらっくす PRiSM PLUS': 'DX2026',
    'maimai でらっくす CiRCLE': 'DX2027',
    'maimai でらっくす MAGiCAL': 'DX2028',
  };

  // 简化后的版本名称的排序权重
  static const Map<String, int> simplifiedVersionWeight = {
    // 按发布时间排序，key为rawToSimplifiedVersionMap的值
    'maimai': 10,
    'maimai+': 20,
    'Green': 30,
    'Green+': 40,
    'Orange': 50,
    'Orange+': 60,
    'Pink': 70,
    'Pink+': 80,
    'Murasaki': 90,
    'Murasaki+': 100,
    'Milk': 110,
    'Milk+': 120,
    'Finale': 130,
    'DX2020': 140,
    'DX2021': 160,
    'DX2022': 180,
    'DX2023': 190,
    'DX2024': 200,
    'DX2025': 210,
    'DX2026': 220,
    'DX2027': 230,
    'DX2028': 240,
    // 未知版本排在最后
    '未知版本': 999,
  };

  // 转换原始版本名称为简化版本名称
  static String simplifyVersion(String rawVersion) {
    return rawToSimplifiedVersionMap[rawVersion] ?? '未知版本';
  }

  // 按权重排序版本列表
  static List<String> sortVersions(List<String> versions) {
    versions.sort((a, b) {
      int weightA = simplifiedVersionWeight[a] ?? 998;
      int weightB = simplifiedVersionWeight[b] ?? 998;
      return weightA.compareTo(weightB);
    });
    return versions;
  }
}
