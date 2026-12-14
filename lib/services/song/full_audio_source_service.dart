import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/services/song/lyrics_service.dart';
import 'package:maittx/services/song/netease_account_service.dart';
import 'package:maittx/services/song/song_parser_service.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 当前曲目实际使用的音源类型。
enum AudioTrackKind {
  /// 完整版音源（支持同步歌词）。
  full,

  /// 落雪舞萌原版音源（剪裁版，不显示歌词）。
  maimaiCut,
}

/// 网易云自动搜歌时的版本偏好（完整版与 Game Ver 均带同源精准歌词）。
enum NeteaseVersionPreference {
  /// 优先匹配完整版（Full Ver.），无可用完整版时自动回退 Game Ver / 舞萌原版。
  full('full', '完整版', '优先匹配 Full 完整版，无匹配时自动回退'),

  /// 优先匹配游戏剪裁版（Game Ver / Game Size），无可用游戏版时自动回退完整版。
  gameVer('game_ver', 'Game Ver', '优先匹配 Game Ver / Game Size，无匹配时回退完整版');

  final String storageValue;
  final String label;
  final String description;

  const NeteaseVersionPreference(
    this.storageValue,
    this.label,
    this.description,
  );

  static NeteaseVersionPreference fromStorage(String? value) {
    for (final item in values) {
      if (item.storageValue == value) return item;
    }
    return NeteaseVersionPreference.full;
  }
}

/// 解析出的可播放完整版音源信息。
class ResolvedFullAudioTrack {
  final String songKey;
  final String provider; // 'custom' | 'netease'
  final String providerLabel;
  final Uri uri;
  final Map<String, String> headers;
  final String title;
  final String artist;
  final Duration? duration;

  /// 若来自网易云完整版，直接透传 ID 供歌词服务 100% 精准拉取同源双语歌词。
  final String? neteaseSongId;

  /// 若自定义音乐 API 一并返回了 LRC 歌词文本，可直接复用。
  final String? inlineLrc;

  final DateTime resolvedAt;

  const ResolvedFullAudioTrack({
    required this.songKey,
    required this.provider,
    required this.providerLabel,
    required this.uri,
    this.headers = const {},
    this.title = '',
    this.artist = '',
    this.duration,
    this.neteaseSongId,
    this.inlineLrc,
    required this.resolvedAt,
  });

  /// 网易云 eapi VIP 签名直链有时效性，超过 20 分钟自动无感刷新。
  bool get isExpired {
    if (provider == 'netease') {
      return DateTime.now().difference(resolvedAt) >
          const Duration(minutes: 20);
    }
    return false;
  }
}

/// 供用户在播放器内手动切换的完整版音源候选。
class FullAudioCandidate {
  final String id;
  final String provider; // 'netease'
  final String providerLabel;
  final String title;
  final String artist;
  final String album;
  final Duration? duration;
  final double score;

  const FullAudioCandidate({
    required this.id,
    required this.provider,
    required this.providerLabel,
    required this.title,
    required this.artist,
    this.album = '',
    this.duration,
    required this.score,
  });
}

/// 持久化映射（只存稳定的曲目标识，直链按需刷新）。
class _PersistedFullSourceRef {
  final String provider;
  final String providerLabel;
  final String title;
  final String artist;
  final int? durationMs;
  final String? neteaseSongId;
  final String? directUrl;

  /// 记录生成该映射时的匹配来源：'full' | 'game_ver' | 'manual'（旧缓存 null 视为 'full'）。
  final String? matchedPreference;

  const _PersistedFullSourceRef({
    required this.provider,
    required this.providerLabel,
    this.title = '',
    this.artist = '',
    this.durationMs,
    this.neteaseSongId,
    this.directUrl,
    this.matchedPreference,
  });

  Map<String, dynamic> toJson() => {
    'provider': provider,
    'providerLabel': providerLabel,
    'title': title,
    'artist': artist,
    'durationMs': durationMs,
    'neteaseSongId': neteaseSongId,
    'directUrl': directUrl,
    'matchedPreference': matchedPreference,
  };

