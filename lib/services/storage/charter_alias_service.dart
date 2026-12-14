import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CharterAliasService {
  static const String _fileName = 'charter_aliases.json';
  static const String _webStorageKey = 'charter_aliases';
  Map<String, List<String>>? _aliases;

  // Singleton
  static final CharterAliasService _instance = CharterAliasService._internal();
  factory CharterAliasService() => _instance;
  CharterAliasService._internal();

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
          _aliases = jsonMap.map(
            (key, value) => MapEntry(key, List<String>.from(value)),
          );
          return _aliases!;
        }
      }
    } catch (e) {
      debugPrint('Failed to load charter aliases: $e');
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

  Future<List<String>> getAliasesForCharter(String charterName) async {
    final all = await _loadAliases();
    return all[charterName] ?? [];
  }

  Future<void> addAliasForCharter(String charterName, String alias) async {
    final all = await _loadAliases();
    final list = all[charterName] ?? [];
    final lowerAlias = alias.toLowerCase();
    if (!list.any((a) => a.toLowerCase() == lowerAlias)) {
      list.add(alias);
      all[charterName] = list;
      await _saveAliases();
    }
  }

  Future<void> removeAliasForCharter(String charterName, String alias) async {
    final all = await _loadAliases();
    final list = all[charterName] ?? [];
    final lowerAlias = alias.toLowerCase();
    list.removeWhere((a) => a.toLowerCase() == lowerAlias);
    if (list.isEmpty) {
      all.remove(charterName);
    } else {
      all[charterName] = list;
    }
    await _saveAliases();
  }

  Future<Map<String, List<String>>> getAllCharterAliases() async {
    return await _loadAliases();
  }
}
