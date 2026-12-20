import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:logging/logging.dart';

import '../../app/motion.dart';
import '../../app/navigation.dart';
import '../../app/providers.dart';
import '../../core/jellyfin/item_models.dart';
import '../../core/jellyfin/json_fields.dart';
import '../../core/media_session/media_session.dart';
import '../../core/party_channel/party_channel_models.dart';
import '../../core/platform/host_platform.dart';
import '../../core/social/rating_models.dart';
import '../../core/syncplay/syncplay_models.dart';
import '../../l10n/gen/app_localizations.dart';
import '../detail/primary_action.dart';
import '../library/item_labels.dart';
import '../library/library_providers.dart';
import '../library/user_data.dart';
import '../ratings/rating_round_controller.dart';
import '../ratings/rating_round_panel.dart';
import '../reports/reports_providers.dart';
import '../social/social_providers.dart';
import '../../ui/form_factor.dart';
import '../subtitles/subtitles_dialog.dart';
import '../watch_party/group_authority.dart';
import '../watch_party/group_playback_driver.dart';
import '../watch_party/party_badge.dart';
import '../watch_party/party_channel.dart';
import '../watch_party/party_chat_layer.dart';
import '../watch_party/party_mode_menu.dart';
import '../watch_party/party_notices.dart';
import '../watch_party/party_queue_items.dart';
import '../watch_party/party_reactions_layer.dart';
import '../watch_party/party_reactions_tray.dart';
import '../watch_party/party_waiting_overlay.dart';
import '../watch_party/watch_party_providers.dart';
import '../watch_party/watch_party_session.dart';
import 'pause_screen.dart';
import 'post_play.dart';
import 'player_commands.dart';
import 'player_controller.dart';
import 'player_extras.dart';
import 'player_active.dart';
import 'player_chrome.dart';
import 'player_handover.dart';
import 'player_loading.dart';
import 'player_keys.dart';
import 'player_overlay.dart';
import 'player_pill.dart';
import 'player_providers.dart';
import 'player_settings.dart';
import 'player_side_panel_host.dart';
import 'player_volume.dart';
import 'player_window.dart';
import 'queue_panel/queue_panel.dart';
import 'queue_panel/queue_panel_state.dart';
import 'segments.dart';
import 'skip_button.dart';
import 'tracks_panel.dart';
import 'trickplay.dart';
import 'trickplay_preview.dart';

final _log = Logger('player');

/// Dopo `Revealed`, a video finito, la coda del party riparte dopo questo
/// tempo (spec Q §7.2): il tempo di vedere i voti.
const ratingReleaseDelay = Duration(seconds: 15);

/// Distanza dal fondo della pillola "Voti del party": sopra "Salta intro" e
/// la scheda piccola, che stanno a 150.
const ratingPillBottom = 210.0;

/// Schermata del player: video a tutta finestra, controlli in
/// sovrimpressione, tastiera, schermo intero, salta intro, prossimo
/// episodio e chiusura sicura della finestra (prima si segnala la fine a
/// Jellyfin).
class PlayerScreen extends ConsumerStatefulWidget {
  const PlayerScreen(
      {super.key,
      required this.args,
      this.fullscreen = false,
      this.origin = PlayerOrigin.other});

  final PlayerArgs args;

  /// La finestra è già a schermo intero (arrivo dall'episodio precedente).
  final bool fullscreen;

  /// Da dove si è aperto: cosa dice la ←.
  final PlayerOrigin origin;

  /// Attesa massima del report di fine alla chiusura della finestra.
  static const closeTimeout = Duration(seconds: 2);

  /// Se il motore non segnala il primo fotogramma entro questo tempo da
  /// `ready` (per esempio un video del gruppo aperto in pausa), il
  /// caricamento sfuma comunque.
  static const firstFrameTimeout = Duration(seconds: 3);

  /// Al massimo una reazione ogni questo tempo, da tasti e barretta (spec E
  /// §10.3).
  static const reactionInterval = Duration(milliseconds: 200);

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  late final PlayerWindow _window;

  /// Controlli, pannello e riscontro dei tasti (spec D §5.1).
  final _chrome = PlayerChromeController();

  /// Focus del player: i tasti arrivano a `_onKey`. Chiusa la chat (che
  /// aveva il focus nel suo campo) torna qui (spec E §11).
  final _focusNode = FocusNode(debugLabel: 'player');
  bool _chatWasOpen = false;

  /// Sulla TV gli strati coi pulsanti hanno ognuno il suo scope: così
  /// `autofocus` vale anche col focus già al player (vedi [_layerScope]).
  late final _controlsScope = _layerScope('player-controls');
  late final _skipScope = _layerScope('player-skip');
  late final _nextCardScope = _layerScope('player-next-card');
  late final _postPlayScope = _layerScope('player-post-play');
  late final _tracksScope = _layerScope('player-tracks');
  late final _errorScope = _layerScope('player-error');
  final _layerScopes = <FocusScopeNode>[];

  /// Il pulsante play/pausa: sulla TV Giù ci porta il focus.
  final _playFocusNode = FocusNode(debugLabel: 'player-play');

  /// Sparito il pulsante col focus, lo scope resta col focus a sé: lo rende
  /// a chi l'aveva prima (il player, o il pulsante che ha aperto il
  /// pannello).
  FocusScopeNode _layerScope(String label) {
    final scope = FocusScopeNode(debugLabel: label);
    scope.addListener(() {
      if (scope.hasPrimaryFocus) {
        scope.unfocus(disposition: UnfocusDisposition.previouslyFocusedChild);
      }
    });
    _layerScopes.add(scope);
    return scope;
  }

  /// Focus del campo della chat del watch party: è del player, che glielo
  /// rimette se un tasto arriva a chat aperta mentre il campo non ce l'ha.
  final _chatFocusNode = FocusNode(debugLabel: 'party-chat');

