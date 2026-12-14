import 'package:maittx/page/responsive_layout.dart';
import 'package:flutter/material.dart';
import 'package:maittx/services/storage/custom_alias_service.dart';
import 'package:maittx/services/song/song_service.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:maittx/page/song_detail_page.dart';
import 'package:maittx/services/storage/charter_alias_service.dart';

class CustomAliasManagerPage extends StatefulWidget {
  const CustomAliasManagerPage({super.key});

  @override
  State<CustomAliasManagerPage> createState() => _CustomAliasManagerPageState();
}

class _CustomAliasManagerPageState extends State<CustomAliasManagerPage> {
  final CustomAliasService _aliasService = CustomAliasService();
  final SongService _songService = SongService();
  final TextEditingController _searchController = TextEditingController();
  final CharterAliasService _charterAliasService = CharterAliasService();

  // 所有别名数据
  Map<String, List<String>> _allAliases = {};
  // 过滤后的别名数据
  Map<String, List<String>> _filteredAliases = {};
  // 歌曲ID到歌曲标题的映射
  Map<String, String> _songTitles = {};

  // 谱师管理相关
  Map<String, List<String>> _allCharterAliases = {};
  Map<String, List<String>> _filteredCharterAliases = {};
  final Set<String> _allCharterNames = {};
  List<String> _filteredCharterNames = [];
  bool _manageCharter = false; // false: 歌曲别名; true: 谱师别名

  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      // 加载所有自定义别名
      _allAliases = await _aliasService.getAllCustomAliases();
      _filteredAliases = Map.from(_allAliases);

      // 加载所有歌曲信息，用于显示歌曲标题
      final allSongs = await _songService.getAllSongs();
      _songTitles = {for (var song in allSongs) song.id: song.title};

      // 收集所有谱师名称
      _allCharterNames.clear();
      for (var song in allSongs) {
        for (final d in song.difficulties) {
          final c = d.charter?.trim();
          if (c != null && c.isNotEmpty) {
            _allCharterNames.add(c);
          }
        }
      }