  factory _PersistedFullSourceRef.fromJson(Map<String, dynamic> json) {
    return _PersistedFullSourceRef(
      provider: json['provider']?.toString() ?? '',
      providerLabel: json['providerLabel']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      artist: json['artist']?.toString() ?? '',
      durationMs: (json['durationMs'] as num?)?.toInt(),
      neteaseSongId: json['neteaseSongId']?.toString(),
      directUrl: json['directUrl']?.toString(),
      matchedPreference: json['matchedPreference']?.toString(),
    );
  }
}

/// 完整版音源解析服务。
///
/// 优先级：
/// 1. 本地已持久化映射（用户选定或上次成功命中的完整版源）
/// 2. 自定义音乐 API（预留，用户在音源弹窗中配置 URL 模板后优先生效）
/// 3. 网易云完整版（已登录网易云账号时走 VIP 高音质直链；未登录走免费直链并拦截 30s 试听）
/// 均不可用时返回 `null`，由播放控制器自动无感回退落雪舞萌原版（不显示歌词）。
class FullAudioSourceService {
  FullAudioSourceService._();

  static final FullAudioSourceService instance = FullAudioSourceService._();

  static const String _prefCustomApiTemplateKey = 'music_custom_full_api_url';
  static const String _prefNeteaseVersionKey =
      'music_netease_version_preference';
  static const String _browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  static final RegExp _gameVerPattern = RegExp(
    r'(?:game\s*(?:ver\.?|version|size|edit|cut|mix)|'
    r'tv\s*(?:ver\.?|version|size|edit)|'
    r'short\s*(?:ver\.?|version|size|edit|mix)|'
    r'arcade\s*(?:ver\.?|version|size)|'
    r'ac\s*ver\.?|'
    r'maimai\s*(?:ver\.?|edit|size)|'
    r'ゲーム\s*(?:サイズ|ver\.?|版)|游戏版|音游版|短版)',
    caseSensitive: false,
  );

  static final RegExp _fullVerPattern = RegExp(
    r'(?:full\s*(?:ver\.?|version|size|length)|'
    r'long\s*(?:ver\.?|version|edit)|'
    r'extended\s*(?:ver\.?|version|mix)|'
    r'完整版|フル(?:サイズ|ver\.?)?)',
    caseSensitive: false,
  );