  /// Il pannello "Coda" (spec H §9.3): un nodo che non prende il focus, ma
  /// ce l'ha quando ce l'ha il campo di ricerca della vista Aggiungi, l'unico
  /// del pannello che lo prende (vedi `QueuePanelFrame`). Finché il campo ce
  /// l'ha, il player gli lascia i tasti. Il nodo del campo è della vista:
  /// durante la dissolvenza ce ne possono essere due.
  final _queuePanelFocusNode = FocusNode(
    debugLabel: 'party-queue-panel',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// Il campo di ricerca del pannello "Coda" ha il focus.
  bool get _queueSearchFocused => _queuePanelFocusNode.hasFocus;

  /// Il pannello del voto del party nel post-play e quello a lato (spec Q
  /// §7): come per la coda, nodi che non prendono il focus ma ce l'hanno
  /// quando ce l'ha il campo del commento. Due, perché un nodo sta in un solo
  /// punto dell'albero e i due strati ci sono sempre.
  final _ratingPanelFocusNode = FocusNode(
    debugLabel: 'rating-post-play',
    canRequestFocus: false,
    skipTraversal: true,
  );
  final _ratingSideFocusNode = FocusNode(
    debugLabel: 'rating-side-panel',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// Il campo del commento del voto ha il focus.
  bool get _ratingCommentFocused =>
      _ratingPanelFocusNode.hasFocus || _ratingSideFocusNode.hasFocus;

  /// L'apertura della votazione: una per player.
  Future<void>? _ratingOpen;

  /// Dopo `Revealed` a video finito: quando la coda riparte (il conto di
  /// [ratingReleaseDelay]), e il timer che la fa ripartire anche con il
  /// post-play chiuso.
  DateTime? _releaseAt;
  Timer? _releaseTimer;

  /// L'elemento dopo è già stato chiesto a fine video: una volta sola.
  bool _released = false;

  /// Invio apre la chat. Non `const`: le chiavi ridefiniscono `==`.
  static final _openChatKeys = {
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
  };

  /// Cifre e tasti del tastierino da 1 a 6, nell'ordine di
  /// [PartyReaction.key].
  static const _digitKeys = [
    LogicalKeyboardKey.digit1,
    LogicalKeyboardKey.digit2,
    LogicalKeyboardKey.digit3,
    LogicalKeyboardKey.digit4,
    LogicalKeyboardKey.digit5,
    LogicalKeyboardKey.digit6,
  ];
  static const _numpadKeys = [
    LogicalKeyboardKey.numpad1,
    LogicalKeyboardKey.numpad2,
    LogicalKeyboardKey.numpad3,
    LogicalKeyboardKey.numpad4,
    LogicalKeyboardKey.numpad5,
    LogicalKeyboardKey.numpad6,
  ];

  /// Tasti delle reazioni (spec E §10.3): 1–6 e tastierino, dal tasto di
  /// ogni reazione. Non `const`: le chiavi ridefiniscono `==`.
  static final _reactionKeys = {
    for (final reaction in PartyReaction.values) ...{
      _digitKeys[reaction.key - 1]: reaction,
      _numpadKeys[reaction.key - 1]: reaction,
    },
  };

  /// Cifre e tastierino del voto del party: da 1 a 9, e 0 vale 10.
  static final _scoreKeys = {
    for (final (index, key) in const [
      LogicalKeyboardKey.digit1,
      LogicalKeyboardKey.digit2,
      LogicalKeyboardKey.digit3,
      LogicalKeyboardKey.digit4,
      LogicalKeyboardKey.digit5,
      LogicalKeyboardKey.digit6,
      LogicalKeyboardKey.digit7,
      LogicalKeyboardKey.digit8,
      LogicalKeyboardKey.digit9,
      LogicalKeyboardKey.digit0,
    ].indexed)
      key: index + 1,
    for (final (index, key) in const [
      LogicalKeyboardKey.numpad1,
      LogicalKeyboardKey.numpad2,
      LogicalKeyboardKey.numpad3,
      LogicalKeyboardKey.numpad4,
      LogicalKeyboardKey.numpad5,
      LogicalKeyboardKey.numpad6,
      LogicalKeyboardKey.numpad7,
      LogicalKeyboardKey.numpad8,
      LogicalKeyboardKey.numpad9,
      LogicalKeyboardKey.numpad0,
    ].indexed)
      key: index + 1,
  };

  /// Aggancio della barretta delle reazioni al suo pulsante.
  final _reactionsLink = LayerLink();

  /// Ultima reazione mandata (limite di [PlayerScreen.reactionInterval]).
  DateTime? _lastReactionAt;

  /// Il motore ha disegnato il primo fotogramma (o è passato
  /// [PlayerScreen.firstFrameTimeout] da `ready`): il caricamento sfuma.
  bool _firstFrame = false;
  Timer? _firstFrameTimer;
  late bool _fullscreen = widget.fullscreen;

  /// Doppio tocco (modo tocco) sulla metà sinistra: salto indietro.
  bool _doubleTapLeft = false;
  bool _leaving = false;

  /// Si passa all'episodio successivo: la finestra resta com'è.
  bool _handingOver = false;

  /// "Guarda insieme" in corso: il pulsante sparisce, un secondo tocco non
  /// fa nulla.
  bool _startingParty = false;

  /// Il menu delle modalità di "Guarda insieme" è aperto: il pulsante resta,
  /// ma un secondo tocco non ne apre un altro.
  bool _choosingMode = false;

  /// Il routing del watch party segnala qui che sostituisce questo player
  /// da solo con quello del gruppo (letto alla chiusura, senza `ref`).
  late final PlayerHandover _handover;

  /// Dove si è rispetto alla fine dell'episodio (spec D §12): cambia poche
  /// volte, e solo allora la schermata si ricostruisce.
  EndZone _endZone = EndZone.none;
  StreamSubscription<Duration>? _positions;
  StreamSubscription<Duration>? _durations;
  StreamSubscription<SkipKind>? _autoSkips;

  /// Il post-play era mostrato all'ultima costruzione: quando cambia,
  /// pannello e schermata di pausa lo seguono (vedi [build]).
  bool _postPlayWasShown = false;

  /// Entrata degli strati del post-play e della scheda: il contenuto nuovo
  /// è subito opaco, perché entra già con la sua animazione (altrimenti
  /// sfumerebbe due volte); quello che esce sfuma comunque in
  /// [WfMotion.fast] accelerando, come le altre uscite (spec D §6.1): con
  /// [WfMotion.accelerateReverse], perché `switchOutCurve` si percorre da 1
  /// a 0.
  static const _offerSwitchInCurve = Threshold(0);

  late final PlayerActiveController _playerActive;
  late final MediaSession _mediaSession;
  StreamSubscription<MediaButton>? _mediaButtons;
  StreamSubscription<bool>? _fullScreenChanges;
  Timer? _timelineTimer;

  /// Il browser ha rifiutato l'avvio (iOS, audio senza un tocco): c'è
  /// "Tocca per riprodurre" finché il video non parte.
  bool _playBlocked = false;
  StreamSubscription<void>? _playBlocks;
  StreamSubscription<bool>? _playingChanges;

  /// Nel watch party: applica i comandi del gruppo al motore.
  GroupPlaybackDriver? _driver;

  /// Nel watch party: manda al gruppo pausa, ripresa e salti.
  GroupAuthority? _authority;

  /// Il server ci ha tolto dal gruppo: il player continua da solo, come
  /// fuori da un watch party.
  bool _partyDetached = false;

  bool get _inParty => widget.args.party != null && !_partyDetached;

  /// Dove porta la ←: nel gruppo uscire dal player è uscire dal gruppo.
  String get _backLabel {
    final l = AppLocalizations.of(context);
    if (_inParty) return l.watchPartyLeave;
    return switch (widget.origin) {
      PlayerOrigin.home => l.playerBackHome,
      // Senza pagina sotto (link diretto, ricarica sul web) `_exit` va alla Home.
      PlayerOrigin.detail =>
        context.canPop() ? l.playerBackToDetail : l.playerBackHome,
      PlayerOrigin.other =>
        context.canPop() ? l.playerBackGeneric : l.playerBackHome,
    };
  }

  PlayerController get _controller =>
      ref.read(playerControllerProvider(widget.args).notifier);

  @override
  void initState() {
    super.initState();
    _playerActive = ref.read(playerActiveProvider.notifier)..enter();
    _handover = ref.read(playerHandoverProvider);
    _window = ref.read(playerWindowProvider);
    _window.addCloseListener(_onWindowClose);
    // Nel browser Esc esce dallo schermo intero senza passare dal player.
    _fullScreenChanges = _window.fullScreenChanges.listen((value) {
      if (mounted && value != _fullscreen) setState(() => _fullscreen = value);
    });
    unawaited(_window.setPreventClose(true));
    // Sessione condivisa: con l'episodio successivo la nuova schermata
    // parte prima che la vecchia sia chiusa.
    _mediaSession = ref.read(mediaSessionProvider);
    _mediaButtons = _mediaSession.buttons.listen(_onMediaButton);
    // Il "successivo" dell'episodio precedente non vale per questo: si
    // riattiva quando arriva il suo episodio successivo. Nel gruppo segue la
    // coda, che c'è già.
    final party = _inParty ? ref.read(watchPartySessionProvider) : null;
    unawaited(_mediaSession.setNextEnabled(
        party != null && party.inGroup && party.hasNext));
    unawaited(_mediaSession.setPreviousEnabled(
        party != null && party.inGroup && party.hasPrevious));
    // Discord: quante persone nel watch party (`null` fuori da un gruppo).
    unawaited(_mediaSession.setParty(
        party != null && party.inGroup ? party.members.length : null));
    _timelineTimer =
        Timer.periodic(const Duration(seconds: 5), (_) => _sendTimeline());
    // Il gruppo ha sostituito il player del titolo prima: la coda, se era
    // aperta, resta aperta (spec H §9.1). Prima del listener, il pannello è
    // aperto fin dal primo fotogramma.
    if (widget.args.party != null &&
        ref.read(partyQueuePanelCarryProvider).take()) {
      _chrome.openPopup(PlayerPopup.queue);
    }
    _chrome.addListener(_onChromeChanged);
    _queuePanelFocusNode.addListener(_onPanelFieldFocus);
    _ratingPanelFocusNode.addListener(_onPanelFieldFocus);
    _ratingSideFocusNode.addListener(_onPanelFieldFocus);
    // Un menu aperto dai controlli (modalità di "Guarda insieme", distintivo
    // del party) è una rotta sopra il player: finché c'è, i controlli non si
    // nascondono (il mouse sul menu non arriva al player).
    _chrome.isCovered =
        () => mounted && !(ModalRoute.isCurrentOf(context) ?? true);
    // Il caricamento resta finché il motore non disegna il primo
    // fotogramma (spec D §10.1). Se il controller nativo fallisce il futuro
    // finisce in errore: si ignora, il conto di 3 s toglie comunque il
    // caricamento.
    unawaited(_controller.engine.firstFrame
        .then((_) => _onFirstFrame(), onError: (Object _) {}));
    final engine = _controller.engine;
    _positions = engine.positionStream.listen(_updateEndZone);
    _durations = engine.durationStream.listen((_) => _updateEndZone());
    // Salto automatico di intro o riassunto: lo dice la pillola.
    _autoSkips = _controller.autoSkips
        .listen((kind) => _chrome.showFeedback(SkipFeedback(kind)));
    _playBlocks = engine.playBlockedStream.listen((_) {
      if (mounted) setState(() => _playBlocked = true);
    });
    _playingChanges = engine.playingStream.listen((playing) {
      if (playing && _playBlocked && mounted) {
        setState(() => _playBlocked = false);
      }
    });
    // Sul telefono il player si apre a schermo intero e in orizzontale, una
    // volta. Arrivando a schermo intero dall'episodio prima non si rifà;
    // arrivando senza (l'utente ne era uscito) ci si rientra.
    if (!widget.fullscreen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            FormFactor.of(context).phone &&
            _window.supportsFullScreen) {
          unawaited(_enterPhoneFullscreen());
        }
      });
    }
  }

  Future<void> _enterPhoneFullscreen() async {
    setState(() => _fullscreen = true);
    await _window.setFullScreen(true);
    // Il blocco vale solo a schermo intero (Chrome su Android). Uscendo nel
    // frattempo il `dispose` ha già sbloccato: niente blocco tardivo.
    if (mounted) await _window.lockLandscape();
  }

  /// "Tocca per riprodurre": nel gruppo che va già si parte solo qui, dentro
  /// il tocco (come vuole iOS), e il driver ci rimette in pari; altrimenti
  /// come Spazio.
  void _tapToPlay() {
    final party = _inParty ? ref.read(watchPartySessionProvider) : null;
    if (party != null && party.groupState == GroupState.playing) {
      unawaited(_controller.engine.play());
    } else {
      unawaited(_controller.togglePlay());
    }
  }

  @override
  void dispose() {
    // Player da solo sostituito dal routing con quello del gruppo: come
    // passando all'episodio successivo.
    final handingOver = _handingOver ||
        (widget.args.party == null && _handover.consume(widget.args.itemId));
    _chrome
      ..removeListener(_onChromeChanged)
      ..dispose();
    _focusNode.dispose();
    for (final scope in _layerScopes) {
      scope.dispose();
    }
    _playFocusNode.dispose();
    _chatFocusNode.dispose();
    _queuePanelFocusNode.dispose();
    _ratingPanelFocusNode.dispose();
    _ratingSideFocusNode.dispose();
    _releaseTimer?.cancel();
    _window.removeCloseListener(_onWindowClose);
    unawaited(_window.setPreventClose(false));
    if (_fullscreen && !handingOver) unawaited(_window.setFullScreen(false));
    if (!handingOver) unawaited(_window.unlockOrientation());
    _timelineTimer?.cancel();
    _firstFrameTimer?.cancel();
    unawaited(_positions?.cancel());
    unawaited(_durations?.cancel());
    unawaited(_autoSkips?.cancel());
    unawaited(_mediaButtons?.cancel());
    unawaited(_fullScreenChanges?.cancel());
    unawaited(_playBlocks?.cancel());
    unawaited(_playingChanges?.cancel());
    // Uscendo dal player il pannello media sparisce; passando all'episodio
    // successivo resta alla nuova schermata. Non si chiude mai: è dell'app.
    if (!handingOver) unawaited(_mediaSession.clear());
    if (!handingOver) unawaited(_mediaSession.setParty(null));
    _playerActive.leave();
    unawaited(_driver?.dispose());
    _authority?.dispose();
    super.dispose();
  }

  Future<void> _onWindowClose() async {
    // Letti subito: dopo il primo await la schermata può essere già smontata.
    final controller = _controller;
    final party =
        _inParty ? ref.read(watchPartySessionProvider.notifier) : null;
    final volume = ref.read(playerVolumeProvider.notifier);
    // La finestra sparisce e il film tace subito: fine della sessione sul
    // server, uscita dal party e volume vanno avanti senza farsi vedere né
    // sentire. Prima la finestra restava ferma a video nero finché non
    // finivano (issue #8). Il muto è solo del motore, e non si aspetta
    // (durante l'apertura il motore lo farebbe attendere): il volume salvato
    // e quello mandato al server restano quelli scelti.
    controller.engine.setVolume(0).ignore();
    try {
      await _window.hide();
    } on Object {
      // Se non si nasconde, si chiude comunque come prima.
    }
    try {
      await Future.wait([
        controller.close(),
        if (party != null) party.leave(),
        // Il provider dell'app non viene mai chiuso: il volume cambiato da
        // meno di [PlayerVolumeController.saveDelay] va scritto adesso
        // (issue #3).
        volume.flush(),
      ]).timeout(PlayerScreen.closeTimeout, onTimeout: () => const []);
    } on Object catch (error) {
      // Un errore qui non deve lasciare l'app viva e invisibile: terrebbe il
      // blocco dell'istanza unica e WonderFlix non si riaprirebbe più.
      _log.warning('chiusura della finestra: $error');
    }
    await _window.destroy();
  }

  void _onChromeChanged() {
    if (!mounted) return;
    final chatOpen = _chrome.chatOpen;
    if (chatOpen != _chatWasOpen) {
      _chatWasOpen = chatOpen;
      // Chiusa la chat (Esc, clic sul film, pannello, chiusura automatica):
      // i tasti tornano al player. Con un menu o un dialogo sopra il player
      // il focus resta a loro: chiusi, la storia del focus lo riporta qui.
      if (!chatOpen && (ModalRoute.isCurrentOf(context) ?? true)) {
        _focusNode.requestFocus();
      }
    }
    // Pannello "Coda" chiuso con il campo di ricerca a fuoco: i tasti tornano
    // al player subito, non a fine animazione.
    if (_chrome.popup != PlayerPopup.queue &&
        _queueSearchFocused &&
        (ModalRoute.isCurrentOf(context) ?? true)) {
      _focusNode.requestFocus();
    }
    // Lo stesso per il pannello del voto a lato.
    if (_chrome.popup != PlayerPopup.rating &&
        _ratingSideFocusNode.hasFocus &&
        (ModalRoute.isCurrentOf(context) ?? true)) {
      _focusNode.requestFocus();
    }
    // Sulla TV, spariti i controlli, il focus torna al player: la freccia
    // dopo non deve partire da un pulsante nascosto.
    if (!_chrome.controlsVisible &&
        _controlsScope.hasFocus &&
        FormFactor.of(context).tv &&
        (ModalRoute.isCurrentOf(context) ?? true)) {
      _focusNode.requestFocus();
    }
    setState(() {});
  }

  /// La chat del watch party si può aprire: nel gruppo, con il canale del
  /// plugin attivo (spec E §9.5).
  bool get _chatAvailable =>
      _inParty && ref.read(partyChannelProvider).active;

  /// Manda una reazione (tasti o barretta), al massimo una ogni
  /// [PlayerScreen.reactionInterval]. Se l'orologio di sistema è tornato
  /// indietro la reazione passa: altrimenti resterebbero bloccate finché
  /// l'ora non torna dov'era.
  void _sendReaction(PartyReaction reaction) {
    final now = clock.now();
    final last = _lastReactionAt;
    if (last != null &&
        !now.isBefore(last) &&
        now.difference(last) < PlayerScreen.reactionInterval) {
      return;
    }
    _lastReactionAt = now;
    ref.read(partyChannelProvider.notifier).sendReaction(reaction);
  }

  void _onFirstFrame() {
    _firstFrameTimer?.cancel();
    if (!mounted || _firstFrame) return;
    setState(() => _firstFrame = true);
    // Il conto per nascondere i controlli è partito con `playing`, sotto il
    // caricamento: con il primo fotogramma tardivo scadrebbe appena lo strato
    // sfuma. Ripartire da qui li mostra e rifà i 3 s da quando si vede il video.
    _chrome.pointerActivity();
  }

  /// Dice al controller dell'interfaccia se si sta guardando e se la
  /// schermata di pausa è ammessa adesso (spec D §11.1): file pronto e
  /// fermo, niente buffering, video non finito, elemento arrivato, gruppo
  /// non in attesa.
  void _syncPlayback() {
    final view = ref.read(playerControllerProvider(widget.args));
    final party = _inParty ? ref.read(watchPartySessionProvider) : null;
    final groupWaiting = party != null &&
        party.inGroup &&
        party.groupState == GroupState.waiting;
    _chrome.setPlayback(
      playing: view.playing,
      canShowPauseScreen: view.status == PlayerStatus.ready &&
          !view.playing &&
          !view.buffering &&
          !view.finished &&
          view.item != null &&
          !groupWaiting &&
          !_postPlayShown(view),
    );
  }

  /// Ricalcola la zona di fine episodio con la posizione ([position], o
  /// quella del motore), i segmenti e la durata di adesso: ognuno può
  /// arrivare per ultimo (es. i segmenti a video fermo nei titoli). Pannello
  /// e schermata di pausa seguono il post-play in [build], non la zona.
  void _updateEndZone([Duration? position]) {
    if (!mounted) return;
    final view = ref.read(playerControllerProvider(widget.args));
    final engine = _controller.engine;
    final zone = endZoneAt(
        view.segments, engine.duration, position ?? engine.position);
    if (zone == _endZone) return;
    setState(() => _endZone = zone);
    if (zone == EndZone.credits) unawaited(_maybeOpenRating());
  }

  /// Apre la votazione del party sul titolo guardato (spec Q §7.1), una volta
  /// per player: ai titoli di coda o a video finito. `null` se non si vota
  /// (fuori dal gruppo, funzione spenta, titolo che non è un film né un
  /// episodio).
  Future<void>? _maybeOpenRating() {
    if (_ratingOpen != null || !_inParty || _leaving) return _ratingOpen;
    final party = ref.read(watchPartySessionProvider);
    final item = ref.read(playerControllerProvider(widget.args)).item;
    if (!party.inGroup ||
        !ref.read(socialAvailabilityProvider).ratings ||
        item == null ||
        (item.kind != ItemKind.movie && item.kind != ItemKind.episode)) {
      return null;
    }
    return _ratingOpen = ref.read(ratingRoundProvider.notifier).open(
        groupId: party.group!.id,
        item: item,
        playlistItemId: widget.args.party!);
  }

  /// La votazione del party è di questo player (l'ha aperta il suo elemento
  /// della coda): il suo pannello sta nel post-play.
  bool get _ratingHere {
    if (!_inParty) return false;
    final rating = ref.read(ratingRoundProvider);
    return rating != null &&
        jellyfinIdKey(rating.playlistItemId) ==
            jellyfinIdKey(widget.args.party!);
  }

  /// La votazione tiene ferma la coda del party (fase `Voting`).
  bool get _holding =>
      _inParty &&
      (ref.read(ratingRoundProvider)?.holdsQueue(widget.args.party!) ??
          false);

  /// Fine del video nel gruppo: si passa all'elemento dopo, salvo che la
  /// votazione appena aperta tenga ferma la coda; allora riparte quando la
  /// votazione finisce (vedi il `ref.listen` in [build]).
  Future<void> _finishInParty() async {
    await _maybeOpenRating();
    if (!mounted || _leaving || _holding) return;
    _releaseQueue();
  }

  /// Chiede al gruppo l'elemento dopo, una volta sola per player.
  void _releaseQueue({bool announce = false}) {
    _releaseTimer?.cancel();
    _releaseTimer = null;
    if (_released || _leaving || !_inParty) return;
    _released = true;
    // Su un tocco di "Riproduci ora" si annuncia come ogni altro "prossimo".
    if (announce) {
      unawaited(_requestNextInParty(widget.args.party!));
      return;
    }
    unawaited(ref
        .read(watchPartySessionProvider.notifier)
        .nextItem(widget.args.party!));
  }

  /// `Revealed` a video finito: la coda riparte dopo [ratingReleaseDelay]
  /// (decisione 8), anche con il post-play chiuso.
  void _startRelease() {
    if (_releaseAt != null || _released) return;
    setState(() => _releaseAt = clock.now().add(ratingReleaseDelay));
    _releaseTimer = Timer(ratingReleaseDelay, _releaseQueue);
  }

  /// I secondi che restano al conto, arrotondati in su (almeno 1).
  int get _releaseLeft {
    final left = _releaseAt!.difference(clock.now()).inMilliseconds;
    return ((left + 999) ~/ 1000).clamp(1, ratingReleaseDelay.inSeconds);
  }

  /// Chiudendo il pannello del voto dopo `Revealed` (o con la votazione
  /// sparita) la votazione esce dall'app; in `Voting` resta (decisione 6).
  void _dismissFinishedRating() {
    final rating = ref.read(ratingRoundProvider);
    if (rating != null &&
        (rating.unavailable || rating.round.phase == RatingPhase.revealed)) {
      ref.read(ratingRoundProvider.notifier).dismiss();
    }
  }

  /// ✕ o Esc nel pannello del voto a lato.
  void _closeRatingPanel() {
    _dismissFinishedRating();
    _chrome.closePopup(PlayerPopup.rating);
  }

  /// Il titolo proposto come prossimo (spec H §9.1): da soli l'episodio
  /// successivo della serie; nel gruppo il prossimo della coda (anche un
  /// film), appena se ne conoscono i dettagli.
  JellyfinItem? _nextOffer(PlayerViewState view) {
    if (!_inParty) return view.nextEpisode;
    final entry = ref.read(watchPartySessionProvider).nextEntry;
    return entry == null
        ? null
        : ref.read(partyQueueItemsProvider)[entry.itemId];
  }

  /// "Prossimo episodio", o "Prossimo nella coda" se nel gruppo il prossimo
  /// non è l'episodio che segue nella libreria.
  String _nextOfferLabel(
          AppLocalizations l, PlayerViewState view, JellyfinItem offer) =>
      !_inParty || offer.id == view.nextEpisode?.id
          ? l.playerNextEpisodeTitle
          : l.playerNextInQueueTitle;

  /// C'è un titolo da proporre ([_nextOffer]), il caricamento è finito
  /// (primo fotogramma: aprendo nei titoli il post-play e il suo conto non
  /// partono sotto il caricamento) e l'utente non l'ha rifiutato.
  bool _canOfferNext(PlayerViewState view) =>
      _nextOffer(view) != null &&
      view.status == PlayerStatus.ready &&
      _firstFrame &&
      !_chrome.postPlayDismissed;

  /// Post-play: titoli di coda noti (spec D §12.1). Nel party c'è anche per
  /// il solo voto (coda finita), e a video finito con il voto aperto qui.
  bool _postPlayShown(PlayerViewState view) {
    final rating = _ratingHere;
    return !_chrome.postPlayDismissed &&
        view.status == PlayerStatus.ready &&
        _firstFrame &&
        (_endZone == EndZone.credits || (view.finished && rating)) &&
        (_nextOffer(view) != null || rating);
  }

  /// Scheda piccola: ultimi 30 s senza titoli noti (spec D §12.2), se non
  /// c'è già il post-play.
  bool _cardShown(PlayerViewState view) =>
      _endZone == EndZone.lastSeconds &&
      _canOfferNext(view) &&
      !_postPlayShown(view);

  /// "Guarda i titoli", "Annulla", Esc, clic sul film piccolo. A video
  /// finito (post-play rimasto aperto senza conto alla rovescia) da soli si
  /// esce: non c'è più niente da guardare. Nel gruppo si chiude soltanto,
  /// perché uscire dal player vorrebbe dire lasciare il gruppo.
  void _dismissNext() {
    if (!_inParty && ref.read(playerControllerProvider(widget.args)).finished) {
      _exit();
      return;
    }
    // "Guarda i titoli" o Esc chiudono anche il pannello del voto.
    if (_ratingHere &&
        _postPlayShown(ref.read(playerControllerProvider(widget.args)))) {
      _dismissFinishedRating();
    }
    _chrome.dismissPostPlay();
    _syncPlayback();
  }

  /// "Riproduci ora" (pulsante o conto alla rovescia) della scheda o del
  /// post-play: vale solo se l'offerta è ancora mostrata. Uscendo
  /// (`AnimatedSwitcher`) il pulsante resta montato un attimo e il suo conto
  /// potrebbe scadere dopo che l'utente l'ha chiusa.
  void _playOffered() {
    final view = ref.read(playerControllerProvider(widget.args));
    if (_postPlayShown(view) || _cardShown(view)) _playNext();
  }

  Future<void> _toggleFullscreen() async {
    if (!_window.supportsFullScreen) return;
    final next = !_fullscreen;
    final phone = FormFactor.of(context).phone;
    setState(() => _fullscreen = next);
    await _window.setFullScreen(next);
    if (!mounted || !phone) return;
    await (next ? _window.lockLandscape() : _window.unlockOrientation());
  }

  void _exit() {
    if (_leaving) return;
    _leaving = true;
    // Chiudere il player fa uscire dal watch party: gli altri continuano.
    if (_inParty) {
      _detachParty();
      unawaited(ref.read(watchPartySessionProvider.notifier).leave());
    }
    unawaited(_controller.close());
    if (_fullscreen) {
      _fullscreen = false;
      unawaited(_window.setFullScreen(false));
    }
    // Gli avvisi di conversione riguardano il player: non devono restare
    // (né arrivare dalla coda) sulla schermata a cui si torna.
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    if (context.canPop()) {
      // Un menu aperto sopra il player (modalità, distintivo, inviti) è una
      // rotta dello stesso navigatore: `pop` chiuderebbe quello, e il player
      // resterebbe aperto ma già in uscita, senza più rispondere. Prima si
      // chiude quel che c'è sopra.
      final route = ModalRoute.of(context);
      if (route != null && !route.isCurrent) {
        Navigator.of(context).popUntil((other) => other == route);
      }
      context.pop();
    } else {
      context.go('/home');
    }
  }

  /// Passa all'episodio successivo (da dove era rimasto, se iniziato),
  /// mantenendo lo schermo intero. Se l'episodio in corso è finito, o si è
  /// già nei titoli di coda (da dove compare la scheda "Prossimo
  /// episodio"), lo si segna come visto: altrimenti resterebbe "in corso".
  void _playNext({bool finished = false}) {
    // Nel gruppo l'episodio lo cambia il gruppo: il player passa a quello
    // nuovo quando arriva la coda (vedi [_handOverTo]).
    if (_inParty) {
      // A fine coda non c'è niente da chiedere: il `Seek` in sospeso resta.
      if (!_leaving && ref.read(watchPartySessionProvider).hasNext) {
        // Il `Seek` non dice l'elemento: partito dopo il cambio, salterebbe
        // nell'episodio nuovo.
        _authority?.cancelPendingSeek();
        unawaited(_requestNextInParty(widget.args.party!));
      }
      return;
    }
    final view = ref.read(playerControllerProvider(widget.args));
    final next = view.nextEpisode;
    if (next == null || _leaving) return;
    _leaving = true;
    _handingOver = true;
    final engine = _controller.engine;
    final from = nextEpisodeCardFrom(view.segments, engine.duration);
    final watched = finished || (from != null && engine.position >= from);
    unawaited(_controller.close(watched: watched));
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    final userData =
        ref.read(userDataOverridesProvider)[next.id] ?? next.userData;
    final action = primaryActionFor(next, userData);
    final start = action is ResumeAction ? action.position : Duration.zero;
    context.pushReplacement(
        playerRoute(next.id,
            start: start, fullscreen: _fullscreen, origin: widget.origin),
        extra: playerReplacement);
  }

  /// Chiede al gruppo l'elemento dopo [playlistItemId] e, se la richiesta
  /// arriva al server, la annuncia agli altri (spec E §7.4). Il canale si prende prima
  /// dell'attesa: nel frattempo il player può chiudersi.
  Future<void> _requestNextInParty(String playlistItemId) async {
    final channel = ref.read(partyChannelProvider.notifier);
    final requested = await ref
        .read(watchPartySessionProvider.notifier)
        .nextItem(playlistItemId);
    if (requested) channel.announce(PartyAction.nextItem);
  }

  /// Torna al titolo precedente (spec H §9.1). Nel gruppo lo chiede al
  /// gruppo; da soli apre l'episodio prima, da dove era rimasto, senza
  /// segnare come visto quello che si lascia.
  void _playPrevious() {
    if (_inParty) {
      // Sul primo della coda non c'è niente da chiedere: il `Seek` in
      // sospeso resta.
      if (!_leaving && ref.read(watchPartySessionProvider).hasPrevious) {
        // Come per il successivo: un `Seek` in sospeso salterebbe
        // nell'elemento nuovo.
        _authority?.cancelPendingSeek();
        unawaited(_requestPreviousInParty(widget.args.party!));
      }
      return;
    }
    final previous =
        ref.read(playerControllerProvider(widget.args)).previousEpisode;
    if (previous == null || _leaving) return;
    _leaving = true;
    _handingOver = true;
    unawaited(_controller.close());
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    final userData =
        ref.read(userDataOverridesProvider)[previous.id] ?? previous.userData;
    final action = primaryActionFor(previous, userData);
    final start = action is ResumeAction ? action.position : Duration.zero;
    context.pushReplacement(
        playerRoute(previous.id,
            start: start, fullscreen: _fullscreen, origin: widget.origin),
        extra: playerReplacement);
  }

  /// Chiede al gruppo l'elemento prima di [playlistItemId] e, se la
  /// richiesta arriva al server, la annuncia agli altri (spec H §10).
  Future<void> _requestPreviousInParty(String playlistItemId) async {
    final channel = ref.read(partyChannelProvider.notifier);
    final requested = await ref
        .read(watchPartySessionProvider.notifier)
        .previousItem(playlistItemId);
    if (requested) channel.announce(PartyAction.previousItem);
  }

  /// Fine del video: episodio successivo se previsto, altrimenti uscita.
  void _onFinished() {
    // Nel gruppo si passa all'elemento dopo della coda (il server scarta le
    // richieste doppie degli altri). A fine coda si resta sul video.
    if (_leaving) return;
    if (_inParty) {
      unawaited(_finishInParty());
      return;
    }
    final view = ref.read(playerControllerProvider(widget.args));
    final autoplay = ref.read(playerSettingsProvider).autoplayNext;
    if (view.nextEpisode != null && autoplay && !_chrome.postPlayDismissed) {
      _playNext(finished: true);
    } else if (!_postPlayShown(view)) {
      _exit();
    }
    // Post-play aperto e nessun conto alla rovescia: si resta lì (film
    // fermo sull'ultimo fotogramma) finché non si sceglie (spec D §12.1).
  }

  void _publishMetadata(JellyfinItem item) {
    unawaited(_mediaSession.setMetadata(
      title: cardTitle(item),
      subtitle: cardSubtitle(item),
      thumbnailUrl: ref.read(imageUrlsProvider).poster(item)?.url,
    ));
  }

  /// Nel watch party il player segue il gruppo: il driver applica i comandi,
  /// l'autorità manda al gruppo pausa, ripresa e salti.
  void _attachParty(PlayerController controller) {
    final party = widget.args.party;
    // Uscendo dal player (o passando all'elemento dopo) non si ricollega.
    if (party == null || _driver != null || _leaving) return;
    final current = ref.read(watchPartySessionProvider);
    final session = ref.read(watchPartySessionProvider.notifier);
    final serverClock = session.serverClock;
    if (!current.inGroup || serverClock == null) return;
    final notices = ref.read(partyNoticesProvider.notifier);
    final channel = ref.read(partyChannelProvider.notifier);
    _driver = GroupPlaybackDriver(
      engine: controller.engine,
      api: session.api,
      clock: serverClock,
      playlistItemId: party,
      commands: session.commands,
      lastCommand: session.lastCommand,
      onResync: () =>
          notices.show(const PartyNotice(PartyNoticeKind.resync)),
      startLag: session.startLag,
      onDrift: (drift) => session.lastDrift = drift,
      waitExclusion: session,
    )..start();
    final authority = GroupAuthority(
      api: session.api,
      engine: controller.engine,
      // Spec D §9.3: un'azione appena data da tastiera ha già la sua
      // pillola; l'avviso "Hai…" registra solo l'eco.
      onAction: (kind, {position}) {
        notices.mine(kind,
            position: position, show: !_chrome.isRecentKeyAction(kind));
        // Spec E §7.4: gli altri vedono il nostro nome.
        channel.announceMine(kind, position: position);
      },
    );
    _authority = authority;
    controller.setAuthority(authority);
  }

  /// Il player smette di seguire il gruppo: uscita, passaggio all'elemento
  /// dopo, o il server ci ha tolto dal gruppo (si continua da soli).
  void _detachParty() {
    final driver = _driver;
    _driver = null;
    unawaited(driver?.dispose());
    _authority?.dispose();
    _authority = null;
    _controller.setAuthority(null);
  }

  /// Il gruppo è passato a un altro elemento della coda (episodio
  /// successivo, nuovo titolo): questo player lascia il posto a quello
  /// nuovo, con lo schermo intero com'è. L'episodio lasciato finito o sui
  /// titoli di coda si segna come visto.
  void _handOverTo(PlayQueueEntry entry) {
    if (_leaving) return;
    _leaving = true;
    _handingOver = true;
    // Driver e autorità si fermano subito, non alla chiusura della pagina:
    // un `Seek` in sospeso (senza elemento) salterebbe nell'episodio nuovo.
    _detachParty();
    _releaseTimer?.cancel();
    _releaseTimer = null;
    final view = ref.read(playerControllerProvider(widget.args));
    final engine = _controller.engine;
    final from = nextEpisodeCardFrom(view.segments, engine.duration);
    final watched = view.finished || (from != null && engine.position >= from);
    unawaited(_controller.close(watched: watched));
    ScaffoldMessenger.maybeOf(context)?.clearSnackBars();
    // La coda aperta resta aperta nel player nuovo.
    ref
        .read(partyQueuePanelCarryProvider)
        .carry(open: _chrome.popup == PlayerPopup.queue);
    context.pushReplacement(
        playerRoute(
          entry.itemId,
          start:
              ref.read(watchPartySessionProvider.notifier).estimatedPosition(),
          fullscreen: _fullscreen,
          party: entry.playlistItemId,
          origin: widget.origin,
        ),
        extra: playerReplacement);
  }

  /// "Guarda insieme" mentre si guarda da soli (spec B §5.2): il gruppo parte
  /// da qui, e il routing riapre il player sullo stesso punto in modalità
  /// gruppo (sostituendo questo, vedi [PlayerHandover]). Se la coda non
  /// arriva, o si esce prima, questo player esce come sempre. Riuscita la
  /// richiesta il pulsante non torna: si aspetta il player del gruppo. Il
  /// menu delle modalità (spec F §9.1) è ancorato a [buttonContext]: mentre
  /// è aperto il pulsante resta, e chiuso senza scegliere non cambia nulla.
  /// Il punto di partenza si legge dopo la scelta.
  Future<void> _watchTogether(BuildContext buttonContext) async {
    final item = ref.read(playerControllerProvider(widget.args)).item;
    if (item == null || _leaving || _startingParty || _choosingMode) return;
    _choosingMode = true;
    final bool started;
    try {
      started = await watchTogether(
        context,
        ref,
        item,
        startAt: () => _controller.engine.position,
        menuAnchor: buttonContext,
        onStarting: () {
          _choosingMode = false;
          if (mounted) setState(() => _startingParty = true);
        },
      );
    } finally {
      _choosingMode = false;
    }
    if (!mounted || _leaving) return;
    if (!started && _startingParty) setState(() => _startingParty = false);
  }

  void _sendTimeline() {
    if (!mounted) return;
    if (ref.read(playerControllerProvider(widget.args)).status !=
        PlayerStatus.ready) {
      return;
    }
    final engine = _controller.engine;
    unawaited(_mediaSession.setTimeline(
        position: engine.position, duration: engine.duration));
  }

  /// Tasti del pannello media e della tastiera multimediale. Play e pausa
  /// danno la stessa pillola di Spazio, prima del comando (vedi [_run]).
  void _onMediaButton(MediaButton button) {
    if (!mounted || _leaving) return;
    switch (button) {
      case MediaButton.play:
        _showPlayFeedback(playing: true);
        unawaited(_controller.play());
      case MediaButton.pause:
        _showPlayFeedback(playing: false);
        unawaited(_controller.pause());
      case MediaButton.next:
        _playNext();
      case MediaButton.previous:
        _playPrevious();
      case MediaButton.stop:
        _exit();
    }
  }

  /// Pillola di play/pausa, solo a player pronto (come per Spazio).
  void _showPlayFeedback({required bool playing}) {
    final ready = ref.read(playerControllerProvider(widget.args)).status ==
        PlayerStatus.ready;
    if (ready) _chrome.showFeedback(PlayFeedback(playing: playing));
  }

  /// Esc: pannello o chat → post-play o scheda → schermo intero → uscita
  /// (spec D §9.1, spec E §11). A video finito da soli il post-play non si
  /// chiude: si esce. Nel party si chiude e basta (decisione 7): uscire vuol
  /// dire lasciare il gruppo.
  void _escape() {
    final view = ref.read(playerControllerProvider(widget.args));
    final androidPhone = FormFactor.of(context).phone &&
        ref.read(hostPlatformProvider) == HostPlatform.android;
    if (_chrome.keysCard) {
      _chrome.closeKeysCard();
    } else if (_chrome.popup == PlayerPopup.rating) {
      _closeRatingPanel();
    } else if (_chrome.popup != null) {
      _chrome.closePopup();
    } else if ((_postPlayShown(view) && (!view.finished || _inParty)) ||
        _cardShown(view)) {
      _dismissNext();
    } else if (FormFactor.of(context).tv &&
        (_controlsShown(view) || _chrome.pauseScreen)) {
      _chrome.hideControls();
    } else if (!androidPhone && _fullscreen) {
      unawaited(_toggleFullscreen());
    } else {
      _exit();
    }
  }

  /// I controlli si vedono davvero: la stessa condizione dello strato dei
  /// controlli (né caricamento, né errore, né post-play).
  bool _controlsShown(PlayerViewState view) =>
      _chrome.controlsVisible &&
      view.status == PlayerStatus.ready &&
      _firstFrame &&
      !_postPlayShown(view);

  /// Telecomando (TV): OK = pausa/play, Sinistra/Destra e i tasti media =
  /// ±10 s, Su/Giù = solo i controlli; tutti li mostrano. Con i controlli
  /// visibili e il focus su un pulsante, OK e frecce restano al pulsante e
  /// allo spostamento del focus. `null` = tasto da gestire come fuori dalla
  /// TV.
  KeyEventResult? _onTvKey(KeyEvent event) {
    final key = event.logicalKey;
    // Su Android il Back arriva prima come tasto e poi come pop di sistema:
    // il tasto non deve contare come attività (chiuderebbe "Stai guardando"
    // e il pop poi uscirebbe), decide tutto `_escape`.
    if (key == LogicalKeyboardKey.goBack) return KeyEventResult.ignored;
    if (!tvCommands.containsKey(key)) return null;
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    // Sull'errore frecce e OK sono dei suoi pulsanti (spec §4.6).
    if (ref.read(playerControllerProvider(widget.args)).status ==
        PlayerStatus.error) {
      return KeyEventResult.ignored;
    }
    final command = tvCommands[key];
    // Un pulsante ha il focus ("Salta intro" anche a controlli nascosti); un
    // pulsante dei controlli nascosti non conta.
    final onControl = !_focusNode.hasPrimaryFocus &&
        (_chrome.controlsVisible || !_controlsScope.hasFocus);
    final media = key == LogicalKeyboardKey.mediaRewind ||
        key == LogicalKeyboardKey.mediaFastForward;
    _chrome.showForKey();
    if (event is KeyDownEvent) {
      // Su dalla fila dei pulsanti torna alla barra (il player: ←/→ saltano).
      if (key == LogicalKeyboardKey.arrowUp && _controlsScope.hasFocus) {
        _focusNode.requestFocus();
        return KeyEventResult.handled;
      }
      // Giù dalla barra porta il focus su play/pausa.
      if (key == LogicalKeyboardKey.arrowDown &&
          _focusNode.hasPrimaryFocus &&
          _controlsShown(ref.read(playerControllerProvider(widget.args)))) {
        _playFocusNode.requestFocus();
        return KeyEventResult.handled;
      }
    }
    // Con "Salta intro" a fuoco ←/→ saltano lo stesso; il focus resta lì.
    final seekOnSkip = _skipScope.hasFocus &&
        (key == LogicalKeyboardKey.arrowLeft ||
            key == LogicalKeyboardKey.arrowRight);
    if (onControl && !media && !seekOnSkip) return KeyEventResult.ignored;
    final repeatable = command != PlayerCommand.togglePlay;
    if (command != null && (event is KeyDownEvent || repeatable)) {
      _run(command);
    }
    return KeyEventResult.handled;
  }

  /// Chat aperta: i tasti vanno al suo campo (lettere, Spazio, frecce,
  /// Backspace, Invio), tranne Esc che la chiude (spec E §11). Contano
  /// comunque come attività.
  KeyEventResult _onChatKey(KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    _chrome.keyActivity();
    final key = event.logicalKey;
    if (event is KeyDownEvent && key == LogicalKeyboardKey.escape) {
      _chrome.closePopup(PlayerPopup.chat);
      return KeyEventResult.handled;
    }
    // I tasti multimediali non scrivono nulla: fanno il loro comando.
    if (isMediaKey(key)) {
      final command = _commandFor(event);
      if (command == null) return KeyEventResult.ignored;
      _run(command);
      return KeyEventResult.handled;
    }
    // Il focus è finito fuori dal campo (per esempio al player): il tasto
    // lo riporta lì e basta, altrimenti la tastiera non scriverebbe più.
    if (!_chatFocusNode.hasFocus) {
      _chatFocusNode.requestFocus();
      return KeyEventResult.handled;
    }
    // Tab e Maiusc+Tab porterebbero il focus fuori dal campo.
    if (key == LogicalKeyboardKey.tab) return KeyEventResult.handled;
    // Invio tenuto premuto dopo aver aperto la chat (o mandato un
    // messaggio): la ripetizione manderebbe il campo vuoto, chiudendola.
    if (event is KeyRepeatEvent && _openChatKeys.contains(key)) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// Il campo di ricerca del pannello "Coda" ha il focus: i tasti vanno a
  /// lui (spec H §9.3), tranne quelli multimediali; Tab non lo lascia. Esc lo
  /// prende il campo stesso (svuota, poi chiude il pannello).
  KeyEventResult _onQueueSearchKey(KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    _chrome.keyActivity();
    final key = event.logicalKey;
    if (isMediaKey(key)) {
      final command = _commandFor(event);
      if (command == null) return KeyEventResult.ignored;
      _run(command);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.tab) return KeyEventResult.handled;
    return KeyEventResult.ignored;
  }

  /// Il campo di ricerca della coda o del commento del voto ha perso il focus
  /// (vista cambiata, pannello chiuso): se non l'ha preso nessun altro, torna
  /// al player. Il passaggio da un campo all'altro (due viste Aggiungi nella
  /// dissolvenza) resta dentro il pannello e non arriva qui.
  void _onPanelFieldFocus() {
    if (_queueSearchFocused || _ratingCommentFocused) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !(ModalRoute.isCurrentOf(context) ?? true)) return;
      // App inattiva (Alt+Tab): Flutter mette il focus sulla radice e si
      // ricorda il campo, che gli rende al ritorno. Se il player lo
      // prendesse ora, il campo andrebbe perso.
      final lifecycle = WidgetsBinding.instance.lifecycleState;
      if (lifecycle != null && lifecycle != AppLifecycleState.resumed) return;
      final primary = FocusManager.instance.primaryFocus;
      if (primary == FocusManager.instance.rootScope) return;
      if (primary == null || primary is FocusScopeNode) {
        _focusNode.requestFocus();
      }
    });
  }

  /// Il post-play o l'errore chiudono il pannello "Coda" (spec H §9.1), ma
  /// non mentre il suo campo di ricerca ha il focus: il focus tornerebbe al
  /// player e le lettere dopo diventerebbero comandi (la N di "dune" farebbe
  /// passare il gruppo al titolo dopo). Il pannello resta sopra, e lo chiude
  /// l'utente con Esc o ✕.
  void _closeQueueUnlessTyping() {
    if (!_queueSearchFocused) _chrome.closePopup(PlayerPopup.queue);
  }

  /// Comando del player per [event]. I tasti multimediali valgono solo se
  /// non li riceve già la sessione media di sistema.
  PlayerCommand? _commandFor(KeyEvent event) => playerCommandFor(event,
      altPressed: HardwareKeyboard.instance.isAltPressed,
      mediaKeys: !_mediaSession.handlesMediaKeys);

  /// Ctrl, Alt o Meta premuti: i numeri non mandano reazioni.
  bool get _shortcutModifierPressed {
    final keyboard = HardwareKeyboard.instance;
    return keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed;
  }

  /// Il commento del voto ha il focus: i tasti vanno al campo, come per la
  /// ricerca della coda (una cifra resta testo); Esc riporta i tasti al
  /// player.
  KeyEventResult _onRatingCommentKey(KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.escape) {
      _chrome.keyActivity();
      _focusNode.requestFocus();
      return KeyEventResult.handled;
    }
    return _onQueueSearchKey(event);
  }

  /// Con i numeri del voto visibili (decisione 11) le cifre scelgono il voto
  /// (0 = 10) e ←/→ lo spostano, senza reazioni né salti. `false` se il
  /// tasto non è del voto.
  bool _onRatingKey(KeyEvent event) {
    if (!_inParty) return false;
    final key = event.logicalKey;
    final score = _scoreKeys[key];
    final step = key == LogicalKeyboardKey.arrowLeft
        ? -1
        : key == LogicalKeyboardKey.arrowRight
            ? 1
            : null;
    if ((score == null && step == null) || _shortcutModifierPressed) {
      return false;
    }
    final visible = _chrome.popup == PlayerPopup.rating ||
        (_ratingHere &&
            _postPlayShown(ref.read(playerControllerProvider(widget.args))));
    if (!visible || !(ref.read(ratingRoundProvider)?.showsPicker ?? false)) {
      return false;
    }
    if (event is KeyDownEvent) {
      final rating = ref.read(ratingRoundProvider.notifier);
      if (score != null) {
        rating.select(score);
      } else {
        rating.step(step!);
      }
    }
    if (event is! KeyUpEvent) _chrome.keyActivity();
    return true;
  }

  /// "Cerca sottotitoli" del pannello tracce: la finestra è una rotta sopra
  /// il player, quindi finché è aperta i tasti non arrivano a [_onKey]. Una
  /// traccia nuova entra nella lista senza fermare il video, se si può.
  Future<void> _searchSubtitles(
      PlayerController controller, PlayerViewState view) async {
    _chrome.closePanel();
    Future<SubtitleRefresh>? refresh;
    await showSubtitlesDialog(
      context,
      itemId: widget.args.itemId,
      title: view.item == null
          ? ''
          : itemContextLine(AppLocalizations.of(context), view.item!),
      onTrackAdded: () => refresh = controller.refreshSubtitleStreams(),
    );
    // Sotto la finestra l'avviso scadrebbe prima che si veda: compare solo
    // a finestra chiusa (la rilettura può non essere ancora finita).
    final nextPlayback = await refresh == SubtitleRefresh.nextPlayback;
    if (nextPlayback && mounted) {
      _chrome.showFeedback(
        const NoticeFeedback(PlayerNotice.subtitleNextPlayback),
        duration: PlayerChromeController.noticeDuration,
      );
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (_chrome.chatOpen) return _onChatKey(event);
    if (_queueSearchFocused) return _onQueueSearchKey(event);
    if (_ratingCommentFocused) return _onRatingCommentKey(event);
    if (_onRatingKey(event)) return KeyEventResult.handled;
    // ? apre e chiude la scheda dei tasti (non su TV e telefono); da una
    // tastiera italiana è Maiusc+' e il tasto logico non è `question`: conta
    // il carattere. Il ramo `question` non si simula nei test (flutter_test
    // non ha il tasto fisico).
    final form = FormFactor.of(context);
    if (event is KeyDownEvent &&
        (event.character == '?' ||
            event.logicalKey == LogicalKeyboardKey.question) &&
        !form.tv &&
        !form.touch) {
      _chrome
        ..keyActivity()
        ..toggleKeysCard();
      return KeyEventResult.handled;
    }
    // Invio apre la chat del watch party, solo con il focus al player: su
    // un pulsante (per esempio "Riprova") lo preme.
    if (event is KeyDownEvent &&
        _openChatKeys.contains(event.logicalKey) &&
        _focusNode.hasPrimaryFocus &&
        _chatAvailable) {
      _chrome
        ..keyActivity()
        ..openPopup(PlayerPopup.chat);
      return KeyEventResult.handled;
    }
    // 1–6 mandano una reazione (spec E §10.3), solo con il focus al player:
    // niente controlli né pillola, e tenendo premuto non si ripete. Con
    // Ctrl, Alt o Meta premuti sono scorciatoie, non reazioni: il tasto
    // prosegue come gli altri.
    final reaction = _reactionKeys[event.logicalKey];
    if (reaction != null &&
        !_shortcutModifierPressed &&
        _focusNode.hasPrimaryFocus &&
        _chatAvailable) {
      if (event is KeyDownEvent) _sendReaction(reaction);
      if (event is! KeyUpEvent) _chrome.keyActivity();
      return KeyEventResult.handled;
    }
    if (FormFactor.of(context).tv) {
      final result = _onTvKey(event);
      if (result != null) return result;
    }
    final command = _commandFor(event);
    // Qualsiasi tasto premuto (anche senza comando) chiude "Stai guardando"
    // e rifà gli 8 s (spec D §5.1); il rilascio non conta.
    var dismissingPause = false;
    if (event is! KeyUpEvent) {
      dismissingPause = _chrome.pauseScreen;
      _chrome.keyActivity();
    }
    // Con "Stai guardando" aperta Esc la chiude soltanto: non esce dal
    // player (né dal watch party).
    if (dismissingPause && command == PlayerCommand.escape) {
      return KeyEventResult.handled;
    }
    if (command == null) return KeyEventResult.ignored;
    _run(command);
    return KeyEventResult.handled;
  }

  /// Rotella del mouse: volume come ↑/↓ (issue #4), con la pillola e senza
  /// mostrare i controlli. Si registra nel `pointerSignalResolver`, dove
  /// vince il widget più interno: sul pannello "Audio e sottotitoli" la
  /// rotella resta al pannello.
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final dy = event.scrollDelta.dy;
    // Orizzontale (o tilt della rotella): niente.
    if (dy == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!mounted) return;
      _chrome.keyActivity();
      _run(dy < 0 ? PlayerCommand.volumeUp : PlayerCommand.volumeDown);
    });
  }

  /// Comando da tastiera (o dalla rotella, per il volume): la pillola mostra
  /// il riscontro (spec D §9), i controlli non compaiono. Il riscontro va
  /// dato **prima** del comando: nel watch party l'avviso "Hai…" che segue
  /// controlla che la pillola ci sia già (vedi [_attachParty]).
  void _run(PlayerCommand command) {
    final controller = _controller;
    final ready = ref.read(playerControllerProvider(widget.args)).status ==
        PlayerStatus.ready;
    switch (command) {
      case PlayerCommand.togglePlay:
        if (ready) {
          _chrome.showFeedback(
              PlayFeedback(playing: !controller.engine.playing));
        }
        unawaited(controller.togglePlay());
      case PlayerCommand.seekBack:
        _seekBy(-seekStep, ready: ready);
      case PlayerCommand.seekForward:
        _seekBy(seekStep, ready: ready);
      case PlayerCommand.volumeUp:
        unawaited(controller.changeVolumeBy(volumeStep));
        _showVolume();
      case PlayerCommand.volumeDown:
        unawaited(controller.changeVolumeBy(-volumeStep));
        _showVolume();
      case PlayerCommand.toggleMute:
        unawaited(controller.toggleMute());
        _showVolume();
      case PlayerCommand.subtitleDelayDown:
        unawaited(controller.shiftSubtitleDelay(-subtitleDelayStep));
        _showSubtitleDelay();
      case PlayerCommand.subtitleDelayUp:
        unawaited(controller.shiftSubtitleDelay(subtitleDelayStep));
        _showSubtitleDelay();
      case PlayerCommand.toggleFullscreen:
        unawaited(_toggleFullscreen());
      case PlayerCommand.nextEpisode:
        _playNext();
      case PlayerCommand.previous:
        _playPrevious();
      case PlayerCommand.escape:
        _escape();
      case PlayerCommand.exit:
        _exit();
    }
  }

  /// Salto da tastiera con la pillola (i salti di fila si sommano).
  void _seekBy(Duration step, {required bool ready}) {
    final engine = _controller.engine;
    if (ready) {
      _chrome.seek(step, from: engine.position, duration: engine.duration);
    }
    unawaited(_controller.seekBy(step));
  }

  /// Volume e muto dopo il tasto: il controller li aggiorna subito.
  void _showVolume() {
    final view = ref.read(playerControllerProvider(widget.args));
    _chrome.showFeedback(VolumeFeedback(volume: view.volume, muted: view.muted));
  }

  void _showSubtitleDelay() => _chrome.showFeedback(SubtitleDelayFeedback(
      ref.read(playerControllerProvider(widget.args)).subtitleDelay));

  /// Anteprima trickplay per la barra; `null` se il server non ne ha.
  Widget? Function(Duration)? _previewFor(PlayerViewState view) {
    final item = view.item;
    final plan = view.plan;
    if (item == null || plan == null) return null;
    final trickplay = pickTrickplay(item, plan.mediaSource.id);
    if (trickplay == null) return null;
    final (:mediaSourceId, :info) = trickplay;
    final serverUrl = ref.read(appConfigProvider).serverUrl;
    return (position) {
      final tile = trickplayTileAt(info, position);
      if (tile == null) return null;
      return TrickplayPreview(
        url: trickplaySheetUrl(serverUrl,
            itemId: item.id,
            width: info.width,
            sheet: tile.sheet,
            mediaSourceId: mediaSourceId),
        info: info,
        tile: tile,
      );
    };
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final provider = playerControllerProvider(widget.args);
    final view = ref.watch(provider);
    final controller = ref.read(provider.notifier);
    final settings = ref.watch(playerSettingsProvider);
    final next = view.nextEpisode;
    if (_inParty) _attachParty(controller);
    final party = _inParty ? ref.watch(watchPartySessionProvider) : null;
    // I dettagli dei titoli in coda arrivano dopo: il post-play li aspetta.
    if (_inParty) ref.watch(partyQueueItemsProvider);
    final offer = _nextOffer(view);
    final canWatchTogether = widget.args.party == null &&
        ref.watch(syncPlayAccessProvider).canCreate &&
        view.item != null &&
        !_startingParty;
    // Chat del watch party: c'è con il canale del plugin attivo (spec E §9).
    final chat = widget.args.party != null
        ? ref.watch(partyChannelProvider
            .select((s) => (active: s.active, unread: s.unread)))
        : null;
    final chatActive = _inParty && (chat?.active ?? false);
    // La votazione del party (spec Q §7): il player la segue solo nel gruppo.
    final rating = _inParty
        ? ref.watch(ratingRoundProvider.select((v) => v == null
            ? null
            : (
                phase: v.round.phase,
                unavailable: v.unavailable,
                here: jellyfinIdKey(v.playlistItemId) ==
                    jellyfinIdKey(widget.args.party!),
              )))
        : null;
    final ratingHere = rating?.here ?? false;
    final holding = rating != null &&
        rating.here &&
        !rating.unavailable &&
        rating.phase == RatingPhase.voting;
    // Il conto dopo `Revealed` a video finito (vedi [_startRelease]).
    final releasing = _releaseAt != null;

    ref.listen(provider.select((s) => s.finished), (_, finished) {
      if (finished) _onFinished();
    });
    ref.listen(provider.select((s) => s.playing), (_, playing) {
      _syncPlayback();
      unawaited(_mediaSession.setPlaying(playing));
    });
    ref.listen(
        provider.select(
            (s) => (s.status, s.buffering, s.finished, s.item != null)),
        (_, _) => _syncPlayback());
    ref.listen(provider.select((s) => s.item), (_, item) {
      if (item != null) _publishMetadata(item);
    });
    // I segmenti arrivano dopo la partenza: a video fermo nessuna posizione
    // nuova ricalcolerebbe la zona.
    ref.listen(provider.select((s) => s.segments), (_, _) => _updateEndZone());
    ref.listen(provider.select((s) => s.nextEpisode != null), (_, hasNext) {
      // Nel gruppo il "successivo" segue la coda (vedi sotto).
      if (!_inParty) unawaited(_mediaSession.setNextEnabled(hasNext));
    });
    ref.listen(provider.select((s) => s.previousEpisode != null),
        (_, hasPrevious) {
      // Nel gruppo il "precedente" segue la coda.
      if (!_inParty) unawaited(_mediaSession.setPreviousEnabled(hasPrevious));
    });
    ref.listen(provider.select((s) => s.transcodingFallback), (_, fallback) {
      if (fallback) {
        _chrome.showFeedback(
          const NoticeFeedback(PlayerNotice.transcoding),
          duration: PlayerChromeController.noticeDuration,
        );
      }
    });
    ref.listen(provider.select((s) => s.status), (previous, status) {
      // Una riapertura non riuscita (cambio di traccia) mentre il pannello è
      // aperto: lo strato dell'errore non deve avere il pannello a fianco
      // (le tracce, o la coda del gruppo, salvo mentre si scrive nel suo
      // campo: vedi [_closeQueueUnlessTyping]).
      // La barretta delle reazioni, sparito il suo pulsante con i controlli,
      // resterebbe aperta senza vedersi (e il primo Esc sarebbe suo).
      if (status == PlayerStatus.error) {
        _chrome
          ..closePanel()
          ..closePopup(PlayerPopup.reactions);
        _closeQueueUnlessTyping();
      }
      if (status != PlayerStatus.ready) {
        // Errore, "Riprova" o ripiego: i comandi del gruppo aspettano il
        // prossimo caricamento.
        if (previous == PlayerStatus.ready || status == PlayerStatus.error) {
          _driver?.onUnloaded(failed: status == PlayerStatus.error);
        }
        return;
      }
      if (!_firstFrame) {
        _firstFrameTimer?.cancel();
        _firstFrameTimer =
            Timer(PlayerScreen.firstFrameTimeout, _onFirstFrame);
      }
      final driver = _driver;
      if (driver != null) {
        unawaited(driver.onLoaded());
      } else if (widget.args.party != null) {
        // Gruppo non disponibile (o tolto dal server): il player parte da
        // solo (il controller di un player del gruppo non lo fa).
        unawaited(controller.play());
      }
    });
    if (widget.args.party != null) {
      ref.listen(
          watchPartySessionProvider
              .select((s) => s.inGroup ? s.members.length : null),
          (_, members) => unawaited(_mediaSession.setParty(members)));
      // Canale spento (plugin tolto) con la chat o la barretta delle
      // reazioni aperte: si chiudono.
      ref.listen(partyChannelProvider.select((s) => s.active), (_, active) {
        if (active) return;
        _chrome
          ..closePopup(PlayerPopup.chat)
          ..closePopup(PlayerPopup.reactions);
      });
    }
    if (_inParty) {
      ref.listen(
          watchPartySessionProvider.select(
              (s) => s.inGroup && s.groupState == GroupState.waiting),
          (_, _) => _syncPlayback());
      ref.listen(
          watchPartySessionProvider.select((s) => s.inGroup && s.hasNext),
          (_, hasNext) {
        if (_inParty && !_leaving) {
          unawaited(_mediaSession.setNextEnabled(hasNext));
        }
      });
      ref.listen(
          watchPartySessionProvider.select((s) => s.inGroup && s.hasPrevious),
          (_, hasPrevious) {
        if (_inParty && !_leaving) {
          unawaited(_mediaSession.setPreviousEnabled(hasPrevious));
        }
      });
      ref.listen(watchPartySessionProvider.select((s) => s.inGroup),
          (_, inGroup) {
        if (inGroup || _leaving) return;
        // Il server ci ha tolto dal gruppo: si continua da soli, con
        // l'episodio successivo come fuori da un watch party.
        setState(() => _partyDetached = true);
        _chrome
          ..closePopup(PlayerPopup.chat)
          ..closePopup(PlayerPopup.reactions)
          ..closePopup(PlayerPopup.queue)
          ..closePopup(PlayerPopup.rating);
        _detachParty();
        _controller.leaveParty();
        unawaited(_mediaSession
            .setNextEnabled(ref.read(provider).nextEpisode != null));
        unawaited(_mediaSession
            .setPreviousEnabled(ref.read(provider).previousEpisode != null));
      });
      ref.listen(
          watchPartySessionProvider.select((s) =>
              s.inGroup ? s.queue?.playing?.playlistItemId : null),
          (_, playlistItemId) {
        if (playlistItemId == null || playlistItemId == widget.args.party) {
          return;
        }
        final entry = ref.read(watchPartySessionProvider).queue?.playing;
        if (entry != null) _handOverTo(entry);
      });
      ref.listen(watchPartySessionProvider.select((s) => s.rejoins),
          (_, _) => unawaited(_driver?.onRejoined()));
      // La votazione smette di tenere ferma la coda a video finito: dopo
      // `Revealed` si contano 15 s; se è sparita (`{}`, gruppo lasciato,
      // funzione spenta) si va avanti subito (decisione 8).
      ref.listen(
          ratingRoundProvider
              .select((v) => v?.holdsQueue(widget.args.party!) ?? false),
          (wasHolding, holds) {
        if (wasHolding != true || holds || !ref.read(provider).finished) {
          return;
        }
        final round = ref.read(ratingRoundProvider);
        if (round != null &&
            !round.unavailable &&
            round.round.phase == RatingPhase.revealed) {
          _startRelease();
        } else {
          _releaseQueue();
        }
      });
      // Votazione sparita: il pannello a lato si chiude.
      ref.listen(ratingRoundProvider.select((v) => v != null), (_, exists) {
        if (!exists) _chrome.closePopup(PlayerPopup.rating);
      });
    }

    // Caricamento: finché il file non è pronto e il motore non ha disegnato
    // il primo fotogramma (spec D §10.1).
    final loading = view.status == PlayerStatus.loading ||
        (view.status == PlayerStatus.ready && !_firstFrame);
    final postPlay = _postPlayShown(view);
    final card = _cardShown(view);
    // Il gruppo aspetta qualcuno: nel post-play l'attesa sta sopra di lui
    // (vince l'attesa, spec D §15.3), altrimenti sotto i controlli.
    final groupWaiting = party != null &&
        view.status == PlayerStatus.ready &&
        party.inGroup &&
        party.groupState == GroupState.waiting &&
        !view.buffering;
    void resumeGroup() => unawaited(controller.play());
    // I pannelli a destra: "Audio e sottotitoli" e la coda del gruppo (uno
    // alla volta).
    final tracksPanelOpen = _chrome.panelOpen && view.plan != null;
    final queuePanelOpen = party != null &&
        _chrome.popup == PlayerPopup.queue &&
        party.inGroup;
    final ratingPanelOpen =
        rating != null && _chrome.popup == PlayerPopup.rating;
    final sidePanelOpen = tracksPanelOpen || queuePanelOpen || ratingPanelOpen;
    // Sulla TV "Salta intro" e la scheda prendono il focus appena montati:
    // sotto il pannello delle tracce non ci sono, compaiono quando si chiude.
    final tvPanelCovers = FormFactor.of(context).tv && tracksPanelOpen;
    final motion = WfMotion.of(context);
    // Il post-play compare o sparisce anche senza un cambio di zona (la coda
    // del gruppo, l'uscita dal gruppo, l'episodio successivo arrivato tardi,
    // lo stato del file): dopo il fotogramma, all'arrivo il pannello si
    // chiude (sotto c'è il post-play; vale anche per la coda del gruppo,
    // salvo mentre si scrive nel suo campo), e con lui la barretta delle
    // reazioni (spariti i controlli con il suo pulsante resterebbe aperta
    // senza vedersi, e il primo Esc sarebbe suo); la schermata di pausa
    // segue (spec D §12.1: non c'è durante il post-play).
    if (postPlay != _postPlayWasShown) {
      _postPlayWasShown = postPlay;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (postPlay) {
          _chrome
            ..closePanel()
            ..closePopup(PlayerPopup.reactions)
            ..closePopup(PlayerPopup.rating);
          _closeQueueUnlessTyping();
        }
        _syncPlayback();
      });
    }

    final formFactor = FormFactor.of(context);
    final touch = formFactor.touch;
    // La TV è stretta (960) ma usa le posizioni del desktop (spec §3.5).
    final compact = formFactor.compact && !formFactor.tv;
    final keyboard = MediaQuery.viewInsetsOf(context).bottom > 0;
    // Pannello o chat aperti: il tocco sul film li chiude e basta; sul film
    // piccolo del post-play torna a tutto schermo. `true` se ha chiuso.
    bool closeOverVideo() {
      if (_chrome.popup != null) {
        _chrome.closePopup();
      } else if (_postPlayShown(ref.read(provider))) {
        _dismissNext();
      } else {
        return false;
      }
      return true;
    }

    // Fuori dalla TV questi strati non prendono il focus (le scorciatoie
    // restano sempre attive); sulla TV i loro pulsanti sì.
    Widget focusLayer(FocusScopeNode node, Widget child, {Key? key}) =>
        formFactor.tv
            ? FocusScope(key: key, node: node, child: child)
            : ExcludeFocus(key: key, child: child);
    // Come [focusLayer], ma fuori dalla TV lo strato resta com'era.
    Widget tvScope(FocusScopeNode node, Widget child) =>
        formFactor.tv ? FocusScope(node: node, child: child) : child;

    // Su Android (TV e mobile) l'Indietro di sistema passa da Esc: chiude
    // prima pannelli e controlli, poi esce da `_exit()`.
    final interceptBack =
        formFactor.tv || ref.watch(hostPlatformProvider).isAndroid;
    return PopScope(
      canPop: !interceptBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _escape();
      },
      child: Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: _onKey,
        child: Listener(
          onPointerDown: (event) {
            if (event.buttons & kBackMouseButton != 0) _exit();
          },
          // Col tasto premuto (trascinamento della barra) `onHover` non
          // scatta: i movimenti tengono vivi i controlli.
          // Col dito un tocco che trema di poco muove il puntatore: non
          // deve riportare i controlli che il tocco poi nasconderebbe.
          onPointerMove: (_) {
            if (!touch || _chrome.controlsVisible) _chrome.pointerActivity();
          },
          onPointerSignal: _onPointerSignal,
          child: MouseRegion(
            // Nel post-play i controlli non ci sono ma il cursore resta.
            cursor: _chrome.controlsVisible || postPlay
                ? MouseCursor.defer
                : SystemMouseCursors.none,
            onHover: (_) => _chrome.pointerActivity(),
            // Ogni strato ha una chiave: i figli dello `Stack` si abbinano
            // per posizione, e quando uno strato condizionale compare o
            // sparisce quelli sotto di lui (con il loro stato) verrebbero
            // rimontati.
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Il film: nel post-play si rimpicciolisce (spec D §12.1).
                // Lo spinner del buffering è sul film e lo segue: nel
                // post-play resta sul film piccolo, non sotto l'immagine
                // dell'episodio. Le chiavi tengono fermo il video quando lo
                // spinner entra o esce (non si rimonta).
                PostPlayFrame(
                  key: const ValueKey('player-video'),
                  active: postPlay,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      // Le metà del doppio tocco si misurano sul film (nel
                      // post-play è piccolo), non sulla finestra.
                      LayoutBuilder(
                        builder: (context, box) => GestureDetector(
                          key: const ValueKey('player-video-view'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            if (closeOverVideo()) return;
                            if (touch) {
                              // Col dito il tocco mostra o nasconde i
                              // controlli: la pausa è nel pulsante.
                              _chrome.toggleControls();
                            } else {
                              unawaited(controller.togglePlay());
                            }
                          },
                          // Col dito il doppio tocco salta di 10 s dal lato
                          // toccato, come le frecce (con la pillola); con un
                          // pannello aperto o nel post-play fa come il tocco.
                          onDoubleTapDown: touch
                              ? (details) => _doubleTapLeft =
                                  details.localPosition.dx < box.maxWidth / 2
                              : null,
                          onDoubleTap: touch
                              ? () {
                                  if (closeOverVideo()) return;
                                  _seekBy(
                                      _doubleTapLeft ? -seekStep : seekStep,
                                      ready: ref.read(provider).status ==
                                          PlayerStatus.ready);
                                }
                              : () => unawaited(_toggleFullscreen()),
                          child: controller.engine.buildView(),
                        ),
                      ),
                      if (view.status == PlayerStatus.ready && !loading)
                        BufferingSpinner(
                            key: const ValueKey('player-spinner'),
                            buffering: view.buffering),
                    ],
                  ),
                ),
                // Attesa del gruppo nella riproduzione normale: sotto i
                // controlli, che restano usabili. Nel post-play c'è quella
                // sopra di lui (vedi sotto).
                if (party != null && view.status == PlayerStatus.ready)
                  Positioned.fill(
                    key: const ValueKey('player-party-waiting'),
                    child: ExcludeFocus(
                      child: PartyWaitingOverlay(
                        waiting: groupWaiting && !postPlay,
                        onResume: resumeGroup,
                      ),
                    ),
                  ),
                // "Stai guardando" sopra il fermo immagine, sotto i
                // controlli (spec D §11).
                if (view.status == PlayerStatus.ready && view.item != null)
                  Positioned.fill(
                    key: const ValueKey('player-pause-layer'),
                    child: ExcludeFocus(
                      child: PauseScreen(
                          item: view.item!,
                          visible: _chrome.pauseScreen,
                          engine: controller.engine,
                          onResume: () => unawaited(controller.togglePlay())),
                    ),
                  ),
                if (view.status == PlayerStatus.error)
                  // Sulla TV un livello di focus suo: "Riprova" prende il
                  // focus anche se ce l'ha il player (spec §4.6).
                  tvScope(
                    _errorScope,
                    PlayerErrorLayer(
                      key: const ValueKey('player-error'),
                      item: view.item,
                      error: view.error,
                      onRetry: () => unawaited(controller.retry()),
                      onBack: _exit,
                      backLabel: _backLabel,
                    ),
                  )
                else
                  // I controlli non prendono il focus della tastiera: le
                  // scorciatoie restano sempre attive (non sulla TV).
                  focusLayer(
                    key: const ValueKey('player-controls'),
                    _controlsScope,
                    IgnorePointer(
                      ignoring: !_chrome.controlsVisible || loading || postPlay,
                      child: PlayerOverlay(
                        // Durante il caricamento la freccia per uscire sta
                        // nello strato del caricamento; nel post-play i
                        // controlli non ci sono.
                        visible:
                            _chrome.controlsVisible && !loading && !postPlay,
                        view: view,
                        engine: controller.engine,
                        playFocusNode: _playFocusNode,
                        fullscreen: _fullscreen,
                        onBack: _exit,
                        backLabel: _backLabel,
                        rate: view.rate,
                        // Nel gruppo la velocità resta 1× (il driver la usa
                        // per recuperare gli scarti).
                        onRate: _inParty
                            ? null
                            : (rate) => unawaited(controller.setRate(rate)),
                        onTogglePlay: () => unawaited(controller.togglePlay()),
                        onSeekBy: (offset) =>
                            unawaited(controller.seekBy(offset)),
                        onSeekTo: (position) =>
                            unawaited(controller.seekTo(position)),
                        onVolume: (volume) =>
                            unawaited(controller.setVolume(volume)),
                        onToggleMute: () => unawaited(controller.toggleMute()),
                        onToggleTracks: _chrome.togglePanel,
                        onToggleFullscreen: _window.supportsFullScreen
                            ? () => unawaited(_toggleFullscreen())
                            : null,
                        onNextEpisode: _inParty
                            ? (party != null && party.hasNext
                                ? _playNext
                                : null)
                            : (next == null ? null : _playNext),
                        onPrevious: _inParty
                            ? (party != null && party.hasPrevious
                                ? _playPrevious
                                : null)
                            : (view.previousEpisode == null
                                ? null
                                : _playPrevious),
                        partyQueue: _inParty,
                        chapters: view.item?.chapters ?? const [],
                        preview: _previewFor(view),
                        // Sulla TV il salto col telecomando mostra l'anteprima.
                        previewAt: switch (_chrome.feedback) {
                          SeekFeedback(:final target) when formFactor.tv =>
                            target,
                          _ => null,
                        },
                        partyBadge: party != null && party.inGroup
                            ? PartyBadge(onLeave: _exit)
                            : null,
                        onWatchTogether: canWatchTogether
                            ? (buttonContext) =>
                                unawaited(_watchTogether(buttonContext))
                            : null,
                        onToggleChat: chatActive
                            ? () => _chrome.togglePopup(PlayerPopup.chat)
                            : null,
                        chatUnread: (chat?.unread ?? 0) > 0,
                        onToggleReactions: chatActive
                            ? () => _chrome.togglePopup(PlayerPopup.reactions)
                            : null,
                        reactionsLink: _reactionsLink,
                        onToggleQueue: party != null &&
                                party.inGroup &&
                                party.queue != null
                            ? () {
                                // Aperto dal pulsante: si riparte dalla Coda
                                // (spec H §9.1).
                                if (_chrome.popup != PlayerPopup.queue) {
                                  ref
                                      .read(queuePanelNavProvider.notifier)
                                      .reset();
                                  ref
                                      .read(queueAddSearchProvider.notifier)
                                      .reset();
                                }
                                _chrome.togglePopup(PlayerPopup.queue);
                              }
                            : null,
                      ),
                    ),
                  ),
                // Caricamento sopra il film e i controlli; sfumato via esce
                // dall'albero. Ha una chiave: i figli dello `Stack` si
                // abbinano per posizione, e quando compaiono altri strati
                // prima di lui (spinner, "salta intro") senza chiave
                // perderebbe lo stato (e l'`onEnd` che lo toglie dall'albero).
                if (view.status != PlayerStatus.error)
                  Positioned.fill(
                    key: const ValueKey('player-loading-layer'),
                    child: ExcludeFocus(
                      child: PlayerLoadingLayer(
                        item: view.item,
                        visible: loading,
                        onBack: _exit,
                        backLabel: _backLabel,
                      ),
                    ),
                  ),
                if (_playBlocked)
                  Positioned.fill(
                    key: const ValueKey('player-tap-to-play'),
                    child: ExcludeFocus(
                        child: PlayBlockedLayer(
                            onPlay: _tapToPlay,
                            onBack: _exit,
                            backLabel: _backLabel)),
                  ),
                if (view.status == PlayerStatus.ready) ...[
                  // Salta intro / riassunto: visibile anche a controlli
                  // nascosti.
                  Positioned(
                    key: const ValueKey('player-skip'),
                    right: compact ? 16 : 32,
                    bottom: 150,
                    child: focusLayer(
                      _skipScope,
                      tvPanelCovers
                          ? const SizedBox.shrink()
                          : SkipSegmentButton(
                              engine: controller.engine,
                              segments: view.segments,
                              onSkip: () =>
                                  unawaited(controller.skipCurrentSegment()),
                            ),
                    ),
                  ),
                  // Scheda piccola negli ultimi 30 s senza titoli noti
                  // (spec D §12.2); sempre presente, il contenuto cambia.
                  Positioned(
                    key: const ValueKey('player-next-card'),
                    right: compact ? 16 : 32,
                    bottom: 150,
                    child: focusLayer(
                      _nextCardScope,
                      AnimatedSwitcher(
                        duration: WfMotion.fast,
                        switchInCurve: _offerSwitchInCurve,
                        switchOutCurve: WfMotion.accelerateReverse,
                        child: card && offer != null && !tvPanelCovers
                            ? NextEpisodeCard(
                                key: ValueKey(offer.id),
                                episode: offer,
                                label: _nextOfferLabel(l, view, offer),
                                // La coda del gruppo può mescolare serie: se
                                // il prossimo è di un'altra, si dice quale.
                                showSeries: offer.kind == ItemKind.episode &&
                                    offer.seriesId != view.item?.seriesId,
                                // Nel gruppo nessun conto alla rovescia: si
                                // va avanti con il pulsante o a fine video.
                                countdown: !_inParty && settings.autoplayNext,
                                paused: !view.playing || view.buffering,
                                onPlay: _playOffered,
                                onWatchCredits: _dismissNext,
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ],
                // Post-play: informazioni e pulsanti accanto al film piccolo
                // (spec D §12.1); sempre presente, il contenuto cambia.
                Positioned.fill(
                  key: const ValueKey('player-post-play'),
                  child: focusLayer(
                    _postPlayScope,
                    AnimatedSwitcher(
                      duration: WfMotion.fast,
                      switchInCurve: _offerSwitchInCurve,
                      switchOutCurve: WfMotion.accelerateReverse,
                      child: postPlay
                          ? SizedBox.expand(
                              key: ValueKey(offer?.id ?? 'rating'),
                              child: PostPlayLayer(
                                episode: offer,
                                label: offer == null
                                    ? null
                                    : _nextOfferLabel(l, view, offer),
                                // Dopo `Revealed` a video finito il conto dei
                                // 15 s, che non si ferma (il video è finito).
                                countdown: releasing ||
                                    (!_inParty && settings.autoplayNext),
                                countdownSeconds: releasing
                                    ? _releaseLeft
                                    : PlayNowButton.countdownFrom,
                                paused: !releasing &&
                                    (!view.playing || view.buffering),
                                // A destra c'è il pannello del voto.
                                showImage: !ratingHere,
                                waiting: holding,
                                onPlay: releasing
                                    ? () => _releaseQueue(announce: true)
                                    : _playOffered,
                                onWatchCredits: _dismissNext,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  ),
                ),
                // Il voto del party nel post-play (spec Q §7), a destra del
                // film piccolo, al posto dell'immagine. Non è dentro
                // `ExcludeFocus`: il campo del commento prende il focus; il
                // nodo intorno dice al player se ce l'ha.
                if (party != null)
                  Positioned.fill(
                    key: const ValueKey('player-rating-post-play'),
                    child: Focus(
                      focusNode: _ratingPanelFocusNode,
                      includeSemantics: false,
                      child: AnimatedSwitcher(
                        duration: motion.duration(WfMotion.medium),
                        switchOutCurve: WfMotion.accelerateReverse,
                        child: postPlay && ratingHere
                            ? LayoutBuilder(
                                key: const ValueKey('rating'),
                                builder: (context, constraints) => Stack(
                                  children: [
                                    Positioned.fromRect(
                                      rect: postPlaySideRect(
                                          constraints.biggest,
                                          compact: compact),
                                      child: Align(
                                        alignment: Alignment.topLeft,
                                        child: RatingRoundPanel(
                                            onClose: _dismissNext),
                                      ),
                                    ),
                                  ],
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                  ),
                // Attesa del gruppo durante il post-play: sopra di lui, come
                // sopra "Stai guardando" (spec D §15.3, §19: i due momenti
                // non si sovrappongono). Sempre presente: sparita, non è
                // nell'albero. Se il post-play compare o si chiude durante
                // l'attesa, l'attesa passa da uno strato all'altro e torna
                // dopo il suo secondo di ritardo.
                Positioned.fill(
                  key: const ValueKey('player-party-waiting-post-play'),
                  child: ExcludeFocus(
                    child: PartyWaitingOverlay(
                      waiting: groupWaiting && postPlay,
                      onResume: resumeGroup,
                    ),
                  ),
                ),
                // "Voti del party": apre il pannello del voto a lato, quando
                // non è già nel post-play. shortcut: negli ultimi 30 s di un
                // titolo nuovo senza Outro la scheda piccola può coprirla; da
                // spostare se dà fastidio.
                if (rating != null &&
                    view.status == PlayerStatus.ready &&
                    !(postPlay && ratingHere) &&
                    !ratingPanelOpen)
                  Positioned(
                    key: const ValueKey('player-rating-pill'),
                    right: 32,
                    bottom: ratingPillBottom,
                    child: ExcludeFocus(
                      child: RatingRoundPill(
                        phase: rating.phase,
                        onTap: () => _chrome.openPopup(PlayerPopup.rating),
                      ),
                    ),
                  ),
                // Reazioni in volo (spec E §10.4): in basso a destra, sotto
                // la chat; non prendono i clic.
                if (chatActive)
                  const Positioned(
                    key: ValueKey('player-party-reactions'),
                    right: PartyReactionsLayer.right,
                    bottom: PartyReactionsLayer.bottom,
                    child: PartyReactionsLayer(),
                  ),
                // Chat del watch party (spec E §9): in basso a sinistra,
                // sopra post-play e attese, sotto la pillola e il pannello.
                // Non è dentro `ExcludeFocus`: il suo campo prende il focus.
                if (chatActive)
                  Positioned(
                    key: const ValueKey('player-party-chat'),
                    left: compact ? 16 : PartyChatLayer.left,
                    // Nel layout stretto a tutta larghezza; con la tastiera
                    // aperta (lo `Scaffold` ha già alzato il player) sta
                    // appena sopra di lei. shortcut: in orizzontale con la
                    // tastiera lo storico lungo esce in alto (il campo resta
                    // visibile); da limitare se dà fastidio.
                    right: compact ? 16 : null,
                    bottom: compact && keyboard
                        ? 8
                        : PartyChatLayer.bottom,
                    child: PartyChatLayer(
                      open: _chrome.chatOpen,
                      focusNode: _chatFocusNode,
                      onOpen: () => _chrome.openPopup(PlayerPopup.chat),
                      onClose: () => _chrome.closePopup(PlayerPopup.chat),
                    ),
                  ),
                // Barretta delle reazioni (spec E §10.2): segue il suo
                // pulsante nei controlli; sopra chat, "Salta intro" e scheda.
                if (chatActive)
                  Positioned(
                    key: const ValueKey('player-party-reactions-tray'),
                    left: 0,
                    top: 0,
                    child: CompositedTransformFollower(
                      link: _reactionsLink,
                      showWhenUnlinked: false,
                      targetAnchor: Alignment.topRight,
                      followerAnchor: Alignment.bottomRight,
                      offset: const Offset(0, -PartyReactionsTray.gap),
                      child: ExcludeFocus(
                        child: PartyReactionsTray(
                          open: _chrome.popup == PlayerPopup.reactions,
                          onReaction: _sendReaction,
                          onClose: () =>
                              _chrome.closePopup(PlayerPopup.reactions),
                        ),
                      ),
                    ),
                  ),
                // Scheda dei tasti aperta con ?: nella pausa c'è già la sua.
                // Non ci sta: si rimpicciolisce.
                if (_chrome.keysCard &&
                    !_chrome.pauseScreen &&
                    !formFactor.tv &&
                    !touch)
                  Positioned.fill(
                    key: const ValueKey('player-keys-card'),
                    child: ExcludeFocus(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                            16, 96, compact ? 16 : 64, 16),
                        child: Align(
                          alignment: compact
                              ? Alignment.topCenter
                              : Alignment.topRight,
                          child: const FittedBox(
                              fit: BoxFit.scaleDown, child: PlayerKeysCard()),
                        ),
                      ),
                    ),
                  ),
                // Riscontro dei tasti e avvisi del watch party (anche dopo
                // l'uscita dal gruppo: "terminato" e "non sei più nel watch
                // party" devono vedersi). Con un pannello aperto a destra sta
                // al centro dello spazio libero: il pannello è disegnato
                // sopra, e in una finestra stretta la coprirebbe in parte. Si
                // sposta con il pannello (con le animazioni ridotte, di colpo).
                Positioned.fill(
                  key: const ValueKey('player-pill-layer'),
                  child: ExcludeFocus(
                    child: IgnorePointer(
                      child: LayoutBuilder(
                        builder: (context, constraints) => Stack(
                          children: [
                            AnimatedPositioned(
                              top: 96,
                              left: 0,
                              // Nel layout stretto il pannello è in basso.
                              right: sidePanelOpen && !compact
                                  ? PlayerSidePanelHost.widthFor(
                                      constraints.maxWidth,
                                      tv: formFactor.tv)
                                  : 0,
                              duration: motion.isReduced
                                  ? Duration.zero
                                  : sidePanelOpen
                                      ? WfMotion.medium
                                      : WfMotion.fast,
                              curve: sidePanelOpen
                                  ? WfMotion.emphasized
                                  : WfMotion.accelerate,
                              child: Center(
                                child: RepaintBoundary(
                                  child: widget.args.party == null
                                      ? PlayerPill(feedback: _chrome.feedback)
                                      : Consumer(
                                          builder: (context, ref, _) =>
                                              PlayerPill(
                                            feedback: _chrome.feedback,
                                            notice:
                                                ref.watch(partyNoticesProvider),
                                          ),
                                        ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                // Pannello "Audio e sottotitoli": scorre da destra, a tutta
                // altezza sopra i controlli (spec D §14).
                Positioned.fill(
                  key: const ValueKey('player-tracks-panel'),
                  child: focusLayer(
                    _tracksScope,
                    PlayerSidePanelHost(
                      open: tracksPanelOpen,
                      onClose: _chrome.closePanel,
                      panel: TracksPanel(
                        audio: view.audioStreams,
                        subtitles: view.subtitleStreams,
                        audioIndex: view.audioIndex,
                        subtitleIndex: view.subtitleIndex,
                        subtitleDelay: view.subtitleDelay,
                        subtitleScale: settings.subtitleScale,
                        onAudio: (index) =>
                            unawaited(controller.selectAudio(index)),
                        onSubtitle: (index) =>
                            unawaited(controller.selectSubtitle(index)),
                        onDelayStep: (step) =>
                            unawaited(controller.shiftSubtitleDelay(step)),
                        onSubtitleScale: (scale) =>
                            unawaited(controller.setSubtitleScale(scale)),
                        onClose: _chrome.closePanel,
                        item: view.item,
                        rate: view.rate,
                        onRate: _inParty
                            ? null
                            : (rate) => unawaited(controller.setRate(rate)),
                        // Sulla TV si guarda e basta (niente gestione).
                        onSearchSubtitles: !formFactor.tv &&
                                ref.watch(canManageSubtitlesProvider)
                                ? () => unawaited(_searchSubtitles(controller, view))
                                : null,
                      ),
                    ),
                  ),
                ),
                // Pannello "Coda" del watch party (spec H §9.1): come quello
                // delle tracce, a destra sopra i controlli.
                if (party != null)
                  Positioned.fill(
                    key: const ValueKey('player-queue-panel'),
                    // Non è dentro `ExcludeFocus`: il campo di ricerca deve
                    // prendere il focus; il resto lo esclude il pannello. Il
                    // nodo intorno dice al player se il campo ce l'ha.
                    child: Focus(
                      focusNode: _queuePanelFocusNode,
                      includeSemantics: false,
                      child: PlayerSidePanelHost(
                        open: queuePanelOpen,
                        onClose: () => _chrome.closePopup(PlayerPopup.queue),
                        panel: PartyQueuePanel(
                          onClose: () =>
                              _chrome.closePopup(PlayerPopup.queue),
                          // Come ⏮ e ⏭: il `Seek` in sospeso non deve
                          // arrivare dopo il salto di riga.
                          onBeforeJump: () => _authority?.cancelPendingSeek(),
                        ),
                      ),
                    ),
                  ),
                // Pannello del voto del party (decisione 5): lo apre la
                // pillola; come la coda, il campo del commento prende il
                // focus.
                if (party != null)
                  Positioned.fill(
                    key: const ValueKey('player-rating-panel'),
                    child: Focus(
                      focusNode: _ratingSideFocusNode,
                      includeSemantics: false,
                      child: PlayerSidePanelHost(
                        open: ratingPanelOpen,
                        onClose: _closeRatingPanel,
                        panel: RatingRoundPanel(onClose: _closeRatingPanel),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }
}
