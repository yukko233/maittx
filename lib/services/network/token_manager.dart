import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:maittx/models/user_info.dart';
import 'package:flutter/foundation.dart';

/// JWT Token自动管理服务
class TokenManager {
  static final TokenManager _instance = TokenManager._internal();
  factory TokenManager() => _instance;
  TokenManager._internal();

  /// 检查并自动刷新JWT Token
  Future<bool> checkAndRefreshToken() async {
    try {
      final userInfo = UserInfo();
      await userInfo.loadFromStorage();

      // 如果没有JWT Token，无需检查
      if (!userInfo.hasDivingFishJwtToken()) {
        debugPrint('TokenManager: 无JWT Token，跳过检查');
        return false;
      }

      // 尝试使用当前Token获取用户信息来验证Token有效性
      debugPrint('TokenManager: 检查JWT Token有效性...');
      final response = await http.get(
        Uri.parse(
          'https://www.diving-fish.com/api/maimaidxprober/player/profile',
        ),
        headers: {
          'Cookie': 'jwt_token=${userInfo.divingFishJwtToken}',
          'Content-Type': 'application/json',
        },
      );

      debugPrint('TokenManager: Token验证响应状态码: ${response.statusCode}');

      if (response.statusCode == 200) {
        debugPrint('TokenManager: JWT Token有效');
        // Token有效，更新Import-Token（如果有的话）
        await _updateImportTokenFromProfile(response.body);
        return true;
      } else if (response.statusCode == 401 || response.statusCode == 403) {
        debugPrint('TokenManager: JWT Token已过期，尝试自动刷新...');
        // Token已过期，尝试使用保存的用户名密码自动刷新
        return await _refreshTokenWithCredentials();
      } else {
        debugPrint('TokenManager: Token验证失败，状态码: ${response.statusCode}');
        return false;
      }
    } catch (e) {
      debugPrint('TokenManager: Token检查异常: $e');
      return false;
    }
  }

  /// 使用保存的用户名密码自动刷新Token
  Future<bool> _refreshTokenWithCredentials() async {
    try {
      final userInfo = UserInfo();
      await userInfo.loadFromStorage();

      if (!userInfo.hasDivingFishCredentials()) {
        debugPrint('TokenManager: 无保存的登录凭证，无法自动刷新');
        await _clearTokens();
        return false;
      }

      debugPrint('TokenManager: 使用保存的凭证自动刷新Token...');
      final response = await http.post(
        Uri.parse('https://www.diving-fish.com/api/maimaidxprober/login'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'username': userInfo.divingFishUsername,
          'password': userInfo.divingFishPassword,
        }),
      );

      debugPrint('TokenManager: 自动刷新响应状态码: ${response.statusCode}');

      if (response.statusCode == 200) {
        // 登录成功，提取新的JWT Token
        String? newToken;
        final setCookieHeader = response.headers['set-cookie'];
        if (setCookieHeader != null) {
          final tokenMatch = RegExp(
            r'jwt_token=([^;]+)',
          ).firstMatch(setCookieHeader);
          if (tokenMatch != null) {
            newToken = tokenMatch.group(1);
          }
        }

        if (newToken != null && newToken.isNotEmpty) {
          // 保存新的JWT Token
          await userInfo.updateDivingFishJwtToken(newToken);
          debugPrint('TokenManager: Token自动刷新成功');

          // 使用新Token获取用户信息并更新Import-Token
          await _fetchUserInfoWithNewToken(newToken);
          return true;
        } else {
          debugPrint('TokenManager: 自动刷新成功但未获取到新Token');
          return false;
        }
      } else {
        debugPrint('TokenManager: 自动刷新失败，状态码: ${response.statusCode}');
        // 登录凭证可能已失效，清理所有数据
        await _clearTokens();
        return false;
      }
    } catch (e) {
      debugPrint('TokenManager: 自动刷新异常: $e');
      await _clearTokens();
      return false;
    }
  }

  /// 使用新Token获取用户信息并更新Import-Token
  Future<void> _fetchUserInfoWithNewToken(String newToken) async {
    try {
      debugPrint('TokenManager: 使用新Token获取用户信息...');
      final response = await http.get(
        Uri.parse(
          'https://www.diving-fish.com/api/maimaidxprober/player/profile',
        ),
        headers: {
          'Cookie': 'jwt_token=$newToken',
          'Content-Type': 'application/json',
        },
      );

      if (response.statusCode == 200) {
        await _updateImportTokenFromProfile(response.body);
        debugPrint('TokenManager: 用户信息更新完成');
      } else {
        debugPrint('TokenManager: 获取用户信息失败，状态码: ${response.statusCode}');
      }
    } catch (e) {
      debugPrint('TokenManager: 获取用户信息异常: $e');
    }
  }

  /// 从用户资料响应中更新Import-Token
  Future<void> _updateImportTokenFromProfile(String responseBody) async {
    try {
      final userData = jsonDecode(responseBody);
      final userInfo = UserInfo();
      await userInfo.loadFromStorage();

      // 如果用户资料中有Import-Token，更新本地存储
      if (userData['import_token'] != null &&
          userData['import_token'].toString().isNotEmpty) {
        await userInfo.updateDivingFishImportToken(
          userData['import_token'].toString(),
        );
        debugPrint('TokenManager: Import-Token已更新');
      }
    } catch (e) {
      debugPrint('TokenManager: 更新Import-Token失败: $e');
    }
  }

  /// 清理所有Token
  Future<void> _clearTokens() async {
    try {
      final userInfo = UserInfo();
      await userInfo.clearDivingFishInfo();
      debugPrint('TokenManager: 已清理过期Token');
    } catch (e) {
      debugPrint('TokenManager: 清理Token失败: $e');
    }
  }

  /// 手动Token检查（供其他组件调用）
  Future<bool> manualTokenCheck() async {
    return await checkAndRefreshToken();
  }
}
