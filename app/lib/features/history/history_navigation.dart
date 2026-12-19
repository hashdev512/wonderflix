import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import 'history_logic.dart';

/// Opens the Watch history screen at `/history`, omitting default query params.
void openHistory(
  BuildContext context, {
  HistoryTab tab = HistoryTab.all,
  HistoryMonth? month,
}) {
  final query = <String, String>{
    if (tab != HistoryTab.all) 'kind': tab.name,
    if (month != null) 'month': month.wire,
  };
  context.go(
    Uri(
      path: '/history',
      queryParameters: query.isEmpty ? null : query,
    ).toString(),
  );
}
