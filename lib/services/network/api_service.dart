// API服务类，处理网络请求和数据获取
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';

class ApiService {
  // API URLs
  static const String musicDataApiUrl =
      'https://www.diving-fish.com/api/maimaidxprober/music_data';
  static const String aliasApiUrl =
      'https://www.yuzuchan.moe/api/maimaidx/maimaidxalias';
  static const String lxnsAliasApiUrl =
      'https://maimai.lxns.net/api/v0/maimai/alias/list';
  static const String dxRatingAliasApiUrl =
      'https://miruku.dxrating.net/api/v1/aliases';
  static const String fitDataApiUrl =
      'https://www.diving-fish.com/api/maimaidxprober/chart_stats';

  // 获取歌曲数据
  Future<String> fetchMusicData() async {
    debugPrint('正在从API获取歌曲数据...');
    final response = await http.get(Uri.parse(musicDataApiUrl));
    if (response.statusCode != 200) {
      throw Exception('获取歌曲数据失败: HTTP状态码 ${response.statusCode}');
    }
    return response.body;
  }

  // 获取别名数据
  Future<String> fetchAliasData() async {
    debugPrint('正在从API获取别名数据...');
    final response = await http.get(Uri.parse(aliasApiUrl));
    if (response.statusCode != 200) {
      throw Exception('获取别名数据失败: HTTP状态码 ${response.statusCode}');
    }
    return response.body;
  }

  Future<String> fetchLxnsAliasData() async {
    debugPrint('正在从落雪获取别名数据...');
    final response = await http.get(Uri.parse(lxnsAliasApiUrl));
    if (response.statusCode != 200) {
      throw Exception('获取落雪别名数据失败: HTTP状态码 ${response.statusCode}');
    }
    return response.body;
  }

  Future<String> fetchDxRatingAliasData() async {
    debugPrint('正在从 DXRating 获取别名数据...');
    final response = await http.get(Uri.parse(dxRatingAliasApiUrl));
    if (response.statusCode != 200) {
      throw Exception('获取 DXRating 别名数据失败: HTTP状态码 ${response.statusCode}');
    }
    return response.body;
  }

  // 获取拟合定数数据
  Future<String> fetchFitData() async {
    debugPrint('正在从API获取拟合定数数据...');
    final response = await http.get(Uri.parse(fitDataApiUrl));
    if (response.statusCode != 200) {
      throw Exception('获取拟合定数数据失败: HTTP状态码 ${response.statusCode}');
    }

    // 验证返回的数据是有效的JSON
    final String responseBody = response.body;
    final dynamic jsonData = jsonDecode(responseBody);

    if (jsonData is! Map<String, dynamic>) {
      throw Exception('API返回的数据格式不是预期的JSON对象');
    }

    if (!jsonData.containsKey('charts')) {
      throw Exception('API返回的数据中没有找到"charts"字段');
    }

    return responseBody;
  }
}
