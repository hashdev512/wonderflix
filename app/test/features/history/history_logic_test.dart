import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/history/history_models.dart';
import 'package:wonderflix/core/jellyfin/item_models.dart';
import 'package:wonderflix/features/history/history_logic.dart';

WatchHistoryEntry _movie(
  String id,
  String title, {
  DateTime? watchedAt,
  int? year,
  String? entryId,
  HistorySource source = HistorySource.jellyfin,
  bool isPlayed = true,
  String? backdropItemId,
  String? backdropImageTag,
}) =>
    WatchHistoryEntry(
      entryId: entryId,
      itemId: id,
      kind: HistoryKind.movie,
      title: title,
      productionYear: year,
      watchedAt: watchedAt,
      source: source,
      isPlayed: isPlayed,
      backdropItemId: backdropItemId,
      backdropImageTag: backdropImageTag,
    );

WatchHistoryEntry _episode(
  String id,
  String title, {
  required String seriesName,
  String seriesId = 'ser-1',
  int season = 1,
  int episode = 1,
  DateTime? watchedAt,
  String? entryId,
  HistorySource source = HistorySource.log,
}) =>
    WatchHistoryEntry(
      entryId: entryId,
      itemId: id,
      kind: HistoryKind.episode,
      title: title,
      seriesId: seriesId,
      seriesName: seriesName,
      seasonNumber: season,
      episodeNumber: episode,
      watchedAt: watchedAt,
      source: source,
    );

