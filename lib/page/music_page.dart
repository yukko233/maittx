import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/page/music_player_page.dart';
import 'package:maittx/page/responsive_layout.dart';
import 'package:maittx/page/song_detail_page.dart';
import 'package:maittx/services/song/full_audio_source_service.dart';
import 'package:maittx/services/song/music_playback_controller.dart';
import 'package:maittx/services/song/netease_account_service.dart';
import 'package:maittx/services/song/song_search_service.dart';
import 'package:maittx/services/song/song_service.dart';
import 'package:maittx/services/storage/custom_alias_service.dart';
import 'package:maittx/services/storage/favorite_service.dart';
import 'package:maittx/widgets/cached_cover_image.dart';
import 'package:maittx/widgets/music_equalizer_indicator.dart';
import 'package:maittx/widgets/music_mini_player.dart';
import 'package:maittx/widgets/music_player_widget.dart';
import 'package:maittx/widgets/netease_login_dialog.dart';

class MusicPage extends StatefulWidget {
  const MusicPage({super.key});

  @override
  State<MusicPage> createState() => _MusicPageState();
}

class _MusicPageState extends State<MusicPage> {
  static const String _filterAll = '__all__';
  static const String _filterFavorites = '__favorites__';
  static const double _listItemExtent = 70.0;

  final SongService _songService = SongService();
  final CustomAliasService _customAliasService = CustomAliasService();
  final FavoriteService _favoriteService = FavoriteService();
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final MusicPlaybackController _playback = MusicPlaybackController.instance;

  List<Song> _songs = [];
  List<Song> _categoryScopedSongs = [];
  List<Song> _filteredSongs = [];
  List<String> _availableCategories = [];
  Map<String, List<String>> _customAliases = const {};
  Set<String> _favoriteIds = <String>{};

