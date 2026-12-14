import 'package:maittx/services/storage/save_load_service.dart';
import 'package:flutter/foundation.dart';
import 'package:maittx/models/score_source.dart';

class UserInfo {
  // 用户名
  String? userName;
  int? userRating;
  bool? isLogin;
  String? localAvatarPath;
  Map<String, String>? avatarMap; // 存储用户ID和头像路径的映射
  int? totalPlayCount; // 总游戏次数
  int? currentPlayCount; // 当前版本游戏次数
  String? lastLoginTime; // 最近登录时间
  String? lastLoginVersion; // 最近登录版本
  String? lastLoginArea; // 最近登录地区
  String? registerDate; // 注册日期
  String? registerVersion; // 注册版本
  int? banState; // 封号状态 0=正常 非0=封号

  // 水鱼查分器账号相关信息
  String? divingFishUsername; // 水鱼查分器用户名
  String? divingFishPassword; // 水鱼查分器密码
  String? divingFishJwtToken; // 水鱼查分器JWT Token
  String? divingFishImportToken; // 水鱼查分器Import Token
  String? divingFishUserId; // 水鱼查分器用户ID
  String? divingFishAvatarUrl; // 水鱼查分器头像URL

  // 落雪查分器账号相关信息
  String? lxnsApiToken;
  String? lxnsPlayerName;
  String? lxnsFriendCode;
  String? lxnsAvatarUrl;

  // 当前用于查询与展示的成绩数据源
  ScoreSource scoreSource = ScoreSource.divingFish;

  // 显示设置
  bool showPlayCountInProgress = true; // 是否在牌子和旧框界面显示PC数
  bool showMusicPlayerInDetail = true; // 是否在歌曲详情页显示播放控件

  // 单例模式
  static final UserInfo _instance = UserInfo._internal();

  // 工厂构造函数
  factory UserInfo() => _instance;

  // 私有构造函数
  UserInfo._internal();

  /// 从存储中加载用户信息
  Future<void> loadFromStorage() async {
    final data = await SaveLoadUtils().loadData('user_info');
    if (data != null) {
      if (data.containsKey('userRating')) {
        userRating = data['userRating'];
      }
      if (data.containsKey('userName')) {
        userName = data['userName'];
      }
      if (data.containsKey('isLogin')) {
        isLogin = data['isLogin'];
      }
      if (data.containsKey('localAvatarPath')) {
        localAvatarPath = data['localAvatarPath'];
      }
      if (data.containsKey('avatarMap')) {
        avatarMap = Map<String, String>.from(data['avatarMap']);
      } else {
        avatarMap = {};
      }
      if (data.containsKey('totalPlayCount')) {
        totalPlayCount = data['totalPlayCount'];
      }
      if (data.containsKey('currentPlayCount')) {
        currentPlayCount = data['currentPlayCount'];
      }
      if (data.containsKey('lastLoginTime')) {
        lastLoginTime = data['lastLoginTime'];
      }
      if (data.containsKey('lastLoginVersion')) {
        lastLoginVersion = data['lastLoginVersion'];
      }
      if (data.containsKey('lastLoginArea')) {
        lastLoginArea = data['lastLoginArea'];
      }
      if (data.containsKey('registerDate')) {
        registerDate = data['registerDate'];
      }
      if (data.containsKey('registerVersion')) {
        registerVersion = data['registerVersion'];
      }
      if (data.containsKey('banState')) {
        banState = data['banState'];
      }
      // 加载水鱼查分器账号信息
      if (data.containsKey('divingFishUsername')) {
        divingFishUsername = data['divingFishUsername'];
      }
      if (data.containsKey('divingFishPassword')) {
        divingFishPassword = data['divingFishPassword'];
      }
      if (data.containsKey('divingFishJwtToken')) {
        divingFishJwtToken = data['divingFishJwtToken'];
      }
      if (data.containsKey('divingFishImportToken')) {
        divingFishImportToken = data['divingFishImportToken'];
      }
      if (data.containsKey('divingFishUserId')) {
        divingFishUserId = data['divingFishUserId'];
      }
      if (data.containsKey('divingFishAvatarUrl')) {
        divingFishAvatarUrl = data['divingFishAvatarUrl'];
      }
      lxnsApiToken = data['lxnsApiToken']?.toString();
      lxnsPlayerName = data['lxnsPlayerName']?.toString();
      lxnsFriendCode = data['lxnsFriendCode']?.toString();
      lxnsAvatarUrl = data['lxnsAvatarUrl']?.toString();
      scoreSource = ScoreSource.fromStorage(data['scoreSource']);
      // 加载显示设置
      if (data.containsKey('showPlayCountInProgress')) {
        showPlayCountInProgress = data['showPlayCountInProgress'] ?? true;
      }
      if (data.containsKey('showMusicPlayerInDetail')) {
        showMusicPlayerInDetail = data['showMusicPlayerInDetail'] ?? true;
      }
    }
  }

