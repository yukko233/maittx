import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CustomAliasService {
  static const String _fileName = 'custom_aliases.json';
  static const String _webStorageKey = 'custom_aliases';
  Map<String, List<String>>? _aliases;

  // Singleton pattern
  static final CustomAliasService _instance = CustomAliasService._internal();
  factory CustomAliasService() => _instance;
  CustomAliasService._internal();

  Future<File> get _localFile async {
    final directory = await getApplicationDocumentsDirectory();
    final path = directory.path;
    return File('$path/$_fileName');
  }

  Future<Map<String, List<String>>> _loadAliases() async {
    if (_aliases != null) return _aliases!;

    if (kIsWeb) {
      final jsonString = (await SharedPreferences.getInstance()).getString(
        _webStorageKey,
      );
      if (jsonString != null && jsonString.isNotEmpty) {
        final Map<String, dynamic> jsonMap = jsonDecode(jsonString);
        _aliases = jsonMap.map(
          (key, value) => MapEntry(key, List<String>.from(value)),
        );
      }
      _aliases ??= {};
      return _aliases!;
    }

    try {
      final file = await _localFile;
      if (await file.exists()) {
        final jsonString = await file.readAsString();
        if (jsonString.isNotEmpty) {
          final Map<String, dynamic> jsonMap = jsonDecode(jsonString);
          _aliases = jsonMap.map((key, value) {
            return MapEntry(key, List<String>.from(value));
          });
          return _aliases!;
        }
      }
    } catch (e) {
      debugPrint('Failed to load custom aliases: $e');
    }
    _aliases = {};
    return _aliases!;
  }

  Future<void> _saveAliases() async {
    if (_aliases == null) return;
    final jsonString = jsonEncode(_aliases);
    if (kIsWeb) {
      await (await SharedPreferences.getInstance()).setString(
        _webStorageKey,
        jsonString,
      );
      return;
    }
    final file = await _localFile;
    await file.writeAsString(jsonString);
  }

  Future<List<String>> getCustomAliases(String songId) async {
    final allAliases = await _loadAliases();
    return allAliases[songId] ?? [];
  }

  Future<void> addCustomAlias(String songId, String alias) async {
    final allAliases = await _loadAliases();
    final songAliases = allAliases[songId] ?? [];

    if (!songAliases
        .map((a) => a.toLowerCase())
        .contains(alias.toLowerCase())) {
      songAliases.add(alias);
      allAliases[songId] = songAliases;
      await _saveAliases();
    }
  }

  Future<void> removeCustomAlias(String songId, String alias) async {
    final allAliases = await _loadAliases();
    final songAliases = allAliases[songId] ?? [];

    final lowerCaseAlias = alias.toLowerCase();
    songAliases.removeWhere((a) => a.toLowerCase() == lowerCaseAlias);

    if (songAliases.isEmpty) {
      allAliases.remove(songId);
    } else {
      allAliases[songId] = songAliases;
    }
    await _saveAliases();
  }

  // 获取所有自定义别名
  Future<Map<String, List<String>>> getAllCustomAliases() async {
    return await _loadAliases();
  }
}
