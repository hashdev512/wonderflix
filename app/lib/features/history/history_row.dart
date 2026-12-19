import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../app/theme.dart';
import '../../core/history/history_models.dart';
import '../../core/jellyfin/image_urls.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../ui/form_factor.dart';
import '../../ui/hover_builder.dart';
import '../../ui/tv_focusable.dart';
import '../../ui/wf_image.dart';
import '../library/item_labels.dart';
import '../library/library_providers.dart';

/// Formats a history entry's timestamp in local time using calendar-day
/// boundaries (`Today, 21:30`, `Yesterday, 19:05`, `12 Dec, 22:10`, or
/// `Date unavailable`).
String formatHistoryTimestamp(
  AppLocalizations l,
  DateTime? watchedAt, {
  required DateTime now,
}) {
  if (watchedAt == null) return l.historyWatchedUndated;
  final local = watchedAt.toLocal();
  final localNow = now.toLocal();
  final today = DateTime(localNow.year, localNow.month, localNow.day);
  final yesterday = DateTime(localNow.year, localNow.month, localNow.day - 1);
  final day = DateTime(local.year, local.month, local.day);
  final time = DateFormat.Hm(l.localeName).format(local);
  if (day == today) return l.historyWatchedToday(time);
  if (day == yesterday) return l.historyWatchedYesterday(time);
  final date = local.year == localNow.year
      ? DateFormat.MMMd(l.localeName).format(local)
      : DateFormat.yMMMd(l.localeName).format(local);
  return l.historyWatchedOn(date, time);
}

ImageRef _historyThumbnail(ImageUrls urls, WatchHistoryEntry entry) {
  final primaryTag = entry.primaryImageTag;
  final backdropId = entry.backdropItemId;
  final backdropTag = entry.backdropImageTag;
  final seriesId = entry.seriesId;
  final seriesTag = entry.seriesPrimaryImageTag;

  if (entry.kind == HistoryKind.episode) {
    if (primaryTag != null) {
      return urls.primaryWithTag(entry.itemId, primaryTag, maxWidth: 320);
    }
    if (backdropId != null && backdropTag != null) {
      return urls.backdropWithTag(backdropId, backdropTag, maxWidth: 320);
    }
    if (seriesId != null && seriesTag != null) {
      return urls.primaryWithTag(seriesId, seriesTag, maxWidth: 320);
    }
    return urls.primaryOf(entry.itemId, maxWidth: 320);
  }

  if (backdropId != null && backdropTag != null) {
    return urls.backdropWithTag(backdropId, backdropTag, maxWidth: 320);
  }
  if (primaryTag != null) {
    return urls.primaryWithTag(entry.itemId, primaryTag, maxWidth: 320);
  }
  return urls.primaryOf(entry.itemId, maxWidth: 320);
}

String _entryTitle(WatchHistoryEntry entry) =>
    entry.kind == HistoryKind.episode
        ? (entry.seriesName ?? entry.title)
        : entry.title;

