import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../app/error_text.dart';
import '../../app/motion.dart';
import '../../app/theme.dart';
import '../../core/jellyfin/genre_labels.dart';
import '../../core/jellyfin/item_models.dart';
import '../../core/requests/requests_models.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../ui/expandable_text.dart';
import '../../ui/form_factor.dart';
import '../../ui/poster_card.dart';
import '../../ui/staggered_entrance.dart';
import '../../ui/wf_buttons.dart';
import '../../ui/wf_image.dart';
import '../admin/admin_providers.dart';
import '../friends/friends_controller.dart';
import '../home/next_up_hidden.dart';
import '../home/resume_removal.dart';
import '../library/item_labels.dart';
import '../library/library_providers.dart';
import '../library/user_data.dart';
import '../playback/play_launcher.dart';
import '../ratings/friend_ratings_row.dart';
import '../ratings/rate_panel.dart';
import '../reports/reports_providers.dart';
import '../ratings/rating_widgets.dart';
import '../recommendations/recommend_panel.dart';
import '../requests/request_seasons.dart';
import '../social/social_providers.dart';
import '../watch_party/party_mode_menu.dart';
import '../watch_party/watch_party_providers.dart';
import 'detail_providers.dart';
import 'header_parallax.dart';
import 'item_actions_menu.dart';
import 'primary_action.dart';

/// Altezza della testata della scheda (sfondo, logo, dati, azioni).
const detailHeaderHeight = 560.0;

/// Sulla TV, quanto dello schermo resta sotto la testata: si intravede la
/// riga delle stagioni (o il cast) già nella prima schermata.
const tvDetailPeek = 140.0;

/// Altezza minima della testata sulla TV: all'avvio e alla ripresa lo
/// schermo può misurare 0 per un attimo.
const tvDetailHeaderMin = 320.0;

/// Altezza della testata: [detailHeaderHeight]; sulla TV l'altezza dello
/// schermo meno [tvDetailPeek], tra [tvDetailHeaderMin] e
/// [detailHeaderHeight].
double detailHeaderHeightOf(BuildContext context) => FormFactor.of(context).tv
    ? (MediaQuery.sizeOf(context).height - tvDetailPeek)
          .clamp(tvDetailHeaderMin, detailHeaderHeight)
    : detailHeaderHeight;

/// La scheda usa il layout stretto: mai sulla TV, che pure è larga meno di
/// 1024 (i dati e i pulsanti stanno sopra lo sfondo, nella prima schermata).
bool detailCompact(BuildContext context) {
  final form = FormFactor.of(context);
  return form.compact && !form.tv;
}

/// Altezza dello sfondo dietro la testata: nel layout stretto è l'immagine
/// 16:9 sopra i testi.
double detailBackdropHeight(BuildContext context) => detailCompact(context)
    ? MediaQuery.sizeOf(context).width * 9 / 16
    : detailHeaderHeightOf(context);

/// Margine tra il blocco dei testi (fino alla riga dei pulsanti) e il fondo
/// della testata. Sulla TV basta anche lui: sotto la testata resta
/// [tvDetailPeek], più del bordo che lo schermo può tagliare (48 dp).
const detailHeaderTextBottom = 28.0;

/// Elementi della scheda che entrano scaglionati: 4 della testata (titolo,
/// dati, trama, pulsanti) e le righe sotto.
const detailEntranceCount = 8;

/// Esegue [action] (La mia lista, Visto, ...); se fallisce, l'errore in un
/// avviso.
Future<void> runUserDataAction(
  BuildContext context,
  Future<void> Function() action,
) async {
  final l = AppLocalizations.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
  } on Object catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(describeError(l, error))));
  }
}

