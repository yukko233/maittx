import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 代理进度事件的基类
sealed class ProxyProgressEvent {}

class ProxyProgressStart extends ProxyProgressEvent {
  final String message;
  ProxyProgressStart({required this.message});
}

class ProxyProgressStep extends ProxyProgressEvent {
  final int difficulty;
  final int total;
  final String message;
  ProxyProgressStep({
    required this.difficulty,
    required this.total,
    required this.message,
  });
}

class ProxyProgressData extends ProxyProgressEvent {
  final String html;
  final int difficulty;
  ProxyProgressData({required this.html, required this.difficulty});
}

class ProxyProgressDone extends ProxyProgressEvent {
  final String message;
  ProxyProgressDone({required this.message});
}

class ProxyProgressError extends ProxyProgressEvent {
  final String message;
  ProxyProgressError({required this.message});
}

/// 代理服务，封装与原生平台的 MethodChannel 和 EventChannel 通信
/// 使用内置 VPN + 本地 MITM 代理方案
class ProxyService {
  static final ProxyService _instance = ProxyService._internal();
  factory ProxyService() => _instance;
  ProxyService._internal();

  static const MethodChannel _methodChannel = MethodChannel(
    'yunanexus.maittx/proxy',
  );
  static const EventChannel _eventChannel = EventChannel(
    'yunanexus.maittx/proxy_events',
  );

  /// 内置 VPN + 本地 MITM 代理目前仅在 Android 端提供原生实现。
  static bool get isSupported => !kIsWeb && Platform.isAndroid;

  Stream<ProxyProgressEvent>? _progressStream;

