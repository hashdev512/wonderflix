import 'dart:collection';
import 'dart:math' as math;

import 'package:logging/logging.dart';

import '../reports/report_models.dart';
import 'account_models.dart';

final _log = Logger('social');

/// Una voce della cassetta delle notifiche (spec G §6.2).
sealed class InboxEntry {
  const InboxEntry({
    required this.id,
    required this.seq,
    required this.createdAt,
    required this.read,
  });

  final String id;

  /// Progressivo per utente: cresce a ogni voce nuova o aggiornata.
  final int seq;

  /// In UTC.
  final DateTime createdAt;

  /// Già letta secondo il plugin.
  final bool read;
}

/// Un amico ci ha invitato in un watch party (spec G §6.5).
final class InviteEntry extends InboxEntry {
  const InviteEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    required this.groupId,
    required this.fromName,
    required this.title,
    this.imageItemId,
  });

  final String groupId;
  final String fromName;
  final String title;

  /// La locandina (la serie, per un episodio); `null` se il plugin non l'ha.
  final String? imageItemId;
}

/// Un annuncio dell'admin (spec G §6.7).
final class AnnouncementEntry extends InboxEntry {
  const AnnouncementEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    required this.text,
  });

  final String text;
}

/// Un film nuovo (spec G §6.6).
class NewTitleMovie {
  const NewTitleMovie({required this.itemId, required this.name, this.year});

  factory NewTitleMovie.fromJson(Map<String, dynamic> json) => NewTitleMovie(
        itemId: json['ItemId'] as String,
        name: json['Name'] as String,
        year: (json['Year'] as num?)?.toInt(),
      );

  final String itemId;
  final String name;
  final int? year;
}

/// Un episodio nuovo: stagione e numero, se Jellyfin li conosce.
class NewTitleEpisode {
  const NewTitleEpisode({this.season, this.episode});

  factory NewTitleEpisode.fromJson(Map<String, dynamic> json) =>
      NewTitleEpisode(
        season: (json['Season'] as num?)?.toInt(),
        episode: (json['Episode'] as num?)?.toInt(),
      );

  final int? season;
  final int? episode;
}

/// Una serie seguita con i suoi episodi nuovi; la riga apre la serie.
class NewTitleSeries {
  const NewTitleSeries({
    required this.seriesId,
    required this.name,
    required this.episodes,
  });

  factory NewTitleSeries.fromJson(Map<String, dynamic> json) => NewTitleSeries(
        seriesId: json['SeriesId'] as String,
        name: json['Name'] as String,
        episodes: [
          for (final raw in json['Episodes'] as List? ?? const [])
            NewTitleEpisode.fromJson(raw as Map<String, dynamic>),
        ],
      );

  final String seriesId;
  final String name;
  final List<NewTitleEpisode> episodes;
}

/// Gli episodi come intervalli per stagione (spec G §7.6): `S3:E1–E10`,
/// `S3:E1–E4, E6`, più stagioni unite da ` · ` (`S2:E10 · S3:E1–E3`).
/// `null` se manca anche un solo numero (chi mostra la riga scrive allora
/// "N episodi nuovi") o se non ci sono episodi.
String? formatEpisodeRanges(List<NewTitleEpisode> episodes) {
  if (episodes.isEmpty ||
      episodes.any((e) => e.season == null || e.episode == null)) {
    return null;
  }
  final bySeason = SplayTreeMap<int, SplayTreeSet<int>>();
  for (final episode in episodes) {
    (bySeason[episode.season!] ??= SplayTreeSet<int>()).add(episode.episode!);
  }
  return [
    for (final MapEntry(key: season, value: numbers) in bySeason.entries)
      'S$season:${_episodeRuns(numbers.toList())}',
  ].join(' · ');
}

/// Numeri ordinati e senza doppioni come `E1–E4, E6`.
String _episodeRuns(List<int> numbers) {
  final runs = <String>[];
  var start = numbers.first;
  var previous = start;
  for (final number in numbers.skip(1)) {
    if (number == previous + 1) {
      previous = number;
      continue;
    }
    runs.add(_episodeRun(start, previous));
    start = previous = number;
  }
  runs.add(_episodeRun(start, previous));
  return runs.join(', ');
}

String _episodeRun(int first, int last) =>
    first == last ? 'E$first' : 'E$first–E$last';