      // 加载谱师别名
      _allCharterAliases = await _charterAliasService.getAllCharterAliases();
      _filteredCharterAliases = Map.from(_allCharterAliases);
      _filteredCharterNames = _computeFilteredCharterNames('');
    } catch (e) {
      _errorMessage = '加载数据失败: $e';
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  // 过滤别名
  void _filterAliases(String query) {
    if (_manageCharter) {
      _filterCharter(query);
    } else {
      if (query.isEmpty) {
        setState(() {
          _filteredAliases = Map.from(_allAliases);
        });
        return;
      }

      final lowercaseQuery = query.toLowerCase();
      final filtered = <String, List<String>>{};

      _allAliases.forEach((songId, aliases) {
        // 检查歌曲标题是否匹配
        final songTitle = _songTitles[songId] ?? 'Unknown';
        if (songTitle.toLowerCase().contains(lowercaseQuery)) {
          filtered[songId] = aliases;
          return;
        }

        // 检查别名是否匹配
        final matchingAliases = aliases
            .where((alias) => alias.toLowerCase().contains(lowercaseQuery))
            .toList();

        if (matchingAliases.isNotEmpty) {
          filtered[songId] = matchingAliases;
        }
      });

      setState(() {
        _filteredAliases = filtered;
      });
    }
  }

  // 过滤谱师别名
  void _filterCharter(String query) {
    if (query.isEmpty) {
      setState(() {
        _filteredCharterAliases = Map.from(_allCharterAliases);
        _filteredCharterNames = _computeFilteredCharterNames('');
      });
      return;
    }
    final lowercaseQuery = query.toLowerCase();
    final names = <String>[];
    for (final name in _allCharterNames.union(
      _allCharterAliases.keys.toSet(),
    )) {
      final lName = name.toLowerCase();
      if (lName.contains(lowercaseQuery)) {
        names.add(name);
        continue;
      }
      final aliases = _allCharterAliases[name] ?? const <String>[];
      if (aliases.any((a) => a.toLowerCase().contains(lowercaseQuery))) {
        names.add(name);
      }
    }
    setState(() {
      _filteredCharterNames = names;
      // 仅保留匹配到的 alias 项（名称对应的别名列表）
      _filteredCharterAliases = {
        for (final n in names)
          if (_allCharterAliases.containsKey(n)) n: _allCharterAliases[n]!,
      };
    });
  }

  List<String> _computeFilteredCharterNames(String query) {
    final namesSet = _allCharterNames.union(_allCharterAliases.keys.toSet());
    if (query.isEmpty) return namesSet.toList()..sort();
    final q = query.toLowerCase();
    final out = <String>[];
    for (final name in namesSet) {
      final l = name.toLowerCase();
      if (l.contains(q)) {
        out.add(name);
        continue;
      }
      final aliases = _allCharterAliases[name] ?? const <String>[];
      if (aliases.any((a) => a.toLowerCase().contains(q))) {
        out.add(name);
      }
    }
    out.sort();
    return out;
  }

  Future<void> _addCharterAlias(String charterName, String alias) async {
    final name = charterName.trim();
    final a = alias.trim();
    if (name.isEmpty || a.isEmpty) {
      Fluttertoast.showToast(msg: '谱师与别名均不能为空');
      return;
    }
    await _charterAliasService.addAliasForCharter(name, a);
    // 刷新本地数据
    _allCharterAliases = await _charterAliasService.getAllCharterAliases();
    _filteredCharterAliases = Map.from(_allCharterAliases);
    if (!_allCharterNames.contains(name)) _allCharterNames.add(name);
    _filterCharter(_searchController.text);
    Fluttertoast.showToast(msg: '已添加谱师别名');
  }

  Future<void> _deleteCharterAlias(String charterName, String alias) async {
    await _charterAliasService.removeAliasForCharter(charterName, alias);
    _allCharterAliases = await _charterAliasService.getAllCharterAliases();
    _filteredCharterAliases = Map.from(_allCharterAliases);
    _filterCharter(_searchController.text);
    Fluttertoast.showToast(msg: '已删除谱师别名');
  }

  // 删除别名
  Future<void> _deleteAlias(String songId, String alias) async {
    try {
      await _aliasService.removeCustomAlias(songId, alias);

      // 更新本地数据
      setState(() {
        _allAliases[songId]?.remove(alias);
        if (_allAliases[songId]?.isEmpty ?? true) {
          _allAliases.remove(songId);
        }

        // 重新应用过滤器
        _filterAliases(_searchController.text);
      });

      Fluttertoast.showToast(msg: '别名已删除');
    } catch (e) {
      Fluttertoast.showToast(msg: '删除失败: $e');
    }
  }

  // 打开歌曲详情页
  void _openSongDetail(String songId) async {
    try {
      final song = await _songService.getSongById(songId);
      if (song != null && mounted) {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (context) => SongDetailPage(song: song)),
        );
      }
    } catch (e) {
      Fluttertoast.showToast(msg: '无法打开歌曲详情: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('自定义别名管理'), elevation: 0),
      body: ResponsivePageFrame(
        maxWidth: 880,
        child: Column(
          children: [
            // 模式切换
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Row(
                children: [
                  ChoiceChip(
                    label: const Text('歌曲别名'),
                    selected: !_manageCharter,
                    onSelected: (sel) {
                      if (!sel) return;
                      setState(() {
                        _manageCharter = false;
                      });
                      _filterAliases(_searchController.text);
                    },
                  ),
                  const SizedBox(width: 8),
                  ChoiceChip(
                    label: const Text('谱师别名'),
                    selected: _manageCharter,
                    onSelected: (sel) {
                      if (!sel) return;
                      setState(() {
                        _manageCharter = true;
                      });
                      _filterAliases(_searchController.text);
                    },
                  ),
                ],
              ),
            ),
            // 搜索框
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  labelText: _manageCharter ? '搜索谱师或别名' : '搜索歌曲或别名',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear),
                          onPressed: () {
                            _searchController.clear();
                            _filterAliases('');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: colorScheme.surfaceContainerHighest.withValues(
                    alpha: 0.5,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12.0),
                    borderSide: BorderSide.none,
                  ),
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: 16.0,
                    horizontal: 16.0,
                  ),
                ),
                onChanged: _filterAliases,
              ),
            ),

            // 内容区域
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _errorMessage != null
                  ? Center(
                      child: Text(
                        _errorMessage!,
                        style: TextStyle(color: colorScheme.error),
                      ),
                    )
                  : _manageCharter
                  ? _buildCharterAliasList(colorScheme)
                  : _buildSongAliasList(colorScheme),
            ),
          ],
        ),
      ),
    );
  }

  // 构建歌曲别名管理列表
  Widget _buildSongAliasList(ColorScheme colorScheme) {
    if (_filteredAliases.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.label_off_outlined,
              size: 64,
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 16),
            Text(
              _allAliases.isEmpty ? '还没有添加任何自定义别名' : '没有找到匹配的别名',
              style: TextStyle(color: colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      );
    }
    return ListView.builder(
      itemCount: _filteredAliases.length,
      itemBuilder: (context, index) {
        final songId = _filteredAliases.keys.elementAt(index);
        final aliases = _filteredAliases[songId]!;
        final songTitle = _songTitles[songId] ?? 'Unknown';

        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 歌曲标题
              ListTile(
                title: Text(
                  songTitle,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: Text('ID: $songId'),
                onTap: () => _openSongDetail(songId),
              ),

              // 别名列表
              Padding(
                padding: const EdgeInsets.fromLTRB(16.0, 0.0, 16.0, 16.0),
                child: Wrap(
                  spacing: 8.0,
                  runSpacing: 8.0,
                  children: aliases.map((alias) {
                    return Chip(
                      label: Text(alias),
                      deleteIcon: const Icon(Icons.close, size: 18),
                      onDeleted: () => _deleteAlias(songId, alias),
                    );
                  }).toList(),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  // 构建谱师别名管理列表
  Widget _buildCharterAliasList(ColorScheme colorScheme) {
    if (_filteredCharterNames.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.person_off_outlined,
              size: 64,
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 16),
            Text(
              _allCharterNames.isEmpty && _allCharterAliases.isEmpty
                  ? '没有可管理的谱师'
                  : '没有找到匹配的谱师',
              style: TextStyle(color: colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      );
    }
    return ListView.builder(
      itemCount: _filteredCharterNames.length,
      itemBuilder: (context, index) {
        final charterName = _filteredCharterNames[index];
        final aliases =
            _filteredCharterAliases[charterName] ?? const <String>[];

        final TextEditingController controller = TextEditingController();

        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 4.0),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ListTile(
                  title: Text(
                    charterName,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  subtitle: Text('别名数量: ${aliases.length}'),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16.0, 0.0, 16.0, 8.0),
                  child: Wrap(
                    spacing: 8.0,
                    runSpacing: 8.0,
                    children: aliases.map((alias) {
                      return Chip(
                        label: Text(alias),
                        deleteIcon: const Icon(Icons.close, size: 18),
                        onDeleted: () =>
                            _deleteCharterAlias(charterName, alias),
                      );
                    }).toList(),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16.0, 0.0, 16.0, 8.0),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: controller,
                          decoration: const InputDecoration(
                            hintText: '为该谱师添加新别名',
                          ),
                          onSubmitted: (v) {
                            final alias = controller.text.trim();
                            if (alias.isEmpty) {
                              Fluttertoast.showToast(msg: '别名不能为空');
                              return;
                            }
                            _addCharterAlias(charterName, alias);
                          },
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.add_circle_outline),
                        color: colorScheme.primary,
                        onPressed: () {
                          final alias = controller.text.trim();
                          if (alias.isEmpty) {
                            Fluttertoast.showToast(msg: '别名不能为空');
                            return;
                          }
                          _addCharterAlias(charterName, alias);
                          controller.clear();
                        },
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }
}