  String _selectedFilter = _filterAll;
  bool _loading = true;
  bool _loadFailed = false;
  StreamSubscription<String>? _noticeSub;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(_applyFilters);
    _noticeSub = _playback.noticeStream.listen((message) {
      if (!mounted) return;
      Fluttertoast.showToast(msg: message, toastLength: Toast.LENGTH_SHORT);
    });
    _loadSongs();
  }

  @override
  void dispose() {
    _noticeSub?.cancel();
    _searchController.removeListener(_applyFilters);
    _searchController.dispose();
    _searchFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// 彻底清除搜索框叶子节点焦点，避免路由返回时 ModalRoute 自动恢复焦点导致输入法重新弹出。
  void _unfocusSearch() {
    if (_searchFocusNode.hasFocus) {
      _searchFocusNode.unfocus();
    }
    final primary = FocusManager.instance.primaryFocus;
    if (primary != null && primary != FocusScope.of(context)) {
      primary.unfocus();
    }
  }

  String get _currentScopeLabel {
    if (_selectedFilter == _filterAll) return '全部歌曲';
    if (_selectedFilter == _filterFavorites) return '我的收藏';
    return _selectedFilter;
  }

  Future<void> _loadSongs({bool isRefresh = false}) async {
    if (!isRefresh && mounted) {
      setState(() {
        _loading = true;
        _loadFailed = false;
      });
    }
    try {
      final results = await Future.wait<Object>([
        _songService.loadSongs(),
        _customAliasService.getAllCustomAliases(),
        _favoriteService.getFavorites(),
      ]);

      final rawSongs = results[0] as List<Song>;
      final customAliases = results[1] as Map<String, List<String>>;
      final favorites = (results[2] as List<String>).toSet();

      // 过滤掉宴会场歌曲（保留 100998），并按音频 URL 去重 SD/DX 同曲
      final eligibleSongs = rawSongs.where((song) {
        return song.chartType != '宴会场' || song.id == '100998';
      }).toList();
      final deduplicatedSongs =
          MusicPlaybackController.deduplicateSongsByMusicUrl(
            eligibleSongs,
            favoriteIds: favorites,
          );

      // 提取有序可用分类
      final presentCategories = deduplicatedSongs
          .map((song) => song.category)
          .where((cat) => cat.isNotEmpty)
          .toSet();
      final orderedCategories = <String>[
        for (final cat in simplifiedCategoryOrder)
          if (cat != '任意类别' && presentCategories.contains(cat)) cat,
        for (final cat in presentCategories)
          if (!simplifiedCategoryOrder.contains(cat)) cat,
      ];

      if (!mounted) return;
      setState(() {
        _songs = deduplicatedSongs;
        _customAliases = customAliases;
        _favoriteIds = favorites;
        _availableCategories = orderedCategories;
        _loading = false;
        _loadFailed = false;
        _recomputeFilteredLists();
      });

      // 初次进入且播放器尚未建立主队列时，预载默认歌单并恢复上次曲目
      if (_playback.playlist.isEmpty && deduplicatedSongs.isNotEmpty) {
        await _playback.setPlaylist(
          deduplicatedSongs,
          sourceLabel: '全部歌曲',
          autoPlay: false,
        );
      }
    } catch (e) {
      debugPrint('听歌页加载曲库失败: $e');
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = _songs.isEmpty;
      });
      if (isRefresh) {
        Fluttertoast.showToast(msg: '刷新失败，请稍后重试');
      }
    }
  }

  Future<void> _syncFavoritesFromStorage() async {
    try {
      final favs = (await _favoriteService.getFavorites()).toSet();
      if (!mounted) return;
      setState(() {
        _favoriteIds = favs;
        for (int i = 0; i < _songs.length; i++) {
          final isFav = favs.contains(_songs[i].id);
          if (_songs[i].isFavorite != isFav) {
            _songs[i] = _songs[i].copyWith(isFavorite: isFav);
          }
        }
        _recomputeFilteredLists();
      });
    } catch (e) {
      debugPrint('同步收藏状态失败: $e');
    }
  }

  void _recomputeFilteredLists() {
    if (_selectedFilter == _filterAll) {
      _categoryScopedSongs = _songs;
    } else if (_selectedFilter == _filterFavorites) {
      _categoryScopedSongs = _songs
          .where((song) => _favoriteIds.contains(song.id) || song.isFavorite)
          .toList();
    } else {
      _categoryScopedSongs = _songs
          .where((song) => song.category == _selectedFilter)
          .toList();
    }

    final keyword = _searchController.text;
    if (keyword.trim().isEmpty) {
      _filteredSongs = _categoryScopedSongs;
    } else {
      _filteredSongs = _categoryScopedSongs.where((song) {
        return songMatchesKeyword(
          song,
          keyword,
          customAliases: _customAliases[song.id] ?? const [],
        );
      }).toList();
    }
  }

  void _applyFilters() {
    if (!mounted) return;
    setState(_recomputeFilteredLists);
  }

  void _selectFilter(String filter) {
    if (_selectedFilter == filter) return;
    _unfocusSearch();
    HapticFeedback.selectionClick();
    setState(() {
      _selectedFilter = filter;
      _recomputeFilteredLists();
    });
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
  }

  Future<void> _playSong(Song song) async {
    _unfocusSearch();
    HapticFeedback.selectionClick();

    if (_playback.previewMusicUrl != null) {
      await MusicPlayerWidget.stopPreviewPlayback();
      _playback.clearPreview();
    }

    // 搜索状态下也保持当前分类/歌单完整上下文队列，避免把队列截断成单曲
    final contextList = _categoryScopedSongs.isNotEmpty
        ? _categoryScopedSongs
        : _songs;
    await _playback.playSongFromContext(
      song: song,
      contextSongs: contextList,
      sourceLabel: _currentScopeLabel,
    );
  }

  Future<void> _toggleSongFavorite(Song song) async {
    HapticFeedback.lightImpact();
    final isFav = _favoriteIds.contains(song.id) || song.isFavorite;
    final nextFav = !isFav;

    setState(() {
      if (nextFav) {
        _favoriteIds.add(song.id);
      } else {
        _favoriteIds.remove(song.id);
      }
      final idx = _songs.indexWhere((item) => item.id == song.id);
      if (idx >= 0) {
        _songs[idx] = _songs[idx].copyWith(isFavorite: nextFav);
      }
      _recomputeFilteredLists();
    });

    if (nextFav) {
      await _favoriteService.addFavorite(song.id);
    } else {
      await _favoriteService.removeFavorite(song.id);
    }
    _playback.updateSongFavoriteStatus(song.id, nextFav);
    Fluttertoast.showToast(
      msg: nextFav ? '已加入我的收藏' : '已取消收藏',
      toastLength: Toast.LENGTH_SHORT,
    );
  }

  void _scrollToSong(Song song) {
    int index = _filteredSongs.indexWhere((item) => item.id == song.id);
    if (index < 0 &&
        (_selectedFilter != _filterAll ||
            _searchController.text.trim().isNotEmpty)) {
      // 如果当前筛选或搜索隐藏了目标曲目，自动切回全部并清空搜索后再定位
      _searchController.clear();
      setState(() {
        _selectedFilter = _filterAll;
        _recomputeFilteredLists();
      });
      index = _filteredSongs.indexWhere((item) => item.id == song.id);
    }
    if (index < 0) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      final viewport = _scrollController.position.viewportDimension;
      final offset = (index * _listItemExtent - viewport * 0.32).clamp(
        0.0,
        _scrollController.position.maxScrollExtent,
      );
      _scrollController.animateTo(
        offset,
        duration: const Duration(milliseconds: 360),
        curve: Curves.easeOutCubic,
      );
    });
  }

  Future<void> _openFullScreenPlayer() async {
    if (_playback.displaySong == null) return;
    _unfocusSearch();
    // 播放器路由生命周期内禁止搜索框被框架自动恢复焦点，杜绝退出播放器时输入法回弹
    _searchFocusNode.canRequestFocus = false;
    try {
      await showFullScreenMusicPlayer(
        context,
        playback: _playback,
        onFavoriteChanged: _syncFavoritesFromStorage,
        onLocateInList: _scrollToSong,
      );
    } finally {
      if (mounted) {
        _unfocusSearch();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _searchFocusNode.canRequestFocus = true;
          _unfocusSearch();
        });
      }
    }
  }

  Widget _buildSearchBar(ThemeData theme) {
    final hasQuery = _searchController.text.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
      child: TextField(
        controller: _searchController,
        focusNode: _searchFocusNode,
        onTapOutside: (_) => _unfocusSearch(),
        style: const TextStyle(fontSize: 14),
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          hintText: '搜索歌名、艺术家、ID 或别名',
          hintStyle: TextStyle(
            fontSize: 13.5,
            color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.72),
          ),
          prefixIcon: Icon(
            Icons.search_rounded,
            size: 20,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          suffixIcon: hasQuery
              ? IconButton(
                  tooltip: '清空搜索',
                  onPressed: () {
                    _searchController.clear();
                    _unfocusSearch();
                  },
                  icon: const Icon(Icons.close_rounded, size: 18),
                )
              : null,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(24),
            borderSide: BorderSide.none,
          ),
          filled: true,
          fillColor: theme.colorScheme.surfaceContainerHighest.withValues(
            alpha: 0.65,
          ),
          contentPadding: const EdgeInsets.symmetric(
            vertical: 10,
            horizontal: 14,
          ),
          isDense: true,
        ),
        onSubmitted: (_) => _unfocusSearch(),
      ),
    );
  }

  Widget _buildFilterChips(ThemeData theme) {
    final favCount = _songs
        .where((s) => _favoriteIds.contains(s.id) || s.isFavorite)
        .length;

    final chips = <(String, String, IconData?)>[
      (_filterAll, '全部', null),
      (
        _filterFavorites,
        favCount > 0 ? '我的收藏 ($favCount)' : '我的收藏',
        Icons.favorite_rounded,
      ),
      for (final cat in _availableCategories) (cat, cat, null),
    ];

    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        itemCount: chips.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final (key, label, icon) = chips[index];
          final selected = _selectedFilter == key;
          return ChoiceChip(
            showCheckmark: false,
            avatar: icon != null
                ? Icon(
                    icon,
                    size: 15,
                    color: selected
                        ? theme.colorScheme.onPrimaryContainer
                        : const Color(0xFFE55B7A),
                  )
                : null,
            label: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              ),
            ),
            selected: selected,
            visualDensity: VisualDensity.compact,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(999),
            ),
            onSelected: (_) => _selectFilter(key),
          );
        },
      ),
    );
  }

  Widget _buildActionToolbar(ThemeData theme, Song? currentSong) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 10, 4),
      child: Row(
        children: [
          FilledButton.tonalIcon(
            onPressed: _filteredSongs.isEmpty
                ? null
                : () async {
                    HapticFeedback.mediumImpact();
                    if (_playback.previewMusicUrl != null) {
                      await MusicPlayerWidget.stopPreviewPlayback();
                      _playback.clearPreview();
                    }
                    await _playback.shufflePlayAll(
                      _filteredSongs,
                      sourceLabel: _searchController.text.trim().isEmpty
                          ? _currentScopeLabel
                          : '搜索结果',
                    );
                  },
            style: FilledButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              visualDensity: VisualDensity.compact,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(999),
              ),
            ),
            icon: const Icon(Icons.shuffle_rounded, size: 17),
            label: Text(
              '随机播放 (${_filteredSongs.length})',
              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
            ),
          ),
          const Spacer(),
          ValueListenableBuilder<NeteaseAccountProfile?>(
            valueListenable: NeteaseAccountService.instance.account,
            builder: (context, account, _) {
              return TextButton.icon(
                onPressed: () async {
                  HapticFeedback.selectionClick();
                  if (account == null) {
                    final profile = await showNeteaseLoginDialog(context);
                    if (profile != null && _playback.displaySong != null) {
                      await FullAudioSourceService.instance.invalidateForSong(
                        _playback.displaySong!,
                      );
                      await _playback.switchCurrentTrackToFull(
                        forceRefresh: true,
                      );
                    }
                  } else {
                    final confirm = await showDialog<bool>(
                      context: context,
                      builder: (dialogContext) => AlertDialog(
                        title: const Text('网易云账号'),
                        content: Text(
                          '当前已登录：${account.nickname}${account.isVip ? '（黑胶 VIP）' : ''}\n\n退出后将无法播放需要 VIP 权限的网易云完整版曲目。',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () =>
                                Navigator.of(dialogContext).pop(false),
                            child: const Text('关闭'),
                          ),
                          TextButton(
                            onPressed: () =>
                                Navigator.of(dialogContext).pop(true),
                            child: const Text('退出登录'),
                          ),
                        ],
                      ),
                    );
                    if (confirm == true) {
                      await NeteaseAccountService.instance.logout();
                      FullAudioSourceService.instance.clearTransientCache();
                      Fluttertoast.showToast(msg: '已退出网易云账号');
                    }
                  }
                },
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 6,
                  ),
                ),
                icon: Icon(
                  account != null
                      ? Icons.verified_user_rounded
                      : Icons.login_rounded,
                  size: 15,
                  color: account != null
                      ? const Color(0xFFE60026)
                      : theme.colorScheme.onSurfaceVariant,
                ),
                label: Text(
                  account != null
                      ? (account.isVip ? '网易云 VIP' : '网易云')
                      : '网易云登录',
                  style: TextStyle(
                    fontSize: 12,
                    color: account != null
                        ? const Color(0xFFE60026)
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              );
            },
          ),
          if (currentSong != null)
            TextButton.icon(
              onPressed: () {
                HapticFeedback.selectionClick();
                _scrollToSong(currentSong);
              },
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              ),
              icon: const Icon(Icons.my_location_rounded, size: 16),
              label: const Text('定位', style: TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }

  Widget _buildSongList({
    required ThemeData theme,
    required Song? currentSong,
    required bool isPlaying,
    required bool addBottomMiniPadding,
  }) {
    if (_filteredSongs.isEmpty) {
      final isFavEmpty =
          _selectedFilter == _filterFavorites &&
          _searchController.text.trim().isEmpty;
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                isFavEmpty
                    ? Icons.favorite_border_rounded
                    : Icons.music_off_rounded,
                size: 48,
                color: theme.colorScheme.onSurfaceVariant.withValues(alpha: 0.45),
              ),
              const SizedBox(height: 12),
              Text(
                isFavEmpty ? '还没有收藏歌曲' : '没有找到匹配的歌曲',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              if (isFavEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  '点击歌曲右侧红心即可加入收藏',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: theme.colorScheme.onSurfaceVariant.withValues(
                      alpha: 0.72,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _loadSongs(isRefresh: true),
      child: ListView.builder(
        controller: _scrollController,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        itemCount: _filteredSongs.length,
        itemExtent: _listItemExtent,
        padding: EdgeInsets.only(
          top: 2,
          bottom: addBottomMiniPadding ? 92 : 16,
        ),
        itemBuilder: (context, index) {
          final song = _filteredSongs[index];
          final isCurrent = currentSong?.id == song.id;
          final isFav = _favoriteIds.contains(song.id) || song.isFavorite;

          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            child: Material(
              color: isCurrent
                  ? theme.colorScheme.primaryContainer.withValues(alpha: 0.55)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(14),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _playSong(song),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 7,
                  ),
                  child: Row(
                    children: [
                      Stack(
                        alignment: Alignment.center,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: CachedCoverImage(
                              imageUrl: song.imageUrl,
                              width: 50,
                              height: 50,
                              memCacheWidth: 110,
                              memCacheHeight: 110,
                              fit: BoxFit.cover,
                              errorWidget: Container(
                                width: 50,
                                height: 50,
                                color: theme.colorScheme.surfaceContainerHighest,
                                child: const Icon(
                                  Icons.music_note_rounded,
                                  size: 22,
                                ),
                              ),
                            ),
                          ),
                          if (isCurrent)
                            Container(
                              width: 50,
                              height: 50,
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              alignment: Alignment.center,
                              child: MusicEqualizerIndicator(
                                isPlaying: isPlaying,
                                color: Colors.white,
                                size: 18,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              song.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: isCurrent
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: isCurrent
                                    ? theme.colorScheme.primary
                                    : theme.colorScheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    song.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                                if (song.bpm != null && song.bpm!.isNotEmpty) ...[
                                  Text(
                                    ' · BPM ${song.bpm}',
                                    maxLines: 1,
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: theme.colorScheme.onSurfaceVariant
                                          .withValues(alpha: 0.72),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: isFav ? '取消收藏' : '收藏',
                        visualDensity: VisualDensity.compact,
                        onPressed: () => _toggleSongFavorite(song),
                        icon: Icon(
                          isFav
                              ? Icons.favorite_rounded
                              : Icons.favorite_border_rounded,
                          size: 20,
                          color: isFav
                              ? const Color(0xFFE55B7A)
                              : theme.colorScheme.onSurfaceVariant.withValues(
                                  alpha: 0.55,
                                ),
                        ),
                      ),
                      PopupMenuButton<String>(
                        tooltip: '更多',
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          Icons.more_vert_rounded,
                          size: 19,
                          color: theme.colorScheme.onSurfaceVariant.withValues(
                            alpha: 0.65,
                          ),
                        ),
                        onSelected: (action) async {
                          if (action == 'play_next') {
                            HapticFeedback.lightImpact();
                            await _playback.addNextInQueue(song);
                          } else if (action == 'detail') {
                            if (!context.mounted) return;
                            _unfocusSearch();
                            _searchFocusNode.canRequestFocus = false;
                            try {
                              await Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => SongDetailPage(song: song),
                                ),
                              );
                            } finally {
                              if (mounted) {
                                _unfocusSearch();
                                WidgetsBinding.instance.addPostFrameCallback((
                                  _,
                                ) {
                                  if (!mounted) return;
                                  _searchFocusNode.canRequestFocus = true;
                                  _unfocusSearch();
                                });
                              }
                            }
                            _syncFavoritesFromStorage();
                          }
                        },
                        itemBuilder: (context) => const [
                          PopupMenuItem<String>(
                            value: 'play_next',
                            child: Row(
                              children: [
                                Icon(Icons.playlist_add_rounded, size: 19),
                                SizedBox(width: 10),
                                Text('下一首播放'),
                              ],
                            ),
                          ),
                          PopupMenuItem<String>(
                            value: 'detail',
                            child: Row(
                              children: [
                                Icon(Icons.info_outline_rounded, size: 19),
                                SizedBox(width: 10),
                                Text('查看歌曲详情'),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildLeftListPane(
    ThemeData theme, {
    required Song? currentSong,
    required bool isPlaying,
    required bool addBottomMiniPadding,
  }) {
    return Column(
      children: [
        _buildSearchBar(theme),
        _buildFilterChips(theme),
        _buildActionToolbar(theme, currentSong),
        Expanded(
          child: _buildSongList(
            theme: theme,
            currentSong: currentSong,
            isPlaying: isPlaying,
            addBottomMiniPadding: addBottomMiniPadding,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_loadFailed) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.cloud_off_rounded,
                size: 48,
                color: theme.colorScheme.onSurfaceVariant,
              ),
              const SizedBox(height: 12),
              const Text(
                '曲库数据加载失败',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 6),
              Text(
                '请先在“歌曲”页同步曲库，或点击下方重试',
                style: TextStyle(
                  fontSize: 13,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _loadSongs,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('重新加载'),
              ),
            ],
          ),
        ),
      );
    }

    return ValueListenableBuilder<int>(
      valueListenable: _playback.stateRevision,
      builder: (context, _, __) {
        final currentSong = _playback.displaySong;
        return StreamBuilder<bool>(
          stream: _playback.playingStream,
          initialData: _playback.isPlaying,
          builder: (context, playSnap) {
            final isPlaying =
                _playback.isQueueLoadedOnPlayer && (playSnap.data ?? false);

            return LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth >= 900) {
                  return ResponsivePageFrame(
                    child: Row(
                      children: [
                        Expanded(
                          child: _buildLeftListPane(
                            theme,
                            currentSong: currentSong,
                            isPlaying: isPlaying,
                            addBottomMiniPadding: false,
                          ),
                        ),
                        const VerticalDivider(width: 1),
                        SizedBox(
                          width: 420,
                          child: MusicPlayerPanel(
                            playback: _playback,
                            onFavoriteChanged: _syncFavoritesFromStorage,
                            onLocateInList: _scrollToSong,
                          ),
                        ),
                      ],
                    ),
                  );
                }

                return Stack(
                  children: [
                    _buildLeftListPane(
                      theme,
                      currentSong: currentSong,
                      isPlaying: isPlaying,
                      addBottomMiniPadding: true,
                    ),
                    Align(
                      alignment: Alignment.bottomCenter,
                      child: MusicMiniPlayer(
                        playback: _playback,
                        onExpand: _openFullScreenPlayer,
                      ),
                    ),
                  ],
                );
              },
            );
          },
        );
      },
    );
  }
}
