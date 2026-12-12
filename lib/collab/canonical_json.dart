import 'dart:convert';

Object? canonicalCloudJsonValue(Object? value) {
  if (value is Map) {
    final entries = value.entries
        .map((entry) => MapEntry(entry.key.toString(), entry.value))
        .toList(growable: false)
      ..sort((a, b) => a.key.compareTo(b.key));
    return <String, Object?>{
      for (final entry in entries)
        entry.key: canonicalCloudJsonValue(entry.value),
    };
  }
  if (value is List) {
    return value.map(canonicalCloudJsonValue).toList(growable: false);
  }
  if (value is num && value.isFinite) {
    return value.toDouble();
  }
  return value;
}

Object? decodedJsonOf(Object? value) => switch (value) {
      null || bool() || String() || int() => value,
      final double number when number.isFinite => number,
      Map() => <String, dynamic>{
          for (final MapEntry(:key, :value) in value.entries)
            key as String: decodedJsonOf(value),
        },
      List() => <dynamic>[for (final item in value) decodedJsonOf(item)],
      _ => decodedJsonOf((value as dynamic).toJson()),
    };

String canonicalCloudJsonEncode(Object? value) {
  return jsonEncode(canonicalCloudJsonValue(value));
}

bool cloudJsonEquivalent(Object? left, Object? right) {
  if (identical(left, right)) {
    return true;
  }
  return canonicalCloudJsonEncode(left) == canonicalCloudJsonEncode(right);
}
