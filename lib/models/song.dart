import 'package:flutter/material.dart'; // 导入 Material 库，以便在模型中使用 Color

// 谱面中的音符数据结构
class NoteData {
  final int? tap; // TAP音符数量
  final int? hold; // HOLD音符数量
  final int? slide; // SLIDE音符数量
  final int? touch; // TOUCH音符数量（仅DX谱面）
  final int? breakNote; // BREAK音符数量
  final int? total; // 总物量

  const NoteData({
    this.tap,
    this.hold,
    this.slide,
    this.touch,
    this.breakNote,
    this.total,
  });

  // 添加copyWith方法，用于创建具有部分修改属性的副本
  NoteData copyWith({
    int? tap,
    int? hold,
    int? slide,
    int? touch,
    int? breakNote,
    int? total,
  }) {
    return NoteData(
      tap: tap ?? this.tap,
      hold: hold ?? this.hold,
      slide: slide ?? this.slide,
      touch: touch ?? this.touch,
      breakNote: breakNote ?? this.breakNote,
      total: total ?? this.total,
    );
  }
}

// 定义一个类来表示歌曲的难度信息
class Difficulty {
  final String label; // 难度标签 (例如 'Basic', 'Expert')
  final double value; // 难度数值 (例如 4.0, 13.8)
  final Color color; // 对应难度的颜色
  final String type; // 添加谱面类型字段 ('SD' 或 'DX')
  final String? charter; // 谱面设计师
  final double? fitValue; // 拟合定数（社区数据）
  final NoteData? notes; // 谱面音符数据

  const Difficulty({
    required this.label,
    required this.value,
    required this.color,
    required this.type,
    this.charter,
    this.fitValue,
    this.notes,
  });

  // 添加copyWith方法，用于创建具有部分修改属性的副本
  Difficulty copyWith({
    String? label,
    double? value,
    Color? color,
    String? type,
    String? charter,
    double? fitValue,
    NoteData? notes,
  }) {
    return Difficulty(
      label: label ?? this.label,
      value: value ?? this.value,
      color: color ?? this.color,
      type: type ?? this.type,
      charter: charter ?? this.charter,
      fitValue: fitValue ?? this.fitValue,
      notes: notes ?? this.notes,
    );
  }

  // TODO: 考虑添加 fromJson 工厂构造函数，以便更方便地解析 JSON
}

// 宴会场（Utage）谱面不参与常规 Rating 计算，其定数在底层数据中只是为了对齐
// 标级而统一赋予的占位值（小数 .0 对应普通等级，.7 对应 + 等级）。
// 游戏内原生以问号标级显示：x.0 => "x?"，x.7 => "x+?"。
String formatUtageDifficultyValue(double value) {
  final int integerPart = value.floor();
  final double decimalPart = value - integerPart;
  return decimalPart >= 0.5 ? '$integerPart+?' : '$integerPart?';
}

// 定义一个类来表示一首歌曲的数据
class Song {
  String id; // 歌曲唯一标识符
  String title; // 歌曲标题
  String artist; // 艺术家
  String imageUrl; // 专辑封面图片的 URL
  String category; // 歌曲分类 (例如 '音击&中二节奏', '舞萌')
  String gameVersion; // 游戏版本/标记 (例如 'DX2024')
  List<Difficulty> difficulties; // 难度列表，现在为可变列表以支持更新拟合定数
  String
  chartType; // 谱面类型 (例如 'Standard', 'DX', '宴会场') - 这个字段可能需要重新评估其作用，因为 Difficulty 中已有 type
  List<String> alias; // 别名字段，改为可变列表以支持更新别名
  String? bpm; // 添加 bpm 字段，类型为 String? 以允许 null
  bool isFavorite; // 收藏状态，改为可变变量以支持切换状态

  Song({
    required this.id,
    required this.title,
    required this.artist,
    required this.imageUrl,
    required this.category,
    required this.gameVersion,
    required this.difficulties,
    required this.chartType,
    required this.alias,
    this.bpm, // 在构造函数中接收 bpm
    this.isFavorite = false, // 默认为 false
  });

  // 添加复制方法，用于创建具有部分修改属性的副本
  Song copyWith({
    String? id,
    String? title,
    String? artist,
    String? imageUrl,
    String? category,
    String? gameVersion,
    List<Difficulty>? difficulties,
    String? chartType,
    List<String>? alias,
    String? bpm,
    bool? isFavorite,
  }) {
    return Song(
      id: id ?? this.id,
      title: title ?? this.title,
      artist: artist ?? this.artist,
      imageUrl: imageUrl ?? this.imageUrl,
      category: category ?? this.category,
      gameVersion: gameVersion ?? this.gameVersion,
      difficulties: difficulties ?? List<Difficulty>.from(this.difficulties),
      chartType: chartType ?? this.chartType,
      alias: alias ?? List<String>.from(this.alias),
      bpm: bpm ?? this.bpm,
      isFavorite: isFavorite ?? this.isFavorite,
    );
  }

  /// 是否为宴会场（Utage）谱面
  bool get isUtage => category == '宴会场' || chartType == '宴会场';

  /// 谱面定数的显示文本。
  /// 宴会场谱面使用游戏内原生问号标级（x.0 -> "x?"，x.7 -> "x+?"），
  /// 其余谱面保持带小数点的原定数显示。
  String difficultyDisplayValue(Difficulty difficulty) {
    if (!isUtage) {
      return difficulty.value.toString();
    }
    return formatUtageDifficultyValue(difficulty.value);
  }

  // TODO: 考虑添加 fromJson 工厂构造函数，以便更方便地解析 JSON
}
