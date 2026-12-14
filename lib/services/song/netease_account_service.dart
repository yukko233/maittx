import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:encrypt/encrypt.dart' as enc;
import 'package:flutter/foundation.dart';
import 'package:maittx/services/storage/save_load_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 网易云播放音质档位。
enum NeteaseAudioQuality {
  standard('standard', '标准 (128k)'),
  higher('higher', '较高 (192k)'),
  exhigh('exhigh', '极高 (320k)'),
  lossless('lossless', '无损 (FLAC)');

  final String apiValue;
  final String label;

  const NeteaseAudioQuality(this.apiValue, this.label);
}

/// 网易云已登录账号信息。
@immutable
class NeteaseAccountProfile {
  final String userId;
  final String nickname;
  final String avatarUrl;
  final int vipType;
  final String musicU;
  final String csrf;

  const NeteaseAccountProfile({
    required this.userId,
    required this.nickname,
    this.avatarUrl = '',
    this.vipType = 0,
    required this.musicU,
    this.csrf = '',
  });

  bool get isVip => vipType > 0;

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'nickname': nickname,
    'avatarUrl': avatarUrl,
    'vipType': vipType,
    'musicU': musicU,
    'csrf': csrf,
  };

  factory NeteaseAccountProfile.fromJson(Map<String, dynamic> json) {
    return NeteaseAccountProfile(
      userId: json['userId']?.toString() ?? '',
      nickname: json['nickname']?.toString() ?? '网易云用户',
      avatarUrl: json['avatarUrl']?.toString() ?? '',
      vipType: (json['vipType'] as num?)?.toInt() ?? 0,
      musicU: json['musicU']?.toString() ?? '',
      csrf: json['csrf']?.toString() ?? '',
    );
  }
}

/// 二维码轮询状态。
enum NeteaseQrPollState {
  waitingScan,
  waitingConfirm,
  expired,
  authorized,
  error,
}

class NeteaseQrPollResult {
  final NeteaseQrPollState state;
  final String message;
  final String? nickname;
  final String? avatarUrl;
  final NeteaseAccountProfile? account;

  const NeteaseQrPollResult({
    required this.state,
    required this.message,
    this.nickname,
    this.avatarUrl,
    this.account,
  });
}

/// 通过网易云官方 eapi 搜索接口返回的单曲条目。
@immutable
class NeteaseSearchSongItem {
  final String id;
  final String title;
  final List<String> artistNames;
  final List<String> artistAliases;
  final List<String> songAliases;
  final String album;
  final Duration? duration;
  final int fee;

  const NeteaseSearchSongItem({
    required this.id,
    required this.title,
    required this.artistNames,
    this.artistAliases = const [],
    this.songAliases = const [],
    this.album = '',
    this.duration,
    this.fee = 0,
  });

  String get artistDisplay => artistNames.join(' / ');
  bool get isVipTrack => fee == 1;
}

/// 通过网易云官方 eapi 接口解析出的单曲播放结果。
class NeteaseSongUrlResult {
  final Uri url;
  final Duration? duration;
  final String level;
  final String type;
  final bool isTrial;

  const NeteaseSongUrlResult({
    required this.url,
    this.duration,
    required this.level,
    required this.type,
    required this.isTrial,
  });
}

/// 网易云音乐 `eapi` 协议纯 Dart 加解密工具（AES-128-ECB + PKCS7）。
class NeteaseEapiCrypto {
  static const String eapiKey = 'e82ckenh8dichen8';
  static const String delimiter = '-36cd479b6b5-';

  static final enc.Encrypter _encrypter = enc.Encrypter(
    enc.AES(enc.Key.fromUtf8(eapiKey), mode: enc.AESMode.ecb, padding: 'PKCS7'),
  );

  /// 生成 `eapi` POST 表单参数 `params` 的大写十六进制密文。
  static String encryptParams(String apiPath, Map<String, dynamic> payload) {
    final jsonStr = jsonEncode(payload);
    final digest = md5
        .convert(utf8.encode('nobody${apiPath}use${jsonStr}md5forencrypt'))
        .toString();
    final plaintext = '$apiPath$delimiter$jsonStr$delimiter$digest';
    final encrypted = _encrypter.encrypt(plaintext);
    return _bytesToUpperHex(encrypted.bytes);
  }