void main() {
  test('HistoryTab.parse handles known and unknown values', () {
    expect(HistoryTab.parse('movies'), HistoryTab.movies);
    expect(HistoryTab.parse('series'), HistoryTab.series);
    expect(HistoryTab.parse('all'), HistoryTab.all);
    expect(HistoryTab.parse('bogus'), HistoryTab.all);
    expect(HistoryTab.parse(null), HistoryTab.all);
  });

  test('HistoryMonth parse, wire, compareTo, equality', () {
    final dec = HistoryMonth.parse('2026-12');
    final jan = HistoryMonth.parse('2026-01');
    expect(dec, const HistoryMonth(2026, 12));
    expect(dec!.wire, '2026-12');
    expect(jan!.wire, '2026-01');
    expect(jan.date, DateTime(2026, 1));
    expect(jan.compareTo(dec), lessThan(0));
    expect(dec, isNot(jan));
    expect(HistoryMonth.parse('2026-00'), isNull);
    expect(HistoryMonth.parse('2026-13'), isNull);
    expect(HistoryMonth.parse('2026-1'), isNull);
    expect(HistoryMonth.parse('invalid'), isNull);
    expect(HistoryMonth.parse(null), isNull);
  });

  test('HistoryFilters.copyWith clears month with explicit null', () {
    const base = HistoryFilters(month: HistoryMonth(2026, 5), search: 'dune');
    expect(base.hasFilters, isTrue);
    final kept = base.copyWith(search: 'arrival');
    expect(kept.month, const HistoryMonth(2026, 5));
    expect(kept.search, 'arrival');
    final cleared = base.copyWith(month: null, search: '');
    expect(cleared.month, isNull);
    expect(cleared.hasFilters, isFalse);
  });

  test('groups entries using local calendar days (today/yesterday/week/month/undated)',
      () {
    final now = DateTime(2026, 10, 26, 1, 0); // After autumn DST fallback day.
    final entries = [
      _movie('m-today', 'Today Film', watchedAt: DateTime(2026, 10, 26, 0, 5)),
      _movie('m-yest', 'Yesterday Film',
          watchedAt: DateTime(2026, 10, 25, 23, 55)),
      _movie('m-week', 'This Week Film',
          watchedAt: DateTime(2026, 10, 20, 12, 0)),
      _movie('m-oct', 'Earlier Oct Film',
          watchedAt: DateTime(2026, 10, 19, 23, 59)),
      _movie('m-sep', 'Sept Film', watchedAt: DateTime(2026, 9, 10, 18, 0)),
      _movie('m-undated', 'Alpha Undated'),
      _movie('m-undated-b', 'Beta Undated'),
    ];

    final view = buildHistoryView(entries, HistoryTab.all, const HistoryFilters(),
        now: now);
    expect(view.totalCount, 7);
    expect(view.moviesCount, 7);
    expect(view.episodesCount, 0);
    expect(view.sections.map((s) => s.kind), [
      HistorySectionKind.today,
      HistorySectionKind.yesterday,
      HistorySectionKind.thisWeek,
      HistorySectionKind.month,
      HistorySectionKind.month,
      HistorySectionKind.undated,
    ]);
    expect(view.sections[3].month, const HistoryMonth(2026, 10));
    expect(view.sections[4].month, const HistoryMonth(2026, 9));
    expect(view.sections[5].entries.map((e) => e.itemId),
        ['m-undated', 'm-undated-b']);
    expect(view.availableMonths, [
      const HistoryMonth(2026, 10),
      const HistoryMonth(2026, 9),
    ]);
  });

  test('tab filtering, availableMonths per tab, and hero backdrop selection',
      () {
    final now = DateTime(2026, 12, 19, 12);
    final entries = [
      _movie('m1', 'No Backdrop Movie', watchedAt: DateTime(2026, 12, 18)),
      _movie('m2', 'Has Backdrop Movie',
          watchedAt: DateTime(2026, 12, 10),
          backdropItemId: 'm2',
          backdropImageTag: 'b-m2'),
      _episode('e1', 'Pilot',
          seriesName: 'Severance',
          watchedAt: DateTime(2026, 11, 1),
          entryId: 'ent-1'),
    ];

    final moviesView = buildHistoryView(
        entries, HistoryTab.movies, const HistoryFilters(),
        now: now);
    expect(moviesView.totalCount, 3);
    expect(moviesView.moviesCount, 2);
    expect(moviesView.episodesCount, 1);
    expect(moviesView.tabCount, 2);
    expect(moviesView.availableMonths, [const HistoryMonth(2026, 12)]);
    expect(moviesView.hero?.itemId, 'm2');

    final seriesView = buildHistoryView(
        entries, HistoryTab.series, const HistoryFilters(),
        now: now);
    expect(seriesView.tabCount, 1);
    expect(seriesView.availableMonths, [const HistoryMonth(2026, 11)]);
    expect(seriesView.hero?.itemId, 'e1');
  });

  test('search matches title, seriesName, S01E05/S1E5, and productionYear', () {
    final now = DateTime(2026, 12, 19, 12);
    final entries = [
      _movie('m1', 'Blade Runner 2049',
          year: 2017, watchedAt: DateTime(2026, 12, 19)),
      _episode('e1', 'Good News About Hell',
          seriesName: 'Severance',
          season: 1,
          episode: 5,
          watchedAt: DateTime(2026, 12, 18),
          entryId: 'ent-1'),
    ];

    HistoryView search(String q) => buildHistoryView(
          entries,
          HistoryTab.all,
          HistoryFilters(search: q),
          now: now,
        );

    expect(search('blade').filteredCount, 1);
    expect(search('2017').filteredCount, 1);
    expect(search('severance').filteredCount, 1);
    expect(search('S01E05').filteredCount, 1);
    expect(search('s1e5').filteredCount, 1);
    expect(search('nonexistent').noResults, isTrue);
    expect(search('nonexistent').tabEmpty, isFalse);
    expect(search('nonexistent').isEmpty, isFalse);
  });

  test('overrides and removals update jellyfin vs log entries accurately', () {
    final now = DateTime(2026, 12, 19, 12);
    final entries = [
      _movie('m-jf', 'Jellyfin Movie',
          watchedAt: DateTime(2026, 12, 19), source: HistorySource.jellyfin),
      _movie('m-log', 'Logged Movie',
          entryId: 'ent-1',
          watchedAt: DateTime(2026, 12, 18),
          source: HistorySource.log,
          isPlayed: true),
      _movie('m-rem-id', 'Removed By Item',
          watchedAt: DateTime(2026, 12, 17)),
      _movie('m-rem-key', 'Removed By Entry Key',
          entryId: 'ent-2',
          watchedAt: DateTime(2026, 12, 16),
          source: HistorySource.log),
    ];

    final view = buildHistoryView(
      entries,
      HistoryTab.all,
      const HistoryFilters(),
      now: now,
      overrides: const {
        'm-jf': UserItemData(played: false),
        'm-log': UserItemData(played: false),
      },
      removedItemIds: const {'m-rem-id'},
      removedEntryKeys: const {'log:ent-2'},
    );

    expect(view.totalCount, 1);
    final remaining = view.sections.single.entries.single;
    expect(remaining.itemId, 'm-log');
    expect(remaining.isPlayed, isFalse);
  });

  test('empty and tabEmpty flags behave distinctly', () {
    final now = DateTime(2026, 12, 19, 12);
    final emptyView = buildHistoryView(
        const [], HistoryTab.movies, const HistoryFilters(),
        now: now);
    expect(emptyView.isEmpty, isTrue);
    expect(emptyView.tabEmpty, isFalse);
    expect(emptyView.noResults, isFalse);

    final onlyMovie = [_movie('m1', 'Dune', watchedAt: now)];
    final tabEmptyView = buildHistoryView(
        onlyMovie, HistoryTab.series, const HistoryFilters(),
        now: now);
    expect(tabEmptyView.isEmpty, isFalse);
    expect(tabEmptyView.tabEmpty, isTrue);
    expect(tabEmptyView.noResults, isFalse);
  });
}
