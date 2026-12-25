import 'dart:convert';

import 'package:spacesound/core/network/network_route.dart';

/// Parsed `mirrors.json` (spec 4.4). A broken file yields `null` from
/// [tryParse], so the caller can fall back to the previous valid list.
final class MirrorsConfig {
  /// Creates a config from already parsed lists.
  const MirrorsConfig({
    required this.piped,
    required this.invidious,
    this.soundcloud = const <Uri>[],
    this.ruMp3Mirrors = const <Uri>[],
    this.updatedAt,
    this.extra = const <String, dynamic>{},
  });

  /// No mirrors, used when nothing loads.
  static const MirrorsConfig empty = MirrorsConfig(
    piped: <Uri>[],
    invidious: <Uri>[],
    soundcloud: <Uri>[],
    ruMp3Mirrors: <Uri>[],
  );

  /// Built-in fallback mirrors, used when `mirrors.json` is unavailable.
  ///
  /// Kept in sync with `assets/mirrors.json`. Dead mirrors are removed and
  /// only endpoints that answered their health check are listed.
  static MirrorsConfig defaults() => MirrorsConfig(
    piped: [
      Uri.parse('https://api.piped.private.coffee'),
      Uri.parse('https://pipedapi.ducks.party'),
    ],
    invidious: [
      Uri.parse('https://yewtu.be'),
      Uri.parse('https://invidious.nerdvpn.de'),
      Uri.parse('https://invidious.projectsegfau.lt'),
    ],
    soundcloud: [
      Uri.parse('https://corsproxy.io/?url='),
      Uri.parse('https://api.allorigins.win/raw?url='),
      Uri.parse('https://api.codetabs.com/v1/proxy?quest='),
    ],
    ruMp3Mirrors: [
      Uri.parse('https://hitmotop.com'),
      Uri.parse('https://w1.muzika.fun'),
      Uri.parse('https://muzofond.fm'),
    ],
  );

  /// Piped API base addresses.
  final List<Uri> piped;

  /// Invidious API base addresses.
  final List<Uri> invidious;

  /// SoundCloud proxy prefixes / mirrors. A target URL is appended to the
  /// prefix (URL-encoded), or replaces a `{url}` placeholder when present.
  final List<Uri> soundcloud;

  /// Open Russian MP3 servers (RusMp3Source), usable without a VPN.
  final List<Uri> ruMp3Mirrors;

  /// Timestamp from the file, if present.
  final DateTime? updatedAt;

  /// Unknown top-level sections (`audius`, `deezer`, ...) preserved verbatim
  /// so an app update or a partial remote file never drops them.
  final Map<String, dynamic> extra;

  /// `true` when the config has at least one usable mirror.
  bool get hasMirrors =>
      piped.isNotEmpty || invidious.isNotEmpty || soundcloud.isNotEmpty;

  /// Safely merges this config with the built-in [fallback] defaults.
  ///
  /// Missing or empty known lists fall back to the defaults, while every
  /// unknown section from both configs is preserved (this file wins on
  /// conflicts). This keeps `rus_mp3`, `audius`, `deezer` and future settings
  /// intact when a remote `mirrors.json` only ships Piped/Invidious lists.
  MirrorsConfig mergedWith(MirrorsConfig fallback) => MirrorsConfig(
    piped: piped.isNotEmpty ? piped : fallback.piped,
    invidious: invidious.isNotEmpty ? invidious : fallback.invidious,
    soundcloud: soundcloud.isNotEmpty ? soundcloud : fallback.soundcloud,
    ruMp3Mirrors: ruMp3Mirrors.isNotEmpty
        ? ruMp3Mirrors
        : fallback.ruMp3Mirrors,
    updatedAt: updatedAt ?? fallback.updatedAt,
    extra: <String, dynamic>{...fallback.extra, ...extra},
  );

  /// Merges this config with [defaults].
  MirrorsConfig mergedWithDefaults() => mergedWith(defaults());

