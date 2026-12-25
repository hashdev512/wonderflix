import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:pub_semver/pub_semver.dart';

/// Il pacchetto da aggiornare: installer di Windows, AppImage di Linux, APK
/// Android mobile o APK della TV.
enum UpdateTarget { windows, linux, android, tv }

/// Una release di WonderFlix pubblicata su GitHub, con l'installer.
class ReleaseInfo {
  const ReleaseInfo({
    required this.version,
    required this.notes,
    this.localizedNotes = const {},
    required this.minVersion,
    required this.installerName,
    required this.installerUrl,
    required this.checksumUrl,
    this.releasePageUrl,
  });

  final Version version;

  /// Note di rilascio in markdown, senza i marcatori interni.
  final String notes;

  /// Note di rilascio divise per codice lingua normalizzato (es. `en`, `it`).
  final Map<String, String> localizedNotes;

  /// Note di rilascio per [languageCode], con ripiego su `en`, `it`, la prima
  /// lingua presente oppure [notes] per le release senza blocchi localizzati.
  String notesForLanguage(String languageCode) {
    if (localizedNotes.isEmpty) return notes;
    final code = _normalizeLanguageCode(languageCode);
    return localizedNotes[code] ??
        localizedNotes['en'] ??
        localizedNotes['it'] ??
        localizedNotes.values.first;
  }

  /// Versione minima ancora accettata; sotto, l'aggiornamento è obbligatorio.
  final Version? minVersion;

  /// Il file da installare: `WonderFlix-Setup-X.Y.Z.exe`, su Linux
  /// `WonderFlix-X.Y.Z-x86_64.AppImage`, su Android mobile
  /// `WonderFlix-Android-X.Y.Z.apk`, sulla TV `WonderFlix-TV-X.Y.Z.apk`.
  final String installerName;
  final Uri installerUrl;

  /// File `.sha256` dell'installer.
  final Uri checksumUrl;

  /// La pagina della release su GitHub (`html_url`): da lì si aggiorna a
  /// mano quando l'AppImage non si può sostituire.
  final Uri? releasePageUrl;
}

/// Legge la risposta di `releases/latest`. `null` se non è una release
/// utilizzabile: bozza, pre-release, tag non semver o file mancanti per
/// [target] (l'APK manca nelle release fino alla 0.33.0, l'AppImage in
/// quelle fino alla 0.42.x).
ReleaseInfo? parseRelease(Map<String, dynamic> json,
    {required UpdateTarget target}) {
  if (json['draft'] == true || json['prerelease'] == true) return null;
  final tag = json['tag_name'];
  if (tag is! String) return null;
  final Version version;
  try {
    version = Version.parse(tag.startsWith('v') ? tag.substring(1) : tag);
  } on FormatException {
    return null;
  }
  if (version.isPreRelease) return null;

  final installerName = switch (target) {
    UpdateTarget.windows => 'WonderFlix-Setup-$version.exe',
    UpdateTarget.linux => 'WonderFlix-$version-x86_64.AppImage',
    UpdateTarget.android => 'WonderFlix-Android-$version.apk',
    UpdateTarget.tv => 'WonderFlix-TV-$version.apk',
  };
  Uri? installerUrl;
  Uri? checksumUrl;
  final assets = json['assets'];
  if (assets is List) {
    for (final asset in assets) {
      if (asset is! Map) continue;
      final name = asset['name'];
      final url = asset['browser_download_url'];
      if (name is! String || url is! String) continue;
      if (name == installerName) installerUrl = Uri.tryParse(url);
      if (name == '$installerName.sha256') checksumUrl = Uri.tryParse(url);
    }
  }
  if (installerUrl == null || checksumUrl == null) return null;

  final body = json['body'];
  final notes = body is String ? body : '';
  final page = json['html_url'];
  return ReleaseInfo(
    version: version,
    notes: releaseNotesForDisplay(notes),
    localizedNotes: localizedReleaseNotesFrom(notes),
    minVersion: minVersionFrom(notes),
    installerName: installerName,
    installerUrl: installerUrl,
    checksumUrl: checksumUrl,
    releasePageUrl: page is String ? Uri.tryParse(page) : null,
  );
}

final _minVersionMarker =
    RegExp(r'<!--\s*wonderflix:min-version=([^\s>]+)\s*-->');
final _localizedNotesBlock = RegExp(
  r'<!--\s*wonderflix:notes\s+lang=([a-zA-Z]{2,3}(?:[-_][a-zA-Z0-9]+)*)\s*-->'
  r'([\s\S]*?)'
  r'<!--\s*/wonderflix:notes\s*-->',
  caseSensitive: false,
);
final _localizedNotesMarker = RegExp(
  r'<!--\s*/?wonderflix:notes(?:\s+[^>]*)?\s*-->',
  caseSensitive: false,
);

String _normalizeLanguageCode(String code) =>
    code.trim().toLowerCase().split(RegExp(r'[-_]')).first;

/// Versione del marcatore `<!-- wonderflix:min-version=X.Y.Z -->`.
Version? minVersionFrom(String notes) {
  final match = _minVersionMarker.firstMatch(notes);
  if (match == null) return null;
  try {
    return Version.parse(match[1]!);
  } on FormatException {
    return null;
  }
}

/// Note di rilascio per lingua estratte dai blocchi
/// `<!-- wonderflix:notes lang=XX --> ... <!-- /wonderflix:notes -->`.
Map<String, String> localizedReleaseNotesFrom(String rawBody) {
  final result = <String, String>{};
  for (final match in _localizedNotesBlock.allMatches(rawBody)) {
    final code = _normalizeLanguageCode(match[1]!);
    final content = match[2]!
        .replaceAll(_minVersionMarker, '')
        .replaceAll(_localizedNotesMarker, '')
        .trim();
    if (content.isEmpty) continue;
    final existing = result[code];
    result[code] = existing == null ? content : '$existing\n\n$content';
  }
  return Map.unmodifiable(result);
}

/// Le note da mostrare: senza i marcatori interni.
String releaseNotesForDisplay(String notes) => notes
    .replaceAll(_minVersionMarker, '')
    .replaceAll(_localizedNotesMarker, '')
    .trim();

final _sha256Hex = RegExp(r'^[0-9a-f]{64}$');

/// L'hash di un file `.sha256` (`<hash>  <nome file>`), in minuscolo.
String? parseSha256File(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;
  final hash = trimmed.split(RegExp(r'\s+')).first.toLowerCase();
  return _sha256Hex.hasMatch(hash) ? hash : null;
}

/// SHA-256 esadecimale minuscolo del contenuto di [file].
Future<String> sha256OfFile(File file) async =>
    (await sha256.bind(file.openRead()).first).toString();