/// Il riepilogo di un'ondata di nuovi titoli (spec G §6.6): film che
/// l'utente può vedere ed episodi delle serie che segue.
final class NewTitlesEntry extends InboxEntry {
  const NewTitlesEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    this.movies = const [],
    this.series = const [],
    this.more = 0,
  });

  final List<NewTitleMovie> movies;
  final List<NewTitleSeries> series;

  /// Film e serie oltre il tetto delle righe del plugin.
  final int more;

  /// Episodi in tutto.
  int get episodeCount =>
      series.fold(0, (count, s) => count + s.episodes.length);
}

/// Un titolo chiesto è arrivato (spec I §9.6), a chi l'aveva chiesto.
final class RequestAvailableEntry extends InboxEntry {
  const RequestAvailableEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    required this.title,
    this.seasons = const [],
    this.itemId,
    this.requestId,
  });

  /// "Dune (2021)", dal webhook di Seerr.
  final String title;

  /// Le stagioni chieste, per le serie.
  final List<int> seasons;

  /// L'elemento della libreria, se Seerr lo conosce.
  final String? itemId;

  /// La richiesta in Seerr: il plugin ne tiene una voce per tipo.
  final int? requestId;
}

/// Una richiesta da approvare (spec I §9.6), a chi può approvare.
final class RequestPendingEntry extends InboxEntry {
  const RequestPendingEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    required this.title,
    required this.requesterName,
    this.seasons = const [],
    this.requestId,
  });

  final String title;
  final String requesterName;
  final List<int> seasons;

  /// La richiesta in Seerr: il plugin ne tiene una voce per tipo.
  final int? requestId;
}

/// Il promemoria di collegare un contatto per il recupero (spec L §7.7): ce
/// n'è al più uno, per chi non ha un contatto raggiungibile.
final class ContactReminderEntry extends InboxEntry {
  const ContactReminderEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    this.channels = const [],
  });

  /// I canali configurati sul server quando è stato scritto.
  final List<AccountChannel> channels;
}

/// Un amico consiglia un film o una serie (spec N §7.5).
final class RecommendationEntry extends InboxEntry {
  const RecommendationEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    required this.itemId,
    required this.fromName,
    required this.title,
    this.text,
  });

  /// Il film o la serie: anche la locandina.
  final String itemId;
  final String fromName;

  /// "Dune (2021)".
  final String title;

  /// Il messaggio; `null` senza.
  final String? text;
}

/// Un amico ci invita nella sua sala del match (spec P §6.5).
final class MatchInviteEntry extends InboxEntry {
  const MatchInviteEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    required this.roomId,
    required this.fromName,
  });

  final String roomId;
  final String fromName;
}

/// Una segnalazione aperta, per gli admin (spec R §6.3). Nome, titolo e testo
/// sono dell'utente o della libreria: sempre testo semplice.
final class ReportPendingEntry extends InboxEntry {
  const ReportPendingEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    required this.reportId,
    this.reportType,
    required this.fromName,
    required this.itemId,
    this.itemType,
    this.titleId,
    required this.title,
    this.seasonNumber,
    this.episodeNumber,
    this.text,
  });

  final String reportId;

  /// `null` se il tipo è di un plugin più nuovo.
  final ReportType? reportType;
  final String fromName;

  /// Il film, la serie, la stagione o l'episodio segnalato.
  final String itemId;

  /// `null` se il titolo non c'è più.
  final ReportItemType? itemType;

  /// La serie (o il film) di cui mostrare la locandina e da aprire; `null`
  /// se il titolo non c'è più.
  final String? titleId;
  final String title;
  final int? seasonNumber;
  final int? episodeNumber;

  /// La nota di chi ha segnalato; `null` senza.
  final String? text;
}

/// L'esito di una segnalazione, a chi l'ha fatta (spec R §6.3).
final class ReportResolvedEntry extends InboxEntry {
  const ReportResolvedEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    required this.reportId,
    this.reportType,
    required this.outcome,
    required this.itemId,
    this.itemType,
    this.titleId,
    required this.title,
    this.seasonNumber,
    this.episodeNumber,
    this.text,
  });

  final String reportId;
  final ReportType? reportType;
  final ReportOutcome outcome;
  final String itemId;
  final ReportItemType? itemType;
  final String? titleId;
  final String title;
  final int? seasonNumber;
  final int? episodeNumber;

  /// La nota dell'admin; `null` senza.
  final String? text;
}

