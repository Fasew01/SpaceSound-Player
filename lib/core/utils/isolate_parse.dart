import 'dart:convert';
import 'dart:isolate';

/// Decodes a JSON string on a background isolate.
///
/// Only plain Dart data crosses the isolate boundary: a [String] goes in
/// and the decoded JSON tree (maps, lists, numbers, strings) comes out.
Future<dynamic> decodeJsonInIsolate(String source) =>
    Isolate.run(() => jsonDecode(source));

/// Runs a pure parse task on a background isolate.
///
/// The closure must capture only plain data (strings, numbers, maps) and
/// return plain Dart models without platform channels or UI context.
Future<T> parseInIsolate<T>(T Function() task) => Isolate.run(task);

/// Sorts [items] on a background isolate with a top-level [compare] function.
Future<List<T>> sortInIsolate<T>(
  List<T> items,
  int Function(T a, T b) compare,
) {
  if (items.length < 64) {
    return Future<List<T>>.value(List<T>.of(items)..sort(compare));
  }
  final copy = List<T>.of(items);
  return Isolate.run(() => copy..sort(compare));
}