  /// 网易云版本匹配偏好（完整版 / Game Ver），供 UI 实时监听。
  final ValueNotifier<NeteaseVersionPreference> versionPreference =
      ValueNotifier<NeteaseVersionPreference>(NeteaseVersionPreference.full);
  bool _versionPreferenceLoaded = false;

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 8),
      headers: const {'User-Agent': _browserUa},
      responseType: ResponseType.plain,
    ),
  );

  final Map<String, ResolvedFullAudioTrack> _memoryCache =
      <String, ResolvedFullAudioTrack>{};
  final Set<String> _unavailableKeys = <String>{};
  final Map<String, Future<ResolvedFullAudioTrack?>> _inFlight =
      <String, Future<ResolvedFullAudioTrack?>>{};

  Directory? _refCacheDir;

  static String songKeyFor(Song song) {
    final normalized = SongParserService.normalizeSongIdForLxns(
      song.id,
      song.gameVersion,
    );
    return normalized.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  }

  /// 读取用户配置的自定义音乐 API 模板。
  /// 支持占位符 `{title}`、`{artist}`、`{songId}`。
  Future<String> getCustomApiTemplate() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getString(_prefCustomApiTemplateKey) ?? '').trim();
    } catch (_) {
      return '';
    }
  }

  Future<void> setCustomApiTemplate(String template) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefCustomApiTemplateKey, template.trim());
      clearTransientCache();
    } catch (e) {
      debugPrint('保存自定义音乐 API 失败: $e');
    }
  }

  /// 确保已从本地加载网易云版本匹配偏好（完整版 / Game Ver）。
  Future<NeteaseVersionPreference> ensureVersionPreferenceLoaded() async {
    if (_versionPreferenceLoaded) return versionPreference.value;
    _versionPreferenceLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_prefNeteaseVersionKey);
      versionPreference.value = NeteaseVersionPreference.fromStorage(saved);
    } catch (e) {
      debugPrint('读取网易云版本偏好失败: $e');
    }
    return versionPreference.value;
  }

  /// 设置并持久化网易云版本匹配偏好，并清空内存直链缓存以按新偏好重新匹配。
  Future<void> setVersionPreference(NeteaseVersionPreference preference) async {
    _versionPreferenceLoaded = true;
    versionPreference.value = preference;
    clearTransientCache();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefNeteaseVersionKey, preference.storageValue);
    } catch (e) {
      debugPrint('保存网易云版本偏好失败: $e');
    }
  }

  /// 判断候选题名/专辑是否带有 Game Ver / Game Size / TV Size / Short Ver 标识。
  static bool isGameVersionCandidate(String title, [String album = '']) {
    return _gameVerPattern.hasMatch(title) || _gameVerPattern.hasMatch(album);
  }

  /// 判断候选题名/专辑是否带有显式完整版（Full / Long / Extended）标识。
  static bool isFullVersionMarker(String title, [String album = '']) {
    return _fullVerPattern.hasMatch(title) || _fullVerPattern.hasMatch(album);
  }

  /// 根据用户的「完整版 / Game Ver」偏好计算候选分值加权。
  /// 当两种版本同时存在时，使偏好版本稳定排在第一位；仅存在单一版本时仍保持可回退命中。
  static double scoreVersionPreferenceAdjustment({
    required NeteaseVersionPreference preference,
    required String candidateTitle,
    String candidateAlbum = '',
    Duration? candidateDuration,
  }) {
    final isGameVer = isGameVersionCandidate(candidateTitle, candidateAlbum);
    final isExplicitFull =
        !isGameVer && isFullVersionMarker(candidateTitle, candidateAlbum);
    final durSec = candidateDuration?.inSeconds ?? 0;

    switch (preference) {
      case NeteaseVersionPreference.full:
        if (isGameVer) return -0.24;
        double bonus = isExplicitFull ? 0.14 : 0.0;
        if (durSec >= 180) {
          bonus += 0.12;
        } else if (durSec >= 150) {
          bonus += 0.07;
        }
        return bonus;
      case NeteaseVersionPreference.gameVer:
        if (isGameVer) {
          final durBoost = (durSec >= 75 && durSec <= 165) ? 0.10 : 0.04;
          return 0.24 + durBoost;
        }
        double adj = isExplicitFull ? -0.14 : 0.0;
        if (durSec >= 80 && durSec <= 155) {
          adj += 0.10;
        } else if (durSec >= 185) {
          adj -= 0.08;
        }
        return adj;
    }
  }

  Future<Directory?> _getRefDir() async {
    if (kIsWeb) return null;
    if (_refCacheDir != null) return _refCacheDir;
    try {
      final base = await getApplicationSupportDirectory();
      final dir = Directory(p.join(base.path, 'full_audio_refs'));
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _refCacheDir = dir;
      return dir;
    } catch (e) {
      debugPrint('初始化完整版音源映射目录失败: $e');
      return null;
    }
  }

  Future<File?> _refFileFor(String songKey) async {
    final dir = await _getRefDir();
    if (dir == null) return null;
    return File(p.join(dir.path, '$songKey.json'));
  }

  Future<_PersistedFullSourceRef?> _readPersistedRef(String songKey) async {
    try {
      final file = await _refFileFor(songKey);
      if (file == null || !await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      return _PersistedFullSourceRef.fromJson(decoded);
    } catch (e) {
      debugPrint('读取完整版音源映射失败($songKey): $e');
      return null;
    }
  }

  Future<void> _savePersistedRef(
    String songKey,
    ResolvedFullAudioTrack track, {
    required String matchedPreference,
  }) async {
    try {
      final file = await _refFileFor(songKey);
      if (file == null) return;
      final ref = _PersistedFullSourceRef(
        provider: track.provider,
        providerLabel: track.providerLabel,
        title: track.title,
        artist: track.artist,
        durationMs: track.duration?.inMilliseconds,
        neteaseSongId: track.neteaseSongId,
        directUrl: track.provider == 'custom' ? track.uri.toString() : null,
        matchedPreference: matchedPreference,
      );
      await file.writeAsString(jsonEncode(ref.toJson()));
    } catch (e) {
      debugPrint('保存完整版音源映射失败($songKey): $e');
    }
  }

  /// 清除所有内存直链与不可用标记（用于用户登录/退出网易云账号或切换音质后立即生效）。
  void clearTransientCache() {
    _memoryCache.clear();
    _unavailableKeys.clear();
  }

  /// 清除某首歌缓存的完整版映射（例如播放失败或用户重新搜索时）。
  Future<void> invalidateForSong(Song song) async {
    final key = songKeyFor(song);
    _memoryCache.remove(key);
    _unavailableKeys.remove(key);
    try {
      final file = await _refFileFor(key);
      if (file != null && await file.exists()) {
        await file.delete();
      }
    } catch (e) {
      debugPrint('删除完整版音源映射失败($key): $e');
    }
  }

  /// 同步查看内存中未过期的完整版解析结果。
  ResolvedFullAudioTrack? peekValid(Song song) {
    final cached = _memoryCache[songKeyFor(song)];
    if (cached != null && !cached.isExpired) return cached;
    return null;
  }

  /// 解析指定曲目的完整版可播放音源；无可用完整版时返回 null（调用方自动回退落雪原版）。
  Future<ResolvedFullAudioTrack?> resolveFullAudio(
    Song song, {
    bool forceRefresh = false,
  }) {
    final key = songKeyFor(song);
    if (!forceRefresh) {
      final cached = _memoryCache[key];
      if (cached != null && !cached.isExpired) {
        return Future<ResolvedFullAudioTrack?>.value(cached);
      }
      if (_unavailableKeys.contains(key)) {
        return Future<ResolvedFullAudioTrack?>.value(null);
      }
    } else {
      _unavailableKeys.remove(key);
    }

    final existing = _inFlight[key];
    if (existing != null && !forceRefresh) {
      return existing;
    }

    final future = _resolveInternal(
      song,
      songKey: key,
      forceRefresh: forceRefresh,
    ).whenComplete(() {
      _inFlight.remove(key);
    });
    _inFlight[key] = future;
    return future;
  }

  Future<ResolvedFullAudioTrack?> _resolveInternal(
    Song song, {
    required String songKey,
    required bool forceRefresh,
  }) async {
    final currentPref = await ensureVersionPreferenceLoaded();
    final persisted = await _readPersistedRef(songKey);

    // 1. 先检查本地持久化映射：
    //    - 手动选定的映射 ('manual') 始终尊重；
    //    - 自动匹配的网易云映射若与当前版本偏好一致才直接复用，偏好变更则自动重匹。
    if (!forceRefresh && persisted != null) {
      final persistedPref = persisted.matchedPreference ?? 'full';
      final prefMatches =
          persisted.provider != 'netease' ||
          persistedPref == 'manual' ||
          persistedPref == currentPref.storageValue;
      if (prefMatches) {
        final hydrated = await _hydratePersistedRef(songKey, persisted);
        if (hydrated != null) {
          _memoryCache[songKey] = hydrated;
          return hydrated;
        }
      }
    }

    // 2. 自定义音乐 API（如果用户已配置）
    final customTrack = await _tryResolveFromCustomApi(song, songKey);
    if (customTrack != null) {
      _memoryCache[songKey] = customTrack;
      await _savePersistedRef(
        songKey,
        customTrack,
        matchedPreference: currentPref.storageValue,
      );
      return customTrack;
    }

    // 3. 网易云音乐（按用户完整版 / Game Ver 偏好匹配；已登录走 VIP 高音质直链）
    final neteaseTrack = await _tryResolveFromNetease(
      song,
      songKey,
      preference: currentPref,
    );
    if (neteaseTrack != null) {
      // 若本次匹配到的网易云 ID 与旧缓存不同（如完整版 ↔ Game Ver 切换），同步清掉旧歌词缓存
      if (persisted?.neteaseSongId != null &&
          persisted!.neteaseSongId != neteaseTrack.neteaseSongId) {
        await LyricsService.instance.clearCachedLyrics(song);
      }
      _memoryCache[songKey] = neteaseTrack;
      await _savePersistedRef(
        songKey,
        neteaseTrack,
        matchedPreference: currentPref.storageValue,
      );
      return neteaseTrack;
    }

    _unavailableKeys.add(songKey);
    return null;
  }

  Future<ResolvedFullAudioTrack?> _hydratePersistedRef(
    String songKey,
    _PersistedFullSourceRef ref,
  ) async {
    if (ref.provider == 'netease' &&
        ref.neteaseSongId != null &&
        ref.neteaseSongId!.isNotEmpty) {
      final duration = ref.durationMs != null
          ? Duration(milliseconds: ref.durationMs!)
          : null;
      final verified = await _resolveNeteasePlayableUrl(
        ref.neteaseSongId!,
        expectedDuration: duration,
        isGameVer: isGameVersionCandidate(ref.title),
      );
      if (verified != null) {
        return ResolvedFullAudioTrack(
          songKey: songKey,
          provider: 'netease',
          providerLabel: verified.providerLabel,
          uri: verified.uri,
          headers: const {
            'User-Agent': _browserUa,
            'Referer': 'https://music.163.com/',
          },
          title: ref.title,
          artist: ref.artist,
          duration: verified.duration ?? duration,
          neteaseSongId: ref.neteaseSongId,
          resolvedAt: DateTime.now(),
        );
      }
    }

    if (ref.provider == 'custom' &&
        ref.directUrl != null &&
        ref.directUrl!.isNotEmpty) {
      final uri = Uri.tryParse(ref.directUrl!);
      if (uri != null) {
        return ResolvedFullAudioTrack(
          songKey: songKey,
          provider: 'custom',
          providerLabel: '自定义完整版',
          uri: uri,
          title: ref.title,
          artist: ref.artist,
          duration: ref.durationMs != null
              ? Duration(milliseconds: ref.durationMs!)
              : null,
          resolvedAt: DateTime.now(),
        );
      }
    }

    return null;
  }

  /// 搜索网易云音源候选列表（按当前版本偏好排序）。
  Future<List<FullAudioCandidate>> searchCandidates(
    Song song, {
    String? customQuery,
  }) async {
    final pref = await ensureVersionPreferenceLoaded();
    final query = (customQuery ?? '').trim();
    return _searchNeteaseFullCandidates(
      song,
      preference: pref,
      customQuery: query.isEmpty ? null : query,
    );
  }

  /// 应用用户手动选中的完整版/Game Ver 候选。
  Future<ResolvedFullAudioTrack?> applyCandidate(
    Song song,
    FullAudioCandidate candidate,
  ) async {
    final songKey = songKeyFor(song);
    if (candidate.provider != 'netease') return null;

    final prevNeteaseId =
        _memoryCache[songKey]?.neteaseSongId ??
        (await _readPersistedRef(songKey))?.neteaseSongId;

    final verified = await _resolveNeteasePlayableUrl(
      candidate.id,
      expectedDuration: candidate.duration,
      isGameVer: isGameVersionCandidate(candidate.title, candidate.album),
    );
    if (verified == null) return null;

    final resolved = ResolvedFullAudioTrack(
      songKey: songKey,
      provider: 'netease',
      providerLabel: verified.providerLabel,
      uri: verified.uri,
      headers: const {
        'User-Agent': _browserUa,
        'Referer': 'https://music.163.com/',
      },
      title: candidate.title,
      artist: candidate.artist,
      duration: verified.duration ?? candidate.duration,
      neteaseSongId: candidate.id,
      resolvedAt: DateTime.now(),
    );

    if (prevNeteaseId != null && prevNeteaseId != candidate.id) {
      await LyricsService.instance.clearCachedLyrics(song);
    }

    _unavailableKeys.remove(songKey);
    _memoryCache[songKey] = resolved;
    await _savePersistedRef(songKey, resolved, matchedPreference: 'manual');
    return resolved;
  }

  // ==================== 1. 自定义音乐 API ====================

  Future<ResolvedFullAudioTrack?> _tryResolveFromCustomApi(
    Song song,
    String songKey,
  ) async {
    final template = await getCustomApiTemplate();
    if (template.isEmpty) return null;

    final requestUrl = buildCustomApiUrl(
      template: template,
      title: song.title,
      artist: song.artist,
      songId: songKey,
    );
    if (requestUrl == null) return null;

    try {
      final response = await _dio.get<String>(requestUrl);
      final body = response.data?.trim() ?? '';
      if (response.statusCode != 200 || body.isEmpty) return null;

      final parsed = parseCustomApiResponse(body);
      if (parsed == null) return null;
      final uri = Uri.tryParse(parsed.url);
      if (uri == null || !uri.hasScheme) return null;

      return ResolvedFullAudioTrack(
        songKey: songKey,
        provider: 'custom',
        providerLabel: '自定义完整版',
        uri: uri,
        title: parsed.title ?? song.title,
        artist: parsed.artist ?? song.artist,
        duration: parsed.duration,
        inlineLrc: parsed.lrc,
        resolvedAt: DateTime.now(),
      );
    } catch (e) {
      debugPrint('自定义音乐 API 解析失败($requestUrl): $e');
      return null;
    }
  }

  @visibleForTesting
  static String? buildCustomApiUrl({
    required String template,
    required String title,
    required String artist,
    required String songId,
  }) {
    final trimmed = template.trim();
    if (trimmed.isEmpty) return null;
    final hasPlaceholders =
        trimmed.contains('{title}') ||
        trimmed.contains('{artist}') ||
        trimmed.contains('{songId}');
    if (hasPlaceholders) {
      return trimmed
          .replaceAll('{title}', Uri.encodeQueryComponent(title))
          .replaceAll('{artist}', Uri.encodeQueryComponent(artist))
          .replaceAll('{songId}', Uri.encodeQueryComponent(songId));
    }
    final sep = trimmed.contains('?') ? '&' : '?';
    return '$trimmed${sep}title=${Uri.encodeQueryComponent(title)}'
        '&artist=${Uri.encodeQueryComponent(artist)}'
        '&id=${Uri.encodeQueryComponent(songId)}';
  }

  @visibleForTesting
  static ({
    String url,
    String? title,
    String? artist,
    String? lrc,
    Duration? duration,
  })?
  parseCustomApiResponse(String body) {
    try {
      final decoded = jsonDecode(body);
      Map<String, dynamic>? target;
      if (decoded is Map<String, dynamic>) {
        if (decoded['url'] != null) {
          target = decoded;
        } else if (decoded['data'] is Map<String, dynamic>) {
          target = decoded['data'] as Map<String, dynamic>;
        } else if (decoded['data'] is List &&
            (decoded['data'] as List).isNotEmpty &&
            (decoded['data'] as List).first is Map<String, dynamic>) {
          target = (decoded['data'] as List).first as Map<String, dynamic>;
        }
      } else if (decoded is List &&
          decoded.isNotEmpty &&
          decoded.first is Map<String, dynamic>) {
        target = decoded.first as Map<String, dynamic>;
      }
      if (target == null) return null;
      final url = target['url']?.toString().trim() ?? '';
      if (url.isEmpty) return null;

      Duration? duration;
      final durNum = target['duration'] as num?;
      if (durNum != null && durNum > 0) {
        duration = durNum > 10000
            ? Duration(milliseconds: durNum.round())
            : Duration(seconds: durNum.round());
      }
      return (
        url: url,
        title: target['title']?.toString() ?? target['name']?.toString(),
        artist: target['artist']?.toString() ?? target['author']?.toString(),
        lrc: target['lrc']?.toString() ?? target['lyric']?.toString(),
        duration: duration,
      );
    } catch (_) {
      return null;
    }
  }

  // ==================== 2. 网易云音乐完整版 ====================

  Future<ResolvedFullAudioTrack?> _tryResolveFromNetease(
    Song song,
    String songKey, {
    required NeteaseVersionPreference preference,
  }) async {
    final candidates = await _searchNeteaseFullCandidates(
      song,
      preference: preference,
    );
    if (candidates.isEmpty) return null;

    // 最多验证前 4 个高置信度候选；提高门槛到 0.62 杜绝同名错配，宁缺毋滥
    for (final candidate in candidates.take(4)) {
      if (candidate.score < 0.62) break;
      final verified = await _resolveNeteasePlayableUrl(
        candidate.id,
        expectedDuration: candidate.duration,
        isGameVer: isGameVersionCandidate(candidate.title, candidate.album),
      );
      if (verified != null) {
        return ResolvedFullAudioTrack(
          songKey: songKey,
          provider: 'netease',
          providerLabel: verified.providerLabel,
          uri: verified.uri,
          headers: const {
            'User-Agent': _browserUa,
            'Referer': 'https://music.163.com/',
          },
          title: candidate.title,
          artist: candidate.artist,
          duration: verified.duration ?? candidate.duration,
          neteaseSongId: candidate.id,
          resolvedAt: DateTime.now(),
        );
      }
    }
    return null;
  }

  /// 解析网易云可播放直链：
  /// 1. 若用户已登录网易云账号，优先调用官方 `eapi/song/enhance/player/url/v1`（支持 VIP 高音质）；
  /// 2. 未登录或接口不可用时，回退至公开免费外链并执行防 30s 试听校验。
  Future<({Uri uri, String providerLabel, Duration? duration})?>
  _resolveNeteasePlayableUrl(
    String neteaseSongId, {
    Duration? expectedDuration,
    bool isGameVer = false,
  }) async {
    await NeteaseAccountService.instance.ensureInitialized();
    if (NeteaseAccountService.instance.isLoggedIn) {
      final vipResult = await NeteaseAccountService.instance.fetchSongUrl(
        neteaseSongId,
      );
      if (vipResult != null) {
        if (vipResult.isTrial) {
          debugPrint('网易云歌曲 $neteaseSongId 当前账号仅支持试听，跳过并回退舞萌原版');
          return null;
        }
        final qualityTag = NeteaseAccountService.qualityDisplayTag(
          vipResult.level,
        );
        return (
          uri: vipResult.url,
          providerLabel: isGameVer
              ? '网易云 Game'
              : '网易云 · $qualityTag',
          duration: vipResult.duration ?? expectedDuration,
        );
      }
    }

    final freeUri = await _verifyNeteaseFreeMp3(
      neteaseSongId,
      expectedDuration: expectedDuration,
    );
    if (freeUri == null) return null;
    return (
      uri: freeUri,
      providerLabel: isGameVer ? '网易云 Game' : '网易云完整版',
      duration: expectedDuration,
    );
  }

  Future<List<FullAudioCandidate>> _searchNeteaseFullCandidates(
    Song song, {
    required NeteaseVersionPreference preference,
    String? customQuery,
  }) async {
    final candidates = await LyricsService.instance.searchCandidates(
      song,
      customQuery: customQuery,
      includeLrclibFallback: false,
    );

    final Map<String, FullAudioCandidate> dedup = <String, FullAudioCandidate>{};
    for (final c in candidates) {
      if (c.source != 'netease') continue;
      final prefAdj = scoreVersionPreferenceAdjustment(
        preference: preference,
        candidateTitle: c.title,
        candidateAlbum: c.album,
        candidateDuration: c.duration,
      );
      final candidate = FullAudioCandidate(
        id: c.id,
        provider: 'netease',
        providerLabel: c.sourceLabel,
        title: c.title,
        artist: c.artist,
        album: c.album,
        duration: c.duration,
        score: c.score + prefAdj,
      );
      final prev = dedup[c.id];
      if (prev == null || candidate.score > prev.score) {
        dedup[c.id] = candidate;
      }
    }

    // 偏好 Game Ver 且首轮常规搜索未命中任何明确 Game Ver 候选时，追加一次定向检索
    final hasGameVerHit = dedup.values.any(
      (c) => c.score >= 0.62 && isGameVersionCandidate(c.title, c.album),
    );
    if (customQuery == null &&
        preference == NeteaseVersionPreference.gameVer &&
        !hasGameVerHit) {
      final extraQuery = '${song.title.trim()} Game Ver'.trim();
      final extraItems = await NeteaseAccountService.instance.cloudSearchSongs(
        extraQuery,
        limit: 10,
      );
      for (final item in extraItems) {
        final baseScore = LyricsService.scoreCandidate(
          targetTitle: song.title,
          targetArtist: song.artist,
          candidateTitle: item.title,
          candidateArtist: item.artistDisplay,
          candidateArtistParts: [...item.artistNames, ...item.artistAliases],
          candidateSongAliases: item.songAliases,
          candidateDuration: item.duration,
          strictArtistCheck: true,
          sourceBonus: 0.08,
        );
        final prefAdj = scoreVersionPreferenceAdjustment(
          preference: preference,
          candidateTitle: item.title,
          candidateAlbum: item.album,
          candidateDuration: item.duration,
        );
        final candidate = FullAudioCandidate(
          id: item.id,
          provider: 'netease',
          providerLabel: item.isVipTrack ? '网易云 · VIP' : '网易云音乐',
          title: item.title,
          artist: item.artistDisplay,
          album: item.album,
          duration: item.duration,
          score: baseScore + prefAdj,
        );
        final prev = dedup[item.id];
        if (prev == null || candidate.score > prev.score) {
          dedup[item.id] = candidate;
        }
      }
    }

    final list = dedup.values.toList()
      ..sort((a, b) => b.score.compareTo(a.score));
    return list;
  }

  /// 校验网易云外链是否为真实完整版 MP3（排除 404 HTML 页和 30 秒 VIP 试听）。
  Future<Uri?> _verifyNeteaseFreeMp3(
    String neteaseSongId, {
    Duration? expectedDuration,
  }) async {
    final outerUrl =
        'https://music.163.com/song/media/outer/url?id=$neteaseSongId.mp3';
    try {
      final response = await _dio.get<List<int>>(
        outerUrl,
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: true,
          maxRedirects: 5,
          validateStatus: (code) => code != null && code < 500,
          headers: const {
            'User-Agent': _browserUa,
            'Referer': 'https://music.163.com/',
            'Range': 'bytes=0-1023',
          },
        ),
      );

      final status = response.statusCode ?? 0;
      if (status != 200 && status != 206) return null;

      final finalUri = response.realUri;
      if (finalUri.path.contains('404')) return null;

      final contentType =
          (response.headers.value('content-type') ?? '').toLowerCase();
      final isAudio =
          contentType.contains('audio/') ||
          contentType.contains('octet-stream') ||
          finalUri.path.toLowerCase().endsWith('.mp3') ||
          finalUri.path.toLowerCase().endsWith('.m4a');
      if (!isAudio || contentType.contains('text/html')) return null;

      int? totalBytes;
      final contentRange = response.headers.value('content-range');
      if (contentRange != null) {
        final match = RegExp(r'/(\d+)$').firstMatch(contentRange);
        if (match != null) {
          totalBytes = int.tryParse(match.group(1) ?? '');
        }
      }
      totalBytes ??= int.tryParse(
        response.headers.value('content-length') ?? '',
      );

      if (totalBytes != null &&
          !isLikelyFullMp3Size(totalBytes, expectedDuration)) {
        debugPrint(
          '网易云歌曲 $neteaseSongId 疑似 VIP 试听片段($totalBytes bytes)，跳过并回退舞萌原版',
        );
        return null;
      }

      return finalUri;
    } catch (e) {
      debugPrint('校验网易云直链失败($neteaseSongId): $e');
      return null;
    }
  }

  /// 判断 MP3 字节大小是否合理对应完整曲目而非 30 秒 VIP 试听片段。
  @visibleForTesting
  static bool isLikelyFullMp3Size(int totalBytes, Duration? expectedDuration) {
    if (totalBytes < 650 * 1024) return false;
    if (expectedDuration != null && expectedDuration.inSeconds >= 100) {
      final minExpected = (expectedDuration.inSeconds * 7100).round();
      if (totalBytes < minExpected) return false;
    }
    return true;
  }
}
