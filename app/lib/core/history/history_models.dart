/// Modelli della cronologia personale delle visioni (plugin e fallback
/// Jellyfin).
library;

import '../jellyfin/item_models.dart';
import '../jellyfin/json_fields.dart';

enum HistoryKind { movie, episode }

enum HistorySource { log, jellyfin }

class WatchHistoryEntry {
  const WatchHistoryEntry({
    this.entryId,
    required this.itemId,
    required this.kind,
    required this.title,
    this.seriesId,
    this.seriesName,
    this.seasonId,
    this.seasonNumber,
    this.episodeNumber,
    this.productionYear,
    this.runtimeTicks,
    this.watchedAt,
    this.playCount = 1,
    this.source = HistorySource.jellyfin,
    this.isPlayed = true,
    this.primaryImageTag,
    this.seriesPrimaryImageTag,
    this.backdropItemId,
    this.backdropImageTag,
  });

  factory WatchHistoryEntry.fromJson(Map<String, dynamic> json) {
    final kind = jsonString(json, 'Kind')?.toLowerCase() == 'episode'
        ? HistoryKind.episode
        : HistoryKind.movie;
    final source = jsonString(json, 'Source')?.toLowerCase() == 'log'
        ? HistorySource.log
        : HistorySource.jellyfin;
    return WatchHistoryEntry(
      entryId: jsonString(json, 'EntryId'),
      itemId: json['ItemId'] as String,
      kind: kind,
      title: json['Title'] as String? ?? '',
      seriesId: jsonString(json, 'SeriesId'),
      seriesName: jsonString(json, 'SeriesName'),
      seasonId: jsonString(json, 'SeasonId'),
      seasonNumber: jsonInt(json, 'SeasonNumber'),
      episodeNumber: jsonInt(json, 'EpisodeNumber'),
      productionYear: jsonInt(json, 'ProductionYear'),
      runtimeTicks: jsonInt(json, 'RuntimeTicks'),
      watchedAt: jsonDate(json, 'WatchedAt'),
      playCount: jsonInt(json, 'PlayCount') ?? 1,
      source: source,
      isPlayed: json['IsPlayed'] as bool? ?? true,
      primaryImageTag: jsonString(json, 'PrimaryImageTag'),
      seriesPrimaryImageTag: jsonString(json, 'SeriesPrimaryImageTag'),
      backdropItemId: jsonString(json, 'BackdropItemId'),
      backdropImageTag: jsonString(json, 'BackdropImageTag'),
    );
  }

  factory WatchHistoryEntry.fromJellyfinItem(JellyfinItem item) {
    final (backdropItemId, backdropImageTag) = item.backdropTags.isNotEmpty
        ? (item.id, item.backdropTags.first)
        : (item.parentBackdropItemId != null &&
                item.parentBackdropTags.isNotEmpty)
            ? (item.parentBackdropItemId, item.parentBackdropTags.first)
            : (null, null);
    final rawPlayCount = item.userData.playCount;
    return WatchHistoryEntry(
      itemId: item.id,
      kind: item.kind == ItemKind.episode
          ? HistoryKind.episode
          : HistoryKind.movie,
      title: item.name,
      seriesId: item.seriesId,
      seriesName: item.seriesName,
      seasonId: item.seasonId,
      seasonNumber: item.parentIndexNumber,
      episodeNumber: item.indexNumber,
      productionYear: item.productionYear,
      runtimeTicks: item.runTimeTicks,
      watchedAt: item.userData.lastPlayedDate,
      playCount: rawPlayCount > 0 ? rawPlayCount : 1,
      source: HistorySource.jellyfin,
      isPlayed: item.userData.played,
      primaryImageTag: item.imageTags['Primary'],
      seriesPrimaryImageTag: item.seriesPrimaryImageTag,
      backdropItemId: backdropItemId,
      backdropImageTag: backdropImageTag,
    );
  }

  final String? entryId;
  final String itemId;
  final HistoryKind kind;
  final String title;
  final String? seriesId;
  final String? seriesName;
  final String? seasonId;
  final int? seasonNumber;
  final int? episodeNumber;
  final int? productionYear;
  final int? runtimeTicks;
  final DateTime? watchedAt;
  final int playCount;
  final HistorySource source;
  final bool isPlayed;
  final String? primaryImageTag;
  final String? seriesPrimaryImageTag;
  final String? backdropItemId;
  final String? backdropImageTag;

  String get key => entryId != null ? 'log:$entryId' : 'jf:$itemId';

  Duration? get runtime {
    final ticks = runtimeTicks;
    return ticks == null ? null : ticksToDuration(ticks);
  }

  String get detailRoute {
    if (kind == HistoryKind.episode && seriesId != null) {
      final season = seasonId;
      return season == null
          ? '/item/$seriesId'
          : '/item/$seriesId?season=$season';
    }
    return '/item/$itemId';
  }

  String? get episodeLabel {
    final season = seasonNumber;
    final episode = episodeNumber;
    if (season == null || episode == null) return null;
    final s = season.toString().padLeft(2, '0');
    final e = episode.toString().padLeft(2, '0');
    return 'S${s}E$e';
  }

  WatchHistoryEntry copyWith({bool? isPlayed}) => WatchHistoryEntry(
        entryId: entryId,
        itemId: itemId,
        kind: kind,
        title: title,
        seriesId: seriesId,
        seriesName: seriesName,
        seasonId: seasonId,
        seasonNumber: seasonNumber,
        episodeNumber: episodeNumber,
        productionYear: productionYear,
        runtimeTicks: runtimeTicks,
        watchedAt: watchedAt,
        playCount: playCount,
        source: source,
        isPlayed: isPlayed ?? this.isPlayed,
        primaryImageTag: primaryImageTag,
        seriesPrimaryImageTag: seriesPrimaryImageTag,
        backdropItemId: backdropItemId,
        backdropImageTag: backdropImageTag,
      );
}

class WatchHistoryPage {
  const WatchHistoryPage({
    required this.entries,
    required this.totalCount,
    required this.fromPlugin,
  });

  final List<WatchHistoryEntry> entries;
  final int totalCount;
  final bool fromPlugin;
}
