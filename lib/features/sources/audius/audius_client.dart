import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/features/sources/audius/audius_models.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// Audius REST client. Picks a live discovery node, caches the list and
/// falls over to the next node on an error or a timeout above 3 seconds.
final class AudiusClient {
  /// Creates the client. [prefs] enables on-disk node caching; when it is
  /// missing the list is still cached in memory.
  AudiusClient({
    required this.dio,
    this.prefs,
    this.appName = 'SpaceSound',
    this.log,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// HTTP client with proxy and timeout settings.
  final Dio dio;

  /// Optional shared preferences for node caching.
  final SharedPreferences? prefs;

  /// Courtesy application name sent to Audius.
  final String appName;

  /// Optional log sink.
  final void Function(String message)? log;

  final DateTime Function() _clock;

  static const String _nodesKey = 'audius.nodes';
  static const String _nodesTimeKey = 'audius.nodes.fetched_at';
  static const Duration _nodeTtl = Duration(hours: 6);
  static const Duration _timeout = Duration(seconds: 3);

  final List<String> _memoryNodes = <String>[];
  DateTime? _memoryFetchedAt;
  String? _currentNode;
  final Set<String> _badNodes = <String>{};

  /// Cached nodes, or `null` when nothing is cached yet.
  List<String> get cachedNodes => List<String>.unmodifiable(_memoryNodes);

  /// Currently selected node, when known.
  String? get currentNode => _currentNode;

  /// Fetches the list of live discovery nodes, using the cache when it is
  /// fresh enough. Tries several known endpoints.
  Future<List<String>> discoverNodes({bool refresh = false}) async {
    if (!refresh && _memoryNodes.isNotEmpty && _isFresh(_memoryFetchedAt)) {
      return List<String>.from(_memoryNodes);
    }
    if (!refresh && prefs != null) {
      final cached = prefs!.getStringList(_nodesKey);
      final fetchedAt = DateTime.tryParse(
        prefs!.getString(_nodesTimeKey) ?? '',
      );
      if (cached != null && cached.isNotEmpty && _isFresh(fetchedAt)) {
        _memoryNodes
          ..clear()
          ..addAll(cached);
        _memoryFetchedAt = fetchedAt;
        return List<String>.from(_memoryNodes);
      }
    }

    final nodes = await _fetchNodesFromNetwork();
    if (nodes.isNotEmpty) {
      _memoryNodes
        ..clear()
        ..addAll(nodes);
      _memoryFetchedAt = _clock();
      await prefs?.setStringList(_nodesKey, nodes);
      await prefs?.setString(
        _nodesTimeKey,
        _memoryFetchedAt!.toIso8601String(),
      );
      log?.call('audius: discovered ${nodes.length} nodes');
    }
    return List<String>.from(_memoryNodes);
  }

  /// Forces a refresh of the node list.
  Future<List<String>> refreshNodes() => discoverNodes(refresh: true);

  bool _isFresh(DateTime? fetchedAt) =>
      fetchedAt != null && _clock().difference(fetchedAt) < _nodeTtl;

  // Direct community discovery nodes that answer JSON on /v1/tracks/search.
  // The legacy `discoveryprovider.audius.co` host returns an HTML stub, so it
  // is deliberately excluded.
  static const List<String> _fallbackNodes = <String>[
    'https://discoveryprovider2.audius.co',
    'https://discoveryprovider3.audius.co',
    'https://discoveryprovider4.audius.co',
  ];

  Future<List<String>> _fetchNodesFromNetwork() async {
    final endpoints = <String>[
      'https://audius.co/api/v1/discovery-providers',
      'https://api.audius.co',
    ];
    for (final endpoint in endpoints) {
      try {
        final response = await dio
            .get<dynamic>(
              endpoint,
              options: Options(
                headers: const {'User-Agent': 'SpaceSound'},
                receiveTimeout: _timeout,
                sendTimeout: _timeout,
              ),
            )
            .timeout(_timeout);
        if (!_isJson(response.data)) continue;
        final nodes = _parseNodes(response.data);
        if (nodes.isNotEmpty) return nodes;
      } catch (error) {
        log?.call('audius: node discovery failed for $endpoint: $error');
      }
    }
    // Fall back to direct community nodes that return JSON.
    return List<String>.from(_fallbackNodes);
  }

  static List<String> _parseNodes(Object? data) {
    Object? decoded = data;
    if (data is String) {
      final trimmed = data.trimLeft();
      if (trimmed.startsWith('<')) return const <String>[];
      try {
        decoded = jsonDecode(trimmed);
      } catch (_) {
        return const <String>[];
      }
    }
    final out = <String>[];
    Object? source = decoded;
    if (data is Map<String, dynamic>) {
      source = data['data'] ?? data['nodes'] ?? data['providers'];
    }
    if (source is List) {
      for (final item in source) {
        if (item is String && item.isNotEmpty) {
          out.add(item);
        } else if (item is Map) {
          final url =
              item['endpoint'] ??
              item['url'] ??
              item['host'] ??
              item['address'];
          if (url is String && url.isNotEmpty) out.add(url);
        }
      }
    } else if (source is String && source.isNotEmpty) {
      out.add(source);
    }
    // Normalise: strip trailing slash and ensure a scheme.
    return out
        .map((value) {
          var v = value.trim();
          if (!v.startsWith('http')) v = 'https://$v';
          while (v.endsWith('/')) {
            v = v.substring(0, v.length - 1);
          }
          return v;
        })
        .toSet()
        .toList(growable: false);
  }

  /// Returns `true` when [data] is a usable JSON value (Map, List or a JSON
  /// string) rather than an HTML stub.
  static bool _isJson(Object? data) {
    if (data is Map || data is List) return true;
    if (data is String) {
      final trimmed = data.trimLeft();
      if (trimmed.isEmpty || trimmed.startsWith('<')) return false;
      try {
        jsonDecode(trimmed);
        return true;
      } catch (_) {
        return false;
      }
    }
    return false;
  }

  /// Decodes a response body into a JSON value, throwing a clean
  /// [FormatException] when the body is HTML or otherwise invalid.
  static Object? _decodeBody(Object? data) {
    if (data is Map || data is List) return data;
    if (data is String) {
      final trimmed = data.trimLeft();
      if (trimmed.startsWith('<')) {
        throw const FormatException(
          'Audius node returned HTML instead of JSON',
        );
      }
      try {
        return jsonDecode(trimmed);
      } catch (_) {
        throw const FormatException('Audius node returned invalid JSON');
      }
    }
    throw const FormatException('Audius node returned an unexpected body');
  }

  /// Runs [request] against the nodes until one answers within 3 seconds.
  Future<T> _withNode<T>(Future<T> Function(String node) request) async {
    var nodes = await discoverNodes();
    if (nodes.isEmpty) {
      nodes = List<String>.from(_fallbackNodes);
    }
    final candidates = nodes
        .where((node) => !_badNodes.contains(node))
        .toList();
    final tryNodes = candidates.isNotEmpty ? candidates : nodes;
    Object? lastError;
    for (final node in tryNodes) {
      try {
        final result = await request(node).timeout(_timeout);
        _currentNode = node;
        return result;
      } catch (error) {
        _badNodes.add(node);
        lastError = error;
        log?.call('audius: node $node failed: $error');
      }
    }
    throw lastError ?? StateError('Audius: no node answered');
  }

  /// Base URL for [node], including `/v1` when missing.
  String _base(String node) {
    final uri = Uri.parse(node);
    if (uri.path.endsWith('/v1')) return node;
    return '$node/v1';
  }

  /// Searches tracks.
  Future<List<SourceTrack>> searchTracks(
    String query, {
    int limit = 25,
    int offset = 0,
    CancelToken? cancelToken,
  }) async {
    return _withNode((node) async {
      final base = _base(node);
      final response = await dio.get<dynamic>(
        '$base/tracks/search',
        queryParameters: {
          'query': query,
          'app_name': appName,
          'limit': '$limit',
          'offset': '$offset',
        },
        cancelToken: cancelToken,
        options: Options(receiveTimeout: _timeout, sendTimeout: _timeout),
      );
      final data = _decodeBody(response.data);
      final list = data is Map<String, dynamic>
          ? (data['data'] as List? ?? const [])
          : (data is List ? data : const []);
      return [
        for (final raw in list)
          if (raw is Map<String, dynamic>)
            if (AudiusTrack.tryParse(raw) case final track?)
              track.toSourceTrack(),
      ];
    });
  }

  /// Reads one track by id.
  Future<AudiusTrack?> fetchTrack(String id) async {
    return _withNode((node) async {
      final base = _base(node);
      final response = await dio.get<dynamic>(
        '$base/tracks/$id',
        queryParameters: {'app_name': appName},
        options: Options(receiveTimeout: _timeout, sendTimeout: _timeout),
      );
      final data = _decodeBody(response.data);
      final payload = data is Map<String, dynamic>
          ? (data['data'] is Map ? data['data'] as Map<String, dynamic> : data)
          : null;
      if (payload == null) return null;
      return AudiusTrack.tryParse(payload);
    });
  }

  /// Resolves a playable stream URL. Audius answers with a redirect to an
  /// MP3 file, so the final address is returned.
  Future<Uri> resolveStream(TrackRef ref) async {
    return _withNode((node) async {
      final base = _base(node);
      final endpoint = Uri.parse('$base/tracks/${ref.sourceId}/stream')
          .replace(queryParameters: {'app_name': appName});
      final response = await dio.get<dynamic>(
        endpoint.toString(),
        options: Options(
          followRedirects: true,
          responseType: ResponseType.stream,
          receiveTimeout: _timeout,
          sendTimeout: _timeout,
          validateStatus: (status) => status != null && status < 400,
        ),
      );
      await response.data?.close();
      final finalUri = response.realUri;
      if (finalUri != endpoint) return finalUri;
      // Some nodes answer 200 with the file directly: use the endpoint.
      return endpoint;
    });
  }

  /// Cheap availability check for diagnostics.
  Future<void> probe() async {
    await searchTracks('audius', limit: 1);
  }
}

/// Alias for compatibility with code that expects the shorter name.
typedef AudiusApi = AudiusClient;
typedef AudiusProvider = AudiusClient;