  /// 解密 `eapi` 响应字节（自动兼容明文 JSON 与 AES-128-ECB 密文响应）。
  static String decodeResponseBytes(Uint8List bytes) {
    if (bytes.isEmpty) return '';
    // 检查是否为明文 JSON（跳过前导空白）
    int firstNonWs = 0;
    while (firstNonWs < bytes.length &&
        (bytes[firstNonWs] == 0x20 ||
            bytes[firstNonWs] == 0x0A ||
            bytes[firstNonWs] == 0x0D ||
            bytes[firstNonWs] == 0x09)) {
      firstNonWs++;
    }
    if (firstNonWs < bytes.length &&
        (bytes[firstNonWs] == 0x7B || bytes[firstNonWs] == 0x5B)) {
      return utf8.decode(bytes, allowMalformed: true);
    }

    final decrypted = _encrypter.decryptBytes(enc.Encrypted(bytes));
    return utf8.decode(decrypted, allowMalformed: true);
  }

  static String _bytesToUpperHex(Uint8List bytes) {
    final buffer = StringBuffer();
    for (final b in bytes) {
      buffer.write(b.toRadixString(16).padLeft(2, '0').toUpperCase());
    }
    return buffer.toString();
  }
}

/// 网易云账号登录（二维码扫码 / Cookie 导入）、安全持久化与 VIP 播放直链服务。
class NeteaseAccountService {
  NeteaseAccountService._() {
    unawaited(ensureInitialized());
  }

  static final NeteaseAccountService instance = NeteaseAccountService._();

