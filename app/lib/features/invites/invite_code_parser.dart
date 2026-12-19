/// Estrae il codice d'invito da uno slug grezzo o da un link incollato
/// (anche con subpath, hash routing, query o fragment).
/// Ritorna `null` se il testo è vuoto, non contiene un codice valido dopo
/// `/invite/` oppure è un URL privo del segmento `/invite/`.
String? parseInviteCode(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;

  final inviteMatch =
      RegExp(r'/invite/(.*)$', caseSensitive: false).firstMatch(trimmed);
  String candidate;
  if (inviteMatch != null) {
    candidate = inviteMatch.group(1)!;
  } else if (trimmed.toLowerCase().startsWith('invite/')) {
    candidate = trimmed.substring('invite/'.length);
  } else if (trimmed.contains('://') ||
      trimmed.toLowerCase().endsWith('/invite')) {
    return null;
  } else {
    candidate = trimmed;
  }

  final q = candidate.indexOf('?');
  if (q != -1) candidate = candidate.substring(0, q);
  final h = candidate.indexOf('#');
  if (h != -1) candidate = candidate.substring(0, h);
  candidate = candidate.trim();
  while (candidate.startsWith('/')) {
    candidate = candidate.substring(1);
  }
  final slash = candidate.indexOf('/');
  if (slash != -1) candidate = candidate.substring(0, slash);
  candidate = candidate.trim();
  if (candidate.isEmpty) return null;

  try {
    final decoded = Uri.decodeComponent(candidate).trim();
    return decoded.isEmpty ? null : decoded;
  } on ArgumentError {
    return candidate;
  } on FormatException {
    return candidate;
  }
}
