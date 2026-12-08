import '../../core/jellyfin/item_models.dart';
import '../../l10n/gen/app_localizations.dart';
import '../library/item_labels.dart';

/// Azione del pulsante principale di una scheda.
sealed class PrimaryAction {
  const PrimaryAction(this.target);

  /// Elemento da riprodurre (per le serie: l'episodio).
  final JellyfinItem target;
}

final class PlayAction extends PrimaryAction {
  const PlayAction(super.target);
}

final class ResumeAction extends PrimaryAction {
  const ResumeAction(super.target, this.position);

  final Duration position;
}

/// "Riprendi" se c'è un punto di ripresa, anche se il titolo è già visto: chi
/// riguarda un film lo ritrova "visto" su Jellyfin con il minutaggio della
/// nuova visione. Segnarlo come visto azzera il minutaggio sul server.
PrimaryAction primaryActionFor(JellyfinItem target, UserItemData userData) =>
    userData.playbackPositionTicks > 0
        ? ResumeAction(target, userData.playbackPosition)
        : PlayAction(target);

String primaryActionLabel(AppLocalizations l, PrimaryAction action) {
  final code = episodeCode(action.target);
  return switch (action) {
    ResumeAction() when code != null => l.actionResumeEpisode(code),
    ResumeAction(:final position) => l.actionResumeAt(formatClock(position)),
    PlayAction() when code != null => l.actionPlayEpisode(code),
    PlayAction() => l.actionPlay,
  };
}
