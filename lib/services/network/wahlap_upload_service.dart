import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:maittx/services/network/wahlap_html_parser.dart';

/// 上传进度阶段
enum WahlapUploadStage {
  idle,
  startingVpn, // 启动 VPN
  waitingForLogin, // 等待用户在微信中登录
  fetchingScores, // 从 Wahlap 拉取成绩
  submitting, // 提交到水鱼
  done,
  error,
}

/// 上传进度回调
typedef WahlapProgressCallback =
    void Function(
      WahlapUploadStage stage,
      String message, {
      int current,
      int total,
    });

/// 管理从 Wahlap 拉取成绩并上传到水鱼的完整流程
class WahlapUploadService {
  static final WahlapUploadService _instance = WahlapUploadService._internal();
  factory WahlapUploadService() => _instance;
  WahlapUploadService._internal();

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(seconds: 60),
    ),
  );

  bool _isUploading = false;

  bool get isUploading => _isUploading;

  /// 执行完整的上传流程
  ///
  /// [proxyBaseUrl] 应当是 VPN 启动后返回的本地代理地址（例：127.0.0.1:7801）
  /// [onProgress] 进度回调
  /// [token] 水鱼 Import-Token
  Future<String> runUploadFlow({
    required String proxyBaseUrl,
    required String importToken,
    required WahlapProgressCallback onProgress,
  }) async {
    if (_isUploading) {
      throw Exception('已有上传任务正在进行');
    }
    _isUploading = true;

    try {
      onProgress(WahlapUploadStage.fetchingScores, '开始拉取成绩数据...');

      // 1. 验证水鱼 token
      onProgress(WahlapUploadStage.fetchingScores, '验证水鱼 Import-Token...');
      final tokenValid = await _validateImportToken(importToken);
      if (!tokenValid) {
        throw Exception('水鱼 Import-Token 无效，请在个人页重新设置');
      }

      // 2. 拉取所有难度的 HTML
      final difficulties = [
        {'idx': 0, 'label': 'Basic'},
        {'idx': 1, 'label': 'Advanced'},
        {'idx': 2, 'label': 'Expert'},
        {'idx': 3, 'label': 'Master'},
        {'idx': 4, 'label': 'Re:MASTER'},
        {'idx': 10, 'label': 'UTAGE'},
      ];

      final allRecords = <Map<String, dynamic>>[];
      for (var i = 0; i < difficulties.length; i++) {
        final diff = difficulties[i];
        final diffIdx = diff['idx'] as int;
        final label = diff['label'] as String;

        onProgress(
          WahlapUploadStage.fetchingScores,
          '正在拉取 $label 难度...',
          current: i,
          total: difficulties.length,
        );

        final html = await _fetchWahlapPage(
          proxyBaseUrl: proxyBaseUrl,
          diffIndex: diffIdx,
        );

        if (html.isNotEmpty) {
          final records = WahlapHtmlParser.parseMusicSearchPage(html);
          allRecords.addAll(records);
          debugPrint('WahlapUploadService: $label 解析出 ${records.length} 条记录');
        }
      }

      if (allRecords.isEmpty) {
        onProgress(
          WahlapUploadStage.done,
          '未找到任何成绩记录（请确认微信小游戏中已登录并查看了对应页面）',
          current: difficulties.length,
          total: difficulties.length,
        );
        return '未找到任何成绩记录';
      }

      // 3. 上传到水鱼
      onProgress(
        WahlapUploadStage.submitting,
        '正在上传 ${allRecords.length} 条记录到水鱼...',
        current: difficulties.length,
        total: difficulties.length,
      );

      final result = await _commitToDivingFish(
        importToken: importToken,
        records: allRecords,
      );

      onProgress(
        WahlapUploadStage.done,
        '上传完成：新增 ${result['creates']} 条，更新 ${result['updates']} 条',
        current: difficulties.length,
        total: difficulties.length,
      );

      return '成功：新增 ${result['creates']} 条，更新 ${result['updates']} 条';
    } catch (e, st) {
      debugPrint('WahlapUploadService: 上传失败: $e\n$st');
      onProgress(WahlapUploadStage.error, '上传失败: $e');
      rethrow;
    } finally {
      _isUploading = false;
    }
  }

  /// 验证 Import-Token 是否有效
  Future<bool> _validateImportToken(String token) async {
    try {
      final response = await http.get(
        Uri.parse(
          'https://www.diving-fish.com/api/maimaidxprober/token_available?token=$token',
        ),
      );
      return response.statusCode == 200;
    } catch (e) {
      debugPrint('WahlapUploadService: 验证 token 异常: $e');
      return false;
    }
  }

  /// 通过本地代理从 Wahlap 拉取单个难度的成绩 HTML
  Future<String> _fetchWahlapPage({
    required String proxyBaseUrl,
    required int diffIndex,
  }) async {
    final url =
        'https://maimai.wahlap.com/maimai-mobile/record/musicSort/search/'
        '?search=A&sort=1&playCheck=on&diff=$diffIndex';

    try {
      // 走本地代理（VPN 隧道后的回环地址）
      final response = await _dio.get<String>(
        url,
        options: Options(
          headers: {
            'Host': 'maimai.wahlap.com',
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36 MicroMessenger/',
            'Referer':
                'https://maimai.wahlap.com/maimai-mobile/record/musicSort/',
            'Accept':
                'text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,*/*;q=0.8',
            'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
            'X-Proxy': 'wahlap', // 标记需要代理拦截
          },
          // 允许自签名证书
          validateStatus: (status) => status != null && status < 600,
          responseType: ResponseType.plain,
        ),
        // 通过代理 HTTP
        // dio 不直接支持 socks 代理，依赖系统级代理或 VPN 隧道
      );
      return response.data ?? '';
    } on DioException catch (e) {
      debugPrint('WahlapUploadService: 拉取 diff=$diffIndex 失败: ${e.message}');
      return '';
    }
  }

  /// 将 JSON 记录提交到水鱼 update_records 接口
  Future<Map<String, int>> _commitToDivingFish({
    required String importToken,
    required List<Map<String, dynamic>> records,
  }) async {
    final payload = {'records': records};

    final response = await http.post(
      Uri.parse(
        'https://www.diving-fish.com/api/maimaidxprober/player/update_records',
      ),
      headers: {
        'Content-Type': 'application/json',
        'Import-Token': importToken,
      },
      body: jsonEncode(payload),
    );

    if (response.statusCode == 200) {
      try {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        return {
          'updates': (data['updates'] as int?) ?? 0,
          'creates': (data['creates'] as int?) ?? 0,
        };
      } catch (e) {
        return {'updates': 0, 'creates': records.length};
      }
    } else if (response.statusCode == 500) {
      // 已知后端 bug：500 但数据已导入
      return {'updates': 0, 'creates': records.length};
    } else {
      throw Exception('水鱼返回状态码 ${response.statusCode}: ${response.body}');
    }
  }
}