/// Segna [target] come visto o da vedere e fa rileggere "Prossimo" (anche
/// senza websocket). Per una stagione o la serie ([seriesId] e [seasonId] di
/// quella mostrata) il server cambia anche gli episodi: si rileggono, senza
/// le modifiche locali di prima, e con loro "Riprendi" e il Visto della serie.
Future<void> togglePlayedAndRefresh(
  WidgetRef ref,
  JellyfinItem target, {
  String? seriesId,
  String? seasonId,
}) async {
  final overrides = ref.read(userDataOverridesProvider.notifier);
  final key = seriesId == null || seasonId == null
      ? null
      : (seriesId: seriesId, seasonId: seasonId);
  final episodes = key == null ? null : ref.read(episodesProvider(key)).value;
  await overrides.togglePlayed(target);
  if (key != null) {
    overrides.forget([for (final e in episodes ?? const []) e.id]);
    ref.invalidate(episodesProvider(key));
  }
  ref.read(userDataRevisionProvider.notifier).bump();
}

/// Parte alta di una scheda: logo o titolo, dati, trama, azioni. Lo sfondo
/// è un livello a parte dietro alla pagina (`DetailBackdrop`). I testi sono
/// elementi 0–4 dello `StaggerGroup` della scheda.
class DetailHeader extends ConsumerWidget {
  const DetailHeader({
    super.key,
    required this.item,
    required this.primary,
    this.controller,
    this.rated,
  });

  final JellyfinItem item;

  /// Cosa vota "Vota" sulla TV in una serie: la stagione mostrata (il plugin
  /// accetta solo film e stagioni). `null` finché la stagione non c'è; per i
  /// film è il film stesso.
  final ({JellyfinItem item, String title})? rated;

  /// `null` finché non si sa cosa riprodurre (serie ancora in caricamento).
  final PrimaryAction? primary;

  /// Scroll della pagina: il testo sfuma salendo (spec C §9.1).
  final ScrollController? controller;

  /// Per una serie nella riga "Prossimi episodi": "Togli da Prossimi
  /// episodi", o "Rimetti" se è tolta con l'episodio di adesso. Nessuna voce
  /// se Jellyfin non propone un episodio.
  ExtraItemAction? _nextUpAction(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l,
  ) {
    if (item.kind != ItemKind.series) return null;
    final episode = ref.watch(seriesNextUpProvider(item.id)).value;
    if (episode == null) return null;
    final hidden = ref.watch(nextUpHiddenProvider).value ?? const {};
    return hiddenFromNextUp(hidden, episode)
        ? (
            label: l.nextUpShow,
            icon: LucideIcons.skipForward,
            onSelected: () => unawaited(showInNextUp(context, ref, item.id)),
          )
        : (
            label: l.nextUpHide,
            icon: LucideIcons.skipForward,
            onSelected: () => unawaited(hideFromNextUp(context, ref, episode)),
          );
  }