  /// Parses and validates a `mirrors.json` body.
  ///
  /// Returns `null` when the body is not JSON, has an unknown schema version,
  /// or lists no valid http(s) mirror at all.
  static MirrorsConfig? tryParse(String body) {
    try {
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) return null;
      if (json['schema_version'] != 1) return null;
      final piped = _uris(json['piped']);
      final invidious = _uris(json['invidious']);
      final soundcloud = _uris(json['soundcloud']);
      final ruMp3 = _uris(json['ru_mp3_mirrors']);
      if (piped.isEmpty &&
          invidious.isEmpty &&
          soundcloud.isEmpty &&
          ruMp3.isEmpty) {
        return null;
      }
      const known = <String>{
        'schema_version',
        'updated_at',
        'piped',
        'invidious',
        'soundcloud',
        'ru_mp3_mirrors',
      };
      final extra = <String, dynamic>{
        for (final entry in json.entries)
          if (!known.contains(entry.key)) entry.key: entry.value,
      };
      return MirrorsConfig(
        piped: piped,
        invidious: invidious,
        soundcloud: soundcloud,
        ruMp3Mirrors: ruMp3,
        updatedAt: DateTime.tryParse('${json['updated_at'] ?? ''}'),
        extra: Map<String, dynamic>.unmodifiable(extra),
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }

  /// Routes for the race: all mirrors of both kinds.
  List<NetworkRoute> toRoutes() => [
    for (final uri in piped)
      NetworkRoute(
        id: 'piped:${uri.host}',
        kind: RouteKind.piped,
        baseUri: uri,
      ),
    for (final uri in invidious)
      NetworkRoute(
        id: 'invidious:${uri.host}',
        kind: RouteKind.invidious,
        baseUri: uri,
      ),
  ];

  static List<Uri> _uris(Object? raw) {
    if (raw is! List) return const <Uri>[];
    final out = <Uri>[];
    final seen = <String>{};
    for (final entry in raw) {
      if (entry is! String) continue;
      final trimmed = entry.trim().replaceAll(RegExp(r'/+$'), '');
      if (trimmed.isEmpty) continue;
      final uri = Uri.tryParse(trimmed);
      if (uri == null) continue;
      // Only encrypted public endpoints: a plain `http://` mirror could be
      // read or changed on the way, so it never enters the working list.
      if (uri.scheme != 'https') continue;
      if (!isSafeMirrorHost(uri.host)) continue;
      if (!seen.add(uri.toString().toLowerCase())) continue;
      out.add(uri);
    }
    return out;
  }

  /// `true` when [host] is a public name or address.
  ///
  /// Loopback, link-local, private IPv4 ranges and local IPv6 ranges are
  /// rejected, so a changed `mirrors.json` cannot point the player at the
  /// user's local network (SSRF).
  static bool isSafeMirrorHost(String host) {
    final value = host.trim().toLowerCase();
    if (value.isEmpty) return false;
    if (value == 'localhost' || value.endsWith('.localhost')) return false;
    if (value == '0.0.0.0' || value == '::1' || value == '::') return false;
    if (value.contains(':')) {
      final v6 = value.replaceAll(RegExp(r'[\[\]]'), '');
      // Unique local, link-local and loopback IPv6 addresses.
      if (v6.startsWith('fe80') || v6.startsWith('fc') || v6.startsWith('fd')) {
        return false;
      }
      return true;
    }
    final match = RegExp(r'^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$')
        .firstMatch(value);
    if (match == null) return true;
    final first = int.parse(match.group(1)!);
    final second = int.parse(match.group(2)!);
    final third = int.parse(match.group(3)!);
    final fourth = int.parse(match.group(4)!);
    if (first > 255 || second > 255 || third > 255 || fourth > 255) {
      return false;
    }
    if (first == 0 || first == 10 || first == 127) return false;
    if (first == 169 && second == 254) return false;
    if (first == 172 && second >= 16 && second <= 31) return false;
    if (first == 192 && second == 168) return false;
    return true;
  }
}
