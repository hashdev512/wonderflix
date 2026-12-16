import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:wonderflix/core/downloads/download_models.dart';
import 'package:wonderflix/core/downloads/downloads_api.dart';
import 'package:wonderflix/features/downloads/download_labels.dart';
import 'package:wonderflix/l10n/gen/app_localizations.dart';

import '../../support/download_fakes.dart';

void main() {
  final it = lookupAppLocalizations(const Locale('it'));
  final en = lookupAppLocalizations(const Locale('en'));

  setUpAll(() => initializeDateFormatting('it'));

  test('GigabytesUseTheItalianComma', () {
    expect(formatGb(it, 1890000000), '1,89 GB');
    expect(formatGb(en, 1890000000), '1.89 GB');
  });

  test('TheChoiceExplainsItself', () {
    final text = choiceWhy(
      it,
      DownloadCandidate(
        rank: 1,
        release: testRelease(score: 150),
        isChoice: true,
        wouldImport: true,
      ),
    );
    expect(text, contains('150'));
    expect(text, contains('1080p'));
  });

  test('TooSmallShowsTheRate', () {
    final rejected = DownloadRejected(
      release: testRelease(),
      reason: RejectedReason.tooSmall,
      detail: '0.62',
    );
    expect(rejectedLabel(it, rejected), '0,62 GB/ora, sotto la soglia');
    expect(rejectedLabel(en, rejected), contains('0.62'));
    final arr = DownloadRejected(
      release: testRelease(),
      reason: RejectedReason.arr,
      detail: 'Not an upgrade',
    );
    expect(rejectedLabel(it, arr), 'Not an upgrade');
  });

  test('TheNewReasonsHaveShortLabels', () {
    String label(RejectedReason r, [String? detail]) => rejectedLabel(
        it, DownloadRejected(release: testRelease(), reason: r, detail: detail));
    expect(label(RejectedReason.wrongTitle), 'Altro titolo');
    expect(label(RejectedReason.notWanted, 'Bluray-1080p'),
        'Qualità non voluta: Bluray-1080p');
    expect(label(RejectedReason.restricted, 'cam, ts'),
        'Termini vietati: cam, ts');
    expect(label(RejectedReason.blocklisted), 'In blocklist');
    expect(
        rejectedLabel(
            en,
            DownloadRejected(
                release: testRelease(), reason: RejectedReason.blocklisted)),
        'Blocklisted');
  });

  test('FailuresAndReasonsHaveTexts', () {
    expect(
      downloadsFailureLabel(it, DownloadsFailure.busy),
      'Un altro download di questo titolo è in corso: riprova tra poco',
    );
    expect(
      downloadsFailureLabel(it, DownloadsFailure.arrUnavailable),
      'Radarr o Sonarr non rispondono',
    );
    expect(
      downloadsFailureLabel(it, DownloadsFailure.refused),
      contains('qBittorrent'),
    );
    expect(
      downloadsFailureLabel(it, DownloadsFailure.expired),
      'Questa release non c\'è più: ricerca di nuovo',
    );
    expect(
      downloadReasonLabel(it, DownloadReason.searchFailed),
      'ricerca non riuscita',
    );
    expect(
      downloadReasonLabel(it, DownloadReason.grabRefused),
      contains('qBittorrent'),
    );
  });

  test('StatesAndNextSearch', () {
    DownloadItem item(DownloadState s, [DownloadReason? r]) => DownloadItem(
      key: 'movie:1',
      kind: DownloadKind.movie,
      title: 'Film',
      state: s,
      reason: r,
      availableSince: DateTime.utc(2026, 10, 1),
    );
    expect(downloadStateLabel(it, item(DownloadState.waiting)), 'In attesa');
    expect(
      downloadStateLabel(it, item(DownloadState.downloading)),
      'In download',
    );
    expect(
      downloadStateLabel(it, item(DownloadState.upgradeWatch)),
      'Cerca un upgrade',
    );
    expect(
      downloadStateLabel(
        it,
        item(DownloadState.needsYou, DownloadReason.nothingFound),
      ),
      'Serve te: nessun file valido',
    );

    final now = DateTime(2026, 10, 28, 10);
    expect(nextSearchLabel(it, null, now), '');
    expect(
      nextSearchLabel(it, now.add(const Duration(hours: 3)), now),
      'prossima ricerca tra 3 h',
    );
    expect(
      nextSearchLabel(it, DateTime(2026, 10, 29, 12), now),
      'prossima ricerca domani',
    );
    expect(
      nextSearchLabel(it, DateTime(2026, 11, 2, 12), now),
      contains('2 nov'),
    );
  });

  group('downloadExplanation', () {
    DownloadItem item(
      DownloadReason reason, {
      DownloadState state = DownloadState.needsYou,
      DownloadSummary? summary,
      bool missedByPack = false,
    }) =>
        DownloadItem(
          key: 'movie:1',
          kind: DownloadKind.movie,
          title: 'Film',
          state: state,
          reason: reason,
          availableSince: DateTime(2026, 10, 1),
          summary: summary,
          missedByPack: missedByPack,
        );

    DownloadSummary summary(
      int found, {
      int? best,
      int tooSmall = 0,
      int arrRejected = 0,
      int excluded = 0,
      String? top,
      bool stopgap = false,
      String? stopgapKind,
    }) =>
        DownloadSummary(
          found: found,
          bestScore: best,
          minScore: 100,
          tooSmall: tooSmall,
          arrRejected: arrRejected,
          excluded: excluded,
          topRejection: top,
          stopgapAvailable: stopgap,
          stopgapKind: stopgapKind,
        );

    test('punteggio basso', () {
      expect(
        downloadExplanation(
            it,
            item(DownloadReason.belowMinScore,
                summary: summary(6, best: 40)),
            'Radarr'),
        it.downloadsExplainLowScore(6, 40, 100),
      );
    });

    test('tutti scartati, con il tappabuchi', () {
      final text = downloadExplanation(
          it,
          item(DownloadReason.nothingFound,
              summary: summary(14,
                  tooSmall: 9, arrRejected: 5, top: 'Not English', stopgap: true)),
          'Radarr');
      expect(text, contains('9 troppo piccoli'));
      expect(text, contains('5 rifiutati da Radarr (Not English)'));
      expect(text, contains(it.downloadsExplainStopgapHint));
    });

    test('tappabuchi di qualità: spiega il 720p anche senza scartati elencabili',
        () {
      final i = item(DownloadReason.nothingFound,
          summary: summary(3, stopgap: true, stopgapKind: 'Quality'));
      expect(downloadExplanation(it, i, 'Radarr'),
          contains(it.downloadsExplainQualityStopgapHint));
      expect(downloadExplanation(en, i, 'Radarr'),
          contains(en.downloadsExplainQualityStopgapHint));
    });

    test('tappabuchi di peso: il suggerimento di sempre', () {
      final text = downloadExplanation(
          it,
          item(DownloadReason.nothingFound,
              summary: summary(3,
                  tooSmall: 2, stopgap: true, stopgapKind: 'Size')),
          'Radarr');
      expect(text, contains(it.downloadsExplainStopgapHint));
      expect(text, isNot(contains(it.downloadsExplainQualityStopgapHint)));
    });

    test('esclusi dal profilo ed episodio mancante nel pack', () {
      const top =
          'Existing file on disk has a equal or higher Custom Format score: 70';
      final i = item(DownloadReason.nothingFound,
          missedByPack: true,
          summary: summary(5, arrRejected: 2, excluded: 3, top: top));
      expect(
        downloadExplanation(it, i, 'Sonarr'),
        'Il pack della stagione è arrivato senza questo episodio. '
        '5 file trovati, tutti scartati: 2 rifiutati da Sonarr ($top), '
        '3 esclusi dalle regole del profilo.',
      );
      expect(
        downloadExplanation(en, i, 'Sonarr'),
        'The season pack arrived without this episode. '
        '5 files found, all rejected: 2 rejected by Sonarr ($top), '
        '3 excluded by the profile rules.',
      );
    });

    test('solo esclusi dal profilo', () {
      expect(
        downloadExplanation(
            it,
            item(DownloadReason.nothingFound, summary: summary(1, excluded: 1)),
            'Sonarr'),
        '1 file trovato, scartato: 1 escluso dalle regole del profilo.',
      );
      expect(
        downloadExplanation(
            it,
            item(DownloadReason.nothingFound,
                summary: summary(3,
                    excluded: 3, stopgap: true, stopgapKind: 'Quality')),
            'Sonarr'),
        '3 file trovati, tutti scartati: 3 esclusi dalle regole del profilo. '
        '${it.downloadsExplainQualityStopgapHint}',
      );
    });

    test('episodio mancante nel pack: da solo o prima del testo di sempre', () {
      String text(DownloadReason reason,
              {DownloadSummary? s,
              DownloadState state = DownloadState.needsYou}) =>
          downloadExplanation(
              it,
              item(reason, summary: s, state: state, missedByPack: true),
              'Sonarr');
      final missed = it.downloadsExplainMissedByPack;
      expect(text(DownloadReason.nothingFound), missed);
      expect(text(DownloadReason.belowMinScore), missed);
      expect(text(DownloadReason.nothingFound, s: summary(3)), missed);
      expect(text(DownloadReason.nothingFound, s: summary(0)),
          '$missed ${it.downloadsExplainNoResults}');
      expect(text(DownloadReason.belowMinScore, s: summary(6, best: 40)),
          '$missed ${it.downloadsExplainLowScore(6, 40, 100)}');
      // Non c'entra con gli altri motivi, né mentre si aspetta.
      expect(text(DownloadReason.grabRefused), it.downloadsExplainRefused);
      expect(
          text(DownloadReason.nothingFound,
              s: summary(3, excluded: 3), state: DownloadState.waiting),
          '');
    });

    test('release non provate: non dice che sono tutte scartate', () {
      expect(
        downloadExplanation(
            it,
            item(DownloadReason.nothingFound,
                summary: summary(10, arrRejected: 3, top: 'Not English')),
            'Sonarr'),
        '10 file trovati, nessuno scaricato: '
        '3 rifiutati da Sonarr (Not English).',
      );
    });

    test('plugin vecchio, senza i campi nuovi', () {
      expect(
          downloadExplanation(
              it, item(DownloadReason.nothingFound, summary: summary(5)), 'Sonarr'),
          '');
      expect(
          downloadExplanation(
              it,
              item(DownloadReason.nothingFound,
                  summary: summary(5, arrRejected: 2)),
              'Sonarr'),
          '5 file trovati, nessuno scaricato: 2 rifiutati da Sonarr.');
    });

    test('nessun risultato', () {
      expect(
        downloadExplanation(
            it, item(DownloadReason.nothingFound, summary: summary(0)), 'Radarr'),
        it.downloadsExplainNoResults,
      );
    });

    test('import bloccato', () {
      expect(downloadExplanation(it, item(DownloadReason.importBlocked), 'Sonarr'),
          it.downloadsExplainBlocked('Sonarr'));
    });

    test('rifiutato dal client', () {
      expect(downloadExplanation(it, item(DownloadReason.grabRefused), 'Radarr'),
          it.downloadsExplainRefused);
    });

    test('in attesa: niente', () {
      expect(
          downloadExplanation(
              it,
              item(DownloadReason.searchFailed, state: DownloadState.waiting),
              'Radarr'),
          '');
    });
  });

  group('downloadProgressLabel', () {
    final now = DateTime.utc(2026, 11, 1, 10);
    DownloadProgress p(String status, {Duration? eta, int left = 1178000000}) =>
        DownloadProgress(
          sizeBytes: 3100000000,
          sizeLeftBytes: left,
          estimatedCompletion: eta == null ? null : now.add(eta),
          status: status,
        );

    test('ShowsPercentSizesAndMinutes', () {
      expect(
        downloadProgressLabel(
            it, p('downloading', eta: const Duration(minutes: 25)), now),
        '62% · 1,92 GB di 3,10 GB · finisce tra 25 min',
      );
      expect(
        downloadProgressLabel(
            en, p('Downloading', eta: const Duration(minutes: 25)), now),
        '62% · 1.92 GB of 3.10 GB · done in 25 min',
      );
    });

    test('EtaBuckets', () {
      String at(Duration d) =>
          downloadProgressLabel(it, p('downloading', eta: d), now);
      expect(at(const Duration(seconds: 30)), endsWith('finisce a momenti'));
      expect(at(const Duration(minutes: -3)), endsWith('finisce a momenti'));
      expect(at(const Duration(hours: 2)), endsWith('finisce tra 2 h'));
      expect(at(const Duration(hours: 2, minutes: 5)),
          endsWith('finisce tra 2 h 5 min'));
      // 26 h: mezzogiorno UTC del 2, lo stesso giorno in ogni fuso.
      expect(at(const Duration(hours: 26)), endsWith('finisce il 2 nov'));
    });

    test('StatusTails', () {
      String s(String status) => downloadProgressLabel(it, p(status), now);
      expect(s('paused'), endsWith(' · in pausa'));
      expect(s('queued'), endsWith(' · in coda'));
      expect(s('delay'), endsWith(' · in coda'));
      expect(s('warning'), endsWith(' · fermo (nessuna fonte)'));
      expect(s('downloadClientUnavailable'),
          endsWith(' · client non raggiungibile'));
    });

    group('metadata', () {
      DownloadProgress m(Duration? fetching) => DownloadProgress(
            sizeBytes: 0,
            sizeLeftBytes: 0,
            status: 'Metadata',
            since: fetching == null ? null : now.subtract(fetching),
          );

      test('TheWholeLineIsTheDuration', () {
        String label(Duration? d) => downloadProgressLabel(it, m(d), now);
        expect(label(const Duration(hours: 60)),
            'Recupero i metadati da 2 g 12 h');
        expect(label(const Duration(hours: 48)),
            'Recupero i metadati da 2 g');
        expect(label(const Duration(minutes: 45)),
            'Recupero i metadati da 45 min');
        expect(label(const Duration(hours: 3)), 'Recupero i metadati da 3 h');
        expect(label(const Duration(hours: 3, minutes: 5)),
            'Recupero i metadati da 3 h 5 min');
        expect(label(null), 'Recupero i metadati');
        expect(label(const Duration(minutes: -5)), 'Recupero i metadati da 0 min');
        expect(
            downloadProgressLabel(en, m(const Duration(hours: 60)), now),
            'Fetching metadata for 2 d 12 h');
      });
    });

    test('NoEtaOrUnknownStatusHasNoTail', () {
      expect(downloadProgressLabel(it, p('downloading'), now),
          '62% · 1,92 GB di 3,10 GB');
      expect(
          downloadProgressLabel(
              it, p('boh', eta: const Duration(minutes: 5)), now),
          '62% · 1,92 GB di 3,10 GB');
    });
  });

  test('backlogEndLabel', () {
    final now = DateTime(2026, 11, 10, 1, 0);
    SearchProgress at(DateTime? end, {bool paused = false}) => SearchProgress(
        done: 1, remaining: 1, estimatedEnd: end, paused: paused);

    expect(backlogEndLabel(it, at(null), now), 'Stima in calcolo…');
    expect(
        backlogEndLabel(
            it,
            const SearchProgress(
                done: 1, remaining: 1, paused: true, manualSearch: true),
            now),
        'In pausa: ricerca manuale in corso');
    expect(
        backlogEndLabel(it, at(DateTime(2026, 11, 10, 2), paused: true), now),
        'In pausa');
    expect(backlogEndLabel(it, at(DateTime(2026, 11, 10, 1, 40)), now),
        'Fine stimata verso le 01:40 (~40 min)');
    expect(backlogEndLabel(it, at(DateTime(2026, 11, 10, 15, 10)), now),
        'Fine stimata verso le 15:10 (~14 h)');
    expect(backlogEndLabel(it, at(DateTime(2026, 11, 11, 9, 0)), now),
        'Fine stimata domani verso le 09:00 (~32 h)');
    expect(backlogEndLabel(it, at(DateTime(2026, 11, 14, 9, 0)), now),
        'Fine stimata il 14/11 verso le 09:00 (~104 h)');
    // Il plugin la manda in UTC: si mostra l'ora locale.
    final utc = DateTime(2026, 11, 10, 15, 10).toUtc();
    expect(backlogEndLabel(it, at(utc), now), contains('15:10'));
  });
}