  static const String _storageFileName = 'netease_account_v1';
  static const String _prefQualityKey = 'music_netease_quality';
  static const String _browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  final SaveLoadUtils _storage = SaveLoadUtils();
  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 7),
      receiveTimeout: const Duration(seconds: 9),
      headers: const {
        'User-Agent': _browserUa,
        'Referer': 'https://music.163.com/',
        'Origin': 'https://music.163.com',
      },
      responseType: ResponseType.bytes,
      validateStatus: (code) => code != null && code < 500,
    ),
  );

  final ValueNotifier<NeteaseAccountProfile?> account =
      ValueNotifier<NeteaseAccountProfile?>(null);
  final ValueNotifier<NeteaseAudioQuality> preferredQuality =
      ValueNotifier<NeteaseAudioQuality>(NeteaseAudioQuality.exhigh);

  Future<void>? _initFuture;
  final String _deviceId = _generateDeviceId();

  bool get isLoggedIn =>
      account.value != null && account.value!.musicU.isNotEmpty;

  Future<void> ensureInitialized() {
    return _initFuture ??= _loadFromStorage();
  }

  static String _generateDeviceId() {
    final rand = Random();
    final chars = '0123456789ABCDEF';
    return List.generate(32, (_) => chars[rand.nextInt(chars.length)]).join();
  }

  Future<void> _loadFromStorage() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedQuality = prefs.getString(_prefQualityKey);
      if (savedQuality != null) {
        for (final q in NeteaseAudioQuality.values) {
          if (q.apiValue == savedQuality) {
            preferredQuality.value = q;
            break;
          }
        }
      }
    } catch (e) {
      debugPrint('读取网易云音质偏好失败: $e');
    }

    try {
      final data = await _storage.loadData(_storageFileName);
      if (data != null && (data['musicU']?.toString().isNotEmpty ?? false)) {
        account.value = NeteaseAccountProfile.fromJson(data);
      }
    } catch (e) {
      debugPrint('读取本地网易云账号失败: $e');
    }
  }

  Future<void> setPreferredQuality(NeteaseAudioQuality quality) async {
    preferredQuality.value = quality;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefQualityKey, quality.apiValue);
    } catch (e) {
      debugPrint('保存网易云音质偏好失败: $e');
    }
  }

  Future<void> _saveAccount(NeteaseAccountProfile profile) async {
    account.value = profile;
    try {
      await _storage.saveData(_storageFileName, profile.toJson());
    } catch (e) {
      debugPrint('安全保存网易云账号失败: $e');
    }
  }

  Future<void> logout() async {
    account.value = null;
    try {
      await _storage.saveData(_storageFileName, <String, dynamic>{});
    } catch (e) {
      debugPrint('退出网易云账号清理失败: $e');
    }
  }

  /// 从任意 Cookie 字符串或纯 Token 中提取 `MUSIC_U` 与可选 `__csrf`。
  static ({String musicU, String csrf})? extractCookiesFromInput(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    String musicU = '';
    String csrf = '';

    final musicUMatch = RegExp(r'MUSIC_U=([^;\s]+)').firstMatch(trimmed);
    if (musicUMatch != null) {
      musicU = musicUMatch.group(1)?.trim() ?? '';
    } else if (!trimmed.contains('=') && !trimmed.contains(';')) {
      // 用户直接粘贴了 MUSIC_U 的值本身
      musicU = trimmed;
    }

    final csrfMatch = RegExp(r'__csrf=([^;\s]+)').firstMatch(trimmed);
    if (csrfMatch != null) {
      csrf = csrfMatch.group(1)?.trim() ?? '';
    }

    if (musicU.length < 16) return null;
    return (musicU: musicU, csrf: csrf);
  }

  static ({String musicU, String csrf}) extractCookiesFromSetCookieHeaders(
    List<String> setCookieHeaders,
  ) {
    String musicU = '';
    String csrf = '';
    for (final header in setCookieHeaders) {
      final m = RegExp(r'MUSIC_U=([^;\s]+)').firstMatch(header);
      if (m != null && (m.group(1)?.isNotEmpty ?? false)) {
        musicU = m.group(1)!;
      }
      final c = RegExp(r'__csrf=([^;\s]+)').firstMatch(header);
      if (c != null && (c.group(1)?.isNotEmpty ?? false)) {
        csrf = c.group(1)!;
      }
    }
    return (musicU: musicU, csrf: csrf);
  }

  /// 发起标准网易云 `eapi` 请求。
  Future<({Map<String, dynamic>? json, List<String> setCookies})> _postEapi(
    String apiPath,
    Map<String, dynamic> data, {
    String? overrideMusicU,
    String? overrideCsrf,
  }) async {
    await ensureInitialized();
    final musicU = overrideMusicU ?? account.value?.musicU ?? '';
    final csrf = overrideCsrf ?? account.value?.csrf ?? '';
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final requestId = '${nowMs}_${Random().nextInt(9000) + 1000}';

    final eapiHeader = <String, dynamic>{
      'osver': 'Microsoft-Windows-10-Professional-build-19045-64bit',
      'deviceId': _deviceId,
      'appver': '3.0.18.203152',
      'versioncode': '140',
      'mobilename': '',
      'buildver': (nowMs ~/ 1000).toString(),
      'resolution': '1920x1080',
      '__csrf': csrf,
      'os': 'pc',
      'channel': 'netease',
      'requestId': requestId,
      if (musicU.isNotEmpty) 'MUSIC_U': musicU,
    };

    final payload = <String, dynamic>{
      ...data,
      'header': jsonEncode(eapiHeader),
      'e_r': false,
    };

    final encryptedHex = NeteaseEapiCrypto.encryptParams(apiPath, payload);
    final eapiUrl =
        'https://interfacepc.music.163.com${apiPath.replaceFirst('/api/', '/eapi/')}';

    final cookieParts = <String>[
      'os=pc',
      'appver=3.0.18.203152',
      if (musicU.isNotEmpty) 'MUSIC_U=$musicU',
      if (csrf.isNotEmpty) '__csrf=$csrf',
    ];

    final response = await _dio.post<List<int>>(
      eapiUrl,
      data: 'params=${Uri.encodeQueryComponent(encryptedHex)}',
      options: Options(
        contentType: Headers.formUrlEncodedContentType,
        headers: {
          'User-Agent': _browserUa,
          'Referer': 'https://music.163.com/',
          'Cookie': cookieParts.join('; '),
        },
      ),
    );

    final rawBytes = Uint8List.fromList(response.data ?? const <int>[]);
    final text = NeteaseEapiCrypto.decodeResponseBytes(rawBytes);
    final setCookies = response.headers['set-cookie'] ?? const <String>[];
    if (text.isEmpty) {
      return (json: null, setCookies: setCookies);
    }
    final decoded = jsonDecode(text);
    return (
      json: decoded is Map<String, dynamic> ? decoded : null,
      setCookies: setCookies,
    );
  }

  /// 第 1 步：向网易云申请二维码登录 `unikey`。
  Future<({String unikey, String qrUrl})?> createQrLoginKey() async {
    try {
      final resp = await _postEapi('/api/login/qrcode/unikey', {'type': 1});
      final unikey = resp.json?['unikey']?.toString() ?? '';
      if (unikey.isEmpty) return null;
      return (
        unikey: unikey,
        qrUrl: 'https://music.163.com/login?codekey=$unikey',
      );
    } catch (e) {
      debugPrint('生成网易云登录二维码失败: $e');
      return null;
    }
  }

  /// 第 2 步：轮询二维码扫描状态；扫码确认成功（803）时自动保存凭证并拉取账号详情。
  Future<NeteaseQrPollResult> pollQrLoginStatus(String unikey) async {
    try {
      final resp = await _postEapi('/api/login/qrcode/client/login', {
        'type': 1,
        'key': unikey,
      });
      final json = resp.json;
      if (json == null) {
        return const NeteaseQrPollResult(
          state: NeteaseQrPollState.error,
          message: '网络响应异常',
        );
      }

      final code = (json['code'] as num?)?.toInt() ?? 0;
      switch (code) {
        case 800:
          return const NeteaseQrPollResult(
            state: NeteaseQrPollState.expired,
            message: '二维码已过期，请点击刷新',
          );
        case 801:
          return const NeteaseQrPollResult(
            state: NeteaseQrPollState.waitingScan,
            message: '请使用网易云音乐 App 扫码登录',
          );
        case 802:
          return NeteaseQrPollResult(
            state: NeteaseQrPollState.waitingConfirm,
            message: '已扫码，请在网易云 App 中确认授权',
            nickname: json['nickname']?.toString(),
            avatarUrl: json['avatarUrl']?.toString(),
          );
        case 803:
          final cookies = extractCookiesFromSetCookieHeaders(resp.setCookies);
          if (cookies.musicU.isEmpty) {
            return const NeteaseQrPollResult(
              state: NeteaseQrPollState.error,
              message: '登录成功但未返回有效凭证，请重试',
            );
          }
          final profile = await _fetchAndSaveAccount(
            musicU: cookies.musicU,
            csrf: cookies.csrf,
          );
          if (profile == null) {
            return const NeteaseQrPollResult(
              state: NeteaseQrPollState.error,
              message: '获取账号信息失败，请重试',
            );
          }
          return NeteaseQrPollResult(
            state: NeteaseQrPollState.authorized,
            message: '登录成功',
            account: profile,
          );
        default:
          return NeteaseQrPollResult(
            state: NeteaseQrPollState.error,
            message: json['message']?.toString() ?? '状态码 $code',
          );
      }
    } catch (e) {
      debugPrint('轮询网易云扫码状态失败: $e');
      return const NeteaseQrPollResult(
        state: NeteaseQrPollState.error,
        message: '网络连接异常，请稍后重试',
      );
    }
  }

  /// 手动导入 `MUSIC_U` Cookie 登录（单台手机便捷方式）。
  Future<({NeteaseAccountProfile? account, String? error})> loginWithCookie(
    String rawInput,
  ) async {
    final extracted = extractCookiesFromInput(rawInput);
    if (extracted == null) {
      return (account: null, error: '未识别到有效的 MUSIC_U，请检查粘贴内容');
    }
    final profile = await _fetchAndSaveAccount(
      musicU: extracted.musicU,
      csrf: extracted.csrf,
    );
    if (profile == null) {
      return (account: null, error: '凭证无效或已过期，请重新获取 MUSIC_U');
    }
    return (account: profile, error: null);
  }

  /// 刷新当前已登录账号信息（检查 Cookie 是否仍有效及 VIP 状态）。
  Future<NeteaseAccountProfile?> refreshAccountProfile() async {
    await ensureInitialized();
    final current = account.value;
    if (current == null || current.musicU.isEmpty) return null;
    return _fetchAndSaveAccount(musicU: current.musicU, csrf: current.csrf);
  }

  Future<NeteaseAccountProfile?> _fetchAndSaveAccount({
    required String musicU,
    required String csrf,
  }) async {
    try {
      final resp = await _postEapi(
        '/api/w/nuser/account/get',
        const <String, dynamic>{},
        overrideMusicU: musicU,
        overrideCsrf: csrf,
      );
      final json = resp.json;
      if (json == null || (json['code'] as num?)?.toInt() != 200) {
        return null;
      }
      final accMap = json['account'];
      final profMap = json['profile'];
      if (accMap is! Map<String, dynamic> || profMap is! Map<String, dynamic>) {
        return null;
      }

      final userId = accMap['id']?.toString() ?? '';
      final nickname = profMap['nickname']?.toString() ?? '';
      if (userId.isEmpty || nickname.isEmpty) return null;

      final profile = NeteaseAccountProfile(
        userId: userId,
        nickname: nickname,
        avatarUrl: profMap['avatarUrl']?.toString() ?? '',
        vipType: (accMap['vipType'] as num?)?.toInt() ?? 0,
        musicU: musicU,
        csrf: csrf,
      );
      await _saveAccount(profile);
      return profile;
    } catch (e) {
      debugPrint('校验网易云账号信息失败: $e');
      return null;
    }
  }

  /// 使用已登录网易云账号（支持黑胶 VIP）获取指定歌曲的官方完整版播放直链。
  ///
  /// 返回 `null` 表示接口不可用；返回 `isTrial == true` 表示该账号对此曲仅有试听权限。
  Future<NeteaseSongUrlResult?> fetchSongUrl(
    String songId, {
    NeteaseAudioQuality? quality,
  }) async {
    await ensureInitialized();
    if (!isLoggedIn) return null;

    final level = (quality ?? preferredQuality.value).apiValue;
    try {
      final resp = await _postEapi('/api/song/enhance/player/url/v1', {
        'ids': '[$songId]',
        'level': level,
        'encodeType': level == 'lossless' ? 'flac' : 'mp3',
      });
      final json = resp.json;
      if (json == null || (json['code'] as num?)?.toInt() != 200) {
        return null;
      }
      final dataList = json['data'];
      if (dataList is! List || dataList.isEmpty) return null;
      final item = dataList.first;
      if (item is! Map<String, dynamic>) return null;

      final rawUrl = item['url']?.toString().trim() ?? '';
      if (rawUrl.isEmpty) return null;
      final uri = Uri.tryParse(rawUrl.replaceFirst('http://', 'https://'));
      if (uri == null) return null;

      final freeTrial = item['freeTrialInfo'];
      final isTrial = freeTrial != null;
      final timeMs = (item['time'] as num?)?.toInt();

      return NeteaseSongUrlResult(
        url: uri,
        duration: timeMs != null && timeMs > 0
            ? Duration(milliseconds: timeMs)
            : null,
        level: item['level']?.toString() ?? level,
        type: item['type']?.toString() ?? 'mp3',
        isTrial: isTrial,
      );
    } catch (e) {
      debugPrint('网易云 VIP 直链获取失败($songId): $e');
      return null;
    }
  }

  static String qualityDisplayTag(String level) {
    switch (level.toLowerCase()) {
      case 'lossless':
      case 'hires':
      case 'jymaster':
        return '无损';
      case 'exhigh':
        return '极高';
      case 'higher':
        return '较高';
      default:
        return '完整版';
    }
  }

  /// 使用网易云官方加密 `eapi /api/cloudsearch/pc` 搜索歌曲（抗 405 限流，返回完整歌手/别名/时长/VIP 标记）。
  Future<List<NeteaseSearchSongItem>> cloudSearchSongs(
    String keyword, {
    int limit = 20,
    int offset = 0,
  }) async {
    final trimmed = keyword.trim();
    if (trimmed.isEmpty) return const [];

    try {
      final resp = await _postEapi('/api/cloudsearch/pc', {
        's': trimmed,
        'type': 1,
        'limit': limit,
        'offset': offset,
        'total': true,
      });
      final json = resp.json;
      if (json == null || (json['code'] as num?)?.toInt() != 200) {
        return const [];
      }
      final result = json['result'];
      if (result is! Map<String, dynamic>) return const [];
      final songs = result['songs'];
      if (songs is! List) return const [];

      return parseCloudSearchSongs(songs);
    } catch (e) {
      debugPrint('网易云 eapi 搜索失败($trimmed): $e');
      return const [];
    }
  }

  static List<NeteaseSearchSongItem> parseCloudSearchSongs(
    List<dynamic> rawSongs,
  ) {
    final items = <NeteaseSearchSongItem>[];
    for (final raw in rawSongs.whereType<Map<String, dynamic>>()) {
      final id = raw['id']?.toString() ?? '';
      final title = raw['name']?.toString().trim() ?? '';
      if (id.isEmpty || title.isEmpty) continue;

      final arList =
          (raw['ar'] as List<dynamic>?) ??
          (raw['artists'] as List<dynamic>?) ??
          const <dynamic>[];
      final artistNames = <String>[];
      final artistAliases = <String>[];
      for (final artist in arList.whereType<Map<String, dynamic>>()) {
        final name = artist['name']?.toString().trim() ?? '';
        if (name.isNotEmpty) artistNames.add(name);
        for (final key in const ['tns', 'alias']) {
          final extra = artist[key];
          if (extra is List) {
            for (final v in extra) {
              final s = v?.toString().trim() ?? '';
              if (s.isNotEmpty) artistAliases.add(s);
            }
          }
        }
      }

      final songAliases = <String>[];
      for (final key in const ['alia', 'tns', 'alias']) {
        final extra = raw[key];
        if (extra is List) {
          for (final v in extra) {
            final s = v?.toString().trim() ?? '';
            if (s.isNotEmpty) songAliases.add(s);
          }
        }
      }

      final albumMap = raw['al'] ?? raw['album'];
      final album = albumMap is Map<String, dynamic>
          ? (albumMap['name']?.toString().trim() ?? '')
          : '';
      final dtMs =
          (raw['dt'] as num?)?.toInt() ?? (raw['duration'] as num?)?.toInt();
      final duration = dtMs != null && dtMs > 0
          ? Duration(milliseconds: dtMs)
          : null;
      final fee = (raw['fee'] as num?)?.toInt() ?? 0;

      items.add(
        NeteaseSearchSongItem(
          id: id,
          title: title,
          artistNames: artistNames,
          artistAliases: artistAliases,
          songAliases: songAliases,
          album: album,
          duration: duration,
          fee: fee,
        ),
      );
    }
    return items;
  }

  /// 使用网易云官方加密 `eapi /api/song/lyric` 拉取原文与中文翻译歌词（抗限流）。
  Future<({String? lrc, String? tlyric, bool isInstrumental})?> fetchSongLyric(
    String songId,
  ) async {
    try {
      final resp = await _postEapi('/api/song/lyric', {
        'id': songId,
        'lv': -1,
        'tv': -1,
        'kv': -1,
      });
      final json = resp.json;
      if (json == null || (json['code'] as num?)?.toInt() != 200) {
        return null;
      }

      final nolyric = json['nolyric'] == true;
      final lrcMap = json['lrc'];
      final tlyricMap = json['tlyric'];
      final lrc = lrcMap is Map<String, dynamic>
          ? lrcMap['lyric']?.toString()
          : null;
      final tlyric = tlyricMap is Map<String, dynamic>
          ? tlyricMap['lyric']?.toString()
          : null;

      if (nolyric) {
        return (lrc: null, tlyric: null, isInstrumental: true);
      }
      if (lrc == null || lrc.trim().isEmpty) return null;
      return (lrc: lrc, tlyric: tlyric, isInstrumental: false);
    } catch (e) {
      debugPrint('网易云 eapi 获取歌词失败($songId): $e');
      return null;
    }
  }
}
