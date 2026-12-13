import 'package:logger/logger.dart';

/// Removes credentials from log lines before they reach console or disk.
///
/// Filters `Authorization`/`Cookie` headers and userinfo inside URLs
/// (`login:pass@host` becomes `***@host`), as required by section 12.2.
class RedactingLogOutput extends LogOutput {
  RedactingLogOutput(this._delegate);

  final LogOutput _delegate;

  static final RegExp _urlUserInfo = RegExp(r'(https?://)[^/\s@]+@');
  static final RegExp _sensitiveHeader = RegExp(
    r'\b(authorization|cookie|set-cookie)\b\s*:\s*[^\r\n]+',
    caseSensitive: false,
  );

  /// Replaces sensitive fragments in [line] with `***`.
  static String redact(String line) {
    return line
        .replaceAllMapped(_urlUserInfo, (match) => '${match[1]}***@')
        .replaceAllMapped(_sensitiveHeader, (match) => '${match[1]}: ***');
  }

  @override
  Future<void> init() => _delegate.init();

  @override
  void output(OutputEvent event) {
    _delegate.output(
      OutputEvent(
        event.origin,
        event.lines.map(redact).toList(growable: false),
      ),
    );
  }

  @override
  Future<void> destroy() => _delegate.destroy();
}