/// Le voci di spec V: portano `AlertKey` se il plugin lo scrive (gli avvisi
/// admin che restano finché il problema c'è).
sealed class AlertedEntry extends InboxEntry {
  const AlertedEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    this.alertKey,
  });

  final String? alertKey;
}

/// Una richiesta accettata (spec V), a chi l'aveva chiesta.
final class RequestApprovedEntry extends AlertedEntry {
  const RequestApprovedEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    super.alertKey,
    required this.title,
    this.seasons = const [],
    this.itemId,
    this.requestId,
  });

  final String title;
  final List<int> seasons;
  final String? itemId;

  /// La richiesta in Seerr: il plugin ne tiene una voce per tipo.
  final int? requestId;
}

/// Una richiesta rifiutata (spec V), a chi l'aveva chiesta.
final class RequestDeclinedEntry extends AlertedEntry {
  const RequestDeclinedEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    super.alertKey,
    required this.title,
    this.seasons = const [],
    this.itemId,
    this.requestId,
  });

  final String title;
  final List<int> seasons;
  final String? itemId;

  /// La richiesta in Seerr: il plugin ne tiene una voce per tipo.
  final int? requestId;
}

/// Un download che chiede l'intervento dell'admin; [reason] è il motivo
/// del plugin (`GrabRefused`, ...), anche uno che l'app non conosce.
final class DownloadNeedsYouEntry extends AlertedEntry {
  const DownloadNeedsYouEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    super.alertKey,
    required this.title,
    this.reason,
  });

  final String title;
  final String? reason;
}

/// Un download fermo, tolto dalla coda.
final class DownloadStalledEntry extends AlertedEntry {
  const DownloadStalledEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    super.alertKey,
    required this.title,
  });

  final String title;
}

/// "Alleggerisci" bloccato: l'import va fatto a mano.
final class LightenBlockedEntry extends AlertedEntry {
  const LightenBlockedEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    super.alertKey,
    required this.title,
  });

  final String title;
}

/// Una pulizia dello spazio non riuscita.
final class SpaceOperationFailedEntry extends AlertedEntry {
  const SpaceOperationFailedEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    super.alertKey,
  });
}

/// Il disco è quasi pieno: [percent] della quota usata.
final class DiskAlmostFullEntry extends AlertedEntry {
  const DiskAlmostFullEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    super.alertKey,
    this.percent,
  });

  final int? percent;
}

/// Un utente ha avviato il recupero della password.
final class RecoveryStartedEntry extends AlertedEntry {
  const RecoveryStartedEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    super.alertKey,
    this.userName,
  });

  final String? userName;
}

/// Troppi tentativi di recupero: per un utente o per tutti ([everyone]).
final class RecoveryBlockedEntry extends AlertedEntry {
  const RecoveryBlockedEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    super.alertKey,
    this.userName,
    this.everyone = false,
  });

  final String? userName;
  final bool everyone;
}

/// Un nuovo account è stato creato tramite invito, agli admin.
final class InviteUsedEntry extends AlertedEntry {
  const InviteUsedEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    super.alertKey,
    required this.userName,
    this.inviteLabel,
  });

  final String userName;
  final String? inviteLabel;
}

/// Un account temporaneo sta per scadere, agli admin.
final class AccountExpiringEntry extends AlertedEntry {
  const AccountExpiringEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    super.alertKey,
    required this.userName,
  });

  final String userName;
}

/// Un account temporaneo è scaduto ed è stato disattivato, agli admin.
final class AccountExpiredEntry extends AlertedEntry {
  const AccountExpiredEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    super.alertKey,
    required this.userName,
  });

  final String userName;
}

/// Jellyfin chiede un riavvio.
final class RestartPendingEntry extends AlertedEntry {
  const RestartPendingEntry({
    required super.id,
    required super.seq,
    required super.createdAt,
    required super.read,
    super.alertKey,
  });
}

