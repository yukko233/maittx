import 'package:maittx/models/song.dart';

bool songMatchesKeyword(
  Song song,
  String keyword, {
  Iterable<String> customAliases = const [],
}) {
  final normalizedKeyword = keyword.trim().toLowerCase();
  if (normalizedKeyword.isEmpty) return true;

  return song.title.toLowerCase().contains(normalizedKeyword) ||
      song.artist.toLowerCase().contains(normalizedKeyword) ||
      song.id.toLowerCase().contains(normalizedKeyword) ||
      song.alias.any(
        (alias) => alias.toLowerCase().contains(normalizedKeyword),
      ) ||
      customAliases.any(
        (alias) => alias.toLowerCase().contains(normalizedKeyword),
      );
}
