import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:spacesound/features/sources/audius/audius_models.dart';
import 'package:spacesound/core/audio/audio_engine.dart';
import 'package:spacesound/features/sources/models/source_track.dart';

/// Audius REST client. Picks a live discovery node, caches the list and
/// falls over to the next node on an error or a 1.8 second timeout.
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
  static const Duration _timeout = Duration(milliseconds: 1800);

  /// Failed nodes are skipped for 10 minutes. When every cached node is in
  /// cooldown the fallback public list is tried immediately; if those are
  /// cooling down too, the request fails fast instead of hanging.
  static const Duration _failedNodeCooldown = Duration(minutes: 10);

  final List<String> _memoryNodes = <String>[];
  DateTime? _memoryFetchedAt;
  String? _currentNode;
  final Map<String, DateTime> _badUntil = <String, DateTime>{};
  Future<List<String>>? _discoveryInFlight;

  /// Cached nodes, or `null` when nothing is cached yet.
  List<String> get cachedNodes => List<String>.unmodifiable(_memoryNodes);

  /// Currently selected node, when known.
  String? get currentNode => _currentNode;

  /// Fetches the list of live discovery nodes, using the cache when it is
  /// fresh enough. Tries several known endpoints concurrently.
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
    final running = _discoveryInFlight;
    if (running != null) return running;
    final future = _discoverAndStore();
    _discoveryInFlight = future;
    try {
      return await future;
    } finally {
      if (identical(_discoveryInFlight, future)) _discoveryInFlight = null;
    }
  }

  Future<List<String>> _discoverAndStore() async {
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
    final completer = Completer<List<String>>();
    var pending = endpoints.length;
    for (final endpoint in endpoints) {
      unawaited(() async {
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
          final nodes = _isJson(response.data)
              ? _parseNodes(response.data)
              : const <String>[];
          if (nodes.isNotEmpty && !completer.isCompleted) {
            completer.complete(nodes);
            return;
          }
          pending--;
          if (pending == 0 && !completer.isCompleted) {
            completer.complete(const <String>[]);
          }
        } catch (error) {
          log?.call('audius: node discovery failed for $endpoint: $error');
          pending--;
          if (pending == 0 && !completer.isCompleted) {
            completer.complete(const <String>[]);
          }
        }
      }());
    }
    final nodes = await completer.future;
    // Fall back to direct community nodes that return JSON.
    return nodes.isEmpty ? List<String>.from(_fallbackNodes) : nodes;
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
  /// Rejects HTML error/captive pages before JSON decoding and lets the
  /// node race switch to the next discovery node.
  static void _ensureJson(Response<dynamic> response) {
    final kind = (response.headers.value('content-type') ?? '').toLowerCase();
    if (kind.contains('text/html') || kind.contains('application/xhtml')) {
      throw const FormatException('Audius node returned HTML instead of JSON');
    }
  }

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

  bool _isNodeCoolingDown(String node) {
    final until = _badUntil[node];
    if (until == null) return false;
    if (!_clock().isBefore(until)) {
      _badUntil.remove(node);
      return false;
    }
    return true;
  }

  void _markNodeFailed(String node) {
    _badUntil[node] = _clock().add(_failedNodeCooldown);
  }

  /// Runs [request] against every eligible node concurrently and returns the
  /// first answer within the node timeout. Slow or dead nodes never delay a
  /// live one.
  Future<T> _withNode<T>(Future<T> Function(String node) request) async {
    // Fast-fail when every known node (cached + fallback) is already cooling:
    // waiting for another discovery request only delays the source cascade.
    final known = <String>{
      ..._memoryNodes,
      if (prefs != null) ...?prefs!.getStringList(_nodesKey),
      ..._fallbackNodes,
    };
    if (!known.any((node) => !_isNodeCoolingDown(node))) {
      throw StateError('Audius: all nodes are cooling down');
    }
    final discovered = await discoverNodes();
    // Always include the public fallback list: cached discovery nodes may all
    // be dead, and the fallback hosts are the safety net for that case.
    final tryNodes = <String>{
      ...discovered,
      ..._fallbackNodes,
    }.where((node) => !_isNodeCoolingDown(node)).toList();
    if (tryNodes.isEmpty) {
      throw StateError('Audius: all nodes are cooling down');
    }
    final completer = Completer<T>();
    Object? lastError;
    StackTrace? lastStack;
    var pending = tryNodes.length;
    for (final node in tryNodes) {
      unawaited(() async {
        try {
          final result = await request(node).timeout(_timeout);
          if (!completer.isCompleted) {
            _currentNode = node;
            completer.complete(result);
          }
        } catch (error, stack) {
          log?.call('audius: node $node failed: $error');
          if (!completer.isCompleted) {
            _markNodeFailed(node);
            lastError ??= error;
            lastStack ??= stack;
          }
          pending--;
          if (pending == 0 && !completer.isCompleted) {
            completer.completeError(
              lastError ?? StateError('Audius: no node answered'),
              lastStack ?? StackTrace.current,
            );
          }
        }
      }());
    }
    return completer.future;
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
      _ensureJson(response);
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
      _ensureJson(response);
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
