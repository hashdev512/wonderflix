import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../app/theme.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../ui/form_factor.dart';
import '../catalog/catalog_filters_bar.dart';
import 'history_logic.dart';

/// Formats a [HistoryMonth] as a capitalized localized month + year string
/// (e.g. `"Dicembre 2026"` / `"December 2026"`).
String formatHistoryMonth(AppLocalizations l, HistoryMonth month) {
  final raw = DateFormat.yMMMM(l.localeName).format(month.date);
  if (raw.isEmpty) return raw;
  return raw[0].toUpperCase() + raw.substring(1);
}

/// Filter bar for Watch history: month picker, optional clear button, and
/// search field (shown on desktop/web/mobile, hidden on TV).
class HistoryTools extends StatefulWidget {
  const HistoryTools({
    super.key,
    required this.view,
    required this.filters,
    required this.onChanged,
    required this.onClear,
    this.autofocus = false,
  });

  final HistoryView view;
  final HistoryFilters filters;
  final ValueChanged<HistoryFilters> onChanged;
  final VoidCallback onClear;
  final bool autofocus;

  @override
  State<HistoryTools> createState() => _HistoryToolsState();
}

class _HistoryToolsState extends State<HistoryTools> {
  late final _search = TextEditingController(text: widget.filters.search);

  @override
  void didUpdateWidget(HistoryTools oldWidget) {
    super.didUpdateWidget(oldWidget);
    // External clears (e.g. "Clear filters" or tab switch) sync the field.
    if (widget.filters.search != _search.text) {
      _search.text = widget.filters.search;
    }
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final form = FormFactor.of(context);
    final tv = form.tv;
    final narrow = form.compact && !tv;
    final filters = widget.filters;

    final months = <HistoryMonth>{
      ...widget.view.availableMonths,
      ?filters.month,
    }.toList()..sort((a, b) => b.compareTo(a));

    String monthLabel(String label) =>
        narrow ? label : '${l.historyMonthFilter}: $label';

    final picker = FilterPicker<HistoryMonth?>(
      key: const ValueKey('history-month-picker'),
      value: filters.month,
      autofocus: widget.autofocus,
      items: {
        null: monthLabel(l.historyAllMonths),
        for (final m in months) m: monthLabel(formatHistoryMonth(l, m)),
      },
      onChanged: (month) => widget.onChanged(filters.copyWith(month: month)),
    );

    final clearButton = filters.hasFilters
        ? TextButton(
            key: const ValueKey('history-clear-filters'),
            onPressed: widget.onClear,
            child: Text(l.catalogClearFilters),
          )
        : null;

    Widget searchField() => SizedBox(
      height: 36,
      child: TextField(
        key: const ValueKey('history-search'),
        controller: _search,
        onChanged: (text) => widget.onChanged(widget.filters.copyWith(search: text)),
        style: const TextStyle(fontSize: 13, color: WfColors.cream),
        decoration: InputDecoration(
          isDense: true,
          hintText: l.historySearch,
          prefixIcon: const Icon(
            LucideIcons.search,
            size: 16,
            color: WfColors.creamMuted,
          ),
        ),
      ),
    );

    return Padding(
      padding: EdgeInsets.symmetric(vertical: tv ? 8 : 12),
      child: narrow
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 10,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    Expanded(child: picker),
                    ?clearButton,
                  ],
                ),
                searchField(),
              ],
            )
          : Row(
              spacing: 12,
              children: [
                picker,
                ?clearButton,
                if (!tv) ...[
                  const Spacer(),
                  SizedBox(width: 260, child: searchField()),
                ],
              ],
            ),
    );
  }
}
