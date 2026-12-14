import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:maittx/models/song.dart';
import 'package:maittx/services/song/full_audio_source_service.dart';
import 'package:maittx/services/song/music_playback_controller.dart';
import 'package:maittx/services/song/netease_account_service.dart';
import 'package:maittx/widgets/cached_cover_image.dart';
import 'package:maittx/widgets/netease_login_dialog.dart';

/// 音源管理与完整版切换弹窗：
/// - 全局开关：默认优先完整版
/// - 当前曲目一键切换「完整版 / 舞萌原版」
/// - 搜索并手动选择网易云完整版候选
/// - 配置自定义音乐 API 地址（预留扩展）
Future<void> showMusicAudioSourceSheet(
  BuildContext context, {
  required Song song,
  required MusicPlaybackController playback,
  required Color accentColor,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => _MusicAudioSourceSheet(
      song: song,
      playback: playback,
      accentColor: accentColor,
    ),
  );
}

class _MusicAudioSourceSheet extends StatefulWidget {
  final Song song;
  final MusicPlaybackController playback;
  final Color accentColor;

  const _MusicAudioSourceSheet({
    required this.song,
    required this.playback,
    required this.accentColor,
  });

  @override
  State<_MusicAudioSourceSheet> createState() => _MusicAudioSourceSheetState();
}

class _MusicAudioSourceSheetState extends State<_MusicAudioSourceSheet> {
  late final TextEditingController _queryController;
  List<FullAudioCandidate> _candidates = const [];
  bool _searching = false;
  bool _hasSearched = false;
  bool _switching = false;
  String _customApiUrl = '';

  @override
  void initState() {
    super.initState();
    _queryController = TextEditingController(text: widget.song.title);
    _loadCustomApi();
    NeteaseAccountService.instance.ensureInitialized();
    FullAudioSourceService.instance.ensureVersionPreferenceLoaded();
  }

  Future<void> _openNeteaseLogin() async {
    final profile = await showNeteaseLoginDialog(context);
    if (profile == null || !mounted) return;
    // 登录成功后立刻按新 VIP 权限刷新当前曲目完整版
    await FullAudioSourceService.instance.invalidateForSong(widget.song);
    if (!mounted) return;
    await widget.playback.switchCurrentTrackToFull(forceRefresh: true);
  }

  Future<void> _logoutNetease() async {
    await NeteaseAccountService.instance.logout();
    FullAudioSourceService.instance.clearTransientCache();
    if (!mounted) return;
    Fluttertoast.showToast(msg: '已退出网易云账号');
  }

