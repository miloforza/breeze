import 'dart:convert';

typedef Json = Map<String, dynamic>;

Json object(Object? v) => v is Json ? v : const {};
List<Json> rows(Object? v) => v is List ? v.whereType<Json>().toList() : [];
int integer(Object? v) => v is num && v.isFinite ? v.toInt() : 0;
String clip(String s, int n) => s.length <= n ? s : s.substring(0, n);
Json copy(Json value) => jsonDecode(jsonEncode(value)) as Json;
bool same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);
Json decodeObject(String text) {
  final value = jsonDecode(text);
  if (value is! Json) throw const FormatException('Expected a JSON object');
  return value;
}

List<Object?> decodeList(String text) {
  final value = jsonDecode(text);
  if (value is! List) throw const FormatException('Expected a JSON list');
  return value;
}