/// Una voce di `GET Inbox`; `null` se il tipo non lo conosciamo (es. le
/// voci di una versione più nuova del plugin).
InboxEntry? inboxEntryFromJson(Map<String, dynamic> json) {
  final id = json['Id'] as String;
  final seq = (json['Seq'] as num).toInt();
  final createdAt = DateTime.parse(json['CreatedAt'] as String).toUtc();
  final read = json['Read'] as bool? ?? false;
  return switch (json['Type']) {
    'Invite' => InviteEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        groupId: json['GroupId'] as String,
        fromName: json['FromName'] as String,
        title: json['Title'] as String,
        imageItemId: json['ImageItemId'] as String?,
      ),
    'Announcement' => AnnouncementEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        text: json['Text'] as String,
      ),
    'NewTitles' => NewTitlesEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        movies: [
          for (final raw in json['Movies'] as List? ?? const [])
            NewTitleMovie.fromJson(raw as Map<String, dynamic>),
        ],
        series: [
          for (final raw in json['Series'] as List? ?? const [])
            NewTitleSeries.fromJson(raw as Map<String, dynamic>),
        ],
        more: (json['More'] as num?)?.toInt() ?? 0,
      ),
    'RequestAvailable' => RequestAvailableEntry(
        id: id,
        requestId: (json['RequestId'] as num?)?.toInt(),
        seq: seq,
        createdAt: createdAt,
        read: read,
        title: json['Title'] as String? ?? '',
        seasons: _seasons(json['Seasons']),
        itemId: json['ItemId'] as String?,
      ),
    'RequestPending' => RequestPendingEntry(
        id: id,
        requestId: (json['RequestId'] as num?)?.toInt(),
        seq: seq,
        createdAt: createdAt,
        read: read,
        title: json['Title'] as String? ?? '',
        requesterName: json['RequesterName'] as String? ?? '',
        seasons: _seasons(json['Seasons']),
      ),
    'ContactReminder' => ContactReminderEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        channels: [
          for (final raw in json['Channels'] as List? ?? const [])
            ?AccountChannel.fromWire(raw),
        ],
      ),
    'Recommendation' => RecommendationEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        itemId: json['ItemId'] as String,
        fromName: json['FromName'] as String? ?? '',
        title: json['Title'] as String? ?? '',
        text: switch (json['Text']) {
          final String text when text.isNotEmpty => text,
          _ => null,
        },
      ),
    'MatchInvite' => MatchInviteEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        roomId: json['RoomId'] as String,
        fromName: json['FromName'] as String? ?? '',
      ),
    'ReportPending' => switch ((json['ReportId'], json['ItemId'])) {
        (final String reportId, final String itemId) => ReportPendingEntry(
            id: id,
            seq: seq,
            createdAt: createdAt,
            read: read,
            reportId: reportId,
            reportType: ReportType.fromWire(json['ReportType']),
            fromName: json['FromName'] as String? ?? '',
            itemId: itemId,
            itemType: ReportItemType.fromWire(json['ItemType']),
            titleId: _nonEmpty(json['ImageItemId']),
            title: json['Title'] as String? ?? '',
            seasonNumber: (json['SeasonNumber'] as num?)?.toInt(),
            episodeNumber: (json['EpisodeNumber'] as num?)?.toInt(),
            text: _nonEmpty(json['Text']),
          ),
        _ => null,
      },
    'ReportResolved' => switch ((
        json['ReportId'],
        json['ItemId'],
        ReportOutcome.fromWire(json['Outcome'])
      )) {
        (final String reportId, final String itemId, final ReportOutcome outcome) =>
          ReportResolvedEntry(
            id: id,
            seq: seq,
            createdAt: createdAt,
            read: read,
            reportId: reportId,
            reportType: ReportType.fromWire(json['ReportType']),
            outcome: outcome,
            itemId: itemId,
            itemType: ReportItemType.fromWire(json['ItemType']),
            titleId: _nonEmpty(json['ImageItemId']),
            title: json['Title'] as String? ?? '',
            seasonNumber: (json['SeasonNumber'] as num?)?.toInt(),
            episodeNumber: (json['EpisodeNumber'] as num?)?.toInt(),
            text: _nonEmpty(json['Text']),
          ),
        _ => null,
      },
    'RequestApproved' => RequestApprovedEntry(
        id: id,
        requestId: (json['RequestId'] as num?)?.toInt(),
        seq: seq,
        createdAt: createdAt,
        read: read,
        alertKey: json['AlertKey'] as String?,
        title: json['Title'] as String? ?? '',
        seasons: _seasons(json['Seasons']),
        itemId: json['ItemId'] as String?,
      ),
    'RequestDeclined' => RequestDeclinedEntry(
        id: id,
        requestId: (json['RequestId'] as num?)?.toInt(),
        seq: seq,
        createdAt: createdAt,
        read: read,
        alertKey: json['AlertKey'] as String?,
        title: json['Title'] as String? ?? '',
        seasons: _seasons(json['Seasons']),
        itemId: json['ItemId'] as String?,
      ),
    'DownloadNeedsYou' => DownloadNeedsYouEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        alertKey: json['AlertKey'] as String?,
        title: json['Title'] as String? ?? '',
        reason: json['Reason'] as String?,
      ),
    'DownloadStalled' => DownloadStalledEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        alertKey: json['AlertKey'] as String?,
        title: json['Title'] as String? ?? '',
      ),
    'LightenBlocked' => LightenBlockedEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        alertKey: json['AlertKey'] as String?,
        title: json['Title'] as String? ?? '',
      ),
    'SpaceOperationFailed' => SpaceOperationFailedEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        alertKey: json['AlertKey'] as String?,
      ),
    'DiskAlmostFull' => DiskAlmostFullEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        alertKey: json['AlertKey'] as String?,
        percent: (json['Percent'] as num?)?.toInt(),
      ),
    'RecoveryStarted' => RecoveryStartedEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        alertKey: json['AlertKey'] as String?,
        userName: json['UserName'] as String?,
      ),
    'RecoveryBlocked' => RecoveryBlockedEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        alertKey: json['AlertKey'] as String?,
        userName: json['UserName'] as String?,
        everyone: json['Scope'] == 'Everyone',
      ),
    'InviteUsed' => InviteUsedEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        alertKey: json['AlertKey'] as String?,
        userName: json['UserName'] as String? ?? '',
        inviteLabel: _nonEmpty(json['Title']),
      ),
    'AccountExpiring' => AccountExpiringEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        alertKey: json['AlertKey'] as String?,
        userName: json['UserName'] as String? ?? '',
      ),
    'AccountExpired' => AccountExpiredEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        alertKey: json['AlertKey'] as String?,
        userName: json['UserName'] as String? ?? '',
      ),
    'RestartPending' => RestartPendingEntry(
        id: id,
        seq: seq,
        createdAt: createdAt,
        read: read,
        alertKey: json['AlertKey'] as String?,
      ),
    _ => null,
  };
}

