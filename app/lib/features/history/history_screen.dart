import 'dart:async';
import 'dart:math';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/motion.dart';
import '../../app/theme.dart';
import '../../core/history/history_models.dart';
import '../../core/jellyfin/item_models.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../ui/form_factor.dart';
import '../../ui/shimmer.dart';
import '../../ui/smooth_scroll.dart';
import '../../ui/states.dart';
import '../catalog/catalog_band.dart';
import '../catalog/catalog_navigation.dart';
import '../catalog/catalog_screen.dart';
import '../library/user_data.dart';
import 'history_band.dart';
import 'history_logic.dart';
import 'history_navigation.dart';
import 'history_providers.dart';
import 'history_row.dart';
import 'history_tools.dart';

/// Chronological Watch history screen with tab switching, month filtering,
/// search, optimistic unwatched/remove actions, pagination, and TV D-pad support.
class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({
    super.key,
    this.tab = HistoryTab.all,
    this.month,
  });

  final HistoryTab tab;
  final HistoryMonth? month;

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen>
    with SingleTickerProviderStateMixin {
  final _scroll = SmoothScrollController();

  /// Crossfade on state transitions (loading / error / data).
  late final _fade = AnimationController(vsync: this, value: 1);

  late HistoryFilters _filters = HistoryFilters(month: widget.month);

  WatchHistoryPage? _basePage;
  final List<WatchHistoryEntry> _extraEntries = [];
  bool _loadingMore = false;

  final Set<String> _removedItemIds = {};
  final Set<String> _removedEntryKeys = {};
  final Set<String> _pendingKeys = {};

  @override
  void didUpdateWidget(HistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tab != widget.tab) {
      _filters = HistoryFilters(month: widget.month);
    } else if (oldWidget.month != widget.month) {
      _filters = _filters.copyWith(month: widget.month);
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    _fade.dispose();
    super.dispose();
  }

  static String _bodyKind(AsyncValue<Object?> state) => state.hasValue
      ? 'data'
      : state.hasError
      ? 'error'
      : 'loading';

  void _syncBasePage(WatchHistoryPage page) {
    if (!identical(_basePage, page)) {
      _basePage = page;
      _extraEntries.clear();
      _loadingMore = false;
    }
  }

  List<WatchHistoryEntry> _mergedEntries(WatchHistoryPage page) {
    if (_extraEntries.isEmpty) return page.entries;
    final seen = <String>{for (final e in page.entries) e.key};
    return [
      ...page.entries,
      for (final e in _extraEntries)
        if (seen.add(e.key)) e,
    ];
  }

  void _onFiltersChanged(HistoryFilters next) {
    final monthChanged = next.month != _filters.month;
    setState(() => _filters = next);
    if (monthChanged && GoRouter.maybeOf(context) != null) {
      openHistory(context, tab: widget.tab, month: next.month);
    }
  }

  void _clearFilters() {
    final hadMonth = _filters.month != null || widget.month != null;
    setState(() => _filters = const HistoryFilters());
    if (hadMonth && GoRouter.maybeOf(context) != null) {
      openHistory(context, tab: widget.tab);
    }
  }

  Future<void> _loadMore(WatchHistoryPage page) async {
    if (_loadingMore) return;
    final basePage = page;
    final l = AppLocalizations.of(context);
    setState(() => _loadingMore = true);
    try {
      final next = await fetchMoreWatchHistory(
        ref,
        startIndex: page.entries.length + _extraEntries.length,
        fromPlugin: page.fromPlugin,
      );
      if (!mounted || !identical(_basePage, basePage)) return;
      setState(() {
        _extraEntries.addAll(next.entries);
        _loadingMore = false;
      });
    } catch (_) {
      if (!mounted || !identical(_basePage, basePage)) return;
      setState(() => _loadingMore = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l.historyLoadMoreFailed)),
      );
    }
  }

  Future<void> _handleAction(WatchHistoryEntry entry) async {
    if (_pendingKeys.contains(entry.key)) return;
    final l = AppLocalizations.of(context);
    final isUnwatchedAction = entry.isPlayed;

    setState(() {
      _pendingKeys.add(entry.key);
      if (isUnwatchedAction) {
        _removedItemIds.add(entry.itemId);
      } else {
        _removedEntryKeys.add(entry.key);
      }
    });

    try {
      if (isUnwatchedAction) {
        await markHistoryItemUnwatched(ref, entry);
      } else {
        await removeHistoryLogEntry(ref, entry);
      }
      if (!mounted) return;
      setState(() => _pendingKeys.remove(entry.key));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isUnwatchedAction
                ? l.historyMarkedUnwatched
                : l.historyEntryRemoved,
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _pendingKeys.remove(entry.key);
        if (isUnwatchedAction) {
          _removedItemIds.remove(entry.itemId);
        } else {
          _removedEntryKeys.remove(entry.key);
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l.historyActionFailed)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final form = FormFactor.of(context);
    final tv = form.tv;
    final side = tv ? 24.0 : (form.compact ? 16.0 : 32.0);
    final now = clock.now();

    ref.listen(watchHistoryProvider, (previous, next) {
      if (next.hasValue && !identical(next.value, previous?.value)) {
        _syncBasePage(next.value!);
      }
      if (previous == null || _bodyKind(previous) == _bodyKind(next)) return;
      _fade
        ..duration = WfMotion.of(context).duration(WfMotion.medium)
        ..forward(from: 0);
    });

    final overrides = ref.watch(userDataOverridesProvider);

    final tabs = Row(
      mainAxisSize: MainAxisSize.min,
      spacing: form.compact ? 14 : 20,
      children: [
        for (final (tab, label) in [
          (HistoryTab.all, l.catalogAll),
          (HistoryTab.movies, l.navMovies),
          (HistoryTab.series, l.navSeries),
        ])
          CatalogBandTab(
            key: ValueKey('history-tab-${tab.name}'),
            label: label,
            selected: widget.tab == tab,
            onTap: () => openHistory(context, tab: tab),
          ),
      ],
    );

    Widget top(Widget sliver) => tv
        ? tvScrollOnFocus(scroll: _scroll, offset: () => 0, child: sliver)
        : sliver;

    Widget band({
      required double height,
      Widget? tabs,
      JellyfinItem? hero,
      InlineSpan? line,
      Widget? action,
    }) => top(
      SliverToBoxAdapter(
        child: CatalogBand(
          title: l.navHistory.toUpperCase(),
          height: height,
          tabs: tabs,
          hero: hero,
          line: line,
          action: action,
        ),
      ),
    );

    final plainHeight = historyBandHeight(context);
    final actionHeight = historyBandHeight(context, action: true);

    final slivers = ref
        .watch(watchHistoryProvider)
        .when(
          skipLoadingOnReload: true,
          loading: () => [
            band(height: plainHeight, tabs: tabs),
            SliverPadding(
              padding: EdgeInsets.fromLTRB(side, 16, side, 32),
              sliver: SliverToBoxAdapter(
                child: _HistoryListSkeleton(
                  key: const ValueKey('history-loading'),
                  compact: form.compact && !tv,
                ),
              ),
            ),
          ],
          error: (error, _) => [
            band(height: plainHeight, tabs: tabs),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 48),
                child: ErrorView(
                  error: error,
                  onRetry: () => ref.invalidate(watchHistoryProvider),
                ),
              ),
            ),
          ],
          data: (page) {
            _syncBasePage(page);
            final allEntries = _mergedEntries(page);
            final effectiveFilters =
                tv ? _filters.copyWith(search: '') : _filters;
            final view = buildHistoryView(
              allEntries,
              widget.tab,
              effectiveFilters,
              now: now,
              overrides: overrides,
              removedItemIds: _removedItemIds,
              removedEntryKeys: _removedEntryKeys,
            );

            if (view.isEmpty) {
              return [
                band(
                  height: actionHeight,
                  line: TextSpan(text: l.historyEmpty),
                  action: Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      _go(l, ItemKind.movie, autofocus: tv),
                      _go(l, ItemKind.series, autofocus: false),
                    ],
                  ),
                ),
              ];
            }

            if (view.tabEmpty) {
              final movies = widget.tab == HistoryTab.movies;
              return [
                band(
                  height: actionHeight,
                  tabs: tabs,
                  line: TextSpan(
                    text: movies
                        ? l.historyEmptyMovies
                        : l.historyEmptySeries,
                  ),
                  action: _go(
                    l,
                    movies ? ItemKind.movie : ItemKind.series,
                    autofocus: tv,
                  ),
                ),
              ];
            }

            final hasMore = allEntries.length < page.totalCount;
            final listSlivers = <Widget>[
              for (final (sectionIndex, section) in view.sections.indexed)
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: side),
                  sliver: SliverMainAxisGroup(
                    slivers: [
                      SliverToBoxAdapter(
                        child: _SectionHeader(
                          label: _sectionLabel(l, section),
                          count: section.entries.length,
                          highlight: section.kind == HistorySectionKind.today,
                        ),
                      ),
                      SliverList.builder(
                        itemCount: section.entries.length,
                        itemBuilder: (context, index) {
                          final entry = section.entries[index];
                          final autofocus =
                              tv && sectionIndex == 0 && index == 0;
                          return HistoryRow(
                            key: ValueKey('history-item-${entry.key}'),
                            entry: entry,
                            now: now,
                            pending: _pendingKeys.contains(entry.key),
                            autofocus: autofocus,
                            onAction: () => unawaited(_handleAction(entry)),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              if (hasMore)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(side, 8, side, 32),
                    child: Center(
                      child: OutlinedButton(
                        key: const ValueKey('history-load-more'),
                        onPressed:
                            _loadingMore ? null : () => unawaited(_loadMore(page)),
                        child: _loadingMore
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(l.historyLoadMore),
                      ),
                    ),
                  ),
                )
              else
                const SliverToBoxAdapter(child: SizedBox(height: 24)),
            ];

            return [
              band(
                height: plainHeight,
                tabs: tabs,
                hero: historyBandHeroItem(view.hero),
                line: historyBandLine(l, widget.tab, view),
              ),
              top(
                SliverPadding(
                  padding: EdgeInsets.symmetric(horizontal: side),
                  sliver: SliverToBoxAdapter(
                    child: HistoryTools(
                      view: view,
                      filters: _filters,
                      autofocus: tv && view.noResults,
                      onChanged: _onFiltersChanged,
                      onClear: _clearFilters,
                    ),
                  ),
                ),
              ),
              if (view.noResults)
                SliverToBoxAdapter(child: _noResults(l))
              else if (tv)
                tvScrollOnFocus(
                  scroll: _scroll,
                  offset: () => max(_scroll.offset, plainHeight),
                  child: SliverMainAxisGroup(slivers: listSlivers),
                )
              else
                ...listSlivers,
            ];
          },
        );

    return CustomScrollView(
      controller: _scroll,
      primary: false,
      slivers: [
        slivers.first,
        if (slivers.length > 1)
          SliverFadeTransition(
            opacity: _fade,
            sliver: SliverMainAxisGroup(slivers: slivers.sublist(1)),
          ),
      ],
    );
  }

  String _sectionLabel(AppLocalizations l, HistorySection section) =>
      switch (section.kind) {
        HistorySectionKind.today => l.historySectionToday,
        HistorySectionKind.yesterday => l.historySectionYesterday,
        HistorySectionKind.thisWeek => l.historySectionThisWeek,
        HistorySectionKind.month => formatHistoryMonth(l, section.month!),
        HistorySectionKind.undated => l.historySectionUndated,
      };

  Widget _go(AppLocalizations l, ItemKind kind, {required bool autofocus}) =>
      kind == ItemKind.movie
          ? FilledButton(
              autofocus: autofocus,
              onPressed: () => openCatalog(context, ItemKind.movie),
              child: Text(l.myListGoMovies),
            )
          : OutlinedButton(
              autofocus: autofocus,
              onPressed: () => openCatalog(context, ItemKind.series),
              child: Text(l.myListGoSeries),
            );

  Widget _noResults(AppLocalizations l) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 48),
    child: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            l.historyNoResults,
            textAlign: TextAlign.center,
            style: const TextStyle(color: WfColors.creamMuted),
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: _clearFilters,
            child: Text(l.catalogClearFilters),
          ),
        ],
      ),
    ),
  );
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.label,
    required this.count,
    required this.highlight,
  });

  final String label;
  final int count;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final tv = FormFactor.of(context).tv;
    return Padding(
      padding: EdgeInsets.only(top: tv ? 12 : 18, bottom: 10),
      child: Semantics(
        header: true,
        child: Container(
          padding: const EdgeInsets.only(bottom: 6),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: WfColors.border)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: WfText.display(
                    tv ? 20 : 24,
                    color: highlight ? WfColors.gold : WfColors.cream,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$count',
                style: TextStyle(
                  fontSize: 12,
                  color: WfColors.cream.withValues(alpha: 0.45),
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HistoryListSkeleton extends StatelessWidget {
  const _HistoryListSkeleton({super.key, required this.compact});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final thumbWidth = compact ? 96.0 : 128.0;
    final thumbHeight = compact ? 54.0 : 72.0;
    return WfShimmer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: compact ? 8 : 10,
        children: [
          for (var i = 0; i < 6; i++)
            Container(
              padding: EdgeInsets.all(compact ? 8 : 10),
              decoration: BoxDecoration(
                color: WfColors.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: WfColors.border),
              ),
              child: Row(
                spacing: compact ? 10 : 14,
                children: [
                  SkeletonBox(width: thumbWidth, height: thumbHeight),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 8,
                      children: [
                        FractionallySizedBox(
                          widthFactor: 0.45,
                          child: SkeletonBox(height: compact ? 14 : 16),
                        ),
                        const FractionallySizedBox(
                          widthFactor: 0.3,
                          child: SkeletonBox(height: 12),
                        ),
                        const FractionallySizedBox(
                          widthFactor: 0.22,
                          child: SkeletonBox(height: 10),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