  /// "Togli da Continua a guardare" per un film o un episodio con un punto
  /// di ripresa; per una serie, per l'episodio che "Riprendi" proporrebbe
  /// (sulla TV le righe degli episodi non hanno il "⋯").
  ExtraItemAction? _resumeAction(
    BuildContext context,
    WidgetRef ref,
    AppLocalizations l,
  ) {
    final target = switch (item.kind) {
      ItemKind.movie || ItemKind.episode => item,
      ItemKind.series => ref.watch(seriesNextEpisodeProvider(item.id)).value,
      _ => null,
    };
    if (target == null ||
        watchUserData(ref, target).playbackPositionTicks <= 0) {
      return null;
    }
    return (
      label: l.resumeHide,
      icon: LucideIcons.history,
      onSelected: () => unawaited(removeFromResume(context, ref, target)),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final userData = watchUserData(ref, item);
    final overrides = ref.read(userDataOverridesProvider.notifier);
    final action = primary;
    final canCreateParty = ref.watch(syncPlayAccessProvider).canCreate;
    final overview = item.overview;
    final hasTrailer = hasTrailerOf(ref, item);
    // Serie della libreria con stagioni che mancano (spec I §9.3): la
    // scheda di Seerr si carica solo per le serie con l'id TMDB.
    final tmdbId = item.kind == ItemKind.series ? item.tmdbId : null;
    final seasonsKey = tmdbId == null
        ? null
        : (
            type: RequestMediaType.tv,
            tmdbId: tmdbId,
            language: Localizations.localeOf(context).languageCode,
          );
    final canRequestSeasons =
        seasonsKey != null && ref.watch(seasonsToRequestProvider(seasonsKey));
    // "Consiglia a…" (spec N §7.2): film e serie, con la funzione del plugin
    // e almeno un amico.
    final canRecommend =
        const {ItemKind.movie, ItemKind.series}.contains(item.kind) &&
        ref.watch(
          socialAvailabilityProvider.select((f) => f.recommendations),
        ) &&
        ref.watch(
          friendsControllerProvider.select(
            (s) => s.snapshot.friends.isNotEmpty,
          ),
        );

    final tv = FormFactor.of(context).tv;
    final compact = detailCompact(context);
    // Vota sulla TV, e sul PC per i film (le serie fuori dalla TV votano
    // dalla riga della stagione); il voto attuale è quello che legge anche
    // `FriendRatingsRow`.
    final target = switch (item.kind) {
      ItemKind.movie => (item: item, title: item.name),
      ItemKind.series => rated,
      _ => null,
    };
    final ratingsOn =
        target != null &&
        (tv || (!compact && item.kind == ItemKind.movie)) &&
        ref.watch(socialAvailabilityProvider.select((f) => f.ratings));
    final ratingsState = ratingsOn
        ? ref.watch(itemRatingsProvider(target.item.id))
        : null;
    final ratings = ratingsState?.value;
    // In errore (o non votabile senza un voto) il pulsante non c'è.
    final canVote =
        ratingsOn &&
        !ratingsState!.hasError &&
        (ratings == null || ratings.canRate || ratings.mine != null);
    // Le azioni, `null` quando non ci sono: sul PC pulsanti con il testo,
    // nello stretto icone e menu "⋯".
    final play = action == null
        ? null
        : WfButton.primary(
            label: primaryActionLabel(l, action),
            icon: LucideIcons.play,
            autofocus: tv,
            onPressed: () => unawaited(playItem(context, ref, action.target)),
          );
    final VoidCallback? restart = action is ResumeAction
        ? () =>
              unawaited(playItem(context, ref, action.target, fromStart: true))
        : null;
    // Film ed episodi; per una serie l'azione riproduce il prossimo
    // episodio da vedere, e la coda parte da lì. Il contesto è quello del
    // pulsante: il menu delle modalità si apre sotto.
    final void Function(BuildContext)? together =
        canCreateParty &&
            action != null &&
            const {
              ItemKind.movie,
              ItemKind.episode,
              ItemKind.series,
            }.contains(item.kind)
        ? (buttonContext) => unawaited(
            watchTogether(
              buttonContext,
              ref,
              action.target,
              start: action is ResumeAction ? action.position : Duration.zero,
            ),
          )
        : null;
    final VoidCallback? trailer = hasTrailer
        ? () => unawaited(playTrailer(context, ref, item))
        : null;
    final VoidCallback? recommend = canRecommend
        ? () => openRecommendPanel(
            context,
            ref,
            RecommendSubject(itemId: item.id, name: item.name),
          )
        : null;
    final VoidCallback? requestSeasons = seasonsKey != null && canRequestSeasons
        ? () => unawaited(
            showRequestSeasonsDialog(context, ref, seasonsKey, item.name),
          )
        : null;
    final favorite = WfIconToggle(
      icon: LucideIcons.heart,
      selected: userData.isFavorite,
      tooltip: userData.isFavorite ? l.actionRemoveFromList : l.actionAddToList,
      onPressed: () => unawaited(
        runUserDataAction(context, () => overrides.toggleFavorite(item)),
      ),
    );
    final played = WfIconToggle(
      icon: LucideIcons.check,
      selected: userData.played,
      tooltip: userData.played ? l.actionMarkUnwatched : l.actionMarkWatched,
      onPressed: () => unawaited(
        runUserDataAction(
          context,
          () => togglePlayedAndRefresh(
            ref,
            item,
            seriesId: item.kind == ItemKind.series ? item.id : null,
            seasonId: rated?.item.id,
          ),
        ),
      ),
    );
    // Quanto manca, sotto il primario (non sulla TV).
    final resumeAt = action is ResumeAction && !tv ? action.position : null;
    final runtime = action?.target.runtime;
    final remaining = resumeAt != null && runtime != null
        ? runtime - resumeAt
        : null;
    final progress = remaining != null && remaining > Duration.zero
        ? Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 120,
                height: 3,
                child: ProgressStrip(
                  progress: (resumeAt!.inMilliseconds / runtime!.inMilliseconds)
                      .clamp(0.0, 1.0),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  l.detailRemaining(shortDuration(l, remaining)),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: WfColors.creamMuted,
                    fontSize: 12,
                  ),
                ),
              ),
            ],
          )
        : null;
    final vote = canVote
        ? _ActionIcon(
            icon: LucideIcons.star,
            label: l.ratingVote,
            selected: ratings?.mine != null,
            onPressed: () => openRatePanel(
              context,
              ref,
              RateSubject(
                item: target.item,
                title: target.title,
                mine: ratings?.mine,
              ),
            ),
          )
        : null;
    final nextUp = _nextUpAction(context, ref, l);
    // Sulla TV il ⋯ della stagione non c'è: lo stesso Visto sta nell'"Altro".
    final shownSeason = item.kind == ItemKind.series && tv ? rated?.item : null;
    final ExtraItemAction? seasonPlayed = shownSeason == null
        ? null
        : (
            label: watchUserData(ref, shownSeason).played
                ? l.detailSeasonMarkUnwatched
                : l.detailSeasonMarkWatched,
            icon: watchUserData(ref, shownSeason).played
                ? LucideIcons.circle
                : LucideIcons.circleCheck,
            onSelected: () => unawaited(
              runUserDataAction(
                context,
                () => togglePlayedAndRefresh(
                  ref,
                  shownSeason,
                  seriesId: item.id,
                  seasonId: shownSeason.id,
                ),
              ),
            ),
          );
    final resume = _resumeAction(context, ref, l);
    final kicker = detailKicker(item, l);
    // "Altro" con la parola (telefono e TV) solo se il ⋯ ha voci: senza,
    // `ItemActionsButton` è vuoto. Stessi gruppi che calcola lui.
    _LabeledAction? labeledMore(List<ExtraItemAction> extra) {
      final groups = itemActionGroups(
        kind: item.kind,
        reports: ref.watch(socialAvailabilityProvider.select((f) => f.reports)),
        canManageSubtitles: !tv && ref.watch(canManageSubtitlesProvider),
        isAdmin: !tv && ref.watch(isAdminProvider),
      );
      if (groups.isEmpty && extra.isEmpty) return null;
      return _LabeledAction(
        button: ItemActionsButton(
          item: item,
          tvOnly: tv,
          extra: extra,
          outlined: true,
        ),
        label: l.detailActionMore,
      );
    }

    return DetailHeaderFrame(
      controller: controller,
      children: [
        StaggerItem(
          index: 0,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (kicker != null) ...[
                DetailKicker(kicker),
                const SizedBox(height: 6),
              ],
              HeaderTitle(item: item),
            ],
          ),
        ),
        const SizedBox(height: 12),
        StaggerItem(index: 1, child: MetaLine(item: item, genres: true)),
        if (overview != null) ...[
          const SizedBox(height: 12),
          StaggerItem(
            index: 2,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 680),
              // In TV niente "Altro" (bozza): due righe con ellissi.
              child: tv
                  ? Text(
                      overview,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(height: 1.45),
                    )
                  : ExpandableText(
                      overview,
                      maxLines: 3,
                      // Sul PC alta al più 6 righe, e scorre: il titolo resta sotto la barra.
                      expandedMaxLines: compact ? null : 6,
                      style: const TextStyle(height: 1.45),
                    ),
            ),
          ),
        ],
        const SizedBox(height: 20),
        StaggerItem(
          index: 3,
          child: Focus(
            canRequestFocus: false,
            skipTraversal: true,
            // Sulla TV, tornando ai pulsanti dalle righe sotto, la scheda
            // torna in cima: scorsa, la testata sfuma e non si vedrebbero.
            onFocusChange: (focused) {
              final scroll = controller;
              if (!tv || !focused || scroll == null || !scroll.hasClients) {
                return;
              }
              unawaited(
                scroll.animateTo(
                  0,
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeOutCubic,
                ),
              );
            },
            child: compact
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ?play,
                      if (progress != null) ...[
                        const SizedBox(height: 10),
                        Center(child: progress),
                      ],
                      const SizedBox(height: 14),
                      // Sei azioni con il nome sotto; Ricomincia e Richiedi
                      // stagioni nel "⋯".
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final labeled in [
                            _LabeledAction(
                              button: favorite,
                              label: l.navMyList,
                              selected: userData.isFavorite,
                            ),
                            _LabeledAction(
                              button: played,
                              label: l.detailActionWatched,
                              selected: userData.played,
                            ),
                            if (trailer != null)
                              _LabeledAction(
                                button: _ActionIcon(
                                  icon: LucideIcons.clapperboard,
                                  label: l.actionTrailer,
                                  onPressed: trailer,
                                ),
                                label: l.actionTrailer,
                              ),
                            if (together != null)
                              _LabeledAction(
                                button: Builder(
                                  builder: (buttonContext) => _ActionIcon(
                                    icon: LucideIcons.users,
                                    label: l.watchPartyWatchTogether,
                                    onPressed: () => together(buttonContext),
                                  ),
                                ),
                                label: l.detailActionTogether,
                              ),
                            if (recommend != null)
                              _LabeledAction(
                                button: _ActionIcon(
                                  icon: LucideIcons.send,
                                  label: l.recommendButton,
                                  onPressed: recommend,
                                ),
                                label: l.detailActionRecommend,
                              ),
                            ?labeledMore([
                              ?resume,
                              ?nextUp,
                              if (restart != null)
                                (
                                  label: l.actionRestart,
                                  icon: LucideIcons.rotateCcw,
                                  onSelected: restart,
                                ),
                              if (requestSeasons != null)
                                (
                                  label: l.requestsMoreSeasonsMenu,
                                  icon: LucideIcons.plus,
                                  onSelected: requestSeasons,
                                ),
                            ]),
                          ])
                            Expanded(child: labeled),
                        ],
                      ),
                    ],
                  )
                : tv
                ? Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      ?play,
                      if (restart != null)
                        _LabeledAction(
                          button: _ActionIcon(
                            icon: LucideIcons.rotateCcw,
                            label: l.actionRestart,
                            onPressed: restart,
                          ),
                          label: l.actionRestart,
                        ),
                      if (trailer != null)
                        WfButton.secondary(
                          label: l.actionTrailer,
                          icon: LucideIcons.clapperboard,
                          onPressed: trailer,
                        ),
                      _LabeledAction(
                        button: favorite,
                        label: l.navMyList,
                        selected: userData.isFavorite,
                      ),
                      _LabeledAction(
                        button: played,
                        label: l.detailActionWatched,
                        selected: userData.played,
                      ),
                      if (vote != null)
                        _LabeledAction(
                          button: vote,
                          label: l.ratingVote,
                          selected: ratings?.mine != null,
                        ),
                      if (recommend != null)
                        _LabeledAction(
                          button: _ActionIcon(
                            icon: LucideIcons.send,
                            label: l.recommendButton,
                            onPressed: recommend,
                          ),
                          label: l.recommendButton,
                        ),
                      ?labeledMore([
                        ?resume,
                        ?nextUp,
                        ?seasonPlayed,
                      ]),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          ?play,
                          if (restart != null)
                            _ActionIcon(
                              icon: LucideIcons.rotateCcw,
                              label: l.actionRestart,
                              onPressed: restart,
                            ),
                          if (together != null)
                            Builder(
                              // Il menu delle modalità si apre sotto il
                              // pulsante (spec F §9.1).
                              builder: (buttonContext) => WfButton.secondary(
                                label: l.watchPartyWatchTogether,
                                icon: LucideIcons.users,
                                onPressed: () => together(buttonContext),
                              ),
                            ),
                          if (trailer != null)
                            WfButton.secondary(
                              label: l.actionTrailer,
                              icon: LucideIcons.clapperboard,
                              onPressed: trailer,
                            ),
                          favorite,
                          played,
                          ?vote,
                          if (recommend != null)
                            _ActionIcon(
                              icon: LucideIcons.send,
                              label: l.recommendButton,
                              onPressed: recommend,
                            ),
                          ItemActionsButton(
                            item: item,
                            extra: [
                              ?resume,
                              ?nextUp,
                              if (requestSeasons != null)
                                (
                                  label: l.requestsMoreSeasonsMenu,
                                  icon: LucideIcons.plus,
                                  onSelected: requestSeasons,
                                ),
                            ],
                          ),
                        ],
                      ),
                      if (progress != null) ...[
                        const SizedBox(height: 10),
                        progress,
                      ],
                    ],
                  ),
          ),
        ),
      ],
    );
  }
}

