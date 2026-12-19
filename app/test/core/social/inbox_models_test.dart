import 'package:flutter_test/flutter_test.dart';
import 'package:wonderflix/core/reports/report_models.dart';
import 'package:wonderflix/core/social/account_models.dart';
import 'package:wonderflix/core/social/inbox_models.dart';

import '../../support/social_fakes.dart';

void main() {
  test('voci della cassetta: invito, annuncio; i tipi sconosciuti si saltano',
      () {
    final snapshot = InboxSnapshot.fromJson({
      'Entries': [
        {
          'Id': 'i1',
          'Seq': 3,
          'Type': 'Invite',
          'CreatedAt': '2026-10-03T20:00:00.1234567+00:00',
          'Read': false,
          'GroupId': 'g1',
          'FromName': 'Luigi',
          'Title': 'Dune',
          'ImageItemId': 'm1',
        },
        {
          'Id': 'n1',
          'Seq': 2,
          'Type': 'Reminder',
          'CreatedAt': '2026-10-03T19:00:00+00:00',
          'Read': false,
        },
        {
          'Id': 'a1',
          'Seq': 1,
          'Type': 'Announcement',
          'CreatedAt': '2026-10-03T18:00:00+02:00',
          'Read': true,
          'Text': 'Stasera manutenzione',
        },
      ],
      'Unread': 2,
    });

    expect(snapshot.entries, hasLength(2));
    // Il `Unread: 2` del server conta anche la voce di tipo sconosciuto, che
    // l'app non mostra e non può segnare letta: vale solo l'invito.
    expect(snapshot.unread, 1);
    expect(snapshot.maxSeq, 3);
    final invite = snapshot.entries.first as InviteEntry;
    expect(invite.id, 'i1');
    expect(invite.seq, 3);
    expect(invite.read, isFalse);
    expect(invite.groupId, 'g1');
    expect(invite.fromName, 'Luigi');
    expect(invite.title, 'Dune');
    expect(invite.imageItemId, 'm1');
    expect(invite.createdAt, DateTime.utc(2026, 10, 3, 20, 0, 0, 123, 456));
    final announcement = snapshot.entries.last as AnnouncementEntry;
    expect(announcement.text, 'Stasera manutenzione');
    expect(announcement.read, isTrue);
    expect(announcement.createdAt, DateTime.utc(2026, 10, 3, 16));
  });

  test('una voce malformata si salta, le altre restano', () {
    final snapshot = InboxSnapshot.fromJson({
      'Entries': [
        {
          'Id': 'i1',
          'Seq': 3,
          'Type': 'Invite',
          'CreatedAt': '2026-10-03T20:00:00+00:00',
          'GroupId': 'g1',
          'FromName': 'Luigi',
        },
        {
          'Id': 'a0',
          'Seq': 2,
          'Type': 'Announcement',
          'CreatedAt': 'non una data',
          'Text': 'Stasera manutenzione',
        },
        {
          'Id': 'a2',
          'Seq': 4,
          'Type': 'Announcement',
          'CreatedAt': '2026-10-03T18:00:00+00:00',
          'Text': 7,
        },
        {
          'Id': 'a1',
          'Seq': 1,
          'Type': 'Announcement',
          'CreatedAt': '2026-10-03T18:00:00+00:00',
          'Text': 'Stasera manutenzione',
        },
      ],
      'Unread': 4,
    });

    expect(snapshot.entries.map((e) => e.id), ['a1']);
    expect(snapshot.unread, 1);
    expect(snapshot.maxSeq, 1);
  });

  test('cassetta vuota; invito senza locandina', () {
    expect(InboxSnapshot.fromJson(const {}).entries, isEmpty);
    expect(InboxSnapshot.fromJson(const {}).unread, 0);
    expect(InboxSnapshot.empty.maxSeq, 0);
    final snapshot = InboxSnapshot.fromJson({
      'Entries': [
        {
          'Id': 'i1',
          'Seq': 1,
          'Type': 'Invite',
          'CreatedAt': '2026-10-03T20:00:00+00:00',
          'GroupId': 'g1',
          'FromName': 'Luigi',
          'Title': 'Dune',
        },
      ],
      'Unread': 1,
    });
    final invite = snapshot.entries.single as InviteEntry;
    expect(invite.imageItemId, isNull);
    expect(invite.read, isFalse);
  });

  test('tutto letto; senza una voce', () {
    final snapshot = InboxSnapshot(entries: [
      testInvite(id: 'i1', seq: 2),
      testAnnouncement(id: 'a1', seq: 1, read: true),
    ], unread: 1);

    expect(snapshot.markedRead().unread, 0);
    expect(snapshot.markedRead().entries, hasLength(2));
    final without = snapshot.without('i1');
    expect(without.entries.map((e) => e.id), ['a1']);
    expect(without.unread, 0);
    expect(snapshot.without('a1').unread, 1);
    expect(identical(snapshot.without('x'), snapshot), isTrue);
  });

  test('film, serie ed episodi nuovi dal JSON', () {
    final movie = NewTitleMovie.fromJson(
        const {'ItemId': 'm1', 'Name': 'Dune', 'Year': 2024});
    expect((movie.itemId, movie.name, movie.year), ('m1', 'Dune', 2024));
    expect(NewTitleMovie.fromJson(const {'ItemId': 'm2', 'Name': 'X'}).year,
        isNull);
    final series = NewTitleSeries.fromJson(const {
      'SeriesId': 's1',
      'Name': 'The Bear',
      'Episodes': [
        {'Season': 3, 'Episode': 1},
        <String, dynamic>{},
      ],
    });
    expect(series.seriesId, 's1');
    expect(series.name, 'The Bear');
    expect(series.episodes.first.season, 3);
    expect(series.episodes.first.episode, 1);
    expect(series.episodes.last.season, isNull);
    expect(
        NewTitleSeries.fromJson(const {'SeriesId': 's2', 'Name': 'Y'})
            .episodes,
        isEmpty);
  });

  test('episodi in intervalli', () {
    List<NewTitleEpisode> episodes(List<(int, int)> list) => [
          for (final (season, episode) in list)
            NewTitleEpisode(season: season, episode: episode),
        ];
    expect(
        formatEpisodeRanges(episodes([for (var e = 1; e <= 10; e++) (3, e)])),
        'S3:E1–E10');
    expect(
        formatEpisodeRanges(
            episodes([(3, 6), (3, 1), (3, 2), (3, 3), (3, 4)])),
        'S3:E1–E4, E6');
    expect(formatEpisodeRanges(episodes([(3, 1), (2, 10), (3, 3), (3, 2)])),
        'S2:E10 · S3:E1–E3');
    expect(formatEpisodeRanges(episodes([(1, 5)])), 'S1:E5');
    expect(formatEpisodeRanges(episodes([(1, 5), (1, 5)])), 'S1:E5',
        reason: 'doppioni');
    expect(
        formatEpisodeRanges(const [
          NewTitleEpisode(season: 1, episode: 1),
          NewTitleEpisode(season: 1),
        ]),
        isNull,
        reason: 'basta un numero mancante');
    expect(formatEpisodeRanges(const []), isNull);
  });

  test('voce delle novità', () {
    final snapshot = InboxSnapshot.fromJson({
      'Entries': [
        {
          'Id': 'n1',
          'Seq': 2,
          'Type': 'NewTitles',
          'CreatedAt': '2026-10-04T20:00:00+00:00',
          'Read': false,
          'Movies': [
            {'ItemId': 'm1', 'Name': 'Dune', 'Year': 2024},
          ],
          'Series': [
            {
              'SeriesId': 's1',
              'Name': 'The Bear',
              'Episodes': [
                {'Season': 3, 'Episode': 1},
                {'Season': 3, 'Episode': 2},
              ],
            },
          ],
          'More': 4,
        },
        {
          'Id': 'n2',
          'Seq': 1,
          'Type': 'NewTitles',
          'CreatedAt': '2026-10-03T20:00:00+00:00',
          'Read': true,
        },
      ],
    });

    final first = snapshot.entries.first as NewTitlesEntry;
    expect(first.movies.single.name, 'Dune');
    expect(first.series.single.episodes, hasLength(2));
    expect(first.episodeCount, 2);
    expect(first.more, 4);
    final second = snapshot.entries.last as NewTitlesEntry;
    expect(second.movies, isEmpty);
    expect(second.series, isEmpty);
    expect(second.more, 0);
    expect(snapshot.unread, 1);
  });

  test('una voce delle novità malformata si salta, la valida resta', () {
    final snapshot = InboxSnapshot.fromJson({
      'Entries': [
        {
          'Id': 'n1',
          'Seq': 3,
          'Type': 'NewTitles',
          'CreatedAt': '2026-10-04T20:00:00+00:00',
          'Movies': [
            {'ItemId': 'm1', 'Name': 'Dune'},
          ],
        },
        {
          'Id': 'n2',
          'Seq': 2,
          'Type': 'NewTitles',
          'CreatedAt': '2026-10-04T19:00:00+00:00',
          'Movies': [
            {'ItemId': 'm2'},
          ],
        },
        {
          'Id': 'n3',
          'Seq': 1,
          'Type': 'NewTitles',
          'CreatedAt': '2026-10-04T18:00:00+00:00',
          'Movies': 'non una lista',
        },
      ],
    });

    expect(snapshot.entries.map((e) => e.id), ['n1']);
    expect((snapshot.entries.single as NewTitlesEntry).movies.single.name,
        'Dune');
  });

  test('voci delle richieste', () {
    final available = inboxEntryFromJson({
      'Id': 'r1',
      'Seq': 3,
      'Type': 'RequestAvailable',
      'CreatedAt': '2026-10-05T12:00:00+00:00',
      'Read': false,
      'RequestId': 53,
      'MediaType': 'tv',
      'TmdbId': 250203,
      'Title': 'Brothers (2026)',
      'Seasons': [1, 2],
      'ItemId': '6d1c8ea33a794f76fdbe92a216959073',
    }) as RequestAvailableEntry;
    expect(available.title, 'Brothers (2026)');
    expect(available.seasons, [1, 2]);
    expect(available.itemId, '6d1c8ea33a794f76fdbe92a216959073');

    final pending = inboxEntryFromJson({
      'Id': 'r2',
      'Seq': 4,
      'Type': 'RequestPending',
      'CreatedAt': '2026-10-05T12:00:00+00:00',
      'Read': true,
      'RequestId': 54,
      'MediaType': 'movie',
      'TmdbId': 438631,
      'Title': 'Dune (2021)',
      'RequesterName': 'Garg',
    }) as RequestPendingEntry;
    expect(pending.title, 'Dune (2021)');
    expect(pending.requesterName, 'Garg');
    expect(pending.seasons, isEmpty);
    expect(pending.read, isTrue);
  });

  test('una voce delle richieste con le stagioni malformate si salta', () {
    final snapshot = InboxSnapshot.fromJson({
      'Entries': [
        {
          'Id': 'r1',
          'Seq': 3,
          'Type': 'RequestPending',
          'CreatedAt': '2026-10-05T12:00:00+00:00',
          'Title': 'Dune (2021)',
          'RequesterName': 'Garg',
          'Seasons': ['x'],
        },
        {
          'Id': 'r2',
          'Seq': 2,
          'Type': 'RequestAvailable',
          'CreatedAt': '2026-10-05T11:00:00+00:00',
          'Title': 'Brothers (2026)',
          'Seasons': [1, 2],
        },
        {
          'Id': 'r3',
          'Seq': 1,
          'Type': 'RequestAvailable',
          'CreatedAt': '2026-10-05T10:00:00+00:00',
          'Title': 'Dune (2021)',
          'Seasons': 'non una lista',
        },
      ],
    });

    // Le voci malformate non rompono la cassetta, e non contano come non lette.
    expect(snapshot.entries.map((e) => e.id), ['r2']);
    expect(snapshot.unread, 1);
  });

  test('promemoria dei contatti: i canali, quelli sconosciuti saltati', () {
    final entry = inboxEntryFromJson({
      'Id': 'c1',
      'Seq': 7,
      'Type': 'ContactReminder',
      'CreatedAt': '2026-10-09T08:00:00+00:00',
      'Read': false,
      'Channels': ['Discord', 'Email', 'Telegram'],
    }) as ContactReminderEntry;
    expect(entry.channels, [AccountChannel.discord, AccountChannel.email]);
    expect(entry.seq, 7);
    expect(entry.read, isFalse);
  });

  test('promemoria dei contatti senza canali', () {
    final entry = inboxEntryFromJson({
      'Id': 'c1',
      'Seq': 1,
      'Type': 'ContactReminder',
      'CreatedAt': '2026-10-09T08:00:00+00:00',
    }) as ContactReminderEntry;
    expect(entry.channels, isEmpty);
  });

  test('voce Recommendation, con e senza messaggio', () {
    final entry = inboxEntryFromJson({
      'Id': 'r1',
      'Seq': 4,
      'Type': 'Recommendation',
      'CreatedAt': '2026-10-12T20:00:00Z',
      'Read': false,
      'ItemId': 'm1',
      'FromUserId': 'u2',
      'FromName': 'Luigi',
      'Title': 'Dune (2021)',
      'Text': 'da vedere',
    })! as RecommendationEntry;
    expect(entry.itemId, 'm1');
    expect(entry.fromName, 'Luigi');
    expect(entry.title, 'Dune (2021)');
    expect(entry.text, 'da vedere');

    final bare = inboxEntryFromJson({
      'Id': 'r2',
      'Seq': 5,
      'Type': 'Recommendation',
      'CreatedAt': '2026-10-12T20:00:00Z',
      'ItemId': 'm1',
      'FromName': 'Luigi',
      'Title': 'Dune',
    })! as RecommendationEntry;
    expect(bare.text, isNull);
  });

  test('voce di invito al match', () {
    final entry = inboxEntryFromJson({
      'Id': 'mi1',
      'Seq': 3,
      'CreatedAt': '2026-10-14T20:00:00Z',
      'Read': false,
      'Type': 'MatchInvite',
      'RoomId': 'r2',
      'FromName': 'Luigi',
    });
    expect(entry, isA<MatchInviteEntry>());
    expect((entry! as MatchInviteEntry).roomId, 'r2');
    expect((entry as MatchInviteEntry).fromName, 'Luigi');
  });

  Map<String, dynamic> reportJson(String type, [Map<String, dynamic>? extra]) =>
      {
        'Id': 'e1',
        'Seq': 7,
        'Type': type,
        'CreatedAt': '2026-10-21T20:00:00Z',
        'Read': false,
        'ReportId': 'rep1',
        'ReportType': 'Subtitles',
        'ItemId': 'ep1',
        'ItemType': 'Episode',
        'SeasonNumber': 2,
        'EpisodeNumber': 3,
        'Title': 'Dark',
        'ImageItemId': 's1',
        ...?extra,
      };

  test('ReportPending con tutti i campi', () {
    final entry = inboxEntryFromJson(reportJson('ReportPending',
        {'FromName': 'Luigi', 'Text': 'manca audio'}))! as ReportPendingEntry;
    expect(entry.reportId, 'rep1');
    expect(entry.reportType, ReportType.subtitles);
    expect(entry.fromName, 'Luigi');
    expect(entry.itemId, 'ep1');
    expect(entry.itemType, ReportItemType.episode);
    expect(entry.titleId, 's1');
    expect(entry.title, 'Dark');
    expect(entry.seasonNumber, 2);
    expect(entry.episodeNumber, 3);
    expect(entry.text, 'manca audio');
  });

  test('ReportResolved Fixed con la nota', () {
    final entry = inboxEntryFromJson(
            reportJson('ReportResolved', {'Outcome': 'Fixed', 'Text': 'fatto'}))!
        as ReportResolvedEntry;
    expect(entry.outcome, ReportOutcome.fixed);
    expect(entry.text, 'fatto');
    expect(entry.reportType, ReportType.subtitles);
  });

  test('titolo sparito: niente ImageItemId e ItemType', () {
    final entry = inboxEntryFromJson(reportJson('ReportResolved', {
      'Outcome': 'CannotFix',
      'ItemType': '',
      'ImageItemId': null,
      'Title': '',
    }))! as ReportResolvedEntry;
    expect(entry.outcome, ReportOutcome.cannotFix);
    expect(entry.itemType, isNull);
    expect(entry.titleId, isNull);
    expect(entry.title, '');
    expect(entry.text, isNull);
  });

  test('senza ReportId o con Outcome sconosciuto si salta', () {
    expect(
        inboxEntryFromJson(
            reportJson('ReportPending', {'FromName': 'L', 'ReportId': null})),
        isNull);
    expect(
        inboxEntryFromJson(reportJson('ReportResolved', {'Outcome': 'Boh'})),
        isNull);
    expect(
        inboxEntryFromJson(
            reportJson('ReportPending', {'FromName': 'L', 'ItemId': null})),
        isNull);
  });

  group('voci di spec V', () {
    Map<String, dynamic> alert(String type, [Map<String, dynamic>? extra]) => {
          'Id': 'x1',
          'Seq': 5,
          'Type': type,
          'CreatedAt': '2026-10-31T10:00:00+00:00',
          'Read': false,
          ...?extra,
        };

    test('ogni tipo nuovo dà la sua classe e porta AlertKey', () {
      final entries = {
        'RequestApproved': alert('RequestApproved', {'Title': 'Dune'}),
        'RequestDeclined': alert('RequestDeclined', {'Title': 'Dune'}),
        'DownloadNeedsYou': alert('DownloadNeedsYou',
            {'Title': 'Severance S02', 'Reason': 'GrabRefused'}),
        'DownloadStalled': alert('DownloadStalled', {'Title': 'Dune'}),
        'LightenBlocked': alert('LightenBlocked', {'Title': 'Dune'}),
        'SpaceOperationFailed': alert('SpaceOperationFailed'),
        'DiskAlmostFull': alert('DiskAlmostFull', {'Percent': 93}),
        'RecoveryStarted': alert('RecoveryStarted', {'UserName': 'Luigi'}),
        'RecoveryBlocked': alert('RecoveryBlocked', {'Scope': 'Everyone'}),
        'RestartPending': alert('RestartPending'),
      };
      final parsed = {
        for (final MapEntry(:key, :value) in entries.entries)
          key: inboxEntryFromJson({...value, 'AlertKey': 'k-$key'})!,
      };
      expect(parsed['RequestApproved'], isA<RequestApprovedEntry>());
      expect(parsed['RequestDeclined'], isA<RequestDeclinedEntry>());
      expect(parsed['DownloadNeedsYou'], isA<DownloadNeedsYouEntry>());
      expect(parsed['DownloadStalled'], isA<DownloadStalledEntry>());
      expect(parsed['LightenBlocked'], isA<LightenBlockedEntry>());
      expect(parsed['SpaceOperationFailed'], isA<SpaceOperationFailedEntry>());
      expect(parsed['DiskAlmostFull'], isA<DiskAlmostFullEntry>());
      expect(parsed['RecoveryStarted'], isA<RecoveryStartedEntry>());
      expect(parsed['RecoveryBlocked'], isA<RecoveryBlockedEntry>());
      expect(parsed['RestartPending'], isA<RestartPendingEntry>());
      for (final MapEntry(:key, :value) in parsed.entries) {
        expect((value as AlertedEntry).alertKey, 'k-$key');
        expect(value.seq, 5);
      }
    });

    test('le voci delle richieste portano RequestId', () {
      for (final type in [
        'RequestAvailable',
        'RequestPending',
        'RequestApproved',
        'RequestDeclined',
      ]) {
        final entry = inboxEntryFromJson(alert(type, {'RequestId': 42}))!;
        final requestId = switch (entry) {
          RequestAvailableEntry(:final requestId) => requestId,
          RequestPendingEntry(:final requestId) => requestId,
          RequestApprovedEntry(:final requestId) => requestId,
          RequestDeclinedEntry(:final requestId) => requestId,
          _ => null,
        };
        expect(requestId, 42, reason: type);
      }
    });

    test('campi: motivo, percentuale, utente, ambito; AlertKey può mancare', () {
      final needs = inboxEntryFromJson(alert('DownloadNeedsYou',
          {'Title': 'Severance S02', 'Reason': 'GrabRefused'}))!;
      needs as DownloadNeedsYouEntry;
      expect((needs.title, needs.reason, needs.alertKey),
          ('Severance S02', 'GrabRefused', null));
      expect(
          (inboxEntryFromJson(alert('DiskAlmostFull', {'Percent': 93}))!
                  as DiskAlmostFullEntry)
              .percent,
          93);
      final user = inboxEntryFromJson(
              alert('RecoveryBlocked', {'Scope': 'User', 'UserName': 'Luigi'}))!
          as RecoveryBlockedEntry;
      expect((user.everyone, user.userName), (false, 'Luigi'));
      final all = inboxEntryFromJson(alert('RecoveryBlocked',
          {'Scope': 'Everyone', 'UserName': null}))! as RecoveryBlockedEntry;
      expect((all.everyone, all.userName), (true, null));
      final approved = inboxEntryFromJson(alert('RequestApproved',
          {'Title': 'Dune (2021)', 'Seasons': [1, 2]}))! as RequestApprovedEntry;
      expect(approved.title, 'Dune (2021)');
      expect(approved.seasons, [1, 2]);
    });

    test('un tipo sconosciuto continua a saltarsi', () {
      expect(inboxEntryFromJson(alert('Boh')), isNull);
    });

    test('voci degli inviti e della scadenza account', () {
      final usedWithLabel = inboxEntryFromJson(alert('InviteUsed', {
        'AlertKey': 'k-used',
        'Title': 'VIP',
        'UserName': 'alice',
      }))! as InviteUsedEntry;
      expect(usedWithLabel.alertKey, 'k-used');
      expect(usedWithLabel.userName, 'alice');
      expect(usedWithLabel.inviteLabel, 'VIP');

      final usedNoLabel = inboxEntryFromJson(alert('InviteUsed', {
        'Title': '',
        'UserName': 'bob',
      }))! as InviteUsedEntry;
      expect(usedNoLabel.userName, 'bob');
      expect(usedNoLabel.inviteLabel, isNull);

      final expiring = inboxEntryFromJson(alert('AccountExpiring', {
        'AlertKey': 'k-expiring',
        'UserName': 'carla',
      }))! as AccountExpiringEntry;
      expect(expiring.alertKey, 'k-expiring');
      expect(expiring.userName, 'carla');

      final expired = inboxEntryFromJson(alert('AccountExpired', {
        'AlertKey': 'k-expired',
        'UserName': 'dave',
      }))! as AccountExpiredEntry;
      expect(expired.alertKey, 'k-expired');
      expect(expired.userName, 'dave');
    });
  });
}
