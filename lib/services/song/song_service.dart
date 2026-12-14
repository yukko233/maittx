import 'dart:convert';
import 'package:maittx/models/song.dart';
import 'package:maittx/services/network/api_service.dart';
import 'package:maittx/services/storage/file_service.dart';
import 'package:maittx/services/song/song_parser_service.dart';
import 'package:maittx/services/song/version_helper.dart';
import 'package:maittx/services/song/category_helper.dart';
import 'package:flutter/foundation.dart';

// 歌曲类别列表，用于筛选选项的显示和排序
const List<String> simplifiedCategoryOrder = [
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

class SongService {
  // 依赖服务
  final ApiService _apiService = ApiService();
  final FileService _fileService = FileService();
  final SongParserService _parserService = SongParserService();

  Future<bool> _checkAliasSourceUpdate({
    required String sourceName,
    required Future<String> Function() fetch,
    required Future<String?> Function() load,
  }) async {
    try {
      final remote = await fetch();
      final local = await load();
      return local == null || remote != local;
    } catch (e) {
      debugPrint('检查$sourceName别名数据更新失败: $e');
      return false;
    }
  }

  Future<String?> _fetchAndCacheAliasSource({
    required String sourceName,
    required Future<String> Function() fetch,
    required Future<void> Function(String data) save,
  }) async {
    try {
      final data = await fetch();
      await save(data);
      return data;
    } catch (e) {
      debugPrint('$sourceName别名数据无法从网络下载: $e');
      return null;
    }
  }

  Future<String?> _loadOrFetchAliasSource({
    required String sourceName,
    required Future<String?> Function() load,
    required Future<String> Function() fetch,
    required Future<void> Function(String data) save,
  }) async {
    final cached = await load();
    if (cached != null) {
      return cached;
    }
    return _fetchAndCacheAliasSource(
      sourceName: sourceName,
      fetch: fetch,
      save: save,
    );
  }

  void _mergeAliasSources(
    List<Song> songs, {
    String? aliasData,
    String? lxnsAliasData,
    String? dxRatingAliasData,
  }) {
    if (aliasData != null) {
      _parserService.mergeAliasFromJsonString(songs, aliasData);
    }
    if (lxnsAliasData != null) {
      _parserService.mergeLxnsAliasFromJsonString(songs, lxnsAliasData);
    }
    if (dxRatingAliasData != null) {
      _parserService.mergeDxRatingAliasFromJsonString(songs, dxRatingAliasData);
    }
  }

  // 检查数据更新
  Future<bool> checkForUpdates() async {
    debugPrint('正在检查数据更新...');
    bool mainDataUpdate = false;
    bool aliasDataUpdate = false;
    bool fitDataUpdate = false;

    // 检查主歌曲数据更新
    try {
      final remoteJsonString = await _apiService.fetchMusicData();
      final localJsonString = await _fileService.loadSongData();

      if (localJsonString != null) {
        mainDataUpdate = remoteJsonString.length != localJsonString.length;
      } else {
        mainDataUpdate = true; // 本地文件不存在，视为有更新
      }
    } catch (e) {
      debugPrint('检查歌曲数据更新失败: $e');
    }

    // 三个别名源独立检查，任一有变化就触发数据更新。
    final aliasUpdates = await Future.wait([
      _checkAliasSourceUpdate(
        sourceName: '柚子',
        fetch: _apiService.fetchAliasData,
        load: _fileService.loadAliasData,
      ),
      _checkAliasSourceUpdate(
        sourceName: '落雪',
        fetch: _apiService.fetchLxnsAliasData,
        load: _fileService.loadLxnsAliasData,
      ),
      _checkAliasSourceUpdate(
        sourceName: 'DXRating',
        fetch: _apiService.fetchDxRatingAliasData,
        load: _fileService.loadDxRatingAliasData,
      ),
    ]);
    aliasDataUpdate = aliasUpdates.any((hasUpdate) => hasUpdate);

    // 检查拟合定数数据更新
    try {
      final remoteFitDataString = await _apiService.fetchFitData();
      final localFitDataString = await _fileService.loadFitData();

      if (localFitDataString != null) {
        fitDataUpdate = remoteFitDataString.length != localFitDataString.length;
      } else {
        fitDataUpdate = true; // 本地文件不存在，视为有更新
      }
    } catch (e) {
      debugPrint('检查拟合定数数据更新失败: $e');
    }

    return mainDataUpdate || aliasDataUpdate || fitDataUpdate;
  }

  // 下载并缓存数据
  Future<List<Song>> _downloadAndCacheData() async {
    debugPrint('正在从网络下载并缓存数据...');

    // 下载并缓存主歌曲数据
    final songsJsonString = await _apiService.fetchMusicData();
    await _fileService.saveSongData(songsJsonString);

    // 三个别名源相互独立，单个来源失败不会影响歌曲数据加载。
    final aliasSources = await Future.wait([
      _fetchAndCacheAliasSource(
        sourceName: '柚子',
        fetch: _apiService.fetchAliasData,
        save: _fileService.saveAliasData,
      ),
      _fetchAndCacheAliasSource(
        sourceName: '落雪',
        fetch: _apiService.fetchLxnsAliasData,
        save: _fileService.saveLxnsAliasData,
      ),
      _fetchAndCacheAliasSource(
        sourceName: 'DXRating',
        fetch: _apiService.fetchDxRatingAliasData,
        save: _fileService.saveDxRatingAliasData,
      ),
    ]);

    // 下载并缓存拟合定数数据
    final fitDataJsonString = await _apiService.fetchFitData();
    await _fileService.saveFitData(fitDataJsonString);

    // 解析歌曲数据
    final List<dynamic> songsJson = jsonDecode(songsJsonString);
    final List<Song> fetchedSongs =
        songsJson
            .map<Song>(
              (json) => _parserService.parseSongFromJson(
                json as Map<String, dynamic>,
              ),
            )
            .toList();

    // 按柚子、落雪、DXRating的顺序合并，保留先出现的别名写法。
    _mergeAliasSources(
      fetchedSongs,
      aliasData: aliasSources[0],
      lxnsAliasData: aliasSources[1],
      dxRatingAliasData: aliasSources[2],
    );

    // 应用拟合定数数据
    _parserService.applyFitDataToSongs(fetchedSongs, fitDataJsonString);

    // 对歌曲进行排序
    _parserService.sortSongs(fetchedSongs);

    // 匹配宴会场封面
    _matchUtageCover(fetchedSongs);

    debugPrint('数据下载、缓存及处理成功');
    return fetchedSongs;
  }

  // 加载歌曲数据
  Future<List<Song>> loadSongs() async {
    debugPrint('正在加载歌曲数据...');
    String? songsJsonString;
    String? aliasJsonString;
    String? lxnsAliasJsonString;
    String? dxRatingAliasJsonString;
    String? fitDataJsonString;
    List<Song> loadedSongs = [];

    // 尝试从缓存加载主歌曲数据
    songsJsonString = await _fileService.loadSongData();

    // 如果本地缓存没有歌曲数据，尝试从网络下载
    if (songsJsonString == null) {
      debugPrint('本地无歌曲数据缓存，尝试从网络下载...');
      return _downloadAndCacheData();
    } else {
      // 处理本地缓存的歌曲数据
      try {
        // 解析歌曲数据
        List<dynamic> songsJson = jsonDecode(songsJsonString);
        loadedSongs =
            songsJson
                .map<Song>(
                  (json) => _parserService.parseSongFromJson(
                    json as Map<String, dynamic>,
                  ),
                )
                .toList();

        // 三个别名源分别使用缓存，缺失时独立下载。
        final aliasSources = await Future.wait([
          _loadOrFetchAliasSource(
            sourceName: '柚子',
            load: _fileService.loadAliasData,
            fetch: _apiService.fetchAliasData,
            save: _fileService.saveAliasData,
          ),
          _loadOrFetchAliasSource(
            sourceName: '落雪',
            load: _fileService.loadLxnsAliasData,
            fetch: _apiService.fetchLxnsAliasData,
            save: _fileService.saveLxnsAliasData,
          ),
          _loadOrFetchAliasSource(
            sourceName: 'DXRating',
            load: _fileService.loadDxRatingAliasData,
            fetch: _apiService.fetchDxRatingAliasData,
            save: _fileService.saveDxRatingAliasData,
          ),
        ]);
        aliasJsonString = aliasSources[0];
        lxnsAliasJsonString = aliasSources[1];
        dxRatingAliasJsonString = aliasSources[2];
        _mergeAliasSources(
          loadedSongs,
          aliasData: aliasJsonString,
          lxnsAliasData: lxnsAliasJsonString,
          dxRatingAliasData: dxRatingAliasJsonString,
        );

        // 尝试从缓存加载拟合定数数据
        fitDataJsonString = await _fileService.loadFitData();

        // 如果本地有拟合定数数据，应用到歌曲中
        if (fitDataJsonString != null) {
          _parserService.applyFitDataToSongs(loadedSongs, fitDataJsonString);
        } else {
          // 如果本地没有拟合定数数据，尝试从网络下载
          try {
            fitDataJsonString = await _apiService.fetchFitData();
            await _fileService.saveFitData(fitDataJsonString);
            _parserService.applyFitDataToSongs(loadedSongs, fitDataJsonString);
          } catch (e) {
            debugPrint('拟合定数数据无法从网络下载: $e');
          }
        }

        // 对歌曲进行排序
        _parserService.sortSongs(loadedSongs);

        // 匹配宴会场封面
        _matchUtageCover(loadedSongs);

        debugPrint('本地歌曲数据处理成功');
        return loadedSongs;
      } catch (e) {
        debugPrint('处理本地歌曲数据失败: $e');
        return _downloadAndCacheData(); // 如果处理本地数据失败，尝试重新下载
      }
    }
  }

  // 下载并更新歌曲数据 (用于用户点击更新按钮时)
  Future<List<Song>> downloadAndUpdateSongs() async {
    debugPrint('正在下载并更新歌曲数据...');
    return await _downloadAndCacheData();
  }

  // 新增私有方法：匹配宴会场歌曲封面
  void _matchUtageCover(List<Song> songs) {
    // 筛选出常规曲和宴会场曲
    final standardSongs =
        songs.where((s) => int.parse(s.id) <= 100000).toList();
    final utageSongs = songs.where((s) => int.parse(s.id) > 100000).toList();

    // 创建一个常规曲的标题到歌曲对象的映射，方便快速查找
    final standardSongMap = {for (var song in standardSongs) song.title: song};

    // 遍历宴会场歌曲，尝试匹配封面
    for (var utageSong in utageSongs) {
      if (utageSong.title.length > 3) {
        // 去除前三个字符
        final trimmedTitle = utageSong.title.substring(3);

        // 在常规曲映射中查找匹配的标题
        final matchedSong = standardSongMap[trimmedTitle];
        if (matchedSong != null) {
          // 找到匹配，按常规曲ID + 版本规则生成封面URL
          utageSong.imageUrl = SongParserService.buildJacketUrl(
            matchedSong.id,
            matchedSong.gameVersion,
          );
          debugPrint(
            '为宴会场歌曲 "${utageSong.title}" 匹配到封面: ${utageSong.imageUrl}',
          );
        } else {
          // 匹配不到常规谱面，按照标转DX的方式处理宴会场自己的ID
          utageSong.imageUrl = SongParserService.buildJacketUrl(
            utageSong.id,
            utageSong.gameVersion,
          );
          debugPrint(
            '为宴会场歌曲 "${utageSong.title}" 按标转DX规则处理ID: ${utageSong.imageUrl}',
          );
        }
      }
    }
  }

  // 从加载的歌曲列表中提取唯一的游戏版本，并按权重排序
  List<String> extractAvailableVersions(List<Song> songs) {
    final Set<String> versions = {};
    for (var song in songs) {
      versions.add(song.gameVersion.isNotEmpty ? song.gameVersion : '未知版本');
    }
    final availableVersions = versions.toList();
    return VersionHelper.sortVersions(availableVersions);
  }

  // 从加载的歌曲列表中提取唯一的分类，并按预设顺序排序
  List<String> extractAvailableCategories(List<Song> songs) {
    final Set<String> simplifiedCategories = {};
    for (var song in songs) {
      simplifiedCategories.add(
        song.category.isNotEmpty ? song.category : '未知分类',
      );
    }
    final availableCategories = simplifiedCategories.toList();
    CategoryHelper.sortCategories(availableCategories);

    // 确保'任意类别'在第一个位置
    if (songs.isNotEmpty) {
      if (!availableCategories.contains('任意类别')) {
        availableCategories.insert(0, '任意类别');
      }
    } else {
      return ['任意类别']; // 如果没有歌曲，只显示'任意类别'
    }
    return availableCategories;
  }

  // 获取所有歌曲
  Future<List<Song>> getAllSongs() async {
    return await loadSongs();
  }

  // 根据ID获取特定歌曲
  Future<Song?> getSongById(String songId) async {
    final allSongs = await loadSongs();
    try {
      return allSongs.firstWhere((song) => song.id == songId);
    } on StateError {
      return null; // 如果找不到，返回null
    }
  }
}