/// Cornice di una testata (scheda e pagina della saga): altezza
/// [detailHeaderHeight], i due gradienti sopra lo sfondo e, in basso a
/// sinistra, il blocco dei testi [children], che sfuma salendo con lo scroll
/// (spec C §9.1). Lo sfondo è un livello a parte dietro alla pagina
/// (`DetailBackdrop`).
class DetailHeaderFrame extends StatelessWidget {
  const DetailHeaderFrame({
    super.key,
    required this.controller,
    required this.children,
  });

  /// Scroll della pagina; senza, il testo non sfuma.
  final ScrollController? controller;

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
    if (detailCompact(context)) {
      // Altezza dal contenuto: l'immagine 16:9 (lo sfondo dietro) sfuma nel
      // fondo, i testi e le azioni sotto.
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: detailBackdropHeight(context),
            child: const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [WfColors.bg, Colors.transparent],
                  stops: [0, 0.5],
                ),
              ),
            ),
          ),
          // Il testo sta sotto l'immagine e scorre con la pagina, senza
          // sfumare (vedi `barTitleVisible`).
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: text,
          ),
        ],
      );
    }
    return SizedBox(
      height: detailHeaderHeightOf(context),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [WfColors.bg, Color(0xD90A0A0A), Colors.transparent],
                stops: [0, 0.4, 0.8],
              ),
            ),
          ),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [WfColors.bg, Colors.transparent],
                stops: [0, 0.5],
              ),
            ),
          ),
          Positioned(
            left: 32,
            right: 32,
            bottom: detailHeaderTextBottom,
            child: _ScrollFade(controller: controller, child: text),
          ),
        ],
      ),
    );
  }
}