/// Un testo non vuoto; assente o vuoto, `null`.
String? _nonEmpty(Object? value) =>
    value is String && value.isNotEmpty ? value : null;

/// Le stagioni di una voce delle richieste; assenti, nessuna.
List<int> _seasons(Object? raw) =>
    [for (final season in raw as List? ?? const []) (season as num).toInt()];

/// Risposta di `GET Inbox`: le voci dalla più recente e quante non lette.
class InboxSnapshot {
  const InboxSnapshot({this.entries = const [], this.unread = 0});

  factory InboxSnapshot.fromJson(Map<String, dynamic> json) {
    final entries = <InboxEntry>[];
    for (final raw in json['Entries'] as List? ?? const []) {
      try {
        final entry = inboxEntryFromJson(raw as Map<String, dynamic>);
        if (entry != null) entries.add(entry);
      } on Object catch (error) {
        // Una voce malformata non deve rompere tutta la cassetta: si salta.
        // Nel log solo il tipo dell'errore, mai il contenuto.
        _log.info('voce della cassetta non valida: ${error.runtimeType}');
      }
    }
    return InboxSnapshot(
      entries: entries,
      // Non si usa l'`Unread` del server: conta anche le voci di tipi che
      // l'app non conosce (es. un plugin più nuovo), che qui non ci sono e
      // che `markRead(maxSeq)` non può coprire perché vede solo le voci
      // lette: il pallino resterebbe acceso per sempre. Si contano solo le
      // voci che l'utente può vedere e quindi segnare lette.
      unread: entries.where((e) => !e.read).length,
    );
  }

  static const empty = InboxSnapshot();

  final List<InboxEntry> entries;
  final int unread;

  /// Il Seq più alto (0 se vuota): fin lì si segna letto.
  int get maxSeq => entries.fold(0, (max, e) => math.max(max, e.seq));

  /// Tutto letto. Le voci restano come sono: chi apre il pannello decide
  /// quali hanno il pallino.
  InboxSnapshot markedRead() => InboxSnapshot(entries: entries, unread: 0);

  /// Senza la voce [id]; se era non letta il conto scende.
  InboxSnapshot without(String id) {
    final removed = entries.where((e) => e.id == id).toList();
    if (removed.isEmpty) return this;
    return InboxSnapshot(
      entries: [
        for (final e in entries)
          if (e.id != id) e,
      ],
      unread: math.max(0, unread - removed.where((e) => !e.read).length),
    );
  }
}
