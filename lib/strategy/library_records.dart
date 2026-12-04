import 'package:flutter/foundation.dart';

abstract interface class LibraryRecords<T> {
  T? get(String id);

  bool containsKey(String id);

  Iterable<T> get values;

  int get length;

  bool get isNotEmpty;

  Listenable listenable({List<String?>? keys});

  Stream<String> changes();
}