  /// 保存用户信息到存储中
  Future<void> saveToStorage() async {
    await SaveLoadUtils().saveData('user_info', {
      if (userRating != null) 'userRating': userRating!,
      if (userName != null) 'userName': userName!,
      if (isLogin != null) 'isLogin': isLogin!,
      if (localAvatarPath != null) 'localAvatarPath': localAvatarPath!,
      if (avatarMap != null) 'avatarMap': avatarMap!,
      if (totalPlayCount != null) 'totalPlayCount': totalPlayCount!,
      if (currentPlayCount != null) 'currentPlayCount': currentPlayCount!,
      if (lastLoginTime != null) 'lastLoginTime': lastLoginTime!,
      if (lastLoginVersion != null) 'lastLoginVersion': lastLoginVersion!,
      if (lastLoginArea != null) 'lastLoginArea': lastLoginArea!,
      if (registerDate != null) 'registerDate': registerDate!,
      if (registerVersion != null) 'registerVersion': registerVersion!,
      if (banState != null) 'banState': banState!,
      // 保存水鱼查分器账号信息
      if (divingFishUsername != null) 'divingFishUsername': divingFishUsername!,
      if (divingFishPassword != null) 'divingFishPassword': divingFishPassword!,
      if (divingFishJwtToken != null) 'divingFishJwtToken': divingFishJwtToken!,
      if (divingFishImportToken != null)
        'divingFishImportToken': divingFishImportToken!,
      if (divingFishUserId != null) 'divingFishUserId': divingFishUserId!,
      if (divingFishAvatarUrl != null)
        'divingFishAvatarUrl': divingFishAvatarUrl!,
      if (lxnsApiToken != null) 'lxnsApiToken': lxnsApiToken!,
      if (lxnsPlayerName != null) 'lxnsPlayerName': lxnsPlayerName!,
      if (lxnsFriendCode != null) 'lxnsFriendCode': lxnsFriendCode!,
      if (lxnsAvatarUrl != null) 'lxnsAvatarUrl': lxnsAvatarUrl!,
      'scoreSource': scoreSource.storageValue,
      // 显示设置
      'showPlayCountInProgress': showPlayCountInProgress,
      'showMusicPlayerInDetail': showMusicPlayerInDetail,
    });
  }

  /// 保存头像路径
  Future<void> saveAvatarPath(String path) async {
    localAvatarPath = path;
    await saveToStorage();
  }

  /// 获取用户头像路径
  String? getAvatarPathForUser(String userId) {
    return avatarMap?[userId];
  }

  /// 清除用户数据但保留头像映射
  Future<void> clearUserData() async {
    debugPrint('清除用户数据，保留头像映射');
    final savedAvatarMap = avatarMap; // 保存头像映射

    // 清空用户数据
    userRating = null;
    userName = null;
    isLogin = null;
    localAvatarPath = null;
    // 清除新增字段
    totalPlayCount = null;
    currentPlayCount = null;
    lastLoginTime = null;
    lastLoginVersion = null;
    lastLoginArea = null;
    registerDate = null;
    registerVersion = null;
    banState = null;
    // 清除水鱼查分器账号信息
    divingFishUsername = null;
    divingFishPassword = null;
    divingFishJwtToken = null;
    divingFishImportToken = null;
    divingFishUserId = null;
    divingFishAvatarUrl = null;
    lxnsApiToken = null;
    lxnsPlayerName = null;
    lxnsFriendCode = null;
    lxnsAvatarUrl = null;
    scoreSource = ScoreSource.divingFish;
    // 删除存储数据
    if (await SaveLoadUtils().deleteData('user_info')) {
      // 重新保存头像映射
      if (savedAvatarMap != null) {
        await SaveLoadUtils().saveData('user_info', {
          'avatarMap': savedAvatarMap,
        });
      }
      debugPrint("用户数据清除成功，头像映射已保留");
    } else {
      debugPrint("用户数据清除失败");
    }
  }