/// Riga oro sopra il titolo: "Film di {regista}" / "Serie · {anno}"; senza
/// regista o anno solo "Film" / "Serie". `null` per gli altri tipi.
String? detailKicker(JellyfinItem item, AppLocalizations l) {
  switch (item.kind) {
    case ItemKind.movie:
      final director = item.people
          .where((p) => p.type == 'Director' && p.name.isNotEmpty)
          .firstOrNull;
      return director == null
          ? l.requestsKindMovie
          : l.detailKickerMovie(director.name);
    case ItemKind.series:
      final year = item.productionYear;
      return year == null
          ? l.requestsKindSeries
          : l.detailKickerSeries('$year');
    default:
      return null;
  }
}

/// La riga oro, come quella del carosello della Home.
class DetailKicker extends StatelessWidget {
  const DetailKicker(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: const TextStyle(
      color: WfColors.gold,
      fontSize: 12.5,
      fontWeight: FontWeight.w600,
    ),
  );
}

/// Stile del nome sopra la scheda: 96 sul desktop, 48 nello stretto, 72 in TV.
TextStyle headerTitleStyle(BuildContext context) {
  final tv = FormFactor.of(context).tv;
  return WfText.display(tv ? 72 : (detailCompact(context) ? 48 : 96));
}

/// Primo elemento di una testata: il logo di [item] o, senza, il nome in
/// maiuscolo.
class HeaderTitle extends ConsumerWidget {
  const HeaderTitle({super.key, required this.item});