  /// 启动本地 MITM 代理
  Future<bool> startProxy() async {
    if (!isSupported) return false;
    try {
      final result = await _methodChannel.invokeMethod<bool>('startProxy');
      return result ?? false;
    } on PlatformException catch (e) {
      debugPrint('ProxyService: startProxy 失败: ${e.code} - ${e.message}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 停止本地 MITM 代理
  Future<void> stopProxy() async {
    if (!isSupported) return;
    try {
      await _methodChannel.invokeMethod<void>('stopProxy');
    } on PlatformException catch (e) {
      debugPrint('ProxyService: stopProxy 失败: ${e.code} - ${e.message}');
    } on MissingPluginException {
      return;
    }
  }

  /// 检查本地代理是否正在运行
  Future<bool> isProxyRunning() async {
    if (!isSupported) return false;
    try {
      final result = await _methodChannel.invokeMethod<bool>('isProxyRunning');
      return result ?? false;
    } on PlatformException catch (e) {
      debugPrint('ProxyService: isProxyRunning 失败: ${e.code} - ${e.message}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 请求 VPN 权限
  /// 返回 true 表示已授权（之前已授权或用户刚授权）
  /// 返回 false 表示用户拒绝
  Future<bool> requestVpnPermission() async {
    if (!isSupported) return false;
    try {
      final result = await _methodChannel.invokeMethod<bool>(
        'requestVpnPermission',
      );
      return result ?? false;
    } on PlatformException catch (e) {
      debugPrint(
        'ProxyService: requestVpnPermission 失败: ${e.code} - ${e.message}',
      );
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 启动内置 VPN
  Future<bool> startVpn() async {
    if (!isSupported) return false;
    try {
      final result = await _methodChannel.invokeMethod<bool>('startVpn');
      return result ?? false;
    } on PlatformException catch (e) {
      debugPrint('ProxyService: startVpn 失败: ${e.code} - ${e.message}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 停止内置 VPN
  Future<bool> stopVpn() async {
    if (!isSupported) return false;
    try {
      final result = await _methodChannel.invokeMethod<bool>('stopVpn');
      return result ?? false;
    } on PlatformException catch (e) {
      debugPrint('ProxyService: stopVpn 失败: ${e.code} - ${e.message}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 检查内置 VPN 是否运行中
  Future<bool> isVpnRunning() async {
    if (!isSupported) return false;
    try {
      final result = await _methodChannel.invokeMethod<bool>('isVpnRunning');
      return result ?? false;
    } on PlatformException catch (e) {
      debugPrint('ProxyService: isVpnRunning 失败: ${e.code} - ${e.message}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 检查 CA 证书是否已安装到系统信任存储
  Future<bool> isCaInstalled() async {
    if (!isSupported) return false;
    try {
      final result = await _methodChannel.invokeMethod<bool>('isCaInstalled');
      return result ?? false;
    } on PlatformException catch (e) {
      debugPrint('ProxyService: isCaInstalled 失败: ${e.code} - ${e.message}');
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  /// 将 CA 证书保存到 Downloads 文件夹
  /// 返回保存的文件路径，失败返回 null
  Future<String?> saveCaCertToDownloads() async {
    if (!isSupported) return null;
    try {
      final result = await _methodChannel.invokeMethod<String>(
        'saveCaCertToDownloads',
      );
      return result;
    } on PlatformException catch (e) {
      debugPrint(
        'ProxyService: saveCaCertToDownloads 失败: ${e.code} - ${e.message}',
      );
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  /// 通知 WebView 上传完成
  Future<void> notifyUploadComplete() async {
    if (!isSupported) return;
    try {
      await _methodChannel.invokeMethod<void>('notifyUploadComplete');
    } on PlatformException catch (e) {
      debugPrint(
        'ProxyService: notifyUploadComplete 失败: ${e.code} - ${e.message}',
      );
    } on MissingPluginException {
      return;
    }
  }

  /// 通知 WebView 上传失败
  Future<void> notifyUploadError(String message) async {
    if (!isSupported) return;
    try {
      await _methodChannel.invokeMethod<void>('notifyUploadError', {
        'message': message,
      });
    } on PlatformException catch (e) {
      debugPrint(
        'ProxyService: notifyUploadError 失败: ${e.code} - ${e.message}',
      );
    } on MissingPluginException {
      return;
    }
  }

  /// 更新 VPN 前台服务通知文本（用于后台保活）
  Future<void> updateVpnNotification(String text) async {
    if (!isSupported) return;
    try {
      await _methodChannel.invokeMethod<void>('updateVpnNotification', {
        'text': text,
      });
    } on PlatformException catch (e) {
      debugPrint(
        'ProxyService: updateVpnNotification 失败: ${e.code} - ${e.message}',
      );
    } on MissingPluginException {
      return;
    }
  }

  /// 监听代理进度事件流
  Stream<ProxyProgressEvent> get progressStream {
    if (!isSupported) return const Stream<ProxyProgressEvent>.empty();
    _progressStream ??= _eventChannel
        .receiveBroadcastStream()
        .map((event) {
          final Map<dynamic, dynamic> data = event as Map<dynamic, dynamic>;
          final type = data['type'] as String? ?? '';
          switch (type) {
            case 'start':
              return ProxyProgressStart(
                message: data['message'] as String? ?? '开始导入',
              );
            case 'step':
              return ProxyProgressStep(
                difficulty: data['difficulty'] as int? ?? 0,
                total: data['total'] as int? ?? 5,
                message: data['message'] as String? ?? '',
              );
            case 'data':
              return ProxyProgressData(
                html: data['html'] as String? ?? '',
                difficulty: data['difficulty'] as int? ?? 0,
              );
            case 'done':
              return ProxyProgressDone(
                message: data['message'] as String? ?? '导入完成',
              );
            case 'error':
              return ProxyProgressError(
                message: data['message'] as String? ?? '未知错误',
              );
            default:
              return ProxyProgressError(message: '未知事件类型: $type');
          }
        })
        .handleError((error) {
          debugPrint('ProxyService: progressStream 错误: $error');
        });
    return _progressStream!;
  }
}

/// 代理异常
class ProxyException implements Exception {
  final String message;
  ProxyException(this.message);
  @override
  String toString() => message;
}