  /// 清空存储中的用户信息，但保留头像映射
  Future<void> clearStorage() async {
    final savedAvatarMap = avatarMap; // 保存头像映射
    userRating = null;
    userName = null;
    isLogin = null;
    localAvatarPath = null;
    // 清除新增字段
    totalPlayCount = null;
    currentPlayCount = null;
    lastLoginTime = null;
    lastLoginVersion = null;
    lastLoginArea = null;
    registerDate = null;
    registerVersion = null;
    banState = null;
    // 清除水鱼查分器账号信息
    divingFishUsername = null;
    divingFishPassword = null;
    divingFishJwtToken = null;
    divingFishImportToken = null;
    divingFishUserId = null;
    divingFishAvatarUrl = null;
    lxnsApiToken = null;
    lxnsPlayerName = null;
    lxnsFriendCode = null;
    lxnsAvatarUrl = null;
    scoreSource = ScoreSource.divingFish;

    if (await SaveLoadUtils().deleteData('user_info')) {
      // 重新保存头像映射
      if (savedAvatarMap != null) {
        await SaveLoadUtils().saveData('user_info', {
          'avatarMap': savedAvatarMap,
        });
      }
      debugPrint("用户数据清除成功，头像映射已保留");
    } else {
      debugPrint("用户数据清除失败");
    }
  }

  /// 保存水鱼查分器登录信息
  Future<void> saveDivingFishLoginInfo({
    required String username,
    required String password,
    required String jwtToken,
    required String userId,
    String? importToken,
    String? avatarUrl,
  }) async {
    divingFishUsername = username;
    divingFishPassword = password;
    divingFishJwtToken = jwtToken;
    divingFishUserId = userId;
    if (importToken != null) divingFishImportToken = importToken;
    if (avatarUrl != null) divingFishAvatarUrl = avatarUrl;
    await saveToStorage();
  }

  /// 更新水鱼查分器JWT Token
  Future<void> updateDivingFishJwtToken(String jwtToken) async {
    divingFishJwtToken = jwtToken;
    await saveToStorage();
  }

  /// 更新水鱼查分器Import Token
  Future<void> updateDivingFishImportToken(String importToken) async {
    divingFishImportToken = importToken;
    await saveToStorage();
  }

  /// 清除水鱼查分器登录信息
  Future<void> clearDivingFishInfo() async {
    divingFishUsername = null;
    divingFishPassword = null;
    divingFishJwtToken = null;
    divingFishImportToken = null;
    divingFishUserId = null;
    divingFishAvatarUrl = null;
    await saveToStorage();
  }

  /// 检查是否有水鱼查分器登录信息
  bool hasDivingFishCredentials() {
    return divingFishUsername != null &&
        divingFishPassword != null &&
        divingFishUsername!.isNotEmpty &&
        divingFishPassword!.isNotEmpty;
  }

  /// 检查是否有有效的水鱼查分器JWT Token
  bool hasDivingFishJwtToken() {
    return divingFishJwtToken != null && divingFishJwtToken!.isNotEmpty;
  }

  /// 检查是否有有效的水鱼查分器Import Token
  bool hasDivingFishImportToken() {
    return divingFishImportToken != null && divingFishImportToken!.isNotEmpty;
  }

  Future<void> updateScoreSource(ScoreSource source) async {
    scoreSource = source;
    await saveToStorage();
  }

  Future<void> saveLxnsAccount({
    required String apiToken,
    required String playerName,
    required String friendCode,
    String? avatarUrl,
  }) async {
    lxnsApiToken = apiToken;
    lxnsPlayerName = playerName;
    lxnsFriendCode = friendCode;
    lxnsAvatarUrl = avatarUrl;
    await saveToStorage();
  }

  Future<void> clearLxnsAccount() async {
    lxnsApiToken = null;
    lxnsPlayerName = null;
    lxnsFriendCode = null;
    lxnsAvatarUrl = null;
    await saveToStorage();
  }

  bool hasLxnsApiToken() {
    return lxnsApiToken != null && lxnsApiToken!.isNotEmpty;
  }
}
