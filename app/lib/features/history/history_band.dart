import 'package:flutter/material.dart';

import '../../app/theme.dart';
import '../../core/history/history_models.dart';
import '../../core/jellyfin/item_models.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../ui/form_factor.dart';
import '../catalog/catalog_band.dart';
import 'history_logic.dart';

/// Height of the Watch history hero band.
///
/// Mirrors [myListBandHeight]: compact non-TV layouts include the top safe-area
/// inset so tabs stay clear of the status bar, and empty states with action
/// buttons get extra vertical room.
double historyBandHeight(BuildContext context, {bool action = false}) {
  final form = FormFactor.of(context);
  if (form.tv) return action ? 190 : catalogBandHeight(context);
  if (!form.compact) return catalogBandHeight(context);
  return (action ? 340 : catalogBandHeight(context)) +
      MediaQuery.paddingOf(context).top;
}

/// Builds a synthetic [JellyfinItem] for [CatalogBand] when [hero] has a
/// backdrop item id and tag, so [CatalogBand] loads the backdrop with zero
/// changes to `catalog_band.dart`.
JellyfinItem? historyBandHeroItem(WatchHistoryEntry? hero) {
  final itemId = hero?.backdropItemId;
  final tag = hero?.backdropImageTag;
  if (hero == null || itemId == null || tag == null) return null;
  return JellyfinItem(
    id: itemId,
    name: hero.seriesName ?? hero.title,
    kind: hero.kind == HistoryKind.episode ? ItemKind.series : ItemKind.movie,
    backdropTags: [tag],
  );
}

/// Rich summary line for the Watch history band matching `MyListBand`:
/// bold cream count followed by muted breakdown.
TextSpan historyBandLine(
  AppLocalizations l,
  HistoryTab tab,
  HistoryView view,
) {
  final count = switch (tab) {
    HistoryTab.all => l.historyBandAll(view.totalCount),
    HistoryTab.movies => l.historyBandMovies(view.moviesCount),
    HistoryTab.series => l.historyBandEpisodes(view.episodesCount),
  };
  final breakdown = switch (tab) {
    HistoryTab.all => [
      if (view.moviesCount > 0) l.historyBreakdownMovies(view.moviesCount),
      if (view.episodesCount > 0)
        l.historyBreakdownEpisodes(view.episodesCount),
    ],
    _ => const <String>[],
  };
  return TextSpan(
    children: [
      TextSpan(
        text: count,
        style: const TextStyle(
          color: WfColors.cream,
          fontWeight: FontWeight.w600,
        ),
      ),
      TextSpan(text: breakdown.isEmpty ? '.' : ': ${breakdown.join(', ')}.'),
    ],
  );
}
