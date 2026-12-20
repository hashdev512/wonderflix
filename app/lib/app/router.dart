import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/jellyfin/item_models.dart';
import '../core/platform/platform_info.dart';
import '../core/platform/tv_provider.dart';
import '../core/push/notification_taps.dart';
import '../core/trailers/trailers_api.dart';
import '../features/admin/admin_navigation.dart';
import '../features/admin/admin_screen.dart';
import '../features/auth/login_screen.dart';
import '../features/auth/session_controller.dart';
import '../features/calendar/calendar_navigation.dart';
import '../features/calendar/calendar_screen.dart';
import '../features/catalog/catalog_navigation.dart';
import '../features/catalog/catalog_screen.dart';
import '../features/collections/collection_screen.dart';
import '../features/detail/item_detail_screen.dart';
import '../features/friends/friends_panel.dart';
import '../features/history/history_logic.dart';
import '../features/history/history_screen.dart';
import '../features/home/home_screen.dart';
import '../features/inbox/inbox_panel.dart';
import '../features/invites/invite_screen.dart';
import '../features/match/match_screen.dart';
import '../features/mylist/my_list_screen.dart';
import '../features/mylist/my_list_view.dart';
import '../features/person/person_screen.dart';
import '../features/player/player_screen.dart';
import '../features/profiles/profiles_screen.dart';
import '../features/ratings/rate_panel.dart';
import '../features/recommendations/recommend_panel.dart';
import '../features/requests/requests_navigation.dart';
import '../features/requests/requests_screen.dart';
import '../features/requests/tmdb_title_screen.dart';
import '../features/search/people_search_screen.dart';
import '../features/search/search_screen.dart';
import '../features/settings/settings_screen.dart';
import '../features/startup/splash_screen.dart';
import '../features/startup/unreachable_screen.dart';
import '../features/trailer/trailer_screen.dart';
import '../ui/form_factor.dart';
import 'app_shell.dart';
import 'hero_launch.dart';
import 'motion.dart';
import 'navigation.dart';
import 'page_transitions.dart';
import 'shell_panels.dart';
import 'tv_shell.dart';

const _entryRoutes = {'/splash', '/login', '/unreachable', '/profiles'};

bool _isInvitePath(String path) =>
    path == '/invite' || path.startsWith('/invite/');

/// Dove deve stare l'utente in base allo stato di sessione.
/// `null` = la posizione attuale va bene. La pagina dell'avvio (es. dal tocco
/// su una notifica ad app chiusa) passa per le schermate di ingresso in
/// `from` e si apre dopo l'accesso, al posto della Home.
String? sessionRedirect(SessionState session, String location) {
  final uri = Uri.parse(location);
  if (_isInvitePath(uri.path)) return null;
  final entry = _entryRoutes.contains(uri.path);
  final from = entry
      ? _returnLocation(uri.queryParameters['from'])
      : session is SessionStarting
          ? _returnLocation(location)
          : null;
  String? goTo(String target) => uri.path == target
      ? null
      : Uri(path: target, queryParameters: from == null ? null : {'from': from})
          .toString();
  return switch (session) {
    SessionStarting() => goTo('/splash'),
    SessionSignedOut() => goTo('/login'),
    SessionUnreachable() => goTo('/unreachable'),
    SessionChoosingProfile() => goTo('/profiles'),
    SessionSignedIn() => entry ? from ?? '/home' : null,
  };
}

/// Pagine che sulla TV non esistono (si guarda e basta): portano alla Home.
const _tvExcluded = {'/calendar', '/admin', '/friends', '/inbox'};

/// Sulla TV `/home` per le pagine escluse, altrimenti `null`. Qui non c'è un
/// `BuildContext` con `FormFactorScope`: [tv] vale `isAndroidTv` (lo stesso
/// valore che `app.dart` dà allo scope), salvo nei test.
String? tvRedirect(String path, {bool? tv}) {
  if (!(tv ?? isAndroidTv)) return null;
  return _tvExcluded.contains(path) ||
          path.startsWith('/match/') ||
          _isInvitePath(path)
      ? '/home'
      : null;
}

