import 'dart:convert';

import 'package:spacesound/core/network/network_route.dart';

/// Parsed `mirrors.json` (spec 4.4). A broken file yields [MirrorsConfig.empty].
final class MirrorsConfig {
  /// Creates a config from already parsed lists.
  const MirrorsConfig({
    required this.piped,
    required this.invidious,
    this.updatedAt,
  });

  /// No mirrors, used when nothing loads.
  static const MirrorsConfig empty = MirrorsConfig(
    piped: <Uri>[],
    invidious: <Uri>[],
  );

  /// Built-in fallback mirrors, used when `mirrors.json` is unavailable.
  ///
  /// Kept in sync with `assets/mirrors.json`.
  static MirrorsConfig defaults() => MirrorsConfig(
    piped: [
      Uri.parse('https://api.piped.private.coffee'),
      Uri.parse('https://pipedapi.ducks.party'),
    ],
    invidious: [
      Uri.parse('https://yewtu.be'),
      Uri.parse('https://invidious.nerdvpn.de'),
      Uri.parse('https://invidious.f5.si'),
      Uri.parse('https://inv.nadeko.net'),
    ],
  );

  /// Piped API base addresses.
  final List<Uri> piped;

  /// Invidious API base addresses.
  final List<Uri> invidious;

  /// Timestamp from the file, if present.
  final DateTime? updatedAt;

  /// Parses a `mirrors.json` body. Returns `null` when the file is unusable.
  static MirrorsConfig? tryParse(String body) {
    try {
      final json = jsonDecode(body);
      if (json is! Map<String, dynamic>) return null;
      if (json['schema_version'] != 1) return null;
      return MirrorsConfig(
        piped: _uris(json['piped']),
        invidious: _uris(json['invidious']),
        updatedAt: DateTime.tryParse('${json['updated_at'] ?? ''}'),
      );
    } on FormatException {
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
    return [
      for (final entry in raw)
        if (entry is String && Uri.tryParse(entry) != null) Uri.parse(entry),
    ];
  }
}