  final JellyfinItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final logo = ref.watch(imageUrlsProvider).logo(item);
    final tv = FormFactor.of(context).tv;
    return logo != null
        ? SizedBox(
            height: tv ? 80 : (detailCompact(context) ? 72 : 96),
            width: 460,
            child: Align(
              alignment: Alignment.bottomLeft,
              child: WfImage(image: logo, fit: BoxFit.contain),
            ),
          )
        : ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 80),
            child: Align(
              alignment: Alignment.bottomLeft,
              child: Text(
                item.name.toUpperCase(),
                maxLines: tv ? 1 : 2,
                overflow: TextOverflow.ellipsis,
                style: headerTitleStyle(context),
              ),
            ),
          );
  }
}

/// Azione secondaria della testata: icona tonda con il nome nel tooltip,
/// come i toggle accanto.
class _ActionIcon extends StatelessWidget {
  const _ActionIcon({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) => WfIconToggle(
    icon: icon,
    selected: selected,
    tooltip: label,
    onPressed: onPressed,
  );
}

/// Pulsante con il nome sotto (telefono e TV), oro se [selected].
class _LabeledAction extends StatelessWidget {
  const _LabeledAction({
    required this.button,
    required this.label,
    this.selected = false,
  });

  final Widget button;
  final String label;
  final bool selected;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      button,
      const SizedBox(height: 4),
      Text(
        label,
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontSize: FormFactor.of(context).tv ? 10.5 : 11,
          color: selected ? WfColors.gold : WfColors.creamMuted,
        ),
      ),
    ],
  );
}

