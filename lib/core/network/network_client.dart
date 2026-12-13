import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:spacesound/core/config/network_limits.dart';
import 'package:spacesound/core/network/proxy_config.dart';

/// Creates a `dio` client with our User-Agent, timeouts and proxy settings.
Dio createNetworkClient({
  ProxyConfig? proxy,
  Duration? receiveTimeout,
  Map<String, String> headers = const <String, String>{},
}) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: NetworkLimits.routeTimeout,
      receiveTimeout: receiveTimeout ?? NetworkLimits.routeTimeout,
      sendTimeout: NetworkLimits.routeTimeout,
      headers: <String, String>{
        'User-Agent': NetworkLimits.userAgent,
        ...headers,
      },
      // The network layer reads status codes itself (401 from SoundCloud is
      // a normal answer, not a crash).
      validateStatus: (status) => status != null && status < 500,
    ),
  );
  dio.httpClientAdapter = IOHttpClientAdapter(
    createHttpClient: () => buildHttpClient(proxy: proxy),
  );
  return dio;
}