/// Solo pagine di questa app (niente schema né host) e non di ingresso.
String? _returnLocation(String? location) {
  if (location == null ||
      !location.startsWith('/') ||
      location.startsWith('//') ||
      location.contains(r'\')) {
    return null;
  }
  final uri = Uri.tryParse(location);
  if (uri == null ||
      uri.hasScheme ||
      uri.hasAuthority ||
      _entryRoutes.contains(uri.path) ||
      _isInvitePath(uri.path)) {
    return null;
  }
  return location;
}

/// Pagina del player (spec D §6.3). Dalla scheda o dalla Home entra in
/// dissolvenza incrociata sopra la pagina di partenza (`medium`) ed esce in
/// `fast`. Quando sostituisce un altro player (`extra` [PlayerReplacement]:
/// episodio successivo, player del gruppo) la pagina sotto non è quella di
/// partenza: dal primo fotogramma c'è uno sfondo nero opaco e il player
/// appare sopra. Chiudendolo, il nero sparisce e il player sfuma sulla
/// pagina sotto.
Page<void> playerPage(
    BuildContext context, GoRouterState state, Widget child) {
  final motion = WfMotion.of(context);
  final replacing = state.extra is PlayerReplacement;
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: motion.duration(WfMotion.medium),
    reverseTransitionDuration: WfMotion.fast,
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final faded = FadeTransition(
          opacity: animation.drive(CurveTween(curve: WfMotion.standard)),
          child: child);
      // Il nodo resta sempre (altrimenti il player si rimonterebbe); in
      // uscita il nero diventa trasparente: il player sfuma sulla pagina
      // sotto, invece di restare 150 ms su nero e poi sparire di colpo.
      return replacing
          ? ColoredBox(
              key: const Key('player-replacement-backdrop'),
              color: animation.status == AnimationStatus.reverse
                  ? Colors.transparent
                  : Colors.black,
              child: faded)
          : faded;
    },
  );
}

/// Dati del volo Hero passati da `openItem`/`openPerson` (`extra`).
HeroLaunch? _heroLaunch(GoRouterState state) =>
    state.extra is HeroLaunch ? state.extra as HeroLaunch : null;

/// Struttura comune delle pagine autenticate. Dopo un `push`
/// `matchedLocation` resta quello della pagina di partenza; l'URI è quello
/// della pagina in cima (senza la query, es. `?season=`).
Widget appShellBuilder(
        BuildContext context, GoRouterState state, Widget child) =>
    // Sulla TV la barra laterale al posto di quella in alto.
    FormFactor.of(context).tv
        ? TvShell(child: child)
        : AppShell(location: state.uri.path, child: child);