/// Opacità e salita del testo della testata con lo scroll.
class _ScrollFade extends StatelessWidget {
  const _ScrollFade({required this.controller, required this.child});

  final ScrollController? controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scroll = controller;
    if (scroll == null) return child;
    final reduced = WfMotion.of(context).isReduced;
    return AnimatedBuilder(
      animation: scroll,
      child: child,
      builder: (context, child) {
        final p = headerParallax(
          scroll.hasClients ? scroll.offset : 0,
          reduced: reduced,
          height: detailHeaderHeightOf(context),
        );
        // Sparito del tutto non riceve più clic (i pulsanti sono invisibili).
        return IgnorePointer(
          ignoring: p.textOpacity == 0,
          child: Opacity(
            opacity: p.textOpacity,
            child: Transform.translate(
              offset: Offset(0, p.textShift),
              child: child,
            ),
          ),
        );
      },
    );
  }
}

/// "2024 · 2h 46m · Dramma · Romantico · ★ 8,4 · [PG-13]"; i generi
/// solo con [genres].
class MetaLine extends StatelessWidget {
  const MetaLine({super.key, required this.item, this.genres = false});

  final JellyfinItem item;
  final bool genres;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final runtime = item.runtime;
    final seasons = item.childCount;
    final rating = item.communityRating;
    final official = item.officialRating;
    const muted = TextStyle(color: WfColors.creamMuted);
    final parts = [
      if (item.productionYear != null) '${item.productionYear}',
      if (item.kind != ItemKind.series && runtime != null)
        formatRuntime(runtime),
      if (item.kind == ItemKind.series && seasons != null)
        l.detailSeasons(seasons),
      if (genres) ...displayGenres(item.genres),
    ];
    return Wrap(
      spacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (parts.isNotEmpty) Text(parts.join(' · '), style: muted),
        if (rating != null)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(LucideIcons.star, size: 14, color: WfColors.gold),
              const SizedBox(width: 4),
              Text(
                formatRatingAverage(rating, l.localeName),
                style: const TextStyle(
                  color: WfColors.gold,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        if (official != null)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              border: Border.all(color: WfColors.creamMuted),
              borderRadius: BorderRadius.circular(3),
            ),
            child: Text(official, style: muted.copyWith(fontSize: 12)),
          ),
      ],
    );
  }
}