  Widget _buildNeteaseAccountCard() {
    return ValueListenableBuilder<NeteaseAccountProfile?>(
      valueListenable: NeteaseAccountService.instance.account,
      builder: (context, account, _) {
        return ValueListenableBuilder<NeteaseAudioQuality>(
          valueListenable: NeteaseAccountService.instance.preferredQuality,
          builder: (context, quality, __) {
            return Container(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
              padding: const EdgeInsets.fromLTRB(12, 10, 10, 10),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: account != null
                      ? const Color(0xFFE60026).withValues(alpha: 0.45)
                      : Colors.white.withValues(alpha: 0.10),
                ),
              ),
              child: account == null
                  ? Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: const Color(0xFFE60026).withValues(alpha: 0.18),
                            shape: BoxShape.circle,
                          ),
                          alignment: Alignment.center,
                          child: const Icon(
                            Icons.music_note_rounded,
                            color: Color(0xFFFF4B5C),
                            size: 18,
                          ),
                        ),
                        const SizedBox(width: 10),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '登录网易云账号',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              SizedBox(height: 1),
                              Text(
                                '解锁 VIP 完整版高音质，告别试听拦截',
                                style: TextStyle(
                                  color: Colors.white54,
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                        FilledButton(
                          onPressed: _openNeteaseLogin,
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFFE60026),
                            foregroundColor: Colors.white,
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                          ),
                          child: const Text(
                            '去登录',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            ClipOval(
                              child: account.avatarUrl.isNotEmpty
                                  ? CachedCoverImage(
                                      imageUrl: account.avatarUrl,
                                      width: 34,
                                      height: 34,
                                      memCacheWidth: 80,
                                      memCacheHeight: 80,
                                      fit: BoxFit.cover,
                                    )
                                  : Container(
                                      width: 34,
                                      height: 34,
                                      color: const Color(0xFFE60026)
                                          .withValues(alpha: 0.25),
                                      alignment: Alignment.center,
                                      child: const Icon(
                                        Icons.person_rounded,
                                        color: Colors.white70,
                                        size: 18,
                                      ),
                                    ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          account.nickname,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 13.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                          vertical: 1.5,
                                        ),
                                        decoration: BoxDecoration(
                                          color: account.isVip
                                              ? const Color(0xFFFFB74D)
                                                    .withValues(alpha: 0.22)
                                              : Colors.white.withValues(
                                                  alpha: 0.12,
                                                ),
                                          borderRadius: BorderRadius.circular(
                                            6,
                                          ),
                                        ),
                                        child: Text(
                                          account.isVip ? '黑胶 VIP' : '已登录',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w700,
                                            color: account.isVip
                                                ? const Color(0xFFFFCC80)
                                                : Colors.white70,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 1),
                                  Text(
                                    '音质偏好：${quality.label}',
                                    style: TextStyle(
                                      color: Colors.white.withValues(
                                        alpha: 0.55,
                                      ),
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            TextButton(
                              onPressed: _logoutNetease,
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.white54,
                                visualDensity: VisualDensity.compact,
                              ),
                              child: const Text(
                                '退出',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: NeteaseAudioQuality.values.map((q) {
                            final selected = q == quality;
                            return Material(
                              color: selected
                                  ? const Color(0xFF4F7CFF)
                                  : const Color(0xFF262B3B),
                              borderRadius: BorderRadius.circular(999),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(999),
                                onTap: () async {
                                  HapticFeedback.selectionClick();
                                  await NeteaseAccountService.instance
                                      .setPreferredQuality(q);
                                  FullAudioSourceService.instance
                                      .clearTransientCache();
                                  Fluttertoast.showToast(
                                    msg: '音质已切换为 ${q.label}',
                                  );
                                  await widget.playback
                                      .switchCurrentTrackToFull(
                                        forceRefresh: true,
                                      );
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                      color: selected
                                          ? const Color(0xFF8AB4FF)
                                          : Colors.white.withValues(
                                              alpha: 0.16,
                                            ),
                                    ),
                                  ),
                                  child: Text(
                                    q.label,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: selected
                                          ? Colors.white
                                          : Colors.white.withValues(
                                              alpha: 0.88,
                                            ),
                                      fontWeight: selected
                                          ? FontWeight.w700
                                          : FontWeight.w500,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                    ),
            );
          },
        );
      },
    );
  }

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _loadCustomApi() async {
    final url = await FullAudioSourceService.instance.getCustomApiTemplate();
    if (!mounted) return;
    setState(() => _customApiUrl = url);
  }

  Future<void> _searchCandidates() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _searching = true;
      _hasSearched = true;
    });
    final list = await FullAudioSourceService.instance.searchCandidates(
      widget.song,
      customQuery: _queryController.text.trim(),
    );
    if (!mounted) return;
    setState(() {
      _candidates = list;
      _searching = false;
    });
  }

  Future<void> _applyCandidate(FullAudioCandidate candidate) async {
    if (_switching) return;
    setState(() => _switching = true);
    HapticFeedback.lightImpact();
    final ok = await widget.playback.switchCurrentTrackToFull(
      candidate: candidate,
    );
    if (!mounted) return;
    setState(() => _switching = false);
    if (ok) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _openCustomApiDialog() async {
    final controller = TextEditingController(text: _customApiUrl);
    final saved = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: const Color(0xFF191D29),
        title: const Text(
          '自定义完整版音乐 API',
          style: TextStyle(color: Colors.white, fontSize: 17),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '填写返回包含 url（可选 lrc/title/artist/duration）JSON 的接口地址，支持占位符 {title}、{artist}、{songId}。留空则使用网易云完整版音源。',
              style: TextStyle(
                fontSize: 12,
                color: Colors.white.withValues(alpha: 0.65),
                height: 1.4,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              style: const TextStyle(color: Colors.white, fontSize: 13),
              decoration: InputDecoration(
                hintText: 'https://your-api/match?title={title}&artist={artist}',
                hintStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.35),
                  fontSize: 12,
                ),
                filled: true,
                fillColor: Colors.white.withValues(alpha: 0.08),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            style: TextButton.styleFrom(foregroundColor: Colors.white70),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(''),
            style: TextButton.styleFrom(
              foregroundColor: const Color(0xFFFF8A80),
            ),
            child: const Text('清空'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF4F7CFF),
              foregroundColor: Colors.white,
            ),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (saved == null || !mounted) return;
    await FullAudioSourceService.instance.setCustomApiTemplate(saved);
    setState(() => _customApiUrl = saved);
    Fluttertoast.showToast(
      msg: saved.isEmpty ? '已清除自定义音乐 API' : '已保存自定义音乐 API',
    );
  }

  Widget _buildVersionPreferenceRow() {
    return ValueListenableBuilder<NeteaseVersionPreference>(
      valueListenable: FullAudioSourceService.instance.versionPreference,
      builder: (context, preference, _) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(18, 2, 16, 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '网易云版本偏好',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      preference.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.52),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (
                    int i = 0;
                    i < NeteaseVersionPreference.values.length;
                    i++
                  ) ...[
                    if (i > 0) const SizedBox(width: 6),
                    Builder(
                      builder: (context) {
                        final item = NeteaseVersionPreference.values[i];
                        final selected = item == preference;
                        return Material(
                          color: selected
                              ? const Color(0xFF4F7CFF)
                              : const Color(0xFF262B3B),
                          borderRadius: BorderRadius.circular(999),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(999),
                            onTap: _switching || selected
                                ? null
                                : () async {
                                    HapticFeedback.selectionClick();
                                    setState(() => _switching = true);
                                    try {
                                      Fluttertoast.showToast(
                                        msg: '网易云已切换为优先匹配${item.label}',
                                      );
                                      await widget.playback
                                          .setNeteaseVersionPreference(item);
                                      if (mounted && _hasSearched) {
                                        await _searchCandidates();
                                      }
                                    } finally {
                                      if (mounted) {
                                        setState(() => _switching = false);
                                      }
                                    }
                                  },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 11,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(999),
                                border: Border.all(
                                  color: selected
                                      ? const Color(0xFF8AB4FF)
                                      : Colors.white.withValues(alpha: 0.16),
                                ),
                              ),
                              child: Text(
                                item.label,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: selected
                                      ? Colors.white
                                      : Colors.white.withValues(alpha: 0.88),
                                  fontWeight: selected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  String _formatDuration(Duration? d) {
    if (d == null || d <= Duration.zero) return '--:--';
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final maxHeight = MediaQuery.sizeOf(context).height * 0.80;

    return Theme(
      data: ThemeData.dark(useMaterial3: true).copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4F7CFF),
          brightness: Brightness.dark,
        ),
      ),
      child: Material(
        color: const Color(0xFF171A23),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        clipBehavior: Clip.antiAlias,
        child: SizedBox(
          height: maxHeight,
          child: ValueListenableBuilder<ActiveTrackSourceInfo?>(
        valueListenable: widget.playback.activeTrackSource,
        builder: (context, sourceInfo, _) {
          final isFull = sourceInfo?.kind == AudioTrackKind.full;
          final isResolving = sourceInfo?.isResolving ?? false;

          return Column(
            children: [
              const SizedBox(height: 10),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white24,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 12, 12, 8),
                child: Row(
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '音源与完整版切换',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            '仅完整版显示同步歌词，舞萌原版不显示歌词',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Colors.white54,
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _openCustomApiDialog,
                      style: TextButton.styleFrom(
                        foregroundColor: widget.accentColor,
                      ),
                      icon: const Icon(Icons.api_rounded, size: 16),
                      label: Text(
                        _customApiUrl.isEmpty ? '自定义API' : '已配API',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
              _buildNeteaseAccountCard(),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Row(
                  children: [
                    Expanded(
                      child: _SourceModeCard(
                        title: isFull
                            ? (sourceInfo?.providerLabel ?? '完整版')
                            : '完整版音源',
                        subtitle: isFull
                            ? '当前生效 · 已开启同步歌词'
                            : (isResolving ? '正在匹配完整版...' : '网易云完整版，带精准歌词'),
                        selected: isFull,
                        accentColor: widget.accentColor,
                        icon: Icons.high_quality_rounded,
                        onTap: _switching
                            ? null
                            : () async {
                                HapticFeedback.selectionClick();
                                await widget.playback.switchCurrentTrackToFull(
                                  forceRefresh: !isFull,
                                );
                              },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _SourceModeCard(
                        title: '舞萌原版',
                        subtitle: !isFull ? '当前生效 · 不显示歌词' : '落雪游戏剪裁版，无歌词',
                        selected: !isFull,
                        accentColor: widget.accentColor,
                        icon: Icons.sports_esports_rounded,
                        onTap: _switching
                            ? null
                            : () async {
                                HapticFeedback.selectionClick();
                                await widget.playback
                                    .switchCurrentTrackToMaimaiCut();
                                if (context.mounted) {
                                  Navigator.of(context).pop();
                                }
                              },
                      ),
                    ),
                  ],
                ),
              ),
              SwitchListTile.adaptive(
                dense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 18),
                title: const Text(
                  '默认优先播放网易云音源',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                subtitle: Text(
                  '找不到可用音源时自动无感回退舞萌原版',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.52),
                    fontSize: 11.5,
                  ),
                ),
                activeTrackColor: const Color(0xFF4F7CFF),
                activeThumbColor: Colors.white,
                inactiveTrackColor: Colors.white24,
                inactiveThumbColor: Colors.white70,
                value: widget.playback.preferFullVersion,
                onChanged: (value) async {
                  HapticFeedback.selectionClick();
                  await widget.playback.setPreferFullVersion(value);
                  if (mounted) setState(() {});
                },
              ),
              _buildVersionPreferenceRow(),
              Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _queryController,
                        onTapOutside: (_) =>
                            FocusManager.instance.primaryFocus?.unfocus(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                        ),
                        textInputAction: TextInputAction.search,
                        onSubmitted: (_) => _searchCandidates(),
                        decoration: InputDecoration(
                          hintText: '手动搜索其他网易云完整版音源',
                          hintStyle: TextStyle(
                            color: Colors.white.withValues(alpha: 0.42),
                            fontSize: 12.5,
                          ),
                          prefixIcon: const Icon(
                            Icons.search_rounded,
                            size: 18,
                            color: Colors.white60,
                          ),
                          filled: true,
                          fillColor: Colors.white.withValues(alpha: 0.08),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(20),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _searching ? null : _searchCandidates,
                      style: FilledButton.styleFrom(
                        backgroundColor: const Color(0xFF4F7CFF),
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: Colors.white12,
                        disabledForegroundColor: Colors.white54,
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                      ),
                      child: const Text('搜音源'),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: _searching || _switching
                    ? Center(
                        child: CircularProgressIndicator(
                          color: widget.accentColor,
                        ),
                      )
                    : !_hasSearched
                    ? Center(
                        child: Text(
                          '点击「搜音源」可手动挑选网易云完整版音频',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.48),
                            fontSize: 12.5,
                          ),
                        ),
                      )
                    : _candidates.isEmpty
                    ? Center(
                        child: Text(
                          '未找到完整版候选，可调整关键词后重试',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.56),
                            fontSize: 13,
                          ),
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        itemCount: _candidates.length,
                        separatorBuilder: (_, __) => Divider(
                          height: 1,
                          indent: 18,
                          endIndent: 18,
                          color: Colors.white.withValues(alpha: 0.06),
                        ),
                        itemBuilder: (context, index) {
                          final c = _candidates[index];
                          final isGameVer =
                              FullAudioSourceService.isGameVersionCandidate(
                                c.title,
                                c.album,
                              );
                          return ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 2,
                            ),
                            title: Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    c.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                if (isGameVer) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 5,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(
                                        0xFF4F7CFF,
                                      ).withValues(alpha: 0.24),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text(
                                      'Game Ver',
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                        color: Color(0xFF9BC0FF),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            subtitle: Text(
                              '${c.artist}${c.album.isNotEmpty ? ' · ${c.album}' : ''}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.62),
                                fontSize: 12,
                              ),
                            ),
                            trailing: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(
                                  _formatDuration(c.duration),
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  c.providerLabel,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    color: c.provider == 'netease'
                                        ? widget.accentColor
                                        : Colors.pinkAccent.shade100,
                                  ),
                                ),
                              ],
                            ),
                            onTap: () => _applyCandidate(c),
                          );
                        },
                      ),
              ),
            ],
          );
        },
      ),
        ),
      ),
    );
  }
}

class _SourceModeCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool selected;
  final Color accentColor;
  final IconData icon;
  final VoidCallback? onTap;

  const _SourceModeCard({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.accentColor,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: selected
          ? accentColor.withValues(alpha: 0.18)
          : Colors.white.withValues(alpha: 0.07),
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? accentColor
                  : Colors.white.withValues(alpha: 0.10),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    icon,
                    size: 17,
                    color: selected ? accentColor : Colors.white70,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: selected ? Colors.white : Colors.white70,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: Colors.white.withValues(alpha: 0.56),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