String? _entrySubtitle(WatchHistoryEntry entry) {
  if (entry.kind == HistoryKind.episode) {
    final parts = <String>[
      ?entry.episodeLabel,
      if (entry.seriesName != null && entry.title.isNotEmpty) entry.title,
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }
  final runtime = entry.runtime;
  final parts = <String>[
    if (entry.productionYear != null) '${entry.productionYear}',
    if (runtime != null) formatRuntime(runtime),
  ];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// Chronological Watch history row with uniform 16:9 thumbnail, metadata,
/// optional play-count pill, detail activation, and trailing action button.
class HistoryRow extends ConsumerWidget {
  const HistoryRow({
    super.key,
    required this.entry,
    required this.now,
    required this.onAction,
    this.pending = false,
    this.autofocus = false,
  });

  final WatchHistoryEntry entry;
  final DateTime now;
  final VoidCallback onAction;
  final bool pending;
  final bool autofocus;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = AppLocalizations.of(context);
    final form = FormFactor.of(context);
    final tv = form.tv;
    final compact = form.compact && !tv;
    final thumbWidth = compact ? 96.0 : 128.0;
    final thumbHeight = compact ? 54.0 : 72.0;

    final image = _historyThumbnail(ref.watch(imageUrlsProvider), entry);
    final title = _entryTitle(entry);
    final subtitle = _entrySubtitle(entry);
    final watchedText = formatHistoryTimestamp(l, entry.watchedAt, now: now);
    final canAct = entry.isPlayed || entry.entryId != null;
    final isUnwatchedAction = entry.isPlayed;

    void openDetail() {
      unawaited(context.push(entry.detailRoute));
    }

    return Padding(
      padding: EdgeInsets.only(bottom: compact ? 8 : 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        spacing: compact ? 6 : 10,
        children: [
          Expanded(
            child: TvFocusable(
              autofocus: autofocus,
              focusScale: 1.01,
              borderRadius: BorderRadius.circular(10),
              onActivate: openDetail,
              child: HoverBuilder(
                cursor: SystemMouseCursors.click,
                builder: (context, hovered) => Material(
                  color: hovered ? WfColors.surfaceHigh : WfColors.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                    side: BorderSide(
                      color: hovered
                          ? WfColors.gold.withValues(alpha: 0.45)
                          : WfColors.border,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: ValueKey('history-row-${entry.key}'),
                    canRequestFocus: !tv,
                    onTap: openDetail,
                    child: Padding(
                      padding: EdgeInsets.all(compact ? 8 : 10),
                      child: Row(
                        spacing: compact ? 10 : 14,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: SizedBox(
                              width: thumbWidth,
                              height: thumbHeight,
                              child: WfImage(
                                image: image,
                                fallbackIcon: entry.kind == HistoryKind.episode
                                    ? LucideIcons.tv
                                    : LucideIcons.film,
                              ),
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: WfColors.cream,
                                    fontSize: compact ? 14 : 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                if (subtitle != null)
                                  Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: WfColors.creamMuted,
                                        fontSize: compact ? 12 : 13,
                                      ),
                                    ),
                                  ),
                                Padding(
                                  padding: const EdgeInsets.only(top: 6),
                                  child: Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        watchedText,
                                        style: TextStyle(
                                          color: WfColors.creamMuted,
                                          fontSize: compact ? 11.5 : 12,
                                        ),
                                      ),
                                      if (entry.playCount > 1)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: WfColors.surfaceHigh,
                                            borderRadius: BorderRadius.circular(
                                              99,
                                            ),
                                            border: Border.all(
                                              color: WfColors.gold.withValues(
                                                alpha: 0.35,
                                              ),
                                            ),
                                          ),
                                          child: Text(
                                            l.historyPlayCount(entry.playCount),
                                            style: const TextStyle(
                                              color: WfColors.gold,
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (canAct)
            TvFocusable(
              borderRadius: BorderRadius.circular(8),
              onActivate: pending ? null : onAction,
              child: _RowActionButton(
                key: ValueKey('history-action-${entry.key}'),
                tooltip: isUnwatchedAction
                    ? l.actionMarkUnwatched
                    : l.historyRemoveEntry,
                icon: isUnwatchedAction
                    ? LucideIcons.eyeOff
                    : LucideIcons.trash2,
                pending: pending,
                canRequestFocus: !tv,
                onPressed: pending ? null : onAction,
              ),
            ),
        ],
      ),
    );
  }
}

class _RowActionButton extends StatelessWidget {
  const _RowActionButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.pending,
    required this.canRequestFocus,
    required this.onPressed,
  });

  final String tooltip;
  final IconData icon;
  final bool pending;
  final bool canRequestFocus;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final compact = FormFactor.of(context).compact && !FormFactor.of(context).tv;
    final size = compact ? 40.0 : 44.0;
    return Material(
      color: WfColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: const BorderSide(color: WfColors.border),
      ),
      child: SizedBox.square(
        dimension: size,
        child: ExcludeFocus(
          excluding: !canRequestFocus,
          child: IconButton(
            padding: EdgeInsets.zero,
            tooltip: tooltip,
            onPressed: onPressed,
            icon: pending
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(icon, size: 18, color: WfColors.creamMuted),
          ),
        ),
      ),
    );
  }
}
