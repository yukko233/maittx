// ignore_for_file: depend_on_referenced_packages
// 说明：本测试通过 mock 底层平台接口来模拟“系统密钥（Android Keystore）
// 环境发生变化”后 flutter_secure_storage 的真实行为（旧条目无法解密、
// 读取抛 PlatformException），因此需要引用这两个平台接口包
// （均为应用的传递依赖）。

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:maittx/services/storage/save_load_service.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 模拟 Android Keystore 行为的安全存储平台 mock。
///
/// 真实插件在 Keystore 环境变化（刷机/换机迁移/恢复备份/系统 OTA 等）后：
/// 旧的存储条目无法用新环境下的密钥解密，读取会抛出 PlatformException；
/// 新写入的条目以当前密钥环境加密，可以正常读取。
class _MockSecureStorage extends FlutterSecureStoragePlatform {
  final Map<String, String> _data = {};

  /// 密钥环境变化前写入的条目（已无法解密）。
  final Set<String> _corruptedKeys = {};

  /// 模拟 Keystore 完全不可用（读写全部失败）。
  bool totallyBroken = false;

  /// 模拟系统密钥环境变化：已有条目全部无法再解密。
  void breakKeyEnvironment() {
    _corruptedKeys.addAll(_data.keys);
  }

  @override
  Future<bool> containsKey({
    required String key,
    required Map<String, String> options,
  }) async => _data.containsKey(key);

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) async {
    _data.remove(key);
    _corruptedKeys.remove(key);
  }

  @override
  Future<void> deleteAll({required Map<String, String> options}) async {
    if (totallyBroken) {
      // 与真实插件 FlutterSecureStoragePlugin.handleException 的错误格式一致
      throw PlatformException(
        code: 'Exception encountered',
        message: 'deleteAll',
        details: 'java.security.KeyStoreException: ...',
      );
    }
    _data.clear();
    _corruptedKeys.clear();
  }

  @override
  Future<String?> read({
    required String key,
    required Map<String, String> options,
  }) async {
    if (totallyBroken || _corruptedKeys.contains(key)) {
      // 与真实插件在密钥环境变化后抛出的错误格式一致：
      // PlatformException(Exception encountered, read, <java 堆栈>)
      throw PlatformException(
        code: 'Exception encountered',
        message: 'read',
        details: 'javax.crypto.BadPaddingException: error:1e000065:'
            'Cipher functions:OPENSSL_internal:BAD_DECRYPT',
      );
    }
    return _data[key];
  }

  @override
  Future<Map<String, String>> readAll({
    required Map<String, String> options,
  }) async => Map.of(_data);

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async {
    if (totallyBroken) {
      throw PlatformException(
        code: 'Exception encountered',
        message: 'write',
        details: 'java.security.KeyStoreException: ...',
      );
    }
    _data[key] = value;
    _corruptedKeys.remove(key);
  }
}

class _MockPathProvider extends PathProviderPlatform {
  _MockPathProvider(this.directory);

  final Directory directory;

  @override
  Future<String?> getApplicationDocumentsPath() async => directory.path;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late _MockSecureStorage secureStorage;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('maittx_storage_test');
    SharedPreferences.setMockInitialValues(<String, Object>{});
    secureStorage = _MockSecureStorage();
    FlutterSecureStoragePlatform.instance = secureStorage;
    PathProviderPlatform.instance = _MockPathProvider(tempDir);
  });

  tearDown(() async {
    try {
      await tempDir.delete(recursive: true);
    } on FileSystemException {
      // 忽略清理失败
    }
  });

  group('系统密钥环境变化后的水鱼登录存储恢复', () {
    test('健康状态下 user_info 可以正常加解密保存与读取', () async {
      final utils = SaveLoadUtils();
      await utils.saveData('user_info', {'divingFishUsername': 'test_user'});

      final loaded = await utils.loadData('user_info');
      expect(loaded, isNotNull);
      expect(loaded!['divingFishUsername'], 'test_user');
    });

    test('密钥环境变化后 loadData 不抛异常，旧数据优雅降级（需重新登录一次）', () async {
      final utils = SaveLoadUtils();
      await utils.saveData('user_info', {'divingFishUsername': 'test_user'});

      // 模拟刷机 / 换机迁移 / 恢复备份后系统 Keystore 环境变化
      secureStorage.breakKeyEnvironment();

      // 修复前：这里会抛出 PlatformException（并连带删除数据文件）
      final loaded = await utils.loadData('user_info');
      expect(loaded, isNull, reason: '旧密钥已丢失，旧数据应被清除并返回 null');
    });

    test('密钥环境变化后登录流程（saveData）不抛异常且凭证可持久化', () async {
      final utils = SaveLoadUtils();
      await utils.saveData('user_info', {'divingFishUsername': 'test_user'});
      secureStorage.breakKeyEnvironment();

      // 修复前：登录（saveDivingFishLoginInfo -> saveToStorage -> saveData）
      // 会因安全存储读取抛 PlatformException 而永远登录失败
      await utils.saveData('user_info', {
        'divingFishUsername': 'test_user',
        'divingFishPassword': 'test_password',
        'divingFishJwtToken': 'test_jwt',
      });

      final loaded = await utils.loadData('user_info');
      expect(loaded, isNotNull, reason: '重新登录后数据应能正常读取');
      expect(loaded!['divingFishJwtToken'], 'test_jwt');
      expect(loaded['divingFishPassword'], 'test_password');
    });

    test('Keystore 完全不可用时降级到 SharedPreferences，登录数据仍可持久化', () async {
      final utils = SaveLoadUtils();
      secureStorage.breakKeyEnvironment();
      secureStorage.totallyBroken = true;

      await utils.saveData('user_info', {
        'divingFishUsername': 'test_user',
        'divingFishJwtToken': 'test_jwt',
      });

      final loaded = await utils.loadData('user_info');
      expect(loaded, isNotNull, reason: '降级存储下数据应能正常读取');
      expect(loaded!['divingFishJwtToken'], 'test_jwt');
    });
  });
}
