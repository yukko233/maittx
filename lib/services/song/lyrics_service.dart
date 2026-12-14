import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:maittx/models/lyrics.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/services/song/netease_account_service.dart';
import 'package:maittx/services/song/song_parser_service.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 多源歌词获取、打分匹配与本地持久化服务。
///
/// 优先级：
/// L0: 本地缓存 / 用户校准或导入的歌词
/// L1: 可选静态 Game Size LRC 源（预留扩展）
/// L2: 网易云音乐公开接口（国内直连主源，覆盖日语/VOCALOID/东方/音游曲且含中文翻译）
/// L3: LRCLIB（短超时备选兜底，防止国内网络访问 Cloudflare 卡顿）
class LyricsService {
  LyricsService._();

  static final LyricsService instance = LyricsService._();

  static const String _prefShowTranslationKey = 'music_lyrics_show_translation';
  static const String _prefStaticLrcBaseUrlKey = 'music_lyrics_static_base_url';
  static const int _maxMemoryCache = 120;

  final Dio _neteaseDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 6),
      headers: const {
        'User-Agent':
            'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36',
        'Referer': 'https://music.163.com/',
      },
      responseType: ResponseType.plain,
    ),
  );

  final Dio _lrclibDio = Dio(
    BaseOptions(
      connectTimeout: const Duration(milliseconds: 3500),
      receiveTimeout: const Duration(milliseconds: 4500),
      headers: const {
        'User-Agent': 'maittx-flutter/1.0 (https://github.com/maittx)',
      },
      responseType: ResponseType.plain,
    ),
  );

  final Map<String, LyricsDocument?> _memoryCache = <String, LyricsDocument?>{};
  final Map<String, Future<LyricsDocument?>> _inFlight =
      <String, Future<LyricsDocument?>>{};
  Directory? _cacheDir;

  /// 获取规范化的歌曲歌词索引键（同曲 SD/DX 共用一份歌词与校准数据）。
  static String songKeyFor(Song song) {
    final normalized = SongParserService.normalizeSongIdForLxns(
      song.id,
      song.gameVersion,
    );
    return normalized.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
  }

  Future<bool> getShowTranslationPreference() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_prefShowTranslationKey) ?? true;
    } catch (_) {
      return true;
    }
  }

  Future<void> setShowTranslationPreference(bool show) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_prefShowTranslationKey, show);
    } catch (e) {
      debugPrint('保存翻译显示偏好失败: $e');
    }
  }

  /// 获取可选 L1 静态 Game Size LRC 仓库地址（未配置时返回空字符串）。
  Future<String> getStaticLrcBaseUrl() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getString(_prefStaticLrcBaseUrlKey) ?? '').trim();
    } catch (_) {
      return '';
    }
  }

  Future<void> setStaticLrcBaseUrl(String baseUrl) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefStaticLrcBaseUrlKey, baseUrl.trim());
    } catch (e) {
      debugPrint('保存静态歌词源地址失败: $e');
    }
  }

  Future<Directory?> _getCacheDirectory() async {
    if (kIsWeb) return null;
    if (_cacheDir != null) return _cacheDir;
    try {
      final base = await getApplicationSupportDirectory();
      final dir = Directory(p.join(base.path, 'lyrics_cache'));
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      _cacheDir = dir;
      return dir;
    } catch (e) {
      debugPrint('初始化歌词缓存目录失败: $e');
      return null;
    }
  }

  Future<File?> _cacheFileFor(String songKey) async {
    final dir = await _getCacheDirectory();
    if (dir == null) return null;
    return File(p.join(dir.path, '$songKey.json'));
  }

  void _putMemoryCache(String key, LyricsDocument? doc) {
    if (_memoryCache.length >= _maxMemoryCache) {
      _memoryCache.remove(_memoryCache.keys.first);
    }
    _memoryCache[key] = doc;
  }

  /// 同步查看内存缓存。
  LyricsDocument? peekCached(Song song) => _memoryCache[songKeyFor(song)];

  Future<LyricsDocument?> _readDiskCache(String songKey) async {
    try {
      final file = await _cacheFileFor(songKey);
      if (file == null || !await file.exists()) return null;
      final content = await file.readAsString();
      final decoded = jsonDecode(content);
      if (decoded is! Map<String, dynamic>) return null;
      return LyricsDocument.fromJson(decoded);
    } catch (e) {
      debugPrint('读取本地歌词缓存失败($songKey): $e');
      return null;
    }
  }

  Future<void> saveDocument(LyricsDocument document) async {
    _putMemoryCache(document.songKey, document);
    try {
      final file = await _cacheFileFor(document.songKey);
      if (file != null) {
        await file.writeAsString(document.toJsonString());
      }
    } catch (e) {
      debugPrint('写入本地歌词缓存失败(${document.songKey}): $e');
    }
  }

  Future<void> clearCachedLyrics(Song song) async {
    final key = songKeyFor(song);
    _memoryCache.remove(key);
    try {
      final file = await _cacheFileFor(key);
      if (file != null && await file.exists()) {
        await file.delete();
      }
    } catch (e) {
      debugPrint('删除本地歌词缓存失败($key): $e');
    }
  }

  /// 加载指定完整版歌曲歌词：
  /// L0 本地缓存 -> 自定义源内联 LRC -> 网易云精确 ID 直拉 -> L1 静态源 -> L2 网易云搜索 -> L3 LRCLIB 备选。
  Future<LyricsDocument?> getLyrics(
    Song song, {
    Duration? trackDuration,
    String? preferredNeteaseId,
    String? inlineLrc,
    bool forceRefresh = false,
  }) {
    final key = songKeyFor(song);
    if (!forceRefresh && _memoryCache.containsKey(key)) {
      return Future<LyricsDocument?>.value(_memoryCache[key]);
    }

    final existing = _inFlight[key];
    if (existing != null && !forceRefresh) {
      return existing;
    }

    final future = _fetchLyricsInternal(
      song,
      songKey: key,
      trackDuration: trackDuration,
      preferredNeteaseId: preferredNeteaseId,
      inlineLrc: inlineLrc,
      forceRefresh: forceRefresh,
    ).whenComplete(() {
      _inFlight.remove(key);
    });
    _inFlight[key] = future;
    return future;
  }

  Future<LyricsDocument?> _fetchLyricsInternal(
    Song song, {
    required String songKey,
    Duration? trackDuration,
    String? preferredNeteaseId,
    String? inlineLrc,
    required bool forceRefresh,
  }) async {
    // L0: 本地持久化缓存（含用户偏移、纯音乐标记、自定义导入）
    if (!forceRefresh) {
      final cached = await _readDiskCache(songKey);
      if (cached != null) {
        _putMemoryCache(songKey, cached);
        return cached;
      }
    }

    // 自定义音源随响应直接附带 LRC 时直接使用
    if (inlineLrc != null && inlineLrc.trim().isNotEmpty) {
      final inlineDoc = LrcParser.buildDocument(
        songKey: songKey,
        source: '自定义音源',
        sourceTitle: song.title,
        sourceArtist: song.artist,
        sourceDuration: trackDuration,
        rawLrc: inlineLrc,
      );
      if (inlineDoc.hasLyrics || inlineDoc.isInstrumental) {
        await saveDocument(inlineDoc);
        return inlineDoc;
      }
    }

    // 若完整版音频直接来自网易云，则使用同一个网易云 ID 精准拉取 100% 对齐的双语歌词
    if (preferredNeteaseId != null && preferredNeteaseId.isNotEmpty) {
      final exact = await _fetchNeteaseLyricDetail(preferredNeteaseId);
      if (exact != null) {
        final exactDoc = LrcParser.buildDocument(
          songKey: songKey,
          source: '网易云音乐（同源精准）',
          sourceTitle: song.title,
          sourceArtist: song.artist,
          sourceDuration: trackDuration,
          rawLrc: exact.lrc,
          translatedLrc: exact.tlyric,
          isInstrumental: exact.isInstrumental,
        );
        if (exactDoc.hasLyrics || exactDoc.isInstrumental) {
          await saveDocument(exactDoc);
          return exactDoc;
        }
      }
    }

    // L1: 可选静态 LRC 仓库（预留）
    final staticDoc = await _tryFetchStaticLrc(song, songKey);
    if (staticDoc != null) {
      await saveDocument(staticDoc);
      return staticDoc;
    }

    // L2: 网易云音乐（主源，国内直连稳定且自带中文翻译）
    final neteaseDoc = await _fetchBestFromNetease(
      song,
      songKey: songKey,
      trackDuration: trackDuration,
    );
    if (neteaseDoc != null) {
      await saveDocument(neteaseDoc);
      return neteaseDoc;
    }

    // L3: LRCLIB（短超时备选兜底）
    final lrclibDoc = await _fetchBestFromLrclib(
      song,
      songKey: songKey,
      trackDuration: trackDuration,
    );
    if (lrclibDoc != null) {
      await saveDocument(lrclibDoc);
      return lrclibDoc;
    }

    // 本次未找到：仅缓存 null 在内存，不写磁盘，避免断网时把失败永久固化
    _putMemoryCache(songKey, null);
    return null;
  }

  Future<LyricsDocument?> _tryFetchStaticLrc(Song song, String songKey) async {
    final baseUrl = await getStaticLrcBaseUrl();
    if (baseUrl.isEmpty) return null;
    final cleanBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    final url = '$cleanBase/$songKey.lrc';
    try {
      final response = await _neteaseDio.get<String>(url);
      final body = response.data?.trim() ?? '';
      if (response.statusCode == 200 && body.isNotEmpty) {
        final doc = LrcParser.buildDocument(
          songKey: songKey,
          source: '静态曲库',
          sourceTitle: song.title,
          sourceArtist: song.artist,
          rawLrc: body,
        );
        if (doc.hasLyrics || doc.isInstrumental) {
          return doc;
        }
      }
    } catch (e) {
      debugPrint('静态 LRC 源未命中($url): $e');
    }
    return null;
  }

  /// 手动搜索多源候选歌词列表（优先返回网易云，随后附带 LRCLIB 备选）。
  Future<List<LyricsCandidate>> searchCandidates(
    Song song, {
    String? customQuery,
    Duration? trackDuration,
    bool includeLrclibFallback = true,
  }) async {
    final query = (customQuery ?? '').trim();
    final neteaseFuture = _searchNeteaseCandidates(
      song,
      customQuery: query.isEmpty ? null : query,
      trackDuration: trackDuration,
    );
    final lrclibFuture = includeLrclibFallback
        ? _searchLrclibCandidates(
            song,
            customQuery: query.isEmpty ? null : query,
            trackDuration: trackDuration,
          )
        : Future<List<LyricsCandidate>>.value(const []);

    final results = await Future.wait<List<LyricsCandidate>>([
      neteaseFuture,
      lrclibFuture,
    ]);

    final combined = <LyricsCandidate>[
      ...results[0],
      ...results[1],
    ]..sort((a, b) => b.score.compareTo(a.score));

    return combined;
  }

  /// 应用用户选中的候选歌词并持久化。
  Future<LyricsDocument?> applyCandidate(
    Song song,
    LyricsCandidate candidate,
  ) async {
    final songKey = songKeyFor(song);
    if (candidate.source == 'netease') {
      final fetched = await _fetchNeteaseLyricDetail(candidate.id);
      if (fetched == null) return null;
      final doc = LrcParser.buildDocument(
        songKey: songKey,
        source: '网易云音乐',
        sourceTitle: candidate.title,
        sourceArtist: candidate.artist,
        sourceDuration: candidate.duration,
        rawLrc: fetched.lrc,
        translatedLrc: fetched.tlyric,
        isInstrumental: fetched.isInstrumental,
      );
      await saveDocument(doc);
      return doc;
    }

    final doc = LrcParser.buildDocument(
      songKey: songKey,
      source: candidate.sourceLabel,
      sourceTitle: candidate.title,
      sourceArtist: candidate.artist,
      sourceDuration: candidate.duration,
      rawLrc: candidate.syncedLrc,
      translatedLrc: candidate.translatedLrc,
      plainLyrics: candidate.plainLyrics,
      isInstrumental: candidate.isInstrumental,
    );
    await saveDocument(doc);
    return doc;
  }

  /// 手动导入本地 / 剪贴板 LRC 文本。
  Future<LyricsDocument> importCustomLrc(
    Song song, {
    required String rawLrc,
    String? translatedLrc,
  }) async {
    final doc = LrcParser.buildDocument(
      songKey: songKeyFor(song),
      source: '自定义导入',
      sourceTitle: song.title,
      sourceArtist: song.artist,
      rawLrc: rawLrc,
      translatedLrc: translatedLrc,
    );
    await saveDocument(doc);
    return doc;
  }

  /// 标记为纯音乐，持久化后不再自动搜索。
  Future<LyricsDocument> markAsInstrumental(Song song) async {
    final doc = LyricsDocument(
      songKey: songKeyFor(song),
      source: '手动标记',
      sourceTitle: song.title,
      sourceArtist: song.artist,
      lines: const [],
      isInstrumental: true,
      isSynced: false,
    );
    await saveDocument(doc);
    return doc;
  }

  // ==================== 网易云音乐（主源） ====================

  Future<LyricsDocument?> _fetchBestFromNetease(
    Song song, {
    required String songKey,
    Duration? trackDuration,
  }) async {
    final candidates = await _searchNeteaseCandidates(
      song,
      trackDuration: trackDuration,
    );
    if (candidates.isEmpty) return null;

    // 尝试前 3 个高置信度候选，防止第一首无歌词或空歌词
    for (final candidate in candidates.take(3)) {
      if (candidate.score < 0.48) break;
      final detail = await _fetchNeteaseLyricDetail(candidate.id);
      if (detail == null) continue;
      final doc = LrcParser.buildDocument(
        songKey: songKey,
        source: '网易云音乐',
        sourceTitle: candidate.title,
        sourceArtist: candidate.artist,
        sourceDuration: candidate.duration,
        rawLrc: detail.lrc,
        translatedLrc: detail.tlyric,
        isInstrumental: detail.isInstrumental,
      );
      if (doc.hasLyrics || doc.isInstrumental) {
        return doc;
      }
    }
    return null;
  }

  Future<List<LyricsCandidate>> _searchNeteaseCandidates(
    Song song, {
    String? customQuery,
    Duration? trackDuration,
  }) async {
    final isManualQuery = customQuery != null && customQuery.trim().isNotEmpty;
    final queries = <String>[];
    if (isManualQuery) {
      queries.add(customQuery.trim());
    } else {
      final cleanTitle = _cleanTitle(song.title);
      final primaryArtist = _extractPrimaryArtist(song.artist);
      if (primaryArtist.isNotEmpty) {
        queries.add('$cleanTitle $primaryArtist');
      }
      if (cleanTitle.isNotEmpty && !queries.contains(cleanTitle)) {
        queries.add(cleanTitle);
      }
    }

    final Map<String, LyricsCandidate> dedup = <String, LyricsCandidate>{};

    for (final q in queries) {
      final items = await NeteaseAccountService.instance.cloudSearchSongs(
        q,
        limit: isManualQuery ? 20 : 15,
      );
      if (items.isEmpty) continue;

      for (int rank = 0; rank < items.length; rank++) {
        final item = items[rank];
        final rankBonus = isManualQuery ? (0.12 - rank * 0.005).clamp(0.0, 0.12) : 0.0;
        final score = scoreCandidate(
          targetTitle: isManualQuery ? customQuery : song.title,
          targetArtist: isManualQuery ? '' : song.artist,
          candidateTitle: item.title,
          candidateArtist: item.artistDisplay,
          candidateArtistParts: [...item.artistNames, ...item.artistAliases],
          candidateSongAliases: item.songAliases,
          targetDuration: trackDuration,
          candidateDuration: item.duration,
          strictArtistCheck: !isManualQuery,
          sourceBonus: 0.08 + rankBonus,
        );

        final candidate = LyricsCandidate(
          id: item.id,
          title: item.title,
          artist: item.artistDisplay,
          album: item.album,
          duration: item.duration,
          source: 'netease',
          sourceLabel: item.isVipTrack ? '网易云 · VIP' : '网易云音乐',
          score: score,
        );

        final prev = dedup[item.id];
        if (prev == null || candidate.score > prev.score) {
          dedup[item.id] = candidate;
        }
      }

      // 首轮带曲师搜索已命中极高分候选，无需再发第二次请求
      if (!isManualQuery && dedup.values.any((c) => c.score >= 0.92)) {
        break;
      }
    }

    final list = dedup.values.toList()
      ..sort((a, b) => b.score.compareTo(a.score));
    return list;
  }

  Future<({String? lrc, String? tlyric, bool isInstrumental})?>
  _fetchNeteaseLyricDetail(String songId) async {
    return NeteaseAccountService.instance.fetchSongLyric(songId);
  }

  // ==================== LRCLIB（短超时备选源） ====================

  Future<LyricsDocument?> _fetchBestFromLrclib(
    Song song, {
    required String songKey,
    Duration? trackDuration,
  }) async {
    final candidates = await _searchLrclibCandidates(
      song,
      trackDuration: trackDuration,
    );
    if (candidates.isEmpty) return null;

    final best = candidates.first;
    if (best.score < 0.50) return null;

    final doc = LrcParser.buildDocument(
      songKey: songKey,
      source: 'LRCLIB',
      sourceTitle: best.title,
      sourceArtist: best.artist,
      sourceDuration: best.duration,
      rawLrc: best.syncedLrc,
      plainLyrics: best.plainLyrics,
      isInstrumental: best.isInstrumental,
    );
    if (doc.hasLyrics || doc.isInstrumental) {
      return doc;
    }
    return null;
  }

  Future<List<LyricsCandidate>> _searchLrclibCandidates(
    Song song, {
    String? customQuery,
    Duration? trackDuration,
  }) async {
    final query = (customQuery ?? _cleanTitle(song.title)).trim();
    if (query.isEmpty) return const [];

    try {
      final response = await _lrclibDio.get<String>(
        'https://lrclib.net/api/search',
        queryParameters: {'q': query},
      );
      final rawBody = response.data;
      if (rawBody == null || rawBody.isEmpty) return const [];
      final decoded = jsonDecode(rawBody);
      if (decoded is! List) return const [];

      final List<LyricsCandidate> candidates = <LyricsCandidate>[];
      for (final item in decoded.whereType<Map<String, dynamic>>()) {
        final id = item['id']?.toString() ?? '';
        final title = item['trackName']?.toString() ?? '';
        final artist = item['artistName']?.toString() ?? '';
        final album = item['albumName']?.toString() ?? '';
        final durationSec = (item['duration'] as num?)?.toDouble();
        final duration = durationSec != null && durationSec > 0
            ? Duration(milliseconds: (durationSec * 1000).round())
            : null;
        final instrumental = item['instrumental'] == true;
        final synced = item['syncedLyrics']?.toString();
        final plain = item['plainLyrics']?.toString();

        if (!instrumental &&
            (synced == null || synced.trim().isEmpty) &&
            (plain == null || plain.trim().isEmpty)) {
          continue;
        }

        final score = scoreCandidate(
          targetTitle: customQuery ?? song.title,
          targetArtist: customQuery != null ? '' : song.artist,
          candidateTitle: title,
          candidateArtist: artist,
          targetDuration: trackDuration,
          candidateDuration: duration,
          sourceBonus: synced != null && synced.trim().isNotEmpty ? 0.04 : -0.08,
        );

        candidates.add(
          LyricsCandidate(
            id: id,
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            source: 'lrclib',
            sourceLabel: 'LRCLIB (备选)',
            isInstrumental: instrumental,
            syncedLrc: synced,
            plainLyrics: plain,
            score: score,
          ),
        );
      }

      candidates.sort((a, b) => b.score.compareTo(a.score));
      return candidates.take(8).toList();
    } catch (e) {
      debugPrint('LRCLIB 备选源不可用或超时($query): $e');
      return const [];
    }
  }

  // ==================== 匹配打分与字符串标准化 ====================

  static String _cleanTitle(String raw) {
    var s = raw.trim();
    // 去掉常见的曲库括号版本后缀，便于检索到原曲与剪裁版
    s = s.replaceAll(
      RegExp(
        r'[\(（\[【][^\)）\]】]*(?:tv\s*(?:size|ver\.?)|game\s*(?:size|ver\.?|version|edit)|short|full|long\s*ver|ver\.|version|edit|feat\.|ゲームサイズ|游戏版)[^\)）\]】]*[\)）\]】]',
        caseSensitive: false,
      ),
      '',
    );
    return s.trim().isEmpty ? raw.trim() : s.trim();
  }

  static String _extractPrimaryArtist(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == '未知艺术家') return '';
    // 取主创曲师（去掉 feat. / × / / 后的长联名，防止搜索引擎过度苛刻返回 0 条）
    final split = trimmed.split(
      RegExp(r'\s*(?:feat\.|ft\.|×|\/|、|,|&|\+)\s*', caseSensitive: false),
    );
    return split.first.trim();
  }

  static String _normalizeForCompare(String input) {
    return input
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\-_~～・·!?！？.,，。:：()（）\[\]【】「」『』"]+'), '');
  }

  static double _diceSimilarity(String a, String b) {
    if (a.isEmpty || b.isEmpty) return 0.0;
    if (a == b) return 1.0;
    if (a.contains(b) || b.contains(a)) {
      final ratio = a.length < b.length
          ? a.length / b.length
          : b.length / a.length;
      return 0.72 + ratio * 0.25;
    }
    if (a.length < 2 || b.length < 2) return 0.0;

    final Map<String, int> bigrams = <String, int>{};
    for (int i = 0; i < a.length - 1; i++) {
      final gram = a.substring(i, i + 2);
      bigrams[gram] = (bigrams[gram] ?? 0) + 1;
    }
    int overlap = 0;
    for (int i = 0; i < b.length - 1; i++) {
      final gram = b.substring(i, i + 2);
      final count = bigrams[gram] ?? 0;
      if (count > 0) {
        overlap++;
        bigrams[gram] = count - 1;
      }
    }
    return (2.0 * overlap) / ((a.length - 1) + (b.length - 1));
  }

  static List<String> _splitArtistTokens(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed == '未知艺术家') return const [];
    return trimmed
        .split(
          RegExp(
            r'\s*(?:feat\.|ft\.|×|\/|、|,|&|\+|with|vs\.?|CV[:：.]?)\s*',
            caseSensitive: false,
          ),
        )
        .map((e) => e.replaceAll(RegExp(r'[\(（].*?[\)）]'), '').trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  /// 候选歌曲综合匹配打分（歌名/别名相似度 + 多词曲师精准校验 + 时长加权 + 翻唱/伴奏/Live 降权）。
  static double scoreCandidate({
    required String targetTitle,
    required String targetArtist,
    required String candidateTitle,
    required String candidateArtist,
    List<String> candidateArtistParts = const [],
    List<String> candidateSongAliases = const [],
    Duration? targetDuration,
    Duration? candidateDuration,
    bool strictArtistCheck = false,
    double sourceBonus = 0.0,
  }) {
    final normTarget = _normalizeForCompare(_cleanTitle(targetTitle));
    final normCand = _normalizeForCompare(_cleanTitle(candidateTitle));
    double titleSim = _diceSimilarity(normTarget, normCand);

    // 同时比对歌曲官方别名/译名（如日文原名/动画副标题）
    for (final alias in candidateSongAliases) {
      final normAlias = _normalizeForCompare(_cleanTitle(alias));
      if (normAlias.isEmpty) continue;
      final aliasSim = _diceSimilarity(normTarget, normAlias) * 0.94;
      if (aliasSim > titleSim) titleSim = aliasSim;
    }

    // 曲师逐词交叉比对，显著提升原唱命中率、拦截同名翻唱/撞名曲
    double artistAdjustment = 0.0;
    final targetArtistTokens = _splitArtistTokens(targetArtist)
        .map(_normalizeForCompare)
        .where((e) => e.isNotEmpty)
        .toList();
    final candArtistTokens = <String>{
      ..._splitArtistTokens(candidateArtist),
      ...candidateArtistParts,
    }.map(_normalizeForCompare).where((e) => e.isNotEmpty).toList();

    if (targetArtistTokens.isNotEmpty && candArtistTokens.isNotEmpty) {
      double bestArtistSim = 0.0;
      for (final t in targetArtistTokens) {
        for (final c in candArtistTokens) {
          final sim = _diceSimilarity(t, c);
          if (sim > bestArtistSim) bestArtistSim = sim;
        }
      }
      if (bestArtistSim >= 0.45) {
        artistAdjustment = bestArtistSim * 0.34;
      } else if (strictArtistCheck && bestArtistSim < 0.18) {
        // 自动匹配时曲师完全不搭，大概率是翻唱或撞名曲，施加强惩罚
        artistAdjustment = -0.26;
      } else {
        artistAdjustment = bestArtistSim * 0.18;
      }
    }

    // 时长匹配加分：若传入明确目标时长，时长接近者优先
    double durationBonus = 0.0;
    if (targetDuration != null &&
        targetDuration.inSeconds > 15 &&
        candidateDuration != null &&
        candidateDuration.inSeconds > 15) {
      final diffSec =
          (targetDuration.inSeconds - candidateDuration.inSeconds).abs();
      if (diffSec <= 4) {
        durationBonus = 0.28;
      } else if (diffSec <= 10) {
        durationBonus = 0.16;
      } else if (diffSec <= 25) {
        durationBonus = 0.04;
      }
    }

    // 惩罚伴奏/翻唱/Live/Remix/演奏版（除非原曲标题本身包含对应关键词）
    double penalty = 0.0;
    final lowerTarget = targetTitle.toLowerCase();
    final lowerCand =
        '$candidateTitle ${candidateSongAliases.join(' ')}'.toLowerCase();
    for (final noisy in const [
      'off vocal',
      'instrumental',
      'inst.',
      '伴奏',
      'karaoke',
      'カラオケ',
      'piano',
      '钢琴',
      'guitar',
      '吉他',
      '8bit',
      '8-bit',
      'オルゴール',
      '八音盒',
      'cover',
      '翻唱',
      '歌ってみた',
      '弾いてみた',
      'remix',
      'dj版',
      'dj ',
      '慢放',
      '加速',
      'sped up',
      'nightcore',
      'live',
      '现场',
    ]) {
      if (lowerCand.contains(noisy) && !lowerTarget.contains(noisy)) {
        penalty += 0.32;
      }
    }

    return (titleSim * 0.68 +
            artistAdjustment +
            durationBonus +
            sourceBonus -
            penalty)
        .clamp(0.0, 1.5);
  }
}
