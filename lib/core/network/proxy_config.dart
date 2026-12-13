import 'dart:io';

import 'package:socks5_proxy/socks_client.dart';
import 'package:spacesound/core/config/network_limits.dart';

/// Proxy protocol.
enum ProxyKind { http, socks5 }

/// Proxy settings entered by the user. The password never goes to the log.
final class ProxyConfig {
  /// Creates proxy settings.
  const ProxyConfig({
    required this.kind,
    required this.host,
    required this.port,
    this.username,
    this.password,
  });

  /// Disabled proxy.
  static const ProxyConfig none = ProxyConfig(
    kind: ProxyKind.http,
    host: '',
    port: 0,
  );

  /// Protocol.
  final ProxyKind kind;

  /// Host or IP address.
  final String host;

  /// Port number.
  final int port;

  /// Optional login for authenticated proxies.
  final String? username;

  /// Optional password for authenticated proxies.
  final String? password;

  /// `true` when a host and a port are set.
  bool get isEnabled => host.isNotEmpty && port > 0;

  /// Human-readable form without credentials.
  String get label {
    if (!isEnabled) return 'no proxy';
    final scheme = kind == ProxyKind.socks5 ? 'socks5' : 'http';
    return '$scheme://$host:$port';
  }
}

/// Builds an [HttpClient] that sends traffic through [proxy] when it is set.
///
/// SOCKS5 is not supported by `dart:io`, so `socks5_proxy` swaps the
/// connection factory. HTTP proxies use the built-in `findProxy`.
HttpClient buildHttpClient({ProxyConfig? proxy}) {
  final client = HttpClient()
    ..connectionTimeout = NetworkLimits.routeTimeout
    ..idleTimeout = const Duration(seconds: 15);

  if (proxy == null || !proxy.isEnabled) return client;

  switch (proxy.kind) {
    case ProxyKind.http:
      client.findProxy = (uri) => 'PROXY ${proxy.host}:${proxy.port}';
    case ProxyKind.socks5:
      SocksTCPClient.assignToHttpClient(client, [
        ProxySettings(
          InternetAddress(proxy.host),
          proxy.port,
          username: proxy.username,
          password: proxy.password,
        ),
      ]);
  }
  return client;
}