final routerProvider = Provider<GoRouter>((ref) {
  final session = ValueNotifier<SessionState>(ref.read(sessionControllerProvider));
  ref.listen(sessionControllerProvider, (_, next) => session.value = next);

  final initialRoute = ref.read(initialNotificationRouteProvider);
  final router = GoRouter(
    initialLocation: initialRoute ?? '/splash',
    refreshListenable: session,
    redirect: (context, state) =>
        sessionRedirect(session.value, state.uri.toString()) ??
        tvRedirect(state.uri.path, tv: ref.read(androidTvProvider)),
    routes: [
      GoRoute(
          path: '/splash',
          pageBuilder: (context, state) =>
              entryPage(context, state, const SplashScreen())),
      GoRoute(
          path: '/login',
          pageBuilder: (context, state) =>
              entryPage(context, state, const LoginScreen())),
      GoRoute(
          path: '/unreachable',
          pageBuilder: (context, state) =>
              entryPage(context, state, const UnreachableScreen())),
      GoRoute(
          path: '/profiles',
          pageBuilder: (context, state) =>
              entryPage(context, state, const ProfilesScreen())),
      GoRoute(
          path: '/invite',
          pageBuilder: (context, state) => entryPage(
              context,
              state,
              InviteScreen(
                  key: ValueKey(state.uri.toString()), initialCode: null))),
      GoRoute(
          path: '/invite/:code',
          pageBuilder: (context, state) => entryPage(
              context,
              state,
              InviteScreen(
                  key: ValueKey(state.uri.toString()),
                  initialCode: state.pathParameters['code']))),
      GoRoute(
        path: '/play/:id',
        pageBuilder: (context, state) => playerPage(
          context,
          state,
          PlayerScreen(
            key: ValueKey(state.uri.toString()),
            args: (
              itemId: state.pathParameters['id']!,
              start: playerStartFrom(state.uri),
              party: state.uri.queryParameters['party'],
            ),
            fullscreen: state.uri.queryParameters['fs'] == '1',
            origin: playerOriginFrom(state.uri),
          ),
        ),
      ),
      GoRoute(
        path: '/trailer/item/:id',
        pageBuilder: (context, state) => playerPage(
          context,
          state,
          TrailerScreen(
            subject: LibraryTrailer(state.pathParameters['id']!),
            title: state.uri.queryParameters['title'],
            backdropItemId: state.uri.queryParameters['backdrop'],
          ),
        ),
      ),
      GoRoute(
        path: '/trailer/tmdb/:type/:tmdbId',
        pageBuilder: (context, state) => playerPage(
          context,
          state,
          TrailerScreen(
            subject: TmdbTrailer(state.pathParameters['type']!,
                int.tryParse(state.pathParameters['tmdbId']!) ?? 0),
            title: state.uri.queryParameters['title'],
            backdropItemId: state.uri.queryParameters['backdrop'],
          ),
        ),
      ),
      ShellRoute(
        builder: appShellBuilder,
        routes: [
          GoRoute(
              path: '/home',
              pageBuilder: (context, state) =>
                  shellPage(context, state, const HomeScreen(),
                      underBar: false)),
          GoRoute(
              path: '/movies',
              pageBuilder: (context, state) => shellPage(
                  context,
                  state,
                  // Stessa chiave per le due viste: cambiando vista la
                  // pagina resta la stessa (spec K §8.4).
                  CatalogScreen(
                      key: const ValueKey('movies'),
                      kind: ItemKind.movie,
                      view: CatalogView.parse(
                          state.uri.queryParameters['view']),
                      genre: state.uri.queryParameters['genre'],
                      search: state.uri.queryParameters['q']),
                  underBar: false)),
          GoRoute(
              path: '/series',
              pageBuilder: (context, state) => shellPage(
                  context,
                  state,
                  CatalogScreen(
                      key: const ValueKey('series'),
                      kind: ItemKind.series,
                      genre: state.uri.queryParameters['genre'],
                      search: state.uri.queryParameters['q']),
                  underBar: false)),
          GoRoute(
              path: '/mylist',
              pageBuilder: (context, state) => shellPage(
                  context,
                  state,
                  MyListScreen(
                      key: const ValueKey('mylist'),
                      tab: MyListTab.parse(state.uri.queryParameters['kind'])),
                  underBar: false)),
          GoRoute(
              path: '/history',
              pageBuilder: (context, state) => shellPage(
                  context,
                  state,
                  HistoryScreen(
                      key: const ValueKey('history'),
                      tab: HistoryTab.parse(state.uri.queryParameters['kind']),
                      month: HistoryMonth.parse(
                          state.uri.queryParameters['month'])),
                  underBar: false)),
          GoRoute(
              path: '/requests',
              pageBuilder: (context, state) => shellPage(
                  context,
                  state,
                  RequestsScreen(
                      key: ValueKey(state.uri.toString()),
                      initialTab:
                          RequestsTab.parse(state.uri.queryParameters['tab'])),
                  underBar: true)),
          GoRoute(
              path: '/calendar',
              pageBuilder: (context, state) => shellPage(
                  context,
                  state,
                  CalendarScreen(
                      key: ValueKey(state.uri.toString()),
                      month: parseCalendarMonth(
                          state.uri.queryParameters['month']),
                      view: parseCalendarView(state.uri.queryParameters)),
                  underBar: true)),
          GoRoute(
              path: '/search',
              pageBuilder: (context, state) =>
                  shellPage(context, state, const SearchScreen(),
                      underBar: true)),
          GoRoute(
              path: '/settings',
              pageBuilder: (context, state) => shellPage(
                  context,
                  state,
                  SettingsScreen(
                      section: state.uri.queryParameters['section']),
                  underBar: true)),
          GoRoute(
              path: '/admin',
              // Senza chiave: cambiando scheda la pagina resta la stessa
              // (striscia e riavvio in corso compresi).
              pageBuilder: (context, state) => shellPage(
                  context,
                  state,
                  AdminScreen(
                      tab: AdminTab.parse(state.uri.queryParameters['tab'])),
                  underBar: true)),
          // I pannelli come pagine nel layout stretto (spec 1c §4.2). Consiglia
          // e Vota senza titolo (pagina ricaricata) tornano alla Home.
          GoRoute(
              path: '/friends',
              pageBuilder: (context, state) => shellPage(
                  context,
                  state,
                  const ShellPanelPage(
                      panel: ShellPanel.friends, child: FriendsPanel()),
                  underBar: true)),
          GoRoute(
              path: '/inbox',
              pageBuilder: (context, state) => shellPage(
                  context,
                  state,
                  const ShellPanelPage(
                      panel: ShellPanel.inbox, child: InboxPanel()),
                  underBar: true)),
          GoRoute(
              path: '/recommend',
              redirect: (context, state) =>
                  ref.read(recommendSubjectProvider) == null ? '/home' : null,
              pageBuilder: (context, state) => shellPage(
                  context, state, const RecommendPanelPage(),
                  underBar: true)),
          GoRoute(
              path: '/rate',
              redirect: (context, state) =>
                  ref.read(rateSubjectProvider) == null ? '/home' : null,
              pageBuilder: (context, state) => shellPage(
                  context, state, const RatePanelPage(),
                  underBar: true)),
          GoRoute(
            path: '/item/:id',
            pageBuilder: (context, state) => detailPage(
              context,
              state,
              ItemDetailScreen(
                key: ValueKey(state.uri.toString()),
                itemId: state.pathParameters['id']!,
                seasonId: state.uri.queryParameters['season'],
                launch: _heroLaunch(state),
              ),
              underBar: false,
            ),
          ),
          GoRoute(
            path: '/person/:id',
            pageBuilder: (context, state) => detailPage(
              context,
              state,
              PersonScreen(
                key: ValueKey(state.pathParameters['id']),
                personId: state.pathParameters['id']!,
                launch: _heroLaunch(state),
              ),
              underBar: true,
            ),
          ),
          GoRoute(
            path: '/people',
            pageBuilder: (context, state) => detailPage(
              context,
              state,
              PeopleSearchScreen(
                key: ValueKey(state.uri.toString()),
                term: state.uri.queryParameters['q'] ?? '',
              ),
              underBar: true,
            ),
          ),
          GoRoute(
            path: '/collection/:id',
            pageBuilder: (context, state) => detailPage(
              context,
              state,
              CollectionScreen(
                key: ValueKey(state.pathParameters['id']),
                collectionId: state.pathParameters['id']!,
              ),
              underBar: false,
            ),
          ),
          GoRoute(
            path: '/match/:id',
            pageBuilder: (context, state) => detailPage(
              context,
              state,
              MatchScreen(
                key: ValueKey(state.pathParameters['id']),
                roomId: state.pathParameters['id']!,
              ),
              underBar: true,
            ),
          ),
          GoRoute(
            path: '/tmdb/:type/:tmdbId',
            pageBuilder: (context, state) => detailPage(
              context,
              state,
              // Tipo o id non validi: pagina vuota (si torna indietro).
              TmdbTitleScreen.fromRoute(
                    state.pathParameters['type'],
                    state.pathParameters['tmdbId'],
                    key: ValueKey(state.uri.toString()),
                  ) ??
                  const SizedBox.shrink(),
              underBar: false,
            ),
          ),
        ],
      ),
    ],
  );

  ref.onDispose(() {
    router.dispose();
    session.dispose();
  });
  return router;
});
