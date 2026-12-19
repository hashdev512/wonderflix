import 'package:flutter/foundation.dart';

import '../../core/history/history_models.dart';
import '../../core/jellyfin/item_models.dart';

/// Scheda attiva della cronologia visioni.
enum HistoryTab {
  all,
  movies,
  series;

  static HistoryTab parse(String? raw) => switch (raw) {
        'movies' => movies,
        'series' => series,
        _ => all,
      };
}

final _monthWirePattern = RegExp(r'^(\d{4})-(\d{2})$');

/// Mese di calendario per filtrare e raggruppare la cronologia.
@immutable
class HistoryMonth implements Comparable<HistoryMonth> {
  const HistoryMonth(this.year, this.month);

  final int year;
  final int month;

  String get wire =>
      '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}';

  DateTime get date => DateTime(year, month);

  static HistoryMonth? parse(String? raw) {
    if (raw == null) return null;
    final match = _monthWirePattern.firstMatch(raw);
    if (match == null) return null;
    final year = int.tryParse(match.group(1)!);
    final month = int.tryParse(match.group(2)!);
    if (year == null || month == null || month < 1 || month > 12) return null;
    return HistoryMonth(year, month);
  }

  @override
  bool operator ==(Object other) =>
      other is HistoryMonth && other.year == year && other.month == month;

  @override
  int get hashCode => Object.hash(year, month);

  @override
  int compareTo(HistoryMonth other) {
    final byYear = year.compareTo(other.year);
    return byYear != 0 ? byYear : month.compareTo(other.month);
  }

  @override
  String toString() => wire;
}

const Object _keep = Object();

/// Filtri scelti dall'utente nella pagina Cronologia.
@immutable
class HistoryFilters {
  const HistoryFilters({
    this.month,
    this.search = '',
  });

  final HistoryMonth? month;
  final String search;

  bool get hasFilters => month != null || search.trim().isNotEmpty;

  HistoryFilters copyWith({
    Object? month = _keep,
    String? search,
  }) =>
      HistoryFilters(
        month: identical(month, _keep) ? this.month : month as HistoryMonth?,
        search: search ?? this.search,
      );
}

enum HistorySectionKind { today, yesterday, thisWeek, month, undated }

class HistorySection {
  const HistorySection({
    required this.kind,
    this.month,
    required this.entries,
  });

  final HistorySectionKind kind;
  final HistoryMonth? month;
  final List<WatchHistoryEntry> entries;
}

class HistoryView {
  const HistoryView({
    required this.totalCount,
    required this.moviesCount,
    required this.episodesCount,
    required this.tabCount,
    required this.filteredCount,
    required this.availableMonths,
    required this.sections,
    required this.hero,
  });

  final int totalCount;
  final int moviesCount;
  final int episodesCount;
  final int tabCount;
  final int filteredCount;
  final List<HistoryMonth> availableMonths;
  final List<HistorySection> sections;
  final WatchHistoryEntry? hero;

  bool get isEmpty => totalCount == 0;
  bool get tabEmpty => !isEmpty && tabCount == 0;
  bool get noResults => !tabEmpty && tabCount > 0 && filteredCount == 0;
}

