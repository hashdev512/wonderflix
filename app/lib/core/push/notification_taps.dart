import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _notificationsMethodChannel = MethodChannel('wonderflix/notifications');
const _notificationsTapChannel = EventChannel('wonderflix/notifications/taps');
const _fallbackRoute = '/inbox';

const _exactOrSubpathPrefixes = <String>[
  '/home',
  '/movies',
  '/series',
  '/mylist',
  '/history',
  '/requests',
  '/calendar',
  '/search',
  '/settings',
  '/admin',
  '/friends',
  '/inbox',
  '/people',
];

const _idPrefixes = <String>[
  '/item/',
  '/person/',
  '/collection/',
  '/match/',
  '/tmdb/',
];

final _controlChars = RegExp(r'[\x00-\x1f\x7f]');

/// Rotta iniziale arrivata dal tocco su una notifica ad app chiusa.
/// Viene sovrascritta in `platform_startup_io.dart` prima di montare l'app.
final initialNotificationRouteProvider = Provider<String?>((ref) => null);

/// Valida e normalizza una rotta arrivata da una notifica.
/// Le rotte esterne, malformate o sconosciute ripiegano su `'/inbox'`.
String sanitizeNotificationRoute(String? raw) {
  if (raw == null ||
      raw.isEmpty ||
      !raw.startsWith('/') ||
      raw.startsWith('//') ||
      raw.contains(r'\') ||
      _controlChars.hasMatch(raw)) {
    return _fallbackRoute;
  }
  final uri = Uri.tryParse(raw);
  final rawPath = raw.split('?').first.split('#').first;
  if (uri == null ||
      uri.hasScheme ||
      uri.hasAuthority ||
      rawPath.split('/').contains('..') ||
      uri.pathSegments.contains('..')) {
    return _fallbackRoute;
  }
  final path = uri.path;
  final allowedExact = _exactOrSubpathPrefixes.any(
    (prefix) => path == prefix || path.startsWith('$prefix/'),
  );
  final allowedWithId = _idPrefixes.any(
    (prefix) => path.startsWith(prefix) && path.length > prefix.length,
  );
  return allowedExact || allowedWithId ? raw : _fallbackRoute;
}

/// Legge una sola volta la rotta della notifica che ha avviato l'app a freddo.
Future<String?> consumeInitialNotificationRoute({
  MethodChannel channel = _notificationsMethodChannel,
}) async {
  try {
    final raw = await channel.invokeMethod<Object?>('consumeInitialRoute');
    if (raw is! String || raw.isEmpty) return null;
    return sanitizeNotificationRoute(raw);
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}

/// Flusso di rotte sanificate provenienti dal tocco sulle notifiche ad app viva.
Stream<String> notificationTapStream({
  EventChannel channel = _notificationsTapChannel,
  Stream<dynamic>? events,
}) => (events ?? channel.receiveBroadcastStream())
    .where((event) => event is String && event.isNotEmpty)
    .map((event) => sanitizeNotificationRoute(event as String));
