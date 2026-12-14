import 'package:shared_preferences/shared_preferences.dart';

class FavoriteService {
  static const String _favoritesKey = 'favorites';

  // 获取收藏列表
  Future<List<String>> getFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(_favoritesKey) ?? [];
  }

  // 添加歌曲到收藏
  Future<bool> addFavorite(String songId) async {
    final prefs = await SharedPreferences.getInstance();
    final favorites = prefs.getStringList(_favoritesKey) ?? [];

    if (!favorites.contains(songId)) {
      favorites.add(songId);
      return await prefs.setStringList(_favoritesKey, favorites);
    }
    return true;
  }

  // 从收藏中移除歌曲
  Future<bool> removeFavorite(String songId) async {
    final prefs = await SharedPreferences.getInstance();
    final favorites = prefs.getStringList(_favoritesKey) ?? [];

    if (favorites.contains(songId)) {
      favorites.remove(songId);
      return await prefs.setStringList(_favoritesKey, favorites);
    }
    return true;
  }

  // 切换歌曲收藏状态
  Future<bool> toggleFavorite(String songId) async {
    final prefs = await SharedPreferences.getInstance();
    final favorites = prefs.getStringList(_favoritesKey) ?? [];

    if (favorites.contains(songId)) {
      favorites.remove(songId);
    } else {
      favorites.add(songId);
    }

    return await prefs.setStringList(_favoritesKey, favorites);
  }

  // 检查歌曲是否已收藏
  Future<bool> isFavorite(String songId) async {
    final prefs = await SharedPreferences.getInstance();
    final favorites = prefs.getStringList(_favoritesKey) ?? [];
    return favorites.contains(songId);
  }

  // 批量更新多首歌曲的收藏状态
  Future<void> updateSongsFavoriteStatus(List<dynamic> songs) async {
    final favorites = await getFavorites();

    for (var song in songs) {
      song.isFavorite = favorites.contains(song.id);
    }
  }
}