/// Filtra e raggruppa cronologicamente le visioni già caricate.
/// I confini giornalieri usano aritmetica di calendario in ora locale per
/// restare sicuri nei cambi dell'ora legale (DST).
HistoryView buildHistoryView(
  List<WatchHistoryEntry> entries,
  HistoryTab tab,
  HistoryFilters filters, {
  required DateTime now,
  Map<String, UserItemData> overrides = const {},
  Set<String> removedItemIds = const {},
  Set<String> removedEntryKeys = const {},
}) {
  final visible = <WatchHistoryEntry>[];
  var moviesCount = 0;
  var episodesCount = 0;

  for (final entry in entries) {
    if (removedItemIds.contains(entry.itemId) ||
        removedEntryKeys.contains(entry.key)) {
      continue;
    }
    final override = overrides[entry.itemId];
    final effective = switch ((entry.source, override)) {
      (HistorySource.jellyfin, final data?) when !data.played => null,
      (HistorySource.log, final data?) => entry.copyWith(isPlayed: data.played),
      _ => entry,
    };
    if (effective == null) continue;
    visible.add(effective);
    if (effective.kind == HistoryKind.movie) {
      moviesCount++;
    } else {
      episodesCount++;
    }
  }

  final inTab = [
    for (final entry in visible)
      if (switch (tab) {
        HistoryTab.all => true,
        HistoryTab.movies => entry.kind == HistoryKind.movie,
        HistoryTab.series => entry.kind == HistoryKind.episode,
      })
        entry,
  ]..sort(_compareEntries);

  final monthsSet = <HistoryMonth>{};
  for (final entry in inTab) {
    final watchedAt = entry.watchedAt;
    if (watchedAt == null) continue;
    final local = watchedAt.toLocal();
    monthsSet.add(HistoryMonth(local.year, local.month));
  }
  final availableMonths = monthsSet.toList()..sort((a, b) => b.compareTo(a));

  final selectedMonth = filters.month;
  final query = filters.search.trim().toLowerCase();

  final filtered = [
    for (final entry in inTab)
      if (_matchesMonth(entry, selectedMonth) && _matchesSearch(entry, query))
        entry,
  ];

  final localNow = now.toLocal();
  final today = DateTime(localNow.year, localNow.month, localNow.day);
  final yesterday = DateTime(localNow.year, localNow.month, localNow.day - 1);
  final weekStart = DateTime(localNow.year, localNow.month, localNow.day - 6);

  final todayEntries = <WatchHistoryEntry>[];
  final yesterdayEntries = <WatchHistoryEntry>[];
  final weekEntries = <WatchHistoryEntry>[];
  final byMonth = <HistoryMonth, List<WatchHistoryEntry>>{};
  final undatedEntries = <WatchHistoryEntry>[];

  for (final entry in filtered) {
    final watchedAt = entry.watchedAt;
    if (watchedAt == null) {
      undatedEntries.add(entry);
      continue;
    }
    final local = watchedAt.toLocal();
    final day = DateTime(local.year, local.month, local.day);
    if (!day.isBefore(today)) {
      todayEntries.add(entry);
    } else if (day == yesterday) {
      yesterdayEntries.add(entry);
    } else if (!day.isBefore(weekStart)) {
      weekEntries.add(entry);
    } else {
      final month = HistoryMonth(local.year, local.month);
      (byMonth[month] ??= []).add(entry);
    }
  }

  final sortedMonths = byMonth.keys.toList()..sort((a, b) => b.compareTo(a));
  final sections = <HistorySection>[
    if (todayEntries.isNotEmpty)
      HistorySection(kind: HistorySectionKind.today, entries: todayEntries),
    if (yesterdayEntries.isNotEmpty)
      HistorySection(
          kind: HistorySectionKind.yesterday, entries: yesterdayEntries),
    if (weekEntries.isNotEmpty)
      HistorySection(kind: HistorySectionKind.thisWeek, entries: weekEntries),
    for (final month in sortedMonths)
      HistorySection(
        kind: HistorySectionKind.month,
        month: month,
        entries: byMonth[month]!,
      ),
    if (undatedEntries.isNotEmpty)
      HistorySection(
          kind: HistorySectionKind.undated, entries: undatedEntries),
  ];

  final heroPool = filtered.isNotEmpty ? filtered : inTab;
  final hero = heroPool.isEmpty
      ? null
      : heroPool.firstWhere(
          (e) => e.backdropItemId != null && e.backdropImageTag != null,
          orElse: () => heroPool.first,
        );

  return HistoryView(
    totalCount: visible.length,
    moviesCount: moviesCount,
    episodesCount: episodesCount,
    tabCount: inTab.length,
    filteredCount: filtered.length,
    availableMonths: availableMonths,
    sections: sections,
    hero: hero,
  );
}

bool _matchesMonth(WatchHistoryEntry entry, HistoryMonth? month) {
  if (month == null) return true;
  final watchedAt = entry.watchedAt;
  if (watchedAt == null) return false;
  final local = watchedAt.toLocal();
  return local.year == month.year && local.month == month.month;
}

bool _matchesSearch(WatchHistoryEntry entry, String query) {
  if (query.isEmpty) return true;
  if (entry.title.toLowerCase().contains(query)) return true;
  final seriesName = entry.seriesName;
  if (seriesName != null && seriesName.toLowerCase().contains(query)) {
    return true;
  }
  final paddedCode = entry.episodeLabel;
  if (paddedCode != null && paddedCode.toLowerCase().contains(query)) {
    return true;
  }
  final season = entry.seasonNumber;
  final episode = entry.episodeNumber;
  if (season != null && episode != null) {
    final compact = 's${season}e$episode';
    if (compact.contains(query)) return true;
  }
  final year = entry.productionYear;
  if (year != null && year.toString().contains(query)) return true;
  return false;
}

int _compareEntries(WatchHistoryEntry a, WatchHistoryEntry b) {
  final da = a.watchedAt;
  final db = b.watchedAt;
  if (da != null && db != null) {
    final byDate = db.compareTo(da);
    if (byDate != 0) return byDate;
    final byItem = a.itemId.compareTo(b.itemId);
    if (byItem != 0) return byItem;
    return (a.entryId ?? '').compareTo(b.entryId ?? '');
  }
  if (da != null) return -1;
  if (db != null) return 1;
  final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
  if (byTitle != 0) return byTitle;
  return a.itemId.compareTo(b.itemId);
}
