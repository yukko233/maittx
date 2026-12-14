// 文件服务类，处理本地文件的读写操作
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FileService {
  // 文件名常量
  static const String songDataFileName = 'song_data.json';
  static const String aliasFileName = 'aliases_data.json';
  static const String lxnsAliasFileName = 'aliases_lxns_data.json';
  static const String dxRatingAliasFileName = 'aliases_dxrating_data.json';
  static const String fitDataFileName = 'fit_data.json';

  String _webStorageKey(String fileName) => 'file_service.$fileName';

  Future<void> _saveWebData(String fileName, String data) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_webStorageKey(fileName), data);
  }

  Future<String?> _loadWebData(String fileName) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_webStorageKey(fileName));
  }

  Future<bool> _webDataExists(String fileName) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.containsKey(_webStorageKey(fileName));
  }

  // 获取应用文档目录的路径
  Future<String> get localPath async {
    final directory = await getApplicationDocumentsDirectory();
    return directory.path;
  }

  // 获取歌曲数据文件
  Future<File> get songDataFile async {
    final path = await localPath;
    return File('$path/$songDataFileName');
  }

  // 获取别名数据文件
  Future<File> get aliasFile async {
    final path = await localPath;
    return File('$path/$aliasFileName');
  }

  Future<File> get lxnsAliasFile async {
    final path = await localPath;
    return File('$path/$lxnsAliasFileName');
  }

  Future<File> get dxRatingAliasFile async {
    final path = await localPath;
    return File('$path/$dxRatingAliasFileName');
  }

  // 获取拟合定数数据文件
  Future<File> get fitDataFile async {
    final path = await localPath;
    return File('$path/$fitDataFileName');
  }

  // 保存歌曲数据到本地
  Future<void> saveSongData(String data) async {
    if (kIsWeb) return _saveWebData(songDataFileName, data);
    final file = await songDataFile;
    await file.writeAsString(data);
    debugPrint('歌曲数据保存成功');
  }

  // 保存别名数据到本地
  Future<void> saveAliasData(String data) async {
    if (kIsWeb) return _saveWebData(aliasFileName, data);
    final file = await aliasFile;
    await file.writeAsString(data);
    debugPrint('别名数据保存成功');
  }

  Future<void> saveLxnsAliasData(String data) async {
    if (kIsWeb) return _saveWebData(lxnsAliasFileName, data);
    final file = await lxnsAliasFile;
    await file.writeAsString(data);
    debugPrint('落雪别名数据保存成功');
  }

  Future<void> saveDxRatingAliasData(String data) async {
    if (kIsWeb) return _saveWebData(dxRatingAliasFileName, data);
    final file = await dxRatingAliasFile;
    await file.writeAsString(data);
    debugPrint('DXRating 别名数据保存成功');
  }

  // 保存拟合定数数据到本地
  Future<void> saveFitData(String data) async {
    if (kIsWeb) return _saveWebData(fitDataFileName, data);
    final file = await fitDataFile;
    await file.writeAsString(data);
    debugPrint('拟合定数数据保存成功');
  }

  // 从本地读取歌曲数据
  Future<String?> loadSongData() async {
    if (kIsWeb) return _loadWebData(songDataFileName);
    try {
      final file = await songDataFile;
      if (await file.exists()) {
        return await file.readAsString();
      }
      return null;
    } catch (e) {
      debugPrint('读取歌曲数据失败: $e');
      return null;
    }
  }

  // 从本地读取别名数据
  Future<String?> loadAliasData() async {
    if (kIsWeb) return _loadWebData(aliasFileName);
    try {
      final file = await aliasFile;
      if (await file.exists()) {
        return await file.readAsString();
      }
      return null;
    } catch (e) {
      debugPrint('读取别名数据失败: $e');
      return null;
    }
  }

  Future<String?> loadLxnsAliasData() async {
    if (kIsWeb) return _loadWebData(lxnsAliasFileName);
    try {
      final file = await lxnsAliasFile;
      if (await file.exists()) {
        return await file.readAsString();
      }
      return null;
    } catch (e) {
      debugPrint('读取落雪别名数据失败: $e');
      return null;
    }
  }

  Future<String?> loadDxRatingAliasData() async {
    if (kIsWeb) return _loadWebData(dxRatingAliasFileName);
    try {
      final file = await dxRatingAliasFile;
      if (await file.exists()) {
        return await file.readAsString();
      }
      return null;
    } catch (e) {
      debugPrint('读取 DXRating 别名数据失败: $e');
      return null;
    }
  }

  // 从本地读取拟合定数数据
  Future<String?> loadFitData() async {
    if (kIsWeb) return _loadWebData(fitDataFileName);
    try {
      final file = await fitDataFile;
      if (await file.exists()) {
        return await file.readAsString();
      }
      return null;
    } catch (e) {
      debugPrint('读取拟合定数数据失败: $e');
      return null;
    }
  }

  // 检查歌曲数据文件是否存在
  Future<bool> songDataExists() async {
    if (kIsWeb) return _webDataExists(songDataFileName);
    final file = await songDataFile;
    return await file.exists();
  }

  // 检查别名数据文件是否存在
  Future<bool> aliasDataExists() async {
    if (kIsWeb) return _webDataExists(aliasFileName);
    final file = await aliasFile;
    return await file.exists();
  }

  Future<bool> lxnsAliasDataExists() async {
    if (kIsWeb) return _webDataExists(lxnsAliasFileName);
    final file = await lxnsAliasFile;
    return await file.exists();
  }

  Future<bool> dxRatingAliasDataExists() async {
    if (kIsWeb) return _webDataExists(dxRatingAliasFileName);
    final file = await dxRatingAliasFile;
    return await file.exists();
  }

  // 检查拟合定数数据文件是否存在
  Future<bool> fitDataExists() async {
    if (kIsWeb) return _webDataExists(fitDataFileName);
    final file = await fitDataFile;
    return await file.exists();
  }
}
