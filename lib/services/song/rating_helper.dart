// Rating计算工具类，提供舞萌DX评级和分数计算相关功能

import 'package:flutter/material.dart';

class RatingHelper {
  // 根据定数、达成率与 FC 状态计算 DX Rating 值。
  // AP / AP+ 在 UserRating.ApBonusTable 中各有 +1 单曲 Rating 加成。
  static int calculateDxRating(double ds, double achievements, {String? fc}) {
    // 达成率上限为100.5%
    double cappedAchievements = achievements > 100.5 ? 100.5 : achievements;

    // 获取评级系数
    double ratingFactor = getRatingFactor(cappedAchievements);

    // 计算DX Rating值并向下取整
    final baseRating = (ds * (cappedAchievements / 100) * ratingFactor).floor();

    final normalizedFc = fc?.trim().toLowerCase() ?? '';
    final apBonus = normalizedFc == 'ap' || normalizedFc == 'app' ? 1 : 0;
    return baseRating + apBonus;
  }

  // 根据达成率获取评级系数
  static double getRatingFactor(double achievements) {
    if (achievements >= 100.5) return 22.4; // SSS+
    if (achievements >= 100.0) return 21.6; // SSS
    if (achievements >= 99.5) return 21.1; // SS+
    if (achievements >= 99.0) return 20.8; // SS
    if (achievements >= 98.0) return 20.3; // S+
    if (achievements >= 97.0) return 20.0; // S
    if (achievements >= 94.0) return 16.8; // AAA
    if (achievements >= 90.0) return 15.2; // AA
    if (achievements >= 80.0) return 13.6; // A
    if (achievements >= 75.0) return 12.0; // BBB
    if (achievements >= 70.0) return 11.2; // BB
    if (achievements >= 60.0) return 9.6; // B
    if (achievements >= 50.0) return 8.0; // C
    if (achievements >= 40.0) return 6.4; // D
    if (achievements >= 30.0) return 4.8;
    if (achievements >= 20.0) return 3.2;
    if (achievements >= 10.0) return 1.6;
    return 0.0;
  }

  // 根据达成率获取评级等级
  static int getRateFromAchievements(double achievements) {
    if (achievements >= 100.5) return 9; // SSS+
    if (achievements >= 100.0) return 8; // SSS
    if (achievements >= 99.5) return 7; // SS+
    if (achievements >= 99.0) return 6; // SS
    if (achievements >= 98.0) return 5; // S+
    if (achievements >= 97.0) return 4; // S
    if (achievements >= 94.0) return 3; // AAA
    if (achievements >= 90.0) return 2; // AA
    if (achievements >= 80.0) return 1; // A
    return 0; // BBB及以下
  }

  // 获取评级文本
  static String getRateText(int rate) {
    switch (rate) {
      case 0:
        return 'D';
      case 1:
        return 'C';
      case 2:
        return 'B';
      case 3:
        return 'A';
      case 4:
        return 'AA';
      case 5:
        return 'AAA';
      case 6:
        return 'S';
      case 7:
        return 'SS';
      case 8:
        return 'SSS';
      case 9:
        return 'S+';
      default:
        return '?';
    }
  }

  // 获取成绩评级颜色
  static Color getRateColor(int rate) {
    switch (rate) {
      case 0:
        return Colors.grey; // D
      case 1:
        return Colors.green; // C
      case 2:
        return Colors.blue; // B
      case 3:
        return Colors.orange; // A
      case 4:
        return Colors.red; // AA
      case 5:
        return Colors.purple; // AAA
      case 6:
        return Colors.pink; // S
      case 7:
        return Colors.amber; // SS
      case 8:
        return Colors.deepPurple; // SSS
      case 9:
        return Colors.deepPurple; // SSS+
      default:
        return Colors.grey;
    }
  }

  // 获取Rating颜色
  static Color getRatingColor(int rating) {
    if (rating >= 15000) return Colors.purple;
    if (rating >= 14000) return Colors.red;
    if (rating >= 13000) return Colors.orange;
    if (rating >= 12000) return Colors.yellow;
    if (rating >= 10000) return Colors.green;
    return Colors.blue;
  }

  // 获取难度颜色
  static Color getDifficultyColor(String levelLabel) {
    switch (levelLabel) {
      case 'Basic':
        return Colors.green;
      case 'Advanced':
        return Colors.yellow;
      case 'Expert':
        return Colors.red;
      case 'Master':
        return Colors.purple;
      case 'Re:MASTER':
        return Colors.white;
      default:
        return Colors.grey;
    }
  }

  // 获取评级图片资源路径
  static String getRateImagePath(double achievements) {
    if (achievements >= 100.5) {
      return 'assets/images/mmd_player_rtsong_sssp.png';
    }
    if (achievements >= 100.0) return 'assets/images/mmd_player_rtsong_sss.png';
    if (achievements >= 99.5) return 'assets/images/mmd_player_rtsong_ssp.png';
    if (achievements >= 99.0) return 'assets/images/mmd_player_rtsong_ss.png';
    if (achievements >= 98.0) return 'assets/images/mmd_player_rtsong_sp.png';
    if (achievements >= 97.0) return 'assets/images/mmd_player_rtsong_s.png';
    if (achievements >= 94.0) return 'assets/images/mmd_player_rtsong_aaa.png';
    if (achievements >= 90.0) return 'assets/images/mmd_player_rtsong_aa.png';
    if (achievements >= 80.0) return 'assets/images/mmd_player_rtsong_a.png';
    if (achievements >= 75.0) return 'assets/images/mmd_player_rtsong_bbb.png';
    if (achievements >= 70.0) return 'assets/images/mmd_player_rtsong_bb.png';
    if (achievements >= 60.0) return 'assets/images/mmd_player_rtsong_b.png';
    if (achievements >= 30.0) return 'assets/images/mmd_player_rtsong_c.png';
    return 'assets/images/mmd_player_rtsong_d.png';
  }

  // 获取谱面类型图标
  static String getChartTypeImagePath(bool isDx) {
    return isDx
        ? 'assets/images/mmd_player_rtsong_icon_dx.png'
        : 'assets/images/mmd_player_rtsong_icon_standard.png';
  }
}
