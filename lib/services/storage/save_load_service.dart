import 'dart:io';
import 'dart:convert';
import 'dart:math';
import 'package:path_provider/path_provider.dart';
import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SaveLoadUtils {
  final _secureStorage = const FlutterSecureStorage();
  static const _keyStorageKey = 'maittx_aes_key';
  static const _ivStorageKey = 'maittx_aes_iv';
  static const _webStoragePrefix = 'save_load.';
  // 安全存储不可用时的降级存储前缀（SharedPreferences）
  static const _fallbackStoragePrefix = 'maittx_secure_fallback.';

  String _webStorageKey(String fileName) => '$_webStoragePrefix$fileName';
  String _fallbackStorageKey(String key) => '$_fallbackStoragePrefix$key';

  /// 读取安全存储中的值。
  ///
  /// 系统密钥环境（Android Keystore）发生变化后（例如刷机、换机迁移、
  /// 从备份恢复数据、系统 OTA 等），安全存储中的旧条目无法再用新环境
  /// 下的密钥解密，读取时会抛出 [PlatformException]。此方法会：
  /// 1. 捕获读取异常，清空已损坏的安全存储，让插件基于当前密钥环境
  ///    重新初始化（否则损坏的条目会让后续所有读写永远失败）；
  /// 2. 若安全存储完全不可用，则回退到 SharedPreferences 降级存储读取，
  ///    保证应用（水鱼登录等）仍然可用。
  Future<String?> _secureRead(String key) async {
    try {
      final value = await _secureStorage.read(key: key);
      if (value != null) return value;
    } on Exception catch (e) {
      debugPrint('安全存储读取失败($key): $e，尝试重置损坏的安全存储');
      try {
        await _secureStorage.deleteAll();
      } on Exception catch (resetError) {
        debugPrint('安全存储重置失败: $resetError');
      }
      try {
        final value = await _secureStorage.read(key: key);
        if (value != null) return value;
      } on Exception catch (retryError) {
        debugPrint('安全存储重试读取失败($key): $retryError');
      }
    }
    // 安全存储不可用或其中没有该值时，读取降级存储
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_fallbackStorageKey(key));
    } on Exception {
      return null;
    }
  }

  /// 将值写入安全存储。
  ///
  /// 写入失败时先尝试重置损坏的安全存储再重写；若仍失败，则降级写入
  /// SharedPreferences（安全性降低，但保证登录凭证可以持久化、应用可用）。
  /// 返回是否成功写入了安全存储（false 表示已降级）。
  Future<bool> _secureWrite(String key, String value) async {
    try {
      await _secureStorage.write(key: key, value: value);
      return true;
    } on Exception catch (e) {
      debugPrint('安全存储写入失败($key): $e');
    }
    try {
      await _secureStorage.deleteAll();
      await _secureStorage.write(key: key, value: value);
      return true;
    } on Exception catch (e) {
      debugPrint('安全存储重写失败($key): $e，降级到 SharedPreferences');
    }
    // 降级兜底：密钥保存在普通 SharedPreferences 中
    await (await SharedPreferences.getInstance())
        .setString(_fallbackStorageKey(key), value);
    return false;
  }

  /// 清除降级存储中残留的密钥数据（在新密钥已成功安全存储后调用，
  /// 避免将来读取到过期的降级密钥导致数据无法解密）。
  Future<void> _clearFallbackStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_fallbackStorageKey(_keyStorageKey));
      await prefs.remove(_fallbackStorageKey(_ivStorageKey));
    } on Exception {
      // 忽略清理失败
    }
  }

  /// 获取或创建并存储加密密钥和IV。
  ///
  /// 注意：本方法不应向调用方抛出异常，否则登录后保存凭证
  /// （saveData('user_info')）会直接失败，导致无法登录水鱼。
  Future<(encrypt.Key, encrypt.IV)> _getEncryptionKeyIV() async {
    String? keyString = await _secureRead(_keyStorageKey);
    String? ivString = await _secureRead(_ivStorageKey);

    if (keyString == null || ivString == null) {
      keyString = _generateRandomString(32);
      ivString = _generateRandomString(16);

      final keyStoredSecurely = await _secureWrite(_keyStorageKey, keyString);
      final ivStoredSecurely = await _secureWrite(_ivStorageKey, ivString);
      // 新密钥已成功写入安全存储时，清除可能残留的降级数据，
      // 避免将来安全存储再次不可用时读取到过期的旧密钥。
      if (keyStoredSecurely && ivStoredSecurely) {
        await _clearFallbackStorage();
      }
    }

    return (encrypt.Key.fromUtf8(keyString), encrypt.IV.fromUtf8(ivString));
  }

  /// 创建加密器实例
  encrypt.Encrypter _getEncrypter(encrypt.Key key) {
    return encrypt.Encrypter(encrypt.AES(key, mode: encrypt.AESMode.cbc));
  }

  /// 生成指定长度的随机字符串
  String _generateRandomString(int length) {
    final random = Random.secure();
    final values = List<int>.generate(length, (i) => random.nextInt(256));
    // 使用 base64Url 编码以避免特殊字符问题，并截取所需长度
    return base64Url.encode(values).substring(0, length);
  }

  /// 获取应用文档目录
  Future<Directory> _getAppDir() async {
    return await getApplicationDocumentsDirectory();
  }

  /// 保存任意 JSON 数据到本地（以 fileName 命名）
  /// @param fileName 文件名（不含 .json 后缀）
  /// @param data 要保存的数据
  Future<void> saveData(String fileName, Map<String, dynamic> data) async {
    String content = jsonEncode(data);

    if (fileName == 'user_info') {
      final (key, iv) = await _getEncryptionKeyIV();
      final encrypter = _getEncrypter(key);
      final encrypted = encrypter.encrypt(content, iv: iv);
      content = encrypted.base64;
    }

    if (kIsWeb) {
      await (await SharedPreferences.getInstance()).setString(
        _webStorageKey(fileName),
        content,
      );
      return;
    }

    final Directory dir = await _getAppDir();
    final File file = File('${dir.path}/$fileName.json');
    await file.writeAsString(content);
  }

  /// 读取指定名称的 JSON 数据
  ///  @param fileName 文件名（不含 .json 后缀）
  ///  @return 返回 JSON 数据，如果文件不存在则返回 null
  Future<Map<String, dynamic>?> loadData(String fileName) async {
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      final storedContent = prefs.getString(_webStorageKey(fileName));
      if (storedContent == null) return null;
      String content = storedContent;

      if (fileName == 'user_info') {
        try {
          final (key, iv) = await _getEncryptionKeyIV();
          content = _getEncrypter(key).decrypt64(content, iv: iv);
        } catch (_) {
          try {
            jsonDecode(content);
            final (key, iv) = await _getEncryptionKeyIV();
            content = _getEncrypter(key).encrypt(content, iv: iv).base64;
            await prefs.setString(_webStorageKey(fileName), content);
            content = _getEncrypter(key).decrypt64(content, iv: iv);
          } catch (_) {
            await prefs.remove(_webStorageKey(fileName));
            return null;
          }
        }
      }

      try {
        return jsonDecode(content) as Map<String, dynamic>;
      } catch (_) {
        await prefs.remove(_webStorageKey(fileName));
        return null;
      }
    }

    final Directory dir = await _getAppDir();
    final File file = File('${dir.path}/$fileName.json');

    if (await file.exists()) {
      String content = await file.readAsString();

      if (fileName == 'user_info') {
        try {
          final (key, iv) = await _getEncryptionKeyIV();
          final encrypter = _getEncrypter(key);
          final decrypted = encrypter.decrypt64(content, iv: iv);
          content = decrypted;
        } catch (e) {
          try {
            jsonDecode(content); // 验证是否是有效的JSON

            final (key, iv) = await _getEncryptionKeyIV();
            final encrypter = _getEncrypter(key);
            final encrypted = encrypter.encrypt(content, iv: iv);
            await file.writeAsString(encrypted.base64);
          } catch (jsonError) {
            debugPrint('警告: $fileName.json 解密失败且内容不是有效的JSON。文件可能已损坏，将被删除。');
            await file.delete();
            return null;
          }
        }
      }

      try {
        // 此时的 'content' 无论是解密来的新数据，还是刚读到的旧数据，都应该是有效的JSON字符串。
        return jsonDecode(content);
      } catch (e) {
        // 如果最终解码还是失败，说明数据已损坏
        debugPrint('警告: $fileName.json 数据已损坏 (例如，解密成功但不是有效的JSON)。文件将被删除。');
        await file.delete();
        return null;
      }
    } else {
      return null;
    }
  }

  /// 列出所有已存在的数据文件名（不含 .json 后缀）
  ///  @return 返回所有已存在数据文件名
  Future<List<String>> listSavedDataNames() async {
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      return prefs
          .getKeys()
          .where((key) => key.startsWith(_webStoragePrefix))
          .map((key) => key.substring(_webStoragePrefix.length))
          .toList();
    }

    final Directory dir = await _getAppDir();
    final List<FileSystemEntity> files = dir.listSync();

    return files
        .where((entity) => entity is File && entity.path.endsWith('.json'))
        .map((file) {
          String filename = file.path.split('/').last;
          return filename.substring(0, filename.length - 5); // 去掉 .json
        })
        .toList();
  }

  /// 删除指定名称的本地数据文件
  /// @param fileName 文件名（不含 .json 后缀）
  /// @return 删除成功返回 true，否则返回 false
  Future<bool> deleteData(String fileName) async {
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      if (!prefs.containsKey(_webStorageKey(fileName))) return false;
      return prefs.remove(_webStorageKey(fileName));
    }

    final Directory dir = await _getAppDir();
    final File file = File('${dir.path}/$fileName.json');

    if (await file.exists()) {
      await file.delete();
      return true;
    } else {
      return false;
    }
  }
}
